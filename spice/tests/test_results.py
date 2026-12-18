"""Checks on the committed result files that the README quotes (no simulator needed)."""

import csv
import json
import math
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "results"


def load(name: str) -> dict:
    return json.loads((RES / name).read_text())


def rows(name: str) -> list[dict]:
    with open(RES / name, newline="") as f:
        return list(csv.DictReader(f))


def test_bus_utilisation_gain_is_2_over_sqrt3():
    s = load("modulation_summary.json")
    assert s["bus_utilisation_gain_pct"] == pytest.approx(100 * (2 / math.sqrt(3) - 1), abs=0.3)
    assert s["vll1_max_linear_spwm"] == pytest.approx(math.sqrt(3) / 2, rel=0.005)
    assert s["vll1_max_linear_svpwm"] == pytest.approx(1.0, rel=0.005)


def test_analytic_vs_switched_losses_within_5pct():
    r = rows("loss_crosscheck.csv")
    assert len(r) >= 2
    assert all(abs(float(x["total_diff_pct"])) < 5 for x in r)


def test_efficiency_map_consistent():
    s = load("efficiency_summary.json")
    assert 0.95 < s["eta_max"] < 1.0
    assert s["points_above_tj_limit"] == 0
    assert s["tj_max_C"] < 150


def test_dc_link_rms_switched_matches_analytic():
    s = load("dc_link_sizing.json")
    assert s["icap_rms_switched_A"] == pytest.approx(s["icap_rms_analytic_A"], rel=0.03)
    assert s["c_dc_uF"] > s["c_min_for_8V_pp_uF"]


def test_foster_network_sums_to_rthjc():
    s = load("thermal_summary.json")
    assert sum(s["foster_R_K_W"]) == pytest.approx(0.23, abs=1e-9)
    assert all(r["tj_peak_C"] is not None for r in s["tj_ripple"])


def test_current_and_speed_loop_margins():
    s = load("foc_design.json")
    for k in ("d_axis", "q_axis", "speed"):
        assert s[k]["phase_margin_deg"] > 45
    assert s["q_axis"]["crossover_Hz"] == pytest.approx(1000, rel=0.1)


def test_p1_svpwm_crosscheck():
    s = load("p1_svpwm_crosscheck.json")
    assert s["n_vectors"] >= 100
    assert s["sector_mismatches"] == 0 and s["clip_mismatches"] == 0
    assert s["max_abs_duty_diff"] < 1e-6


def test_overvoltage_protection_ordering():
    s = load("faults_matlab.json")
    assert s["asc"]["vdc_peak_V"] < s["inhibit"]["vdc_peak_V"] < s["none"]["vdc_peak_V"]


def test_dead_time_compensation_reduces_voltage_error():
    r = [x for x in rows("dead_time_effect.csv") if float(x["dead_time_ns"]) == 250]
    for op in {(x["T_Nm"], x["n_rpm"]) for x in r}:
        e = {int(float(x["comp"])): abs(float(x["v_err_pct"])) for x in r if (x["T_Nm"], x["n_rpm"]) == op}
        assert e[1] < e[0] / 3


def test_spice_summary_nominal_point():
    s = load("spice/spice_summary.json")
    c = s["characterisation"]
    assert c["rds_on_80A_15V_mohm"] == pytest.approx(16.0, rel=0.02)
    assert s["nominal_2p5ohm_20nH"]["vds_peak_V"] < 1200


def test_matlab_tests_all_passed():
    txt = (RES / "matlab_test_results.txt").read_text()
    m = re.search(r"Passed: (\d+), Failed: (\d+)", txt)
    assert m and int(m.group(1)) > 0 and int(m.group(2)) == 0


def test_no_large_or_private_files():
    for p in ROOT.rglob("*"):
        if ".git" in p.parts or not p.is_file():
            continue
        assert p.stat().st_size < 5_000_000, p
