classdef ModulationTest < matlab.unittest.TestCase
    % SVPWM port matches the P1 C implementation; SPWM/SVPWM produce the same line voltages.
    methods (Test)
        function matchesP1Vectors(tc)
            T = readtable(fullfile(inv.root(), "data", "p1_svpwm_vectors.csv"));
            [d, sec, clp] = inv.svpwm(T.alpha', T.beta', T.vdc');
            tc.verifyLessThan(max(abs(d' - [T.da T.db T.dc]), [], "all"), 1e-6);
            tc.verifyEqual(sec', T.sector);
            tc.verifyEqual(clp', logical(T.clipped));
        end
        function sameLineVoltageInLinearRange(tc)
            th = linspace(0, 2*pi, 50); v = 0.45*800;
            d1 = inv.svpwm(v*cos(th), v*sin(th), 800); d2 = inv.spwm(v*cos(th), v*sin(th), 800);
            tc.verifyLessThan(max(abs((d1(1,:) - d1(2,:)) - (d2(1,:) - d2(2,:)))), 1e-12);
        end
        function svpwmLinearLimitIsVdcOverSqrt3(tc)
            th = linspace(0, 2*pi, 361);
            [d, ~, clp] = inv.svpwm(0.9999*800/sqrt(3)*cos(th), 0.9999*800/sqrt(3)*sin(th), 800);
            tc.verifyFalse(any(clp)); tc.verifyGreaterThanOrEqual(min(d(:)), 0); tc.verifyLessThanOrEqual(max(d(:)), 1);
            [~, ~, clp] = inv.svpwm(1.01*800/sqrt(3)*cos(pi/6), 1.01*800/sqrt(3)*sin(pi/6), 800);
            tc.verifyTrue(clp);
        end
    end
end
