import cv2
import numpy as np

from conftest import FS, synthetic_ecg
from ecg_trainer import render, report
from ecg_trainer.digitize import digitize
from ecg_trainer.metrics import snr_db
from ecg_trainer.pan_tompkins import detect
from ecg_trainer.rhythm import classify


def test_record_and_summary_pages(tmp_path):
    sig, _ = synthetic_ecg(0.8)
    img = render.render(sig, FS)
    img_path = tmp_path / "00042_clean.png"
    img.save(img_path)
    bgr = cv2.imread(str(img_path))
    dig = digitize(bgr, FS)
    snr, al = snr_db(sig, dig.signal)
    q_est, q_truth = detect(dig.signal, FS), detect(sig, FS)
    r_est, r_truth = classify(q_est.rr_s), classify(q_truth.rr_s)

    page = report.record_page(tmp_path, 42, "NORM", "clean", img_path, dig, sig, FS, al, snr,
                              q_est, q_truth, r_est, r_truth)
    html = (tmp_path / page).read_text(encoding="utf-8")
    assert "Record 42" in html and "Pan-Tompkins" in html and "NORM" in html
    for n in ("1_grid", "2_binary", "3_overlay", "4_peaks"):
        assert (tmp_path / "fig" / f"00042_clean_{n}.png").exists()

    results = [
        report.RecordResult(42, "NORM", "clean", snr, al.shift, 8.0, dig.px_per_mm,
                            r_truth.heart_rate, r_est.heart_rate, r_truth.label, r_est.label,
                            r_est.reason, page),
        report.RecordResult(43, "AFIB", "clean", 10.0, 0, 8.0, 8.0, 90, 92, "AFIB", "STACH",
                            "x", page),
    ]
    numbers = report.summary_page(tmp_path, results, ("NORM", "AFIB", "SBRAD", "STACH"))
    index = (tmp_path / "index.html").read_text(encoding="utf-8")
    assert "Rhythm accuracy" in index and page in index
    assert numbers["clean"]["n"] == 2
    assert numbers["clean"]["rhythm_accuracy"] == 0.5
    cm = np.array(numbers["clean"]["confusion"])
    assert cm[0, 0] == 1 and cm[1, 3] == 1  # NORM right; AFIB predicted as STACH
