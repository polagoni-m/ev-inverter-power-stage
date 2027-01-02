function run_all(stage)
%RUN_ALL Regenerate every MATLAB result under results/ (about 10 min on a laptop).
%   run_all            - everything
%   run_all("losses")  - one stage: device, modulation, deadtime, foc, losses, thermal,
%                        dclink, npc, faults, p1
%   run_all("simscape") - Simscape Electrical cross-check; NOT part of "all": the model
%                        diverges at t = 0 (see README, section 6)
%   From a shell:  matlab -batch "addpath('matlab/scripts'); run_all"
if nargin < 1, stage = "all"; end
root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
addpath(fullfile(root, "matlab"));
res = fullfile(root, "results"); fig = fullfile(res, "figures");
if ~isfolder(res), mkdir(res); end
if ~isfolder(fig), mkdir(fig); end
set(groot, "defaultFigureVisible", "off");
P = inv.params();
writelines(sprintf("MATLAB %s", version), fullfile(res, "matlab_version.txt"));
st = ["device", "modulation", "deadtime", "foc", "losses", "thermal", "dclink", "npc", "faults", "p1", "simscape"];
for s = st
    if (stage == "all" && s ~= "simscape") || stage == s
        t0 = tic;
        feval("stage_" + s, P, res, fig);
        fprintf("stage %-10s %6.1f s\n", s, toc(t0));
    end
end
end

% =========================================================================================
function stage_device(P, res, fig)
d = P.dev.switching_energy_vs_id;
% 600 V check of the voltage exponent against Fig. 23
[eon6, eoff6] = inv.esw(P, d.id600_A(:), 600, 25, 2.5);
T = table(d.id600_A(:), d.eon_600V_mJ(:), eon6*1e3, d.eoff_600V_mJ(:), eoff6*1e3, ...
    'VariableNames', ["id_A", "eon_600V_datasheet_mJ", "eon_600V_model_mJ", "eoff_600V_datasheet_mJ", "eoff_600V_model_mJ"]);
writetable(T, fullfile(res, "device_energy_600V_check.csv"));
I = (0:5:200)';
[on25, off25] = inv.esw(P, I, 800, 25, 2.5); [on150, off150] = inv.esw(P, I, 800, 150, 2.5);
Tj = (25:25:175)';
writetable(table(Tj, inv.device("rds", P, Tj)*1e3, 'VariableNames', ["tj_C", "rds_on_mohm"]), fullfile(res, "device_rds_vs_tj.csv"));
s.kv_on = P.dev.kv_on; s.kv_off = P.dev.kv_off;
s.eon600_max_rel_err = max(abs(eon6*1e3 ./ d.eon_600V_mJ(:) - 1));
s.eoff600_max_rel_err = max(abs(eoff6*1e3 ./ d.eoff_600V_mJ(:) - 1));
s.vsd_80A_25C_V = inv.device("vsd", P, 80, 25);
inv.save_json(fullfile(res, "device_model.json"), s);
f = figure("Position", [0 0 1000 340]);
subplot(1,2,1); plot(I, on25*1e3, "b-", I, off25*1e3, "r-", I, on150*1e3, "b--", I, off150*1e3, "r--"); hold on
plot(d.id_A, d.eon_800V_mJ, "bo", d.id_A, d.eoff_800V_mJ, "rs");
xlabel("I_D per device [A]"); ylabel("E [mJ]"); grid on
legend("E_{on} 25 C", "E_{off} 25 C", "E_{on} 150 C", "E_{off} 150 C", "Fig. 24 points", "", "Location", "northwest");
title("Datasheet-derived switching energy, 800 V, 2.5 \Omega")
subplot(1,2,2); tt = -50:5:175; plot(tt, inv.device("rds", P, tt)*1e3, "k-", P.dev.rds_on_vs_tj.tj_C, P.dev.rds_on_vs_tj.rds_mohm, "ko");
xlabel("T_j [C]"); ylabel("R_{DS(on)} [m\Omega]"); grid on; title("R_{DS(on)}(T_j), V_{GS} = 15 V (Fig. 6)")
inv.save_fig(f, fullfile(fig, "device_loss_model.png"));
end

% =========================================================================================
function stage_modulation(P, res, fig)
Vdc = P.sys.Vdc; n = 3000; fe = n/60*P.mot.p; ncyc = 4;
mc = sort([0.2:0.05:1.3, 2/sqrt(3)]);    % commanded |v| / (Vdc/2); 2/sqrt(3) = SVPWM linear limit
rows = zeros(numel(mc), 3);
for k = 1:numel(mc)
    v = mc(k)*Vdc/2;
    for j = 1:2
        meth = ["spwm", "svpwm"]; meth = meth(j);
        o = struct("ctrl", "open", "vdq", [0 v], "n_rpm", n, "mod", meth, "ideal", true, "td", 0, ...
            "tend", (ncyc + 2)/fe, "t_loss", 2/fe, "fine", true);
        R = inv.sim_switched(P, o);
        h = inv.fft_harm(R.fine.t, R.fine.vab, fe, ncyc);
        rows(k, j+1) = h.A1 / Vdc;
    end
    rows(k, 1) = mc(k);
