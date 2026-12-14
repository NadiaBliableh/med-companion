"""Shared synthetic signals. No network, no PTB-XL files: every test runs offline."""
import sys
import pathlib

import numpy as np
import pytest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

FS = 100.0


def synthetic_ecg(rr_s, fs=FS, duration_s=10.0, r_mv=1.2, qrs_sigma_s=0.02, seed=0,
                  jitter_s=0.0):
    """A toy ECG: a Gaussian R wave, a small Q dip and a round T wave at every beat.

    `rr_s` is either a number (regular rhythm) or a sequence of RR intervals in seconds.
    Returns (signal in mV, true R-peak sample indices).
    """
    t = np.arange(int(duration_s * fs)) / fs
    rng = np.random.default_rng(seed)
    if np.isscalar(rr_s):
        beats = np.arange(0.4, duration_s - 0.3, rr_s)
    else:
        beats = 0.4 + np.concatenate([[0.0], np.cumsum(rr_s)])
        beats = beats[beats < duration_s - 0.3]
    beats = beats + rng.normal(0, jitter_s, beats.size) if jitter_s else beats
    sig = np.zeros_like(t)
    for b in beats:
        sig += r_mv * np.exp(-((t - b) / qrs_sigma_s) ** 2)
        sig += -0.15 * r_mv * np.exp(-((t - b + 0.04) / 0.012) ** 2)
        sig += 0.25 * np.exp(-((t - b - 0.28) / 0.07) ** 2)
    peaks = np.round(beats * fs).astype(int)
    return sig, peaks


@pytest.fixture
def regular_ecg():
    return synthetic_ecg(0.8)  # 75 bpm
