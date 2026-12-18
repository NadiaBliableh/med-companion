"""Image -> signal. The heart of the tool.

Stages (each returns its intermediate so the report can show it):
  1. grid removal    HSV: the grid is red (saturated), the ink is dark (low value)
  2. binarisation    Otsu threshold on the grey ink image
  3. morphology      opening removes specks, closing bridges small breaks in the trace
  4. trace           one y per column (median of ink rows), gaps filled by interpolation
  5. calibration     px -> seconds and mV from the grid pitch measured in the image
  6. resampling      to 100 Hz on a uniform time axis
"""
from __future__ import annotations

from dataclasses import dataclass, field

import cv2
import numpy as np
from scipy import signal as sps

from .render import MM_PER_MV, MM_PER_SEC, GRID_LARGE_MM


@dataclass
class Digitized:
    signal: np.ndarray  # mV at `fs`
    fs: float
    t0_px: float  # image column of t = 0 (first trace column)
    px_per_mm: float  # grid pitch found in the image
    baseline_px: float  # image row of 0 mV
    trace_px: np.ndarray  # raw y per column (NaN where no ink), before calibration
    stages: dict[str, np.ndarray] = field(default_factory=dict)  # images for the report
    notes: dict[str, float] = field(default_factory=dict)


# ----------------------------------------------------------------------------- 1. grid
def remove_grid(bgr: np.ndarray, min_saturation: int = 40, max_ink_value: int = 140) -> np.ndarray:
    """Grey image with the red grid painted white. Ink is kept where it is dark.

    In HSV the grid lines have high saturation (they are coloured) while the ink has a low
    value (it is dark) whatever its saturation. Team decision: S >= 40 (of 255) marks grid —
    paper noise in a JPEG photo stays below ~25, a blurred 1 mm line still reaches 40-60 —
    unless V <= 140: blurred ink picks up a reddish tint where it crosses a line, and the
    value test keeps those pixels as ink.
    """
    hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
    s, v = hsv[..., 1], hsv[..., 2]
    grid = (s >= min_saturation) & (v > max_ink_value)
    grey = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    out = grey.copy()
    out[grid] = 255
    return out


# ----------------------------------------------------------------------------- 2. otsu
def binarize(grey: np.ndarray, max_ink_fraction: float = 0.08) -> tuple[np.ndarray, float]:
    """Ink = 255 where the pixel is darker than Otsu's threshold.

    Otsu assumes two populations. After grid removal a photo still holds three: paper,
    faint grid remnants (light pink -> light grey) and ink. When the ink is scarce (a
    low-amplitude record) Otsu may split paper from remnants instead and call a third of
    the image "ink". Team decision: a real trace never covers more than 8 % of a strip
    (typical 1-3 %), so while the dark class is larger than that, Otsu is re-run on the
    dark class alone (two-level Otsu), at most three times.
    """
    thr, binary = cv2.threshold(grey, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU)
    for _ in range(3):
        if (binary > 0).mean() <= max_ink_fraction:
            break
        dark = grey[grey < thr]
        if dark.size < 2:
            break
        thr, _ = cv2.threshold(dark, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU)
        binary = np.where(grey <= thr, 255, 0).astype(np.uint8)
    return binary, float(thr)


# ----------------------------------------------------------------------------- 3. morphology
def morph_open(binary: np.ndarray, k: int) -> np.ndarray:
    """A true opening by a k x k square: the union of every k x k square that fits in the ink.

    OpenCV puts the anchor of an even kernel off-centre ((1, 1) for 2x2) and uses the same
    anchor for the erosion and the dilation, so cv2.MORPH_OPEN with an even kernel moves the
    whole image by one pixel. For an even k the dilation here uses the reflected anchor of
    the erosion ((0, 0) then (k-1, k-1)), which cancels the shift. An odd k has a real
    centre and goes through OpenCV unchanged (identical result, borders included).
    """
    kern = np.ones((k, k), np.uint8)
    if k % 2:
        return cv2.morphologyEx(binary, cv2.MORPH_OPEN, kern)
    return cv2.dilate(cv2.erode(binary, kern, anchor=(0, 0)), kern, anchor=(k - 1, k - 1))


def morph_close(binary: np.ndarray, k: int) -> np.ndarray:
    """A true closing by a k x k square (dilation then erosion; anchors as in morph_open)."""
    kern = np.ones((k, k), np.uint8)
    if k % 2:
        return cv2.morphologyEx(binary, cv2.MORPH_CLOSE, kern)
    return cv2.erode(cv2.dilate(binary, kern, anchor=(0, 0)), kern, anchor=(k - 1, k - 1))


