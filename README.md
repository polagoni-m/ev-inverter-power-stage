# ev-inverter-power-stage

![ngspice short-circuit simulation with DESAT protection](docs/media/demo.gif)

*ngspice simulation of a C3M0016120K short circuit: drain current and V_DS for four DESAT/turn-off cases, traced out over time (plot of committed `results/spice/waves.json` from `spice/invspice/studies.py`)*

Simulation study of an 800 V three-phase two-level SiC MOSFET traction inverter driving an
interior PMSM. It covers:

- device characterisation from the data sheet;
- SVPWM vs sinusoidal PWM;
- gate-loop, dead-time and short-circuit behaviour in ngspice;
- conduction and switching losses over the torque/speed map, junction temperature and DC-link sizing;
- field-oriented current and speed control with field weakening, on an event-based switched inverter model;
- a 2-level vs 3-level ANPC trade study;
- requirements, a DFMEA-style risk sheet and a simulated fault catalogue with 8D notes.

**Simulation only. There is no hardware, no double-pulse test and no EMI analysis.** Losses
are datasheet-derived estimates. Every number below comes from a file committed in
[`results/`](results/). Each file is linked next to its numbers.

## Design point

| Item | Value | Source |
|---|---|---|
| DC link | 800 V nominal, 550-850 V range, 900 V overvoltage trip | design choice ([`data/motor_and_system.json`](data/motor_and_system.json)) |
| Device | Wolfspeed **C3M0016120K**, 1200 V, 16 mOhm, TO-247-4 (Kelvin source), 3 in parallel per switch (18 devices) | data sheet **Rev. 5, November 2025** |
| Switching | 20 kHz, 250 ns dead time, R_G,ext 2.5 ohm, V_GS +15/-4 V | design choice; dead time from the ngspice sweep |
| Gate driver reference | TI UCC21750 (SLUSD78C, revised January 2023) | data sheet |
| Motor | 2004 Toyota Prius IPMSM: 4 pole pairs, lambda_PM 0.1956 Wb, Lq - Ld 1.778 mH | derived from ORNL/TM-2004/185 (see below) |
| Motor assumptions | Ld 0.6 mH, Rs 30 mOhm, J 0.05 kg m^2, B 0.005 N m s; linear (no saturation) | labelled ASSUMPTION in the JSON |
| Cooling (assumed) | coolant 65 C, case-to-coolant 0.35 K/W per device | assumption |

**Why 800 V.** For the same power and a motor wound for it, 800 V carries half the current of 400 V, so I^2R losses in
the devices and cables drop to a quarter. 1200 V SiC is the natural device class for it (67 %
voltage utilisation). An 800 V bus also matches high-power DC charging. The cost is 1200 V
devices, larger insulation distances and higher dv/dt stress on the machine.

**Datasheet values.** All are in [`data/c3m0016120k.json`](data/c3m0016120k.json). Each value
is tagged as either a table value or a value read off a named figure:

| Kind of value | Datasheet source |
|---|---|
| R_DS(on) vs T_j | Fig. 6 |
| Transfer curve | Fig. 7 |
| Capacitances | Figs. 17/18 |
| Gate charge | Fig. 12 |
| Body diode | Fig. 9 |
| Z_th | Fig. 21 |
| E_on/E_off vs I_D at 600 V and 800 V | Figs. 23 and 24 |
| E_on/E_off vs R_G | Fig. 25 |
| E_on/E_off vs T_j | Fig. 26 |

The motor's flux linkage and saliency come from the ORNL report's measured torque split at
150 A (176 N m magnet torque, 120 N m reluctance torque). As a check, they reproduce the
reported 850 V line-line peak back-EMF at 6000 rpm: the model gives 851 V.

## Tools

