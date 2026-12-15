# ECG Trainer: expansion plan (study, 14 Dec 2026)

Research and prototype only. Nothing in `mobile/` or in the phase-1/phase-2 pipeline changed.
All medical thresholds below are **`needs_review: true`** until the supervising doctor confirms them.

- Code: `tools/ecg_trainer/ecg_trainer/render12.py` (12-lead page), `tools/ecg_trainer/ecg_trainer/expansion.py`
  (coverage + gallery), tests in `tools/ecg_trainer/tests/test_render12.py`.
- **Gallery for the doctor:** `tools/ecg_trainer/output/expansion/index.html` (git-ignored; 25 pages, ~13 MB).
  Regenerate: `cd tools/ecg_trainer && .venv/Scripts/python -m ecg_trainer.expansion`
  (downloads ~3.6 MB of PTB-XL 500 Hz files into `data/`, also ignored).

## 1. What An-Najah teaches (Dr. Alaa Shamlawi's ECG lecture) and how it shapes the plan

Systematic approach: name/date → calibration and speed (25 mm/s, 10 mm box) → **rhythm before rate** → axis
(12-lead: I + III/aVF) → P → PR (normal 3–5 small squares; < 3 WPW; > 5 heart block) → PR segment → QRS
(< 3 small squares; BBB in V1/V6) → ST → T → QT → U. Sinus = P present, P positive, every P followed by QRS,
every QRS preceded by P.

Practice ECGs in the lecture: sinus tachycardia, hypokalaemia, AF, atrial flutter, MAT, 1st-degree block,
Mobitz I/II, hyperkalaemia, inferior STEMI with reciprocal changes, monomorphic/polymorphic VT.

The 12-lead prototype draws the 1 mV calibration box at the start of every row, so the first step of the
local approach can be practised on our pages.

## 2. PTB-XL coverage

PTB-XL v1.0.3, 21,799 records. Columns:
- **Records:** records carrying the code.
- **Lik ≥ 80:** records with likelihood ≥ 80. PTB-XL gives no likelihood for rhythm statements (stored as 0),
  so this is "n/a" for them.
- **Human:** `validated_by_human` is true.
- **Cardiologist:** `validated_by` is set.
- **Strong:** likelihood ≥ 80 (or a rhythm statement), human-validated, no drift/noise/electrode flag and no pacemaker.
- **Lecture:** yes = in the lecture's practice list; approach = only in the systematic approach (PR < 3 / > 5,
  BBB in V1/V6).

| Diagnosis | Lecture | OSCE list | SCP code(s) | Records | Lik ≥ 80 | Human | Cardiologist | Strong |
|---|---|---|---|---|---|---|---|---|
| Atrial fibrillation | yes | yes | AFIB | 1514 | n/a | 994 | 869 | 789 |
| Atrial flutter | yes | – | AFLT | 73 | n/a | 54 | 48 | 40 |
| Sinus tachycardia | yes | – | STACH | 826 | n/a | 685 | 634 | 526 |
| Sinus bradycardia | – | yes | SBRAD | 637 | n/a | 506 | 434 | 421 |
| 1st-degree AV block | yes | – | 1AVB (+LPR 340) | 793 | 779 | 562 | 494 | 429 |
| 2nd-degree AV block | yes (Mobitz I/II) | yes | 2AVB | 14 | 14 | 11 | 10 | 8 |
| ↳ by report text | | | | Mobitz I: **2**, Mobitz II: **0**, 2:1/4:1 in flutter or atrial tachycardia: 4, 3:1: 1, other: 7 | | | | |
| Complete heart block | approach | yes | 3AVB | 16 | 15 | 14 | 12 | 10 |
| ↳ by report text | | | | complete block / AV dissociation in **5–6** (959, 8911, 16271, 4838, 4827, probably 2047) | | | | |
| MI, inferior (any stage) | yes (inferior STEMI) | yes | IMI, ILMI, IPLMI, IPMI, INJIN, INJIL | 3271 | 1597 | 1932 | 1610 | 668 |
| ↳ acute + ST elevation | | | | **12** (stage I/I-II and "ST elevation" in the report); 4 say "reciprocal" | | | | |
| WPW | approach | yes | WPW | 79 | 70 | 29 | 19 | 23 |
| LBBB | approach | – | CLBBB | 536 | 536 | 292 | 265 | 243 |
| RBBB | approach | – | CRBBB | 541 | 537 | 375 | 334 | 302 |
| LVH | – | – | LVH (+VCLVH 875) | 2132 | 1172 | 1441 | 1240 | 626 |
| Hyperkalaemia | yes | yes | **none** | 0 | – | – | – | 0 |
| Hypokalaemia | yes | – | **none** | 0 | – | – | – | 0 |
| MAT | yes | – | **none** | 0 | – | – | – | 0 |
| VT (mono/poly) | yes | – | **none** | 0 | – | – | – | 0 |

**Not available from PTB-XL (honest list):**
- **Hyperkalaemia:** no code. EL ("electrolytic disturbance or drug", 96 records) is mostly "prolonged QT,
  drug or electrolyte". Only 3 reports say "possible/borderline hyperkalaemia", and none has a potassium value.
