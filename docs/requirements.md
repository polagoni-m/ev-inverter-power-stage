# E/E requirements and verification matrix (simulation study)

Requirements for the simulated 800 V SiC traction inverter power stage. Each requirement has a
verification method and the committed result file that verifies it. Verification methods:
**A** = analysis (closed-form / datasheet), **S** = simulation (ngspice or MATLAB switched
model), **T** = automated check (`matlab/tests`, `spice/tests`, run locally; the Python /
ngspice part also in CI), **R** = design review. "Met" means met in simulation with the stated
assumptions; nothing here is a measurement.

Assumptions shared by all rows: C3M0016120K data sheet Rev. 5 (Nov 2025), 3 devices in parallel
per switch, 20 kHz, 250 ns dead time, R_G,ext 2.5 ohm, coolant 65 C and 0.35 K/W case-to-coolant
per device (both assumed), 2004 Prius IPMSM parameters (ORNL/TM-2004/185, with the assumptions
listed in `data/motor_and_system.json`).

## System and power stage

| ID | Requirement | Method | Result | Evidence | Status |
|---|---|---|---|---|---|
| SYS-01 | Operate from an 800 V class DC link, 550-850 V | A, R | device 1200 V rating; 900 V OV trip | `data/motor_and_system.json` | met (design input) |
| SYS-02 | Deliver the motor's 400 N m (ORNL test value) at 1000 rpm on 800 V | S | 98.50 % inverter efficiency at 400 N m / 1000 rpm, within current and voltage limits | `results/efficiency_summary.json`, `results/efficiency_map.csv` | met |
| SYS-03 | Inverter efficiency >= 98 % at the 100 N m / 2000 rpm point | S | 99.32 % | `results/efficiency_summary.json` | met |
| SYS-04 | T_j <= 150 C (25 K below the 175 C rating) over the torque/speed map at nominal cooling | S | max T_j over the map 96.5 C (6000 rpm, 260 N m; cycle average, 250 rpm and above); points above the limit: 0 | `results/efficiency_summary.json` | met |
| SYS-05 | Analytic loss model within 5 % of the switched simulation | S, T | max 2.29 % over 3 points | `results/loss_crosscheck.csv` | met |
| SYS-06 | DC-link voltage ripple <= 8 V peak-peak (1 %) over the torque/speed map | A, S | 3.23 V p-p with 500 uF at the worst point of the motoring map (400 N m, 2500 rpm; 250 rpm steps); 201 uF minimum | `results/dc_link_sizing.json` | met |
| SYS-07 | DC-link capacitor rms ripple rating >= simulated worst case | A, S | 83.3 A rms analytic, 83.0 A switched (400 N m / 1500 rpm) | `results/dc_link_sizing.json` | open (capacitor part not selected) |

## Modulation and control

| ID | Requirement | Method | Result | Evidence | Status |
|---|---|---|---|---|---|
| CTL-01 | SVPWM linear range reaches V_LL1 = V_dc (15.5 % above SPWM) | A, S, T | 15.47 % simulated (theory 15.47 %) | `results/modulation_summary.json` | met |
| CTL-02 | SVPWM duty computation identical to the P1 firmware implementation | T | 168 vectors, max duty difference 1.1e-7, 0 sector / clip mismatches | `results/p1_svpwm_crosscheck.json`, `data/p1_svpwm_vectors.csv` | met |
| CTL-03 | Current loops: 1 kHz bandwidth, phase margin >= 45 deg including the 1.5-sample delay | A, T | 1000 Hz crossover, 63.0 deg PM, 10.5 dB GM (d and q) | `results/foc_design.json`, `results/figures/foc_current_loop_bode.png` | met |
| CTL-04 | d-axis disturbance during a q-axis current step <= 10 % of the step with decoupling | S | 6.5 A deviation for a 107 A step (50.7 A without decoupling) | `results/foc_design.json` (`step`) | met |
| CTL-05 | Speed loop phase margin >= 45 deg (assumed inertia 0.05 kg m^2) | A | 74.0 deg at 10.3 Hz | `results/foc_design.json` (`speed`) | met |
| CTL-06 | Hold 100 N m at 6000 rpm on a 600 V bus (field weakening) | S | 100.1 N m with field weakening; current control is lost without it (-270 N m at 6000 rpm) | `results/foc_design.json` (`fw_true`, `fw_false`) | met |
| CTL-07 | Dead-time voltage error <= 1 % of the fundamental with compensation at 100 N m / 2000 rpm | S, T | 2.79 % uncompensated, 0.32 % compensated | `results/dead_time_effect.csv` | met |