| Tool | Version | Used for |
|---|---|---|
| MATLAB | R2026b Update 3 (26.2.0.3476561) | all models in `matlab/+inv`, tests |
| Simulink, Simscape, Simscape Electrical | R2026b | an attempted Simscape cross-check model (`inv.simscape_crosscheck`); not completed, see section 6 |
| Control System Toolbox | R2026b | `tf`, `margin`, `bodeplot` for the loop design |
| ngspice | ngspice-42 (Ubuntu 24.04 package) | behavioural MOSFET gate-loop and switching studies |
| Python | 3.12 with numpy, scipy, matplotlib, pytest, ruff | ngspice driver, fitting, plots, checks |

Licences:
- Only products that both appear in `ver` and return 1 from `license('test', ...)` were used.
  Those are MATLAB, SIMULINK, Simscape, Power_System_Blocks (Simscape Electrical) and
  Control_Toolbox.
- Motor Control Blockset was not used.
- **PLECS and PSIM were not available and were not used.**

## Results

### 1. Modulation: SVPWM vs SPWM ([`modulation_summary.json`](results/modulation_summary.json), [`modulation_thd.csv`](results/modulation_thd.csv))

Open-loop switched simulation, ideal switches, no dead time.

| | SPWM | SVPWM (min-max injection) |
|---|---|---|
| Max linear line-line fundamental | 0.8659 V_dc | 0.99984 V_dc |
| Bus utilisation gain | | **15.47 %** (theory 2/sqrt(3) - 1 = 15.47 %) |
| Current THD, 100 N m / 2000 rpm (m = 0.43) | 1.56 % | 1.52 % |
| Current THD, 100 N m / 4200 rpm (m = 0.91, above SPWM's linear limit) | 2.71 % | 2.23 % |

The SVPWM function is a line-by-line port of `foc_svpwm()` from the P1 motor-controller
firmware (`lib/foc/src/foc_math.c`, branch `foc`). The C code was compiled to generate 168 test
vectors ([`data/p1_svpwm_vectors.csv`](data/p1_svpwm_vectors.csv)). Against them the MATLAB and
Python ports have a maximum duty difference of 1.1e-7, and no sector or clipping mismatches
([`p1_svpwm_crosscheck.json`](results/p1_svpwm_crosscheck.json)).

![modulation](results/figures/modulation_spectra.png)

### 2. Gate loop and switching in ngspice ([`results/spice/`](results/spice/))

**Device model.**
- A behavioural VDMOS model of one C3M0016120K was fitted to datasheet values. No vendor SPICE
  model is used or redistributed.
- Fit errors against the data sheet:
  - R_DS(on): 16.00 mOhm;
  - transfer curve: up to 10.9 %;
  - C_oss: up to 16 %;
  - C_rss: up to 6.2 %;
  - body diode: within 0.014 V;
  - Q_g: 209 nC vs 223 nC (data sheet).
- The model's E_on is 39-63 % and its E_off is 41-71 % of the datasheet values over
  2.5-20 ohm. The likely causes are that the model has no reverse recovery and no package
  parasitics. The loss model therefore uses the datasheet energies, and the ngspice model is
  used for trends, voltages and timing.

Double-pulse simulation at 800 V / 80 A ([`overshoot_dvdt_vs_rg_lloop.csv`](results/spice/overshoot_dvdt_vs_rg_lloop.csv)):

| R_G,ext | Power-loop L | V_DS peak | dv/dt turn-off | di/dt turn-on |
|---|---|---|---|---|
| 0 ohm | 20 nH | 1459 V | 266 V/ns | 20.0 A/ns |
| 2.5 ohm | 5 nH | 885 V | 75 V/ns | 14.7 A/ns |
| 2.5 ohm | 20 nH | 1039 V | 99 V/ns | 11.9 A/ns |
| 10 ohm | 20 nH | 936 V | 33 V/ns | 5.0 A/ns |
| 20 ohm | 20 nH | 885 V | 19 V/ns | 2.9 A/ns |

The dv/dt is the 20-80 % slope of V_DS and is affected by ringing on the edge, so it is not
monotonic in the loop inductance: at 2.5 ohm it is 75 / 74 / 99 / 40 / 156 V/ns for
5 / 10 / 20 / 40 / 60 nH.

Other ngspice studies:

- **Gate ringing** ([`gate_ringing_map.csv`](results/spice/gate_ringing_map.csv)): only R_G,ext = 0 ohm with a gate loop of 20 nH or more goes below the -8 V limit (-8.19 V at 20 nH, -10.6 V at 40 nH).
- **Miller-induced turn-on** ([`miller_turn_on.csv`](results/spice/miller_turn_on.csv)): the peak voltage at the gate pin of the off-state device, with 0 ohm on the switching device and 10 ohm on the off-state device (harsher than the 2.5 ohm design), is:

  | Off-state bias | Miller clamp | Peak V_GS |
  |---|---|---|
  | 0 V | no | 5.07 V (above V_th) |
  | -4 V | no | 0.61 V |
  | 0 V | yes | 1.89 V |

- **Dead time** ([`dead_time_shoot_through.csv`](results/spice/dead_time_shoot_through.csv)):
  - At 0 ns the commutation costs 4.24 mJ and the bus current peaks at 286 A (80 A load).
  - Shoot-through is gone from 25 ns at 2.5 ohm and from 75 ns at 10 ohm.
- **Short circuit with DESAT** ([`short_circuit_desat.csv`](results/spice/short_circuit_desat.csv)):
  - Detection takes 540 ns typical and 730 ns maximum (UCC21750 blanking + deglitch + propagation), before adding the charge time of the DESAT blanking capacitor, which is not chosen yet.
  - Soft turn-off limits V_DS to 948 V; a hard turn-off at 2.5 ohm gives 2257 V. The model has no avalanche.

![spice](results/figures/spice_overshoot_dvdt_didt.png)

### 3. Dead-time effect and compensation in the switched inverter ([`dead_time_effect.csv`](results/dead_time_effect.csv))

250 ns dead time, open-loop voltage command, 4 electrical cycles after settling.

| Operating point | Fundamental voltage error, uncompensated | Compensated | Low-order current THD (uncompensated / compensated) |
|---|---|---|---|
| 50 N m / 300 rpm | -14.4 % | -1.23 % | 4.15 % / 1.00 % |
| 100 N m / 2000 rpm | -2.79 % | -0.32 % | 0.51 % / 0.81 % |

### 4. Losses, efficiency, thermal, DC link

**Loss model.**
- Conduction loss uses R_DS(on)(T_j). Current is conducted by the channel (synchronous
  rectification); the body diode conducts only during the dead time.
- Switching loss uses the data sheet's Fig. 24 E_on/E_off curves, scaled as
  (V/800)^k_v × k_T(T_j) × k_R(R_G). The exponents k_v = 1.42 (on) and 1.36 (off) are fitted to
  the 600 V curves, which they reproduce within 2.8 % and 6.3 %
  ([`device_model.json`](results/device_model.json)).

**Analytic model vs the switched simulation**
([`loss_crosscheck.csv`](results/loss_crosscheck.csv)). Both are at T_j = 100 C, and the
switched simulation books the datasheet energy at every actual edge:

| Point | Analytic | Switched | Difference |
|---|---|---|---|
| 100 N m / 2000 rpm | 159.8 W | 157.0 W | +1.78 % |
| 300 N m / 1500 rpm | 511.3 W | 506.5 W | +0.95 % |
| 150 N m / 5000 rpm | 310.0 W | 303.1 W | +2.29 % |

**Efficiency and junction-temperature map** ([`efficiency_summary.json`](results/efficiency_summary.json), [`efficiency_map.csv`](results/efficiency_map.csv)):
- Inverter efficiency (motor losses excluded): 99.32 % at 100 N m / 2000 rpm; 98.50 % at 400 N m / 1000 rpm. Below 20 A per device the data sheet gives no switching energy, so light-load values in the map are extrapolated.
- T_j is solved as a fixed point with R_DS(on)(T_j). Its maximum over the map (average over the electrical cycle, 250 rpm and above) is 96.5 C, and no point exceeds 150 C.

![efficiency](results/figures/efficiency_tj_map.png)

**Thermal network** ([`thermal_summary.json`](results/thermal_summary.json)):
- A 3-term Foster network is fitted to the Fig. 21 Z_th curve: R = 0.0029 / 0.0375 / 0.1895 K/W, tau = 0.54 us / 0.17 ms / 11.6 ms, RMS log error 0.009.
- At 250 A peak phase current (one device, 65 C coolant) the T_j ripple grows from 6.5 K at 100 Hz output frequency to 37 K at 0.5 Hz, where the peak is 118 C. At standstill one phase carries its peak current continuously and that device settles at 158 C with 250 A and 123 C with 202 A, which gives 400 N m in this linear motor model (the tested motor needed 250 A). Holding 250 A at zero speed therefore needs current derating to stay under the 150 C design limit.

**DC link** ([`dc_link_sizing.json`](results/dc_link_sizing.json)):
- Worst-case capacitor ripple current, at 400 N m / 1500 rpm: 83.3 A rms by Kolar's formula and 83.0 A rms in the switched simulation.
- With the chosen 500 uF the simulated ripple at that point is 2.62 V peak-peak, against a limit of 8 V. The ripple voltage is largest at another point, 400 N m / 2500 rpm: 3.23 V peak-peak. Over the motoring map (250 rpm steps) the 8 V limit needs 201 uF, so 500 uF is more than twice the minimum.

### 5. Field-oriented control on the switched model ([`foc_design.json`](results/foc_design.json))

**Controller.** The structure mirrors the P1 FOC firmware:
- valley-sampled currents;
- PI loops by pole-zero cancellation (kp = wc L, ki = wc Rs);
- back-calculation anti-windup;
- decoupling and back-EMF feed-forward;
- circle limit with d-axis priority;
- 1.5-sample angle advance, one-period update delay;
- min-max SVPWM;
- dead-time compensation.

It drives the event-based switched inverter model ([`matlab/+inv/sim_switched.m`](matlab/+inv/sim_switched.m)): exact PWM edges, dead time, device and diode drops.

**Results.**

| Item | Result |
|---|---|
| Current loops, design 1 kHz | crossover 1000 Hz, phase margin 63.0 deg, gain margin 10.5 dB (delay 1.5 Ts included) |
| q-axis step 0 to 107 A at 2000 rpm | 10-90 % rise 0.70 ms (voltage-limited slew; the linear design value is 0.35 ms) |
| d-axis disturbance during that step | 6.5 A with decoupling, 50.7 A without |
| Speed loop (J assumed) | crossover 10.3 Hz, phase margin 74.0 deg; 1000 to 1500 rpm step: 51 rpm overshoot, not yet settled inside 2 % when the load step comes 130 ms later; 100 N m load step: 181 rpm dip |
| Field weakening, 600 V bus, 100 N m request, ramp to 6000 rpm | with FW: 100.1 N m at 6000 rpm (i_d -171 A); without FW the current loop saturates and the machine regenerates uncontrolled (-270 N m) |

![foc](results/figures/foc_switched_responses.png)

### 6. Simscape Electrical cross-check: not done

An independent Simscape Electrical model of the same closed-loop inverter was attempted
([`matlab/+inv/simscape_crosscheck.m`](matlab/+inv/simscape_crosscheck.m)). It uses six MOSFET
(Ideal, Switching) blocks, the PMSM block, a dyno speed source and the same P1-style controller
in a MATLAB Function block.

**It does not work.** The simulation diverges at t = 0: the rotor speed is correct, but the
phase currents take non-physical values from the first controller sample on. The most likely
causes are the PMSM block's initial-current settings or its electrical connections (phase
splitter / current sensors). No Simscape results are reported, and the stage is excluded from
`run_all`. The closed-loop results in this README all come from the event-based switched
model.

