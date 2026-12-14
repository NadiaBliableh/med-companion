"""Run everything.

  python -m ecg_trainer.pipeline            download, render, digitize, evaluate, report
  python -m ecg_trainer.pipeline --no-download   reuse what is in data/

Outputs under output/: images/ (strips + ground truth), report/ (HTML), results.json.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import time

import cv2
import numpy as np

from . import dataset, render
from .digitize import digitize
from .metrics import snr_db
from .pan_tompkins import detect
from .report import RecordResult, record_page, summary_page
from .rhythm import classify

HERE = pathlib.Path(__file__).resolve().parent.parent
DATA = HERE / "data" / "ptbxl"
OUT = HERE / "output"


def run(data_dir: pathlib.Path = DATA, out_dir: pathlib.Path = OUT, do_download: bool = True,
        per_class: int = dataset.PER_CLASS) -> dict:
    t0 = time.time()
    meta = dataset.download_metadata(data_dir) if do_download else data_dir / dataset.META_FILES[0]
    records = dataset.select_records(meta, per_class)
    if do_download:
        dataset.download(records, data_dir)
    images = out_dir / "images"
    report = out_dir / "report"
    images.mkdir(parents=True, exist_ok=True)
    report.mkdir(parents=True, exist_ok=True)

    results: list[RecordResult] = []
    for n, rec in enumerate(records):
        truth = dataset.load_lead(rec, data_dir)
        fs = float(dataset.FS)
        paths = render.save_pair(truth, fs, images / f"{rec.ecg_id:05d}", seed=rec.ecg_id)
        qrs_truth = detect(truth, fs)
        rhythm_truth = classify(qrs_truth.rr_s)
        for variant in ("clean", "photo"):
            img_path = paths[variant]
            bgr = cv2.imread(str(img_path))
            dig = digitize(bgr, fs)
            snr, al = snr_db(truth, dig.signal)
            qrs = detect(dig.signal, fs)
            rhythm = classify(qrs.rr_s)
            # the report page links the image by name: copy it next to the page
            link = report / img_path.name
            if not link.exists():
                link.write_bytes(img_path.read_bytes())
            page = record_page(report, rec.ecg_id, rec.label, variant, link, dig, truth, fs,
                               al, snr, qrs, qrs_truth, rhythm, rhythm_truth,
                               px_per_mm_true=render.DEFAULT_LAYOUT.px_per_mm)
            results.append(RecordResult(
                rec.ecg_id, rec.label, variant, snr, al.shift, render.DEFAULT_LAYOUT.px_per_mm,
                dig.px_per_mm, rhythm_truth.heart_rate, rhythm.heart_rate, rhythm_truth.label,
                rhythm.label, rhythm.reason, page))
        print(f"[{n + 1:2d}/{len(records)}] {rec.ecg_id:05d} {rec.label:5s} "
              f"SNR clean {results[-2].snr_db:5.1f} dB  photo {results[-1].snr_db:5.1f} dB  "
              f"HR {results[-1].hr_truth:5.1f} -> {results[-1].hr_est:5.1f}  "
              f"{results[-1].rhythm_est}", flush=True)

    numbers = summary_page(report, results, dataset.CLASSES)
    numbers["seconds"] = round(time.time() - t0, 1)
    numbers["records"] = [r.__dict__ for r in results]
    (out_dir / "results.json").write_text(json.dumps(numbers, indent=1), encoding="utf-8")
    return numbers


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--no-download", action="store_true", help="use the files already in data/")
    ap.add_argument("--per-class", type=int, default=dataset.PER_CLASS)
    a = ap.parse_args()
    numbers = run(do_download=not a.no_download, per_class=a.per_class)
    for variant in ("clean", "photo"):
        v = numbers[variant]
        print(f"\n{variant}: n={v['n']}  rhythm accuracy {v['rhythm_accuracy'] * 100:.0f}%  "
              f"SNR median {v['snr_median']:.1f} dB (min {v['snr_min']:.1f})  "
              f"HR MAE {v['hr_mae']:.2f} bpm (max {v['hr_max_abs']:.1f})")
    print(f"\nreport: {OUT / 'report' / 'index.html'}")


if __name__ == "__main__":
    main()
