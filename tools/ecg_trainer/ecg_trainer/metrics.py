"""How close is the digitized signal to the original? SNR after alignment.

This follows the scoring of the George B. Moody PhysioNet Challenge 2024 ("Digitization and
classification of ECG images"): the reconstructed signal is shifted in time to best match
the reference, both are zero-meaned, and

    SNR = 10 * log10( sum(ref^2) / sum((ref - est)^2) )   [dB]

0 dB means the error is as large as the signal itself; 10 dB means the error energy is a
tenth of the signal energy; 20 dB a hundredth.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np


@dataclass(frozen=True)
class Alignment:
    shift: int  # samples the estimate was moved by (positive = estimate started late)
    ref: np.ndarray  # overlapping, zero-meaned reference
    est: np.ndarray  # overlapping, zero-meaned estimate


def align(ref: np.ndarray, est: np.ndarray, max_shift: int = 50) -> Alignment:
    """Find the integer shift (|shift| <= max_shift samples) that maximises the
    cross-correlation of the zero-meaned signals, and return the overlapping parts.

    Team decision: 50 samples = 0.5 s at 100 Hz. The digitizer locates the start of the
    trace from the image, so the residual offset is a few pixels, far below this bound; a
    larger bound would let a periodic signal lock onto the wrong beat.
    """
    r = ref - ref.mean()
    e = est - est.mean()
    best, best_c = 0, -np.inf
    for s in range(-max_shift, max_shift + 1):
        rr, ee = _overlap(r, e, s)
        if rr.size < 10:
            continue
        c = float(np.dot(rr, ee))
        if c > best_c:
            best, best_c = s, c
    rr, ee = _overlap(r, e, best)
    return Alignment(best, rr - rr.mean(), ee - ee.mean())


def _overlap(r: np.ndarray, e: np.ndarray, s: int) -> tuple[np.ndarray, np.ndarray]:
    """ref[i] pairs with est[i - s]."""
    if s >= 0:
        n = min(r.size - s, e.size)
        return r[s:s + n], e[:n]
    n = min(r.size, e.size + s)
    return r[:n], e[-s:-s + n]


def snr_db(ref: np.ndarray, est: np.ndarray, max_shift: int = 50) -> tuple[float, Alignment]:
    a = align(ref, est, max_shift)
    noise = np.sum((a.ref - a.est) ** 2)
    if noise == 0:
        return float("inf"), a
    return float(10 * np.log10(np.sum(a.ref ** 2) / noise)), a