### 7. 2-level vs 3-level ANPC ([`npc_trade.json`](results/npc_trade.json), [`npc_trade_losses.csv`](results/npc_trade_losses.csv))

The 3-level ANPC uses C3M0015065K (650 V, 15 mOhm; data sheet Rev. 9, September 2024), three
in parallel per position. Losses are at T_j 125 C:

| | 2-level | 3-level ANPC |
|---|---|---|
| Devices / isolated gate channels | 18 / 6 | 54 / 18 |
| Blocking voltage per device | 800 V (67 % of 1200 V) | 400 V (62 % of 650 V) |
| Loss at 100 N m / 2000 rpm | 172 W | 120 W |
| Loss at 300 N m / 1500 rpm (analytic) | 557 W | 560 W |
| Loss at 150 N m / 5000 rpm | 336 W | 298 W |
| Simulated point, 300 N m / 1500 rpm | 552 W, current THD 0.88 % | 558 W, current THD 1.64 % |

At 800 V, 3-level saves switching loss at part load. It loses the advantage at high current,
because two devices are in series in the current path, and it triples the device and driver
count.

### 8. Faults, requirements and risk

- [`docs/fault_catalogue.md`](docs/fault_catalogue.md): five simulated faults, each with its symptom, detection/protection response and an 8D-style note:
  - shoot-through;
  - gate ringing and Miller turn-on;
  - DC-link overvoltage when the contactor opens in regeneration. From steady -150 N m braking at 4000 rpm the unprotected bus passes the 1200 V device rating 3.25 ms after the contactor opens and keeps rising. With the 900 V trip, active short circuit holds it at 905 V and switching all gates off at 975 V ([`faults_matlab.json`](results/faults_matlab.json));
  - overtemperature after a loss of coolant flow. Without derating, T_j passes 175 C after 24.2 s; with derating it stays below 150 C for 53 s, while the coolant warms from 65 to 118 C. In a longer run to 100 s after the fault it follows the coolant to 165 C, still below the 175 C rating;
  - short circuit with DESAT.
