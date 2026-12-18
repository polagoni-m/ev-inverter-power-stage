"""Half-bridge transient netlists with the behavioural C3M0016120K model.

One netlist builder covers every gate-loop study: clamped inductive switching
(datasheet Fig. 29 circuit), gate ringing, Miller-induced turn-on with and
without an active Miller clamp, dead time / shoot-through, and a hard-switch
short circuit with DESAT-style turn-off. All quantities are per device: with
three devices in parallel per switch position, 80 A here corresponds to
240 A of phase current.

Topology (node names):
    bus --L_loop/2-- dh =[M_H]= sw =[M_L]= sl --L_loop/2-- 0
    load current source between dh and sw (clamped inductive load across M_H),
    or from sw to 0 (load out of the leg) for the dead-time study.
    Each gate: PWL driver referenced to its Kelvin source -> R_g,ext -> L_g -> gate pin.
"""

from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from . import ngspice
from .device import model_card


@dataclass
class HB:
    vdc: float = 800.0
    i_load: float = 80.0
    load: str = "clamp"          # "clamp": I across M_H (M_L is the DUT); "out": I from sw to 0
    l_loop: float = 20e-9        # total power-loop inductance [H]
    r_loop: float = 10e-3        # power-loop resistance (bus bar, capacitor ESR) [ohm]
    l_gate: float = 10e-9        # gate-loop inductance per device [H]
    rg_on: float = 2.5           # external gate resistance [ohm]
    rg_off: float = 2.5
    rg_h_on: float | None = None
    rg_h_off: float | None = None
    vgs_on: float = 15.0
    vgs_off: float = -4.0
    gate_l: list = field(default_factory=list)   # PWL breakpoints of the low-side driver [(t, v)]
    gate_h: list = field(default_factory=list)
    miller_clamp_h: bool = False  # active clamp on the high-side gate pin (UCC21750: 0.6 ohm)
    miller_clamp_l: bool = False
    clamp_r: float = 0.6
    clamp_l: float = 3e-9
    t_stop: float = 1.2e-6
    t_step: float = 0.05e-9


def _pwl(points) -> str:
    return "PWL(" + " ".join(f"{t:.4g} {v:.4g}" for t, v in points) + ")"


def _driver(prefix: str, src: str, ref: str, pts, rg_on: float, rg_off: float, hb: HB, clamp: bool) -> list[str]:
    """Driver with separate turn-on / turn-off resistances."""
    g = f"g{prefix}"
    lines = [
        f"V{prefix} drv{prefix} {ref} {_pwl(pts)}",
        # gate resistor: R_on while sourcing, R_off while sinking (current is continuous at 0)
        f"B{prefix} drv{prefix} n{prefix}b I = (V(drv{prefix})-V(n{prefix}b)) / "
        f"({rg_off + 1e-3} + {rg_on - rg_off} * 0.5 * (1 + tanh((V(drv{prefix})-V(n{prefix}b)) / 0.05)))",
        f"Lg{prefix} n{prefix}b {g} {hb.l_gate}",
    ]
    if clamp:
        # UCC21750-style active Miller clamp: closes when the pin is < VEE + 2 V
        lines += [
            f"Vee{prefix} vee{prefix} {ref} {hb.vgs_off}",
            f"Sclamp{prefix} {g} cl{prefix} vee{prefix} {g} sclamp",
            f"Rcl{prefix} cl{prefix} cl{prefix}b {hb.clamp_r}",
            f"Lcl{prefix} cl{prefix}b vee{prefix} {hb.clamp_l}",
        ]
    _ = src
    return lines


def netlist(p: dict, hb: HB, vectors: list[str]) -> str:
    rg_h_on = hb.rg_on if hb.rg_h_on is None else hb.rg_h_on
    rg_h_off = hb.rg_off if hb.rg_h_off is None else hb.rg_h_off
    gl = hb.gate_l or [(0, hb.vgs_off)]
    gh = hb.gate_h or [(0, hb.vgs_off)]
    lines = [
        "* half-bridge, behavioural C3M0016120K",
        model_card(p),
        ".model sclamp SW(Vt=-2.0 Vh=0.05 Ron=1e-3 Roff=1e9)",
        f"Vbus bus 0 {hb.vdc}",
        f"Lp1 bus dhr {hb.l_loop / 2}",
        f"Rp1 dhr dh {hb.r_loop / 2}",
        "Vmh dh dh2 0",
        "MH dh2 gh sw c3m16",
        "Vml sw sw2 0",
        "ML sw2 gl sl c3m16",
        f"Lp2 sl slr {hb.l_loop / 2}",
        f"Rp2 slr 0 {hb.r_loop / 2}",
    ]
    if hb.load == "clamp":
        lines.append(f"Iload dh sw {hb.i_load}")
    else:
        lines.append(f"Iload sw 0 {hb.i_load}")
    lines += _driver("h", "gh", "sw", gh, rg_h_on, rg_h_off, hb, hb.miller_clamp_h)
    lines += _driver("l", "gl", "sl", gl, hb.rg_on, hb.rg_off, hb, hb.miller_clamp_l)
    lines += [
        ".option method=gear reltol=1e-3 abstol=1e-6 vntol=1e-5",
        f".tran {hb.t_step:.4g} {hb.t_stop:.4g} 0 {hb.t_step:.4g}",
        ".control", "run",
        "set wr_singlescale", "set wr_vecnames", "option numdgt=7",
        "wrdata out.txt " + " ".join(vectors),
        ".endc", ".end",
    ]
    return "\n".join(lines) + "\n"


