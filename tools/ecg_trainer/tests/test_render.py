import numpy as np

from conftest import FS, synthetic_ecg
from ecg_trainer import render


def test_layout_maps_mm_to_px():
    lay = render.DEFAULT_LAYOUT
    assert lay.size_px == (2080, 320)  # (10 s * 25 mm + 2 * 5 mm) * 8 ; 40 mm * 8
    assert lay.x_px(0.0) == 40.0  # 5 mm margin
    assert lay.x_px(1.0) == 40.0 + 25 * 8  # 25 mm/s
    assert lay.y_px(0.0) == 22 * 8  # baseline
    assert lay.y_px(1.0) == 22 * 8 - 10 * 8  # 10 mm/mV, up is smaller y


def test_render_has_grid_and_ink(regular_ecg):
    sig, _ = regular_ecg
    img = np.asarray(render.render(sig, FS))
    assert img.shape == (320, 2080, 3)
    r, g, b = img[..., 0].astype(int), img[..., 1].astype(int), img[..., 2].astype(int)
    red = (r - g > 40) & (r - b > 40)
    ink = (r < 80) & (g < 80) & (b < 80)
    assert red.mean() > 0.05  # the grid covers a visible share of the paper
    assert 0.002 < ink.mean() < 0.05  # the trace is thin
    # a large grid line every 40 px: column 40 is mostly red (except where ink crosses)
    assert red[:, 40].mean() > 0.9
    # the baseline row carries ink where the signal is flat
    assert ink[22 * 8 - 1:22 * 8 + 2, 60:120].any()


def test_degrade_keeps_size_and_changes_pixels(regular_ecg):
    sig, _ = regular_ecg
    clean = render.render(sig, FS)
    photo = render.degrade(clean, seed=1)
    assert photo.size == clean.size
    diff = np.abs(np.asarray(photo, int) - np.asarray(clean, int)).mean()
    assert 1 < diff < 30  # visibly degraded, still the same picture


def test_save_pair_and_load_truth(tmp_path, regular_ecg):
    sig, _ = regular_ecg
    paths = render.save_pair(sig, FS, tmp_path / "00001")
    assert all(p.exists() for p in paths.values())
    truth, fs, layout = render.load_truth(paths["truth"])
    np.testing.assert_array_equal(truth, sig)
    assert fs == FS
    assert layout == render.DEFAULT_LAYOUT