- **Hypokalaemia:** no code. All 98 mentions say "suggest exclude hypokalaemia", none is a diagnosis.
  19 reports mention U waves, mostly in normal ECGs.
- **Mobitz II:** not one record.
- **MAT:** 4 reports say "possible chaotic atrial rhythm".
- **VT:** 3 reports say VT (one unconfirmed, one "probably SVT with LBBB"). There is no polymorphic VT,
  because PTB-XL is resting ECGs.

These need another source (see the questions in section 6). The gallery shows the few report-text records
only so the doctor can judge them; they are not labels.

## 3. Gallery (2 examples per available diagnosis)

`tools/ecg_trainer/output/expansion/index.html`

**Layout of each page:** 12 leads in a 3×4 grid at 2.5 s per lead, plus a 10 s lead II rhythm strip. Paper
is 25 mm/s and 10 mm/mV at 8 px/mm, the same paper as `render.py`, drawn from the 500 Hz files.

**What each image shows under it:** record id, SCP codes with likelihood, PTB-XL's original report text,
and why it was chosen.

**How examples were chosen:**
- **Automatic:** strong records with the fewest other findings.
- **Hand-picked, because the code alone is unreliable:**
  - 2AVB: 1222 and 14009, both Wenckebach.
  - 3AVB: 959 and 8911, complete block in words.
  - Inferior STEMI: 12899 and 8075, ST elevation in II, III, aVF with depression in I and aVL.
- **Report-text items, for the doctor to judge (not labels):**
  - hyperkalaemia: 16718, 10860;
  - hypokalaemia: 4676;
  - MAT: 1228;
  - VT: 7304.

**Checked by eye:** 12899, 8911, 2145 (WPW) and 449 (flutter) show the expected features. Every page still
needs the doctor.

## 4. Feasibility per diagnosis (deterministic rules, no ML)

Two levels:
- **A. System reading.** Rules on the signal, validated against PTB-XL labels, like phase 1.
- **B. Label only.** The student's answer is scored against a doctor-confirmed label. The explanation text
  is written by the doctor, and the app shows no "how the system read it" stage.

Scoring stays deterministic in both levels.

| Diagnosis | Rule (thresholds `needs_review`) | Level | Notes |
|---|---|---|---|
| AF, sinus brady/tachy | RR CV > 0.15, 60/100 bpm (phase 1) | A | done |
| Atrial flutter | Atrial (F-wave) rate 250–350/min in II/III/aVF; often regular ventricular rate ≈ 150 (2:1) | A-partial | Our RR rules call 2:1 flutter "sinus tachycardia". The F-wave rate needs a QRS-cancelled spectrum of lead II. Rhythm-strip only, so it fits the current app. |
| 1st-degree AV block | PR > 200 ms (> 5 small squares) in every beat | A | Needs P-onset/QRS-onset delineation (lead II). Check against PTB-XL+ PR measurements. Students can measure PR with the new calipers. |
| WPW | PR < 120 ms (< 3 small squares) + QRS ≥ 110–120 ms + delta wave | A-partial | PR and QRS are measurable; the delta wave needs a slope heuristic, so explain it in text. |
| LBBB / RBBB | QRS ≥ 120 ms + V1 terminal polarity (RBBB rsR′ positive; LBBB QS/rS) + V6/I broad R (LBBB) | A | Needs 12-lead. Rules from AHA/ACC/HRS 2009 (Surawicz). Plenty of data. |
| LVH | Sokolow-Lyon SV1 + RV5/6 ≥ 35 mm; Cornell RaVL + SV3 > 28 mm (men) / > 20 mm (women) | A | Amplitude only, easiest. Sex is in the metadata. Voltage ≠ diagnosis, so the doctor decides the wording. |
| Inferior STEMI + reciprocal | ST at J+60 ms ≥ 1 mm in ≥ 2 of II, III, aVF + ST depression in I/aVL (4th Universal Definition of MI 2018; ESC 2023) | A-partial | J-point detection needed; 12 candidates, doctor picks. |
| Complete heart block | P–P regular, R–R regular, PR varies with no fixed relation, atrial rate > ventricular rate | B (A later) | Needs P detection even when buried in QRS/T. Only 5–6 records. |
| Mobitz I / II | I: PR lengthens then a P is not conducted. II: constant PR, sudden non-conducted P. 2:1 cannot be classed. | B | 2 Mobitz I records, 0 Mobitz II. |
| Hyperkalaemia, hypokalaemia, MAT, VT | no reliable numeric rule (peaked T, U wave …) / no data | B, other source | Not from PTB-XL. |

**12-lead system reading:**
- Reading 12 overlapping traces back from an image is a much bigger digitization problem.
- We render the page ourselves, so the panel geometry is known (`Layout12.panels()`). The per-panel crops
  could reuse the existing extraction.
- Recommendation: compute 12-lead measurements from the recorded PTB-XL signal and label them honestly in the
  app ("measured on the recording"). Keep image digitization for the lead II rhythm strip.

## 5. Recommended order and rough effort

