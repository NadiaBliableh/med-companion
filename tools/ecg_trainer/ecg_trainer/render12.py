"""Draw a 12-lead ECG on paper, in the standard printed layout (prototype for the expansion study).

Layout (the usual 3 x 4 + rhythm strip of a resting 12-lead printout):

    | I   | aVR | V1 | V4 |
    | II  | aVL | V2 | V5 |
    | III | aVF | V3 | V6 |
    | II (rhythm strip, the whole 10 s)  |

Each column shows its own 2.5 s of the simultaneous recording: I, II and III show 0-2.5 s,
aVR/aVL/aVF 2.5-5 s, V1-V3 5-7.5 s, V4-V6 7.5-10 s. That is how a real machine prints it, so
the four columns are not the same beats. Each row starts with a 1 mV calibration pulse
(10 mm tall, 0.2 s = 5 mm wide), the box the An-Najah systematic approach checks first.

Paper is exactly that of `render.py`: 25 mm/s, 10 mm/mV, the same colours, 8 px/mm. Nothing in
`render.py` changes; its colours and speeds are imported. Traces are not clipped to their row:
a deep S wave in V2 may run into the row below, as it does on real paper.

The only change to the signal is removing each lead's median (a constant offset), so every
lead sits on its row's baseline. No filtering: the waveform is drawn as recorded.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Mapping

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from .render import GRID_LARGE_MM, GRID_SMALL_MM, INK, LARGE_LINE, MM_PER_MV, MM_PER_SEC, PAPER, \
    SMALL_LINE

LEADS = ("I", "II", "III", "AVR", "AVL", "AVF", "V1", "V2", "V3", "V4", "V5", "V6")  # PTB-XL order
GRID = (("I", "AVR", "V1", "V4"),
        ("II", "AVL", "V2", "V5"),
        ("III", "AVF", "V3", "V6"))
DISPLAY = {"AVR": "aVR", "AVL": "aVL", "AVF": "aVF"}

CAL_MV = 1.0  # standard calibration: 1 mV = 10 mm
CAL_WIDTH_S = 0.2  # 5 mm at 25 mm/s
CAL_LEAD_IN_MM = 2.5  # flat paper before the pulse rises


@dataclass(frozen=True)
class Panel:
    lead: str
    row: int
    col: int  # -1 for the rhythm strip
    t0: float
    t1: float


@dataclass(frozen=True)
class Layout12:
    """Geometry in millimetres; every outer size is a whole number of 5 mm large squares."""
    px_per_mm: float = 8.0
    margin_mm: float = 5.0
    cal_mm: float = 10.0  # calibration zone at the start of each row
    row_mm: float = 40.0
    baseline_mm: float = 25.0  # 0 mV, from the top of its row: 2.5 mV above, 1.5 mV below
    duration_s: float = 10.0
    column_s: float = 2.5
    rhythm_lead: str = "II"

    @property
    def n_rows(self) -> int:
        return len(GRID) + 1

    @property
    def width_mm(self) -> float:
        return 2 * self.margin_mm + self.cal_mm + self.duration_s * MM_PER_SEC

    @property
    def height_mm(self) -> float:
        return 2 * self.margin_mm + self.n_rows * self.row_mm

    @property
    def size_px(self) -> tuple[int, int]:
        return round(self.width_mm * self.px_per_mm), round(self.height_mm * self.px_per_mm)

    @property
    def trace_x0_mm(self) -> float:
        return self.margin_mm + self.cal_mm

    def x_px(self, t):
        """Time in the 10 s recording -> image column. The same mapping for every row."""
        return (self.trace_x0_mm + np.asarray(t, dtype=float) * MM_PER_SEC) * self.px_per_mm

    def y_px(self, row: int, mv):
        """Millivolts on a given row -> image row (up is smaller y)."""
        base = self.margin_mm + row * self.row_mm + self.baseline_mm
        return (base - np.asarray(mv, dtype=float) * MM_PER_MV) * self.px_per_mm

    def panels(self) -> list[Panel]:
        out = [Panel(lead, r, c, c * self.column_s, (c + 1) * self.column_s)
               for r, row in enumerate(GRID) for c, lead in enumerate(row)]
        out.append(Panel(self.rhythm_lead, len(GRID), -1, 0.0, self.duration_s))
        return out

    def cal_pulse(self, row: int) -> list[tuple[float, float]]:
        """Polyline of the 1 mV calibration pulse at the start of a row, in image px."""
        m, p = self.margin_mm, self.px_per_mm
        rise = m + CAL_LEAD_IN_MM
        fall = rise + CAL_WIDTH_S * MM_PER_SEC
        end = m + self.cal_mm
        y0, y1 = float(self.y_px(row, 0.0)), float(self.y_px(row, CAL_MV))
        return [(m * p, y0), (rise * p, y0), (rise * p, y1), (fall * p, y1), (fall * p, y0),
                (end * p, y0)]

    def separators(self) -> list[tuple[float, float, float]]:
        """Short vertical ticks where one lead ends and the next begins: (x, y_top, y_bottom)."""
        ticks = []
        for r in range(len(GRID)):
            for c in range(1, len(GRID[0])):
                ticks.append((float(self.x_px(c * self.column_s)), float(self.y_px(r, 0.3)),
                              float(self.y_px(r, -0.3))))
        return ticks

    def label_xy(self, panel: Panel) -> tuple[float, float]:
        """Top-left of the lead name: 1 mm right of the panel start, 3 mm below the row top."""
        x = float(self.x_px(panel.t0)) + 1 * self.px_per_mm
        y = (self.margin_mm + panel.row * self.row_mm + 3) * self.px_per_mm
        return x, y


DEFAULT_LAYOUT12 = Layout12()


def _font(size_px: int):
    for name in ("arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size_px)
        except OSError:
            continue
    return ImageFont.load_default(size=size_px)


def check_signals(signals: Mapping[str, np.ndarray], fs: float, layout: Layout12) -> None:
    missing = [l for l in LEADS if l not in signals]
    if missing:
        raise ValueError(f"missing leads: {missing}")
    need = int(round(layout.duration_s * fs))
    short = [l for l in LEADS if len(signals[l]) < need]
    if short:
        raise ValueError(f"leads shorter than {layout.duration_s} s at {fs} Hz: {short}")


def render12(signals: Mapping[str, np.ndarray], fs: float, layout: Layout12 = DEFAULT_LAYOUT12,
             footer: str | None = None, supersample: int = 2,
             trace_width_mm: float = 0.25) -> Image.Image:
    """Clean 12-lead page. `signals` maps PTB-XL lead names (I ... V6) to millivolts."""
    check_signals(signals, fs, layout)
    w, h = layout.size_px
    ss = supersample
    img = Image.new("RGB", (w * ss, h * ss), PAPER)
    draw = ImageDraw.Draw(img)
    pxmm = layout.px_per_mm * ss

    for mm_step, colour, width in ((GRID_SMALL_MM, SMALL_LINE, 1), (GRID_LARGE_MM, LARGE_LINE, 2)):
        for mm in np.arange(0, layout.width_mm + 1e-9, mm_step):
            draw.line([(mm * pxmm, 0), (mm * pxmm, h * ss)], fill=colour, width=width * ss)
        for mm in np.arange(0, layout.height_mm + 1e-9, mm_step):
            draw.line([(0, mm * pxmm), (w * ss, mm * pxmm)], fill=colour, width=width * ss)

    ink_w = max(1, round(trace_width_mm * pxmm))
    for r in range(layout.n_rows):
        draw.line([(x * ss, y * ss) for x, y in layout.cal_pulse(r)], fill=INK, width=ink_w)
    for x, y0, y1 in layout.separators():
        draw.line([(x * ss, y0 * ss), (x * ss, y1 * ss)], fill=INK, width=ink_w)

    centred = {l: np.asarray(signals[l], dtype=float) - np.median(signals[l]) for l in LEADS}
    font = _font(round(3.5 * pxmm))
    for p in layout.panels():
        sig = centred[p.lead]
        i0 = int(round(p.t0 * fs))
        i1 = min(len(sig), int(round(p.t1 * fs)))
        idx = np.arange(i0, i1)
        xs = layout.x_px(idx / fs) * ss
        ys = layout.y_px(p.row, sig[idx]) * ss
        draw.line(list(zip(xs, ys)), fill=INK, width=ink_w, joint="curve")
        lx, ly = layout.label_xy(p)
        draw.text((lx * ss, ly * ss), DISPLAY.get(p.lead, p.lead), fill=INK, font=font)

    if footer:
        fy = (layout.height_mm - layout.margin_mm + 0.8) * pxmm
        draw.text((layout.margin_mm * pxmm, fy), footer, fill=INK, font=_font(round(2.6 * pxmm)))
    return img.resize((w, h), Image.LANCZOS)


def signals_from_record(p_signal: np.ndarray, sig_name: list[str]) -> dict[str, np.ndarray]:
    """wfdb record arrays -> {lead: mV}. Lead names are upper-cased (PTB-XL writes AVR etc.)."""
    return {name.upper(): p_signal[:, i].astype(float) for i, name in enumerate(sig_name)}
