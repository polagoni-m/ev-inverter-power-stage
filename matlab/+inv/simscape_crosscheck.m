function s = simscape_crosscheck(P, figdir)
%SIMSCAPE_CROSSCHECK Closed-loop FOC on a Simscape Electrical switched inverter + PMSM block.
%   Builds models/inv_simscape_foc.slx programmatically: 800 V source, six MOSFET (Ideal,
%   Switching) blocks with R_DS(on)(100 C)/3 and a body diode, the Simscape Electrical PMSM
%   block with the motor parameters of data/motor_and_system.json, a speed source (dyno), and
%   the P1-style current controller in a MATLAB Function block (Ts = 1/fsw, carrier-valley
%   sampling, one-period update delay, 1.5-sample angle advance, min-max SVPWM). No dead time.
%   The same operating point is run in inv.sim_switched with td = 0 and the results compared.
%
%   STATUS: NOT WORKING. The model diverges at t = 0 (non-physical phase currents from the
%   first controller sample on) while the rotor speed is correct. Likely causes: the PMSM
%   block's initial-current settings or its electrical connections (phase splitter / current
%   sensors). Kept as the attempted implementation; no results from it are used.
M = P.mot; S = P.sys; Ts = 1/S.fsw;
T = 100; n = 2000;
op = inv.opsolve(P, T, n);
mdl = "inv_simscape_foc";
build(P, mdl, op, n);
outDir = fullfile(inv.root(), "models"); if ~isfolder(outDir), mkdir(outDir); end
save_system(mdl, fullfile(outDir, mdl + ".slx"));
fe = n/60*M.p; ncyc = 4; tend = 0.03 + ncyc/fe;
set_param(mdl, "StopTime", num2str(tend));
t0 = tic; out = sim(mdl); s.sim_time_s = toc(t0);
t = out.tout; ia = out.get("ia_ws"); ib = out.get("ib_ws");
ia = ia(:); ib = ib(:);
h = inv.fft_harm(t, ia, fe, ncyc);
idq = squeeze(out.get("idq_ws")); if size(idq, 2) ~= 2, idq = idq.'; end
tq = (0:size(idq, 1) - 1).' * Ts; selq = tq > tend - ncyc/fe;
sel = t > tend - ncyc/fe;
s.simscape = struct("I1_A", h.A1, "current_thd_pct", 100*h.thd, "id_mean_A", mean(idq(selq, 1)), ...
    "iq_mean_A", mean(idq(selq, 2)), "cond_loss_W", ...
    trapz(t(sel), (ia(sel).^2 + ib(sel).^2 + (ia(sel) + ib(sel)).^2)) / (t(find(sel, 1, "last")) - t(find(sel, 1))) ...
    * inv.device("rds", P, 100)/S.N);
o = struct("n_rpm", n, "idq_fun", @(tt) [op.id op.iq], "init", [op.id op.iq], "tend", tend, ...
    "t_loss", tend - ncyc/fe, "fine", true, "Tj", 100, "td", 0);
R = inv.sim_switched(P, o);
h2 = inv.fft_harm(R.fine.t, R.fine.ia, fe, ncyc);
s.event_model = struct("I1_A", h2.A1, "current_thd_pct", 100*h2.thd, ...
    "id_mean_A", mean(R.log.id(R.log.t > tend - ncyc/fe)), "iq_mean_A", mean(R.log.iq(R.log.t > tend - ncyc/fe)), ...
    "cond_loss_W", R.loss.cond_W);
s.operating_point = struct("T_Nm", T, "n_rpm", n, "id_ref_A", op.id, "iq_ref_A", op.iq, "I_ref_A", op.I);
s.I1_diff_pct = 100*(s.simscape.I1_A/s.event_model.I1_A - 1);
f = figure("Position", [0 0 900 330]);
w = t > tend - 2/fe;
plot((t(w) - t(find(w, 1)))*1e3, ia(w), "b-"); hold on
w2 = R.fine.t > tend - 2/fe;
plot((R.fine.t(w2) - R.fine.t(find(w2, 1)))*1e3, R.fine.ia(w2), "r--");
grid on; xlabel("t [ms]"); ylabel("i_a [A]");
legend(sprintf("Simscape Electrical (THD %.2f %%)", s.simscape.current_thd_pct), ...
    sprintf("event-based model (THD %.2f %%)", s.event_model.current_thd_pct));
