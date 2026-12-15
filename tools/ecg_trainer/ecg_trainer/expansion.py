"""ECG Trainer expansion study: PTB-XL coverage of the exam diagnoses + a 12-lead gallery.

Research and prototype only: nothing here feeds the app or the phase-1/phase-2 pipeline.

    python -m ecg_trainer.expansion            # coverage table + gallery in output/expansion/

What it does:
1. Counts, for every target diagnosis, the PTB-XL records carrying its SCP code(s), how many
   have a high likelihood (>= 80; PTB-XL gives no likelihood for rhythm statements, stored
   as 0, so for those the count is "n/a"), how many were validated by a human
   (`validated_by_human`) and by a named cardiologist (`validated_by` not empty), and how many
   are "strong": high likelihood (or rhythm statement) + human-validated + no noise flags.
2. Diagnoses with no SCP code of their own (hyperkalaemia, hypokalaemia, VT, MAT) are searched
   for in the free-text report (German/English); matches are counted, never treated as labels.
3. Picks 2 examples per diagnosis and renders them as 12-lead pages from the 500 Hz files.
   Automatic picks: strong records with the fewest other findings (then lowest ecg_id).
   Hand picks (AV blocks, inferior STEMI, report-only items) are records whose report text
   was read and says the diagnosis in words; the reason is kept next to the id.
4. Writes index.html (gallery for the doctor) and coverage.md / coverage.csv.
"""
from __future__ import annotations

import argparse
import ast
import html
import json
import pathlib
import re
from dataclasses import dataclass, field

import numpy as np
import pandas as pd
import wfdb

from . import dataset
from .render12 import render12, signals_from_record

ROOT = pathlib.Path(__file__).resolve().parents[1]
DATA = ROOT / "data" / "ptbxl"
OUT = ROOT / "output" / "expansion"
HIGH_LK = 80.0
RHYTHM_CODES = {"SR", "AFIB", "STACH", "SARRH", "SBRAD", "PACE", "SVARR", "BIGU", "AFLT",
                "SVTAC", "PSVT", "TRIGU"}
NOISE_COLS = ("baseline_drift", "static_noise", "burst_noise", "electrodes_problems")


@dataclass(frozen=True)
class Target:
    key: str
    name: str
    codes: tuple[str, ...]  # SCP codes; empty = no code of its own in PTB-XL
    lecture: str  # in the An-Najah lecture practice list: "yes", "approach", "no"
    asked: bool  # named in the OSCE room list we were given
    report_regex: str = ""  # for diagnoses without a code: what the report text may say
    not_a_diagnosis: str = ""  # report phrases that mention it without diagnosing it
    picks: tuple[tuple[int, str], ...] = ()  # hand-picked (ecg_id, why)
    note: str = ""
    extra_codes: tuple[str, ...] = field(default=())  # shown in the table, not used for picks


