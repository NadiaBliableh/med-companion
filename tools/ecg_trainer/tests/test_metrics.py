import numpy as np
import pytest

from conftest import synthetic_ecg
from ecg_trainer.metrics import align, snr_db


def test_identical_signals_have_infinite_snr():
    sig, _ = synthetic_ecg(0.8)
    snr, al = snr_db(sig, sig.copy())
    assert snr == float("inf") and al.shift == 0


def test_snr_formula_matches_definition():
    rng = np.random.default_rng(0)
    ref = rng.normal(0, 1, 1000)
    noise = rng.normal(0, 0.1, 1000)
    snr, _ = snr_db(ref, ref + noise)
    expected = 10 * np.log10(np.sum((ref - ref.mean()) ** 2) / np.sum((noise - noise.mean()) ** 2))
    assert snr == pytest.approx(expected, abs=0.05)
    assert 18 < snr < 22  # amplitude ratio 10 -> ~20 dB


def test_alignment_finds_the_shift_and_ignores_offset():
    sig, _ = synthetic_ecg(0.8)
    late = np.concatenate([np.zeros(7), sig])[: sig.size] + 0.3  # starts 7 samples late, +0.3 mV
    snr, al = snr_db(sig, late)
    assert al.shift == -7 or al.shift == 7
    assert snr > 25  # after aligning, only the edge samples differ
    assert abs(al.est.mean()) < 1e-9  # zero-meaned


def test_shift_is_bounded():
    sig, _ = synthetic_ecg(0.8)
    al = align(sig, sig, max_shift=5)
    assert abs(al.shift) <= 5