def clean_mask(binary: np.ndarray, open_px: int = 2, close_px: int = 3) -> np.ndarray:
    """Opening (2x2) deletes isolated specks left by JPEG noise and grid crossings;
    closing (3x3) reconnects a trace that the blur broke at steep slopes.

    Team decision: both kernels are smaller than a 1 mm square at 8 px/mm, so they cannot
    merge the trace with a neighbouring grid line or erase a thin but real QRS spike. The
    opening stays 2x2 although it is even: the trace is about 2 px wide, and a 3x3 opening
    erased 95 % of the columns of record 3. Both steps are centred (see morph_open); until
    14 Dec 2026 cv2.MORPH_OPEN moved the trace by one pixel.
    """
    return morph_close(morph_open(binary, open_px), close_px)


# ----------------------------------------------------------------------------- 4. trace
def extract_trace(mask: np.ndarray, max_gap_px: int = 40, run_px: int = 6) -> np.ndarray:
    """One y value per column.

    First pass: the median row of the ink in each column. The median ignores a stray speck
    far from the line, and on a steep but monotonic slope the middle of the ink run is where
    the line really passes through that column.

    Second pass, at the apex of a wave only. Where the ink is a long vertical run (longer
    than `run_px`: a steep QRS), the run covers both the up- and the down-stroke in the
    apex column, so its middle sits below the true peak and every R wave is flattened.
    Consecutive long-run columns form a group; in each group the column whose run reaches
    highest is snapped to that top if it rises above the median just outside the group on
    both sides (an upward peak), and the column whose run reaches lowest is snapped to that
    bottom under the same condition (a trough). One column a peak, so the peak keeps its
    width; a flat stretch has no long runs, so a speck can never create a peak. Team
    decision: run_px = 6, three times the drawn line width. Measured on real PTB-XL strips
    this rule adds 1-3 dB of SNR over the plain median; snapping every long run to its far
    end loses 3-6 dB because it widens the peaks.

    Gaps (columns with no ink) up to `max_gap_px` are filled by linear interpolation; longer
    gaps stay NaN and the caller decides. Team decision: 40 px = 5 mm = 0.2 s.
    """
    h, w = mask.shape
    y = np.full(w, np.nan)
    top = np.full(w, np.nan)
    bottom = np.full(w, np.nan)
    for x in range(w):
        rows = np.flatnonzero(mask[:, x])
        if rows.size:
            y[x] = np.median(rows)
            top[x], bottom[x] = _run_around(rows, y[x])
    have = np.flatnonzero(~np.isnan(y))
    if have.size < 2:
        return y
    median = y.copy()
    long_run = (bottom - top) >= run_px  # NaN compares False
    x = 1
    while x < w - 1:
        if not long_run[x]:
            x += 1
            continue
        start = x
        while x < w - 1 and long_run[x]:
            x += 1
        end = x - 1  # group = columns start..end, all long runs
        if start == 0 or end >= w - 1 or np.isnan(median[start - 1]) or np.isnan(median[end + 1]):
            continue
        # the apex must clear the medians outside the group by more than the line's own
        # thickness (2 px), otherwise a thick flat line would count as a peak
        outside_hi = min(median[start - 1], median[end + 1]) - 2  # smaller row = higher
        outside_lo = max(median[start - 1], median[end + 1]) + 2
        c = start + int(np.argmin(top[start:end + 1]))
        if top[c] < outside_hi:
            y[c] = top[c]  # upward peak (smaller row = higher on the paper)
        c = start + int(np.argmax(bottom[start:end + 1]))
        if bottom[c] > outside_lo:
            y[c] = bottom[c]  # downward trough
    filled = y.copy()
    for a, b in zip(have[:-1], have[1:]):
        if 1 < b - a <= max_gap_px:
            filled[a:b + 1] = np.linspace(y[a], y[b], b - a + 1)
    return filled


def _run_around(rows: np.ndarray, at: float) -> tuple[int, int]:
    """Top and bottom of the contiguous ink run that contains (or is nearest to) row `at`.
    A speck elsewhere in the column is a separate run and does not stretch this one."""
    breaks = np.flatnonzero(np.diff(rows) > 1)
    starts = np.concatenate([[0], breaks + 1])
    ends = np.concatenate([breaks, [rows.size - 1]])
    for a, b in zip(starts, ends):
        if rows[a] <= at <= rows[b]:
            return int(rows[a]), int(rows[b])
    i = int(np.argmin([min(abs(rows[a] - at), abs(rows[b] - at)) for a, b in zip(starts, ends)]))
    return int(rows[starts[i]]), int(rows[ends[i]])


