"""Banded preparation: memory at 600 DPI on 102 mm, float images, band seams.

Each test states the behaviour it protects; the controls show the harness reads a
correct job as correct.
"""

import io
import subprocess
import sys

import pytest
from PIL import Image

from brother_ql import BrotherQLRaster, convert
from brother_ql import labels as L
from brother_ql import models as M


@pytest.fixture(autouse=True)
def _fresh_registries():
    L.reset_labels()
    M.reset_models()
    yield
    L.reset_labels()
    M.reset_models()


def _ql_rows(data):
    out = []
    i = data.find(b"\x67\x00")
    while i != -1 and data[i : i + 2] == b"\x67\x00":
        n = data[i + 2]
        out.append(data[i + 3 : i + 3 + n])
        i += 3 + n
    return out


def _ink_rows(data):
    return sum(1 for r in _ql_rows(data) if any(r))


# --- memory ----------------------------------------------------------
#
# The generator writes a raw PNG row by row in its own process; the measuring child
# reads VmHWM, the peak RSS of its own process image (see test_adversarial_round5).

_GEN = r"""
import struct, sys, zlib

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

kind, w, h, path = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
extra = b""
if kind == "rgba":
    depth, ctype, row = 8, 6, b"\xff" * (w * 4)
elif kind == "rgb":
    depth, ctype, row = 8, 2, b"\x80" * (w * 3)
elif kind == "i16":
    depth, ctype, row = 16, 0, b"\xff\xff" * w
elif kind == "p_trns":
    depth, ctype, row = 8, 3, b"\x00" * w
    extra = chunk(b"PLTE", b"\xff\xff\xff\x00\x00\x00") + chunk(b"tRNS", b"\x00")
comp = zlib.compressobj(9)
line = b"\x00" + row
idat = b"".join(comp.compress(line) for _ in range(h)) + comp.flush()
with open(path, "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, depth, ctype, 0, 0, 0))
            + extra + chunk(b"IDAT", idat) + chunk(b"IEND", b""))
"""

_MEASURE = r"""
import sys
from brother_ql import BrotherQLRaster, convert

def hwm():
    with open("/proc/self/status") as f:
        for line in f:
            if line.startswith("VmHWM:"):
                return int(line.split()[1]) // 1024

model, label, dpi, rot, path = sys.argv[1:6]
rot = rot if rot == "auto" else int(rot)
before = hwm()
try:
    convert(BrotherQLRaster(model), [path], label, dpi_600=dpi == "1", rotate=rot)
    outcome = "accepted"
except ValueError as e:
    outcome = "refused: " + str(e)[:60]
print(hwm() - before, outcome)
"""


