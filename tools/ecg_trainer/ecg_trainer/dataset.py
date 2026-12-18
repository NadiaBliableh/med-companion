"""PTB-XL sample: pick a small, balanced set of records and download them.

PTB-XL (Wagner et al., 2020) is a public 12-lead ECG dataset on PhysioNet:
https://physionet.org/content/ptb-xl/1.0.3/  — 21,799 records, 10 s each, 100 Hz and 500 Hz.
Each record carries SCP-ECG statements in `scp_codes` ({code: likelihood}). We use four
rhythm-level classes and only lead II, which is the lead a single-lead rhythm strip shows.

Only what we need is downloaded: the two metadata CSVs (~6.6 MB) and the 100 Hz
header + data file of each chosen record (~24 KB a record). Files are fetched straight
from the versioned PhysioNet URL (pinned to 1.0.3, so the sample is reproducible); wfdb
is used to read them.
"""
from __future__ import annotations

import ast
import pathlib
import urllib.request
from dataclasses import dataclass

import numpy as np
import pandas as pd
import wfdb

PTBXL_URL = "https://physionet.org/files/ptb-xl/1.0.3/"
META_FILES = ("ptbxl_database.csv", "scp_statements.csv")
FS = 100  # Hz: the "_lr" records
LEAD = "II"
CLASSES = ("NORM", "AFIB", "SBRAD", "STACH")
# Team decision: 10 records a class. Enough to see per-class behaviour in a confusion
# matrix, small enough that the whole sample stays under 2 MB and renders in a minute.
PER_CLASS = 10


@dataclass(frozen=True)
class Record:
    ecg_id: int
    label: str  # one of CLASSES
    path: str  # relative path inside the PTB-XL tree, without extension
    age: float
    sex: int
    scp_codes: dict


def _codes(cell: str) -> dict:
    return ast.literal_eval(cell) if isinstance(cell, str) else {}


def _label(codes: dict) -> str | None:
    """The class of a record, or None when it does not belong cleanly to one class.

    Team decision: a record counts for a rhythm class only if exactly one of the three
    rhythm codes (AFIB, SBRAD, STACH) is present; NORM needs the NORM statement at full
    likelihood plus sinus rhythm (SR). Mixed records would make the ground truth arguable.
    """
    rhythm = [c for c in ("AFIB", "SBRAD", "STACH") if c in codes]
    if len(rhythm) == 1:
        return rhythm[0]
    if not rhythm and codes.get("NORM", 0) >= 100 and "SR" in codes:
        return "NORM"
    return None


def _clean(row: pd.Series) -> bool:
    """Team decision: skip records PTB-XL flags for drift, noise or electrode problems,
    so the ground-truth signal itself is trustworthy and errors come from our pipeline."""
    for col in ("baseline_drift", "static_noise", "burst_noise", "electrodes_problems"):
        v = row[col]
        if isinstance(v, str) and v.strip():
            return False
        if isinstance(v, float) and not np.isnan(v):
            return False
    return True


def select_records(meta_csv: pathlib.Path, per_class: int = PER_CLASS) -> list[Record]:
    """Deterministic choice: the lowest ecg_ids of each class that pass the filters."""
    df = pd.read_csv(meta_csv, index_col="ecg_id")
    chosen: list[Record] = []
    for label in CLASSES:
        n = 0
        for ecg_id, row in df.sort_index().iterrows():
            codes = _codes(row["scp_codes"])
            if _label(codes) != label or not _clean(row):
                continue
            chosen.append(Record(int(ecg_id), label, row["filename_lr"],
                                 float(row["age"]), int(row["sex"]), codes))
            n += 1
            if n == per_class:
                break
    return chosen


def fetch(rel_path: str, data_dir: pathlib.Path) -> pathlib.Path:
    """Download one file of the PTB-XL tree if it is not on disk yet."""
    target = data_dir / rel_path
    if not target.exists():
        target.parent.mkdir(parents=True, exist_ok=True)
        tmp = target.with_suffix(target.suffix + ".part")
        urllib.request.urlretrieve(PTBXL_URL + rel_path, tmp)
        tmp.replace(target)
    return target


def download_metadata(data_dir: pathlib.Path) -> pathlib.Path:
    """The two CSVs; returns the path of ptbxl_database.csv."""
    for name in META_FILES:
        fetch(name, data_dir)
    return data_dir / META_FILES[0]


def download(records: list[Record], data_dir: pathlib.Path) -> None:
    """Fetch the 100 Hz header and data files that are not on disk yet."""
    for r in records:
        for ext in (".hea", ".dat"):
            fetch(f"{r.path}{ext}", data_dir)


def load_lead(record: Record, data_dir: pathlib.Path, lead: str = LEAD) -> np.ndarray:
    """Lead II of a record in millivolts at 100 Hz (1000 samples)."""
    rec = wfdb.rdrecord(str(data_dir / record.path), channel_names=[lead])
    assert rec.fs == FS, rec.fs
    return np.asarray(rec.p_signal[:, 0], dtype=float)
