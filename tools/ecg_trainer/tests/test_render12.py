"""Geometry of the 12-lead layout (render12). Synthetic signals only, no PTB-XL files."""
import numpy as np
import pytest

from ecg_trainer import render, render12
from ecg_trainer.render12 import GRID, LEADS, Layout12

FS = 500.0
LAY = render12.DEFAULT_LAYOUT12


def flat(value=0.0, fs=FS, seconds=10.0):
    return {l: np.full(int(seconds * fs), value) for l in LEADS}


def ink(img):
    a = np.asarray(img).astype(int)
    return (a[..., 0] < 90) & (a[..., 1] < 90) & (a[..., 2] < 90)


def test_page_size_is_whole_large_squares_at_8_px_per_mm():
    assert LAY.px_per_mm == render.DEFAULT_LAYOUT.px_per_mm == 8.0
    assert (LAY.width_mm, LAY.height_mm) == (270.0, 170.0)  # 5+10+250+5 ; 5+4*40+5
    assert LAY.width_mm % 5 == 0 and LAY.height_mm % 5 == 0
    assert LAY.size_px == (2160, 1360)


def test_time_and_voltage_scales_match_the_strip():
    assert LAY.x_px(0.0) == 15 * 8  # margin + calibration zone
    assert LAY.x_px(1.0) - LAY.x_px(0.0) == 25 * 8  # 25 mm/s
    assert LAY.x_px(0.2) - LAY.x_px(0.0) == pytest.approx(5 * 8)  # one large square = 0.2 s
    for row in range(LAY.n_rows):
        assert LAY.y_px(row, 0.0) - LAY.y_px(row, 1.0) == 10 * 8  # 10 mm/mV, up is smaller y
        assert LAY.y_px(row, 0.0) == (5 + 40 * row + 25) * 8
    assert LAY.y_px(1, 0.0) - LAY.y_px(0, 0.0) == 40 * 8


def test_panels_follow_the_standard_layout():
    panels = LAY.panels()
    assert len(panels) == 13
    grid = {(p.row, p.col): p for p in panels if p.col >= 0}
    assert [[grid[r, c].lead for c in range(4)] for r in range(3)] == [list(row) for row in GRID]
    assert [grid[0, c].lead for c in range(4)] == ["I", "AVR", "V1", "V4"]
    for (r, c), p in grid.items():
        assert (p.t0, p.t1) == (c * 2.5, (c + 1) * 2.5)
    rhythm = [p for p in panels if p.col == -1]
    assert len(rhythm) == 1 and rhythm[0].lead == "II" and rhythm[0].row == 3
    assert (rhythm[0].t0, rhythm[0].t1) == (0.0, 10.0)
    assert sorted({p.lead for p in panels}) == sorted(LEADS)


def test_calibration_pulse_is_1_mv_by_0_2_s():
    pts = LAY.cal_pulse(0)
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    assert max(ys) - min(ys) == 10 * 8  # 10 mm tall
    top = [x for x, y in pts if y == min(ys)]
    assert max(top) - min(top) == 5 * 8  # 5 mm = 0.2 s wide
    assert min(xs) == 5 * 8 and max(xs) == LAY.x_px(0.0)  # fills the zone before t = 0
    assert max(ys) == LAY.y_px(0, 0.0)  # sits on the row baseline


def test_separators_sit_on_column_boundaries():
    ticks = LAY.separators()
    assert len(ticks) == 3 * 3
    assert sorted({t[0] for t in ticks}) == [LAY.x_px(2.5), LAY.x_px(5.0), LAY.x_px(7.5)]


def test_each_column_draws_its_own_time_window():
    """A 1 mV step in V1 at t = 6 s shows in the V1 panel; one at t = 1 s must not."""
    sig = flat()
    v1 = np.zeros(int(10 * FS))
    v1[int(5.9 * FS):int(6.1 * FS)] = 1.0  # inside the V1 window (5-7.5 s)
    v1[int(0.9 * FS):int(1.1 * FS)] = 1.0  # outside it: never drawn
    sig["V1"] = v1
    m = ink(render12.render12(sig, FS))
    y_top = int(round(float(LAY.y_px(0, 1.0))))  # V1 is on row 0
    x_in = int(round(float(LAY.x_px(6.0))))
    x_out = int(round(float(LAY.x_px(1.0))))
    assert m[y_top - 2:y_top + 3, x_in - 3:x_in + 4].any()
    assert not m[y_top - 2:y_top + 3, x_out - 3:x_out + 4].any()


def test_flat_leads_sit_on_their_baselines_after_offset_removal():
    m = ink(render12.render12(flat(0.7), FS))  # a constant offset is removed per lead
    for row in range(LAY.n_rows):
        y = int(round(float(LAY.y_px(row, 0.0))))
        x = int(round(float(LAY.x_px(1.2 if row < 3 else 8.8))))
        assert m[y - 2:y + 3, x].any(), row
        assert not m[int(LAY.y_px(row, 0.7)) - 1:int(LAY.y_px(row, 0.7)) + 2, x].any()


def test_image_size_and_lower_sampling_rate():
    img = render12.render12(flat(fs=100.0), 100.0)
    assert img.size == LAY.size_px


def test_missing_or_short_leads_are_rejected():
    sig = flat()
    del sig["AVF"]
    with pytest.raises(ValueError, match="AVF"):
        render12.render12(sig, FS)
    sig = flat()
    sig["V6"] = sig["V6"][:100]
    with pytest.raises(ValueError, match="V6"):
        render12.render12(sig, FS)


def test_lead_names_from_wfdb_are_upper_cased():
    arr = np.zeros((10, 3))
    out = render12.signals_from_record(arr, ["I", "aVR", "V1"])
    assert list(out) == ["I", "AVR", "V1"]


def test_custom_layout_keeps_the_scales():
    lay = Layout12(px_per_mm=4.0)
    assert lay.size_px == (1080, 680)
    assert lay.x_px(1.0) - lay.x_px(0.0) == 25 * 4
