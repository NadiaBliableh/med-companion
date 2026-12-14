import numpy as np
import pytest

from conftest import FS, synthetic_ecg
from ecg_trainer import pan_tompkins as pt


def test_bandpass_keeps_qrs_band_and_drops_drift_and_mains():
    t = np.arange(2000) / FS
    slow = np.sin(2 * np.pi * 0.3 * t)  # baseline wander
    qrs = np.sin(2 * np.pi * 10 * t)  # in band
    fast = np.sin(2 * np.pi * 40 * t)  # noise
    for x, kept in ((slow, False), (qrs, True), (fast, False)):
        y = pt.bandpass(x, FS)
        ratio = np.std(y[200:-200]) / np.std(x[200:-200])
        assert (ratio > 0.5) if kept else (ratio < 0.2)


def test_derivative_squaring_and_window():
    x = np.zeros(100)
    x[50] = 1.0
    d = pt.derivative(x, FS)
    assert d[48] > 0 > d[52]  # slope up before the spike, down after
    assert (pt.squaring(d) >= 0).all()
    mw = pt.moving_window(pt.squaring(d), FS)
    assert mw.size == x.size and mw.max() > 0
    assert np.count_nonzero(mw > 1e-9) >= 15  # spread over ~150 ms = 15 samples


@pytest.mark.parametrize("rr, bpm", [(1.2, 50), (0.8, 75), (0.5, 120)])
def test_detects_every_beat_regular(rr, bpm):
    sig, peaks = synthetic_ecg(rr)
    q = pt.detect(sig, FS)
    assert q.peaks.size == peaks.size
    assert np.abs(q.peaks - peaks).max() <= 2  # within 20 ms
    assert q.heart_rate == pytest.approx(bpm, abs=1.5)


def test_detects_irregular_beats_and_rr_intervals():
    rr = np.array([0.6, 0.9, 0.7, 1.1, 0.65, 0.8, 1.0, 0.7, 0.9, 0.75])
    sig, peaks = synthetic_ecg(rr)
    q = pt.detect(sig, FS)
    assert q.peaks.size == peaks.size
    np.testing.assert_allclose(q.rr_s, np.diff(peaks) / FS, atol=0.02)


def test_refractory_rejects_tall_t_wave():
    sig, peaks = synthetic_ecg(0.8)
    t = np.arange(sig.size) / FS
    for b in peaks / FS:  # exaggerated T waves 280 ms after each R
        sig += 0.6 * np.exp(-((t - b - 0.28) / 0.05) ** 2)
    q = pt.detect(sig, FS)
    assert q.peaks.size == peaks.size


def test_noise_does_not_add_beats():
    sig, peaks = synthetic_ecg(0.8, seed=3)
    rng = np.random.default_rng(1)
    noisy = sig + rng.normal(0, 0.05, sig.size) + 0.3 * np.sin(2 * np.pi * 0.25 * np.arange(sig.size) / FS)
    q = pt.detect(noisy, FS)
    assert q.peaks.size == peaks.size


def test_flat_signal_gives_no_beats():
    q = pt.detect(np.zeros(1000), FS)
    assert q.peaks.size == 0 and np.isnan(q.heart_rate)


def test_varying_amplitude_irregular_beats_are_all_found():
    """Atrial fibrillation look-alike: irregular RR and R waves from 0.3 to 0.6 mV, with
    one beat (after the learning phase) three times taller than the rest. Thresholds on
    the squared signal would lose the small beats after the tall one."""
    rr = np.array([0.55, 0.8, 0.62, 0.95, 0.5, 0.7, 0.88, 0.6, 0.75, 0.65, 0.9])
    t = np.arange(1000) / FS
    beats = 0.4 + np.concatenate([[0.0], np.cumsum(rr)])
    heights = np.array([0.5, 0.3, 0.45, 0.4, 0.35, 1.5, 0.3, 0.45, 0.5, 0.3, 0.4, 0.35])
    sig = np.zeros_like(t)
    for b, h in zip(beats, heights):
        sig += h * np.exp(-((t - b) / 0.02) ** 2) + 0.12 * np.exp(-((t - b - 0.28) / 0.07) ** 2)
    q = pt.detect(sig, FS)
    expected = np.round(beats * FS).astype(int)
    assert q.peaks.size == expected.size
    assert np.abs(q.peaks - expected).max() <= 2
