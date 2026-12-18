import csv
from pathlib import Path

import numpy as np

from spice.invspice.svpwm import svpwm

ROOT = Path(__file__).resolve().parents[2]


def test_python_svpwm_matches_p1_c_vectors():
    rows = list(csv.DictReader((ROOT / "data" / "p1_svpwm_vectors.csv").open()))
    assert len(rows) == 168
    worst = 0.0
    for r in rows:
        d, clipped = svpwm(float(r["alpha"]), float(r["beta"]), float(r["vdc"]))
        worst = max(worst, float(np.max(np.abs(d - [float(r["da"]), float(r["db"]), float(r["dc"])]))))
        assert clipped == bool(int(r["clipped"]))
    assert worst < 1e-6  # C code is single precision


def test_svpwm_linear_limit():
    vdc = 800.0
    for th in np.linspace(0, 2 * np.pi, 37):
        v = 0.999 * vdc / np.sqrt(3)
        d, clipped = svpwm(v * np.cos(th), v * np.sin(th), vdc)
        assert not clipped and d.min() >= 0 and d.max() <= 1
    d, clipped = svpwm(1.01 * vdc / np.sqrt(3), 0.0, vdc)
    assert not clipped  # along a hexagon vertex direction the limit is 2/3 Vdc
    d, clipped = svpwm(0.0, 1.01 * vdc / np.sqrt(3), vdc)
    assert clipped