TARGETS: tuple[Target, ...] = (
    Target("afib", "Atrial fibrillation", ("AFIB",), "yes", True),
    Target("aflt", "Atrial flutter", ("AFLT",), "yes", False),
    Target("stach", "Sinus tachycardia", ("STACH",), "yes", False),
    Target("sbrad", "Sinus bradycardia", ("SBRAD",), "no", True),
    Target("1avb", "1st-degree AV block", ("1AVB",), "yes", False, extra_codes=("LPR",)),
    Target("2avb", "2nd-degree AV block (Mobitz I / II)", ("2AVB",), "yes", True,
           picks=((1222, "report: 'second degree av block of wenckebach type' (Mobitz I)"),
                  (14009, "report: 'av-block 2. grades typ i' (Mobitz I)")),
           note="One code for all 2nd-degree blocks. Of the 14 records the reports say: "
                "Wenckebach / type I in 2, 2:1 or 4:1 conduction of atrial flutter or atrial "
                "tachycardia in 4, 3:1 block in 1, and something else (1st-degree block, sinus "
                "bradycardia, AF, SVT) in 7. No report says Mobitz II."),
    Target("3avb", "Complete (3rd-degree) heart block", ("3AVB",), "approach", True,
           picks=((959, "report: 'complete heart block, ventricular escape rate of 40/min'"),
                  (8911, "report: 'complete av dissociation [complete heart block], atrial "
                         "82/min, ventricular 38/min'")),
           note="Of the 16 records, the report clearly describes complete block / AV "
                "dissociation in 5-6 (959, 8911, 16271, 4838, 4827, probably 2047); others say "
                "Wenckebach, Mobitz 3:1, junctional or idioventricular rhythm, or AF."),
    Target("istemi", "Inferior STEMI with reciprocal change", ("IMI", "ILMI", "IPLMI", "IPMI",
                                                               "INJIN", "INJIL"), "yes", True,
           picks=((12899, "report: 'ST elevated in II, III, aVF; depressed in I, aVL, probably "
                          "reciprocal; early inferior MI'"),
                  (8075, "report: 'ST elevated in II, III, aVF; depressed in I, aVL; early "
                         "inferior MI'")),
           note="Most inferior-MI labels are old infarcts (Q waves). Acute stage "
                "(infarction_stadium I / I-II) and 'ST elevation' in the report: 12 records."),
    Target("wpw", "WPW", ("WPW",), "approach", True),
    Target("lbbb", "Left bundle branch block", ("CLBBB",), "approach", False),
    Target("rbbb", "Right bundle branch block", ("CRBBB",), "approach", False),
    Target("lvh", "Left ventricular hypertrophy", ("LVH",), "no", False, extra_codes=("VCLVH",)),
    Target("hyperk", "Hyperkalaemia", (), "yes", True,
           report_regex=r"hyperkal|hyperkali",
           picks=((16718, "report: 'T tented in V2-V4 ... hyperkalaemia borderline' (no label)"),
                  (10860, "report: '... possibly hyperkalaemia' (no label)")),
           note="No SCP code. EL ('electrolytic disturbance or drug', 96 records) is mostly "
                "'prolonged QT, drug or electrolyte'. Only 3 reports mention hyperkalaemia, all "
                "as borderline / possible; none has a potassium value."),
    Target("hypok", "Hypokalaemia", (), "yes", False,
           report_regex=r"hypokal|hypokali", not_a_diagnosis=r"exclude|ausschlie",
           picks=((4676, "report: 'u waves are noted in some leads, suggest exclude "
                         "hypokalaemia' (no label)"),),
           note="No SCP code and no report that diagnoses it: every mention is 'suggest exclude "
                "hypokalaemia'. 19 reports mention U waves, mostly in otherwise normal ECGs."),
    Target("mat", "Multifocal atrial tachycardia", (), "yes", False,
           report_regex=r"chaotic atrial|multifocal atrial|multifokale vorhof",
           picks=((1228, "report: 'possible chaotic atrial rhythm' (no label)"),),
           note="No SCP code. 4 reports say 'possible chaotic atrial rhythm'."),
    Target("vt", "Ventricular tachycardia (mono / polymorphic)", (), "yes", False,
           report_regex=r"(?<!supra)ventricular tachycardia|kammertachykardie"
                        r"|(?<!supra)ventrikul.re tachykardie",
           picks=((7304, "report: 'ventrikuläre tachykardie' (labelled CLBBB, not VT)"),),
           note="No SCP code. 2 reports say VT (one unconfirmed); no polymorphic VT / torsades. "
                "PTB-XL is resting ECGs, so sustained VT is essentially absent."),
)


def load_meta(data_dir: pathlib.Path = DATA) -> pd.DataFrame:
    dataset.download_metadata(data_dir)  # no-op when the CSVs are on disk
    df = pd.read_csv(data_dir / "ptbxl_database.csv", index_col="ecg_id")
    df["codes"] = df["scp_codes"].apply(ast.literal_eval)
    df["clean"] = ~df[list(NOISE_COLS)].notna().any(axis=1)
    df["paced"] = df["pacemaker"].notna()
    return df


def is_high(code: str, lk: float) -> bool:
    """PTB-XL stores 0 for statements without a likelihood (rhythm and form statements)."""
    return lk >= HIGH_LK or (code in RHYTHM_CODES and lk == 0)


