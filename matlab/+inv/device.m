function out = device(what, P, varargin)
%DEVICE Datasheet-derived C3M0016120K characteristics (per single device).
%   R   = inv.device("rds", P, Tj)              on-resistance [ohm], VGS = 15 V (Fig. 6 + table)
%   V   = inv.device("vsd", P, I, Tj)           body-diode drop [V] at VGS = -4 V (Fig. 9 + table)
%   [Eon, Eoff] = inv.device("esw", P, I, V, Tj, Rg)  switching energies [J]
%
%   Switching energy model (all factors from the datasheet):
%     E(I, V, Tj, Rg) = E800(I) * (V/800)^kv * kT(Tj) * kR(Rg)
%     E800(I): Fig. 24 curve (800 V, 25 C, 2.5 ohm, FWD = C3M0016120K body diode), pchip in I,
%              linear through the origin below 20 A, linear extrapolation above 150 A
%     kv:      fitted to Fig. 23 (600 V) vs Fig. 24 (800 V)
%     kT:      linear between Fig. 26 values at 25 C and 175 C (80 A)
%     kR:      Fig. 25 ratio E(Rg)/E(2.5 ohm) at 80 A
switch what
    case "rds"
        d = P.dev.rds_on_vs_tj;
        out = interp1(d.tj_C, d.rds_mohm, varargin{1}, "pchip", "extrap") * 1e-3;
    case "vsd"
        I = abs(varargin{1}); Tj = varargin{2};
        d = P.dev.body_diode;
        c = polyfit(d.isd_A, d.vsd_V, 1);             % 25 C line, ~4.43 V + 15.5 mohm * I
        dT = (d.vsd_40A_175C_V.value - d.vsd_40A_25C_V.value) / 150 * (Tj - 25);
        v0 = max(c(2) + dT, 0.5);
        % below a few amperes the junction turns on gradually: blend to 0 at 0 A
        out = (v0 .* (1 - exp(-I / 2)) + c(1) * I);
    case "esw"
        [I, V, Tj, Rg] = varargin{:};
        I = abs(I);
        d = P.dev.switching_energy_vs_id;
        e_on = interpE(d.id_A, d.eon_800V_mJ, I) * 1e-3;
        e_off = interpE(d.id_A, d.eoff_800V_mJ, I) * 1e-3;
        kvon = (V / 800) .^ P.dev.kv_on;
        kvoff = (V / 800) .^ P.dev.kv_off;
        t = P.dev.switching_energy_vs_tj;
        kTon = 1 + (t.eon_mJ(2) / t.eon_mJ(1) - 1) * (Tj - 25) / 150;
        kToff = 1 + (t.eoff_mJ(2) / t.eoff_mJ(1) - 1) * (Tj - 25) / 150;
        r = P.dev.switching_energy_vs_rg;
        kRon = interp1(r.rg_ext_ohm, r.eon_mJ / r.eon_mJ(1), Rg, "linear", "extrap");
        kRoff = interp1(r.rg_ext_ohm, r.eoff_mJ / r.eoff_mJ(1), Rg, "linear", "extrap");
        out = {e_on .* kvon .* kTon .* kRon, e_off .* kvoff .* kToff .* kRoff};
    otherwise
        error("inv:device", "unknown quantity %s", what);
end
end

function e = interpE(id, E, I)
id = id(:); E = E(:);
e = zeros(size(I));
lo = I < id(1); hi = I > id(end); mid = ~lo & ~hi;
e(mid) = interp1(id, E, I(mid), "pchip");
e(lo) = E(1) * I(lo) / id(1);
s = (E(end) - E(end-1)) / (id(end) - id(end-1));
e(hi) = E(end) + s * (I(hi) - id(end));
end
