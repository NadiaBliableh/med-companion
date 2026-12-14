"""Export ECG reading exercises for the Flutter app (ECG Trainer phase 2).

  python -m ecg_trainer.export_exercises            write mobile/assets/ecg_trainer/
  python -m ecg_trainer.export_exercises --out DIR  somewhere else

Takes the 40 PTB-XL records of stage 1, keeps only the unambiguous ones, picks 3 per
rhythm and writes, for each, the clean strip the student reads plus the five images of how
the pipeline read it, all as WebP, and one exercises.json. The PTB-XL files must already be
in data/ (run the pipeline once first); the clean strips are re-rendered if missing.
"""
from __future__ import annotations

import argparse
import inspect
import json
import pathlib
import random
import re
import shutil
from dataclasses import dataclass

import cv2
import matplotlib
import numpy as np
from PIL import Image

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

from . import dataset, render  # noqa: E402
from .digitize import Digitized, clean_mask, digitize  # noqa: E402
from .metrics import snr_db  # noqa: E402
from .pan_tompkins import QRS, detect  # noqa: E402
from .rhythm import AF_RR_CV, BRADY_BPM, TACHY_BPM, Rhythm, classify  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent.parent
REPO = HERE.parent.parent
DATA = HERE / "data" / "ptbxl"
IMAGES = HERE / "output" / "images"
OUT = REPO / "mobile" / "assets" / "ecg_trainer"

RHYTHMS = ("NORM", "SBRAD", "STACH", "AFIB")  # the order of the exercise list
PER_RHYTHM = 3
SOURCE = "PTB-XL v1.0.3 lead II"

# Team decision (given in the task): a heart rate within 3 bpm of a rule boundary (60/100)
# is not an exercise. One pixel of RR at 100 Hz already moves 60 bpm by 0.6 bpm, and a
# student counting squares cannot be asked to decide on the wrong side of a line by 1 bpm.
BOUNDARY_MARGIN_BPM = 3.0
# Team decision: the heart rate read from the image must agree with the original within
# 3 bpm. The stage viewer shows the system's reading next to the answer; a 7 bpm gap
# (record 321) would teach the wrong number.
MAX_IMAGE_HR_GAP_BPM = 3.0
# Team decision: the RR irregularity must be at least 0.03 away from the AF threshold
# (0.15), on the original and the image, for the same reason as the heart-rate margin.
CV_MARGIN = 0.03

WEBP_QUALITY = 80  # photos and figures; the black-and-white masks are saved lossless
# Stage 3 shows what the morphology changed (cleaned_diff), not the cleaned mask alone: next
# to the Otsu image the plain mask looked identical to a student.
STAGES = ("grid_removed", "binary", "cleaned_diff", "overlay", "peaks")
STRIP = "strip.webp"
DIFF = "cleaned_diff.webp"
PHOTO_DIFF = "cleaned_diff_photo.webp"  # only when the clean-image diff is almost empty
# Team decision: "almost empty" = the opening and the closing together change fewer pixels
# than 1 % of the ink. Then the same step on the phone-like image is shown for comparison.
NEARLY_EMPTY_FRACTION = 0.01
ID_RE = re.compile(r"^ptbxl-\d{5}$")
# Team decision: the app shows the exercises in file order, and three of a rhythm in a row
# would give the answer away. A fixed seed keeps the order the same on every export.
ORDER_SEED = 2026


@dataclass(frozen=True)
class Candidate:
    ecg_id: int
    label: str  # PTB-XL
    on_original: Rhythm  # rules on the PTB-XL signal
    on_image: Rhythm  # rules on the signal digitized from the clean image


def exercise_id(ecg_id: int) -> str:
    return f"ptbxl-{ecg_id:05d}"


