function F = foster_fit(t, Z, Rth)
%FOSTER_FIT Three-term Foster network Zth(t) = sum R_i (1 - exp(-t/tau_i)) fitted in
%   log space to datasheet points (t, Z), with sum(R_i) = Rth enforced.
f = @(x) model(x, t, Rth);
cost = @(x) sum((log(f(x)) - log(Z(:))).^2);
x0 = [log(0.03) log(0.08) log(1e-4) log(1e-3) log(2e-2)];
opts = optimset("MaxFunEvals", 2e4, "MaxIter", 2e4, "TolX", 1e-10, "TolFun", 1e-12);
x = fminsearch(cost, x0, opts);
x = fminsearch(cost, x, opts);
[~, R, tau] = model(x, t, Rth);
F.R = R; F.tau = tau; F.C = tau ./ R;
F.rms_log_err = sqrt(cost(x)/numel(Z));
end

function [z, R, tau] = model(x, t, Rth)
R1 = exp(x(1)); R2 = exp(x(2)); R3 = Rth - R1 - R2;
tau = exp(x(3:5));
R = [R1 R2 R3];
if R3 <= 0, z = ones(size(t(:))) * 1e3; return; end
z = sum(R .* (1 - exp(-t(:) ./ tau)), 2);
end