end
T = array2table(rows, 'VariableNames', ["m_cmd", "vll1_over_vdc_spwm", "vll1_over_vdc_svpwm"]);
writetable(T, fullfile(res, "modulation_linearity.csv"));
lin_s = rows(abs(rows(:,2) ./ (sqrt(3)/2*rows(:,1)) - 1) < 0.005, :);
lin_v = rows(abs(rows(:,3) ./ (sqrt(3)/2*rows(:,1)) - 1) < 0.005, :);
s.vll1_max_linear_spwm = max(lin_s(:,2));
s.vll1_max_linear_svpwm = max(lin_v(:,3));
s.m_max_linear_spwm = max(lin_s(:,1)); s.m_max_linear_svpwm = max(lin_v(:,1));
s.vll1_at_m_1p155_svpwm = interp1(rows(:,1), rows(:,3), 2/sqrt(3));
s.vll1_at_m_1p00_spwm = interp1(rows(:,1), rows(:,2), 1.00);
s.bus_utilisation_gain_pct = 100*(s.vll1_at_m_1p155_svpwm / s.vll1_at_m_1p00_spwm - 1);
s.theory_gain_pct = 100*(2/sqrt(3) - 1);
% spectra and THD at two operating points (ideal switches, no dead time: modulation only)
ops = [100 2000; 100 4200];
th = struct([]);
f = figure("Position", [0 0 1100 650]);
for q = 1:2
    op = inv.opsolve(P, ops(q,1), ops(q,2));
    fe = ops(q,2)/60*P.mot.p; ncyc = 6;
    for j = 1:2
        meth = ["spwm", "svpwm"]; meth = meth(j);
        o = struct("ctrl", "open", "vdq", [op.vd op.vq], "n_rpm", ops(q,2), "mod", meth, "ideal", true, "td", 0, ...
            "init", [op.id op.iq], "tend", ncyc/fe + tset(fe), "t_loss", tset(fe), "fine", true);
        R = inv.sim_switched(P, o);
        hv = inv.fft_harm(R.fine.t, R.fine.vab, fe, ncyc);
        hi = inv.fft_harm(R.fine.t, R.fine.ia, fe, ncyc);
        e = struct("T_Nm", ops(q,1), "n_rpm", ops(q,2), "method", meth, "m", op.m, "I1_A", hi.A1, ...
            "current_thd_pct", 100*hi.thd, "vll_thd_pct", 100*hv.thd, "vll1_V", hv.A1);
        th = [th e]; %#ok<AGROW>
        subplot(2,2,(q-1)*2 + 1); hold on
        sel = hv.f > 0 & hv.f < 1.2e5;
        semilogy(hv.f(sel)/1e3, hv.A(sel)/hv.A1*100 + 1e-4, "DisplayName", upper(meth)); set(gca, "YScale", "log")
        ylim([1e-2 200]); xlabel("f [kHz]"); ylabel("V_{ab} harmonic [% of fund.]"); grid on; legend
        title(sprintf("%g N m, %g rpm, m = %.2f", ops(q,1), ops(q,2), op.m))
        subplot(2,2,(q-1)*2 + 2); hold on
        sel = hi.f > 0 & hi.f < 1.2e5;
        semilogy(hi.f(sel)/1e3, hi.A(sel)/hi.A1*100 + 1e-4, "DisplayName", sprintf("%s, THD %.2f %%", upper(meth), 100*hi.thd));
        set(gca, "YScale", "log"); ylim([1e-3 200]); xlabel("f [kHz]"); ylabel("i_a harmonic [% of fund.]"); grid on; legend
    end
end
inv.save_fig(f, fullfile(fig, "modulation_spectra.png"));
writetable(struct2table(th), fullfile(res, "modulation_thd.csv"));
inv.save_json(fullfile(res, "modulation_summary.json"), s);
f = figure("Position", [0 0 600 380]);
plot(rows(:,1), rows(:,2), "o-", rows(:,1), rows(:,3), "s-", rows(:,1), sqrt(3)/2*rows(:,1), "k:");
xlabel("commanded |v| / (V_{dc}/2)"); ylabel("V_{LL,1} peak / V_{dc}"); grid on
legend("SPWM", "SVPWM (min-max injection, P1 port)", "linear", "Location", "northwest");
title(sprintf("Bus utilisation: SVPWM +%.1f %% (theory %.1f %%)", s.bus_utilisation_gain_pct, s.theory_gain_pct))
inv.save_fig(f, fullfile(fig, "modulation_linearity.png"));
end

% =========================================================================================
function stage_deadtime(P, res, fig)
ops = [50 300; 100 2000];
tds = [0 100 250 500 1000]*1e-9;
rows = [];
f = figure("Position", [0 0 1000 360]);
for q = 1:2
    op = inv.opsolve(P, ops(q,1), ops(q,2));
    fe = ops(q,2)/60*P.mot.p; ncyc = 4;
    for c = [false true]
        for td = tds
            o = struct("ctrl", "open", "vdq", [op.vd op.vq], "n_rpm", ops(q,2), "td", td, "dtcomp", c, ...
                "init", [op.id op.iq], "tend", ncyc/fe + tset(fe), "t_loss", tset(fe), "fine", true, "Tj", 100);
            R = inv.sim_switched(P, o);
            hv = inv.fft_harm(R.fine.t, R.fine.van, fe, ncyc);
            hi = inv.fft_harm(R.fine.t, R.fine.ia, fe, ncyc);
            k5 = 5*ncyc + 1; k7 = 7*ncyc + 1;
            rows = [rows; ops(q,:) td*1e9 c op.V hv.A1 100*(hv.A1/op.V - 1) op.I hi.A1 ...
                100*hi.thd_low 100*hi.A(k5)/hi.A1 100*hi.A(k7)/hi.A1]; %#ok<AGROW>
        end
    end
    sub = rows(rows(:,1) == ops(q,1) & rows(:,2) == ops(q,2), :);
    subplot(1,2,q);
    yyaxis left; plot(sub(sub(:,4)==0,3), sub(sub(:,4)==0,7), "o-", sub(sub(:,4)==1,3), sub(sub(:,4)==1,7), "s--");
    ylabel("fundamental voltage error [%]");
    yyaxis right; plot(sub(sub(:,4)==0,3), sub(sub(:,4)==0,10), "o-", sub(sub(:,4)==1,3), sub(sub(:,4)==1,10), "s--");
    ylabel("current THD, h2..h50 [%]"); xlabel("dead time [ns]"); grid on
    legend("V error, no comp.", "V error, comp.", "THD, no comp.", "THD, comp.", "Location", "northwest");
    title(sprintf("%g N m, %g rpm (open loop)", ops(q,1), ops(q,2)));
