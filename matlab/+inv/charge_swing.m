function dq = charge_swing(P, op)
%CHARGE_SWING Largest DC-link charge swing [C] per switching period at a steady operating point.
%   Quasi-static: sinusoidal phase currents, SVPWM duties held over one centre-aligned period,
%   constant battery current. The swing divided by C_dc is the peak-to-peak ripple voltage.
Ts = 1/P.sys.fsw; dq = 0;
for th = linspace(0, pi/3, 61)
    c = cos(th); s = sin(th);
    al = op.id*c - op.iq*s; be = op.id*s + op.iq*c;
    i = [al, -al/2 + sqrt(3)/2*be, -al/2 - sqrt(3)/2*be];
    d = inv.svpwm(op.vd*c - op.vq*s, op.vd*s + op.vq*c, P.sys.Vdc).';
    e = sort([0, d*Ts/2, Ts/2]);                      % half period; the other half mirrors it
    tm = (e(1:end-1) + e(2:end))/2; idc = zeros(1, numel(tm));
    for k = 1:numel(tm), idc(k) = sum(i(tm(k) < d*Ts/2)); end
    h = diff(e); im = sum(idc.*h)/(Ts/2);
    q = [0, cumsum((idc - im).*h)];                   % returns to zero at Ts/2, then mirrors with the sign changed
    dq = max(dq, max([q, -q]) - min([q, -q]));
end
end