def coverage_row(df: pd.DataFrame, t: Target) -> dict:
    row = {"key": t.key, "diagnosis": t.name, "lecture": t.lecture, "asked": t.asked,
           "codes": "+".join(t.codes) if t.codes else "none"}
    if not t.codes:
        text = df["report"].fillna("").str.lower()
        hits = text.str.contains(t.report_regex, regex=True)
        mentions = str(int(hits.sum()))
        if t.not_a_diagnosis:
            only = hits & text.str.contains(t.not_a_diagnosis, regex=True)
            mentions = f"{int((hits & ~only).sum())} (+{int(only.sum())} 'suggest exclude')"
        row.update(n=0, high="-", human="-", cardiologist="-", strong=0,
                   report_mentions=mentions)
        return row
    has = df["codes"].apply(lambda c: any(k in c for k in t.codes))
    high = df["codes"].apply(lambda c: any(k in c and is_high(k, c[k]) for k in t.codes))
    m = df[has]
    strong = has & high & df["validated_by_human"] & df["clean"] & ~df["paced"]
    rhythm_only = all(k in RHYTHM_CODES for k in t.codes)
    row.update(n=int(has.sum()),
               high="n/a" if rhythm_only else int(high.sum()),
               human=int(m["validated_by_human"].sum()),
               cardiologist=int(m["validated_by"].notna().sum()),
               strong=int(strong.sum()), report_mentions="-")
    return row


def coverage(df: pd.DataFrame) -> pd.DataFrame:
    return pd.DataFrame([coverage_row(df, t) for t in TARGETS])


def auto_picks(df: pd.DataFrame, t: Target, n: int = 2) -> list[tuple[int, str]]:
    """Strong records whose other findings are fewest (a cleaner teaching example)."""
    def others(c: dict) -> int:
        return sum(1 for k in c if k not in t.codes and k not in ("SR", "NORM"))
    ok = df[df["codes"].apply(lambda c: any(k in c and is_high(k, c[k]) for k in t.codes))
            & df["validated_by_human"] & df["clean"] & ~df["paced"]]
    ranked = sorted(ok.index, key=lambda i: (others(ok.at[i, "codes"]), i))
    return [(int(i), "auto: strong label, fewest other findings") for i in ranked[:n]]


def picks(df: pd.DataFrame, t: Target) -> list[tuple[int, str]]:
    return list(t.picks) if t.picks else auto_picks(df, t)


def load_12lead(df: pd.DataFrame, ecg_id: int, data_dir: pathlib.Path = DATA):
    rel = df.at[ecg_id, "filename_hr"]
    for ext in (".hea", ".dat"):
        dataset.fetch(f"{rel}{ext}", data_dir)
    rec = wfdb.rdrecord(str(data_dir / rel))
    return signals_from_record(rec.p_signal, rec.sig_name), float(rec.fs)


def fmt_codes(codes: dict) -> str:
    return ", ".join(f"{k} {int(v)}" if v else f"{k} (no likelihood)" for k, v in codes.items())


def _table_md(cov: pd.DataFrame) -> str:
    cols = ["diagnosis", "lecture", "asked", "codes", "n", "high", "human", "cardiologist",
            "strong", "report_mentions"]
    lines = ["| " + " | ".join(cols) + " |", "|" + "---|" * len(cols)]
    for _, r in cov.iterrows():
        lines.append("| " + " | ".join(str(r[c]) for c in cols) + " |")
    return "\n".join(lines)


