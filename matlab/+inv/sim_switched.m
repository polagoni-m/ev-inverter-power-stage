function R = sim_switched(P, opt)
%SIM_SWITCHED Event-based switched simulation of a three-phase inverter driving the IPMSM.
%   Every PWM edge is resolved exactly: each PWM period is cut at the edge times of the three
%   legs (including dead time) and the motor equations are integrated with RK4 inside each
%   interval. Pole voltages include the MOSFET channel drop (R_DS(on)(Tj)/N), the body-diode
%   drop during dead time (direction set by the phase-current sign) and the actual DC-link
%   voltage. Switching energies are counted per hard-switched edge from the datasheet curves
%   (inv.esw), with the current at that instant.
%
%   The controller is a port of the structure of the P1 FOC (motor-controller-firmware,
%   branch foc): current sampled at the carrier valley, PI current loops designed by pole-zero
%   cancellation (kp = wc*L, ki = wc*Rs), back-calculation anti-windup, decoupling + back-EMF
%   feed-forward, d-priority circle limit at m_max*Vdc/sqrt(3), 1.5-sample angle advance,
%   min-max-injection SVPWM, one-period update delay, optional dead-time compensation
%   d += (td/Ts)*softsign(i).
%
%   opt fields (defaults in brackets):
%     tend [0.05], mod ["svpwm"] | "spwm", ctrl ["current"] | "open" | "speed"
%     n_rpm [2000] dyno speed, or n_fun(t) -> rpm; speed mode: rpm_fun(t), Tl_fun(t)
%     idq_fun(t) -> [id iq] (current mode), vdq [vd vq] (open loop, volts)
%     T_fun(t) -> torque request [N m] (current mode alternative: MTPA/FW references)
%     fw [false] voltage-feedback field weakening, bw_hz [1000], speed_bw_hz [10], decouple [true]
%     td [P.sys.td], dtcomp [false], Tj [100], ideal [false] (no device drops / losses)
%     levels [2] | 3 (ANPC with C3M0015065K, no dead time)
%     Vdc [P.sys.Vdc], vdc_dyn [false], Vbat, t_open [inf] contactor opening time
%     ov_action ["none"] | "asc" | "inhibit", Vov [P.sys.Vov]
%     init [id iq], steady [false] start the PI integrators, the first duties and the battery
%     current at the steady state of init (otherwise they start at zero / 50 %)
%     t_loss [0] start of the loss/log window, fine [false] fine logging
%     h_max [Ts/40]
if nargin < 2, opt = struct(); end
d = @(f, v) getdef(opt, f, v);
M = P.mot; S = P.sys;
fsw = d("fsw", S.fsw); Ts = 1/fsw;
tend = d("tend", 0.05); levels = d("levels", 2);
td = d("td", S.td); if levels == 3, td = 0; end
Tj = d("Tj", 100); ideal = d("ideal", false);
N = S.N; Rg = S.Rg;
if levels == 2
    Rpos = inv.device("rds", P, Tj) / N;            % per switch position
else
    o = P.oth.C3M0015065K;
    Rpos = 2 * (o.rds_on_25C_ohm + (o.rds_on_175C_ohm - o.rds_on_25C_ohm) * (Tj - 25) / 150) / N;
end
if ideal, Rpos = 0; end
modsel = d("mod", "svpwm"); ctrl = d("ctrl", "current");
mmax = S.m_max;
vdc = d("Vdc", S.Vdc); Vbat = d("Vbat", vdc); vdc_dyn = d("vdc_dyn", false);
t_open = d("t_open", inf); ov_action = d("ov_action", "none"); Vov = d("Vov", S.Vov);
Cdc = S.Cdc; Lb = S.Lbat; Rb = S.Rbat;
h_max = d("h_max", Ts/40);
fine = d("fine", false); t_loss = d("t_loss", 0);
% controller gains (P1 foc_design)
wc = 2*pi*d("bw_hz", 1000);
kp_d = wc*M.Ld; ki_d = wc*M.Rs; kp_q = wc*M.Lq; ki_q = wc*M.Rs;
kt = 1.5*M.p*M.lambda; ww = 2*pi*d("speed_bw_hz", 10);
kp_w = ww*M.J/kt; ki_w = kp_w*ww/4; speed_div = 10;
dtcomp = d("dtcomp", false); band = 2.0; decouple = d("decouple", true);
fw = d("fw", false);
i_blk = 1.0;      % [A] current band in which an inhibited leg floats (diode blocking)
blocked = false;  % all diodes off: pulses inhibited, currents gone, line EMF below the bus