# ----------------------------------------------------------------------------- 5. calibration
def grid_pitch_px(bgr: np.ndarray, min_saturation: int = 40) -> float:
    """Pixels per millimetre, measured from the red grid lines in the image.

    The saturation channel is summed along the columns (then along the rows): every
    vertical (horizontal) grid line gives a peak. Large-square lines are thicker and darker,
    so their peaks are the tall ones; the heights are split into "thick" and "thin" with
    Otsu's method on the peak heights. The thick lines are 5 mm apart, so

        px_per_mm = (last thick line - first thick line) / (5 * number of 5 mm gaps)

    where the number of gaps is the span divided by the median spacing, rounded. Using the
    whole span gives sub-pixel precision; the median spacing makes a missed or spurious line
    harmless. Both axes are measured and averaged (they agree on a square grid).
    """
    hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
    sat = hsv[..., 1].astype(np.float64)
    sat[sat < min_saturation] = 0  # paper noise and ink do not count
    estimates = []
    for profile in (sat.sum(axis=0), sat.sum(axis=1)):
        pitch = _pitch_from_profile(profile)
        if pitch is not None:
            estimates.append(pitch)
    if not estimates:
        raise ValueError("no grid found in the image")
    return float(np.mean(estimates))


def _pitch_from_profile(profile: np.ndarray) -> float | None:
    """5 mm pitch / 5 from one 1-D profile, or None when no grid is visible."""
    peaks, props = sps.find_peaks(profile, distance=2, prominence=0.05 * profile.max())
    if peaks.size < 4:
        return None
    heights = props["prominences"]
    # Otsu on the peak heights: thick (large-square) lines against thin (small-square) lines
    h8 = np.round(255 * (heights - heights.min()) / (np.ptp(heights) or 1)).astype(np.uint8)
    thr, _ = cv2.threshold(h8, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
    thick = peaks[h8 > thr]
    if thick.size < 3:  # one level only: treat every line as a 1 mm line
        thick, mm = peaks, 1
    else:
        mm = GRID_LARGE_MM
    centres = np.array([_refine_centre(profile, p) for p in thick])
    med = np.median(np.diff(centres))
    n_gaps = int(round((centres[-1] - centres[0]) / med))
    if n_gaps < 1:
        return None
    return float((centres[-1] - centres[0]) / n_gaps / mm)


def _refine_centre(profile: np.ndarray, i: int) -> float:
    """Sub-pixel centre of a line: intensity-weighted mean over the peak and its neighbours."""
    lo, hi = max(0, i - 2), min(profile.size, i + 3)
    w = profile[lo:hi]
    return float(np.sum(np.arange(lo, hi) * w) / np.sum(w)) if w.sum() else float(i)


def baseline_row(trace_px: np.ndarray) -> float:
    """Row of 0 mV: the most common trace height (mode of a 0.5 px histogram).

    Most of a strip is isoelectric (between beats), so the mode of the trace heights is
    the baseline; the mean would be pulled by tall R waves, the median less so but still.
    """
    y = trace_px[~np.isnan(trace_px)]
    bins = np.arange(y.min(), y.max() + 1, 0.5)
    hist, edges = np.histogram(y, bins=bins)
    i = int(np.argmax(hist))
    return float((edges[i] + edges[i + 1]) / 2)


# ----------------------------------------------------------------------------- 6. resample
def resample(t_s: np.ndarray, mv: np.ndarray, fs: float) -> np.ndarray:
    """Uniform samples at `fs` from t = 0 to the last trace point (linear interpolation)."""
    n = int(np.floor(t_s[-1] * fs)) + 1
    t_out = np.arange(n) / fs
    return np.interp(t_out, t_s, mv)


# ----------------------------------------------------------------------------- all together
def digitize(bgr: np.ndarray, fs: float = 100.0) -> Digitized:
    grey = remove_grid(bgr)
    binary, thr = binarize(grey)
    mask = clean_mask(binary)
    trace = extract_trace(mask)
    pxmm = grid_pitch_px(bgr)

    cols = np.flatnonzero(~np.isnan(trace))
    if cols.size < 2:
        raise ValueError("no trace found in the image")
    first, last = cols[0], cols[-1]
    seg = trace[first:last + 1]
    # a gap longer than max_gap_px inside the trace: hold the last value (rare; reported)
    nan = np.isnan(seg)
    if nan.any():
        idx = np.flatnonzero(~nan)
        seg = np.interp(np.arange(seg.size), idx, seg[idx])
    base = baseline_row(seg)
    t_s = (np.arange(seg.size)) / (pxmm * MM_PER_SEC)
    mv = (base - seg) / (pxmm * MM_PER_MV)
    out = resample(t_s, mv, fs)

    return Digitized(signal=out, fs=fs, t0_px=float(first), px_per_mm=pxmm, baseline_px=base,
                     trace_px=trace,
                     stages={"grid_removed": grey, "binary": binary, "mask": mask},
                     notes={"otsu_threshold": thr, "long_gaps_px": float(nan.sum())})
