import json

import cv2
import numpy as np
import pytest

from conftest import FS, synthetic_ecg
from ecg_trainer import export_exercises as ex
from ecg_trainer import render
from ecg_trainer.digitize import digitize
from ecg_trainer.pan_tompkins import detect
from ecg_trainer.rhythm import Rhythm, classify


def _r(label, hr, cv=0.03):
    return Rhythm(label, hr, cv, "")


def _diff(ink=1000, removed=400, filled=50, specks=0):
    return ex.MorphDiff(ink, removed, filled, specks, np.zeros((2, 2, 3), np.uint8))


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
    e = ex.entry(ex.Candidate(3, rhythm, _r(rhythm, hr, cv), _r(rhythm, hr + 0.4, cv)), _diff())
    ex.validate([e])
    assert e["id"] == "ptbxl-00003" and e["hr_true"] == round(hr, 1)
    assert e["source"] == "PTB-XL v1.0.3 lead II" and e["needs_review"] is True
    assert en in e["reason_en"] and ar in e["reason_ar"]
    assert e["stages"] == ["grid_removed.webp", "binary.webp", "cleaned_diff.webp",
                           "overlay.webp", "peaks.webp"]
    assert "400" in e["stage_captions"]["cleaned_diff.webp"]["ar"]
    assert e["morphology"] == {"ink_px": 1000, "removed_px": 400, "shifted_px": 0,
                               "filled_px": 50, "speck_px": 0}


def test_validate_rejects_bad_entries():
    good = ex.entry(_c(3, "NORM", 72), _diff())
    for broken in ({**good, "rhythm": "VT"}, {**good, "hr_true": "72"},
                   {k: v for k, v in good.items() if k != "reason_ar"}, {**good, "id": "x"},
                   {**good, "stage_captions": {}},
                   {**good, "stages": good["stages"][:2] + ["cleaned.webp"] + good["stages"][3:]}):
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
        assert all(w > h > 0 for w, h in e["image_sizes"].values())
        assert abs(e["hr_true"] - 60) > 3 and abs(e["hr_true"] - 100) > 3
    assert ex.folder_size(ex.OUT) < 6_000_000


def test_morph_diff_colours_every_change_and_counts_specks():
    b = np.zeros((40, 60), np.uint8)
    b[10:13, 5:50] = 255  # a 3 px thick trace
    b[11, 30] = 0  # a 1 px hole inside it
    b[30, 40] = 255  # an isolated speck
    mask = ex.clean_mask(b)
    d = ex.morph_diff(b, mask)
    img = d.image
    red, blue, green = ((img == c).all(-1) for c in ((220, 38, 38), (37, 99, 235), (22, 163, 74)))
    grey = (img == (60, 60, 60)).all(-1)
    ink = b > 0
    assert d.ink_px == int(ink.sum()) and d.speck_px == 1
    assert red[30, 40]  # the speck is gone, in red
    assert np.array_equal(grey | blue | green, mask > 0)  # the picture is exactly the cleaned mask
    assert not (red & (mask > 0)).any()  # red = ink that is no longer there
    assert d.removed_px >= int(red.sum()) and d.shifted_px == int(blue.sum())
    assert not (blue & ink).any()  # blue = never was ink


def test_opencv_even_kernel_moves_the_trace():
    """Documents the known issue the diff shows in blue. If digitize.clean_mask is fixed to
    a centred opening, this test fails on purpose: update the captions with it."""
    b = np.zeros((20, 40), np.uint8)
    b[8:10, 5:35] = 255  # a clean 2 px line: a centred 2x2 opening would keep it as it is
    d = ex.morph_diff(b, ex.clean_mask(b))
    assert d.shifted_px > 0 and d.shifted
    assert "moved the trace" in ex.diff_captions(d)[ex.DIFF]["en"]


def test_morph_diff_refuses_a_mask_it_cannot_reproduce():
    b = np.zeros((20, 20), np.uint8)
    b[5:9, 5:15] = 255
    with pytest.raises(ValueError):
        ex.morph_diff(b, np.zeros_like(b))


def test_diff_captions_are_honest():
    edge = ex.diff_captions(_diff(removed=400, specks=3))[ex.DIFF]
    assert not _diff().shifted
    assert "حافة الخط" in edge["ar"] and "edge of the trace" in edge["en"] and "3" in edge["en"]
    noisy = ex.diff_captions(_diff(removed=400, specks=200))[ex.DIFF]
    assert "200 isolated specks" in noisy["en"]
    empty = _diff(ink=10000, removed=20, filled=5)
    assert empty.nearly_empty and not _diff().nearly_empty
    caps = ex.diff_captions(empty, _diff(removed=300, specks=40))
    assert "almost nothing" in caps[ex.DIFF]["en"] and "40 isolated" in caps[ex.PHOTO_DIFF]["en"]
    assert ex.stage_files(True)[3] == ex.PHOTO_DIFF
