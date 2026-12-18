classdef MotorTest < matlab.unittest.TestCase
    % Operating-point solver: torque equation, limits, MTPA optimality, source consistency.
    properties
        P
    end
    methods (TestClassSetup)
        function load(tc), tc.P = inv.params(); end
    end
    methods (Test)
        function derivedFluxMatchesBackEmf(tc)
            % lambda derived from the 150 A PM torque reproduces the 850 V peak back EMF at 6000 rpm
            M = tc.P.mot; v = sqrt(3)*M.lambda*M.p*6000*pi/30;
            tc.verifyEqual(v, 850, "RelTol", 0.01);
        end
        function torqueEquationHolds(tc)
            M = tc.P.mot;
            for T = [50 200 350]
                op = inv.opsolve(tc.P, T, 1500);
                tc.verifyEqual(1.5*M.p*(M.lambda*op.iq + (M.Ld - M.Lq)*op.id*op.iq), T, "RelTol", 1e-9);
            end
        end
        function limitsRespected(tc)
            op = inv.opsolve(tc.P, 150, 5000);
            tc.verifyTrue(op.ok);
            tc.verifyLessThanOrEqual(op.V, tc.P.sys.m_max*800/sqrt(3) + 1e-9);
            tc.verifyLessThanOrEqual(op.I, tc.P.mot.Imax);
        end
        function mtpaIsMinimumCurrent(tc)
            M = tc.P.mot; op = inv.opsolve(tc.P, 200, 500);
            b = linspace(0, pi/2.2, 5000);
            I = linspace(50, 250, 2001); best = inf;
            for k = 1:numel(I)
                T = 1.5*M.p*(M.lambda*I(k)*cos(b) + (M.Ld - M.Lq)*(-I(k)*sin(b)).*(I(k)*cos(b)));
                if max(T) >= 200, best = I(k); break; end
            end
            tc.verifyEqual(op.I, best, "AbsTol", 0.5);
        end
    end
end
