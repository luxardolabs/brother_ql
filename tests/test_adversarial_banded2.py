"""Banded preparation: extreme aspect ratios, wide images, non-finite floats.

Each test states the behaviour it protects; the controls show the harness reads a
correct job as correct. Memory is the peak RSS (VmHWM) a child process gains while
converting an upload from its path (see test_adversarial_banded).
"""

import math
import subprocess
import sys

import pytest
from PIL import Image, ImageChops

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


def _ink_rows(data):
    rows, i = 0, data.find(b"\x67\x00")
    while i != -1 and data[i : i + 2] == b"\x67\x00":
        n = data[i + 2]
        rows += any(data[i + 3 : i + 3 + n])
        i += 3 + n
    return rows


# The upload is written by Pillow in its own process, so the measuring child starts
# from a small baseline. A blank PNG of any of these sizes is a few kilobytes to a
# few hundred.
_GEN = r"""
import sys
from PIL import Image
mode, w, h, path = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
Image.new(mode, (w, h), "white").save(path, compress_level=1)
"""

_MEASURE = r"""
import sys, time
from brother_ql import BrotherQLRaster, convert

def hwm():
    with open("/proc/self/status") as f:
        for line in f:
            if line.startswith("VmHWM:"):
                return int(line.split()[1]) // 1024

model, label, dpi, rot, red, path = sys.argv[1:7]
rot = rot if rot == "auto" else int(rot)
before = hwm()
t0 = time.process_time()
try:
    convert(BrotherQLRaster(model), [path], label, dpi_600=dpi == "1", rotate=rot,
            red=red == "1")
    outcome = "accepted"
except ValueError as e:
    outcome = "refused: " + str(e)[:60]
cpu = time.process_time() - t0
print(hwm() - before, round(cpu, 1), outcome)
"""


def _growth(tmp_path, mode, w, h, model, label, dpi=False, rot="auto", red=False):
    path = tmp_path / "upload.png"
    subprocess.run(
        [sys.executable, "-c", _GEN, mode, str(w), str(h), str(path)], check=True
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
            "1" if red else "0",
            str(path),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    assert r.returncode == 0, r.stderr[-800:]
    grew, cpu, outcome = r.stdout.strip().split(" ", 2)
    return int(grew), float(cpu), outcome, path.stat().st_size


# --- memory: controls ---------------------------------------------------------------


@pytest.mark.parametrize(
    "mode,w,h,model,label,dpi,red",
    [
        # Label-wide grayscale at the QL-810W's maximum length.
        ("L", 696, 11811, "QL-810W", "62", False, False),
        # Red at the maximum length at 600 DPI: 1392 x 23622 RGB.
        ("RGB", 1392, 23622, "QL-810W", "62", True, True),
    ],
)
def test_control_upload_stays_under_700mb(tmp_path, mode, w, h, model, label, dpi, red):
    grew, cpu, outcome, size = _growth(
        tmp_path, mode, w, h, model, label, dpi=dpi, red=red
    )
    assert outcome == "accepted", outcome
    assert grew < 700, f"peak grew {grew} MB ({outcome}) for a {size} byte upload"


# --- memory: an extreme aspect ratio --------------------------------------------------
#
# A 40,000,000 x 2 upload prints one row. A LANCZOS resample straight from 40 M
# columns would compute Pillow's filter coefficients up front: about 48 bytes per
# source column, 1.9 GB, whatever the source's height.


@pytest.mark.parametrize(
    "model,label,dpi",
    [("QL-810W", "62", False), ("QL-1050", "102", True)],
)
def test_extremely_wide_short_upload_stays_under_700mb(tmp_path, model, label, dpi):
    grew, cpu, outcome, size = _growth(
        tmp_path, "L", 40_000_000, 2, model, label, dpi=dpi
    )
    assert grew < 700, (
        f"peak grew {grew} MB, {cpu} s CPU ({outcome}) for a {size} byte upload"
    )


def test_extremely_tall_upload_turned_by_90_stays_under_700mb(tmp_path):
    # Turned, the 2 x 40,000,000 upload is 40 M dots across, shrunk in height.
    grew, cpu, outcome, size = _growth(
        tmp_path, "L", 2, 40_000_000, "QL-810W", "62", rot=90
    )
    assert grew < 700, (
        f"peak grew {grew} MB, {cpu} s CPU ({outcome}) for a {size} byte upload"
    )


def test_wide_short_rgba_upload_stays_under_700mb(tmp_path):
    # 174,000 x 512 RGBA (89 MP, under MAX_IMAGE_PIXELS): a band of rows that wide
    # would be the whole image, copied and composited next to the source.
    grew, cpu, outcome, size = _growth(tmp_path, "RGBA", 174_000, 512, "QL-810W", "62")
    assert grew < 700, f"peak grew {grew} MB ({outcome}) for a {size} byte upload"


# --- an image too wide for a label -------------------------------------------------------------


def test_control_wide_upload_is_accepted(tmp_path):
    path = tmp_path / "wide.png"
    Image.new("L", (100_000, 2), 255).save(path)
    convert(BrotherQLRaster("QL-810W"), [path], "62")


def test_upload_too_wide_to_resample_is_a_value_error(tmp_path):
    # 89,000,000 x 1, under MAX_IMAGE_PIXELS: refused as an image it cannot print,
    # never Pillow's MemoryError.
    path = tmp_path / "wide.png"
    Image.new("L", (89_000_000, 1), 255).save(path, compress_level=1)
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [path], "62")


# --- a float image with one NaN or inf pixel -----------------------------------------
#
# Pillow's getextrema() seeds from the first pixel and compares with < and >, so a NaN
# there would make both extrema NaN (and an inf the maximum): the 0-1 image must still
# be read as 0-1, or every value of it clips to black.


def _float_tiff(tmp_path, corner):
    im = Image.new("F", (696, 100), 1.0)
    im.paste(0.0, (0, 40, 696, 60))  # one black bar, 20 rows
    im.putpixel((0, 0), corner)
    path = tmp_path / "float.tiff"
    im.save(path, "TIFF")
    return path


def test_control_float_image_with_finite_corner_prints_its_bar(tmp_path):
    data = convert(BrotherQLRaster("QL-810W"), [_float_tiff(tmp_path, 1.0)], "62")
    assert _ink_rows(data) == 20


@pytest.mark.parametrize("corner", [math.nan, math.inf])
def test_float_image_with_one_non_finite_pixel_prints_its_bar(tmp_path, corner):
    data = convert(BrotherQLRaster("QL-810W"), [_float_tiff(tmp_path, corner)], "62")
    # The corner pixel itself may print as a dot: at most one row more than the bar.
    assert _ink_rows(data) <= 21, (
        f"{_ink_rows(data)} of 100 rows printed; one {corner} pixel blackened the label"
    )


# --- the banded result matches Pillow's own reduce-then-resample --------------------


def test_banded_block_shrink_matches_pillows_reducing_gap():
    from brother_ql.conversion import _prepare_in_bands

    im = Image.linear_gradient("L").resize((1500, 4000))
    im.paste(0, (0, 1000, 1500, 1001))  # a 1-px rule across the middle
    size = (300, 400)  # 5x shorter, so rows are averaged in blocks of 5
    banded = _prepare_in_bands([im.copy()], size, False)
    whole = im.resize(size, Image.Resampling.LANCZOS, reducing_gap=2.0)
    worst = ImageChops.difference(banded, whole).getextrema()[1]
    assert worst <= 2, f"banded differs by up to {worst} levels"
