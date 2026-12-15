import json

import cv2
import numpy as np
import pytest
from PIL import Image

from conftest import FS, synthetic_ecg
from ecg_trainer import export_exercises as ex
from ecg_trainer import render
from ecg_trainer.digitize import digitize
from ecg_trainer.pan_tompkins import detect
from ecg_trainer.rhythm import Rhythm, classify


def _r(label, hr, cv=0.03):
    return Rhythm(label, hr, cv, "")


def _diff(ink=1000, removed=40, filled=50, specks=0, blobs=0):
    return ex.MorphDiff(ink, removed, filled, specks, blobs, np.zeros((2, 2, 3), np.uint8))


def _c(ecg_id, label, hr=75.0, cv=0.03, img=None, img_hr=None, orig=None):
    return ex.Candidate(ecg_id, label, _r(orig or label, hr, cv),
                        _r(img or label, hr if img_hr is None else img_hr, cv))


@pytest.mark.parametrize("cand, ok", [
    (_c(1, "NORM", 75), True),
    (_c(2, "NORM", 75, img="SBRAD"), False),  # image disagrees
    (_c(3, "AFIB", 80, cv=0.3, orig="NORM"), False),  # rules on the original disagree
    (_c(4, "NORM", 63.0), False),  # exactly 3 bpm from 60 counts as "within"
    (_c(5, "NORM", 63.1), True),
    (_c(6, "STACH", 102.9), False),
    (_c(7, "STACH", 103.1), True),
    (_c(8, "SBRAD", 50, img_hr=58), False),  # image 2 bpm from 60
    (_c(9, "NORM", 80, img_hr=84), False),  # image 4 bpm off the original
    (_c(10, "AFIB", 80, cv=0.17), False),  # RR CV too close to the 0.15 AF threshold
    (_c(11, "AFIB", 80, cv=0.19), True),
    (_c(12, "NORM", 80, cv=0.13), False),
])
def test_why_not(cand, ok):
    assert (ex.why_not(cand) is None) is ok


def test_select_three_per_rhythm_lowest_ids_and_skips_ambiguous():
    cands = []
    for rhythm, hr, cv in (("NORM", 75, 0.03), ("SBRAD", 48, 0.03),
                           ("STACH", 115, 0.03), ("AFIB", 85, 0.3)):
        base = {"NORM": 100, "SBRAD": 200, "STACH": 300, "AFIB": 400}[rhythm]
        cands += [_c(base + i, rhythm, hr, cv) for i in (5, 1, 4, 2)]
        cands.append(_c(base, rhythm, hr, cv, img="UNKNOWN"))  # lowest id but ambiguous
    chosen = ex.select(cands)
    assert [c.ecg_id for c in chosen] == [101, 102, 104, 201, 202, 204,
                                          301, 302, 304, 401, 402, 404]


def test_select_fails_loudly_when_a_rhythm_is_short():
    cands = [_c(i, "NORM", 75) for i in range(3)]
    with pytest.raises(ValueError, match="SBRAD"):
        ex.select(cands)


@pytest.mark.parametrize("rhythm, hr, cv, en, ar", [
    ("NORM", 72.3, 0.07, "normal sinus rhythm", "نظم جيبي طبيعي"),
    ("SBRAD", 45.8, 0.06, "below 60", "بطء جيبي"),
    ("STACH", 120.0, 0.02, "above 100", "تسارع جيبي"),
    ("AFIB", 77.9, 0.22, "0.22 > 0.15", "رجفان أذيني"),
])
def test_entry_matches_schema_and_reason(rhythm, hr, cv, en, ar):
    e = ex.entry(ex.Candidate(3, rhythm, _r(rhythm, hr, cv), _r(rhythm, hr + 0.4, cv)), _diff(),
                 r_peaks_s=[0.4, 1.2, 2.0])
    ex.validate([e])
    assert e["strip_geometry"]["t0_px"] == 40.0  # default: the 5 mm margin
    assert e["id"] == "ptbxl-00003" and e["hr_true"] == round(hr, 1)
    assert e["source"] == "PTB-XL v1.0.3 lead II" and e["needs_review"] is True
    assert en in e["reason_en"] and ar in e["reason_ar"]
    assert e["stages"] == ["grid_removed.webp", "binary.webp", "cleaned_diff.webp",
                           "overlay.webp", "peaks.webp"]
    assert "40" in e["stage_captions"]["cleaned_diff.webp"]["ar"]
    assert e["morphology"] == {"clean": {"ink_px": 1000, "removed_px": 40, "speck_px": 0,
                                         "speck_blobs": 0, "edge_px": 40, "filled_px": 50}}