% state
x0 = d("init", [0 0]);
id = x0(1); iq = x0(2); th = 0; ib_ = 0;
if isfield(opt, "rpm_fun"), wm = opt.rpm_fun(0)*pi/30; elseif isfield(opt, "n_fun"), wm = opt.n_fun(0)*pi/30;
else, wm = d("n_rpm", 2000)*pi/30; end
ibat = 0;
integ_d = 0; integ_q = 0; integ_w = 0; id_fw = 0;
duty = [0.5 0.5 0.5]; duty_next = duty; enable = true; asc = false; tripped = false; t_trip = nan;
vcmd = [0 0];
idr = 0; iqr = 0;
if d("steady", false)
    we0 = M.p*wm;
    integ_d = M.Rs*id; integ_q = M.Rs*iq;           % what the feed-forward terms leave to the integrators
    vcmd = [M.Rs*id - we0*M.Lq*iq, M.Rs*iq + we0*(M.Ld*id + M.lambda)];
    tho = th + 0.5*we0*Ts;                          % computed one period earlier with 1.5 periods of advance
    va_ = vcmd(1)*cos(tho) - vcmd(2)*sin(tho); vb_ = vcmd(1)*sin(tho) + vcmd(2)*cos(tho);
    if modsel == "svpwm", duty_next = inv.svpwm(va_, vb_, vdc).'; else, duty_next = inv.spwm(va_, vb_, vdc).'; end
    if levels == 3, duty_next = 2*duty_next - 1; end
    ibat = 1.5*(vcmd(1)*id + vcmd(2)*iq)/vdc;
end
nper = round(tend/Ts);
L = struct("t", zeros(nper,1), "id", 0, "iq", 0, "idr", 0, "iqr", 0, "vd", 0, "vq", 0, ...
    "ia", 0, "ib", 0, "ic", 0, "vdc", 0, "rpm", 0, "Te", 0, "m", 0, "da", 0, "db", 0, "dc", 0);
fn = fieldnames(L); for k = 2:numel(fn), L.(fn{k}) = zeros(nper,1); end
E = struct("cond", 0, "diode", 0, "on", 0, "off", 0, "pin", 0, "pout", 0, "T", 0);
if fine
    nfmax = nper * 60;
    F.t = zeros(nfmax,1); F.ia = F.t; F.ib = F.t; F.ic = F.t; F.vab = F.t; F.van = F.t; F.idc = F.t; F.icap = F.t; F.vdc = F.t;
    nf = 0;
end