Order rule: lecture-practice items first, then items on the OSCE list, then items the approach mentions.
Within that, the ones with data and a deterministic rule come first.

| # | Item | Why now | Effort (person-days) |
|---|---|---|---|
| 1 | **Atrial flutter** (lead II strip) | Lecture item; 40 strong records; fits the current app (new rhythm class); F-wave rate rule | 3–4 |
| 2 | **1st-degree AV block** (lead II strip, PR rule) | Lecture item; 429 strong; teaches the local PR step (3–5 small squares); the calipers already measure it; the PR delineation also unlocks WPW and the AV blocks | 5–7 |
| 3 | **Inferior STEMI with reciprocal change** (first 12-lead exercise) | Lecture item + OSCE list (MI); `render12` is ready; ST rule | 8–10 (12-lead viewer in app, J-point/ST) |
| 4 | Complete heart block + Mobitz I (level B, doctor-confirmed records) | OSCE list + lecture, little data | 3 |
| 5 | LBBB / RBBB | Approach step "BBB V1/V6"; easy once 12-lead exists | 3–4 |
| 6 | WPW | OSCE list; after #2 | 3 |
| 7 | LVH | Not in the lecture; easy rule | 2 |
| – | Hyperkalaemia, hypokalaemia, MAT, VT, Mobitz II | Need a new image source first | depends on source |

Sinus tachycardia (lecture), AF and sinus bradycardia are already in the app.

## 6. Proposed change to the heart-rate hint (not applied)

`mobile/assets/ecg_trainer/guide.json` → `hr_hint` stays as it is for tomorrow's demo. The proposal shows the
local method first and keeps 300 ÷ large squares for regular rhythms.

**en:** "Rhythm first, then rate. Irregular rhythm (An-Najah method): the number of QRS complexes in
10 large squares (2 s) × 30. Regular rhythm: the number of large squares between two consecutive R waves;
rate = 300 ÷ that number. On a 10 s strip, the QRS count over the whole strip (50 large squares) × 6 is more
precise."

**ar:** "النظم أولًا ثم المعدل. للنظم غير المنتظم (طريقة محاضرة النجاح): عدد مركّبات QRS في 10 مربعات كبيرة
(ثانيتان) × 30. للنظم المنتظم: عدد المربعات الكبيرة بين موجتي R متتاليتين، والمعدل = 300 ÷ هذا العدد. على
شريط 10 ثوانٍ: عدد المركّبات في الشريط كله (50 مربعًا كبيرًا) × 6 أدق."

**Conflict to resolve first:**
- **The test:** I applied "2 s × 30" to every 2 s window of our 12 exercises, using the system R peaks
  (`r_peaks_s`). Only **25%** of the windows land within our ±10 bpm tolerance.
- **The cause:** the method can only give multiples of 30 (60, 90, 120 …), so one beat more or less moves
  the answer by 30 bpm.
- **The alternatives:** "6 s × 10" gave 97% within ±10. "Whole 10 s × 6" was within ±10 on all 12 exercises.

The doctor decides one of three options:
1. keep the local method and widen the tolerance for it;
2. teach it with the "whole strip × 6" refinement above;
3. keep 6 s × 10.

## 7. Questions for the doctor

1. Are the gallery examples correct and suitable for students? In particular the hand-picked AV blocks and
   the inferior STEMIs, and the report-text pages for hyperkalaemia, hypokalaemia, MAT and VT.
2. The rate method and tolerance conflict in section 6.
3. Can the department provide anonymised local ECGs, with permission, for hyperkalaemia, hypokalaemia, VT,
   MAT and Mobitz II? These cannot come from PTB-XL.
4. Do you confirm the thresholds in section 4? PR > 200 ms, PR < 120 ms, QRS ≥ 120 ms, the STEMI
   J-point criteria, and Sokolow-Lyon/Cornell. Should students also give the axis for 12-lead exercises
   (lecture step 3)?
5. For level-B items (no system reading), what explanation should students see after answering?
6. Is the recommended order (flutter → 1st-degree block → inferior STEMI) right for the OSCE
   data-interpretation room?

## Sources

- PTB-XL v1.0.3, Wagner et al., Sci Data 7, 154 (2020), CC BY 4.0. PTB-XL+ feature dataset (Strodthoff et al.,
  Sci Data 2023) for reference PR/QRS/QT measurements (to check before use).
- An-Najah internal medicine ECG lecture (Dr. Alaa Shamlawi): systematic approach, PR 3–5 small squares,
  QRS < 3, rate method for irregular rhythm.
- Surawicz et al., AHA/ACC/HRS recommendations for ECG interpretation, part III (intraventricular conduction),
  Circulation 2009: QRS ≥ 120 ms, WPW.
- Thygesen et al., Fourth Universal Definition of Myocardial Infarction (2018), as used in the ESC 2023 ACS
  guidelines: ST-elevation thresholds.
- ESC 2019 SVT guidelines (atrial flutter); ESC 2021 cardiac pacing guidelines (AV block definitions).
- Sokolow & Lyon 1949; Casale et al. 1985 (Cornell voltage).
- Geeky Medics, How to read an ECG (rate methods).