def why_not(c: Candidate) -> str | None:
    """None when the record is an unambiguous exercise, else the first reason it is not."""
    if not (c.label == c.on_original.label == c.on_image.label):
        return (f"labels disagree: PTB-XL {c.label}, original {c.on_original.label}, "
                f"image {c.on_image.label}")
    for name, r in (("original", c.on_original), ("image", c.on_image)):
        for limit in (BRADY_BPM, TACHY_BPM):
            if abs(r.heart_rate - limit) <= BOUNDARY_MARGIN_BPM:
                return f"{name} HR {r.heart_rate:.1f} within {BOUNDARY_MARGIN_BPM:g} bpm of {limit:g}"
        if abs(r.rr_cv - AF_RR_CV) < CV_MARGIN:
            return f"{name} RR CV {r.rr_cv:.2f} within {CV_MARGIN:g} of {AF_RR_CV:g}"
    gap = abs(c.on_image.heart_rate - c.on_original.heart_rate)
    if gap > MAX_IMAGE_HR_GAP_BPM:
        return f"image HR off by {gap:.1f} bpm"
    return None


def select(cands: list[Candidate], per_rhythm: int = PER_RHYTHM) -> list[Candidate]:
    """The lowest ecg_ids that pass, per rhythm (deterministic, same rule as dataset.py)."""
    chosen: list[Candidate] = []
    for rhythm in RHYTHMS:
        ok = sorted((c for c in cands if c.label == rhythm and why_not(c) is None),
                    key=lambda c: c.ecg_id)
        if len(ok) < per_rhythm:
            raise ValueError(f"only {len(ok)} unambiguous {rhythm} records, need {per_rhythm}")
        chosen += ok[:per_rhythm]
    return chosen


def reasons(rhythm: str, hr: float, cv: float) -> tuple[str, str]:
    """Why the rules give this rhythm, in English and Arabic (gender-neutral)."""
    bpm, cvs = f"{hr:.0f}", f"{cv:.2f}"
    if rhythm == "AFIB":
        return (f"The RR intervals are irregularly irregular (RR CV {cvs} > {AF_RR_CV:g}): "
                f"atrial fibrillation. The rate ({bpm} bpm) does not change the label.",
                f"فترات RR غير منتظمة بلا نمط (معامل الاختلاف {cvs} أكبر من {AF_RR_CV:g}): "
                f"رجفان أذيني. المعدل ({bpm} نبضة/دقيقة) لا يغيّر التسمية.")
    reg_en = f"The RR intervals are regular (RR CV {cvs} ≤ {AF_RR_CV:g})"
    reg_ar = f"فترات RR منتظمة (معامل الاختلاف {cvs} ≤ {AF_RR_CV:g})"
    if rhythm == "SBRAD":
        return (f"{reg_en} and the rate is {bpm} bpm, below {BRADY_BPM:.0f}: sinus bradycardia.",
                f"{reg_ar} والمعدل {bpm} نبضة/دقيقة، أقل من {BRADY_BPM:.0f}: بطء جيبي.")
    if rhythm == "STACH":
        return (f"{reg_en} and the rate is {bpm} bpm, above {TACHY_BPM:.0f}: sinus tachycardia.",
                f"{reg_ar} والمعدل {bpm} نبضة/دقيقة، أعلى من {TACHY_BPM:.0f}: تسارع جيبي.")
    if rhythm == "NORM":
        return (f"{reg_en} and the rate is {bpm} bpm, between {BRADY_BPM:.0f} and "
                f"{TACHY_BPM:.0f}: normal sinus rhythm.",
                f"{reg_ar} والمعدل {bpm} نبضة/دقيقة، بين {BRADY_BPM:.0f} و{TACHY_BPM:.0f}: "
                f"نظم جيبي طبيعي.")
    raise ValueError(rhythm)


@dataclass(frozen=True)
class MorphDiff:
    """What digitize.clean_mask changed: opening first, then closing."""
    ink_px: int  # ink pixels after Otsu (stage 2)
    removed_px: int  # removed by the opening (red)
    filled_px: int  # added by the closing (green)
    speck_px: int  # removed pixels that were isolated blobs, not part of the trace
    image: np.ndarray  # RGB: grey = kept, red = removed, blue = moved in, green = filled
    shifted_px: int = 0  # added by the opening itself (blue): see morph_diff

    @property
    def nearly_empty(self) -> bool:
        changed = self.removed_px + self.shifted_px + self.filled_px
        return changed < NEARLY_EMPTY_FRACTION * max(self.ink_px, 1)

    @property
    def shifted(self) -> bool:
        return self.shifted_px > 0.5 * max(self.removed_px, 1)