for k = 1:nper
    tk = (k-1)*Ts;
    if tk >= t_open, ibat = 0; end
    % ---------------- controller (sample at the carrier valley) ----------------
    ce = cos(th); se = sin(th);
    [ia, ibb, ic] = dq2abc(id, iq, ce, se);
    we = M.p*wm;
    if isfield(opt, "n_fun") && ctrl ~= "speed", wm = opt.n_fun(tk)*pi/30; we = M.p*wm; end
    Te = 1.5*M.p*(M.lambda*iq + (M.Ld - M.Lq)*id*iq);
    vmax = mmax*vdc/sqrt(3);
    % protection: DC-link over-voltage (sampled once per period)
    if ~tripped && vdc > Vov && ov_action ~= "none"
        tripped = true; t_trip = tk;
        if ov_action == "asc", asc = true; else, enable = false; end
    end
    if ctrl == "open"
        vcmd = d("vdq", [0 0]);
    else
        if ctrl == "speed"
            if mod(k-1, speed_div) == 0
                ew = opt.rpm_fun(tk)*pi/30 - wm;
                u = kp_w*ew + integ_w;
                iqr_u = u; iqr = min(max(u, -M.Imax), M.Imax);
                integ_w = integ_w + ki_w*speed_div*Ts*ew + (iqr - iqr_u)*ki_w/kp_w*speed_div*Ts;
            end
            idr = mtpa_id(M, iqr);
        elseif isfield(opt, "T_fun")
            Tr = opt.T_fun(tk);
            iqr = Tr / (1.5*M.p*M.lambda);
            for it = 1:3, idr = mtpa_id(M, iqr); iqr = Tr / (1.5*M.p*(M.lambda + (M.Ld - M.Lq)*idr)); end
        else
            r = opt.idq_fun(tk); idr = r(1); iqr = r(2);
        end
        if fw
            vm = hypot(vcmd(1), vcmd(2));
            id_fw = min(0, id_fw + 2000*(0.95*vmax - vm)*Ts);    % [A/(V s)] integrator gain
            id_fw = max(id_fw, -M.Imax);
            idr = min(idr, idr + id_fw);
            idr = max(idr, -M.Imax);
            if ctrl ~= "speed" && isfield(opt, "T_fun")    % keep the torque request with the weakened i_d
                iqr = Tr / (1.5*M.p*(M.lambda + (M.Ld - M.Lq)*idr));
            end
            iqmax = sqrt(max(M.Imax^2 - idr^2, 0)); iqr = min(max(iqr, -iqmax), iqmax);
        end
        ed = idr - id; eq = iqr - iq;
        ffd = decouple*(-we*M.Lq*iq); ffq = decouple*(we*(M.Ld*id + M.lambda));
        ud = kp_d*ed + integ_d + ffd; uq = kp_q*eq + integ_q + ffq;
        [vdl, vql] = circle_dpri(ud, uq, vmax);
        % back-calculation anti-windup with k_aw = ki/kp (P1 default)
        integ_d = integ_d + ki_d*Ts*ed + (ki_d/kp_d)*Ts*(vdl - ud);
        integ_q = integ_q + ki_q*Ts*eq + (ki_q/kp_q)*Ts*(vql - uq);
        vcmd = [vdl vql];
    end
    tho = th + 1.5*we*Ts;
    co = cos(tho); so = sin(tho);
    va_ = vcmd(1)*co - vcmd(2)*so; vb_ = vcmd(1)*so + vcmd(2)*co;
    if levels == 2
        if modsel == "svpwm", dn = inv.svpwm(va_, vb_, vdc).'; else, dn = inv.spwm(va_, vb_, vdc).'; end
        if dtcomp
            dn = min(max(dn + (td/Ts)*max(min([ia ibb ic]/band, 1), -1), 0), 1);
        end
    else
        % 3-level: reference in units of Vdc/2 (min-max injection as above, then level mapping)
        if modsel == "svpwm", d2 = inv.svpwm(va_, vb_, vdc).'; else, d2 = inv.spwm(va_, vb_, vdc).'; end
        dn = 2*d2 - 1;                                   % -1..1
    end
    % apply the duties computed in the previous period (one-sample delay), as in P1
    duty = duty_next; duty_next = dn;

    % ---------------- log ----------------
    L.t(k) = tk; L.id(k) = id; L.iq(k) = iq; L.idr(k) = idr; L.iqr(k) = iqr;
    L.vd(k) = vcmd(1); L.vq(k) = vcmd(2); L.ia(k) = ia; L.ib(k) = ibb; L.ic(k) = ic;
    L.vdc(k) = vdc; L.rpm(k) = wm*30/pi; L.Te(k) = Te; L.m(k) = hypot(vcmd(1), vcmd(2))/(vdc/sqrt(3));
    L.da(k) = duty(1); L.db(k) = duty(2); L.dc(k) = duty(3);

    % ---------------- edges of this period ----------------
    if levels == 2
        % top on while carrier < duty (centre-aligned, valley at tk): off at tk + d*Ts/2,
        % back on at tk + Ts*(1 - d/2) (+ dead time); bottom on in between (after dead time)
        ev = zeros(0, 3);   % [time, leg, newstate] newstate: 1 top, 0 bottom, 2 dead
        st0 = zeros(1,3);
        for x = 1:3
            dx = duty(x);
            if ~enable
                st0(x) = 2;
            elseif asc
                st0(x) = 0;
            elseif dx >= 1 - 1e-9
                st0(x) = 1;
            elseif dx <= 1e-9
                st0(x) = 0;
            else
                st0(x) = 1;
                t1 = dx*Ts/2; t2 = Ts*(1 - dx/2);
                ev = [ev; t1 x 2; min(t1 + td, t2) x 0; t2 x 2; min(t2 + td, Ts) x 1]; %#ok<AGROW>
            end
        end
    else
        ev = zeros(0,3); st0 = zeros(1,3);
        for x = 1:3
            v = duty(x); a = abs(v);
            % v >= 0: levels {+1, 0}; v < 0: levels {-1, 0}; on-level while carrier < |v|
            if v >= 0, lon = 1; else, lon = -1; end
            if ~enable
                st0(x) = 9;                 % all four switches off
            elseif a >= 1 - 1e-9
                st0(x) = lon;
            elseif a <= 1e-9
                st0(x) = 0;
            else
                st0(x) = lon;
                ev = [ev; a*Ts/2 x 0; Ts*(1 - a/2) x lon]; %#ok<AGROW>
            end
        end
    end
    ev = sortrows(ev, 1);
    tb = [0; ev(:,1); Ts];
    st = st0;
    for s = 1:numel(tb)-1
        if s > 1
            x = ev(s-1, 2); new = ev(s-1, 3); old = st(x);
            % switching energy for hard-switched edges (2-level)
            if levels == 2 && ~ideal && tk >= t_loss
                [ia, ibb, ic] = dq2abc(id, iq, cos(th), sin(th)); ix = [ia ibb ic]; i0 = ix(x);
                if old == 1 && new == 2 && i0 > 0          % top turns off carrying current
                    [~, eoff] = inv.esw(P, i0/N, vdc, Tj, Rg); E.off = E.off + N*eoff;
                elseif old == 2 && new == 1 && i0 > 0      % top turns on against the bottom diode
                    [eon, ~] = inv.esw(P, i0/N, vdc, Tj, Rg); E.on = E.on + N*eon;
                elseif old == 0 && new == 2 && i0 < 0      % bottom turns off carrying current
                    [~, eoff] = inv.esw(P, -i0/N, vdc, Tj, Rg); E.off = E.off + N*eoff;
                elseif old == 2 && new == 0 && i0 < 0      % bottom turns on against the top diode
                    [eon, ~] = inv.esw(P, -i0/N, vdc, Tj, Rg); E.on = E.on + N*eon;
                end
            elseif levels == 3 && ~ideal && tk >= t_loss && new ~= old
                [ia, ibb, ic] = dq2abc(id, iq, cos(th), sin(th)); ix = [ia ibb ic]; i0 = abs(ix(x));
                o = P.oth.C3M0015065K;
                e = (o.eon_uJ + o.eoff_uJ)*1e-6/2 * (i0/N/o.test_A) * (vdc/2/o.test_V);
                E.on = E.on + N*e;          % half of (Eon+Eoff) per edge, linear in I and V
            end
            st(x) = new;
        end
        tseg = tb(s+1) - tb(s);
        if tseg <= 0, continue; end
        hm = h_max; if levels == 2 && ~enable, hm = min(hm, 0.25e-6); end    % stiff near zero current
        nsub = max(1, ceil(tseg/hm)); h = tseg/nsub;
        for j = 1:nsub
            xs = [id iq th wm vdc ibat];
            [k1, aux] = deriv(xs, st);
            k2 = deriv(xs + 0.5*h*k1, st);
            k3 = deriv(xs + 0.5*h*k2, st);
            k4 = deriv(xs + h*k3, st);
            xn = xs + h/6*(k1 + 2*k2 + 2*k3 + k4);
            if tk + tb(s) >= t_loss
                E.cond = E.cond + aux.pc*h; E.diode = E.diode + aux.pd*h;
                E.pin = E.pin + aux.vdc*aux.idc*h; E.pout = E.pout + aux.pel*h; E.T = E.T + h;
            end
            if fine && tk >= t_loss
                nf = nf + 1;
                F.t(nf) = tk + tb(s) + (j-1)*h; F.ia(nf) = aux.ia; F.ib(nf) = aux.ib; F.ic(nf) = aux.ic;
                F.vab(nf) = aux.vab; F.van(nf) = aux.van; F.idc(nf) = aux.idc; F.icap(nf) = aux.icap; F.vdc(nf) = vdc;
            end
            id = xn(1); iq = xn(2); th = xn(3); wm = xn(4); vdc = xn(5); ibat = xn(6);
            if levels == 2 && ~enable && ~blocked && sqrt(3)*abs(M.p*wm)*M.lambda < vdc
                [ia, ibb, ic] = dq2abc(id, iq, cos(th), sin(th));
                if max(abs([ia ibb ic])) < i_blk, blocked = true; id = 0; iq = 0; end
            end
        end
    end
    th = mod(th, 2*pi);