def test_validate_rejects_bad_entries():
    good = ex.entry(_c(3, "NORM", 72), _diff(), r_peaks_s=[0.5, 1.3, 2.1])
    for broken in ({**good, "rhythm": "VT"}, {**good, "hr_true": "72"},
                   {k: v for k, v in good.items() if k != "reason_ar"}, {**good, "id": "x"},
                   {**good, "stage_captions": {}},
                   {**good, "stages": good["stages"][:2] + ["cleaned.webp"] + good["stages"][3:]},
                   {**good, "r_peaks_s": [1.3, 0.5]}, {**good, "r_peaks_s": [0.5]},
                   {**good, "strip_geometry": {**good["strip_geometry"], "px_per_mm": 0}}):
        with pytest.raises(ValueError):
            ex.validate([broken])
    with pytest.raises(ValueError, match="repeated"):
        ex.validate([good, good])


def test_write_assets_gives_webp_files(tmp_path):
    sig, _ = synthetic_ecg(0.8)
    path = tmp_path / "strip.png"
    render.render(sig, FS).save(path)
    bgr = cv2.imread(str(path))
    dig = digitize(bgr, FS)
    q = detect(dig.signal, FS)
    folder = tmp_path / "ptbxl-00042"
    folder.mkdir()
    (folder / "cleaned.webp").write_bytes(b"old")  # a stage from an older export
    names, diff = ex.write_assets(folder, bgr, dig, sig, FS, q, classify(q.rr_s))
    assert names == ["strip.webp"] + [f"{s}.webp" for s in ex.STAGES]
    assert not (folder / "cleaned.webp").exists()
    assert diff.ink_px > 0 and diff.removed_px >= diff.speck_px
    for n in names:
        head = (tmp_path / "ptbxl-00042" / n).read_bytes()[:12]
        assert head[:4] == b"RIFF" and head[8:12] == b"WEBP", n
    assert not list((tmp_path / "ptbxl-00042").glob("*.png"))  # temporary PNGs removed


def test_shipped_exercises_json_if_exported():
    path = ex.OUT / "exercises.json"
    if not path.exists():
        pytest.skip("exercises not exported yet")
    data = json.loads(path.read_text(encoding="utf-8"))
    ex.validate(data)
    assert len(data) == 12
    assert {r: sum(e["rhythm"] == r for e in data) for r in ex.RHYTHMS} == {r: 3 for r in ex.RHYTHMS}
    for e in data:
        assert all((ex.OUT / e["id"] / n).exists() for n in [e["strip"], *e["stages"]])
        assert sorted(p.name for p in (ex.OUT / e["id"]).iterdir()) == sorted([e["strip"], *e["stages"]])
        assert sorted(e["image_sizes"]) == sorted([e["strip"], *e["stages"]])
        # the system's R peaks give back the system's heart rate, and each one sits within 50 ms
        # (10 px) of the top or the bottom of its QRS in the strip: the bottom when the record's
        # QRS points mostly down in lead II (103, most beats of 282), as pan_tompkins decides
        rr = np.diff(e["r_peaks_s"])
        assert 60 / np.median(rr) == pytest.approx(e["hr_image"], abs=0.11)
        g = e["strip_geometry"]
        assert (g["px_per_mm"], g["mm_per_s"], g["width_px"], g["height_px"]) == (8.0, 25.0, 2080, 320)
        ink = np.asarray(Image.open(ex.OUT / e["id"] / e["strip"]).convert("L")) < 100  # trace, not grid
        top = np.array([np.argmax(c) if c.any() else 10**6 for c in ink.T])
        bot = np.array([ink.shape[0] - 1 - np.argmax(c[::-1]) if c.any() else -1 for c in ink.T])
        for t in e["r_peaks_s"]:
            x = int(round(g["t0_px"] + t * g["mm_per_s"] * g["px_per_mm"]))
            lo, hi, a, b = max(0, x - 40), x + 41, max(0, x - 10), x + 11
            up = top[a:b].min() <= top[lo:hi].min() + 3
            down = bot[a:b].max() >= bot[lo:hi].max() - 3
            assert up or down, f"{e['id']}: peak at {t} s is not on a QRS extreme"
        assert all(w > h > 0 for w, h in e["image_sizes"].values())
        assert abs(e["hr_true"] - 60) > 3 and abs(e["hr_true"] - 100) > 3
    assert ex.folder_size(ex.OUT) < 6_000_000


