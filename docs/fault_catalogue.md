# Simulated fault catalogue with 8D-style notes

Every fault below was injected in simulation: the ngspice half-bridge model of one
C3M0016120K (`spice/invspice/studies.py`, results in `results/spice/`) or the MATLAB
event-based switched inverter model (`matlab/+inv/sim_switched.m`, stage `faults` of
`matlab/scripts/run_all.m`, results in `results/faults_matlab.json`). The symptoms, detection
and protection responses are simulated values, not measurements. The 8D notes are written as
if the symptom had been seen in a design review of these simulations: D1 (team) and D8
(recognition) are omitted, and D6/D7 point to the design change and the regression check in
this repo.

| ID | Fault | Injection | Model | Figure |
|---|---|---|---|---|
| F1 | Shoot-through (dead time too short) | dead time swept 0-400 ns at R_G,ext 2.5 and 10 ohm | ngspice half bridge, 800 V, 80 A | `results/figures/spice_faults_miller_deadtime_sc.png` |
| F2 | Gate ringing / Miller turn-on | R_G,ext 0-5 ohm x gate-loop L 2-40 nH; off-bias 0 / -4 V, clamp on/off | ngspice | `results/figures/spice_faults_miller_deadtime_sc.png`, `spice_overshoot_dvdt_didt.png` |
| F3 | DC-link overvoltage (regeneration with the battery contactor opening) | contactor opens at 10 ms while regenerating -150 N m at 4000 rpm | MATLAB switched model with dynamic DC link (500 uF) | `results/figures/faults_ov_overtemp.png` |
| F4 | Over-temperature / thermal runaway | coolant-flow loss at 10 s (R_th,cf x6, coolant +1 K/s, assumed profile) at 300 N m / 1500 rpm | MATLAB loss model + Foster network | `results/figures/faults_ov_overtemp.png` |
| F5 | Short circuit (hard switching fault) | high side turned on into a shorted low side | ngspice | `results/figures/spice_faults_miller_deadtime_sc.png` |

---

## F1 - Shoot-through from too short a dead time

**Symptom (simulated).** At R_G,ext = 2.5 ohm with 0 ns dead time the commutation edge
costs 4.24 mJ and the bus current peaks at 286 A against an 80 A load; at 10 ns it is still
2.02 mJ / 182 A. From 25 ns the bus peak equals the load current (80.0 A) and the edge loss
falls to 0.27-0.34 mJ. At R_G,ext = 10 ohm shoot-through persists up to 50 ns (88.5 A bus
peak) and is gone at 75 ns (`results/spice/dead_time_shoot_through.csv`).

**Detection / protection.** A real shoot-through of this size would not trip DESAT (the
current stays below the short-circuit level); it shows up as extra loss and heating, i.e.
as F4. Prevention is by design: the dead time is set with margin over the worst-case
turn-off time.

**8D note.**
- D2 Problem: bus current spike and multi-mJ extra loss per edge when dead time < 25 ns
  (2.5 ohm) or < 75 ns (10 ohm).
- D3 Containment: dead time fixed at 250 ns in all system-level simulations.
- D4 Root cause: the off-going device's turn-off delay plus fall time (data sheet 62 + 13 ns
  at 2.5 ohm, 203 + 45 ns at 20 ohm) exceeds the dead time, so both devices conduct.
  Raising R_G lengthens turn-off, so a dead time chosen at low R_G becomes unsafe.
- D5 Corrective action: requirement GD-7 (dead time >= 2x the shoot-through-free minimum at
  the slowest R_G, plus driver pulse-width distortion and skew, 30 + 30 ns).
- D6 Implementation: `P.sys.td = 250 ns` in `data/motor_and_system.json`; dead-time
  compensation in the FOC to remove the resulting voltage error (2.8 % to 0.3 % at
  100 N m / 2000 rpm, `results/dead_time_effect.csv`).
- D7 Prevention: the ngspice dead-time sweep is re-run in CI
  (`python -m spice.invspice.studies`); any change of R_G must re-run it.

## F2 - Gate ringing and Miller-induced turn-on

**Symptom (simulated).** With R_G,ext = 0 ohm the gate of the switching device rings to
-8.19 V with a 20 nH gate loop and -10.6 V with 40 nH, below the -8 V transient limit
(`results/spice/gate_ringing_map.csv`). With 0 V turn-off bias the gate of the off-state
device is pulled to 5.07 V by the Miller current during the other device's turn-on, above
V_th (2.5 V at 25 C, 2.1 V at 175 C); the energy of that edge rises from 0.26 mJ (-4 V bias)
to 1.14 mJ (`results/spice/miller_turn_on.csv`).

