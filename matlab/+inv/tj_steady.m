function [Tj, L] = tj_steady(P, Ipk, Vdc, opt)
%TJ_STEADY Junction temperature with temperature-dependent losses (fixed-point iteration).
%   Tj = Tcool + P_device * (Rth_jc + Rth_cf); R_DS(on) and Eon/Eoff follow Tj.
%   Tj = inf if the iteration diverges (no thermal equilibrium below 400 C).
if nargin < 4, opt = struct(); end
S = P.sys;
Rth = P.dev.thermal.rth_jc_K_W.value + S.Rth_cf;
if isfield(opt, "Rth_cf"), Rth = P.dev.thermal.rth_jc_K_W.value + opt.Rth_cf; end
Tc = S.Tcool; if isfield(opt, "Tcool"), Tc = opt.Tcool; end
Tj = Tc + 20;
for it = 1:200
    L = inv.loss_analytic(P, Ipk, Vdc, Tj, opt);
    Tn = Tc + L.per_device_W * Rth;
    if abs(Tn - Tj) < 1e-3, Tj = Tn; return; end
    Tj = 0.5*Tj + 0.5*Tn;
    if Tj > 400, Tj = inf; return; end
end
end