def morph_diff(binary: np.ndarray, mask: np.ndarray) -> MorphDiff:
    """Re-run the two steps of clean_mask (same kernels, read from its signature) and
    colour what each one changed. Raises if the result is not the mask the pipeline used.

    Known issue, shown rather than hidden: OpenCV anchors an even (2x2) kernel off-centre,
    so its opening also moves the trace by about one pixel. The pixels it moves the trace
    into are not ink in the Otsu image; they are coloured blue and counted in shifted_px.
    """
    p = inspect.signature(clean_mask).parameters
    k_open, k_close = p["open_px"].default, p["close_px"].default
    opened = cv2.morphologyEx(binary, cv2.MORPH_OPEN, np.ones((k_open, k_open), np.uint8))
    closed = cv2.morphologyEx(opened, cv2.MORPH_CLOSE, np.ones((k_close, k_close), np.uint8))
    if not np.array_equal(closed, mask):
        raise ValueError("the diff does not reproduce digitize.clean_mask")
    ink = binary > 0
    removed = ink & (opened == 0)
    filled = (closed > 0) & (opened == 0)  # a pixel opened away and closed back counts here too
    n, lab = cv2.connectedComponents(binary, connectivity=8)
    survives = np.zeros(n, bool)
    survives[np.unique(lab[opened > 0])] = True
    specks = removed & ~survives[lab]  # whole blobs the opening erased
    moved_in = (opened > 0) & ~ink
    img = np.full(binary.shape + (3,), 255, np.uint8)
    img[(opened > 0) & ink] = (60, 60, 60)
    img[removed] = (220, 38, 38)
    img[moved_in] = (37, 99, 235)
    img[filled] = (22, 163, 74)  # a pixel opened away and closed back shows as filled
    return MorphDiff(int(ink.sum()), int(removed.sum()), int(filled.sum()), int(specks.sum()), img,
                     int(moved_in.sum()))


def diff_captions(d: MorphDiff, photo: MorphDiff | None = None) -> dict[str, dict[str, str]]:
    """Per-exercise captions with the real counts. Honest about what the opening removed."""
    out: dict[str, dict[str, str]] = {}
    if d.nearly_empty:
        out[DIFF] = {
            "ar": f"على هذه الصورة النظيفة التنظيف لم يغيّر شيئًا تقريبًا: opening حذف {d.removed_px} "
                  f"بكسل (أحمر) وclosing ملأ {d.filled_px} (أخضر) من {d.ink_px} بكسل حبر. "
                  f"الصفحة التالية: نفس الخطوة على صورة شبيهة بصورة الهاتف.",
            "en": f"On this clean image the cleaning changed almost nothing: opening removed "
                  f"{d.removed_px} px (red) and closing filled {d.filled_px} (green) of {d.ink_px} ink "
                  f"pixels. Next page: the same step on a phone-like image."}
    elif d.shifted:
        out[DIFF] = {
            "ar": f"Opening بنواة 2×2 أزاح الخط بكسل واحد تقريبًا: حذف {d.removed_px} بكسل من حافته "
                  f"(أحمر) وأضاف {d.shifted_px} بجانبها (أزرق)، من {d.ink_px} بكسل حبر. نقاط التشويش "
                  f"المعزولة التي حذفها: {d.speck_px}. Closing ملأ {d.filled_px} بكسل (أخضر) في الزوايا "
                  f"والفجوات الصغيرة. الألوان أوضح مع التكبير.",
            "en": f"The 2×2 opening moved the trace by about one pixel: it removed {d.removed_px} px from "
                  f"its edge (red) and added {d.shifted_px} next to it (blue), of {d.ink_px} ink pixels. "
                  f"Isolated noise specks it removed: {d.speck_px}. Closing filled {d.filled_px} px "
                  f"(green) in corners and small gaps. Zoom in to see the colours."}
    elif d.speck_px <= 0.05 * d.removed_px:
        out[DIFF] = {
            "ar": f"Opening حذف {d.removed_px} بكسل (أحمر) من {d.ink_px} بكسل حبر، وكلها تقريبًا من حافة "
                  f"الخط نفسه لا من تشويش: النقاط المعزولة {d.speck_px} بكسل فقط. Closing ملأ "
                  f"{d.filled_px} بكسل (أخضر) في الزوايا والفجوات الصغيرة. الألوان أوضح مع التكبير.",
            "en": f"Opening removed {d.removed_px} px (red) of {d.ink_px} ink pixels, almost all from the "
                  f"edge of the trace itself, not from noise: only {d.speck_px} px were isolated specks. "
                  f"Closing filled {d.filled_px} px (green) in corners and small gaps. Zoom in to see "
                  f"the colours."}
    else:
        out[DIFF] = {
            "ar": f"Opening حذف {d.removed_px} بكسل (أحمر) من {d.ink_px} بكسل حبر: {d.speck_px} منها نقاط "
                  f"تشويش معزولة و{d.removed_px - d.speck_px} من حافة الخط. Closing ملأ {d.filled_px} "
                  f"بكسل (أخضر) في الزوايا والفجوات الصغيرة. الألوان أوضح مع التكبير.",
            "en": f"Opening removed {d.removed_px} px (red) of {d.ink_px} ink pixels: {d.speck_px} isolated "
                  f"specks and {d.removed_px - d.speck_px} from the edge of the trace. Closing filled "
                  f"{d.filled_px} px (green) in corners and small gaps. Zoom in to see the colours."}
    if photo is not None:
        out[PHOTO_DIFF] = {
            "ar": f"نفس التنظيف على صورة شبيهة بصورة الهاتف (ضبابية + JPEG): opening حذف {photo.removed_px} "
                  f"بكسل ({photo.speck_px} منها نقاط معزولة)، وclosing ملأ {photo.filled_px} بكسل.",
            "en": f"The same cleaning on a phone-like image (blur + JPEG): opening removed "
                  f"{photo.removed_px} px ({photo.speck_px} isolated specks), closing filled "
                  f"{photo.filled_px} px."}
    return out


