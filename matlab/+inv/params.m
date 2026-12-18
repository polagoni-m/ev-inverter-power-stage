function P = params()
%PARAMS Load device, motor and system parameters from data/*.json.
%   P.dev   C3M0016120K datasheet values (data/c3m0016120k.json)
%   P.oth   other parts (C3M0015065K, FS03MR12A6MA1LB, UCC21750)
%   P.mot   motor parameters (data/motor_and_system.json, sources inside)
%   P.sys   operating / design parameters
root = inv.root();
P.dev = jsondecode(fileread(fullfile(root, "data", "c3m0016120k.json")));
P.oth = jsondecode(fileread(fullfile(root, "data", "other_parts.json")));
ms = jsondecode(fileread(fullfile(root, "data", "motor_and_system.json")));

m = ms.motor;
P.mot.p = m.pole_pairs.value;
P.mot.lambda = m.lambda_pm_Wb.value;
P.mot.Ld = m.ld_H.value;
P.mot.Lq = m.ld_H.value + m.lq_minus_ld_H.value;
P.mot.Rs = m.rs_ohm.value;
P.mot.J = m.j_kgm2.value;
P.mot.B = m.b_Nms.value;
P.mot.Imax = m.i_max_A_peak.value;
P.mot.nmax = m.n_max_rpm.value;
P.mot.T_tested = m.t_peak_Nm_tested.value;
P.mot.emf_ll_pk_6000 = m.emf_ll_peak_6000rpm_V.value;

s = ms.system;
P.sys.Vdc = s.vdc_nom_V.value;
P.sys.Vdc_range = s.vdc_range_V.value(:).';
P.sys.Vov = s.vdc_ov_trip_V.value;
P.sys.fsw = s.fsw_Hz.value;
P.sys.td = s.dead_time_s.value;
P.sys.N = s.n_parallel.value;
P.sys.Rg = s.rg_ext_ohm.value;
P.sys.Tcool = s.t_coolant_C.value;
P.sys.Rth_cf = s.rth_cf_K_W.value;
P.sys.Tj_lim = s.tj_limit_C.value;
P.sys.Cdc = s.c_dc_F.value;
P.sys.Lbat = s.l_bat_H.value;
P.sys.Rbat = s.r_bat_ohm.value;
P.sys.m_max = 0.96;          % usable fraction of the linear SVPWM range (as in P1)

% Switching-energy scaling exponents fitted to the 600 V / 800 V curves (Fig. 23 / 24)
d = P.dev.switching_energy_vs_id;
i6 = d.id600_A(:); e8on = interp1(d.id_A, d.eon_800V_mJ, i6); e8off = interp1(d.id_A, d.eoff_800V_mJ, i6);
P.dev.kv_on = mean(log(e8on ./ d.eon_600V_mJ(:)) / log(800/600));
P.dev.kv_off = mean(log(e8off ./ d.eoff_600V_mJ(:)) / log(800/600));
end