- [`docs/requirements.md`](docs/requirements.md): requirements with IDs, verification method and result file.
- [`docs/dfmea.md`](docs/dfmea.md): DFMEA-style sheet with S/O/D/RPN, mitigation and simulation evidence.
- [`docs/gate_driver_and_module.md`](docs/gate_driver_and_module.md): gate-driver requirements (CMTI, DESAT vs withstand time, Miller clamp, negative bias) and a module-vs-discrete comparison against the Infineon FS03MR12A6MA1LB.
- [`docs/standards_checklist.md`](docs/standards_checklist.md): IEC 60664-1 / derating **design-review checklist**. It is not a qualification record.

## Repository layout

```
data/            datasheet, motor and system parameters (JSON, with sources); P1 SVPWM vectors + generator
matlab/+inv/     models: device, SVPWM/SPWM, operating points, switched simulator, losses, thermal, Simscape attempt
matlab/scripts/  run_all.m (all stages -> results/), run_tests.m
matlab/tests/    matlab.unittest tests (29)
spice/invspice/  behavioural VDMOS fit, half-bridge netlists, ngspice studies, plots
spice/tests/     pytest: parsing, netlists, P1 vectors, ngspice re-runs, committed-result checks
results/         CSV/JSON results and figures
docs/            requirements, DFMEA, fault catalogue, gate driver/module, standards checklist
```

