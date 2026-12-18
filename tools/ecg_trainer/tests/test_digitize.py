import cv2
import numpy as np
import pytest

from conftest import FS, synthetic_ecg
from ecg_trainer import digitize as D
from ecg_trainer import render
from ecg_trainer.metrics import snr_db


def _bgr(img):
    return cv2.cvtColor(np.asarray(img), cv2.COLOR_RGB2BGR)


@pytest.fixture(scope="module")
def strip():
    sig, peaks = synthetic_ecg(0.8)
    img = render.render(sig, FS)
    return sig, peaks, _bgr(img), _bgr(render.degrade(img))


# ----------------------------------------------------------------------------- 1. grid
def test_remove_grid_whitens_red_and_keeps_ink(strip):
    _, _, clean, _ = strip
    grey = D.remove_grid(clean)
    assert grey.shape == clean.shape[:2]
    # a large grid line column, away from the trace, is paper-white now
    assert grey[40:120, 40].min() > 240
    # the baseline row still has ink where the trace is flat
    assert grey[22 * 8, 60:120].min() < 80


# ----------------------------------------------------------------------------- 2. otsu
def test_binarize_separates_ink_from_paper():
    grey = np.full((50, 50), 250, np.uint8)
    grey[20:23, :] = 30  # a dark line
    grey[10, 10] = 200  # light grey speck must stay paper
    binary, thr = D.binarize(grey)
    assert 30 <= thr < 250  # two grey levels only: Otsu lands on the dark one
    assert binary[21].all() and not binary[5].any()
    assert binary[10, 10] == 0


# ----------------------------------------------------------------------------- 3. morphology
def test_clean_mask_removes_specks_and_closes_gaps():
    m = np.zeros((40, 100), np.uint8)
    m[20:23, :] = 255  # trace
    m[20:23, 50] = 0  # a one-pixel break
    m[5, 70] = 255  # a speck
    out = D.clean_mask(m)
    assert out[21, 50] == 255  # bridged
    assert out[5, 70] == 0  # removed
    assert out[21, 10] == 255  # trace untouched


def test_morphology_does_not_move_the_trace():
    """Regression: cv2.MORPH_OPEN with the even 2x2 kernel used to shift the trace by 1 px."""
    m = np.zeros((40, 100), np.uint8)
    m[20:22, 10:90] = 255  # a clean 2 px line: an opening must keep it exactly
    assert np.array_equal(D.morph_open(m, 2), m)
    assert np.array_equal(D.clean_mask(m), m)
    for k in (2, 3, 4):  # every pixel kept by the opening was ink before
        noisy = m.copy()
        noisy[5, 30] = noisy[30, 60:62] = 255
        assert not (D.morph_open(noisy, k) & ~noisy).any(), k


def test_odd_close_matches_opencv_and_even_close_is_centred():
    rng = np.random.default_rng(0)
    m = (rng.random((50, 80)) > 0.7).astype(np.uint8) * 255
    k3 = np.ones((3, 3), np.uint8)
    assert np.array_equal(D.morph_close(m, 3), cv2.morphologyEx(m, cv2.MORPH_CLOSE, k3))
    assert np.array_equal(D.morph_open(m, 3), cv2.morphologyEx(m, cv2.MORPH_OPEN, k3))
    closed = D.morph_close(m, 2)
    assert not (m & ~closed).any()  # a closing only adds


# ----------------------------------------------------------------------------- 4. trace
def test_extract_trace_median_gap_fill_and_apex():
    m = np.zeros((60, 30), np.uint8)
    m[29:32, :] = 255  # a 3 px thick flat line around row 30
    m[29:32, 10:13] = 0  # gap of 3 columns -> interpolated
    m[5, 20] = 255  # speck above the line: the median stays on the line
    m[10:32, 25] = 255  # long vertical run up to row 10 at column 25 (a spike apex)
    m[20:32, 24] = 255  # shoulders either side so column 25 is a local extremum
    m[20:32, 26] = 255
    y = D.extract_trace(m)
    assert y[5] == 30 and y[11] == 30  # flat and gap-filled
    assert abs(y[20] - 30) < 1  # speck ignored
    assert y[25] == 10  # apex snapped to the top of the run
    assert y[24] == np.median(np.arange(20, 32))  # shoulder keeps its median (not widened)


def test_extract_trace_long_gap_stays_nan():
    m = np.zeros((20, 200), np.uint8)
    m[10, :50] = 255
    m[10, 150:] = 255  # 100-column gap > max_gap_px
    y = D.extract_trace(m)
    assert np.isnan(y[100]) and y[10] == 10 and y[160] == 10


# ----------------------------------------------------------------------------- 5. calibration
def test_grid_pitch_is_measured_from_the_image(strip):
    _, _, clean, photo = strip
    assert abs(D.grid_pitch_px(clean) - 8.0) < 0.02
    assert abs(D.grid_pitch_px(photo) - 8.0) < 0.05


def test_grid_pitch_follows_the_rendering_resolution():
    sig, _ = synthetic_ecg(0.8)
    lay = render.Layout(px_per_mm=6.0, height_mm=40, baseline_mm=22, margin_mm=5, duration_s=10)
    img = render.render(sig, FS, lay)
    assert abs(D.grid_pitch_px(_bgr(img)) - 6.0) < 0.03


def test_baseline_is_the_most_common_height():
    trace = np.array([100.0] * 80 + [60.0] * 5 + [120.0] * 5 + [99.0] * 10)
    assert D.baseline_row(trace) == pytest.approx(100.0, abs=0.5)


# ----------------------------------------------------------------------------- 6. resample
def test_resample_to_uniform_grid():
    t = np.array([0.0, 0.015, 0.02, 0.05])
    mv = np.array([0.0, 1.5, 2.0, 5.0])  # mv = 100 * t
    out = D.resample(t, mv, 100.0)
    np.testing.assert_allclose(out, [0.0, 1.0, 2.0, 3.0, 4.0, 5.0], atol=1e-9)


# ----------------------------------------------------------------------------- all together
def test_digitize_recovers_the_signal(strip):
    sig, peaks, clean, photo = strip
    for bgr, min_snr in ((clean, 14.0), (photo, 12.0)):
        d = D.digitize(bgr, FS)
        assert d.fs == FS
        assert abs(d.signal.size - sig.size) <= 3
        assert abs(d.px_per_mm - 8.0) < 0.05
        assert abs(d.baseline_px - 22 * 8) < 1.5
        snr, al = snr_db(sig, d.signal)
        assert snr > min_snr
        assert abs(al.shift) <= 2
        # amplitude survives within 20 %: the apex of a 2-sample-wide R wave falls between
        # output samples, and the line thickness blurs the top (documented limit)
        assert abs(d.signal.max() - sig.max()) < 0.2 * sig.max()


def test_digitize_without_trace_raises():
    sig = np.zeros(1000)  # a flat line still is a trace...
    blank = np.asarray(render.render(sig, FS)).copy()
    blank[:] = (255, 253, 248)  # ...so wipe it: paper only, no grid, no ink
    with pytest.raises(ValueError):
        D.digitize(cv2.cvtColor(blank, cv2.COLOR_RGB2BGR), FS)