def _growth(tmp_path, kind, model, label, w, h, dpi, rot="auto"):
    path = tmp_path / "upload.png"
    subprocess.run(
        [sys.executable, "-c", _GEN, kind, str(w), str(h), str(path)], check=True
    )
    r = subprocess.run(
        [
            sys.executable,
            "-c",
            _MEASURE,
            model,
            label,
            "1" if dpi else "0",
            str(rot),
            str(path),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    assert r.returncode == 0, r.stderr[-800:]
    grew, outcome = r.stdout.strip().split(" ", 1)
    return int(grew), outcome, path.stat().st_size


@pytest.mark.parametrize(
    "kind,model,label,w,h,dpi,rot",
    [
        # A 4 KB upload at 300 DPI, upscaled to 1200 x 35424.
        ("rgb", "QL-1050", "102", 100, 2952, False, "auto"),
        # 1.5x the 62 mm width, banded.
        ("rgba", "QL-810W", "62", 1044, 17700, False, "auto"),
        # 10x the 62 mm width, banded.
        ("rgba", "QL-810W", "62", 6960, 12850, False, "auto"),
        # A very tall image turned by 90: 174 bands, 7 dots long.
        ("rgba", "QL-810W", "62", 1000, 89000, False, 90),
    ],
)
def test_control_endless_uploads_stay_under_700mb(
    tmp_path, kind, model, label, w, h, dpi, rot
):
    grew, outcome, size = _growth(tmp_path, kind, model, label, w, h, dpi, rot)
    assert outcome == "accepted", outcome
    assert grew < 700, f"peak grew {grew} MB ({outcome}) for a {size} byte upload"


def test_tiny_rgb_upload_upscaled_at_600_dpi_on_102mm_stays_under_700mb(tmp_path):
    # A 100 x 2952 RGB PNG (about 4 KB) on the QL-1050's 102 mm endless tape at
    # 600 DPI prints 1200 x 70848 dots: it is upscaled straight to that size.
    grew, outcome, size = _growth(tmp_path, "rgb", "QL-1050", "102", 100, 2952, True)
    assert grew < 700, f"peak grew {grew} MB ({outcome}) for a {size} byte upload"


@pytest.mark.parametrize(
    "kind,w,h",
    [
        # Exactly the 600 DPI label width (2400): 89.5 MP, under MAX_IMAGE_PIXELS
        # and under the 70866-row maximum.
        ("rgba", 2400, 37282),
        # 16-bit grayscale: scaling makes 4-byte copies, a band at a time.
        ("i16", 2400, 37282),
        # Transparent palette: expanded to RGBA and composited, a band at a time.
        ("p_trns", 2400, 37282),
        # One column wider: the source and the label-wide result are held together.
        ("rgba", 2401, 37267),
    ],
)
def test_600_dpi_102mm_upload_stays_under_700mb(tmp_path, kind, w, h):
    grew, outcome, size = _growth(tmp_path, kind, "QL-1050", "102", w, h, True)
    assert grew < 700, f"peak grew {grew} MB ({outcome}) for a {size} byte upload"


# --- a 32-bit float grayscale image ------------------------------
#
# A float TIFF (GIMP's 32-bit float grayscale export, scientific tools) holds 0.0 for
# black and 1.0 for white. Pillow opens it as mode "F"; clipped to "L", 1.0 would be
# level 1 of 255: black.


def _float_tiff(tmp_path, white):
    im = Image.new("F", (696, 100), white)
    im.paste(0.0, (0, 40, 696, 60))  # one black bar, 20 rows
    path = tmp_path / "float.tiff"
    im.save(path, "TIFF")
    return path


def test_control_float_image_in_0_255_prints_its_bar(tmp_path):
    # Pillow's own L.convert("F") scale: white is 255.0.
    data = convert(BrotherQLRaster("QL-810W"), [_float_tiff(tmp_path, 255.0)], "62")
    assert _ink_rows(data) == 20


def test_float_image_in_0_1_prints_its_bar_not_a_solid_label(tmp_path):
    data = convert(BrotherQLRaster("QL-810W"), [_float_tiff(tmp_path, 1.0)], "62")
    assert _ink_rows(data) == 20, (
        f"{_ink_rows(data)} of 100 rows printed; white (1.0) printed as black"
    )


# --- controls on the banded design ------------------------------------------------


def test_control_band_seams_match_preparing_whole():
    # An L image over several bands: a width-only resample mixes pixels within a
    # row, so banding it changes nothing.
    from brother_ql.conversion import _prepare_in_bands

    im = Image.new("L", (1500, 1300), 255)
    for y in range(0, 1300, 7):
        im.paste(0, (0, y, 1500, y + 1))
    for x in range(0, 1500, 11):
        im.paste(80, (x, 0, x + 1, 1300))
    banded = _prepare_in_bands([im.copy()], (600, 520), False)
    whole = im.resize((600, 520), Image.Resampling.LANCZOS)
    assert banded.tobytes() == whole.tobytes()


def test_control_palette_transparency_below_an_opaque_first_row_is_background():
    # The probe that picks the band mode reads only the first row; every band still
    # composites its own transparent pixels on white.
    im = Image.new("P", (1392, 1200), 1)
    im.putpalette([255, 255, 255, 0, 0, 0])
    im.paste(0, (0, 0, 1392, 1))  # first row white, opaque
    im.info["transparency"] = 1  # every black pixel below it is transparent
    data = convert(BrotherQLRaster("QL-810W"), [im], "62")
    assert _ink_rows(data) == 0


# WEBP is left out: Pillow parses a whole WebP at Image.open, the caller's own call.
@pytest.mark.parametrize("fmt", ["GIF", "TIFF", "BMP", "JPEG"])
def test_control_lazily_opened_corrupt_upload_is_a_value_error(fmt):
    buf = io.BytesIO()
    im = Image.new("RGB", (300, 120), "white")
    im.save(buf, fmt)
    good = buf.getvalue()
    corrupt = bytearray(good[: len(good) * 2 // 3])
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [Image.open(io.BytesIO(corrupt))], "62")


@pytest.mark.parametrize("lazy", [False, True])
def test_control_closed_image_is_a_value_error(tmp_path, lazy):
    p = tmp_path / "a.png"
    Image.new("P", (696, 100), 0).save(p)
    im = Image.open(p)
    if not lazy:
        im.load()
    im.close()
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [im], "62")
