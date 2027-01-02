classdef SwitchedModelTest < matlab.unittest.TestCase
    % Event-based switched model: closed-loop tracking, energy balance, modulation limit,
    % analytic loss model agreement.
    properties
        P
    end
    methods (TestClassSetup)
        function load(tc), tc.P = inv.params(); end
    end
    methods (Test)
        function focTracksReferences(tc)
            op = inv.opsolve(tc.P, 100, 2000);
            R = inv.sim_switched(tc.P, struct("n_rpm", 2000, "idq_fun", @(t) [op.id op.iq], "tend", 0.02));
            k = R.log.t > 0.015;
            tc.verifyEqual(mean(R.log.iq(k)), op.iq, "RelTol", 0.01);
            tc.verifyEqual(mean(R.log.id(k)), op.id, "AbsTol", 0.5);
        end
        function energyBalanceCloses(tc)
            % DC input - motor input = channel + diode conduction losses (switching energy is booked separately)
            op = inv.opsolve(tc.P, 200, 1500);
            R = inv.sim_switched(tc.P, struct("n_rpm", 1500, "idq_fun", @(t) [op.id op.iq], "init", [op.id op.iq], ...
                "tend", 0.03, "t_loss", 0.01));
            tc.verifyEqual(R.loss.pin_W - R.loss.pout_W, R.loss.cond_W + R.loss.diode_W, "RelTol", 0.02);
        end
        function svpwmReachesVdcLineVoltage(tc)
            n = 3000; fe = n/60*tc.P.mot.p;
            R = inv.sim_switched(tc.P, struct("ctrl", "open", "vdq", [0 0.9999*800/sqrt(3)], "n_rpm", n, ...
                "ideal", true, "td", 0, "tend", 6/fe, "t_loss", 2/fe, "fine", true));
            h = inv.fft_harm(R.fine.t, R.fine.vab, fe, 4);
            tc.verifyEqual(h.A1/800, 1.0, "RelTol", 0.005);
        end
        function analyticLossWithinFivePercent(tc)
            op = inv.opsolve(tc.P, 300, 1500); fe = 100;
            R = inv.sim_switched(tc.P, struct("n_rpm", 1500, "idq_fun", @(t) [op.id op.iq], "init", [op.id op.iq], ...
                "tend", 4/fe, "t_loss", 2/fe, "Tj", 100));
            A = inv.loss_analytic(tc.P, op.I, 800, 100);
            tc.verifyEqual(A.total_W, R.loss.total_W, "RelTol", 0.05);
        end
        function steadyStartHoldsTorque(tc)
            % no start-up transient: the torque stays at the request from the first period on
            op = inv.opsolve(tc.P, -150, 4000, 0.9*tc.P.sys.Vdc);
            R = inv.sim_switched(tc.P, struct("n_rpm", 4000, "idq_fun", @(t) [op.id op.iq], "init", [op.id op.iq], ...
                "steady", true, "vdc_dyn", true, "tend", 0.01));
            tc.verifyEqual(mean(R.log.Te), -150, "RelTol", 0.02);
            tc.verifyLessThan(max(hypot(R.log.id, R.log.iq)), 1.1*op.I);
        end
        function inhibitedLegsBlockBelowTheBus(tc)
            % pulses off and line EMF below the bus: the current dies out and no charge is pumped
            op = inv.opsolve(tc.P, -150, 4000, 0.9*tc.P.sys.Vdc);
            R = inv.sim_switched(tc.P, struct("n_rpm", 4000, "idq_fun", @(t) [op.id op.iq], "init", [op.id op.iq], ...
                "steady", true, "vdc_dyn", true, "t_open", 0.002, "ov_action", "inhibit", "tend", 0.012));
            k = R.log.t > 0.008;
            tc.verifyLessThan(max(hypot(R.log.id(k), R.log.iq(k))), 0.01);
            tc.verifyLessThan(max(R.log.vdc(k)) - min(R.log.vdc(k)), 0.01);
        end
        function deadTimeCompensationReducesError(tc)
            op = inv.opsolve(tc.P, 50, 300); fe = 20;
            base = struct("ctrl", "open", "vdq", [op.vd op.vq], "n_rpm", 300, "init", [op.id op.iq], ...
                "tend", 0.35, "t_loss", 0.25, "fine", true);
            e = zeros(1, 2);
            for c = 0:1
                o = base; o.dtcomp = logical(c); R = inv.sim_switched(tc.P, o);
                h = inv.fft_harm(R.fine.t, R.fine.van, fe, 2);
                e(c+1) = abs(h.A1/op.V - 1);
            end
            tc.verifyLessThan(e(2), e(1)/3);
        end
    end
end
