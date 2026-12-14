# ECG Trainer — stage 1 (laptop tool, not part of the backend yet)

From a picture of an ECG strip to a digital signal, a heart rate and a rhythm, checked
against PTB-XL. The full explanation of every step and why it was chosen is in
[docs/ECG_TRAINER.md](../../docs/ECG_TRAINER.md).

```
python -m venv .venv
.venv\Scripts\pip install -r requirements.txt
.venv\Scripts\python -m ecg_trainer.pipeline          # download sample, render, digitize, evaluate, report
.venv\Scripts\python -m ecg_trainer.pipeline --no-download
.venv\Scripts\python -m pytest tests                  # offline unit tests, one file per stage
```

Outputs (all git-ignored):

- `data/ptbxl/` — PTB-XL metadata (6.6 MB) and the 40 chosen 100 Hz records (~1 MB)
- `output/images/` — rendered strips (`_clean.png`, `_photo.jpg`) and ground truth (`_truth.npz`)
- `output/report/index.html` — summary table and confusion matrix; one page per record and variant
- `output/results.json` — the same numbers, machine-readable

Modules, in pipeline order: `dataset` → `render` → `digitize` → `metrics` (SNR) →
`pan_tompkins` → `rhythm` → `report`; `pipeline` runs them all.