def stage_files(with_photo_diff: bool = False) -> list[str]:
    files = [f"{s}.webp" for s in STAGES]
    if with_photo_diff:
        files.insert(files.index(DIFF) + 1, PHOTO_DIFF)
    return files


def entry(c: Candidate, diff: MorphDiff, photo_diff: MorphDiff | None = None,
          sizes: dict[str, list[int]] | None = None) -> dict:
    """sizes: [width, height] of every image file, so the app can lay it out before decoding."""
    en, ar = reasons(c.label, c.on_original.heart_rate, c.on_original.rr_cv)
    return {
        "id": exercise_id(c.ecg_id),
        "ecg_id": c.ecg_id,
        "rhythm": c.label,
        "hr_true": round(c.on_original.heart_rate, 1),
        "hr_image": round(c.on_image.heart_rate, 1),
        "rr_cv": round(c.on_original.rr_cv, 2),
        "reason_en": en,
        "reason_ar": ar,
        "source": SOURCE,
        "strip": STRIP,
        "stages": stage_files(photo_diff is not None),
        "stage_captions": diff_captions(diff, photo_diff),
        "image_sizes": sizes or {},
        "morphology": {"ink_px": diff.ink_px, "removed_px": diff.removed_px,
                       "shifted_px": diff.shifted_px, "filled_px": diff.filled_px,
                       "speck_px": diff.speck_px},
        # medical content rule: a doctor reviews every exercise before it counts as final
        "needs_review": True,
    }


SCHEMA = {"id": str, "ecg_id": int, "rhythm": str, "hr_true": float, "hr_image": float,
          "rr_cv": float, "reason_en": str, "reason_ar": str, "source": str,
          "strip": str, "stages": list, "stage_captions": dict, "image_sizes": dict,
          "needs_review": bool}