end
T = array2table(rows, 'VariableNames', ["T_Nm", "n_rpm", "dead_time_ns", "comp", "v_cmd_V", "v1_V", "v_err_pct", ...
    "i_expected_A", "i1_A", "i_thd_low_pct", "i5_pct", "i7_pct"]);
writetable(T, fullfile(res, "dead_time_effect.csv"));
inv.save_fig(f, fullfile(fig, "dead_time_effect.png"));
end

% =========================================================================================
function stage_foc(P, res, fig)
M = P.mot; Ts = 1/P.sys.fsw; wc = 2*pi*1000;
s = tf("s");
G = struct(); out = struct();
f = figure("Position", [0 0 1000 420]);
axes = ["d", "q"]; Ls = [M.Ld M.Lq];
for k = 1:2
    C = wc*Ls(k) + wc*M.Rs/s;
    Gp = 1/(Ls(k)*s + M.Rs); Gp.InputDelay = 1.5*Ts;
    Lo = C*Gp;
    [Gm, Pm, ~, Wcp] = margin(Lo);
    out.(axes(k) + "_axis") = struct("kp_V_per_A", wc*Ls(k), "ki_V_per_As", wc*M.Rs, "crossover_Hz", Wcp/2/pi, ...
        "phase_margin_deg", Pm, "gain_margin_dB", 20*log10(Gm), "theory_pm_deg", 90 - 1.5*Ts*wc*180/pi);
    G.(axes(k)) = Lo;
end
bodeplot(G.d, G.q, {2*pi*10, 2*pi*20e3}); grid on; legend("d axis", "q axis");
title(sprintf("Current loop L(j\\omega) = PI * 1/(Ls+R) * e^{-1.5T_s s}; PM %.1f deg at %.0f Hz", ...
    out.q_axis.phase_margin_deg, out.q_axis.crossover_Hz));
inv.save_fig(f, fullfile(fig, "foc_current_loop_bode.png"));
% speed loop (current loop as first order, P1 design: crossover ww, zero at ww/4)
kt = 1.5*M.p*M.lambda; ww = 2*pi*10;
kpw = ww*M.J/kt; kiw = kpw*ww/4;
Lw = (kpw + kiw/s) * 1/(s/wc + 1) * kt/(M.J*s + M.B);
Lw.InputDelay = 10*Ts;
[Gm, Pm, ~, Wcp] = margin(Lw);
out.speed = struct("kp_A_per_rad_s", kpw, "ki_A_per_rad", kiw, "crossover_Hz", Wcp/2/pi, "phase_margin_deg", Pm, ...
    "gain_margin_dB", 20*log10(Gm), "J_kgm2_assumed", M.J);

% (1) q-axis current step in the switched model, dyno at 2000 rpm; i_d held at its reference
op = inv.opsolve(P, 200, 2000);
fstep = @(t) [op.id op.iq*(t >= 2e-3)];
o = struct("n_rpm", 2000, "idq_fun", fstep, "init", [op.id 0], "tend", 6e-3, "Tj", 100);
R = inv.sim_switched(P, o);
t = R.log.t; iqv = R.log.iq; k0 = find(t >= 2e-3, 1);
r10 = t(find(iqv >= 0.1*op.iq & t >= 2e-3, 1)); r90 = t(find(iqv >= 0.9*op.iq & t >= 2e-3, 1));
out.step = struct("iq_ref_A", op.iq, "id_ref_A", op.id, "rise_10_90_ms", (r90 - r10)*1e3, ...
    "rise_design_ms", 2.2/wc*1e3, "overshoot_pct", 100*(max(iqv(k0:end))/op.iq - 1), ...
    "id_max_dev_A", max(abs(R.log.id(k0:end) - R.log.idr(k0:end))) );
o.decouple = false; R2 = inv.sim_switched(P, o);
out.step.id_max_dev_no_decoupling_A = max(abs(R2.log.id(k0:end) - R2.log.idr(k0:end)));
f = figure("Position", [0 0 1000 600]);
subplot(2,2,1); plot(t*1e3, R.log.iq, t*1e3, R.log.iqr, "k:", t*1e3, R.log.id, t*1e3, R.log.idr, "k--", ...
    t*1e3, R2.log.id, "m-"); grid on
xlabel("t [ms]"); ylabel("[A]"); legend("i_q", "i_q^*", "i_d", "i_d^*", "i_d, no decoupling", "Location", "east");
title("Current step, switched model, 2000 rpm")
% (2) speed loop with the assumed inertia, load step
o = struct("ctrl", "speed", "rpm_fun", @(t) 1000 + 500*(t >= 0.02), "Tl_fun", @(t) 100*(t >= 0.15), ...
    "tend", 0.3, "Tj", 100);