**Detection / protection.** Not detectable by the driver; prevented by gate-loop design
(R_G,ext >= 1 ohm, Kelvin source, short gate loop), -4 V turn-off bias and an active Miller
clamp (0 V bias + clamp: 1.89 V peak; -4 V + clamp: -2.55 V).

**8D note.**
- D2 Problem: gate overstress (V_GS < -8 V) and parasitic turn-on (V_GS > V_th).
- D3 Containment: R_G,ext = 2.5 ohm and -4 V off-bias in all simulations.
- D4 Root cause: an undamped gate loop (L_gate with C_iss, Q = sqrt(L/C)/R) rings when R_G
  is near zero; Miller turn-on is the C_gd * dv/dt current through the off-state gate
  impedance, which a 0 V bias leaves with only V_th of margin.
- D5 Corrective action: GD-5 (negative bias + Miller clamp) and GD-6 (gate loop <= 10 nH with
  R_G,ext >= 1 ohm) in `docs/gate_driver_and_module.md`.
- D6 Implementation: driver supplies +15 / -4 V; UCC21750 internal 4 A clamp.
- D7 Prevention: `spice/tests/test_ngspice_run.py` checks that overshoot rises with loop
  inductance and falls with R_G; the ringing map is regenerated in CI.

## F3 - DC-link overvoltage during regeneration (load dump)

**Symptom (simulated).** The motor regenerates -150 N m at 4000 rpm into the 800 V bus. At
10 ms the battery contactor opens. Without protection the 500 uF DC link passes the 1200 V device
rating after 3.25 ms and keeps rising: 1365 V after 5 ms, where the run stops (`results/faults_matlab.json`, `none`).

**Starting point of this run.** The controller starts in steady state, at an operating point solved for 90 %
of the bus voltage so that the current loop keeps some voltage margin. Before the fault the torque is
-148.9 N m at 104.5 A, and a test holds it within 2 % of the request. Energy balance agrees: about 62 kW
into 500 uF passes 1200 V after about 3.2 ms.

**Detection / protection.** The DC-link voltage is sampled every PWM period and compared with
the 900 V trip level. The trip occurs 0.70 ms after the contactor opens. Two responses were
simulated:
- Pulse inhibit (all gates off): the motor back-EMF (850 V line-line peak at 6000 rpm, 567 V
  at 4000 rpm) is below the bus voltage, but the stored stator current freewheels through
  the body diodes into the capacitor: 975 V, then the diodes block and the bus stays there. The result
  depends strongly on the current at the moment of the trip.
- Active short circuit (ASC, all three low-side switches on): the current circulates in the
  motor and the bus stops rising: peak 905 V; the current reaches 699 A peak (above
  the 202 A peak used for the 400 N m point), then oscillates with the stator time constant towards
  about 326 A, which keeps circulating while the motor turns.

**8D note.**
- D2 Problem: DC-link overvoltage above the device rating after a contactor opening while
  regenerating.
- D3 Containment: OV trip at 900 V with ASC as the reaction.
- D4 Root cause: the regenerated power has no path once the battery disconnects; 500 uF
  absorbs (1200^2 - 800^2)/2 * 500e-6 = 200 J before reaching 1200 V, which a 60 kW
  regenerating drive supplies in about 3 ms. With pulse inhibit, the energy in the stator current
  still goes into the capacitor.
- D5 Corrective action: ASC as the safe state, because it stops the bus almost at the trip level
  (905 V) whatever energy is stored in the stator. Pulse inhibit also stays below 1200 V at this
  point (975 V), because the back-EMF is under the bus voltage; it must be checked at every point
  where it is used. With equal sharing the 699 A peak is 233 A per device, below the data sheet's
  321 A pulsed rating (25 C case, pulse length limited by T_j). Current sharing and the motor's demagnetisation limit are open items.
- D6 Implementation: `ov_action = "asc"` option in `matlab/+inv/sim_switched.m`.
- D7 Prevention: `spice/tests/test_results.py::test_overvoltage_protection_ordering` checks
  that ASC < inhibit < unprotected in the committed results, and
  `test_overvoltage_runs_start_in_steady_state` that the torque before the fault is within 2 % of the request.

## F4 - Over-temperature / thermal runaway after coolant-flow loss

