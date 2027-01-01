# Image credits

## Heart cross-section diagram (Visual Lab — Lesson 1: Heart Chambers)

- **File:** `heart_coronal_nolabels.svg` — the active Visual Lab image.
- **Title:** *Diagram of the human heart (no labels)*
- **Author:** Stenemo (derivative of the Wikipedia/Wikimedia human-heart diagram; arrows and lines removed)
- **Source (file page):** https://commons.wikimedia.org/wiki/File:Diagram_of_the_human_heart_(no_labels).svg
- **Original file:** https://upload.wikimedia.org/wikipedia/commons/c/cc/Diagram_of_the_human_heart_%28no_labels%29.svg
- **License:** Creative Commons Attribution-ShareAlike 4.0 International (**CC BY-SA 4.0**) — https://creativecommons.org/licenses/by-sa/4.0/
- **Attribution shown in-app (Visual Lab):** "Diagram of the human heart (no labels) by Stenemo — CC BY-SA 4.0, via Wikimedia Commons"

### Use — no modification (ShareAlike not triggered)
- The SVG is bundled and displayed **exactly as downloaded, with no changes to the file** (verified by matching checksum on download). No recolouring, cropping, or edits inside the file.
- Its background is already **transparent**; it is shown directly over the app's dark background.
- The four chamber hotspots are a **separate Flutter UI layer** drawn over the image (normalized coordinates), never merged into the SVG.
- Because the work itself is not adapted, the ShareAlike term is not triggered for the app; the CC BY-SA attribution above is displayed as required.

## No longer used
- `heart.png` — decorative app image (still used elsewhere).
  - `login_heart/base.png`, `login_heart/heart.png`, `login_heart/maps.png` (login page and opening) are made from this
    same picture by a script (background, heart cut-out, and the maps of the travelling light). No other source.
- `heart_chambers.jpg` / `heart_chambers_labeled.jpg` — the earlier OpenStax College (CC BY 3.0) Visual Lab image, replaced by the label-free SVG above. These files may remain in the repo but are not bundled or shown.

## ECG Trainer strips (`ecg_trainer/ptbxl-*/`)

- **Data:** PTB-XL, a large publicly available electrocardiography dataset, v1.0.3. Wagner P, Strodthoff N,
  Bousseljot R-D, et al. *Scientific Data* 7, 154 (2020). https://physionet.org/content/ptb-xl/1.0.3/
- **License:** Creative Commons Attribution 4.0 International (**CC BY 4.0**): https://creativecommons.org/licenses/by/4.0/
- **What we changed:** lead II of 12 records drawn as ECG paper (25 mm/s, 10 mm/mV) and the stage images of our
  digitizer, made by `tools/ecg_trainer` (`python -m ecg_trainer.export_exercises`). The signals are not altered.
- **Attribution shown in-app:** under every exercise: "Source: PTB-XL v1.0.3 lead II · record N (CC BY 4.0)".

## 3D body explorer (Anatomy tab, `web/body_explorer/`)

- **Male body:** Z-Anatomy, by Lluís Vinent Juanico, **CC BY-SA 4.0**. https://github.com/LluisV/Z-Anatomy
  Based on BodyParts3D, The Database Center for Life Science, CC BY-SA 2.1 Japan. Includes parts under
  non-commercial licences (kidney, inner ear).
- **Female body:** Human Reference Atlas 3D Reference Objects, HuBMAP, from the Visible Human Project (NLM),
  **CC BY 4.0**. https://humanatlas.io/3d-reference-library
- **Descriptions:** mostly Wikipedia contributors, CC BY-SA, collected by Z-Anatomy. **Not medically reviewed yet.**
- **What we changed:** simplified, recoloured and split by body system. The model files stay CC BY-SA 4.0 and
  non-commercial.
- **Attribution shown in-app:** the line under the Anatomy app bar, and the full list in its "Credits and licences"
  screen (`assets/body_explorer/credits.json`).