R = inv.sim_switched(P, o);
t = R.log.t;
out.speed.step_overshoot_rpm = max(R.log.rpm) - 1500;
k1 = find(t >= 0.02, 1); k2 = find(t < 0.15, 1, "last");      % before the load step
kk = find(abs(R.log.rpm(k1:k2) - 1500) > 0.02*500, 1, "last");
out.speed.settle_2pct_of_step_ms = (t(k1 + kk) - 0.02)*1e3;
out.speed.load_recovery_2pct_ms = (t(find(abs(R.log.rpm - 1500) > 0.02*500, 1, "last")) - 0.15)*1e3;
out.speed.load_step_dip_rpm = 1500 - min(R.log.rpm(t >= 0.15));
subplot(2,2,2); plot(t, R.log.rpm, t, 1000 + 500*(t >= 0.02), "k:"); grid on; xlabel("t [s]"); ylabel("n [rpm]");
yyaxis right; plot(t, R.log.Te); ylabel("T_e [N m]"); title("Speed loop (J assumed), 100 N m load step at 0.15 s")
% (3) field weakening: dyno ramp 2000 -> 6000 rpm on a 600 V bus, 100 N m request
for fwon = [false true]
    o = struct("n_fun", @(t) 2000 + 4000*min(t/0.2, 1), "T_fun", @(t) 100, "Vdc", 600, "fw", fwon, ...
        "tend", 0.25, "Tj", 100, "init", [0 0]);
    R = inv.sim_switched(P, o);
    t = R.log.t;
    subplot(2,2,3 + fwon); plot(R.log.rpm, R.log.Te, R.log.rpm, R.log.id, R.log.rpm, R.log.m*100); grid on
    xlabel("n [rpm]"); legend("T_e [N m]", "i_d [A]", "m [% of V_{dc}/\surd3]", "Location", "southwest");
    title(sprintf("600 V bus, 100 N m request, FW %s", string(fwon)));
    nm = "fw_" + string(fwon);
    out.(nm) = struct("torque_at_6000rpm_Nm", mean(R.log.Te(t > 0.21)), "id_at_6000rpm_A", mean(R.log.id(t > 0.21)), ...
        "m_at_6000rpm", mean(R.log.m(t > 0.21)));
end
inv.save_fig(f, fullfile(fig, "foc_switched_responses.png"));
inv.save_json(fullfile(res, "foc_design.json"), out);
end

% =========================================================================================
function stage_losses(P, res, fig)
% (1) analytic loss model vs switched simulation (same Tj = 100 C, same datasheet energies)
pts = [100 2000; 300 1500; 150 5000];
rows = [];
for q = 1:size(pts, 1)
    op = inv.opsolve(P, pts(q,1), pts(q,2));
    fe = pts(q,2)/60*P.mot.p; ncyc = max(2, ceil(0.02*fe));
    o = struct("n_rpm", pts(q,2), "idq_fun", @(t) [op.id op.iq], "init", [op.id op.iq], ...
        "tend", (ncyc + 2)/fe, "t_loss", 2/fe, "Tj", 100);
    R = inv.sim_switched(P, o);
    A = inv.loss_analytic(P, op.I, P.sys.Vdc, 100);
    rows = [rows; pts(q,:) op.I op.m op.pf A.cond_W R.loss.cond_W A.diode_W R.loss.diode_W A.sw_W R.loss.sw_W ...
        A.total_W R.loss.total_W 100*(A.total_W/R.loss.total_W - 1) R.loss.pout_W]; %#ok<AGROW>
end
T = array2table(rows, 'VariableNames', ["T_Nm", "n_rpm", "I_A", "m", "pf", "cond_analytic_W", "cond_switched_W", ...
    "diode_analytic_W", "diode_switched_W", "sw_analytic_W", "sw_switched_W", "total_analytic_W", "total_switched_W", ...
    "total_diff_pct", "pout_switched_W"]);
writetable(T, fullfile(res, "loss_crosscheck.csv"));
% (2) efficiency and Tj map (analytic, Tj-dependent), motoring quadrant, 800 V
nn = 250:250:6000; TT = 10:10:P.mot.T_tested;
[NN, TTT] = meshgrid(nn, TT);
eta = nan(size(NN)); TJ = nan(size(NN)); PL = nan(size(NN)); II = nan(size(NN)); FW = false(size(NN));
for a = 1:numel(NN)
    op = inv.opsolve(P, TTT(a), NN(a));
    if ~op.ok, continue; end
    [tj, L] = inv.tj_steady(P, op.I, P.sys.Vdc);
    TJ(a) = tj; PL(a) = L.total_W; II(a) = op.I; FW(a) = op.fw;
    eta(a) = op.Pel / (op.Pel + L.total_W);
end
writetable(table(NN(:), TTT(:), II(:), PL(:), TJ(:), eta(:), FW(:), 'VariableNames', ...
    ["n_rpm", "T_Nm", "I_A", "loss_W", "tj_C", "efficiency", "field_weakening"]), fullfile(res, "efficiency_map.csv"));
