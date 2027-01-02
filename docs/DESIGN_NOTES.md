# Design notes

These notes summarise the pipeline, the formulas the code implements and where each headline number comes from.
The full result tables, sources and limitations are in the [README](../README.md); the requirements, DFMEA and fault
catalogue are in the other files in this folder.

## What it does

The repository is a simulation of an 800 V three-phase two-level SiC MOSFET traction inverter (three Wolfspeed
C3M0016120K in parallel per switch) driving a linear model of the 2004 Prius interior PMSM. MATLAB models cover
modulation, an event-based switched inverter with field-oriented control, datasheet-based losses, junction
temperature, DC-link sizing, a 2-level vs 3-level ANPC trade and two fault scenarios. A behavioural ngspice VDMOS
model, fitted to datasheet values in Python, covers the gate loop, dead time, Miller turn-on and short circuit.
Device data comes from the data sheets and the motor parameters from the ORNL test report; everything else is
simulated. There is no physical test, no double-pulse measurement and no EMI analysis.

## How it works

```mermaid
flowchart LR
    DS[data/c3m0016120k.json<br/>data/motor_and_system.json<br/>data/other_parts.json] --> PAR[matlab/+inv/params.m]
    PAR --> DEV[device.m / esw.m<br/>R_DS on, body diode, E_on/E_off]
    PAR --> OP[opsolve.m<br/>MTPA + field weakening]
    DEV --> LA[loss_analytic.m]
    OP --> LA
    LA --> TJ[tj_steady.m<br/>fixed-point T_j]
    DEV --> SW[sim_switched.m<br/>event-based inverter + FOC]
    MOD[svpwm.m / spwm.m / sector.m] --> SW
    P1[data/p1_svpwm_vectors.csv<br/>from P1 C code] --> MOD
    FF[foster_fit.m] --> RUN
    TJ --> RUN[matlab/scripts/run_all.m<br/>stages]
    SW --> RUN
    RUN --> RES[results/*.json, *.csv<br/>results/figures/*.png]
    DS --> VD[spice/invspice/device.py<br/>VDMOS fit]
    VD --> HB[halfbridge.py<br/>double-pulse netlist + metrics]
    HB --> NG[ngspice.py]
    NG --> ST[studies.py]
    ST --> SRES[results/spice/*.csv, *.json]
    RES --> T1[matlab/tests, spice/tests]
    SRES --> T1
```

Stages:

1. **Parameters.** [`matlab/+inv/params.m`](../matlab/+inv/params.m) loads the three JSON files in
   [`data/`](../data/) and fits the voltage exponents of the switching energy from the 600 V and 800 V curves.
2. **Device model.** [`matlab/+inv/device.m`](../matlab/+inv/device.m) returns R_DS(on)(T_j), the body-diode drop
   and the switching energies; [`matlab/+inv/esw.m`](../matlab/+inv/esw.m) is a thin wrapper for the energies.
3. **Modulation.** [`matlab/+inv/svpwm.m`](../matlab/+inv/svpwm.m) is a port of `foc_svpwm()` from the P1
   firmware; [`matlab/+inv/spwm.m`](../matlab/+inv/spwm.m) and [`matlab/+inv/sector.m`](../matlab/+inv/sector.m)
   support it. [`data/p1_svpwm_vectors_gen.c`](../data/p1_svpwm_vectors_gen.c) produced the reference vectors.
4. **Operating points.** [`matlab/+inv/opsolve.m`](../matlab/+inv/opsolve.m) finds the minimum-current d/q point
   for a torque and speed under the current and voltage limits.
5. **Switched model.** [`matlab/+inv/sim_switched.m`](../matlab/+inv/sim_switched.m) cuts each PWM period at the
   exact edge times of the three legs (dead time included), integrates the motor with RK4 inside each interval,
   applies channel and diode drops, books datasheet energy at every hard-switched edge, and runs the FOC current or
   speed loops.
6. **Losses and thermal.** [`matlab/+inv/loss_analytic.m`](../matlab/+inv/loss_analytic.m) is the averaged loss
   model; [`matlab/+inv/tj_steady.m`](../matlab/+inv/tj_steady.m) iterates T_j;
   [`matlab/+inv/foster_fit.m`](../matlab/+inv/foster_fit.m) fits the Z_th curve;
   [`matlab/+inv/fft_harm.m`](../matlab/+inv/fft_harm.m) computes harmonics and THD.
