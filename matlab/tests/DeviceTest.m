classdef DeviceTest < matlab.unittest.TestCase
    % Datasheet-derived device model reproduces the C3M0016120K data sheet values.
    properties
        P
    end
    methods (TestClassSetup)
        function load(tc), tc.P = inv.params(); end
    end
    methods (Test)
        function rdsTableValues(tc)
            tc.verifyEqual(inv.device("rds", tc.P, 25), 0.016, "AbsTol", 1e-6);
            tc.verifyEqual(inv.device("rds", tc.P, 175), 0.029, "AbsTol", 1e-6);
        end
        function rdsRisesWithTemperature(tc)
            r = inv.device("rds", tc.P, 25:25:175);
            tc.verifyTrue(all(diff(r) > 0));
        end
        function energyAtFig24Point(tc)
            [eon, eoff] = inv.esw(tc.P, 80, 800, 25, 2.5);
            tc.verifyEqual(eon*1e3, 1.66, "AbsTol", 1e-9);
            tc.verifyEqual(eoff*1e3, 0.66, "AbsTol", 1e-9);
        end
        function energyAt175CMatchesTable(tc)
            % Fig. 26: Eon 2.552 mJ, Eoff 0.788 mJ at 80 A, 800 V, 175 C
            [eon, eoff] = inv.esw(tc.P, 80, 800, 175, 2.5);
            tc.verifyEqual(eon*1e3, 2.552, "RelTol", 0.03);
            tc.verifyEqual(eoff*1e3, 0.788, "RelTol", 0.04);
        end
        function energyVsRgMatchesFig25(tc)
            d = tc.P.dev.switching_energy_vs_rg;
            [eon, eoff] = inv.esw(tc.P, 80, 800, 25, d.rg_ext_ohm(end));
            tc.verifyEqual(eon*1e3, 1.66*d.eon_mJ(end)/d.eon_mJ(1), "RelTol", 1e-9);
            tc.verifyEqual(eoff*1e3, 0.66*d.eoff_mJ(end)/d.eoff_mJ(1), "RelTol", 1e-9);
        end
        function voltageExponentReproduces600V(tc)
            d = tc.P.dev.switching_energy_vs_id;
            [eon, eoff] = inv.esw(tc.P, d.id600_A(:), 600, 25, 2.5);
            tc.verifyLessThan(max(abs(eon*1e3 ./ d.eon_600V_mJ(:) - 1)), 0.05);
            tc.verifyLessThan(max(abs(eoff*1e3 ./ d.eoff_600V_mJ(:) - 1)), 0.10);
        end
        function bodyDiodeNearTable(tc)
            % linear fit to the Fig. 9 curve (50-250 A) reads 0.23 V (about 5 %) above the 40 A
            % table values; the diode conducts only during the dead time, so this is accepted
            tc.verifyEqual(inv.device("vsd", tc.P, 40, 25), 4.9, "RelTol", 0.06);
            tc.verifyEqual(inv.device("vsd", tc.P, 40, 175), 4.4, "RelTol", 0.06);
        end
        function fosterFitSumsToRthjc(tc)
            z = tc.P.dev.thermal;
            F = inv.foster_fit(z.t_s(:), z.zth_K_W(:), z.rth_jc_K_W.value);
            tc.verifyEqual(sum(F.R), 0.23, "AbsTol", 1e-12);
            zf = sum(F.R .* (1 - exp(-z.t_s(:) ./ F.tau)), 2);
            tc.verifyLessThan(max(abs(zf ./ z.zth_K_W(:) - 1)), 0.05);
        end
    end
end