s.eta_max = max(eta(:)); [~, k] = max(eta(:)); s.eta_max_at = [NN(k) TTT(k)];
s.tj_max_C = max(TJ(:)); [~, k] = max(TJ(:)); s.tj_max_at = [NN(k) TTT(k)];
s.loss_max_W = max(PL(:));
s.eta_at_100Nm_2000rpm = eta(TT == 100, nn == 2000);
s.eta_at_50Nm_4000rpm = eta(TT == 50, nn == 4000);
s.eta_at_400Nm_1000rpm = eta(TT == 400, nn == 1000);
s.points_above_tj_limit = nnz(TJ(:) > P.sys.Tj_lim);
s.crosscheck_max_abs_diff_pct = max(abs(T.total_diff_pct));
inv.save_json(fullfile(res, "efficiency_summary.json"), s);
f = figure("Position", [0 0 1100 420]);
subplot(1,2,1); contourf(NN, TTT, 100*eta, [90 95 97 98 98.5 99 99.2 99.4 99.5 99.6 99.7], "ShowText", "on");
xlabel("n [rpm]"); ylabel("T [N m]"); title("Inverter efficiency [%] (datasheet-derived, T_j iterated)"); colorbar
subplot(1,2,2); contourf(NN, TTT, TJ, 12, "ShowText", "on"); xlabel("n [rpm]"); ylabel("T [N m]");
title(sprintf("Steady T_j [C], coolant %g C, R_{th,cf} %.2f K/W (assumed)", P.sys.Tcool, P.sys.Rth_cf)); colorbar
inv.save_fig(f, fullfile(fig, "efficiency_tj_map.png"));
end

% =========================================================================================
function stage_thermal(P, res, fig)
z = P.dev.thermal;
F = inv.foster_fit(z.t_s(:), z.zth_K_W(:), z.rth_jc_K_W.value);
s.foster_R_K_W = F.R; s.foster_tau_s = F.tau; s.foster_C_J_K = F.C; s.fit_rms_log_err = F.rms_log_err;
s.zth_fit_at_points = sum(F.R .* (1 - exp(-z.t_s(:) ./ F.tau)), 2);
% case-to-coolant as one RC with an assumed 1 s time constant
tau_cf = 1.0; Rcf = P.sys.Rth_cf;
s.tau_case_coolant_s_assumed = tau_cf;
% junction-temperature ripple of one (top) device vs electrical frequency at 250 A peak
fe_list = [0.5 1 2 5 10 20 50 100];
Ipk = P.mot.Imax; N = P.sys.N; fsw = P.sys.fsw; td = P.sys.td; Tc = P.sys.Tcool;
rows = [];
for fe = fe_list
    Tj = 100; R = [F.R Rcf]; tau = [F.tau tau_cf]; x = zeros(1, 4);
    dt = min(1/(fe*400), 2e-3); ncyc = max(3, ceil(5*tau_cf*fe)); nst = round(ncyc/(fe*dt));
    tjl = zeros(nst, 1); tt = (0:nst-1)*dt;
    for k = 1:nst
        th = 2*pi*fe*tt(k);
        i = Ipk*cos(th);
        Rds = inv.device("rds", P, Tj)/N;
        d = 0.5;                                     % low speed: duty ~ 0.5
        p = (d - td*fsw)*i^2*Rds/N;                  % per device (the channel conducts both ways)
        if i > 0
            [eon, eoff] = inv.esw(P, i/N, P.sys.Vdc, Tj, P.sys.Rg);
            p = p + fsw*(eon + eoff);
        else
            p = p + 2*td*fsw*inv.device("vsd", P, -i/N, Tj)*(-i)/N;
        end
        x = x.*exp(-dt./tau) + p*R.*(1 - exp(-dt./tau));   % Foster states, exact for a step-held loss
        Tj = Tc + sum(x);
        tjl(k) = Tj;
    end
    last = tt >= tt(end) - 1/fe;
    rows = [rows; fe max(tjl(last)) mean(tjl(last)) max(tjl(last)) - min(tjl(last))]; %#ok<AGROW>
end
T = array2table(rows, 'VariableNames', ["fe_Hz", "tj_peak_C", "tj_mean_C", "tj_ripple_K"]);
writetable(T, fullfile(res, "tj_ripple_vs_frequency.csv"));
s.tj_ripple = T;
% standstill: one phase holds its peak current, no averaging over the electrical cycle
Isc = [P.mot.Imax, inv.opsolve(P, P.mot.T_tested, 0).I]; tjs = zeros(1, 2);
for q = 1:2
    Tj = Tc;
    for k = 1:200
        [eon, eoff] = inv.esw(P, Isc(q)/N, P.sys.Vdc, Tj, P.sys.Rg);
        p = (0.5 - td*fsw)*Isc(q)^2*inv.device("rds", P, Tj)/N^2 + fsw*(eon + eoff);
        Tj = Tc + p*(sum(F.R) + Rcf);
    end
    tjs(q) = Tj;
end
s.standstill = struct("i_A", Isc, "tj_C", tjs);
inv.save_json(fullfile(res, "thermal_summary.json"), s);
f = figure("Position", [0 0 1000 360]);
subplot(1,2,1); tq = logspace(-6, 0, 200);
loglog(z.t_s, z.zth_K_W, "ko", tq, sum(F.R .* (1 - exp(-tq(:) ./ F.tau)), 2), "b-"); grid on
xlabel("t [s]"); ylabel("Z_{th,jc} [K/W]"); legend("Fig. 21 single pulse (read off plot)", "3-term Foster fit", "Location", "southeast");
subplot(1,2,2); semilogx(rows(:,1), rows(:,2), "o-", rows(:,1), rows(:,3), "s-"); grid on
xlabel("electrical frequency [Hz]"); ylabel("T_j [C]"); legend("peak", "mean", "Location", "northeast");
title(sprintf("One device, %g A peak phase current, coolant %g C", Ipk, Tc))
inv.save_fig(f, fullfile(fig, "thermal_foster_tj_ripple.png"));
end

