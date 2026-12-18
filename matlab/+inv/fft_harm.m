function h = fft_harm(t, x, f1, ncyc)
%FFT_HARM Harmonic amplitudes of x(t) over the last ncyc fundamental cycles.
%   x is resampled on a uniform grid by bin-averaging (exact for piecewise-constant
%   voltages, accurate for currents). h.f [Hz], h.A [peak], h.A1 fundamental,
%   h.thd: all non-fundamental content up to h.fmax (incl. switching sidebands) / A1,
%   h.thd_low: integer harmonics 2..50 / A1.
T = ncyc / f1;
t0 = t(end) - T;
nb = 2^nextpow2(round(T * 2e6));            % >= 2 MHz sample rate
edges = linspace(t0, t(end), nb + 1);
% cumulative integral of x (each logged value holds until the next log point)
ci = [0; cumsum(x(1:end-1) .* diff(t))];        % sample-and-hold between log points
[t, iu] = unique(t); ci = ci(iu);
F = interp1(t, ci, edges, "linear", "extrap");   % the last RK4 sub-step (< 2 us) is extrapolated
xb = diff(F) / (T / nb);
X = fft(xb - mean(xb)) / nb;
A = 2 * abs(X(1:nb/2));
f = (0:nb/2-1) / T;
k1 = ncyc + 1;
h.f = f(:); h.A = A(:);
h.A1 = A(k1);
h.fmax = min(f(end), 2e5);
other = (f <= h.fmax) & ((0:nb/2-1) ~= ncyc) & ((0:nb/2-1) > 0);
h.thd = sqrt(sum(A(other).^2)) / A(k1);          % all non-fundamental content up to fmax
low = (mod(0:nb/2-1, ncyc) == 0) & ((0:nb/2-1) > ncyc) & ((0:nb/2-1) <= 50*ncyc);
h.thd_low = sqrt(sum(A(low).^2)) / A(k1);        % integer harmonics 2..50 only
h.ph1 = angle(X(k1));
end