7. **Driver.** [`matlab/scripts/run_all.m`](../matlab/scripts/run_all.m) runs the stages (device, modulation,
   dead time, FOC, losses, thermal, DC link, ANPC, faults, P1 cross-check) and writes [`results/`](../results/).
8. **ngspice.** [`spice/invspice/device.py`](../spice/invspice/device.py) fits the VDMOS card,
   [`spice/invspice/halfbridge.py`](../spice/invspice/halfbridge.py) builds the double-pulse half-bridge netlist
   and extracts energies and slopes, [`spice/invspice/ngspice.py`](../spice/invspice/ngspice.py) runs ngspice,
   and [`spice/invspice/studies.py`](../spice/invspice/studies.py) runs the sweeps into
   [`results/spice/`](../results/spice/).
9. **Checks.** [`matlab/tests/`](../matlab/tests/) (matlab.unittest) and [`spice/tests/`](../spice/tests/)
   (pytest, run in CI) check the models and the committed results.

## Key equations

**Min-max (common-mode) injection SVPWM** ([`matlab/+inv/svpwm.m`](../matlab/+inv/svpwm.m)). With phase voltages
$p_k$ from the inverse Clarke transform of $(v_\alpha, v_\beta)$ and bus voltage $V_{dc}$:

$$v_0 = -\tfrac{1}{2}\big(\max_k p_k + \min_k p_k\big), \qquad d_k = \tfrac{1}{2} + \frac{p_k + v_0}{V_{dc}}$$

$d_k$ is the high-side duty of leg $k$, clamped to $[0, 1]$. If $\max_k p_k - \min_k p_k > V_{dc}$ the request is
scaled back onto the hexagon edge along its own angle.

**Switching energy scaling** ([`matlab/+inv/device.m`](../matlab/+inv/device.m), case `"esw"`):

$$E(I, V, T_j, R_G) = E_{800}(I)\,\Big(\frac{V}{800}\Big)^{k_v}\,k_T(T_j)\,k_R(R_G)$$

$E_{800}(I)$ is the 800 V, 25 C curve interpolated in current; $k_T$ is linear between the 25 C and 175 C values;
$k_R$ is the ratio $E(R_G)/E(2.5\,\Omega)$. The exponent is fitted in
[`matlab/+inv/params.m`](../matlab/+inv/params.m) as the mean of $\ln(E_{800}/E_{600}) / \ln(800/600)$.

**Averaged conduction and switching loss per leg** ([`matlab/+inv/loss_analytic.m`](../matlab/+inv/loss_analytic.m)),
for $i(\theta) = I_{pk}\cos\theta$ averaged over one electrical cycle, $N$ devices in parallel, dead time $t_d$:

$$P_{cond} = \big\langle (1 - 2 t_d f_{sw})\, i^2 R_{DS(on)}(T_j)/N \big\rangle, \quad
P_{diode} = \big\langle 2 t_d f_{sw}\, v_{SD}\, |i| \big\rangle, \quad
P_{sw} = f_{sw}\,\big\langle N\,(E_{on} + E_{off})(|i|/N) \big\rangle$$

The inverter total is three times the leg sum.

**Junction temperature fixed point** ([`matlab/+inv/tj_steady.m`](../matlab/+inv/tj_steady.m)):

$$T_j = T_{cool} + P_{dev}(T_j)\,(R_{th,jc} + R_{th,cf})$$

solved by damped iteration ($T_j \leftarrow \tfrac{1}{2}T_j + \tfrac{1}{2}T_{new}$), with divergence reported as
no equilibrium.

**Foster thermal network** ([`matlab/+inv/foster_fit.m`](../matlab/+inv/foster_fit.m)), fitted in log space with
$\sum R_i = R_{th,jc}$ enforced:

$$Z_{th}(t) = \sum_{i=1}^{3} R_i\,\big(1 - e^{-t/\tau_i}\big)$$

**IPMSM torque and operating point** ([`matlab/+inv/opsolve.m`](../matlab/+inv/opsolve.m)). For a candidate
$i_d$, with pole pairs $p$ and magnet flux $\lambda$:

