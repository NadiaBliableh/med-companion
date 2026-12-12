"""Visible clinical signs for the station avatars (pallor, cyanosis, jaundice, erythema).

Runs on the laptop, not on the server or the headset. Two steps:

  python tools/avatar_signs/build_signs.py masks    UV masks -> tools/avatar_signs/masks/*.png
  python tools/avatar_signs/build_signs.py signs    colour variants -> mobile/web/patient_station/avatars/signs/
  python tools/avatar_signs/build_signs.py sheet DIR   contact sheets for checking by eye (not committed)

The six avatars share one UV layout for Head, Body and Eyes, so every mask is drawn once
in UV space and used for all of them. Masks are plain greyscale PNGs: they can be touched
up in any image editor, then `signs` is run again (do not run `masks` after hand edits,
it overwrites them). Sweating is not a colour: the station lowers the roughness at run
time with masks/head_sweat.png, so no variants are written for it.
"""
import json
import pathlib
import struct
import sys

import cv2
import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2]
STATION = ROOT / "mobile" / "web" / "patient_station"
AVATARS = STATION / "avatars"
OUT = AVATARS / "signs"
MASKS = pathlib.Path(__file__).resolve().parent / "masks"
REFERENCE = "male_young"            # any avatar: the UV layout is the same in all six
SIZE = 1024                          # masks are authored at the Head/Body texture size
# ----------------------------------------------------------------------------- severity table
# Every sign is a set of CIELAB shifts (dL*, da*, db*) per region, written for the SEVERE
# level. L* is lightness (0..100), a* is green(-)..red(+), b* is blue(-)..yellow(+).
#   erythema  raises a*            jaundice  raises b*
#   cyanosis  lowers a* and b*     pallor    raises L* and lowers a*
# A level multiplies the whole row by its factor in LEVELS, and each region's mask (0..1)
# scales it again per pixel. Regions overlap and their shifts add up: lips get the "skin"
# row plus the "lips" row. To calibrate against clinical photographs, measure the L*a*b*
# difference between affected and normal skin in a region and put it here; nothing else
# in the script holds colour numbers.
LEVELS = {1: 0.4, 2: 0.7, 3: 1.0}    # mild, moderate, severe
SHIFTS = {
    #            region        dL*    da*    db*
    "pallor": {
        "skin":        (+5.0,  -5.0,  -3.0),
        "lips":        (+7.0, -12.0,  -3.0),
        "mucosa":      (+5.0, -10.0,   0.0),
        "fingertips":  (+4.0,  -6.0,   0.0),
    },
    "cyanosis": {
        "skin":        (-2.0,  -1.5,  -3.0),
        "perioral":    (-1.5,  -2.0,  -3.0),
        "acral":       (-2.0,  -2.5,  -4.5),
        "lips":        (-10.0, -12.0, -16.0),
        "mucosa":      (-7.0,  -9.0, -13.0),
        "fingertips":  (-6.0,  -9.0, -14.0),
    },
    "jaundice": {
        "skin":        (+1.0,  -3.0, +15.0),
        "lips":        (0.0,    0.0,  +5.0),
        "sclera":      (-1.0,  -7.0, +25.0),
    },
    "erythema": {
        "skin":        (0.0,   +4.0,   0.0),
        "cheeks":      (-3.0, +17.0,  +4.0),
        "acral":       (-2.0, +10.0,  +2.0),
    },
}
# region -> (texture part, mask file). "skin" has no mask file: it is the whole Head and Body
# image, minus very dark pixels (hair) and the mouth-interior islands.
REGIONS = {
    "skin":       (("head", "body"), None),
    "lips":       (("head",), "head_lips"),
    "cheeks":     (("head",), "head_cheeks"),
    "acral":      (("head",), "head_acral"),       # nose tip and ears
    "perioral":   (("head",), "head_perioral"),
    "mucosa":     (("head",), "head_mucosa"),
    "fingertips": (("body",), "body_fingertips"),
    "sclera":     (("eyes",), "eyes_sclera"),
}
JPEG_QUALITY = 80
PARTS = {"head": "Head", "body": "Body", "eyes": "Eyes"}   # file part -> glTF material name

# ----------------------------------------------------------------------------- GLB reading
_CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
_NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def load_glb(path):
    raw = pathlib.Path(path).read_bytes()
    if raw[:4] != b"glTF":
        raise SystemExit(f"{path}: not a GLB file")
    off, gltf, blob = 12, None, b""
    while off < len(raw):
        length, kind = struct.unpack("<I4s", raw[off:off + 8])
        body = raw[off + 8:off + 8 + length]
        if kind == b"JSON":
            gltf = json.loads(body)
        elif kind == b"BIN\x00":
            blob = body
        off += 8 + length
    return gltf, blob


