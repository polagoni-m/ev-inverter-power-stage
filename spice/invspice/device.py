"""Behavioural ngspice VDMOS model of the Wolfspeed C3M0016120K, fitted to datasheet values.

No vendor SPICE model is used or redistributed. Every parameter below is fitted
here to numbers in data/c3m0016120k.json (datasheet tables and plot readings).
The model is a 25 C model: temperature dependence is handled in the MATLAB
loss model, not here.
"""

from __future__ import annotations

import json
from pathlib import Path

import numpy as np
from scipy.optimize import least_squares

from . import ngspice

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "data"


def datasheet() -> dict:
    return json.loads((DATA / "c3m0016120k.json").read_text())


def other_parts() -> dict:
    return json.loads((DATA / "other_parts.json").read_text())


# Starting point; overwritten by fit_all() (stored in results/spice/vdmos_fit.json)
DEFAULT = {
    "Vto": 4.4, "Kp": 16.9, "Rd": 0.0095, "Rs": 0.0005, "Rg": 2.6, "lambda": 0.002, "ksubthres": 0.25,
    "Cgs": 6.9e-9, "Cgdmax": 2.3e-9, "Cgdmin": 13e-12, "a": 1.0,
    "Cjo": 7e-9, "Vj": 2.0, "M": 0.5,
    "Is": 1e-9, "N": 5.0, "Rb": 0.0155, "tt": 0.0,
}


def model_card(p: dict, name: str = "c3m16") -> str:
    keys = ["Vto", "Kp", "Rd", "Rs", "Rg", "lambda", "ksubthres", "Cgs", "Cgdmax", "Cgdmin", "a",
            "Cjo", "Vj", "M", "Is", "N", "Rb", "tt"]
    body = " ".join(f"{k}={p[k]:.6g}" for k in keys)
    return f".model {name} VDMOS({body})"


def _wr(vectors: list[str]) -> str:
    return ("set wr_singlescale\nset wr_vecnames\noption numdgt=9\n"
            f"wrdata out.txt {' '.join(vectors)}\n")


# --------------------------------------------------------------------------------------------
# DC: transfer curve, on-resistance, body diode
# --------------------------------------------------------------------------------------------
def transfer_netlist(p: dict, vgs: np.ndarray, vds: float = 20.0) -> str:
    lines = ["* transfer characteristic", model_card(p)]
    for k, _ in enumerate(vgs):
        lines += [f"M{k} d{k} g{k} 0 c3m16", f"Vd{k} d{k} 0 {vds}", f"Vg{k} g{k} 0 {vgs[k]}"]
    vec = " ".join(f"i(Vd{k})" for k in range(len(vgs)))
    lines += [".op", ".control", "run", _wr([vec]).strip(), ".endc", ".end"]
    return "\n".join(lines) + "\n"


def transfer(p: dict, vgs, vds: float = 20.0, exe=None) -> np.ndarray:
    vgs = np.asarray(vgs, float)
    out = ngspice.run(transfer_netlist(p, vgs, vds), exe)
    return np.array([-out[f"i(Vd{k})"][0] for k in range(len(vgs))])


def on_resistance(p: dict, i_d: float = 80.0, vgs: float = 15.0, exe=None) -> float:
    net = "\n".join(["* rds(on)", model_card(p), "M1 d g 0 c3m16", f"Id 0 d {i_d}", f"Vg g 0 {vgs}",
                     ".op", ".control", "run", _wr(["v(d)"]).strip(), ".endc", ".end"]) + "\n"
    out = ngspice.run(net, exe)
    return float(out["v(d)"][0] / i_d)


def body_diode(p: dict, i_sd, vgs: float = -4.0, exe=None) -> np.ndarray:
    i_sd = np.asarray(i_sd, float)
    lines = ["* body diode", model_card(p)]
    for k, i in enumerate(i_sd):
        lines += [f"M{k} d{k} g{k} 0 c3m16", f"I{k} d{k} 0 {i}", f"Vg{k} g{k} 0 {vgs}"]
    vec = " ".join(f"v(d{k})" for k in range(len(i_sd)))
    lines += [".op", ".control", "run", _wr([vec]).strip(), ".endc", ".end"]
    out = ngspice.run("\n".join(lines) + "\n", exe)
    return np.array([-out[f"v(d{k})"][0] for k in range(len(i_sd))])


