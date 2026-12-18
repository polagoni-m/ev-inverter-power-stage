"""Re-runs ngspice analyses if ngspice is installed (CI installs it with apt); skipped otherwise."""

import csv
import json
from pathlib import Path

import numpy as np
import pytest

from spice.invspice import device, ngspice
from spice.invspice.halfbridge import HB, dpt_gate, simulate, switching_metrics

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "results" / "spice"
FIT = json.loads((RES / "vdmos_fit.json").read_text())["params"]

try:
    EXE = ngspice.find_ngspice()
except FileNotFoundError:  # pragma: no cover
    EXE = None

pytestmark = pytest.mark.skipif(EXE is None, reason="ngspice not installed")


def test_version_string():
    assert "ngspice" in ngspice.version(EXE)


def test_rds_on_matches_datasheet():
    assert device.on_resistance(FIT, 80, 15, EXE) == pytest.approx(0.016, rel=0.01)


def test_body_diode_matches_datasheet_plot():
    ds = device.datasheet()["body_diode"]
    v = device.body_diode(FIT, ds["isd_A"], -4.0, EXE)
    assert np.max(np.abs(v - np.array(ds["vsd_V"]))) < 0.1


def test_capacitances_track_datasheet():
    c = device.datasheet()["capacitance"]
    r = device.capacitances(FIT, c["vds_V"], EXE)
    assert np.max(np.abs(np.log(r["crss"] * 1e12 / np.array(c["crss_pF"])))) < np.log(1.2)
    assert np.max(np.abs(np.log(r["coss"] * 1e12 / np.array(c["coss_pF"])))) < np.log(1.25)


def test_nominal_switching_event_reproduces_committed_result():
    rows = list(csv.DictReader((RES / "overshoot_dvdt_vs_rg_lloop.csv").open()))
    ref = next(r for r in rows if float(r["rg_ext_ohm"]) == 2.5 and float(r["l_loop_nH"]) == 20)
    hb = HB(rg_on=2.5, rg_off=2.5, l_loop=20e-9)
    hb.gate_l = dpt_gate(100e-9, 700e-9, hb)
    m = switching_metrics(simulate(FIT, hb, EXE), hb, 100e-9, 700e-9)
    # ngspice versions differ slightly (local 42 vs CI apt build); 5 % tolerance
    for k in ["eon_mJ", "eoff_mJ", "vds_peak_V"]:
        assert m[k] == pytest.approx(float(ref[k]), rel=0.05), k


def test_overshoot_grows_with_loop_inductance_and_falls_with_rg():
    vals = {}
    for rg, lp in [(2.5, 10e-9), (2.5, 40e-9), (10.0, 40e-9)]:
        hb = HB(rg_on=rg, rg_off=rg, l_loop=lp)
        hb.gate_l = dpt_gate(100e-9, 700e-9, hb)
        vals[(rg, lp)] = switching_metrics(simulate(FIT, hb, EXE), hb, 100e-9, 700e-9)["overshoot_V"]
    assert vals[(2.5, 40e-9)] > vals[(2.5, 10e-9)]
    assert vals[(10.0, 40e-9)] < vals[(2.5, 40e-9)]