def accessor(gltf, blob, index):
    a = gltf["accessors"][index]
    view = gltf["bufferViews"][a["bufferView"]]
    dtype = np.dtype(_CT[a["componentType"]])
    n = _NC[a["type"]]
    start = view.get("byteOffset", 0) + a.get("byteOffset", 0)
    stride = view.get("byteStride", dtype.itemsize * n)
    if stride == dtype.itemsize * n:
        arr = np.frombuffer(blob, dtype, a["count"] * n, start)
    else:
        arr = np.concatenate([np.frombuffer(blob, dtype, n, start + k * stride) for k in range(a["count"])])
    arr = arr.reshape(a["count"], n) if n > 1 else arr
    if a.get("normalized"):
        arr = arr.astype(np.float32) / np.iinfo(dtype).max
    return arr


def base_image(gltf, blob, material_name):
    """The base-colour image of a material, as OpenCV reads it (BGR or BGRA, uint8)."""
    for m in gltf["materials"]:
        if m.get("name") == material_name:
            tex = m["pbrMetallicRoughness"]["baseColorTexture"]["index"]
            view = gltf["bufferViews"][gltf["images"][gltf["textures"][tex]["source"]]["bufferView"]]
            data = np.frombuffer(blob, np.uint8, view["byteLength"], view.get("byteOffset", 0))
            return cv2.imdecode(data, cv2.IMREAD_UNCHANGED)
    raise SystemExit(f"material {material_name!r} not found")


def mesh_primitive(gltf, name):
    return next(m for m in gltf["meshes"] if m.get("name") == name)["primitives"][0]


def avatar_names():
    reg = json.loads((STATION / "avatars.json").read_text(encoding="utf-8"))
    return [pathlib.PurePosixPath(a["file"]).stem for a in reg["avatars"]]


# ----------------------------------------------------------------------------- masks (UV space)
def blur(mask, sigma):
    return cv2.GaussianBlur(mask, (0, 0), sigma)


