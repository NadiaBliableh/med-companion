"""HTML report: one page a record with every stage side by side, plus a summary page.

Plain HTML + CSS, no JavaScript, images as PNG next to the pages: opens from the file
system in any browser and can be zipped and sent.
"""
from __future__ import annotations

import html
import pathlib
from dataclasses import dataclass

import matplotlib
import numpy as np

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

from .digitize import Digitized  # noqa: E402
from .metrics import Alignment  # noqa: E402
from .pan_tompkins import QRS  # noqa: E402
from .rhythm import Rhythm  # noqa: E402

CSS = """
body{font-family:system-ui,Segoe UI,Arial,sans-serif;margin:0;background:#0b1620;color:#e6edf3}
header{padding:18px 28px;border-bottom:1px solid #22313f;display:flex;gap:18px;align-items:baseline}
h1{font-size:22px;margin:0}h2{font-size:17px;margin:26px 0 8px;color:#5eead4}
.muted{color:#9fb0c0}.wrap{padding:8px 28px 40px;max-width:1500px}
.stage{background:#121f2e;border:1px solid #22313f;border-radius:14px;padding:12px 14px;margin:12px 0}
.stage img{width:100%;display:block;border-radius:8px;background:#fff}
.row{display:grid;grid-template-columns:1fr 1fr;gap:12px}
table{border-collapse:collapse;width:100%;font-size:14px}th,td{padding:7px 10px;border-bottom:1px solid #22313f;text-align:left}
th{color:#9fb0c0;font-weight:600}td.num{font-variant-numeric:tabular-nums}
.ok{color:#34d399;font-weight:700}.bad{color:#ff8a80;font-weight:700}
.chip{display:inline-block;padding:2px 10px;border-radius:999px;border:1px solid #2dd4bf88;background:#2dd4bf22;font-size:13px}
a{color:#5eead4}.cm td,.cm th{text-align:center}.cm td.diag{background:#2dd4bf22}
"""


@dataclass
class RecordResult:
    ecg_id: int
    label: str  # PTB-XL truth
    variant: str  # clean | photo
    snr_db: float
    shift: int
    px_per_mm_true: float
    px_per_mm_found: float
    hr_truth: float  # from the original signal
    hr_est: float  # from the digitized signal
    rhythm_truth_signal: str  # rules applied to the original signal
    rhythm_est: str
    reason: str
    page: str  # relative html path


def _save(fig: plt.Figure, path: pathlib.Path) -> None:
    fig.savefig(path, dpi=110, bbox_inches="tight", facecolor="white")
    plt.close(fig)


