import numpy as np
import pytest

from spice.invspice import ngspice


def test_parse_wrdata():
    h, d = ngspice.parse_wrdata("time v(a) i(Vx)\n0 1 2\n1e-9 3 4\n")
    assert h == ["time", "v(a)", "i(Vx)"]
    assert np.allclose(d, [[0, 1, 2], [1e-9, 3, 4]])


def test_parse_rejects_ragged():
    with pytest.raises(ValueError):
        ngspice.parse_wrdata("a b\n1 2 3\n")
