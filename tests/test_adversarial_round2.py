"""Adversarial round 2 against the inherited library at 8e74e8a (BROTHERQL-63).

Each test asserts the CORRECT behaviour and failed on 8e74e8a. Label geometry
(margins, printable widths) is the owner's, tuned on real hardware, so findings
that rest on upstream's table are not kept here.
"""

import io
import json
import struct
import subprocess
import sys
import warnings
import zlib

import pytest
from click.testing import CliRunner
from PIL import Image, ImageMath

from brother_ql import BrotherQLRaster, convert
from brother_ql import labels as L
from brother_ql import models as M
from brother_ql.cli import main


@pytest.fixture(autouse=True)
def _fresh_registries():
    L.reset_labels()
    M.reset_models()
    yield
    L.reset_labels()
    M.reset_models()


def _ql_rows(data):
    rows, i = [], data.find(b"\x1biz")
    while True:
        j = data.find(b"g\x00", i)
        if j < 0:
            return rows
        n = data[j + 2]
        rows.append(data[j + 3 : j + 3 + n])
        i = j + 3 + n


def _span(row):
    bits = "".join(f"{b:08b}" for b in row)
    on = [k for k, c in enumerate(bits) if c == "1"]
    return (on[0], on[-1]) if on else None


def _ink_rows(data):
    return sum(1 for r in _ql_rows(data) if any(r))


# --- controls -------------------------------------------------------------------


def test_control_green():
    data = convert(
        BrotherQLRaster("QL-810W"), [Image.new("L", (696, 271), 255)], "62x29"
    )
    assert len(_ql_rows(data)) == 271
    assert _ink_rows(data) == 0


# --- 1. security ----------------------------------------------------------------


def test_lazily_opened_image_in_bomb_warning_zone_is_refused_like_a_path(
    monkeypatch, tmp_path
):
    # The module docstring's own usage: convert(qlr, [Image.open(upload)], ...).
    # Image.open only WARNS between MAX_IMAGE_PIXELS and 2x, is still lazy, and
    # load_image passes a PIL image straight through, so the library decodes the
    # bomb that it refuses when given the same file as a path.
    monkeypatch.setattr(Image, "MAX_IMAGE_PIXELS", 100_000)
    path = tmp_path / "upload.png"
    Image.new("L", (400, 300), 255).save(path)  # 120,000 px: the warning zone
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [path], "62")  # path: refused (green)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")  # Pillow's default: printed once, ignored
        lazy = Image.open(path)
    with lazy, pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [lazy], "62")


def _write_white_rgba_png(path, w, h):
    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    comp = zlib.compressobj(9)
    row = b"\x00" + b"\xff" * (w * 4)
    idat = b"".join(comp.compress(row) for _ in range(h)) + comp.flush()
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
        + chunk(b"IDAT", idat)
        + chunk(b"IEND", b"")
    )


# Measured in a child process, by its own peak RSS (VmHWM): ru_maxrss carries the
# parent's peak through fork and exec, so pytest's peak would hide the growth.
_MEASURE = r"""
import sys
from brother_ql import BrotherQLRaster, convert

def hwm():
    with open("/proc/self/status") as f:
        for line in f:
            if line.startswith("VmHWM:"):
                return int(line.split()[1]) // 1024
    raise RuntimeError("no VmHWM in /proc/self/status")

before = hwm()
try:
    convert(BrotherQLRaster("QL-810W"), [sys.argv[1]], "62")
    outcome = "accepted"
except ValueError as e:
    outcome = "refused: " + str(e)[:60]
print(hwm() - before, outcome)
"""


def test_sub_limit_rgba_upload_does_not_cost_a_gigabyte(tmp_path):
    # 9000 x 9000 RGBA = 81M px, under Pillow's 89.5M limit, so it is accepted; the
    # file is ~330 KB and decodes to 324 MB. The label it makes is 696 x 696 dots.
    path = tmp_path / "upload.png"
    _write_white_rgba_png(path, 9000, 9000)
    assert path.stat().st_size < 1_000_000
    r = subprocess.run(
        [sys.executable, "-c", _MEASURE, str(path)],
        capture_output=True,
        text=True,
        check=True,
    )
    grew, outcome = r.stdout.strip().split(" ", 1)
    assert int(grew) < 700, (
        f"peak grew {grew} MB ({outcome}) for a {path.stat().st_size} byte upload"
    )


# --- 2. data integrity ----------------------------------------------------------


def test_mode_I_image_with_8bit_values_prints_white_as_white():
    # Fix (6) divides every "I" image by 257, assuming 16-bit. ImageMath returns
    # mode "I" with the 0-255 values it was given (Pillow's own I->L is a clip), so an
    # all-white label now prints as a solid black one. Before 8e74e8a it was white.
    white = Image.new("L", (696, 271), 255)
    im = ImageMath.lambda_eval(lambda a: a["a"] * 1, a=white)
    assert im.mode == "I" and im.getpixel((0, 0)) == 255
    data = convert(BrotherQLRaster("QL-810W"), [im], "62x29")
    assert _ink_rows(data) == 0, f"{_ink_rows(data)} of 271 rows are solid ink"


def test_label_override_restricted_to_lowercase_model_is_usable(tmp_path):
    # Fix (15) normalises a model KEY, but a label's restricted_to_models is compared
    # raw against the canonical identifier: the user's label is refused everywhere.
    path = tmp_path / "labels.json"
    path.write_text(
        json.dumps(
            {
                "wide": {
                    "name": "wide endless",
                    "width_mm": 102,
                    "kind": "endless",
                    "printable_width": 1164,
                    "restricted_to_models": ["ql-1050"],
                }
            }
        )
    )
    L.load_labels_from(path)
    convert(BrotherQLRaster("ql-1050"), [Image.new("L", (1164, 300), 255)], "wide")


def test_cli_labels_for_lowercase_model_lists_its_restricted_labels():
    # `convert --model ql-1050 --label 102` works; `labels --model ql-1050` hides 102.
    result = CliRunner().invoke(
        main, ["--no-user-config", "labels", "--model", "ql-1050"]
    )
    assert result.exit_code == 0
    ids = [line.split()[0] for line in result.output.splitlines() if line.strip()]
    assert "102" in ids and "102x51" in ids, result.output


def test_manually_rotated_photo_is_not_rotated_again():
    # The classic recipe (if orientation == 3: im = im.rotate(180)) leaves the EXIF
    # tag in im.info; load_image now applies it again to a caller's PIL image, so a
    # label that printed upright before 8e74e8a prints upside down.
    stored = Image.new("L", (696, 271), 255)
    stored.paste(0, (0, 0, 100, 50))
    exif = Image.Exif()
    exif[0x0112] = 3
    buf = io.BytesIO()
    stored.save(buf, "JPEG", exif=exif, quality=100)
    buf.seek(0)
    im = Image.open(buf)
    if im.getexif().get(0x0112) == 3:
        im = im.rotate(180)
    plain = Image.frombytes(im.mode, im.size, im.tobytes())  # same pixels, no EXIF
    expected = convert(BrotherQLRaster("QL-810W"), [plain], "62x29")
    assert convert(BrotherQLRaster("QL-810W"), [im], "62x29") == expected


# --- 5. everything else ---------------------------------------------------------


def test_enums_printer_model_names_every_bundled_model():
    from brother_ql.enums import PrinterModel

    for name in M.all_models():
        assert PrinterModel.from_string(name).value == name