end
L.trip_time = t_trip;
R.log = L; R.opt = opt; R.Ts = Ts; R.E = E;
if E.T > 0
    R.loss.cond_W = E.cond/E.T; R.loss.diode_W = E.diode/E.T;
    R.loss.on_W = E.on/E.T; R.loss.off_W = E.off/E.T;
    R.loss.sw_W = (E.on + E.off)/E.T;
    R.loss.total_W = R.loss.cond_W + R.loss.diode_W + R.loss.sw_W;
    R.loss.pout_W = E.pout/E.T; R.loss.pin_W = E.pin/E.T;
end
if fine
    fnn = fieldnames(F); for q = 1:numel(fnn), F.(fnn{q}) = F.(fnn{q})(1:nf); end
    R.fine = F;
end

    % ------------------------------------------------------------------------------------
    function [dx, aux] = deriv(xs, stt)
        idl = xs(1); iql = xs(2); thl = xs(3); wml = xs(4); vdcl = xs(5); ibl = xs(6);
        c_ = cos(thl); s_ = sin(thl);
        [a1, b1, c1] = dq2abc(idl, iql, c_, s_);
        iv = [a1 b1 c1];
        vp = zeros(1,3); pc = 0; pd = 0; idc = 0;
        for xx = 1:3
            ii = iv(xx);
            if levels == 2
                switch stt(xx)
                    case 1
                        vp(xx) = vdcl - ii*Rpos; pc = pc + ii^2*Rpos; idc = idc + ii;
                    case 0
                        vp(xx) = -ii*Rpos; pc = pc + ii^2*Rpos;
                    otherwise   % dead time / pulses inhibited: body diodes
                        if ideal, vf = 0; else, vf = inv.device("vsd", P, ii/N, Tj); end
                        if ~enable
                            % pulses inhibited: a diode leg blocks at zero current, so its terminal floats
                            % between the rails; modelled as a linear transition over +-i_blk
                            sg = max(-1, min(1, ii/i_blk));
                            vp(xx) = vdcl/2*(1 - sg) - vf*sg; pd = pd + vf*sg*ii; idc = idc + ii*(1 - sg)/2;
                        elseif ii > 0
                            vp(xx) = -vf; pd = pd + vf*ii;
                        else
                            vp(xx) = vdcl + vf; pd = pd - vf*ii; idc = idc + ii;
                        end
                end
            else
                lv = stt(xx);
                if lv == 9
                    vf = 2*4.2*(1 - exp(-abs(ii)/N/2));    % two body diodes (table: 4.2 V at 27.9 A, 175 C)
                    if ii > 0, vp(xx) = -vdcl/2 - vf; else, vp(xx) = vdcl/2 + vf; idc = idc + ii; end
                    pd = pd + vf*abs(ii);
                else
                    vp(xx) = lv*vdcl/2 - ii*Rpos; pc = pc + ii^2*Rpos;
                    if lv == 1, idc = idc + ii; end
                end
            end
        end
        if blocked, idc = 0; pd = 0; end
        vn = sum(vp)/3; vph = vp - vn;
        val = (2*vph(1) - vph(2) - vph(3))/3; vbe = (vph(2) - vph(3))/sqrt(3);
        vdl_ = val*c_ + vbe*s_; vql_ = -val*s_ + vbe*c_;
        wel = M.p*wml;
        did = (vdl_ - M.Rs*idl + wel*M.Lq*iql)/M.Ld;
        diq = (vql_ - M.Rs*iql - wel*(M.Ld*idl + M.lambda))/M.Lq;
        if blocked, did = 0; diq = 0; end
        Tel = 1.5*M.p*(M.lambda*iql + (M.Ld - M.Lq)*idl*iql);
        if ctrl == "speed"
            dwm = (Tel - opt.Tl_fun(tk) - M.B*wml)/M.J;
        else
            dwm = 0;
        end
        if vdc_dyn
            if tk >= t_open, ibl = 0; dib = 0; else, dib = (Vbat - Rb*ibl - vdcl)/Lb; end
            dvdc = (ibl - idc)/Cdc;
        else
            dib = 0; dvdc = 0;
        end
        dx = [did diq wel dwm dvdc dib];
        if nargout > 1
            aux.pc = pc; aux.pd = pd; aux.idc = idc; aux.vdc = vdcl;
            aux.pel = 1.5*(vdl_*idl + vql_*iql);
            aux.ia = a1; aux.ib = b1; aux.ic = c1; aux.vab = vp(1) - vp(2); aux.van = vph(1);
            aux.icap = ibl - idc;      % meaningful only with vdc_dyn
        end
    end
end

function [a, b, c] = dq2abc(id, iq, ce, se)
al = id*ce - iq*se; be = id*se + iq*ce;
a = al; b = -0.5*al + sqrt(3)/2*be; c = -0.5*al - sqrt(3)/2*be;
end

function [vd, vq] = circle_dpri(vd, vq, vmax)
vd = min(max(vd, -vmax), vmax);
qm = sqrt(max(0, vmax^2 - vd^2));
vq = min(max(vq, -qm), qm);
end

function id = mtpa_id(M, iq)
dL = M.Lq - M.Ld;
id = M.lambda/(2*dL) - sqrt(M.lambda^2/(4*dL^2) + iq^2);
end

function v = getdef(s, f, v)
if isfield(s, f), v = s.(f); end
end