% =========================================================================================
function stage_dclink(P, res, fig)
% analytic capacitor rms current (sinusoidal PWM with or without zero sequence, ripple-free load current)
icap = @(Irms, M, phi) Irms .* sqrt(2*M .* (sqrt(3)/(4*pi) + cos(phi).^2 .* (sqrt(3)/pi - 9*M/16)));
nn = 250:250:6000; TT = 20:20:P.mot.T_tested; best = struct("ic", 0); swing = struct("dq", 0);
for n = nn
    for T = TT
        op = inv.opsolve(P, T, n);
        if ~op.ok, continue; end
        Mi = op.V / (P.sys.Vdc/2);
        ic = icap(op.I/sqrt(2), Mi, op.phi);
        if ic > best.ic, best = struct("ic", ic, "n", n, "T", T, "M", Mi, "phi", op.phi, "I", op.I); end
        dqk = inv.charge_swing(P, op);
        if dqk > swing.dq, swing = struct("dq", dqk, "n", n, "T", T); end
    end
end
s.worst_case = best;
% the largest ripple voltage is at another point than the largest capacitor current: search the
% charge swing over the same map, then confirm that point with the switched simulation
s.swing_worst_case = struct("n", swing.n, "T", swing.T, "charge_swing_uC", swing.dq*1e6, "c_min_for_8V_pp_uF", swing.dq/8*1e6);
ow = inv.opsolve(P, swing.T, swing.n); few = swing.n/60*P.mot.p; ncw = max(2, ceil(0.02*few));
Rw = inv.sim_switched(P, struct("n_rpm", swing.n, "idq_fun", @(t) [ow.id ow.iq], "init", [ow.id ow.iq], "steady", true, ...
    "vdc_dyn", true, "tend", (ncw + 2)/few, "t_loss", 2/few, "fine", true, "Tj", 100));
s.swing_worst_case.vdc_ripple_pp_switched_V = ripple_pp(Rw.fine.t, Rw.fine.vdc, 1/P.sys.fsw);
% switched simulation at the worst-case point: (a) stiff bus -> capacitor current = i_dc - mean
op = inv.opsolve(P, best.T, best.n); fe = best.n/60*P.mot.p; ncyc = max(2, ceil(0.02*fe));
o = struct("n_rpm", best.n, "idq_fun", @(t) [op.id op.iq], "init", [op.id op.iq], "tend", (ncyc + 2)/fe, ...
    "t_loss", 2/fe, "fine", true, "Tj", 100);
R = inv.sim_switched(P, o);
t = R.fine.t; idc = R.fine.idc;
dt = [diff(t); 0];
m_idc = sum(idc .* dt)/sum(dt);
s.icap_rms_switched_A = sqrt(sum((idc - m_idc).^2 .* dt)/sum(dt));
s.icap_rms_analytic_A = best.ic;
s.idc_mean_A = m_idc;
% charge swing per switching period -> capacitance for a 1 % (8 V) peak-to-peak ripple
q = cumsum((idc - m_idc) .* dt);
Ts = 1/P.sys.fsw; nper = floor((t(end) - t(1))/Ts); dq = zeros(nper, 1);
for k = 1:nper
    sel = t >= t(1) + (k-1)*Ts & t < t(1) + k*Ts;
    dq(k) = max(q(sel)) - min(q(sel));
end
s.charge_swing_max_uC = max(dq)*1e6;
s.c_min_for_8V_pp_uF = max(dq)/8*1e6;
% (b) with the capacitor and battery impedance: ripple voltage with the chosen C
o.vdc_dyn = true; o.Vbat = P.sys.Vdc;
R2 = inv.sim_switched(P, o);
v = R2.fine.vdc; s.c_dc_uF = P.sys.Cdc*1e6;
s.vdc_ripple_pp_V = max(v) - min(v);
s.icap_rms_with_battery_A = sqrt(sum((R2.fine.icap - mean(R2.fine.icap)).^2 .* [diff(R2.fine.t); 0])/(R2.fine.t(end) - R2.fine.t(1)));
% analytic curves
Mv = linspace(0.05, 1.15, 60); f = figure("Position", [0 0 560 380]); hold on
for pf = [1 0.9 0.7 0.5 0]
    plot(Mv, icap(1, Mv, acos(pf)), "DisplayName", sprintf("cos\\phi = %.1f", pf));
end
plot(best.M, best.ic/(best.I/sqrt(2)), "ko", "DisplayName", "map worst case");
plot(best.M, s.icap_rms_switched_A/(best.I/sqrt(2)), "rx", "MarkerSize", 10, "DisplayName", "switched sim");
xlabel("M = V_{ph,pk} / (V_{dc}/2)"); ylabel("I_{C,rms} / I_{ph,rms}"); grid on; legend("Location", "southeast")
title("DC-link capacitor rms current")
inv.save_fig(f, fullfile(fig, "dclink_ripple.png"));
inv.save_json(fullfile(res, "dc_link_sizing.json"), s);
end

