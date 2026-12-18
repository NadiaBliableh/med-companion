"""QRS detection after Pan & Tompkins (1985), adapted to 100 Hz, and heart rate from RR.

Pipeline: band-pass 5-15 Hz -> derivative -> squaring -> moving-window integration (150 ms)
-> adaptive thresholds on the integrated signal with a refractory period and a search-back.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from scipy import signal as sps


@dataclass
class QRS:
    peaks: np.ndarray  # sample indices of R peaks (on the band-passed signal)
    rr_s: np.ndarray  # RR intervals in seconds
    heart_rate: float  # beats per minute, from the median RR
    stages: dict[str, np.ndarray]


def bandpass(x: np.ndarray, fs: float, lo: float = 5.0, hi: float = 15.0, order: int = 2) -> np.ndarray:
    """5-15 Hz keeps the QRS energy and drops baseline wander (< 1 Hz), P/T waves (< 5 Hz)
    and mains/muscle noise (> 15 Hz). Those are the limits in the original paper; a
    zero-phase Butterworth (filtfilt) keeps the peaks where they are in time."""
    b, a = sps.butter(order, [lo / (fs / 2), hi / (fs / 2)], btype="band")
    return sps.filtfilt(b, a, x)


def derivative(x: np.ndarray, fs: float) -> np.ndarray:
    """Five-point derivative from the paper: emphasises the steep QRS slopes.

    y[n] = (fs/8) * (-x[n-2] - 2 x[n-1] + 2 x[n+1] + x[n+2]); a rising edge gives y > 0.
    """
    xp = np.pad(np.asarray(x, float), 2, mode="edge")
    return (fs / 8.0) * (-xp[:-4] - 2 * xp[1:-3] + 2 * xp[3:-1] + xp[4:])


def squaring(x: np.ndarray) -> np.ndarray:
    """Makes everything positive and amplifies the large (QRS) slopes over the small ones."""
    return x ** 2


def moving_window(x: np.ndarray, fs: float, width_s: float = 0.150) -> np.ndarray:
    """Mean over 150 ms: about the width of a QRS, so one complex becomes one hump.
    Wider and neighbouring T waves merge in; narrower and a single QRS gives two humps."""
    n = max(1, int(round(width_s * fs)))
    return np.convolve(x, np.ones(n) / n, mode="same")


def detect(x: np.ndarray, fs: float, refractory_s: float = 0.200) -> QRS:
    """Adaptive-threshold peak picking on the integrated signal.

    Candidates are the local maxima of the integrated signal at least 200 ms apart (the
    refractory period: ventricles cannot depolarise again that fast, so of two humps closer
    than that only the larger can be a QRS). Running estimates SPKI (signal peak level) and
    NPKI (noise peak level) start from the maximum and the mean of the first two seconds
    (the paper's learning phase) and are updated as 0.125 * new + 0.875 * old;
    THRESHOLD = NPKI + 0.25 * (SPKI - NPKI) — the paper's constants. Search-back: while no
    beat has been found for 1.66 x the running mean RR, the largest candidate in that gap
    above half the threshold is accepted (a beat with a smaller QRS, common in atrial
    fibrillation), and the gap is checked again.
    """
    bp = bandpass(x, fs)
    d = derivative(bp, fs)
    sq = squaring(d)
    mw = moving_window(sq, fs)
    empty = QRS(np.array([], int), np.array([]), float("nan"),
                {"bandpass": bp, "derivative": d, "squared": sq, "integrated": mw})

    refractory = max(1, int(round(refractory_s * fs)))
    # Team decision: the thresholds work on sqrt(mw), the amplitude of the QRS slope, not
    # on mw itself. Squaring makes a beat with half the R amplitude a quarter as high, so
    # on mw the paper's 25 % rule drops every beat below half the tallest one; in atrial
    # fibrillation the QRS height varies that much from beat to beat. The square root
    # undoes the squaring for the decision only; the integration (one hump a beat) stays.
    lvl = np.sqrt(mw)
    cands, _ = sps.find_peaks(lvl, distance=refractory)
    if cands.size == 0 or not np.any(lvl > 0):
        return empty

    # Learning phase (first two seconds): SPKI = the maximum level, NPKI = the mean.
    # Known limit: an ectopic beat much taller than the others inside these two seconds
    # sets a high bar, and the small beats that follow are only recovered by search-back.
    # (A "second tallest" rule was tried and dropped: in bradycardia the window often holds
    # one beat and one T wave, and the rule then took the T wave as the signal level.)
    head = lvl[: int(2 * fs)] if lvl.size > 2 * fs else lvl
    spki = float(np.max(head))
    npki = float(np.mean(head))
    thr = npki + 0.25 * (spki - npki)

    peaks: list[int] = []
    rr_avg: float | None = None
    missed: list[int] = []  # candidates below threshold since the last beat
    for c in cands:
        v = float(lvl[c])
        # Search-back, repeated while the gap stays too long: a run of smaller beats
        # (common in atrial fibrillation) is recovered one beat at a time, largest first.
        # It needs a running RR, so it starts after the second beat.
        last = peaks[-1] if peaks else -refractory
        expect = rr_avg if rr_avg is not None else float("inf")
        while c - last > 1.66 * expect:
            later = [i for i in missed if i > last + refractory and lvl[i] > thr / 2]
            if not later:
                break
            best = max(later, key=lambda i: lvl[i])
            peaks.append(best)
            peaks.sort()
            spki = 0.25 * float(lvl[best]) + 0.75 * spki
            thr = npki + 0.25 * (spki - npki)
            if len(peaks) >= 2:
                rr_avg = float(np.mean(np.diff(peaks[-8:])))
                expect = rr_avg
            last = peaks[-1]
        if c - last > 1.66 * expect:
            missed = []
        if v > thr:
            peaks.append(int(c))
            # one outlier beat (a PVC, an artefact) may not drag the level up for all
            # the beats after it: a peak counts as at most twice the current level
            spki = 0.125 * min(v, 2 * spki) + 0.875 * spki
            missed = []
            if len(peaks) >= 2:
                rr_avg = float(np.mean(np.diff(peaks[-8:])))
        else:
            npki = 0.125 * v + 0.875 * npki
            missed.append(int(c))
        thr = npki + 0.25 * (spki - npki)
    if not peaks:
        return empty

    p = np.array(sorted(set(peaks)), int)
    # Move each detection onto the R peak, within +-80 ms. The polarity is decided once for
    # the record: snapping to |bp| would land on the R wave for one beat and on a deep S
    # wave for the next, and that alternation alone makes the RR intervals look irregular.
    # Team decision: the polarity comes from the QRS shape, not from the sign of bp at the
    # detection index. The integrated hump peaks between the R up-slope and the S
    # down-slope, so on an upright QRS with any S wave bp[detection] is often already
    # negative, and a majority vote on that sign put every marker on the S trough (records
    # 3, 108, 263, 626, 698). Instead, per beat, the tallest positive excursion of bp in
    # the window is compared with the deepest negative one, and the median over beats wins.
    half = int(0.08 * fs)
    windows = [(max(0, i - half), min(bp.size, i + half + 1)) for i in p]
    ups = float(np.median([np.max(bp[lo:hi]) for lo, hi in windows]))
    downs = float(np.median([-np.min(bp[lo:hi]) for lo, hi in windows]))
    polarity = 1.0 if ups >= downs else -1.0
    # (Finishing the snap on the raw signal was tried and dropped: the apex moves by at
    # most a sample, but on record 626 that made the median RR exactly 600 ms = 100.0 bpm,
    # and the strict "> 100" rule then called a sinus tachycardia normal.)
    refined = [lo + int(np.argmax(polarity * bp[lo:hi])) for lo, hi in windows]
    # two detections pulled onto the same wave, or closer than the refractory period, are one beat
    merged: list[int] = []
    for i in sorted(set(refined)):
        if merged and i - merged[-1] < refractory:
            if mw[i] > mw[merged[-1]]:
                merged[-1] = i
        else:
            merged.append(i)
    p = np.array(merged, int)
    rr = np.diff(p) / fs
    hr = float(60.0 / np.median(rr)) if rr.size else float("nan")
    return QRS(p, rr, hr, {"bandpass": bp, "derivative": d, "squared": sq, "integrated": mw})
