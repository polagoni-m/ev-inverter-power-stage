classdef ResultsTest < matlab.unittest.TestCase
    % Committed result files exist and support the README statements.
    properties
        R
    end
    methods (TestClassSetup)
        function load(tc), tc.R = fullfile(inv.root(), "results"); end
    end
    methods (Test)
        function busUtilisation(tc)
            s = jsondecode(fileread(fullfile(tc.R, "modulation_summary.json")));
            tc.verifyEqual(s.bus_utilisation_gain_pct, 100*(2/sqrt(3) - 1), "AbsTol", 0.3);
        end
        function lossCrossCheck(tc)
            s = jsondecode(fileread(fullfile(tc.R, "efficiency_summary.json")));
            tc.verifyLessThan(s.crosscheck_max_abs_diff_pct, 5);
            tc.verifyEqual(s.points_above_tj_limit, 0);
        end
        function currentLoopMargins(tc)
            s = jsondecode(fileread(fullfile(tc.R, "foc_design.json")));
            tc.verifyGreaterThan(s.q_axis.phase_margin_deg, 45);
            tc.verifyGreaterThan(s.d_axis.phase_margin_deg, 45);
            tc.verifyGreaterThan(s.speed.phase_margin_deg, 45);
        end
        function p1VectorsMatch(tc)
            s = jsondecode(fileread(fullfile(tc.R, "p1_svpwm_crosscheck.json")));
            tc.verifyEqual(s.sector_mismatches, 0); tc.verifyLessThan(s.max_abs_duty_diff, 1e-6);
        end
        function overvoltageRunsStartInSteadyState(tc)
            s = jsondecode(fileread(fullfile(tc.R, "faults_matlab.json")));
            for a = ["none", "inhibit", "asc"]
                tc.verifyEqual(s.(a).torque_before_fault_Nm, -150, "RelTol", 0.02);
            end
            tc.verifyGreaterThan(s.none.vdc_peak_V, 1200);
            tc.verifyLessThan(s.asc.vdc_peak_V, s.inhibit.vdc_peak_V);
            tc.verifyLessThan(s.inhibit.vdc_peak_V, 1200);
            tc.verifyLessThan(s.asc.vdc_peak_V, 1.05*900);                        % the 900 V trip acts
        end
        function rippleVoltageWithinLimitOverTheMap(tc)
            s = jsondecode(fileread(fullfile(tc.R, "dc_link_sizing.json"))); w = s.swing_worst_case;
            tc.verifyGreaterThan(w.c_min_for_8V_pp_uF, 1.2*s.c_min_for_8V_pp_uF);   % not the highest-current point
            tc.verifyLessThan(w.c_min_for_8V_pp_uF, s.c_dc_uF);
            tc.verifyEqual(w.vdc_ripple_pp_switched_V, w.charge_swing_uC/s.c_dc_uF, "RelTol", 0.1);
        end
        function dcLinkRmsAgrees(tc)
            s = jsondecode(fileread(fullfile(tc.R, "dc_link_sizing.json")));
            tc.verifyEqual(s.icap_rms_switched_A, s.icap_rms_analytic_A, "RelTol", 0.03);
        end
    end
end