title(sprintf("Closed-loop FOC on a switched inverter, %g N m at %g rpm, 800 V, 20 kHz", T, n));
inv.save_fig(f, fullfile(figdir, "simscape_vs_event_model.png"));
close_system(mdl, 0);
end

% -----------------------------------------------------------------------------------------
function build(P, mdl, op, n)
M = P.mot; S = P.sys; Ts = 1/S.fsw;
if bdIsLoaded(mdl), close_system(mdl, 0); end
new_system(mdl); load_system("ee_lib"); load_system("fl_lib"); load_system("nesl_utility"); load_system("simulink");
nl = newline;
A = @(src, name, varargin) add_block(src, mdl + "/" + name, varargin{:});
ph = @(b) get_param(mdl + "/" + b, "PortHandles");
ln = @(a, b) add_line(mdl, a, b, "autorouting", "off");
mos = findlib("ee_lib", ["MOSFET", "Ideal", "Switching"]);
pmsm = findlib("ee_lib", "Permanent Magnet/PMSM", true);
split = findlib("ee_lib", "Phase Splitter");
wsrc = findlib("fl_lib", ["Ideal Angular Velocity", "Source"]);
msens = findlib("fl_lib", ["Ideal Rotational", "Motion Sensor"]);
mref = findlib("fl_lib", ["Mechanical", "Rotational Reference"]);
A("nesl_utility/Solver" + nl + "Configuration", "Solver");
A("fl_lib/Electrical/Electrical Elements/Electrical Reference", "Gnd");
A("fl_lib/Electrical/Electrical Sources/DC Voltage Source", "Vdc", "v0", num2str(S.Vdc));
Rds = inv.device("rds", P, 100)/S.N;
vf0 = 4.43; ron_d = 0.0155/S.N;
legs = ["a", "b", "c"];
for x = legs
    for sw = ["H", "L"]
        A(mos, "M" + sw + x, "Rds", num2str(Rds), "Vth", "0.5", "diode_Vf", num2str(vf0), "diode_Ron", num2str(ron_d));
        A("nesl_utility/Simulink-PS" + nl + "Converter", "G" + sw + x);
        ln(ph("G" + sw + x).RConn(1), ph("M" + sw + x).LConn(1));
    end
    A("fl_lib/Electrical/Electrical Sensors/Current Sensor", "I" + x);
    ln(ph("MH" + x).RConn(2), ph("ML" + x).RConn(1));          % H source -> L drain (midpoint)
    ln(ph("MH" + x).RConn(1), ph("Vdc").LConn(1));             % H drain -> +
    ln(ph("ML" + x).RConn(2), ph("Gnd").LConn(1));             % L source -> -
    ln(ph("MH" + x).RConn(2), ph("I" + x).LConn(1));
    A("nesl_utility/PS-Simulink" + nl + "Converter", "O" + x);
    ln(ph("I" + x).RConn(1), ph("O" + x).LConn(1));
end
ln(ph("Vdc").RConn(1), ph("Gnd").LConn(1)); ln(ph("Solver").RConn(1), ph("Gnd").LConn(1));
A(split, "Split");
A(pmsm, "PMSM", "nPolePairs", num2str(M.p), "pm_flux_linkage", num2str(M.lambda), "Ld", num2str(M.Ld), ...
    "Lq", num2str(M.Lq), "L0", num2str(M.Ld), "Rs", num2str(M.Rs), "i_d", num2str(op.id), "i_q", num2str(op.iq));
