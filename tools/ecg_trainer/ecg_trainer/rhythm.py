"""Rhythm from the RR intervals, by rules. Four answers: AFIB, SBRAD, STACH, NORM (sinus).

Every threshold below is a team decision, recorded with its reason, so a reviewer can
disagree with one number without re-reading the code.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

# Team decision: the textbook limits of sinus rhythm. Below 60 bpm = bradycardia, above
# 100 bpm = tachycardia (AHA/ACC definitions; the same limits PTB-XL's SBRAD/STACH use).
BRADY_BPM = 60.0
TACHY_BPM = 100.0

# Team decision: RR irregularity as coefficient of variation (std / mean of RR).
# Sinus rhythm at rest varies by a few percent (respiratory sinus arrhythmia); atrial
# fibrillation is "irregularly irregular" with CV typically well above 0.15 (Tateno &
# Glass 2001 used similar RR-spread statistics). 0.15 sits between the two groups in our
# sample; it should be re-checked on more data.
AF_RR_CV = 0.15

# Team decision: fewer than 4 RR intervals (5 beats) is too little to call a rhythm.
MIN_RR = 4


@dataclass(frozen=True)
class Rhythm:
    label: str  # AFIB | SBRAD | STACH | NORM | UNKNOWN
    heart_rate: float
    rr_cv: float
    reason: str


def classify(rr_s: np.ndarray) -> Rhythm:
    rr = np.asarray(rr_s, float)
    if rr.size < MIN_RR:
        return Rhythm("UNKNOWN", float("nan"), float("nan"),
                      f"only {rr.size} RR intervals (< {MIN_RR})")
    hr = 60.0 / float(np.median(rr))  # median: one missed/extra beat does not move it
    cv = float(np.std(rr) / np.mean(rr))
    # Irregularity first: AF can be slow or fast, and the irregularity is its signature.
    if cv > AF_RR_CV:
        return Rhythm("AFIB", hr, cv, f"RR CV {cv:.2f} > {AF_RR_CV}: irregular")
    if hr < BRADY_BPM:
        return Rhythm("SBRAD", hr, cv, f"{hr:.0f} bpm < {BRADY_BPM:.0f}: regular and slow")
    if hr > TACHY_BPM:
        return Rhythm("STACH", hr, cv, f"{hr:.0f} bpm > {TACHY_BPM:.0f}: regular and fast")
    return Rhythm("NORM", hr, cv, f"{hr:.0f} bpm, RR CV {cv:.2f}: regular sinus rhythm")
