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
        function dcLinkRmsAgrees(tc)
            s = jsondecode(fileread(fullfile(tc.R, "dc_link_sizing.json")));
            tc.verifyEqual(s.icap_rms_switched_A, s.icap_rms_analytic_A, "RelTol", 0.03);
        end
    end
end