**Symptom (simulated).** At 300 N m / 1500 rpm (166.9 A peak phase current) the coolant flow is lost at 10 s.
This is modelled as the case-to-coolant thermal resistance rising x6 (0.35 to 2.1 K/W per
device) and the coolant warming at 1 K/s; both are an assumed fault profile, not data. The
junction temperature is the datasheet-fitted 3-term Foster network (sum 0.23 K/W) plus a
1 s case-to-coolant lag, driven by the loss model with R_DS(on)(T_j) and E_sw(T_j) from the
data sheet. Without derating T_j crosses 175 C 24.2 s after the fault and reaches 213 C 50 s
after it (`results/faults_matlab.json`, `derating_false`).

**Detection / protection.** An NTC on the cold plate (2 s lag, assumed) plus the loss model
gives a junction estimate; the current is derated linearly from 100 % at 140 C to 0 % at
160 C. With derating T_j stays below 150 C for 53 s after the fault; at 50 s the current
is down to 94.3 A peak, 56 % of the 166.9 A request (`derating_true`). The assumed coolant warms
without limit, so derating buys time rather than a steady state: 100 s after the fault the coolant and
the junction are both at 165 C and the current is zero. T_j is still below the 175 C rating there.

**Thermal runaway check.** The loop gain dP/dT_j x R_th at 150 C with the faulted thermal path
is 0.28 (`F4_loop_gain_dP_dT_Rth`), below 1: the R_DS(on) rise with temperature amplifies
the temperature rise by about 1/(1 - 0.28) = 1.39 but does not run away on its own at this
operating point; the over-temperature is driven by the loss of cooling.

**8D note.**
- D2 Problem: T_j above the 175 C rating after a coolant-flow loss at high torque.
- D3 Containment: torque derating on the junction estimate.
- D4 Root cause: the thermal path to the coolant dominates the junction-to-coolant resistance
  (0.35 K/W assumed vs 0.23 K/W junction-case), so its loss multiplies the temperature rise;
  R_DS(on) rises from 16 to 29 mOhm (25 to 175 C), adding positive feedback.
- D5 Corrective action: derating from a junction-temperature estimate (NTC + loss model,
  not the NTC alone, whose lag and offset hide fast junction rises); coolant-flow
  monitoring as an independent channel.
- D6 Implementation: derating law in stage `faults` of `matlab/scripts/run_all.m`.
- D7 Prevention: `matlab/tests` and `spice/tests/test_results.py` check that the efficiency
  map stays below the 150 C limit at the nominal thermal path.

## F5 - Short circuit and DESAT response

**Symptom (simulated).** Turning the high side on into a shorted low side at 800 V gives a
1626 A peak per device in the behavioural model. The behavioural VDMOS has no self-heating and
its transfer curve is fitted only up to 250 A, so this peak is an extrapolated estimate; the data sheet
gives no short-circuit current or withstand time for this part.

**Detection / protection.** UCC21750-class DESAT: 200 ns leading-edge blanking + 140 ns
(typ) / 230 ns (max) deglitch + 200 / 300 ns DESAT-to-output = 540 ns typ / 730 ns max to
start turn-off, plus the charge time of the DESAT blanking capacitor, which is still to be chosen.
The simulation applies this delay as a fixed time. With the 400 mA soft turn-off (modelled as 47.5 ohm) V_DS peaks at 948 V and
the device dissipates 0.41 J (typ) / 0.51 J (max delay). A hard turn-off of the same current
through 2.5 ohm gives 2257 V (no avalanche modelled). Without protection for 3 us the energy
is 1.65 J (`results/spice/short_circuit_desat.csv`).

**8D note.**
- D2 Problem: short-circuit current destroys the device within microseconds; a fast hard
  turn-off destroys it by overvoltage instead.
- D3 Containment: DESAT with soft turn-off.
- D4 Root cause: SiC MOSFETs have a high saturation current and a small die, so their
  short-circuit withstand time is short (3 us at 800 V for the CoolSiC module used as a
  reference, data sheet FS03MR12A6MA1LB Rev. 1.00); L * di/dt at a hard turn-off of kA-level
  current exceeds the 1200 V rating.
- D5 Corrective action: GD-3 (fast detection and turn-off start; 730 ns max simulated, plus the charge time of the DESAT blanking capacitor) and
  GD-4 (soft turn-off).
- D6 Implementation: driver selection (UCC21750 class) and DESAT diode/resistor network.
- D7 Prevention: the short-circuit study runs in CI; a device with a specified withstand time
  (or a module) is preferred, see `docs/gate_driver_and_module.md`.