def validate(exercises: list[dict]) -> None:
    """Raise ValueError if the list does not match what the app reads."""
    if not isinstance(exercises, list) or not exercises:
        raise ValueError("exercises must be a non-empty list")
    ids = set()
    for e in exercises:
        for key, typ in SCHEMA.items():
            if key not in e:
                raise ValueError(f"{e.get('id')}: missing {key}")
            ok = isinstance(e[key], typ) and not (typ is int and isinstance(e[key], bool))
            if typ is float:
                ok = isinstance(e[key], (int, float)) and not isinstance(e[key], bool)
            if not ok:
                raise ValueError(f"{e.get('id')}: {key} should be {typ.__name__}")
        if not ID_RE.match(e["id"]) or e["id"] in ids:
            raise ValueError(f"bad or repeated id {e['id']!r}")
        ids.add(e["id"])
        if e["rhythm"] not in RHYTHMS:
            raise ValueError(f"{e['id']}: rhythm {e['rhythm']!r}")
        if not (20 <= e["hr_true"] <= 250 and 20 <= e["hr_image"] <= 250):
            raise ValueError(f"{e['id']}: heart rate out of range")
        if not e["reason_en"].strip() or not e["reason_ar"].strip():
            raise ValueError(f"{e['id']}: empty reason")
        if e["stages"] not in (stage_files(False), stage_files(True)):
            raise ValueError(f"{e['id']}: stages {e['stages']}")
        for f in [DIFF] + ([PHOTO_DIFF] if PHOTO_DIFF in e["stages"] else []):
            cap = e["stage_captions"].get(f) or {}
            if not str(cap.get("ar", "")).strip() or not str(cap.get("en", "")).strip():
                raise ValueError(f"{e['id']}: no caption for {f}")


# ----------------------------------------------------------------------------- images
def _webp(img: Image.Image, path: pathlib.Path, lossless: bool = False) -> None:
    if lossless:
        img.save(path, "WEBP", lossless=True, quality=100, method=6)
    else:
        img.save(path, "WEBP", quality=WEBP_QUALITY, method=6)