set_param(mdl + "/PMSM", "angular_velocity", num2str(n*pi/30));
try, set_param(mdl + "/PMSM", "angular_velocity_unit", "rad/s"); catch, end
try, set_param(mdl + "/PMSM", "angular_velocity_priority", "None", "i_d_priority", "None", "i_q_priority", "None"); catch, end
ln(ph("Split").LConn(1), ph("PMSM").LConn(1));
for k = 1:3, ln(ph("I" + legs(k)).RConn(2), ph("Split").RConn(k)); end
A(wsrc, "Speed"); A(mref, "MRef"); A(msens, "Sensor");
A("fl_lib/Physical Signals/Sources/PS Constant", "W", "constant", num2str(n*pi/30));
ln(ph("W").RConn(1), ph("Speed").RConn(1));                % velocity input
% speed source: LConn(1) = R (driven), RConn(2) = C; sensor: LConn(1) = R, RConn = [C W A]
% PMSM: RConn(1) = C (case), RConn(2) = R (rotor)
ln(ph("Speed").LConn(1), ph("PMSM").RConn(2)); ln(ph("Speed").RConn(2), ph("MRef").LConn(1));
ln(ph("PMSM").RConn(1), ph("MRef").LConn(1));
ln(ph("Sensor").LConn(1), ph("PMSM").RConn(2)); ln(ph("Sensor").RConn(1), ph("MRef").LConn(1));
A("nesl_utility/PS-Simulink" + nl + "Converter", "Oth");
ln(ph("Sensor").RConn(3), ph("Oth").LConn(1));            % rotor angle [rad]
% controller
A("simulink/User-Defined Functions/MATLAB Function", "FOC");
code = controller_code(P);
rt = sfroot; ch = rt.find("-isa", "Stateflow.EMChart", "Path", char(mdl + "/FOC"));
ch.Script = code;
A("simulink/Signal Routing/Mux", "Mux", "Inputs", "3");
A("simulink/Discrete/Zero-Order Hold", "ZOH", "SampleTime", num2str(Ts));
ln(ph("Oa").Outport(1), ph("Mux").Inport(1)); ln(ph("Ob").Outport(1), ph("Mux").Inport(2));
ln(ph("Oth").Outport(1), ph("Mux").Inport(3));
ln(ph("Mux").Outport(1), ph("ZOH").Inport(1)); ln(ph("ZOH").Outport(1), ph("FOC").Inport(1));
A("simulink/Sources/Repeating Sequence", "Carrier", "rep_seq_t", sprintf("[0 %g %g]", Ts/2, Ts), "rep_seq_y", "[0 1 0]");
A("simulink/Signal Routing/Demux", "Dmx", "Outputs", "3");
A("simulink/Discrete/Unit Delay", "Delay", "SampleTime", num2str(Ts), "InitialCondition", "[0.5;0.5;0.5]");
ln(ph("FOC").Outport(1), ph("Delay").Inport(1)); ln(ph("Delay").Outport(1), ph("Dmx").Inport(1));
for k = 1:3
    x = legs(k);
    A("simulink/Logic and Bit Operations/Relational Operator", "Cmp" + x, "Operator", ">");
    A("simulink/Signal Attributes/Data Type Conversion", "Dt" + x, "OutDataTypeStr", "double");
    A("simulink/Math Operations/Bias", "Inv" + x, "Bias", "1");
    A("simulink/Math Operations/Gain", "Neg" + x, "Gain", "-1");
    ln(ph("Dmx").Outport(k), ph("Cmp" + x).Inport(1)); ln(ph("Carrier").Outport(1), ph("Cmp" + x).Inport(2));
    ln(ph("Cmp" + x).Outport(1), ph("Dt" + x).Inport(1));
    ln(ph("Dt" + x).Outport(1), ph("GH" + x).Inport(1));
    ln(ph("Dt" + x).Outport(1), ph("Neg" + x).Inport(1)); ln(ph("Neg" + x).Outport(1), ph("Inv" + x).Inport(1));
    ln(ph("Inv" + x).Outport(1), ph("GL" + x).Inport(1));
