function L = loss_analytic(P, Ipk, Vdc, Tj, opt)
%LOSS_ANALYTIC Averaged loss model of the 2-level SiC inverter for a sinusoidal phase
%   current of amplitude Ipk [A] (ripple neglected). Synchronous rectification: the channel
%   carries the current in both directions, so the leg conduction loss is i^2*R_DS(on)/N
%   whatever the modulation index and power factor; the body diode conducts only during the
%   2*td dead-time intervals per PWM period. Continuous PWM (SVPWM or SPWM): one hard turn-on
%   and one hard turn-off per leg per period, at the instantaneous current.
%   Returns per-inverter losses [W] and the loss of one device (equal top/bottom by symmetry).
%   opt.levels = 3 gives the ANPC variant with C3M0015065K (two devices in series in every
%   state, switching at Vdc/2, energies scaled linearly in I and V from the single table point).
if nargin < 5, opt = struct(); end
S = P.sys; N = S.N;
fsw = S.fsw; if isfield(opt, "fsw"), fsw = opt.fsw; end
td = S.td; if isfield(opt, "td"), td = opt.td; end
levels = 2; if isfield(opt, "levels"), levels = opt.levels; end
th = linspace(0, 2*pi, 721); th(end) = [];
i = Ipk * cos(th);                 % one leg over one electrical cycle
a = abs(i);
if levels == 2
    R = inv.device("rds", P, Tj) / N;
    vf = inv.device("vsd", P, a/N, Tj);
    pc_leg = mean((1 - 2*td*fsw) * i.^2 * R);
    pd_leg = mean(2*td*fsw * vf .* a);
    [eon, eoff] = inv.esw(P, a/N, Vdc, Tj, S.Rg);
    pon_leg = fsw * mean(N*eon); poff_leg = fsw * mean(N*eoff);
    ndev = 6*N;
else
    o = P.oth.C3M0015065K;
    R = 2 * (o.rds_on_25C_ohm + (o.rds_on_175C_ohm - o.rds_on_25C_ohm)*(Tj - 25)/150) / N;
    pc_leg = mean(i.^2 * R); pd_leg = 0;
    e = (o.eon_uJ + o.eoff_uJ)*1e-6 * (a/N/o.test_A) * (Vdc/2/o.test_V);
    pon_leg = fsw * mean(N*e) / 2; poff_leg = pon_leg;
    ndev = 18*N;
end
L.cond_W = 3*pc_leg; L.diode_W = 3*pd_leg; L.on_W = 3*pon_leg; L.off_W = 3*poff_leg;
L.sw_W = L.on_W + L.off_W;
L.total_W = L.cond_W + L.diode_W + L.sw_W;
L.ndev = ndev;
L.per_device_W = L.total_W / ndev;   % average over all devices (2-level: exact by symmetry)
end
