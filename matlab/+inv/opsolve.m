function op = opsolve(P, T, n_rpm, Vdc)
%OPSOLVE Steady-state d/q operating point for torque T [N m] at n_rpm on bus Vdc.
%   Minimum-current solution (MTPA) subject to |i| <= Imax and |v| <= m_max*Vdc/sqrt(3)
%   (field weakening where the voltage limit binds). Linear (unsaturated) motor model.
%   op.ok = false if no point satisfies both limits.
if nargin < 4, Vdc = P.sys.Vdc; end
M = P.mot;
we = n_rpm * 2*pi/60 * M.p;
vmax = P.sys.m_max * Vdc / sqrt(3);
id = -linspace(0, M.Imax, 4001);
iq = T ./ (1.5 * M.p * (M.lambda + (M.Ld - M.Lq) * id));
vd = M.Rs*id - we*M.Lq*iq;
vq = M.Rs*iq + we*(M.Ld*id + M.lambda);
I = hypot(id, iq); V = hypot(vd, vq);
ok = (I <= M.Imax) & (V <= vmax) & (iq .* sign(T + eps) >= 0);
op = struct("ok", any(ok), "T", T, "n", n_rpm, "Vdc", Vdc, "we", we);
if ~any(ok)
    [~, k] = min(I + 1e3*max(V - vmax, 0));
else
    Ic = I; Ic(~ok) = inf; [~, k] = min(Ic);
end
op.id = id(k); op.iq = iq(k); op.vd = vd(k); op.vq = vq(k);
op.I = I(k); op.V = V(k);
op.m = op.V / (Vdc / sqrt(3));            % 1.0 = linear SVPWM limit
op.phi = atan2(op.vq, op.vd) - atan2(op.iq, op.id);   % voltage-current angle
op.pf = cos(op.phi);
op.Pel = 1.5 * (op.vd*op.id + op.vq*op.iq);           % electrical power into the motor
op.fw = op.ok && (op.id < -1) && (V(k) > 0.995*vmax);
end