% =========================================================================================
function stage_npc(P, res, fig) %#ok<INUSD>
pts = [100 2000; 300 1500; 150 5000];
rows = [];
for q = 1:3
    op = inv.opsolve(P, pts(q,1), pts(q,2));
    A2 = inv.loss_analytic(P, op.I, P.sys.Vdc, 125);
    A3 = inv.loss_analytic(P, op.I, P.sys.Vdc, 125, struct("levels", 3));
    rows = [rows; pts(q,:) op.I A2.cond_W A2.sw_W + A2.diode_W A2.total_W 100*op.Pel/(op.Pel + A2.total_W) ...
        A3.cond_W A3.sw_W A3.total_W 100*op.Pel/(op.Pel + A3.total_W)]; %#ok<AGROW>
end
T = array2table(rows, 'VariableNames', ["T_Nm", "n_rpm", "I_A", "cond_2L_W", "sw_2L_W", "total_2L_W", "eta_2L_pct", ...
    "cond_3L_W", "sw_3L_W", "total_3L_W", "eta_3L_pct"]);
writetable(T, fullfile(res, "npc_trade_losses.csv"));
% one simulated point: 300 N m, 1500 rpm, both topologies in the switched model (Tj 125 C)
op = inv.opsolve(P, 300, 1500); fe = 1500/60*P.mot.p; ncyc = 4;
sim = struct();
for lv = [2 3]
    o = struct("n_rpm", 1500, "idq_fun", @(t) [op.id op.iq], "init", [op.id op.iq], "tend", (ncyc + 2)/fe, ...
        "t_loss", 2/fe, "fine", true, "Tj", 125, "levels", lv);
    R = inv.sim_switched(P, o);
    h = inv.fft_harm(R.fine.t, R.fine.ia, fe, ncyc);
    sim.("L" + lv) = struct("total_loss_W", R.loss.total_W, "cond_W", R.loss.cond_W, "sw_W", R.loss.sw_W, ...
        "current_thd_pct", 100*h.thd, "eta_pct", 100*R.loss.pout_W/(R.loss.pout_W + R.loss.total_W));
end
o2 = P.oth.C3M0015065K;
tab = struct( ...
    "topology", ["2-level", "3-level ANPC"], ...
    "device", ["C3M0016120K (1200 V, 16 mOhm)", "C3M0015065K (650 V, 15 mOhm)"], ...
    "switch_positions", [6 18], "devices_N3", [6*3 18*3], ...
    "isolated_gate_driver_channels", [6 18], ...
    "blocking_voltage_per_device_V", [P.sys.Vdc P.sys.Vdc/2], ...
    "rating_utilisation_pct", [100*P.sys.Vdc/1200 100*P.sys.Vdc/2/650], ...
    "rds_sum_per_phase_mohm_25C", [16/3 2*o2.rds_on_25C_ohm*1e3/3], ...
    "total_device_rth_parallel_paths", [6*3 18*3], ...
    "dc_link", ["one capacitor bank", "split bank + neutral-point balancing"]);
inv.save_json(fullfile(res, "npc_trade.json"), struct("table", tab, "simulated_point_300Nm_1500rpm", sim));
end

% =========================================================================================
function stage_faults(P, res, fig)
% F3: DC-link over-voltage after a contactor opening during regeneration
% operating point solved for 90 % of the bus voltage: the current loop keeps voltage margin
op = inv.opsolve(P, -150, 4000, 0.9*P.sys.Vdc);
assert(op.ok);
out = struct(); f = figure("Position", [0 0 1100 380]);
acts = ["none", "inhibit", "asc"];
for a = 1:3
    o = struct("n_rpm", 4000, "idq_fun", @(t) [op.id op.iq], "init", [op.id op.iq], "steady", true, "tend", 0.03, ...
        "vdc_dyn", true, "Vbat", P.sys.Vdc, "t_open", 0.01, "ov_action", acts(a), "Tj", 100);
    if acts(a) == "none", o.tend = 0.015; end      % the bus rises without limit: 5 ms shown
    R = inv.sim_switched(P, o);
    t = R.log.t;
    I = hypot(R.log.id, R.log.iq);
    pre = t >= 0.008 & t < 0.01; k12 = find(R.log.vdc > 1200, 1);
    out.(acts(a)) = struct("torque_before_fault_Nm", mean(R.log.Te(pre)), "i_before_fault_A", mean(I(pre)), ...
        "time_to_1200V_ms", iif(isempty(k12), nan, (t(min([k12 numel(t)])) - 0.01)*1e3), "vdc_peak_V", max(R.log.vdc), "trip_time_ms", (R.log.trip_time - 0.01)*1e3, ...
        "i_peak_after_trip_A", max(I(t >= 0.01)), "vdc_end_V", R.log.vdc(end), "i_end_A", I(end));
    subplot(1,3,1); hold on; plot(t*1e3, R.log.vdc, "DisplayName", acts(a));
    subplot(1,3,2); hold on; plot(t*1e3, I, "DisplayName", acts(a));
