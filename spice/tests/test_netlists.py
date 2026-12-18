import json
from pathlib import Path

from spice.invspice import device
from spice.invspice.halfbridge import HB, STD_VECTORS, dpt_gate, netlist

ROOT = Path(__file__).resolve().parents[2]
FIT = json.loads((ROOT / "results" / "spice" / "vdmos_fit.json").read_text())["params"]


def test_model_card_has_every_parameter():
    card = device.model_card(FIT)
    for k in ["Vto", "Kp", "Rd", "Rg", "Cgs", "Cgdmax", "Cgdmin", "Cjo", "Is", "N", "Rb"]:
        assert f"{k}=" in card
    assert card.startswith(".model c3m16 VDMOS(")


def test_internal_gate_resistance_is_the_datasheet_value():
    assert FIT["Rg"] == device.datasheet()["static"]["rg_int_ohm"]["value"]


def test_halfbridge_netlist_structure():
    hb = HB(rg_on=5.0, rg_off=2.0, l_loop=30e-9, miller_clamp_h=True)
    hb.gate_l = dpt_gate(100e-9, 700e-9, hb)
    net = netlist(FIT, hb, STD_VECTORS)
    assert "Lp1 bus dhr 1.5e-08" in net and "Lp2 sl slr 1.5e-08" in net
    assert "Sclamph" in net and "Sclampl" not in net
    assert ".tran" in net and "wrdata out.txt" in net
    # driver is referenced to the Kelvin source of each device
    assert "Vl drvl sl PWL(" in net and "Vh drvh sw PWL(" in net


def test_no_vendor_model_in_repo():
    for p in ROOT.rglob("*"):
        if p.suffix.lower() in {".lib", ".mod", ".sp", ".cir", ".asc"} and ".git" not in p.parts:
            text = p.read_text(errors="ignore").lower()
            assert "wolfspeed" not in text and "cree" not in text, p
