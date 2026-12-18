function d = spwm(valpha, vbeta, vdc)
%SPWM Sinusoidal (carrier-based, no zero-sequence injection) duties, 3xN, clipped to [0, 1].
valpha = valpha(:).'; vbeta = vbeta(:).';
p = [valpha; -0.5*valpha + sqrt(3)/2*vbeta; -0.5*valpha - sqrt(3)/2*vbeta];
d = min(max(0.5 + p ./ vdc, 0), 1);
end
