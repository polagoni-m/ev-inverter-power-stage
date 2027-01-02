# Gate driver requirements and power module vs discrete

All numbers below are from the cited data sheets or from the committed simulation results.
Simulation results come from the behavioural ngspice model of one C3M0016120K
(`results/spice/`), at 25 C. They are simulated, not measured.

## 1. Isolated gate driver requirements

Reference driver: TI UCC21750 (data sheet SLUSD78C, revised January 2023), an isolated
single-channel SiC/IGBT driver with DESAT, soft turn-off and an active Miller clamp.

| ID | Requirement | Derivation | Reference part value | Status |
|---|---|---|---|---|
| GD-1 | Gate voltage +15 V / -4 V | C3M0016120K recommended operating V_GS = -4/+15 V; absolute transient limits -8/+19 V (data sheet p.1) | driver supplies are external; 33 V max VDD-VEE | design choice |
| GD-2 | CMTI >= 2x the highest simulated switch-node dv/dt | worst simulated dv/dt at R_G,ext = 0 ohm is 266 V/ns (turn-off, 20 nH loop); at the chosen 2.5 ohm it is 99 V/ns with a 20 nH loop, but 156 V/ns with 60 nH (`overshoot_dvdt_vs_rg_lloop.csv`) | 150 V/ns min | meets at 2.5 ohm with a power loop <= 40 nH (1.5x margin at 20 nH, not 2x); a part with >= 200 V/ns CMTI is preferred if R_G is reduced |
| GD-3 | Short-circuit detection and turn-off within the device's withstand time | C3M0016120K data sheet gives no short-circuit withstand time. The CoolSiC module FS03MR12A6MA1LB states t_SC = 3 us at 800 V (data sheet Rev. 1.00, Table 4); used here only as an order-of-magnitude reference for 1200 V SiC | DESAT: blanking 200 ns + deglitch 140 ns typ (230 max) + DESAT-to-OUTL 200 ns typ (300 max) = 540 ns typ / 730 ns max, plus the charge time of the DESAT blanking capacitor | simulated in `short_circuit_desat.csv` |
| GD-4 | Soft turn-off after a short circuit, V_DS peak < 1200 V | hard turn-off of the short-circuit current with 2.5 ohm gives a simulated 2257 V peak (no avalanche in the model; a real device would avalanche and likely fail); soft turn-off (400 mA, modelled as 47.5 ohm) gives 948 V | 400 mA typ soft turn-off | simulated |
| GD-5 | Hold-off against Miller-induced turn-on | with 0 V off-bias the off-state device's gate reaches 5.07 V (> V_th 2.5 V at 25 C, 2.1 V at 175 C) during a 0 ohm turn-on of the other device; with -4 V off-bias 0.61 V; an active Miller clamp brings the 0 V case to 1.89 V (`miller_turn_on.csv`) | 4 A internal clamp, 0.6 ohm, threshold VEE + 2 V | negative bias selected; clamp kept as second barrier |
| GD-6 | Gate-loop inductance <= 10 nH with R_G,ext >= 1 ohm | at R_G,ext = 0 ohm a 20 nH gate loop rings to -8.19 V and 40 nH to -10.6 V, below the -8 V limit; with R_G,ext >= 1 ohm no case up to 40 nH crosses -8 V or +19 V (`gate_ringing_map.csv`) | n/a | layout requirement |
| GD-7 | Dead time >= 2x the minimum shoot-through-free value at the slowest gate resistor | shoot-through (bus current above the 80 A load) disappears at >= 25 ns (2.5 ohm) and >= 75 ns (10 ohm) (`dead_time_shoot_through.csv`). Data sheet t_d(off) + t_f = 62 + 13 = 75 ns at 2.5 ohm, 800 V, 80 A; driver pulse-width distortion 30 ns max and part-to-part skew 30 ns max add 60 ns. Chosen 250 ns | t_PD 60/90/130 ns | met (250 ns) |
| GD-8 | Isolation for an 800 V bus | working voltage and creepage must be checked against the system insulation coordination (see `standards_checklist.md`) | 5.7 kV_RMS withstand isolation voltage, 60 s (data sheet) | open item |
| GD-9 | Peak gate current for 2.5 ohm | (15 - (-4)) V / (2.5 + 2.6 ohm internal) = 3.7 A per device; three devices per position with individual gate resistors = 11 A from one channel, above the 10 A rating | 10 A peak | one driver channel per two devices, or a booster stage |

Dead-time cost: at 250 ns the second edge (body-diode conduction before the hard turn-on) costs
0.94 mJ against 0.85 mJ at 50 ns (2.5 ohm, `dead_time_shoot_through.csv`), and the
switched inverter model shows a 2.8 % fundamental-voltage error at 100 N m / 2000 rpm without
compensation and 0.3 % with the P1-style compensation (`results/dead_time_effect.csv`).

## 2. Power module vs paralleled discretes

| Item | 3 x C3M0016120K per switch (this design) | Infineon FS03MR12A6MA1LB (HybridPACK Drive CoolSiC) |
|---|---|---|
| Source | Wolfspeed data sheet Rev. 5, Nov 2025 | Infineon data sheet Rev. 1.00, 2021-03-23 |
| Rating per switch | 3 x 90 A at T_C = 100 C (table p.1) | 400 A nominal, T_F = 60 C |
| R_DS(on) per switch, 25 C | 16 / 3 = 5.3 mOhm | 2.75 mOhm |
| R_DS(on) per switch, hot | 29 / 3 = 9.7 mOhm at 175 C | 4.55 mOhm at 150 C |
| E_on + E_off | 3 x (1.66 + 0.66) mJ at 80 A each, 800 V, 25 C, 2.5 ohm (Fig. 24) | 19.48 + 17.61 mJ at 400 A, 600 V, 25 C, 5.1 ohm |
| Thermal path | 0.23 K/W junction-case per device + insulating pad (0.35 K/W assumed here) | 0.10 K/W junction-fluid per MOSFET (pin-fin baseplate, 10 l/min) |
| Stray inductance | set by the PCB/busbar layout (20 nH per device path assumed in the ngspice study) | 8.5 nH module L_sDS |
| Short-circuit rating | not specified | t_SC = 3 us at 800 V, I_SC 5300 A (25 C) |
| Creepage / clearance | 8 mm drain-source on the package | 9.0 mm / 4.5 mm terminal-to-heatsink |
| Gate drive | 18 gate resistors, current sharing depends on layout symmetry and V_th spread | one gate per switch (1.32 uC Q_G) |
| Integration | NTC must be added near the devices | NTC integrated, PressFIT, mass 720 g |

What follows: the module has about half the on-resistance per switch, a lower and
specified thermal resistance to the coolant, a specified short-circuit time and a defined
stray inductance. Discretes give lower part cost at low volume, flexible current scaling and
second sources, but move the hard problems (current sharing, layout inductance, insulation
and cooling of 18 packages) to the board. For a traction inverter above about 100 kW a
module (or a molded half-bridge) is the usual choice; this study keeps discretes because the
data sheet gives the full set of curves needed for the loss model and the ngspice fit.