def _figure(fig: plt.Figure, path: pathlib.Path) -> None:
    fig.savefig(path.with_suffix(".png"), dpi=110, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    png = path.with_suffix(".png")
    _webp(Image.open(png).convert("RGB"), path)
    png.unlink()


def write_assets(folder: pathlib.Path, strip_bgr: np.ndarray, dig: Digitized, truth: np.ndarray,
                 fs: float, qrs: QRS, on_image: Rhythm) -> tuple[list[str], MorphDiff]:
    """Write strip.webp and the five stage images into folder; return their names and the diff."""
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob("*.webp"):  # a stage renamed since the last export must not linger
        old.unlink()
    _webp(Image.fromarray(cv2.cvtColor(strip_bgr, cv2.COLOR_BGR2RGB)), folder / STRIP)
    _webp(Image.fromarray(dig.stages["grid_removed"]), folder / "grid_removed.webp")
    _webp(Image.fromarray(255 - dig.stages["binary"]), folder / "binary.webp", lossless=True)
    diff = morph_diff(dig.stages["binary"], dig.stages["mask"])
    _webp(Image.fromarray(diff.image), folder / DIFF, lossless=True)

    _, al = snr_db(truth, dig.signal)
    t_truth = np.arange(truth.size) / fs
    t_est = np.arange(dig.signal.size) / fs + al.shift / fs
    plt.rcParams.update({"font.size": 13})
    fig, ax = plt.subplots(figsize=(14, 3.2))
    ax.plot(t_truth, truth, color="#444", lw=2.0, label="original (PTB-XL)")
    ax.plot(t_est, dig.signal, color="#0d9488", lw=1.2, label="digitized from the image")
    ax.set_xlabel("s"); ax.set_ylabel("mV")
    ax.legend(loc="lower center", bbox_to_anchor=(0.5, 1.0), ncol=2, frameon=False, fontsize=12)
    ax.grid(alpha=0.3)
    _figure(fig, folder / "overlay.webp")

    fig, ax = plt.subplots(figsize=(14, 3.2))
    ax.plot(t_est, dig.signal, color="#0d9488", lw=1.2)
    p = qrs.peaks
    if p.size:
        ax.plot(t_est[p], dig.signal[p], "v", color="#dc2626", ms=10)
        top = float(np.nanmax(dig.signal))
        for a, b in zip(p[:-1], p[1:]):  # each RR interval, in seconds, between its two beats
            ax.text((t_est[a] + t_est[b]) / 2, top * 1.12, f"{(b - a) / fs:.2f}",
                    ha="center", fontsize=10, color="#334155")
        ax.set_ylim(top=top * 1.3 if top > 0 else None)
    ax.set_xlabel("s"); ax.set_ylabel("mV"); ax.grid(alpha=0.3)
    ax.set_title(f"{p.size} R peaks (red)  ·  {on_image.heart_rate:.0f} bpm = 60 / median RR"
                 f"  ·  RR CV {on_image.rr_cv:.2f}  ·  numbers = RR in seconds", fontsize=12)
    _figure(fig, folder / "peaks.webp")
    return [STRIP] + stage_files(), diff


# ----------------------------------------------------------------------------- run
def _strip(rec: dataset.Record, truth: np.ndarray, fs: float, images: pathlib.Path) -> np.ndarray:
    path = images / f"{rec.ecg_id:05d}_clean.png"
    if not path.exists():
        images.mkdir(parents=True, exist_ok=True)
        render.save_pair(truth, fs, images / f"{rec.ecg_id:05d}", seed=rec.ecg_id)
    return cv2.imread(str(path))


def folder_size(folder: pathlib.Path) -> int:
    return sum(f.stat().st_size for f in folder.rglob("*") if f.is_file())


def export(data_dir: pathlib.Path = DATA, images: pathlib.Path = IMAGES,
           out: pathlib.Path = OUT) -> list[dict]:
    fs = float(dataset.FS)
    records = dataset.select_records(data_dir / dataset.META_FILES[0], dataset.PER_CLASS)
    work = {}
    cands = []
    for rec in records:
        truth = dataset.load_lead(rec, data_dir)
        bgr = _strip(rec, truth, fs, images)
        dig = digitize(bgr, fs)
        q_img = detect(dig.signal, fs)
        c = Candidate(rec.ecg_id, rec.label, classify(detect(truth, fs).rr_s), classify(q_img.rr_s))
        cands.append(c)
        work[rec.ecg_id] = (bgr, dig, truth, q_img)
        reason = why_not(c)
        print(f"{rec.ecg_id:05d} {rec.label:5s} {'ok' if reason is None else 'skip: ' + reason}")

    chosen = select(cands)
    out.mkdir(parents=True, exist_ok=True)
    keep = {exercise_id(c.ecg_id) for c in chosen}
    for old in out.iterdir():  # only exercise folders this script wrote before
        if old.is_dir() and ID_RE.match(old.name) and old.name not in keep:
            shutil.rmtree(old)
    exercises = []
    for c in chosen:
        bgr, dig, truth, q_img = work[c.ecg_id]
        folder = out / exercise_id(c.ecg_id)
        _, diff = write_assets(folder, bgr, dig, truth, fs, q_img, c.on_image)
        photo_diff = None
        if diff.nearly_empty:  # show the same step where it does something
            photo = digitize(cv2.imread(str(images / f"{c.ecg_id:05d}_photo.jpg")), fs)
            photo_diff = morph_diff(photo.stages["binary"], photo.stages["mask"])
            _webp(Image.fromarray(photo_diff.image), folder / PHOTO_DIFF, lossless=True)
        sizes = {p.name: list(Image.open(p).size) for p in sorted(folder.glob("*.webp"))}
        exercises.append(entry(c, diff, photo_diff, sizes))
        print(f"{c.ecg_id:05d} morphology: ink {diff.ink_px}, opening removed {diff.removed_px} "
              f"({diff.speck_px} specks) and moved in {diff.shifted_px}, closing filled {diff.filled_px}")
    random.Random(ORDER_SEED).shuffle(exercises)
    validate(exercises)
    (out / "exercises.json").write_text(
        json.dumps(exercises, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    return exercises


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--data", type=pathlib.Path, default=DATA)
    ap.add_argument("--images", type=pathlib.Path, default=IMAGES)
    ap.add_argument("--out", type=pathlib.Path, default=OUT)
    a = ap.parse_args()
    exercises = export(a.data, a.images, a.out)
    print()
    for e in exercises:
        print(f"{e['id']}  {e['rhythm']:5s}  HR {e['hr_true']:5.1f} (image {e['hr_image']:5.1f})"
              f"  RR CV {e['rr_cv']:.2f}")
    print(f"\n{len(exercises)} exercises, {folder_size(a.out) / 1e6:.2f} MB in {a.out}")


if __name__ == "__main__":
    main()
