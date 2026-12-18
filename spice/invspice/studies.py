"""ngspice studies of the gate loop and the half-bridge (all per device, 25 C model).

python -m spice.invspice.studies --out results/spice
"""

from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path

import numpy as np

from . import device, ngspice
from .halfbridge import HB, dpt_gate, simulate, switching_metrics, trapz

ROOT = Path(__file__).resolve().parents[2]
T_ON, T_OFF = 100e-9, 700e-9


def _write_csv(path: Path, rows: list[dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        for r in rows:
            w.writerow({k: (f"{v:.6g}" if isinstance(v, float) else v) for k, v in r.items()})


def _dpt(p, **kw) -> tuple[dict, dict, HB]:
    hb = HB(**kw)
    hb.gate_l = dpt_gate(T_ON, T_OFF, hb)
    r = simulate(p, hb)
    return switching_metrics(r, hb, T_ON, T_OFF), r, hb


# ------------------------------------------------------------------------------------------
def characterise(p: dict, ds: dict, out: Path) -> dict:
    tr = ds["transfer_25C"]
    idm = device.transfer(p, tr["vgs_V"])
    rows = [{"vgs_V": v, "id_datasheet_A": i, "id_model_A": float(m)} for v, i, m in zip(tr["vgs_V"], tr["id_A"], idm, strict=True)]
    _write_csv(out / "model_vs_datasheet_transfer.csv", rows)
    c = ds["capacitance"]
    cm = device.capacitances(p, c["vds_V"])
    rows = [{"vds_V": v, "coss_datasheet_pF": a, "coss_model_pF": float(cm["coss"][k] * 1e12),
             "crss_datasheet_pF": b, "crss_model_pF": float(cm["crss"][k] * 1e12), "ciss_model_pF": float(cm["ciss"][k] * 1e12)}
            for k, (v, a, b) in enumerate(zip(c["vds_V"], c["coss_pF"], c["crss_pF"], strict=True))]
    _write_csv(out / "model_vs_datasheet_capacitance.csv", rows)
    bd = ds["body_diode"]
    vm = device.body_diode(p, bd["isd_A"])
    rows = [{"isd_A": i, "vsd_datasheet_V": v, "vsd_model_V": float(m)} for i, v, m in zip(bd["isd_A"], bd["vsd_V"], vm, strict=True)]
    _write_csv(out / "model_vs_datasheet_body_diode.csv", rows)
    # Eoss at 800 V from the model's Coss(V) (fine grid, trapezoid of Coss * V)
    vg = np.linspace(0.05, 1000, 200)
    cc = device.capacitances(p, vg)["coss"]
    e = np.concatenate([[0], np.cumsum(0.5 * (cc[1:] * vg[1:] + cc[:-1] * vg[:-1]) * np.diff(vg))])
    eoss800 = float(np.interp(800, vg, e)) * 1e6
    eoss1000 = float(e[-1]) * 1e6
    qg = gate_charge(p)
    summary = {
        "rds_on_80A_15V_mohm": device.on_resistance(p, 80, 15) * 1e3,
        "rds_on_datasheet_mohm": ds["static"]["rds_on_25C_ohm"]["value"] * 1e3,
        "eoss_800V_model_uJ": eoss800, "eoss_800V_datasheet_uJ": ds["capacitance"]["eoss_800V_uJ"]["value"],
        "eoss_1000V_model_uJ": eoss1000, "eoss_1000V_datasheet_uJ": ds["capacitance"]["eoss_1000V_uJ"]["value"],
        "transfer_max_rel_err": float(np.max(np.abs(idm / np.array(tr["id_A"]) - 1))),
        "coss_max_rel_err": float(np.max(np.abs(cm["coss"] * 1e12 / np.array(c["coss_pF"]) - 1))),
        "crss_max_rel_err": float(np.max(np.abs(cm["crss"] * 1e12 / np.array(c["crss_pF"]) - 1))),
        "body_diode_max_abs_err_V": float(np.max(np.abs(vm - np.array(bd["vsd_V"])))),
        **qg,
    }
    return summary


def gate_charge(p: dict) -> dict:
    """Constant 50 mA gate current into the DUT of the clamped inductive circuit (800 V, 80 A)."""
    ig = 0.05
    net = "\n".join([
        "* gate charge", device.model_card(p),
        "Vbus bus 0 800", "Iload bus sw 80", "Dfw sw bus dfw", ".model dfw D(Is=1e-12 N=1.5 Rs=1e-3 Cjo=1n)",
        "ML sw g 0 c3m16", "Vneg gn 0 -4", "Rhold gn g 1e6",
        f"Ig 0 g PULSE(0 {ig} 10n 1n 1n 10u 20u)",
        "Dclamp g gc dfw", "Vc gc 0 15",
        ".option method=gear", ".tran 1n 6u 0 1n",
        ".control", "run", "set wr_singlescale", "set wr_vecnames", "wrdata out.txt v(g) v(sw)", ".endc", ".end"]) + "\n"
    out = ngspice.run(net)
    t, vg, vd = out["time"], out["v(g)"], out["v(sw)"]
    q = np.maximum(t - 10e-9, 0) * ig * 1e9  # nC
    q15 = float(np.interp(14.9, vg, q)) if vg.max() > 14.9 else float("nan")
    # Miller plateau: VGS while VDS falls from 90 % to 10 % of 800 V
    k90 = np.argmax(vd < 720)
    k10 = np.argmax(vd < 80)
    return {"qg_model_nC": q15, "qg_datasheet_nC": 223,
            "plateau_vgs_start_V": float(vg[k90]), "plateau_vgs_end_V": float(vg[k10]),
            "qgd_model_nC": float(q[k10] - q[k90]), "qgd_datasheet_nC": 65,
            "plateau_datasheet_V": "5.7-8.0 (plot Fig. 12)",
            "_curve": {"q_nC": q.tolist()[::20], "vgs_V": vg.tolist()[::20]}}


# ------------------------------------------------------------------------------------------
def rg_and_current_sweep(p: dict, ds: dict, out: Path) -> list[dict]:
    rows = []
    sw = ds["switching_energy_vs_rg"]
    for rg, eon_ds, eoff_ds in zip(sw["rg_ext_ohm"], sw["eon_mJ"], sw["eoff_mJ"], strict=True):
        m, _, _ = _dpt(p, rg_on=rg, rg_off=rg, i_load=80.28)
        rows.append({"sweep": "rg", "rg_ext_ohm": rg, "id_A": 80.28, "eon_model_mJ": m["eon_mJ"], "eon_datasheet_mJ": eon_ds,
                     "eoff_model_mJ": m["eoff_mJ"], "eoff_datasheet_mJ": eoff_ds})
    se = ds["switching_energy_vs_id"]
    for i, eon_ds, eoff_ds in zip(se["id_A"], se["eon_800V_mJ"], se["eoff_800V_mJ"], strict=True):
        m, _, _ = _dpt(p, rg_on=2.5, rg_off=2.5, i_load=i)
        rows.append({"sweep": "id", "rg_ext_ohm": 2.5, "id_A": i, "eon_model_mJ": m["eon_mJ"], "eon_datasheet_mJ": eon_ds,
                     "eoff_model_mJ": m["eoff_mJ"], "eoff_datasheet_mJ": eoff_ds})
    _write_csv(out / "switching_vs_datasheet.csv", rows)
    return rows


def parasitic_sweep(p: dict, out: Path) -> list[dict]:
    rows = []
    for rg in [0.0, 2.5, 5.0, 10.0, 20.0]:
        for lp in [5e-9, 10e-9, 20e-9, 40e-9, 60e-9]:
            m, _, _ = _dpt(p, rg_on=rg, rg_off=rg, l_loop=lp)
            rows.append({"rg_ext_ohm": rg, "l_loop_nH": lp * 1e9, **{k: m[k] for k in [
                "eon_mJ", "eoff_mJ", "vds_peak_V", "overshoot_V", "id_peak_on_A", "dvdt_on_V_ns", "dvdt_off_V_ns",
                "didt_on_A_ns", "vgs_h_peak_V"]}})
    _write_csv(out / "overshoot_dvdt_vs_rg_lloop.csv", rows)
    return rows


def gate_ringing(p: dict, out: Path) -> list[dict]:
    rows = []
    for rg in [0.0, 1.0, 2.5, 5.0]:
        for lg in [2e-9, 5e-9, 10e-9, 20e-9, 40e-9]:
            m, _, _ = _dpt(p, rg_on=rg, rg_off=rg, l_gate=lg)
            rows.append({"rg_ext_ohm": rg, "l_gate_nH": lg * 1e9, "vgs_max_V": m["vgs_max_V"], "vgs_min_V": m["vgs_min_V"],
                         "exceeds_19V": int(m["vgs_max_V"] > 19.0), "below_minus8V": int(m["vgs_min_V"] < -8.0)})
    _write_csv(out / "gate_ringing_map.csv", rows)
    return rows


def miller_turn_on(p: dict, out: Path) -> tuple[list[dict], dict]:
    """Off-state high-side device during a fast low-side turn-on (R_g,on = 0 ohm)."""
    rows, waves = [], {}
    cases = [("-4 V off, no clamp", -4.0, False), ("0 V off, no clamp", 0.0, False),
             ("0 V off, active Miller clamp", 0.0, True), ("-4 V off, active Miller clamp", -4.0, True)]
    for name, voff, clamp in cases:
        hb = HB(rg_on=0.0, rg_off=0.0, rg_h_on=10.0, rg_h_off=10.0, vgs_off=voff, miller_clamp_h=clamp, l_gate=10e-9)
        hb.gate_l = dpt_gate(T_ON, T_OFF, hb)
        r = simulate(p, hb)
        t = r["t"]
        w = (t > T_ON) & (t < T_ON + 150e-9)
        # shoot-through charge: high-side channel/diode current above the freewheel level, beyond -I_load
        e_dev = trapz((r["vds_l"] * r["id_l"] + r["vds_h"] * r["id_h"])[w], t[w])
        rows.append({"case": name, "vgs_off_V": voff, "miller_clamp": int(clamp),
                     "vgs_h_peak_V": float(r["vgs_h"][w].max()), "vth_25C_V": 2.5, "vth_175C_V": 2.1,
                     "id_l_peak_A": float(r["id_l"][w].max()), "turn_on_energy_both_devices_mJ": e_dev * 1e3})
        waves[name] = {"t_ns": ((t[w] - T_ON) * 1e9).tolist()[::4], "vgs_h": r["vgs_h"][w].tolist()[::4]}
    _write_csv(out / "miller_turn_on.csv", rows)
    return rows, waves


def dead_time_sweep(p: dict, out: Path) -> list[dict]:
    """Leg with 80 A flowing out of the switch node. Edge A: high off -> low on (shoot-through risk).
    Edge B: low off -> high on (dead time = body-diode conduction before a hard turn-on)."""
    rows = []
    for rg in [2.5, 10.0]:
        for td in [0, 10e-9, 25e-9, 50e-9, 75e-9, 100e-9, 150e-9, 250e-9, 400e-9]:
            hb = HB(load="out", i_load=80.0, rg_on=rg, rg_off=rg, t_stop=1.6e-6)
            t1, t2 = 200e-9, 900e-9
            on, off, tr = hb.vgs_on, hb.vgs_off, 2e-9
            hb.gate_h = [(0, on), (t1, on), (t1 + tr, off), (t2 + td, off), (t2 + td + tr, on)]
            hb.gate_l = [(0, off), (t1 + td, off), (t1 + td + tr, on), (t2, on), (t2 + tr, off)]
            r = simulate(p, hb)
            t = r["t"]
            ploss = r["vds_l"] * r["id_l"] + r["vds_h"] * r["id_h"]
            wa = (t >= t1) & (t < t1 + 500e-9)
            wb = (t >= t2) & (t < t2 + 600e-9)
            rows.append({"rg_ext_ohm": rg, "dead_time_ns": td * 1e9,
                         "edgeA_loss_mJ": trapz(ploss[wa], t[wa]) * 1e3,
                         "edgeA_bus_peak_A": float(r["i_bus"][wa].max()),
                         "edgeA_low_side_peak_A": float(r["id_l"][wa].max()),
                         "edgeB_loss_mJ": trapz(ploss[wb], t[wb]) * 1e3,
                         "edgeB_bus_peak_A": float(r["i_bus"][wb].max())})
    _write_csv(out / "dead_time_shoot_through.csv", rows)
    return rows


def short_circuit(p: dict, drv: dict, out: Path) -> tuple[list[dict], dict]:
    """Hard-switch fault: low side held on, high side turned on into the short (per device).
    DESAT turn-off after LEB + deglitch + propagation (UCC21750 typ / max)."""
    leb = drv["desat_leading_edge_blank_ns"]
    t_det_typ = (leb + drv["desat_deglitch_ns"][1] + drv["desat_to_outl_ns_typ_max"][0]) * 1e-9
    t_det_max = (leb + drv["desat_deglitch_ns"][2] + drv["desat_to_outl_ns_typ_max"][1]) * 1e-9
    r_soft = (15.0 + 4.0) / (drv["soft_turnoff_mA"][1] * 1e-3)
    rows, waves = [], {}
    cases = [("DESAT typ, soft turn-off", t_det_typ, r_soft), ("DESAT max, soft turn-off", t_det_max, r_soft),
             ("DESAT typ, hard turn-off 2.5 ohm", t_det_typ, 2.5), ("no protection until 3 us, hard turn-off", 3.0e-6, 2.5)]
    for name, tdet, roff in cases:
        t0 = 100e-9
        hb = HB(load="out", i_load=0.0, rg_h_on=2.5, rg_h_off=roff, t_stop=t0 + tdet + 1.5e-6, t_step=0.1e-9)
        on, off, tr = hb.vgs_on, hb.vgs_off, 2e-9
        hb.gate_l = [(0, on)]
        hb.gate_h = [(0, off), (t0, off), (t0 + tr, on), (t0 + tdet, on), (t0 + tdet + tr, off)]
        r = simulate(p, hb)
        t = r["t"]
        e = trapz((r["vds_h"] * r["id_h"]), t)
        rows.append({"case": name, "t_detect_ns": tdet * 1e9, "rg_off_ohm": roff,
                     "i_peak_A": float(r["id_h"].max()), "vds_peak_V": float(r["vds_h"][t > t0 + tdet].max()),
                     "energy_J": e, "within_3us_tsc": int(tdet <= 3.0e-6)})
        waves[name] = {"t_us": (t * 1e6).tolist()[::10], "id": r["id_h"].tolist()[::10], "vds": r["vds_h"].tolist()[::10]}
    _write_csv(out / "short_circuit_desat.csv", rows)
    return rows, waves


def main(argv=None) -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(ROOT / "results" / "spice"))
    ap.add_argument("--refit", action="store_true", help="refit the model instead of reading vdmos_fit.json")
    a = ap.parse_args(argv)
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    ds = device.datasheet()
    fit_file = ROOT / "results" / "spice" / "vdmos_fit.json"
    if a.refit or not fit_file.exists():
        p = device.fit_all()
    else:
        p = json.loads(fit_file.read_text())["params"]
    (out / "vdmos_fit.json").write_text(json.dumps({"device": "C3M0016120K (behavioural VDMOS, fitted to datasheet)",
                                                     "params": p, "model_card": device.model_card(p)}, indent=2))
    (out / "ngspice_version.txt").write_text(ngspice.version() + "\n")
    summary = {"characterisation": characterise(p, ds, out)}
    curve = summary["characterisation"].pop("_curve")
    rows_sw = rg_and_current_sweep(p, ds, out)
    rows_par = parasitic_sweep(p, out)
    rows_ring = gate_ringing(p, out)
    rows_mil, waves_mil = miller_turn_on(p, out)
    rows_dt = dead_time_sweep(p, out)
    rows_sc, waves_sc = short_circuit(p, device.other_parts()["UCC21750"], out)
    nom = next(r for r in rows_par if r["rg_ext_ohm"] == 2.5 and r["l_loop_nH"] == 20)
    summary["nominal_2p5ohm_20nH"] = nom
    rg_rows = [r for r in rows_sw if r["sweep"] == "rg"]
    summary["eon_model_over_datasheet_rg"] = [r["eon_model_mJ"] / r["eon_datasheet_mJ"] for r in rg_rows]
    summary["eoff_model_over_datasheet_rg"] = [r["eoff_model_mJ"] / r["eoff_datasheet_mJ"] for r in rg_rows]
    summary["gate_ringing_violations"] = [r for r in rows_ring if r["exceeds_19V"] or r["below_minus8V"]]
    summary["miller"] = rows_mil
    a25 = [r for r in rows_dt if r["rg_ext_ohm"] == 2.5]
    summary["dead_time_rg2p5"] = {"min_edgeA_loss_mJ": min(r["edgeA_loss_mJ"] for r in a25),
                                  "edgeA_loss_0ns_mJ": a25[0]["edgeA_loss_mJ"],
                                  "edgeA_bus_peak_0ns_A": a25[0]["edgeA_bus_peak_A"]}
    summary["short_circuit"] = rows_sc
    (out / "spice_summary.json").write_text(json.dumps(summary, indent=2, default=float))
    (out / "waves.json").write_text(json.dumps({"gate_charge": curve, "miller": waves_mil, "short_circuit": waves_sc}))
    print(json.dumps(summary, indent=1, default=float)[:4000])


if __name__ == "__main__":
    main()
