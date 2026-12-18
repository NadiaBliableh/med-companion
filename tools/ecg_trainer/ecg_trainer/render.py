"""Draw a signal as a paper-style ECG strip, the way a scanned or photographed strip looks.

Paper conventions (the same everywhere): 25 mm/s and 10 mm/mV; a red grid of 1 mm small
squares and 5 mm large squares. So 1 large square = 0.2 s horizontally and 0.5 mV vertically.

The rendering resolution (pixels per millimetre) is known here, but the digitizer must not
use it: it estimates the grid pitch from the image itself. The images are drawn at 4x and
downsampled, so the trace has the soft anti-aliased edges of a real scan.
"""
from __future__ import annotations

import io
import pathlib
from dataclasses import dataclass

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

MM_PER_SEC = 25.0
MM_PER_MV = 10.0
GRID_SMALL_MM = 1
GRID_LARGE_MM = 5

# Colours of a typical thermal-paper strip: faint red small squares, stronger large squares.
PAPER = (255, 253, 248)
SMALL_LINE = (242, 160, 156)
LARGE_LINE = (226, 92, 86)
INK = (20, 20, 24)


@dataclass(frozen=True)
class Layout:
    """Geometry of a rendered strip. Kept with the ground truth so plots can map px <-> mm."""
    px_per_mm: float
    height_mm: float  # total paper height
    baseline_mm: float  # distance of 0 mV from the top edge
    margin_mm: float  # blank paper before the trace starts
    duration_s: float

    @property
    def width_mm(self) -> float:
        return self.duration_s * MM_PER_SEC + 2 * self.margin_mm

    @property
    def size_px(self) -> tuple[int, int]:
        return round(self.width_mm * self.px_per_mm), round(self.height_mm * self.px_per_mm)

    def x_px(self, t: np.ndarray | float) -> np.ndarray | float:
        return (self.margin_mm + np.asarray(t) * MM_PER_SEC) * self.px_per_mm

    def y_px(self, mv: np.ndarray | float) -> np.ndarray | float:
        return (self.baseline_mm - np.asarray(mv) * MM_PER_MV) * self.px_per_mm


# Team decision: 8 px/mm (~203 dpi) is the resolution of an ordinary flatbed scan at 200 dpi,
# and gives a 2,080 x 320 px image for a 10 s strip: realistic, and quick to process.
DEFAULT_LAYOUT = Layout(px_per_mm=8.0, height_mm=40.0, baseline_mm=22.0, margin_mm=5.0,
                        duration_s=10.0)


def render(signal: np.ndarray, fs: float, layout: Layout = DEFAULT_LAYOUT,
           trace_width_mm: float = 0.25, supersample: int = 4) -> Image.Image:
    """Clean strip: grid, then the trace as a continuous polyline (no degradation)."""
    w, h = layout.size_px
    ss = supersample
    img = Image.new("RGB", (w * ss, h * ss), PAPER)
    draw = ImageDraw.Draw(img)
    pxmm = layout.px_per_mm * ss

    # grid: small lines first so the large ones are drawn over them
    # small lines 1 px, large lines 2 px in the final image (real paper: thin and thick)
    for mm_step, colour, width in ((GRID_SMALL_MM, SMALL_LINE, 1), (GRID_LARGE_MM, LARGE_LINE, 2)):
        for mm in np.arange(0, layout.width_mm + 1e-9, mm_step):
            x = mm * pxmm
            draw.line([(x, 0), (x, h * ss)], fill=colour, width=width * ss)
        for mm in np.arange(0, layout.height_mm + 1e-9, mm_step):
            y = mm * pxmm
            draw.line([(0, y), (w * ss, y)], fill=colour, width=width * ss)

    t = np.arange(len(signal)) / fs
    pts = list(zip(layout.x_px(t) * ss, layout.y_px(signal) * ss))
    draw.line(pts, fill=INK, width=max(1, round(trace_width_mm * pxmm)), joint="curve")
    return img.resize((w, h), Image.LANCZOS)


def degrade(img: Image.Image, blur_px: float = 1.0, jpeg_quality: int = 60,
            seed: int = 0) -> Image.Image:
    """A photographed/scanned copy: slight blur, sensor noise, then JPEG compression.

    Team decision: blur radius 1 px (~0.13 mm) and JPEG quality 60 are what a phone photo
    of a strip, sent through a messaging app, typically ends up with. Harsher than that and
    the 1 mm grid itself starts to vanish, which is a different (harder) problem.
    """
    out = img.filter(ImageFilter.GaussianBlur(blur_px))
    rng = np.random.default_rng(seed)
    arr = np.asarray(out, dtype=np.float32)
    arr = np.clip(arr + rng.normal(0, 3.0, arr.shape), 0, 255).astype(np.uint8)
    buf = io.BytesIO()
    Image.fromarray(arr).save(buf, "JPEG", quality=jpeg_quality)
    buf.seek(0)
    return Image.open(buf).convert("RGB")


def save_pair(signal: np.ndarray, fs: float, stem: pathlib.Path,
              layout: Layout = DEFAULT_LAYOUT, seed: int = 0) -> dict[str, pathlib.Path]:
    """Write <stem>_clean.png, <stem>_photo.jpg and the ground truth <stem>_truth.npz."""
    clean = render(signal, fs, layout)
    photo = degrade(clean, seed=seed)
    paths = {"clean": stem.with_name(stem.name + "_clean.png"),
             "photo": stem.with_name(stem.name + "_photo.jpg"),
             "truth": stem.with_name(stem.name + "_truth.npz")}
    clean.save(paths["clean"])
    photo.save(paths["photo"], "JPEG", quality=95)  # already degraded; keep as is
    np.savez(paths["truth"], signal=signal, fs=fs, px_per_mm=layout.px_per_mm,
             height_mm=layout.height_mm, baseline_mm=layout.baseline_mm,
             margin_mm=layout.margin_mm, duration_s=layout.duration_s)
    return paths


def load_truth(path: pathlib.Path) -> tuple[np.ndarray, float, Layout]:
    z = np.load(path)
    layout = Layout(float(z["px_per_mm"]), float(z["height_mm"]), float(z["baseline_mm"]),
                    float(z["margin_mm"]), float(z["duration_s"]))
    return z["signal"], float(z["fs"]), layout
