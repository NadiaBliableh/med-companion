import numpy as np

from ecg_trainer import rhythm


def test_sinus():
    r = rhythm.classify(np.full(10, 0.8))
    assert r.label == "NORM" and round(r.heart_rate) == 75 and r.rr_cv == 0


def test_bradycardia_and_tachycardia_limits():
    assert rhythm.classify(np.full(8, 1.05)).label == "SBRAD"  # 57 bpm
    assert rhythm.classify(np.full(8, 0.98)).label == "NORM"  # 61 bpm
    assert rhythm.classify(np.full(8, 0.62)).label == "NORM"  # 97 bpm
    assert rhythm.classify(np.full(8, 0.55)).label == "STACH"  # 109 bpm


def test_irregular_rr_is_af_whatever_the_rate():
    slow = np.array([1.0, 1.5, 0.8, 1.4, 1.1, 1.6, 0.9, 1.3])  # ~50 bpm, CV ~0.23
    fast = np.array([0.4, 0.6, 0.45, 0.7, 0.5, 0.65, 0.4, 0.6])  # ~115 bpm, CV ~0.2
    assert rhythm.classify(slow).label == "AFIB"
    assert rhythm.classify(fast).label == "AFIB"


def test_respiratory_variation_is_still_sinus():
    rr = 0.8 + 0.04 * np.sin(np.linspace(0, 4 * np.pi, 12))  # CV ~0.035
    r = rhythm.classify(rr)
    assert r.label == "NORM" and r.rr_cv < rhythm.AF_RR_CV


def test_too_few_beats_is_unknown():
    r = rhythm.classify(np.array([0.8, 0.8, 0.8]))
    assert r.label == "UNKNOWN" and np.isnan(r.heart_rate)


def test_reason_names_the_threshold():
    assert "0.15" in rhythm.classify(np.array([0.5, 1.0, 0.5, 1.0, 0.5])).reason
    assert "60" in rhythm.classify(np.full(6, 1.2)).reason