end
subplot(1,3,1); yline(P.sys.Vov, ":", "trip 900 V", "Color", [0.5 0.5 0.5], "LabelHorizontalAlignment", "left", "HandleVisibility", "off");
yline(1200, "r--", "V_{DS,max}", "HandleVisibility", "off"); grid on; legend("Location", "northwest");
xlabel("t [ms]"); ylabel("V_{dc} [V]"); title("Contactor opens at 10 ms, -150 N m at 4000 rpm")
subplot(1,3,2); grid on; xlabel("t [ms]"); ylabel("|i_{dq}| [A]"); legend("Location", "northwest");
out.F3_setup = "regenerating -150 N m at 4000 rpm in steady state, battery contactor opens at 10 ms, C_dc = 500 uF, OV trip 900 V sampled every PWM period";
% F4: loss of coolant flow at 300 N m / 1500 rpm, with and without temperature derating
z = P.dev.thermal; F = inv.foster_fit(z.t_s(:), z.zth_K_W(:), z.rth_jc_K_W.value);
op = inv.opsolve(P, 300, 1500);
dt = 0.01; tt = 0:dt:110; n50 = 6001; Rcf0 = P.sys.Rth_cf;
for der = [false true]
    x = zeros(1,4); Tj = P.sys.Tcool; Tntc = P.sys.Tcool; I = op.I; tj = zeros(size(tt)); il = tj; tn = tj;
    for k = 1:numel(tt)
        Rcf = Rcf0 * (1 + 5*(tt(k) >= 10));          % coolant-flow loss at 10 s: R_th,cf x6 (assumed)
        Tcool = P.sys.Tcool + 1.0*max(tt(k) - 10, 0); % coolant warming 1 K/s (assumed)
        if der
            % derating on a junction estimate (NTC near the devices + loss model): linear from 140 C to 160 C
            Test = Tntc + Pdev_est(P, I, Tntc) * z.rth_jc_K_W.value;
            I = op.I * min(1, max(0, (160 - Test)/20)) ;
        end
        L = inv.loss_analytic(P, I, P.sys.Vdc, min(Tj, 300));
        p = L.per_device_W;
        tauv = [F.tau 1.0]; Rv = [F.R Rcf];
        x = x.*exp(-dt./tauv) + p*Rv.*(1 - exp(-dt./tauv));
        Tj = Tcool + sum(x);
        Tntc = Tntc + (1 - exp(-dt/2.0))*((Tcool + x(4)) - Tntc);  % NTC on the cold plate near the case, 2 s lag (assumed)
        tj(k) = Tj; il(k) = I; tn(k) = Tntc;
    end
    nm = "derating_" + string(der);
    k175 = find(tj > 175, 1);
    k150 = find(tj > 150, 1);
    out.(nm) = struct("tj_max_first_50s_C", max(tj(1:n50)), "time_to_150C_after_fault_s", iif(isempty(k150), nan, tt(min([k150 numel(tt)])) - 10), ...
        "tj_end_of_run_C", tj(end), "coolant_end_of_run_C", Tcool, "time_to_175C_after_fault_s", iif(isempty(k175), nan, tt(min(k175, numel(tt))) - 10), ...
        "current_at_50s_A", il(n50), "tj_at_50s_C", tj(n50));
    subplot(1,3,3); hold on; plot(tt(1:n50), tj(1:n50), "DisplayName", "T_j, derating " + string(der));
    if der, plot(tt(1:n50), il(1:n50)/op.I*100, "--", "DisplayName", "current [% of request]"); end
end
% thermal-runaway loop gain dP/dTj * Rth at the operating point
Rth = z.rth_jc_K_W.value + Rcf0*6;
L1 = inv.loss_analytic(P, op.I, P.sys.Vdc, 150); L2 = inv.loss_analytic(P, op.I, P.sys.Vdc, 151);
out.F4_loop_gain_dP_dT_Rth = (L2.per_device_W - L1.per_device_W) * Rth;
out.F4_setup = "300 N m at 1500 rpm; at 10 s R_th,cf rises x6 and the coolant warms 1 K/s (assumed pump-failure profile)";
subplot(1,3,3); yline(175, "r--", "T_{j,max} 175 C", "HandleVisibility", "off"); grid on; xlabel("t [s]"); ylabel("[C] / [%]"); legend("Location", "northwest");
title("Coolant-flow loss at 10 s")
inv.save_fig(f, fullfile(fig, "faults_ov_overtemp.png"));
inv.save_json(fullfile(res, "faults_matlab.json"), out);
end

function v = ripple_pp(t, x, Ts)
% largest peak-to-peak value within one switching period (the slow LC response is left out)
k = floor((t - t(1))/Ts + 1e-9) + 1; v = 0;
for q = 1:max(k) - 1, y = x(k == q); v = max(v, max(y) - min(y)); end
end

function t = tset(fe)
% open-loop settling time: whole electrical cycles covering at least 0.25 s (stator L/R ~ 80 ms)
t = ceil(0.25*fe)/fe;
end

function p = Pdev_est(P, I, T)
L = inv.loss_analytic(P, I, P.sys.Vdc, T); p = L.per_device_W;
end

function v = iif(c, a, b)
if c, v = a; else, v = b; end
end

% =========================================================================================
function stage_p1(P, res, fig) %#ok<INUSD>
T = readtable(fullfile(inv.root(), "data", "p1_svpwm_vectors.csv"));
[d, sec, clp] = inv.svpwm(T.alpha', T.beta', T.vdc');
err = max(abs(d' - [T.da T.db T.dc]), [], "all");
s.n_vectors = height(T); s.max_abs_duty_diff = err;
s.sector_mismatches = nnz(sec' ~= T.sector); s.clip_mismatches = nnz(clp' ~= logical(T.clipped));
inv.save_json(fullfile(res, "p1_svpwm_crosscheck.json"), s);
end

% =========================================================================================
function stage_simscape(P, res, fig)
s = inv.simscape_crosscheck(P, fig);
inv.save_json(fullfile(res, "simscape_crosscheck.json"), s);
end