## Gate drive and protection

Detailed in `docs/gate_driver_and_module.md` (GD-1 to GD-9).

| ID | Requirement | Method | Result | Evidence | Status |
|---|---|---|---|---|---|
| GD-2 | Driver CMTI >= switch-node dv/dt | S | 99 V/ns at 2.5 ohm / 20 nH vs 150 V/ns driver CMTI (156 V/ns at 60 nH) | `results/spice/overshoot_dvdt_vs_rg_lloop.csv` | met at <= 40 nH (1.5x margin at 20 nH) |
| GD-3 | Short-circuit turn-off starts within 1 us | A, S | 540 ns typ / 730 ns max, excluding the blanking-capacitor charge time | `results/spice/short_circuit_desat.csv` | open: blanking capacitor to be chosen |
| GD-4 | Short-circuit turn-off V_DS peak < 1200 V | S | 948 V with soft turn-off (2257 V hard) | `results/spice/short_circuit_desat.csv` | met with soft turn-off |
| GD-5 | Off-state gate stays below V_th during the complementary turn-on | S | 0.61 V peak at -4 V bias (5.07 V at 0 V bias) | `results/spice/miller_turn_on.csv` | met |
| GD-6 | V_GS within -8/+19 V | S | met for R_G,ext >= 1 ohm up to 40 nH gate loop | `results/spice/gate_ringing_map.csv` | met |
| GD-7 | No shoot-through at the chosen dead time | S, T | shoot-through-free from 25 ns (2.5 ohm) / 75 ns (10 ohm); 250 ns used | `results/spice/dead_time_shoot_through.csv` | met |
| PWR-01 | V_DS turn-off peak <= 960 V (80 % of rating) | S | 1039 V at 20 nH power loop; 956 V at 10 nH | `results/spice/overshoot_dvdt_vs_rg_lloop.csv` | not met at 20 nH; requires <= 10 nH layout |
| PRT-01 | DC-link overvoltage after a contactor opening in regeneration stays below 1200 V | S, T | 905 V with ASC, 975 V with pulse inhibit; unprotected passes 1200 V after 3.25 ms | `results/faults_matlab.json` | met with ASC and, at this operating point, with pulse inhibit |
| PRT-02 | T_j stays below 175 C after a coolant-flow loss at 300 N m | S | below 150 C for 53 s and below 175 C for the 100 s simulated, with derating; 175 C crossed after 24.2 s without | `results/faults_matlab.json` | met with derating |

## Verification of the models themselves

| ID | Requirement | Method | Result | Evidence |
|---|---|---|---|---|
| MOD-01 | Behavioural ngspice MOSFET reproduces datasheet R_DS(on), transfer, capacitances, body diode | S, T | R_DS(on) 16.00 mOhm; transfer max 10.9 %, C_oss max 16 %, C_rss max 6.2 % error; body diode 0.014 V | `results/spice/spice_summary.json` |
| MOD-02 | Loss model energies equal the data sheet Fig. 24 values at 800 V / 25 C / 2.5 ohm | T | exact at the digitised points; 600 V curve reproduced within 2.8 % (E_on) / 6.3 % (E_off) | `results/device_model.json`, `matlab/tests/DeviceTest.m` |
| MOD-03 | Foster network reproduces the datasheet Z_th curve | A, T | 3 terms, RMS log error 0.009, sum 0.23 K/W | `results/thermal_summary.json` |
| MOD-04 | Simscape Electrical model of the same inverter agrees with the event-based model | S | **not done**: the Simscape model diverges at t = 0 (README, section 6) | none |