def record_page(out_dir: pathlib.Path, ecg_id: int, label: str, variant: str,
                image_path: pathlib.Path, dig: Digitized, truth: np.ndarray, fs: float,
                align: Alignment, snr: float, qrs_est: QRS, qrs_truth: QRS,
                rhythm_est: Rhythm, rhythm_truth: Rhythm, px_per_mm_true: float = 8.0) -> str:
    """Write <ecg_id>_<variant>.html with its figures; return the relative page name."""
    stem = f"{ecg_id:05d}_{variant}"
    figs = out_dir / "fig"
    figs.mkdir(parents=True, exist_ok=True)
    import cv2
    cv2.imwrite(str(figs / f"{stem}_1_grid.png"), dig.stages["grid_removed"])
    cv2.imwrite(str(figs / f"{stem}_2_binary.png"), dig.stages["mask"])

    t_truth = np.arange(truth.size) / fs
    t_est = np.arange(dig.signal.size) / fs + align.shift / fs
    fig, ax = plt.subplots(figsize=(14, 3))
    ax.plot(t_truth, truth, color="#444", lw=1.6, label="original (PTB-XL)")
    ax.plot(t_est, dig.signal, color="#0d9488", lw=1.0, label="digitized from image")
    ax.set_xlabel("s"); ax.set_ylabel("mV"); ax.legend(loc="upper right", fontsize=8)
    ax.set_title(f"SNR {snr:.1f} dB  (shift {align.shift} samples)", fontsize=10)
    ax.grid(alpha=0.3)
    _save(fig, figs / f"{stem}_3_overlay.png")

    fig, ax = plt.subplots(figsize=(14, 3))
    ax.plot(t_est, dig.signal, color="#0d9488", lw=1.0)
    if qrs_est.peaks.size:
        ax.plot(t_est[qrs_est.peaks], dig.signal[qrs_est.peaks], "v", color="#dc2626", ms=8,
                label=f"R peaks ({qrs_est.peaks.size})")
        ax.legend(loc="upper right", fontsize=8)
    ax.set_xlabel("s"); ax.set_ylabel("mV"); ax.grid(alpha=0.3)
    ax.set_title(f"Pan-Tompkins on the digitized signal: {rhythm_est.heart_rate:.0f} bpm, "
                 f"RR CV {rhythm_est.rr_cv:.2f}", fontsize=10)
    _save(fig, figs / f"{stem}_4_peaks.png")

    ok = rhythm_est.label == label
    rows = [
        ("Rhythm (PTB-XL truth)", label, ""),
        ("Rhythm from the image", rhythm_est.label, "ok" if ok else "bad"),
        ("Rhythm, rules on the original signal", rhythm_truth.label, ""),
        ("Why", rhythm_est.reason, ""),
        ("Heart rate from the image", f"{rhythm_est.heart_rate:.1f} bpm", ""),
        ("Heart rate from the original signal", f"{rhythm_truth.heart_rate:.1f} bpm", ""),
        ("Difference", f"{rhythm_est.heart_rate - rhythm_truth.heart_rate:+.1f} bpm", ""),
        ("SNR after alignment", f"{snr:.1f} dB", ""),
        ("Grid pitch found / true", f"{dig.px_per_mm:.3f} / {px_per_mm_true:.3f} px per mm", ""),
        ("Otsu threshold", f"{dig.notes['otsu_threshold']:.0f} / 255", ""),
    ]
    table = "".join(f"<tr><th>{html.escape(k)}</th><td class='{c}'>{html.escape(v)}</td></tr>"
                    for k, v, c in rows)
    page = f"""<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">
<title>ECG {ecg_id} ({variant})</title><style>{CSS}</style></head><body>
<header><h1>Record {ecg_id} <span class="chip">{html.escape(label)}</span></h1>
<span class="muted">{variant} image · lead II · 10 s · 25 mm/s · 10 mm/mV</span>
<a href="index.html" style="margin-inline-start:auto">← summary</a></header>
<div class="wrap">
<h2>1. Input image</h2><div class="stage"><img src="{html.escape(image_path.name)}"></div>
<h2>2. Grid removed (HSV)  →  3. Black and white (Otsu + morphology)</h2>
<div class="row"><div class="stage"><img src="fig/{stem}_1_grid.png"></div>
<div class="stage"><img src="fig/{stem}_2_binary.png"></div></div>
<h2>4. Digitized signal over the original</h2><div class="stage"><img src="fig/{stem}_3_overlay.png"></div>
<h2>5. R peaks (Pan-Tompkins)</h2><div class="stage"><img src="fig/{stem}_4_peaks.png"></div>
<h2>6. Result against the truth</h2><div class="stage"><table>{table}</table></div>
</div></body></html>"""
    name = f"{stem}.html"
    (out_dir / name).write_text(page, encoding="utf-8")
    return name


def confusion(results: list[RecordResult], classes: tuple[str, ...]) -> np.ndarray:
    m = np.zeros((len(classes), len(classes) + 1), int)  # last column: UNKNOWN
    for r in results:
        i = classes.index(r.label)
        j = classes.index(r.rhythm_est) if r.rhythm_est in classes else len(classes)
        m[i, j] += 1
    return m