def blob_mask(spots):
    """Soft elliptical spots. Each spot: (cx, cy, rx, ry, weight) in 1024-px texture coordinates."""
    yy, xx = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)
    out = np.zeros((SIZE, SIZE), np.float32)
    for cx, cy, rx, ry, w in spots:
        d = ((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2
        out = np.maximum(out, w * np.exp(-1.6 * d))
    return out


def polygon_mask(points, sigma):
    m = np.zeros((SIZE, SIZE), np.float32)
    cv2.fillPoly(m, [np.array(points, np.int32)], 1.0)
    return blur(m, sigma)


# Texture-pixel coordinates below were read off the shared Head UV layout (x right, y down).
LIPS_OUTLINE = [(457, 524), (468, 513), (484, 506), (500, 502), (513, 505), (526, 502), (542, 506),
                (558, 513), (569, 524), (560, 537), (544, 546), (513, 551), (482, 546), (466, 537)]
CHEEK_SPOTS = [(398, 428, 62, 48, 1.0), (628, 428, 62, 48, 1.0)]
ACRAL_SPOTS = [(513, 428, 34, 28, 1.0),                       # nose tip
               (212, 424, 30, 52, 1.0), (814, 424, 30, 52, 1.0)]  # ears
PERIORAL_SPOTS = [(513, 526, 95, 62, 1.0)]
SWEAT_SPOTS = [(513, 262, 150, 62, 1.0),                      # forehead
               (513, 478, 62, 20, 0.9),                       # upper lip
               (513, 392, 30, 60, 0.6),                       # nose bridge
               (352, 318, 36, 52, 0.55), (674, 318, 36, 52, 0.55),  # temples
               (513, 596, 60, 26, 0.45)]                      # chin
MUCOSA_TOP = 880                                              # mouth-interior islands sit below this row
FINGERTIP_JOINTS = ("Thumb3", "Index3", "Middle3", "Ring3", "Pinky3")
IRIS_RADIUS = 0.118                                           # of the eye texture width, from the centre


def fingertip_mask(gltf, blob):
    """Fingertips and nail beds: body vertices skinned to the last finger joint, drawn in UV."""
    prim = mesh_primitive(gltf, "Body_Mesh")
    uv = accessor(gltf, blob, prim["attributes"]["TEXCOORD_0"]).astype(np.float64)
    tris = accessor(gltf, blob, prim["indices"]).reshape(-1, 3)
    joints = accessor(gltf, blob, prim["attributes"]["JOINTS_0"])
    weights = accessor(gltf, blob, prim["attributes"]["WEIGHTS_0"]).astype(np.float32)
    names = [gltf["nodes"][j].get("name", "") for j in gltf["skins"][0]["joints"]]
    tip = np.array([n.endswith(FINGERTIP_JOINTS) for n in names])
    per_vertex = (weights * tip[joints]).sum(axis=1)
    pts = np.round(uv * SIZE).astype(np.int32)
    m = np.zeros((SIZE, SIZE), np.float32)
    for t in tris:
        value = float(per_vertex[t].mean())
        if value > 0.02:
            cv2.fillConvexPoly(m, pts[t], min(1.0, value * 1.4))
    return np.clip(blur(cv2.dilate(m, np.ones((5, 5), np.uint8)), 3.0), 0, 1)


def sclera_mask():
    yy, xx = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)
    r = np.hypot(xx / SIZE - 0.5, yy / SIZE - 0.5)
    return np.clip((r - IRIS_RADIUS) / 0.03, 0, 1)


def sweat_mask():
    """Where the skin gets shiny: a soft sheen plus fine droplets (fixed seed, same every run)."""
    zone = blob_mask(SWEAT_SPOTS)
    rng = np.random.default_rng(7)
    drops = (rng.random((SIZE, SIZE)) > 0.985).astype(np.float32)
    drops = np.clip(blur(drops, 1.3) * 9.0, 0, 1)
    return np.clip(zone * (0.55 + 0.45 * drops), 0, 1)


def build_masks():
    gltf, blob = load_glb(AVATARS / f"{REFERENCE}.glb")
    mucosa = np.zeros((SIZE, SIZE), np.float32)
    mucosa[MUCOSA_TOP:, :] = 1.0
    masks = {
        "head_lips": polygon_mask(LIPS_OUTLINE, 3.5),
        "head_cheeks": blob_mask(CHEEK_SPOTS),
        "head_acral": blob_mask(ACRAL_SPOTS),
        "head_perioral": blob_mask(PERIORAL_SPOTS),
        "head_mucosa": mucosa,
        "head_sweat": sweat_mask(),
        "body_fingertips": fingertip_mask(gltf, blob),
        "eyes_sclera": sclera_mask(),
    }
    MASKS.mkdir(parents=True, exist_ok=True)
    for name, m in masks.items():
        cv2.imwrite(str(MASKS / f"{name}.png"), np.round(np.clip(m, 0, 1) * 255).astype(np.uint8))
        print(f"mask {name}.png  coverage {m.mean() * 100:.1f}%")


def read_mask(name, shape):
    path = MASKS / f"{name}.png"
    m = cv2.imread(str(path), cv2.IMREAD_GRAYSCALE)
    if m is None:
        raise SystemExit(f"missing mask {path} - run:  build_signs.py masks")
    if m.shape[:2] != shape[:2]:
        m = cv2.resize(m, (shape[1], shape[0]), interpolation=cv2.INTER_AREA)
    return m.astype(np.float32) / 255.0


# ----------------------------------------------------------------------------- colour work (CIELAB)
def to_lab(bgr):
    return cv2.cvtColor(bgr.astype(np.float32) / 255.0, cv2.COLOR_BGR2LAB)


def from_lab(lab):
    return np.round(np.clip(cv2.cvtColor(lab, cv2.COLOR_LAB2BGR), 0, 1) * 255).astype(np.uint8)


def hair_guard(lab):
    """0 on very dark pixels (hair, brows, lashes, nostrils), 1 on skin: keeps hair its own colour."""
    return np.clip((lab[..., 0] - 22.0) / 26.0, 0, 1)


def region_weight(region, part, lab, shape):
    """Per-pixel weight (0..1) of a region on one texture part."""
    mask_name = REGIONS[region][1]
    if mask_name:
        return read_mask(mask_name, shape)
    if part == "head":                                   # skin on the head image
        return hair_guard(lab) * (1 - read_mask("head_mucosa", shape))
    return np.ones(shape[:2], np.float32)                # skin on the body image


def apply_sign(lab, part, sign, level):
    """Add the sign's shifts to a float LAB image. All weights come from the untouched image."""
    k = LEVELS[level]
    out = lab.copy()
    for region, (dl, da, db) in SHIFTS[sign].items():
        if part not in REGIONS[region][0]:
            continue
        w = region_weight(region, part, lab, lab.shape) * k
        out[..., 0] += dl * w
        out[..., 1] += da * w
        out[..., 2] += db * w
    if any(da < 0 for _, da, _ in SHIFTS[sign].values()):
        # Lowering a* must only take redness away: never push a pixel past neutral into green
        # (grey beards and white eyebrows have a* near 0).
        out[..., 1] = np.maximum(out[..., 1], np.minimum(lab[..., 1], 0.0))
    return out


def parts_of(sign):
    """Texture parts a sign changes, e.g. jaundice -> ['body', 'eyes', 'head']."""
    return sorted({part for region in SHIFTS[sign] for part in REGIONS[region][0]})


SIGNS = {sign: parts_of(sign) for sign in SHIFTS}


def variant(image, part, sign, level):
    """`image` is BGR or BGRA uint8; returns the same layout with the sign applied."""
    bgr, alpha = image[..., :3], (image[..., 3:] if image.shape[2] == 4 else None)
    out = from_lab(apply_sign(to_lab(bgr), part, sign, level))
    return out if alpha is None else np.concatenate([out, alpha], axis=2)


def build_signs():
    OUT.mkdir(parents=True, exist_ok=True)
    manifest = {"levels": sorted(LEVELS), "materials": PARTS, "sweat_mask": "masks/head_sweat.png",
                "signs": SIGNS, "avatars": {}}
    total = 0
    for name in avatar_names():
        gltf, blob = load_glb(AVATARS / f"{name}.glb")
        images = {part: base_image(gltf, blob, mat) for part, mat in PARTS.items()}
        folder = OUT / name
        folder.mkdir(exist_ok=True)
        files = {}
        for sign, parts in SIGNS.items():
            for part in parts:
                src = images[part]
                ext = "png" if src.shape[2] == 4 else "jpg"   # keep the alpha channel when there is one
                files.setdefault(sign, {})[part] = f"{name}/{sign}_{{level}}_{part}.{ext}"
                for level in LEVELS:
                    path = folder / f"{sign}_{level}_{part}.{ext}"
                    cv2.imwrite(str(path), variant(src, part, sign, level),
                                [cv2.IMWRITE_JPEG_QUALITY, JPEG_QUALITY] if ext == "jpg" else [])
                    total += path.stat().st_size
        manifest["avatars"][name] = files
        print(f"{name}: {sum(len(p) for p in SIGNS.values()) * len(LEVELS)} images")
    (OUT / "masks").mkdir(exist_ok=True)
    sweat = cv2.resize(cv2.imread(str(MASKS / "head_sweat.png"), cv2.IMREAD_GRAYSCALE), (512, 512),
                       interpolation=cv2.INTER_AREA)
    cv2.imwrite(str(OUT / "masks" / "head_sweat.png"), sweat)
    (OUT / "signs.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"written to {OUT.relative_to(ROOT)}: {total / 1e6:.1f} MB of images + signs.json")


def build_sheet(out_dir):
    """Face crops, one row per avatar: normal, then each sign at level 3. For checking by eye."""
    out_dir = pathlib.Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    rows, body_rows, eye_rows = [], [], []
    for name in avatar_names():
        gltf, blob = load_glb(AVATARS / f"{name}.glb")
        head, body, eyes = (base_image(gltf, blob, PARTS[p]) for p in ("head", "body", "eyes"))
        crop = lambda im: cv2.resize(im[180:680, 180:850, :3], (402, 300))
        rows.append(np.hstack([crop(head)] + [crop(variant(head, "head", s, 3)) for s in SIGNS]))
        hand = lambda im: cv2.resize(im[10:340, 320:700, :3], (345, 300))
        body_rows.append(np.hstack([hand(body)] + [hand(variant(body, "body", s, 3)) for s in SIGNS if "body" in SIGNS[s]]))
        eye = lambda im: cv2.resize(im[..., :3], (300, 300))
        eye_rows.append(np.hstack([eye(eyes)] + [eye(variant(eyes, "eyes", "jaundice", lv)) for lv in LEVELS]))
    cv2.imwrite(str(out_dir / "sheet_head.jpg"), np.vstack(rows))
    cv2.imwrite(str(out_dir / "sheet_hands.jpg"), np.vstack(body_rows))
    cv2.imwrite(str(out_dir / "sheet_eyes.jpg"), np.vstack(eye_rows))
    # masks over the reference face
    gltf, blob = load_glb(AVATARS / f"{REFERENCE}.glb")
    head = base_image(gltf, blob, "Head")[..., :3].astype(np.float32)
    tiles = []
    for mask_name, colour in (("head_lips", (255, 0, 0)), ("head_cheeks", (0, 0, 255)), ("head_acral", (0, 255, 0)),
                              ("head_perioral", (255, 0, 255)), ("head_sweat", (255, 255, 0))):
        w = read_mask(mask_name, head.shape)[..., None] * 0.75
        tiles.append(cv2.resize((head * (1 - w) + np.array(colour, np.float32) * w).astype(np.uint8)[150:700, 180:850], (402, 330)))
    cv2.imwrite(str(out_dir / "sheet_masks.jpg"), np.hstack(tiles))
    print(f"sheets written to {out_dir}")


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "masks":
        build_masks()
    elif command == "signs":
        build_signs()
    elif command == "sheet" and len(sys.argv) > 2:
        build_sheet(sys.argv[2])
    else:
        raise SystemExit(__doc__)