$$i_q = \frac{T}{1.5\,p\,\big(\lambda + (L_d - L_q)\,i_d\big)}, \quad
v_d = R_s i_d - \omega_e L_q i_q, \quad v_q = R_s i_q + \omega_e (L_d i_d + \lambda)$$

The point with the smallest $|i|$ that meets $|i| \le I_{max}$ and $|v| \le m_{max} V_{dc}/\sqrt{3}$ is chosen.

**Current-loop PI by pole-zero cancellation** ([`matlab/scripts/run_all.m`](../matlab/scripts/run_all.m),
`stage_foc`; same structure in `sim_switched.m`): $k_p = \omega_c L$, $k_i = \omega_c R_s$ with
$\omega_c = 2\pi \cdot 1000$ rad/s, and the loop delay modelled as $1.5\,T_s$. The expected phase margin is
$90^\circ - 1.5\,T_s\,\omega_c$ (in degrees), which `stage_foc` stores as `theory_pm_deg`.

**DC-link capacitor rms current (Kolar)** ([`matlab/scripts/run_all.m`](../matlab/scripts/run_all.m),
`stage_dclink`), with phase rms current $I$, modulation index $M$ and load angle $\varphi$:

$$I_{C,rms} = I\,\sqrt{2M\Big(\frac{\sqrt{3}}{4\pi} + \cos^2\varphi\,\Big(\frac{\sqrt{3}}{\pi} - \frac{9M}{16}\Big)\Big)}$$

The minimum capacitance is the largest charge swing per switching period divided by the 8 V peak-to-peak limit.
The point with the largest capacitor current is not the point with the largest swing, so `charge_swing.m` searches
the swing over the same motoring torque/speed map in 250 rpm steps (sinusoidal currents, duties held over one
period), and the switched simulation confirms the ripple at the point it finds (3.23 V against 3.21 V).

## Design choices

- **Datasheet switching energies in the loss model, not the ngspice model.** The behavioural VDMOS model has no
  reverse recovery and no package parasitics, and its E_on is 39-63 % and its E_off 41-71 % of the datasheet
  values, so ngspice is used for trends, voltages and timing and the loss model uses the vendor curves.
- **Event-based switched simulation over a fixed-step solver.** Cutting each PWM period at the actual edge times
  resolves dead time and narrow pulses exactly and lets energy be booked per edge at the instantaneous current;
  a fixed step would need a very small step to get the same edge timing.
- **A port of the P1 firmware SVPWM rather than a textbook version.** The same min-max code is checked against 168
  vectors generated by the C function, so the MATLAB and Python results describe the controller that firmware
  actually implements.
- **Synchronous rectification in the loss model.** The channel carries current in both directions and the body
  diode conducts only during dead time; for SiC MOSFETs this is how the device is driven, and it makes the
  conduction loss independent of modulation index and power factor.
- **Junction temperature as a fixed point.** R_DS(on) and the switching energies rise with T_j, so the map is
  solved self-consistently instead of at one assumed temperature.
- **Behavioural SPICE model fitted here rather than a vendor model.** No vendor model is redistributed; every
  parameter traces to a datasheet value in [`data/c3m0016120k.json`](../data/c3m0016120k.json).
- **Simscape cross-check reported as not done.** The attempt diverged at t = 0, so no Simscape numbers are given
  and the stage is excluded from `run_all`.

## Limits and assumptions

- Everything is simulation. Switching energies are the vendor's measured curves scaled to voltage, temperature and
  gate resistance; there is no double-pulse measurement of this design and no EMI analysis.
- The ngspice model is behavioural, a 25 C model, with reverse recovery turned off (E_on underestimated), no
  self-heating (the short-circuit current is an estimate, extrapolated beyond the 250 A fit) and no avalanche.
- The motor model is linear (no saturation or cross-coupling). Ld, Rs, J and B are labelled assumptions in
  [`data/motor_and_system.json`](../data/motor_and_system.json); motor losses are not in the efficiency.
- Coolant temperature, case-to-coolant thermal resistance, battery impedance and the two fault profiles are
  assumed values. Current sharing between paralleled devices is not simulated.
- The ANPC variant scales the 650 V device energies linearly from a single table point.
- MATLAB, Simulink and Simscape do not run in CI; the 29 MATLAB tests were run locally and their summary is
  committed. CI runs ruff, pytest and the ngspice studies.

## Where the numbers come from

