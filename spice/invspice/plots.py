"""Figures for the ngspice studies (reads results/spice, writes results/figures)."""

from __future__ import annotations

import csv
import json
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "results" / "spice"
FIG = ROOT / "results" / "figures"
META = {"Software": None}


def _rows(name: str) -> list[dict]:
    with (RES / name).open() as f:
        return [{k: (float(v) if _isnum(v) else v) for k, v in r.items()} for r in csv.DictReader(f)]


def _isnum(s: str) -> bool:
    try:
        float(s)
        return True
    except ValueError:
        return False


def _save(fig, name: str) -> None:
    FIG.mkdir(parents=True, exist_ok=True)
    fig.tight_layout()
    fig.savefig(FIG / name, dpi=110, metadata=META)
    plt.close(fig)


def model_fit() -> None:
    fig, ax = plt.subplots(1, 3, figsize=(13, 3.8))
    r = _rows("model_vs_datasheet_transfer.csv")
    ax[0].plot([x["vgs_V"] for x in r], [x["id_datasheet_A"] for x in r], "o", label="datasheet Fig. 7 (read off plot)")
    ax[0].plot([x["vgs_V"] for x in r], [x["id_model_A"] for x in r], "-", label="VDMOS fit (ngspice)")
    ax[0].set(xlabel="V_GS [V]", ylabel="I_D [A]", title="Transfer, V_DS = 20 V, 25 C")
    r = _rows("model_vs_datasheet_capacitance.csv")
    v = [max(x["vds_V"], 0.5) for x in r]
    ax[1].loglog(v, [x["coss_datasheet_pF"] for x in r], "o", label="C_oss datasheet")
    ax[1].loglog(v, [x["coss_model_pF"] for x in r], "-", label="C_oss model")
    ax[1].loglog(v, [x["crss_datasheet_pF"] for x in r], "s", label="C_rss datasheet")
    ax[1].loglog(v, [x["crss_model_pF"] for x in r], "--", label="C_rss model")
    ax[1].set(xlabel="V_DS [V]", ylabel="C [pF]", title="Capacitances (100 kHz)")
    w = json.loads((RES / "waves.json").read_text())["gate_charge"]
    ax[2].plot(w["q_nC"], w["vgs_V"], label="model, 800 V / 80 A, 50 mA")
    ax[2].axhspan(5.7, 8.0, color="0.85", label="datasheet plateau band (Fig. 12)")
    ax[2].axvline(223, color="k", ls=":", label="datasheet Q_G = 223 nC")
    ax[2].set(xlabel="Q_G [nC]", ylabel="V_GS [V]", title="Gate charge", xlim=(0, 260), ylim=(-5, 16))
    for a in ax:
        a.grid(alpha=0.3)
        a.legend(fontsize=7)
    _save(fig, "spice_model_vs_datasheet.png")


def switching() -> None:
    r = _rows("switching_vs_datasheet.csv")
    fig, ax = plt.subplots(1, 2, figsize=(11, 3.8))
    for a, sweep, x in ((ax[0], "rg", "rg_ext_ohm"), (ax[1], "id", "id_A")):
        rr = [q for q in r if q["sweep"] == sweep]
        xs = [q[x] for q in rr]
        a.plot(xs, [q["eon_datasheet_mJ"] for q in rr], "o-", label="E_on datasheet")
        a.plot(xs, [q["eon_model_mJ"] for q in rr], "o--", label="E_on ngspice model")
        a.plot(xs, [q["eoff_datasheet_mJ"] for q in rr], "s-", label="E_off datasheet")
        a.plot(xs, [q["eoff_model_mJ"] for q in rr], "s--", label="E_off ngspice model")
        a.grid(alpha=0.3)
        a.legend(fontsize=8)
    ax[0].set(xlabel="R_G,ext [ohm]", ylabel="E [mJ]", title="800 V, 80 A (datasheet Fig. 25)")
    ax[1].set(xlabel="I_D [A]", ylabel="E [mJ]", title="800 V, R_G,ext = 2.5 ohm (datasheet Fig. 24)")
    _save(fig, "spice_switching_energy_vs_datasheet.png")

    p = _rows("overshoot_dvdt_vs_rg_lloop.csv")
    fig, ax = plt.subplots(1, 3, figsize=(13, 3.8))
    for rg in sorted({q["rg_ext_ohm"] for q in p}):
        rr = [q for q in p if q["rg_ext_ohm"] == rg]
        lp = [q["l_loop_nH"] for q in rr]
        ax[0].plot(lp, [q["overshoot_V"] for q in rr], "o-", label=f"R_G = {rg:g} ohm")
        ax[1].plot(lp, [q["dvdt_off_V_ns"] for q in rr], "o-", label=f"R_G = {rg:g} ohm")
        ax[2].plot(lp, [q["didt_on_A_ns"] for q in rr], "o-", label=f"R_G = {rg:g} ohm")
    ax[0].axhline(400, color="r", ls=":", label="1200 V rating - 800 V bus")
    ax[0].set(xlabel="power-loop L [nH]", ylabel="V_DS overshoot at turn-off [V]")
    ax[1].set(xlabel="power-loop L [nH]", ylabel="turn-off dv/dt 20-80 % [V/ns]")
    ax[2].set(xlabel="power-loop L [nH]", ylabel="turn-on di/dt 20-80 % [A/ns]")
    for a in ax:
        a.grid(alpha=0.3)
        a.legend(fontsize=7)
    _save(fig, "spice_overshoot_dvdt_didt.png")


def faults() -> None:
    w = json.loads((RES / "waves.json").read_text())
    fig, ax = plt.subplots(1, 3, figsize=(14, 3.8))
    for name, d in w["miller"].items():
        ax[0].plot(d["t_ns"], d["vgs_h"], label=name)
    ax[0].axhline(2.5, color="k", ls=":", label="V_th 25 C (2.5 V)")
    ax[0].axhline(2.1, color="r", ls=":", label="V_th 175 C (2.1 V)")
    ax[0].set(xlabel="time after low-side turn-on [ns]", ylabel="high-side V_GS [V]", title="Miller-induced turn-on")
    d = _rows("dead_time_shoot_through.csv")
    for rg in (2.5, 10.0):
        rr = [q for q in d if q["rg_ext_ohm"] == rg]
        ax[1].plot([q["dead_time_ns"] for q in rr], [q["edgeA_loss_mJ"] for q in rr], "o-", label=f"edge A (H off->L on), {rg:g} ohm")
        ax[1].plot([q["dead_time_ns"] for q in rr], [q["edgeB_loss_mJ"] for q in rr], "s--", label=f"edge B (L off->H on), {rg:g} ohm")
    ax[1].set(xlabel="dead time [ns]", ylabel="transition loss, both devices [mJ]", yscale="log", title="Dead time, 800 V / 80 A")
    for name, d2 in w["short_circuit"].items():
        ax[2].plot(d2["t_us"], d2["id"], label=name)
    ax[2].set(xlabel="time [us]", ylabel="I_D high side [A]", title="Short circuit (one device)")
    for a in ax:
        a.grid(alpha=0.3)
        a.legend(fontsize=6)
    _save(fig, "spice_faults_miller_deadtime_sc.png")


def main() -> None:
    model_fit()
    switching()
    faults()


if __name__ == "__main__":
    main()