## Running

MATLAB (local; needs the toolboxes listed above):

```
matlab -batch "addpath('matlab/scripts'); run_all"        % all stages, 8 to 15 min on a laptop
matlab -batch "addpath('matlab/scripts'); run_tests"      % writes results/matlab_test_results.txt
```

Python / ngspice (Linux, ngspice on the PATH or in `NGSPICE`):

```
pip install numpy scipy matplotlib pytest ruff
ruff check spice
pytest -v
python -m spice.invspice.studies --out /tmp/spice     # re-run all ngspice studies
```

## Tests and CI

- **MATLAB:** 29 matlab.unittest tests, all passing locally with R2026b
  ([`results/matlab_test_results.txt`](results/matlab_test_results.txt)). They check:
  - the device model against datasheet points;
  - SVPWM against the P1 C vectors and the 1/sqrt(3) limit;
  - motor operating points and MTPA;
  - closed-loop tracking and the energy balance of the switched model;
  - the steady start of the fault runs and the blocking of the diodes with pulses inhibited;
  - the analytic vs switched loss agreement;
  - dead-time compensation;
  - the committed summary files.
- **Python:** pytest covers ngspice output parsing, netlist generation, the P1 vectors, the
  ngspice re-runs (R_DS(on), body diode, capacitances, the nominal double-pulse point within
  5 % of the committed values, and overshoot trends) and consistency checks of the committed
  result files behind the README's headline numbers (modulation, losses, efficiency, DC link,
  loop margins, faults, dead time, Miller turn-on, shoot-through, DESAT, gate ringing, ANPC).