def test_morph_diff_colours_every_change_and_counts_specks():
    b = np.zeros((40, 60), np.uint8)
    b[10:12, 5:50] = 255  # a clean 2 px trace: the centred opening keeps all of it
    b[12, 20] = 255  # a 1 px bump on its edge: removed, but not a speck
    b[10, 30] = 0  # a 1 px nick: the opening widens it to (11, 30), the closing fills both
    b[30, 40] = 255  # an isolated speck
    b[33:35, 10] = 255  # a second speck, 2 px tall but 1 px wide
    d = ex.morph_diff(b, ex.clean_mask(b))
    assert d.ink_px == int((b > 0).sum())
    assert (d.removed_px, d.speck_px, d.speck_blobs, d.edge_px, d.filled_px) == (5, 3, 2, 2, 2)
    img = d.image
    assert tuple(img[30, 40]) == tuple(img[12, 20]) == (220, 38, 38)  # red: removed
    assert tuple(img[10, 30]) == tuple(img[11, 30]) == (22, 163, 74)  # green: filled
    assert tuple(img[10, 20]) == (60, 60, 60)  # grey: kept
    assert np.array_equal((img != 255).any(-1), (b > 0) | (ex.clean_mask(b) > 0))


def test_trace_does_not_move():
    """Regression for the old cv2 even-kernel opening, which moved the trace by one pixel:
    on a clean 2 px line the cleaning must change nothing at all."""
    b = np.zeros((20, 40), np.uint8)
    b[8:10, 5:35] = 255
    d = ex.morph_diff(b, ex.clean_mask(b))
    assert (d.removed_px, d.filled_px) == (0, 0)
    assert np.array_equal((d.image == (60, 60, 60)).all(-1), b > 0)


def test_morph_diff_refuses_a_mask_it_cannot_reproduce():
    b = np.zeros((20, 20), np.uint8)
    b[5:9, 5:15] = 255
    with pytest.raises(ValueError):
        ex.morph_diff(b, np.zeros_like(b))


def test_diff_captions_are_honest():
    none = ex.diff_captions(_diff(removed=40, specks=0, blobs=0))[ex.DIFF]
    assert "لم يجد أي نقطة معزولة" in none["ar"] and "found no isolated specks" in none["en"]
    assert "40 px of one-pixel bumps" in none["en"]
    few = ex.diff_captions(_diff(removed=40, specks=3, blobs=2), _diff(removed=300, specks=9, blobs=5))
    assert "only 2 isolated specks (3 px)" in few[ex.DIFF]["en"]
    assert "phone-like image of the same record (blur + JPEG): 5 isolated specks" in few[ex.DIFF]["en"]
    assert ex.PHOTO_DIFF not in few
    assert "نقطتان معزولتان" in few[ex.DIFF]["ar"] and "5 نقاط معزولة" in few[ex.DIFF]["ar"]
    one = ex.diff_captions(_diff(), _diff(removed=300, specks=1, blobs=1))[ex.DIFF]
    assert "1 isolated speck and" in one["en"] and "نقطة معزولة واحدة" in one["ar"]
    empty = _diff(ink=10000, removed=20, filled=5)
    assert empty.nearly_empty and not _diff().nearly_empty
    caps = ex.diff_captions(empty, _diff(removed=300, specks=40, blobs=12), phone_page=True)
    assert "almost nothing" in caps[ex.DIFF]["en"] and "Next page" in caps[ex.DIFF]["en"]
    assert "12 isolated specks (40 px)" in caps[ex.PHOTO_DIFF]["en"]
    assert ex.stage_files(True)[3] == ex.PHOTO_DIFF


def test_entry_adds_the_phone_page_only_when_the_clean_diff_is_empty():
    c = _c(3, "NORM", 72)
    assert ex.entry(c, _diff(), _diff())["stages"] == ex.stage_files(False)
    e = ex.entry(c, _diff(ink=10000, removed=1, filled=1), _diff(), r_peaks_s=[1.0, 2.0])
    assert e["stages"] == ex.stage_files(True)
    ex.validate([e])



def test_morph_diff_refuses_an_opening_that_moves_the_trace(monkeypatch):
    """The old cv2 even-kernel opening must not come back unnoticed."""
    old_open = lambda m, k: cv2.morphologyEx(m, cv2.MORPH_OPEN, np.ones((k, k), np.uint8))  # noqa: E731
    monkeypatch.setattr(ex, "morph_open", old_open)
    b = np.zeros((20, 40), np.uint8)
    b[8:10, 5:35] = 255
    mask = ex.morph_close(old_open(b, 2), 3)
    with pytest.raises(ValueError, match="added pixels"):
        ex.morph_diff(b, mask)


def test_strip_geometry_maps_time_like_the_renderer():
    g = ex.strip_geometry(41.0)
    lay = render.DEFAULT_LAYOUT
    assert g["t0_px"] == 41.0 and g["px_per_mm"] == lay.px_per_mm
    # one second is 25 mm = 200 px, as render.Layout.x_px draws it
    assert g["mm_per_s"] * g["px_per_mm"] == lay.x_px(1.0) - lay.x_px(0.0)
