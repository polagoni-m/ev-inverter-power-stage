"""Min-max-injection SVPWM (Python port of foc_svpwm() from the P1 firmware), used to check
the committed P1 test vectors in CI."""

from __future__ import annotations

import numpy as np


def svpwm(alpha: float, beta: float, vdc: float) -> tuple[np.ndarray, bool]:
    p = np.array([alpha, -0.5 * alpha + np.sqrt(3) / 2 * beta, -0.5 * alpha - np.sqrt(3) / 2 * beta])
    vmax, vmin = p.max(), p.min()
    span = vmax - vmin
    clipped = bool(span > vdc)
    if clipped:
        k = vdc / span
        p, vmax, vmin = p * k, vmax * k, vmin * k
    v0 = -0.5 * (vmax + vmin)
    return np.clip(0.5 + (p + v0) / vdc, 0.0, 1.0), clipped