def summary_page(out_dir: pathlib.Path, results: list[RecordResult],
                 classes: tuple[str, ...]) -> dict:
    """index.html with the accuracy table; returns the headline numbers."""
    numbers = {}
    sections = []
    for variant in ("clean", "photo"):
        rs = [r for r in results if r.variant == variant]
        if not rs:
            continue
        snr = np.array([r.snr_db for r in rs])
        hr_diff = np.array([r.hr_est - r.hr_truth for r in rs])
        acc = float(np.mean([r.rhythm_est == r.label for r in rs]))
        cm = confusion(rs, classes)
        numbers[variant] = {
            "n": len(rs), "snr_median": float(np.median(snr)), "snr_min": float(snr.min()),
            "snr_mean": float(snr.mean()),
            "hr_mae": float(np.mean(np.abs(hr_diff))), "hr_max_abs": float(np.abs(hr_diff).max()),
            "rhythm_accuracy": acc, "confusion": cm.tolist(),
        }
        head = "".join(f"<th>{c}</th>" for c in classes) + "<th>UNKNOWN</th>"
        body = "".join(
            f"<tr><th>{classes[i]}</th>" + "".join(
                f"<td class='{'diag' if i == j else ''}'>{cm[i, j]}</td>" for j in range(cm.shape[1]))
            + "</tr>" for i in range(len(classes)))
        rows = "".join(
            f"<tr><td><a href='{r.page}'>{r.ecg_id}</a></td><td>{r.label}</td>"
            f"<td class='{'ok' if r.rhythm_est == r.label else 'bad'}'>{r.rhythm_est}</td>"
            f"<td class='num'>{r.snr_db:.1f}</td><td class='num'>{r.hr_truth:.0f}</td>"
            f"<td class='num'>{r.hr_est:.0f}</td><td class='num'>{r.hr_est - r.hr_truth:+.1f}</td>"
            f"<td class='num'>{r.px_per_mm_found:.3f}</td><td class='muted'>{html.escape(r.reason)}</td></tr>"
            for r in sorted(rs, key=lambda r: (classes.index(r.label), r.ecg_id)))
        sections.append(f"""
<h2>{variant} images · {len(rs)} records</h2>
<div class="row"><div class="stage"><table>
<tr><th>Rhythm accuracy</th><td class="num">{acc * 100:.0f}% ({sum(r.rhythm_est == r.label for r in rs)}/{len(rs)})</td></tr>
<tr><th>SNR median / mean / min</th><td class="num">{np.median(snr):.1f} / {snr.mean():.1f} / {snr.min():.1f} dB</td></tr>
<tr><th>Heart-rate error, mean abs / max abs</th><td class="num">{np.mean(np.abs(hr_diff)):.2f} / {np.abs(hr_diff).max():.1f} bpm</td></tr>
</table></div>
<div class="stage"><table class="cm"><tr><th>truth \\ predicted</th>{head}</tr>{body}</table></div></div>
<div class="stage"><table><tr><th>ecg_id</th><th>truth</th><th>predicted</th><th>SNR dB</th>
<th>HR orig</th><th>HR image</th><th>Δ bpm</th><th>px/mm found</th><th>reason</th></tr>{rows}</table></div>""")

    page = f"""<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">
<title>ECG Trainer – stage 1 report</title><style>{CSS}</style></head><body>
<header><h1>ECG Trainer · stage 1: image → signal → rate and rhythm</h1>
<span class="muted">PTB-XL sample, lead II, 100 Hz · 25 mm/s · 10 mm/mV · grid pitch measured from the image</span></header>
<div class="wrap">
<p class="muted">Truth = the PTB-XL statement. "HR orig" = Pan-Tompkins on the original signal; "HR image" = the same on the signal digitized from the picture.
SNR follows the PhysioNet Challenge 2024 scoring (after time alignment). Click an ecg_id for the stage-by-stage page.</p>
{''.join(sections)}
</div></body></html>"""
    (out_dir / "index.html").write_text(page, encoding="utf-8")
    return numbers
