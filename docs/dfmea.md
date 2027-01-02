# Design FMEA (DFMEA-style risk sheet) for the simulated power stage

Scope: the 800 V two-level SiC inverter in this repo (3 x C3M0016120K per switch, isolated
gate driver of the UCC21750 class, 500 uF DC link, FOC/SVPWM control). This is a design-review
worksheet for a simulation study. Severity (S), occurrence (O) and detection (D) are
engineering-judgement ratings on 1-10 scales (AIAG-style: 10 = worst); they are estimates,
not field data. RPN = S x O x D. "Evidence" links to the committed simulation result that
supports the cause, the effect or the mitigation. "O/D after" are the ratings expected once
the mitigation is in place.

| ID | Item / function | Failure mode | Effect | Cause | S | O | D | RPN | Mitigation (design action) | O/D after | RPN after | Simulation evidence |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| FM-01 | Half-bridge dead time | shoot-through at each commutation | bus current spike, multi-mJ extra loss per edge, device overheating | dead time below the turn-off delay + fall time; R_G increased without re-checking dead time | 8 | 4 | 5 | 160 | dead time 250 ns vs >= 75 ns shoot-through-free at 10 ohm (GD-7); dead-time compensation for the voltage error | 2 / 3 | 48 | `results/spice/dead_time_shoot_through.csv`: 0 ns gives 4.24 mJ and 286 A bus peak at 2.5 ohm; fault F1 |
| FM-02 | Gate loop | gate ringing beyond -8/+19 V | gate-oxide overstress, false turn-on | gate-loop inductance >= 20 nH with R_G,ext = 0 ohm | 7 | 3 | 6 | 126 | R_G,ext >= 1 ohm, Kelvin-source package, gate loop <= 10 nH (GD-6) | 1 / 4 | 28 | `results/spice/gate_ringing_map.csv`; fault F2 |
| FM-03 | Off-state device | Miller-induced (parasitic) turn-on | partial shoot-through, extra loss | 0 V turn-off bias with high dv/dt | 7 | 5 | 6 | 210 | -4 V turn-off bias plus active Miller clamp (GD-5) | 2 / 4 | 56 | `results/spice/miller_turn_on.csv`: 5.07 V peak at 0 V bias vs 0.61 V at -4 V |
| FM-04 | Power loop | turn-off overvoltage above the 1200 V rating | avalanche, device failure | power-loop inductance too high, R_G too low | 9 | 4 | 5 | 180 | loop inductance <= 10 nH (busbar / PCB layout), R_G chosen from the overshoot map; snubber capacitor if needed | 2 / 4 | 72 | `results/spice/overshoot_dvdt_vs_rg_lloop.csv`: 1039 V at 20 nH, 1459 V at 0 ohm / 20 nH |
| FM-05 | Switch / load | short circuit (phase-to-phase or shoot-through by fault) | device destruction within microseconds | insulation fault, control fault | 10 | 2 | 4 | 80 | DESAT detection with 540 ns typ / 730 ns max response (plus blanking-capacitor charge time) and soft turn-off (GD-3, GD-4) | 2 / 2 | 40 | `results/spice/short_circuit_desat.csv`: soft turn-off peak 948 V vs 2257 V hard turn-off |
| FM-06 | DC link | overvoltage during regeneration when the battery contactor opens | DC-link capacitor and device overvoltage | load dump in regen; no braking path | 9 | 3 | 4 | 108 | OV trip at 900 V with active short circuit (ASC) as the safe state; it leaves more voltage margin than pulse inhibit | 3 / 2 | 54 | `results/faults_matlab.json`: 905 V with ASC, 975 V with pulse inhibit; unprotected passes 1200 V after 3.25 ms |
| FM-07 | Thermal path | over-temperature / thermal runaway (R_DS(on) rises with T_j) | device wear-out or failure | degraded thermal interface or coolant failure | 8 | 3 | 5 | 120 | NTC / T_j estimate with current derating above a threshold | 3 / 2 | 48 | `results/faults_matlab.json` (F4 block); fault F4 |
| FM-08 | Gate driver isolation | CMTI upset (false pulse or latch-up) | shoot-through, loss of control | switch-node dv/dt above the driver CMTI | 8 | 2 | 6 | 96 | CMTI >= 150 V/ns driver; R_G >= 2.5 ohm with a power loop <= 20 nH keeps the simulated dv/dt at <= 99 V/ns (GD-2) | 1 / 6 | 48 | `results/spice/overshoot_dvdt_vs_rg_lloop.csv` |
| FM-09 | Parallel devices | unequal current sharing between the 3 devices | one device hotter than the others | V_th and R_DS(on) spread, asymmetric layout | 6 | 5 | 7 | 210 | symmetric layout, individual gate resistors, R_DS(on) positive temperature coefficient (15.6 -> 29 mOhm, -50 -> 175 C) helps static sharing | 3 / 7 | 126 | not simulated (open item); R_DS(on)(T_j) in `data/c3m0016120k.json` |
| FM-10 | Current control | current-loop instability or poor transient | torque ripple, overcurrent trip | PI gains designed with the wrong inductance; delay not included | 6 | 3 | 3 | 54 | PI by pole-zero cancellation with the 1.5-sample delay in the loop model; phase margin checked | 2 / 3 | 36 | `results/foc_design.json` |
| FM-11 | Current control at high speed | loss of current control (voltage saturation) | torque collapse, uncontrolled regeneration | no field weakening at low DC-link voltage | 7 | 4 | 4 | 112 | voltage-feedback field weakening | 2 / 4 | 56 | `results/foc_design.json` (fw_false / fw_true at 600 V) |
| FM-12 | DC-link capacitor | ripple-current overheating | capacitor wear-out | capacitor sized for capacitance only | 6 | 3 | 5 | 90 | size for the simulated worst-case rms ripple current + margin | 2 / 5 | 60 | `results/dc_link_sizing.json` |

Highest RPN before mitigation: FM-03 (Miller turn-on) and FM-09 (current sharing), both 210.
FM-09 remains the main open risk because current sharing between paralleled discretes is not
simulated here; a module (see `gate_driver_and_module.md`) removes it.
