function [d, sector, clipped, m] = svpwm(valpha, vbeta, vdc)
%SVPWM Space-vector PWM by min-max (common-mode) injection, a line-by-line port of
%   foc_svpwm() in the P1 motor-controller-firmware repository (lib/foc/src/foc_math.c,
%   branch foc, commit d006697). Duties are high-side on-time fractions in [0, 1].
%   A request outside the hexagon is scaled back onto its edge along its own angle.
%   Vectorised over columns: valpha, vbeta are 1xN, d is 3xN.
valpha = valpha(:).'; vbeta = vbeta(:).';
sector = inv.sector(valpha, vbeta);
m = sqrt(valpha.^2 + vbeta.^2) * sqrt(3) ./ vdc;
p = [valpha; -0.5*valpha + sqrt(3)/2*vbeta; -0.5*valpha - sqrt(3)/2*vbeta];
vmax = max(p, [], 1); vmin = min(p, [], 1);
span = vmax - vmin;
clipped = span > vdc;
vdcv = vdc .* ones(size(span));
k = ones(size(span)); k(clipped) = vdcv(clipped) ./ span(clipped);
p = p .* k; vmax = vmax .* k; vmin = vmin .* k;
v0 = -0.5 * (vmax + vmin);
d = min(max(0.5 + (p + v0) ./ vdc, 0), 1);
end