# --------------------------------------------------------------------------------------------
# AC: Ciss / Coss / Crss vs VDS (100 kHz, VGS = 0 V, as in the datasheet)
# --------------------------------------------------------------------------------------------
def capacitances(p: dict, vds, exe=None) -> dict[str, np.ndarray]:
    vds = np.maximum(np.asarray(vds, float), 0.05)
    lines = ["* capacitances", model_card(p)]
    for k, v in enumerate(vds):
        # drain AC drive, gate AC-grounded: I(Vd) -> Coss, I(Vg) -> Crss
        lines += [f"Mo{k} do{k} go{k} 0 c3m16", f"Vdo{k} do{k} 0 DC {v} AC 1", f"Vgo{k} go{k} 0 DC 0"]
        # gate AC drive, drain AC-grounded: I(Vg) -> Ciss
        lines += [f"Mi{k} di{k} gi{k} 0 c3m16", f"Vdi{k} di{k} 0 DC {v}", f"Vgi{k} gi{k} 0 DC 0 AC 1"]
    vec = []
    for k in range(len(vds)):
        vec += [f"imag(i(Vdo{k}))", f"imag(i(Vgo{k}))", f"imag(i(Vgi{k}))"]
    lines += [".ac lin 1 100k 100k", ".control", "run", _wr(vec).strip(), ".endc", ".end"]
    out = ngspice.run("\n".join(lines) + "\n", exe)
    w = 2 * np.pi * 1e5
    keys = list(out.keys())[1:]
    coss = np.array([abs(out[keys[3 * k]][0]) / w for k in range(len(vds))])
    crss = np.array([abs(out[keys[3 * k + 1]][0]) / w for k in range(len(vds))])
    ciss = np.array([abs(out[keys[3 * k + 2]][0]) / w for k in range(len(vds))])
    return {"vds": vds, "coss": coss, "crss": crss, "ciss": ciss}


# --------------------------------------------------------------------------------------------
# Fitting
# --------------------------------------------------------------------------------------------
def fit_dc(p: dict, ds: dict, exe=None) -> dict:
    tr = ds["transfer_25C"]
    vg, idd = np.array(tr["vgs_V"]), np.array(tr["id_A"])
    r_target = ds["static"]["rds_on_25C_ohm"]["value"]
    q = dict(p)
    for _ in range(3):
        def res(x):
            q2 = dict(q, Vto=x[0], Kp=np.exp(x[1]))
            return (transfer(q2, vg, 20.0, exe) - idd) / idd
        sol = least_squares(res, [q["Vto"], np.log(q["Kp"])], x_scale=[1.0, 0.3], diff_step=1e-3)
        q["Vto"], q["Kp"] = float(sol.x[0]), float(np.exp(sol.x[1]))
        r_now = on_resistance(q, 80.0, 15.0, exe)
        q["Rd"] = max(1e-4, q["Rd"] + (r_target - r_now))
    bd = ds["body_diode"]
    isd, vsd = np.array(bd["isd_A"]), np.array(bd["vsd_V"])

    def res_d(x):
        q2 = dict(q, Is=np.exp(x[0]), N=x[1], Rb=np.exp(x[2]))
        return body_diode(q2, isd, -4.0, exe) - vsd
    sol = least_squares(res_d, [np.log(q["Is"]), q["N"], np.log(q["Rb"])], diff_step=1e-3)
    q["Is"], q["N"], q["Rb"] = float(np.exp(sol.x[0])), float(sol.x[1]), float(np.exp(sol.x[2]))
    return q


def fit_caps(p: dict, ds: dict, exe=None) -> dict:
    c = ds["capacitance"]
    v = np.array(c["vds_V"], float)
    coss, crss = np.array(c["coss_pF"]) * 1e-12, np.array(c["crss_pF"]) * 1e-12
    ciss_1000 = c["ciss_1000V_pF"]["value"] * 1e-12
    q = dict(p)

    def res(x):
        q2 = dict(q, Cgdmax=np.exp(x[0]), Cgdmin=np.exp(x[1]), a=np.exp(x[2]), Cjo=np.exp(x[3]),
                  Vj=np.exp(x[4]), M=x[5])
        r = capacitances(q2, v, exe)
        return np.concatenate([np.log(r["coss"] / coss), np.log(r["crss"] / crss)])
    x0 = [np.log(q["Cgdmax"]), np.log(q["Cgdmin"]), np.log(q["a"]), np.log(q["Cjo"]), np.log(q["Vj"]), q["M"]]
    sol = least_squares(res, x0, diff_step=1e-3, bounds=([-30, -30, -8, -30, -5, 0.2], [-15, -15, 5, -15, 5, 0.95]))
    q.update(Cgdmax=float(np.exp(sol.x[0])), Cgdmin=float(np.exp(sol.x[1])), a=float(np.exp(sol.x[2])),
             Cjo=float(np.exp(sol.x[3])), Vj=float(np.exp(sol.x[4])), M=float(sol.x[5]))
    r = capacitances(q, [1000.0], exe)
    q["Cgs"] = float(max(1e-10, q["Cgs"] + ciss_1000 - r["ciss"][0]))
    return q


def fit_all(exe=None) -> dict:
    ds = datasheet()
    p = dict(DEFAULT)
    p = fit_dc(p, ds, exe)
    p = fit_caps(p, ds, exe)
    # Minority-carrier reverse recovery is not modelled (tt = 0): the SPICE diode's stored-charge
    # recovery is abrupt and rings without the damping of a real die. Only the junction (Coss)
    # charge is switched. This under-estimates Eon; see results/spice/switching_vs_datasheet.csv.
    p["tt"] = 0.0
    return p
