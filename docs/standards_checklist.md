# Design-review checklist: insulation, derating and related standards

This is a **design-review checklist** for a simulated 800 V inverter study. It is not a
qualification record and makes no claim that the design meets any standard. It lists clause
numbers and topics only; the standard texts are not reproduced. Check each clause against the
edition in force before use. "Value from standard" cells are left for the reviewer to fill
from the licensed standard.

## A. Insulation coordination (IEC 60664-1:2020, Ed. 3.0)

| # | Topic | Clause | Design input from this repo | Value from standard | Review status |
|---|---|---|---|---|---|
| A1 | Overvoltage category / impulse voltage of the HV DC circuit | 4.3 (overvoltage categories), 5.1 (clearances) | DC link 800 V nominal, 550-850 V range, 900 V OV trip (`data/motor_and_system.json`); simulated switching overshoot 1039 V at 2.5 ohm / 20 nH (`results/spice/spice_summary.json`) | | open |
| A2 | Pollution degree of the power board micro-environment | 4.6 | assume PD2 (coated board in a sealed housing); to be confirmed | | open |
| A3 | Clearance for the working and recurring peak voltage | 5.1 and Annex F (clearance tables) | recurring peak = 1039 V simulated (switching overshoot), above the DC working voltage | | open |
| A4 | Creepage distance for the rms working voltage, material group by CTI | 5.2 and Annex F (creepage tables) | C3M0016120K package drain-source creepage 8 mm (data sheet); module FS03MR12A6MA1LB 9.0 mm creepage / 4.5 mm clearance terminal-to-heatsink | | open |
| A5 | Solid insulation, including partial discharge for high-frequency / high dv/dt stress | 5.3, 6.1.3 (partial discharge test) | simulated switch-node dv/dt 99 V/ns at 2.5 ohm / 20 nH (156 V/ns at 60 nH), 266 V/ns at 0 ohm (`overshoot_dvdt_vs_rg_lloop.csv`) | | open |
| A6 | Altitude correction of clearances | 5.1 and Annex A | vehicle operating altitude to be specified | | open |
| A7 | Gate driver isolation barrier | (component standard: IEC 60747-17 / VDE 0884-17 for magnetic and capacitive isolators) | UCC21750: 5.7 kV_RMS 60 s withstand (data sheet SLUSD78C) | | open |

## B. Drive and vehicle electrical safety (topics only)

| # | Standard | Topic to review | Link to this repo |
|---|---|---|---|
| B1 | IEC 61800-5-1 (adjustable speed electrical power drive systems, safety) | protective separation, insulation tests, temperature limits of the PDS | thermal results `results/efficiency_summary.json`, fault F4 in `docs/fault_catalogue.md` |
| B2 | ISO 6469-3 (EV safety, electrical safety) | protection against electric shock, isolation resistance, voltage class B | 800 V DC link is voltage class B |
| B3 | ISO 21498-1 (electrically propelled road vehicles, voltage sub-classes) | operating range of the 800 V class bus | 550-850 V range assumed in `data/motor_and_system.json` |
| B4 | ISO 26262 (functional safety) | safe state of the inverter (active short circuit vs pulse inhibit) after a fault | fault F3 in `docs/fault_catalogue.md` compares ASC and pulse inhibit in simulation |
| B5 | AEC-Q101 (discrete semiconductors) / AQG 324 (power modules) | automotive qualification of the chosen parts is the vendor's statement; it is not checked here | the C3M0016120K data sheet should be checked for an automotive-grade variant before selection |

## C. Derating checklist (design rules used in this study)

| # | Item | Rule used here | Simulated / datasheet value | Margin |
|---|---|---|---|---|
| C1 | V_DS peak | <= 80 % of 1200 V = 960 V for repetitive switching | 1039 V at 2.5 ohm / 20 nH loop; 885 V at 5 nH (`overshoot_dvdt_vs_rg_lloop.csv`) | not met at 20 nH; loop inductance <= 10 nH required (956 V) |
| C2 | Junction temperature | T_j <= 150 C continuous (175 C rating) | max simulated T_j over the efficiency map in `results/efficiency_summary.json` | see README |
| C3 | Gate voltage | within -8/+19 V transient, -4/+15 V operating | ringing map: only R_G,ext = 0 ohm with >= 20 nH gate loop goes below -8 V (`gate_ringing_map.csv`) | met for R_G,ext >= 1 ohm |
| C4 | DC-link capacitor ripple current | rated rms current >= simulated worst case + 20 % | worst case in `results/dc_link_sizing.json` | capacitor part not selected |
| C5 | Driver peak current | <= rated 10 A | 11 A for three devices from one channel (`docs/gate_driver_and_module.md`, GD-9) | not met; split the channel |