- **CI:** [`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on `ubuntu-24.04` with
  the Ubuntu ngspice package. It runs ruff, pytest and a full re-run of the ngspice studies.
  **MATLAB, Simulink and Simscape cannot run in CI**, so the MATLAB tests are run locally and
  their summary is committed.

## Limitations

- Simulation only:
  - no hardware;
  - no double-pulse measurement, so the switching energies are the data sheet's (measured by
    the vendor with its own layout) scaled to voltage, temperature and R_G;
  - no EMI or conducted-emission analysis.
- **ngspice model:**
  - behavioural, not the vendor's model;
  - reverse recovery is turned off, so E_on is underestimated;
  - no self-heating, so the short-circuit current (1626 A per device in the model) is an
    estimate, extrapolated beyond the 250 A fit range;
  - no avalanche.
- **Motor model:**
  - linear (no saturation or cross-coupling). It reaches 400 N m at 202 A, while ORNL needed
    250 A;
  - Ld, Rs, J and B are assumptions;
  - motor losses are not included in the efficiency.
- **Assumed values:** coolant temperature, case-to-coolant thermal resistance, battery
  impedance and both fault profiles. Current sharing between paralleled devices is not
  simulated.
- **Not used:** PLECS and PSIM (not available). Motor Control Blockset (not used).

## Sources

- Wolfspeed, C3M0016120K Silicon Carbide Power MOSFET data sheet, Rev. 5, November 2025.
- Wolfspeed, C3M0015065K data sheet, Rev. 9, September 2024.
- Infineon, FS03MR12A6MA1LB (HybridPACK Drive CoolSiC) data sheet, Revision 1.00, 2021-03-23.
- Texas Instruments, UCC21750 data sheet, SLUSD78C, revised January 2023.
- J. S. Hsu, C. W. Ayers, C. L. Coomer, R. H. Wiles et al., "Report on Toyota/Prius Motor
  Torque-Capability, Torque-Property, No-Load Back EMF, and Mechanical Losses",
  ORNL/TM-2004/185, Oak Ridge National Laboratory (revised May 2007).
- J. W. Kolar, S. D. Round, "Analytical calculation of the RMS current stress on the DC-link
  capacitor of voltage-PWM converter systems", IEE Proc. Electric Power Applications, 2006.
- P1: motor-controller-firmware (same author), branch `foc`, `lib/foc/src/foc_math.c`.
- IEC 60664-1:2020 (clause topics only, in the checklist).

## Docs

- [Design notes](docs/DESIGN_NOTES.md): pipeline, key equations, design choices and where each result comes from.

## Licence

MIT, see [LICENSE](LICENSE).