| Headline result | Producing code | Output file |
|---|---|---|
| SVPWM bus utilisation gain 15.47 % (theory 15.47 %) | `run_all.m` `stage_modulation` | [`results/modulation_summary.json`](../results/modulation_summary.json) |
| Current THD SPWM vs SVPWM at 4200 rpm (above SPWM's linear limit): 2.71 % vs 2.23 % | `run_all.m` `stage_modulation` | [`results/modulation_thd.csv`](../results/modulation_thd.csv) |
| P1 SVPWM cross-check: 168 vectors, max duty difference 1.08e-7, 0 sector mismatches | `run_all.m` `stage_p1` | [`results/p1_svpwm_crosscheck.json`](../results/p1_svpwm_crosscheck.json) |
| VDMOS fit: R_DS(on) 16.00 mOhm, Q_g 209 nC vs 223 nC | `spice/invspice/studies.py` | [`results/spice/spice_summary.json`](../results/spice/spice_summary.json) |
| V_DS peak 1039 V and turn-off dv/dt 99 V/ns at 2.5 ohm / 20 nH | `spice/invspice/studies.py` | [`results/spice/overshoot_dvdt_vs_rg_lloop.csv`](../results/spice/overshoot_dvdt_vs_rg_lloop.csv) |
| Miller turn-on peak V_GS 5.07 V at 0 V off bias | `spice/invspice/studies.py` | [`results/spice/miller_turn_on.csv`](../results/spice/miller_turn_on.csv) |
| Dead time 0 ns: 4.24 mJ, 286 A bus peak | `spice/invspice/studies.py` | [`results/spice/dead_time_shoot_through.csv`](../results/spice/dead_time_shoot_through.csv) |
| DESAT soft turn-off 948 V vs hard 2257 V | `spice/invspice/studies.py` | [`results/spice/short_circuit_desat.csv`](../results/spice/short_circuit_desat.csv) |
| Dead-time voltage error at 50 N m / 300 rpm: -14.4 % uncompensated, -1.23 % compensated | `run_all.m` `stage_deadtime` | [`results/dead_time_effect.csv`](../results/dead_time_effect.csv) |
| Analytic vs switched loss: 159.8 W vs 157.0 W (+1.78 %) at 100 N m / 2000 rpm | `run_all.m` `stage_losses` | [`results/loss_crosscheck.csv`](../results/loss_crosscheck.csv) |
| Efficiency 99.32 % at 100 N m / 2000 rpm; T_j max over the map (cycle average) 96.5 C | `run_all.m` `stage_losses` | [`results/efficiency_summary.json`](../results/efficiency_summary.json) |
| Foster fit RMS log error 0.009; T_j ripple 37 K at 0.5 Hz; standstill 158 C at 250 A, 123 C at 202 A | `run_all.m` `stage_thermal` | [`results/thermal_summary.json`](../results/thermal_summary.json) |
| Capacitor ripple 83.3 A (Kolar) vs 83.0 A (switched); 2.62 V pp at 500 uF; largest swing at 400 N m / 2500 rpm: 3.23 V pp, C_min 201 uF | `run_all.m` `stage_dclink` | [`results/dc_link_sizing.json`](../results/dc_link_sizing.json) |
| Current loops: 1000 Hz, phase margin 63.0 deg, gain margin 10.5 dB; speed loop 10.3 Hz, 74.0 deg | `run_all.m` `stage_foc` | [`results/foc_design.json`](../results/foc_design.json) |
| Field weakening at 6000 rpm: 100.1 N m with FW, -270 N m without | `run_all.m` `stage_foc` | [`results/foc_design.json`](../results/foc_design.json) |
| 2-level vs ANPC loss at 100 N m / 2000 rpm: 172 W vs 120 W | `run_all.m` `stage_npc` | [`results/npc_trade.json`](../results/npc_trade.json), [`results/npc_trade_losses.csv`](../results/npc_trade_losses.csv) |
| DC-link overvoltage from steady -150 N m at 4000 rpm: 1200 V after 3.25 ms unprotected, 975 V with pulse inhibit, 905 V with ASC | `run_all.m` `stage_faults` | [`results/faults_matlab.json`](../results/faults_matlab.json) |
| 29 of 29 MATLAB tests pass | `matlab/scripts/run_tests.m` | [`results/matlab_test_results.txt`](../results/matlab_test_results.txt) |