def write_gallery(df: pd.DataFrame, cov: pd.DataFrame, out: pathlib.Path) -> pathlib.Path:
    parts = [
        "<!doctype html><html lang='en'><head><meta charset='utf-8'>",
        "<title>ECG Trainer expansion: PTB-XL 12-lead examples</title><style>",
        "body{font-family:Segoe UI,Arial,sans-serif;margin:24px;max-width:1500px;color:#111}",
        "img{width:100%;border:1px solid #ccc}table{border-collapse:collapse;font-size:14px}",
        "td,th{border:1px solid #ccc;padding:4px 8px}figure{margin:0 0 28px}",
        ".warn{background:#fff4e5;border-left:4px solid #e67e22;padding:8px 12px}",
        ".rep{font-family:Consolas,monospace;font-size:13px;background:#f6f6f6;padding:6px}",
        "</style></head><body>",
        "<h1>ECG Trainer expansion: PTB-XL 12-lead examples</h1>",
        "<p>Source: PTB-XL v1.0.3 (Wagner et al., Sci Data 2020, CC BY 4.0), 500 Hz files. Paper "
        "25 mm/s, 10 mm/mV, calibration pulse 1 mV at the start of each row. Columns show "
        "consecutive 2.5 s windows (I-III 0-2.5 s, aVR-aVF 2.5-5 s, V1-V3 5-7.5 s, V4-V6 "
        "7.5-10 s); bottom row: lead II for 10 s. Only a constant offset was removed per lead, "
        "no filtering. Report texts are PTB-XL's original (German or English; some umlauts were "
        "lost in the dataset itself).</p>",
        "<p><b>Research prototype for review. Labels are PTB-XL's, not ours; every example "
        "needs the doctor's confirmation before any use in teaching.</b></p>",
        "<h2>Coverage</h2><table><tr>" + "".join(
            f"<th>{h}</th>" for h in ("Diagnosis", "In lecture", "OSCE list", "SCP code(s)",
                                      "Records", "Likelihood ≥ 80", "Human-validated",
                                      "Named cardiologist", "Strong", "Report mentions"))
        + "</tr>",
    ]
    for _, r in cov.iterrows():
        parts.append("<tr>" + "".join(f"<td>{html.escape(str(r[c]))}</td>" for c in (
            "diagnosis", "lecture", "asked", "codes", "n", "high", "human", "cardiologist",
            "strong", "report_mentions")) + "</tr>")
    parts.append("</table><p>Strong = likelihood ≥ 80 (or a rhythm statement, which has no "
                 "likelihood) + validated by a human + no noise/drift/electrode flag + no "
                 "pacemaker.</p>")
    for t in TARGETS:
        parts.append(f"<h2 id='{t.key}'>{html.escape(t.name)}</h2>")
        if not t.codes:
            parts.append("<p class='warn'>Not available as a PTB-XL label. The image(s) below are "
                         "records whose free-text report mentions it; they are shown only so the "
                         "doctor can judge whether any is usable.</p>")
        if t.note:
            parts.append(f"<p>{html.escape(t.note)}</p>")
        for ecg_id, why in picks(df, t):
            row = df.loc[ecg_id]
            img = out / t.key / f"ptbxl-{ecg_id:05d}.png"
            rel = img.relative_to(out).as_posix()
            parts.append(
                f"<figure><img src='{rel}' alt='PTB-XL {ecg_id}'><figcaption>"
                f"<b>PTB-XL record {ecg_id}</b> · age {row['age']:.0f}, "
                f"{'female' if row['sex'] == 1 else 'male'} · fold {row['strat_fold']} · "
                f"validated by human: {bool(row['validated_by_human'])} · "
                f"why chosen: {html.escape(why)}<br>"
                f"SCP: {html.escape(fmt_codes(row['codes']))}<br>"
                f"<div class='rep'>{html.escape(str(row['report']))}</div>"
                "</figcaption></figure>")
    parts.append("</body></html>")
    path = out / "index.html"
    path.write_text("\n".join(parts), encoding="utf-8")
    return path


def run(out: pathlib.Path = OUT, data_dir: pathlib.Path = DATA) -> dict:
    df = load_meta(data_dir)
    out.mkdir(parents=True, exist_ok=True)
    cov = coverage(df)
    cov.to_csv(out / "coverage.csv", index=False)
    (out / "coverage.md").write_text(_table_md(cov) + "\n", encoding="utf-8")
    rendered = {}
    for t in TARGETS:
        (out / t.key).mkdir(exist_ok=True)
        for old in (out / t.key).glob("*.png"):
            old.unlink()
        for ecg_id, _ in picks(df, t):
            sig, fs = load_12lead(df, ecg_id, data_dir)
            footer = (f"PTB-XL {ecg_id} · {fs:.0f} Hz · 25 mm/s · 10 mm/mV · "
                      f"{fmt_codes(df.at[ecg_id, 'codes'])}")
            render12(sig, fs, footer=footer).save(out / t.key / f"ptbxl-{ecg_id:05d}.png",
                                                  optimize=True)
            rendered.setdefault(t.key, []).append(ecg_id)
    gallery = write_gallery(df, cov, out)
    summary = {"gallery": str(gallery), "rendered": rendered}
    (out / "summary.json").write_text(json.dumps(summary, indent=1), encoding="utf-8")
    return summary


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=pathlib.Path, default=OUT)
    args = ap.parse_args()
    s = run(args.out)
    print(_table_md(coverage(load_meta())))
    print(json.dumps(s, indent=1))


if __name__ == "__main__":
    main()