end
A("simulink/Sinks/To Workspace", "Wia", "VariableName", "ia_ws", "SaveFormat", "Array");
A("simulink/Sinks/To Workspace", "Wib", "VariableName", "ib_ws", "SaveFormat", "Array");
A("simulink/Sinks/To Workspace", "Widq", "VariableName", "idq_ws", "SaveFormat", "Array", "SampleTime", num2str(Ts));
ln(ph("Oa").Outport(1), ph("Wia").Inport(1)); ln(ph("Ob").Outport(1), ph("Wib").Inport(1));
ln(ph("FOC").Outport(2), ph("Widq").Inport(1));
set_param(mdl, "Solver", "ode23t", "MaxStep", "5e-7", "RelTol", "1e-4", "ReturnWorkspaceOutputs", "on");
end

function code = controller_code(P)
M = P.mot; S = P.sys; Ts = 1/S.fsw; wc = 2*pi*1000;
op = inv.opsolve(P, 100, 2000);
code = strjoin([
"function [d, idq] = FOC(u)"
"% P1-style current controller (see inv.sim_switched): u = [ia ib theta_mech]"
"persistent integ_d integ_q"
"if isempty(integ_d), integ_d = 0; integ_q = 0; end"
sprintf("p = %d; Ld = %.10g; Lq = %.10g; lam = %.10g; Rs = %.10g; Ts = %.10g; vdc = %g; we = %.10g;", ...
    M.p, M.Ld, M.Lq, M.lambda, M.Rs, Ts, S.Vdc, 2000*pi/30*M.p)
sprintf("idr = %.10g; iqr = %.10g; kpd = %.10g; kpq = %.10g; ki = %.10g; mmax = %g;", op.id, op.iq, wc*M.Ld, wc*M.Lq, wc*M.Rs, S.m_max)
"ia = u(1); ib = u(2); th = p*u(3);"
"al = ia; be = (ia + 2*ib)/sqrt(3);"
"c = cos(th); s = sin(th);"
"id = al*c + be*s; iq = -al*s + be*c;"
"vmax = mmax*vdc/sqrt(3);"
"ed = idr - id; eq = iqr - iq;"
"ud = kpd*ed + integ_d - we*Lq*iq; uq = kpq*eq + integ_q + we*(Ld*id + lam);"
"vd = min(max(ud, -vmax), vmax); qm = sqrt(max(0, vmax^2 - vd^2)); vq = min(max(uq, -qm), qm);"
"integ_d = integ_d + ki*Ts*ed + (ki/kpd)*Ts*(vd - ud);"
"integ_q = integ_q + ki*Ts*eq + (ki/kpq)*Ts*(vq - uq);"
"tho = th + 1.5*we*Ts; co = cos(tho); so = sin(tho);"
"va = vd*co - vq*so; vb = vd*so + vq*co;"
"pa = [va; -0.5*va + sqrt(3)/2*vb; -0.5*va - sqrt(3)/2*vb];"
"v0 = -0.5*(max(pa) + min(pa));"
"dn = min(max(0.5 + (pa + v0)/vdc, 0), 1);"
"d = dn;   % the one-period update delay is the Unit Delay block after this function"
"idq = [id; iq];"
"end"], newline);
end

function p = findlib(lib, pat, exact)
if nargin < 3, exact = false; end
b = find_system(lib, "LookUnderMasks", "all", "FollowLinks", "on", "SearchDepth", 5);
c = strrep(string(b), newline, " ");
c2 = regexprep(c, "\s+", "");
if exact
    k = find(endsWith(c2, regexprep(pat, "\s+", "")), 1);
else
    k = find(all(cell2mat(arrayfun(@(q) contains(c2, regexprep(q, "\s+", "")), pat, "UniformOutput", false)), 2), 1);
end
if isempty(k), error("inv:findlib", "block %s not found in %s", strjoin(pat), lib); end
p = b{k};
end