STD_VECTORS = ["v(sw)-v(sl)", "i(Vml)", "v(gl)-v(sl)", "v(dh)-v(sw)", "i(Vmh)", "v(gh)-v(sw)", "i(Vbus)"]
NAMES = ["vds_l", "id_l", "vgs_l", "vds_h", "id_h", "vgs_h", "i_bus"]


def simulate(p: dict, hb: HB, exe=None) -> dict[str, np.ndarray]:
    out = ngspice.run(netlist(p, hb, STD_VECTORS), exe)
    keys = list(out.keys())
    res = {"t": out[keys[0]]}
    for name, k in zip(NAMES, keys[1:], strict=True):
        res[name] = out[k]
    res["i_bus"] = -res["i_bus"]  # current delivered by the bus source
    return res


# ------------------------------------------------------------------------------------------
# Metrics
# ------------------------------------------------------------------------------------------
def _cross(t, y, level, start, rising):
    m = t >= start
    tt, yy = t[m], y[m]
    idx = np.where((yy[:-1] < level) & (yy[1:] >= level))[0] if rising else \
        np.where((yy[:-1] > level) & (yy[1:] <= level))[0]
    if len(idx) == 0:
        return np.nan
    k = idx[0]
    return float(tt[k] + (level - yy[k]) * (tt[k + 1] - tt[k]) / (yy[k + 1] - yy[k]))


def trapz(y, x) -> float:
    """Trapezoid integral (works on numpy 1.x and 2.x)."""
    return float(np.sum(0.5 * (y[1:] + y[:-1]) * np.diff(x)))


def _energy(t, p, t0, t1):
    m = (t >= t0) & (t <= t1)
    return trapz(p[m], t[m]) if m.sum() > 2 else np.nan


def switching_metrics(r: dict, hb: HB, t_on: float, t_off: float) -> dict:
    """Metrics for a low-side DUT with a clamped inductive load (load='clamp')."""
    t, v, i = r["t"], r["vds_l"], r["id_l"]
    vdc, il = hb.vdc, hb.i_load
    pw = v * i
    # turn-on: from the driver edge until VDS < 2 % of VDC (IEC 60747-8 style window)
    t_on_end = _cross(t, v, 0.02 * vdc, t_on, rising=False)
    eon = _energy(t, pw, t_on, t_on_end + 5e-9)
    # turn-off: from the driver edge until ID < 2 % of I_load
    t_off_end = _cross(t, i, 0.02 * il, t_off, rising=False)
    eoff = _energy(t, pw, t_off, t_off_end + 5e-9)
    # dv/dt and di/dt (20 % -> 80 %)
    t80 = _cross(t, v, 0.8 * vdc, t_on, rising=False)
    t20 = _cross(t, v, 0.2 * vdc, t_on, rising=False)
    dvdt_on = 0.6 * vdc / (t20 - t80) if t20 > t80 else np.nan
    a20 = _cross(t, v, 0.2 * vdc, t_off, rising=True)
    a80 = _cross(t, v, 0.8 * vdc, t_off, rising=True)
    dvdt_off = 0.6 * vdc / (a80 - a20) if a80 > a20 else np.nan
    b20 = _cross(t, i, 0.2 * il, t_on, rising=True)
    b80 = _cross(t, i, 0.8 * il, t_on, rising=True)
    didt_on = 0.6 * il / (b80 - b20) if b80 > b20 else np.nan
    c80 = _cross(t, i, 0.8 * il, t_off, rising=False)
    c20 = _cross(t, i, 0.2 * il, t_off, rising=False)
    didt_off = 0.6 * il / (c20 - c80) if c20 > c80 else np.nan
    m_off = t >= t_off
    m_on = (t >= t_on) & (t < t_off)
    m_all = t > 1e-9
    return {
        "eon_mJ": eon * 1e3, "eoff_mJ": eoff * 1e3,
        "vds_peak_V": float(v[m_off].max()), "overshoot_V": float(v[m_off].max() - vdc),
        "id_peak_on_A": float(i[m_on].max()),
        "dvdt_on_V_ns": dvdt_on * 1e-9, "dvdt_off_V_ns": dvdt_off * 1e-9,
        "didt_on_A_ns": didt_on * 1e-9, "didt_off_A_ns": didt_off * 1e-9,
        "vgs_max_V": float(r["vgs_l"][m_all].max()), "vgs_min_V": float(r["vgs_l"][m_all].min()),
        "vgs_h_peak_V": float(r["vgs_h"][m_on].max()),
    }


def dpt_gate(t_on: float, t_off: float, hb: HB, tr: float = 2e-9) -> list:
    return [(0, hb.vgs_off), (t_on, hb.vgs_off), (t_on + tr, hb.vgs_on),
            (t_off, hb.vgs_on), (t_off + tr, hb.vgs_off)]
