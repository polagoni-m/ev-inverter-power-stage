function [Eon, Eoff] = esw(P, I, V, Tj, Rg)
%ESW Datasheet-derived turn-on / turn-off energy [J] of one C3M0016120K. See inv.device.
c = inv.device("esw", P, I, V, Tj, Rg);
Eon = c{1}; Eoff = c{2};
end
