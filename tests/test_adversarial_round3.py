"""Adversarial round 3 against BROTHERQL-63 (f9030a0..3360503).

Each test asserts the CORRECT behaviour and failed on 3360503; they pass on the
single size gate (_bound_source) that replaced the per-mode reduce.
"""

import gc
import json
import random
import subprocess
import sys
import warnings

import pytest
from click.testing import CliRunner
from PIL import Image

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


def _ink_rows(data):
    return sum(1 for r in _ql_rows(data) if any(r))


# --- controls -------------------------------------------------------------------


def test_control_green():
    data = convert(
        BrotherQLRaster("QL-810W"), [Image.new("L", (696, 271), 255)], "62x29"
    )
    assert len(_ql_rows(data)) == 271
    assert _ink_rows(data) == 0


# --- 1. security: memory ---------------------------------------------------------

# The child writes a raw PNG row by row (tiny memory), then measures how far one
# convert() call raises the process's peak RSS. Run in a subprocess so earlier tests'
# peaks do not hide the growth.
_CHILD = r"""
import resource, struct, sys, zlib
from brother_ql import BrotherQLRaster, convert

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

def write_png(path, w, h, depth, ctype, row, extra=b""):
    comp = zlib.compressobj(9)
    line = b"\x00" + row
    idat = b"".join(comp.compress(line) for _ in range(h)) + comp.flush()
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n"
                + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, depth, ctype, 0, 0, 0))
                + extra + chunk(b"IDAT", idat) + chunk(b"IEND", b""))

kind, path = sys.argv[1], sys.argv[2]
if kind == "rgba_tall":
    # 700 x 127,000 RGBA = 88.9 MP, under Pillow's 89.5 MP limit; endless 62 mm
    w, h = 700, 127_000
    write_png(path, w, h, 8, 6, b"\xff" * (w * 4))
elif kind == "p_trns_wide":
    # 9000 x 9000 paletted, index 0 transparent (a GIF-style upload)
    w = h = 9000
    write_png(path, w, h, 8, 3, b"\x00" * w,
              chunk(b"PLTE", b"\xff\xff\xff\x00\x00\x00") + chunk(b"tRNS", b"\x00"))
elif kind == "i16_wide":
    # 9000 x 9000 16-bit grayscale (a scanner's PNG)
    w = h = 9000
    write_png(path, w, h, 16, 0, b"\xff\xff" * w)
before = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024
try:
    convert(BrotherQLRaster("QL-810W"), [path], "62")
    outcome = "accepted"
except ValueError as e:
    outcome = "refused: " + str(e)[:60]
peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024
print(peak - before, outcome)
"""


def _growth(kind, tmp_path):
    r = subprocess.run(
        [sys.executable, "-c", _CHILD, kind, str(tmp_path / "upload.png")],
        capture_output=True,
        text=True,
        check=True,
    )
    grew, outcome = r.stdout.strip().split(" ", 1)
    return int(grew), outcome


def test_overlong_endless_rgba_is_refused_before_it_costs_a_gigabyte(tmp_path):
    # The endless length cap sits in _process_endless, AFTER prepare_image_mode has
    # composited the full-size RGBA onto a white RGB canvas. A 700 x 127,000 RGBA
    # upload (under MAX_IMAGE_PIXELS) is refused for its length only after peaking
    # ~1 GB. _fit_source (the round-2 fix) only reduces images WIDER than the label.
    grew, outcome = _growth("rgba_tall", tmp_path)
    assert outcome.startswith("refused")
    assert grew < 700, f"peak grew {grew} MB for an upload that is refused ({outcome})"


def test_wide_transparent_palette_upload_does_not_cost_a_gigabyte(tmp_path):
    # _REDUCIBLE leaves out "P": a 9000 x 9000 GIF/PNG with a transparent index goes
    # P -> RGBA (324 MB) -> RGB canvas + alpha band at full size, the same shape as
    # round 2's RGBA finding, which kept its 700 MB bound.
    grew, outcome = _growth("p_trns_wide", tmp_path)
    assert grew < 700, f"peak grew {grew} MB ({outcome})"


def test_wide_16bit_grayscale_upload_does_not_cost_a_gigabyte(tmp_path):
    # _REDUCIBLE leaves out "I;16": 162 MB decoded -> "I" (324 MB) -> point (324 MB).
    grew, outcome = _growth("i16_wide", tmp_path)
    assert grew < 700, f"peak grew {grew} MB ({outcome})"


# --- 2. data integrity -----------------------------------------------------------


def test_endless_rotate_90_prints_the_same_as_a_caller_rotated_image():
    # _fit_source reduces by im.size[0] // printable_width BEFORE _process_endless
    # applies rotate=90. A 2784 x 696 image is reduced 4x to 696 x 174, rotated to
    # 174 x 696, then scaled UP to 696 x 2784: a quarter of the source resolution.
    # Before the change rotate=90 matched rotating the image yourself, byte for byte.
    rnd = random.Random(1)
    im = Image.frombytes("L", (2784, 696), rnd.randbytes(2784 * 696))
    expected = convert(
        BrotherQLRaster("QL-810W"), [im.rotate(90, expand=True)], "62", rotate=0
    )
    got = convert(BrotherQLRaster("QL-810W"), [im], "62", rotate=90)
    exp_rows, got_rows = _ql_rows(expected), _ql_rows(got)
    assert len(got_rows) == len(exp_rows)
    differing = sum(1 for a, b in zip(exp_rows, got_rows, strict=True) if a != b)
    assert differing == 0, f"{differing} of {len(exp_rows)} rows differ"


def test_one_bit_png_transparent_colour_key_is_background(tmp_path):
    # Round 1 made a tRNS colour key background for P/L/RGB; a 1-bit PNG with tRNS
    # opens as mode "1" with info["transparency"] = 0 and is printed as solid ink.
    path = tmp_path / "key.png"
    Image.new("1", (696, 100), 0).save(path, transparency=0)
    with Image.open(path) as opened:
        assert opened.mode == "1" and opened.info.get("transparency") == 0
    data = convert(BrotherQLRaster("QL-810W"), [path], "62")
    assert _ink_rows(data) == 0, f"{_ink_rows(data)} of 100 rows printed solid"


def test_16bit_png_transparent_colour_key_is_background(tmp_path):
    path = tmp_path / "key16.png"
    Image.new("I;16", (696, 100), 0).save(path, transparency=0)
    data = convert(BrotherQLRaster("QL-810W"), [path], "62")
    assert _ink_rows(data) == 0, f"{_ink_rows(data)} of 100 rows printed solid"


# --- 5. everything else ---------------------------------------------------------


def _cli(tmp_path, labels, label_id, image):
    lpath = tmp_path / "labels.json"
    lpath.write_text(json.dumps(labels))
    ipath = tmp_path / "in.png"
    image.save(ipath)
    return CliRunner().invoke(
        main,
        [
            "--no-user-config",
            "--labels",
            str(lpath),
            "convert",
            "--model",
            "QL-810W",
            "--label",
            label_id,
            "-o",
            str(tmp_path / "out.bin"),
            str(ipath),
        ],
    )


def test_cli_endless_override_with_zero_width_is_a_clean_error(tmp_path):
    # New in _fit_source: im.size[0] // (printable_width * scale) divides by zero, a
    # ZeroDivisionError the CLI does not catch, so the user gets a traceback. Before
    # the change Pillow's resize refused width 0 with a ValueError (a clean message).
    result = _cli(
        tmp_path,
        {"zero": {"width_mm": 62, "kind": "endless", "printable_width": 0}},
        "zero",
        Image.new("L", (696, 50), 255),
    )
    assert isinstance(result.exception, SystemExit), repr(result.exception)
    assert result.exit_code == 1


def test_cli_die_cut_override_without_printable_height_is_a_clean_error(tmp_path):
    # kind defaults to die-cut and printable_height to None; _fit_source multiplies by
    # it, a TypeError the CLI does not catch.
    result = _cli(
        tmp_path,
        {"nohgt": {"width_mm": 50, "printable_width": 500}},
        "nohgt",
        Image.new("L", (500, 50), 255),
    )
    assert isinstance(result.exception, SystemExit), repr(result.exception)
    assert result.exit_code == 1


def test_refused_bomb_path_leaves_no_file_open(monkeypatch, tmp_path):
    monkeypatch.setattr(Image, "MAX_IMAGE_PIXELS", 10_000)
    over = tmp_path / "over.png"
    Image.new("L", (300, 100), 255).save(over)  # 3x the limit: DecompressionBombError
    zone = tmp_path / "zone.png"
    Image.new("L", (150, 100), 255).save(zone)  # 1.5x: the warning zone
    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        for p in (over, zone):
            with pytest.raises(ValueError):
                convert(BrotherQLRaster("QL-810W"), [p], "62")
        gc.collect()
    leaks = [w for w in caught if issubclass(w.category, ResourceWarning)]
    assert not leaks, [str(w.message) for w in leaks]


def test_import_orders_have_no_cycle():
    for mod in (
        "brother_ql.labels",
        "brother_ql.models",
        "brother_ql.cli",
        "brother_ql.label_positioning",
        "brother_ql.raster",
    ):
        r = subprocess.run(
            [sys.executable, "-c", f"import {mod}"], capture_output=True, text=True
        )
        assert r.returncode == 0, (mod, r.stderr[-400:])


def test_mixed_case_override_of_bundled_model_without_name(tmp_path):
    path = tmp_path / "models.json"
    path.write_text(
        json.dumps({"ql_810w": {"positioning": {"62": {"standard_position": 10}}}})
    )
    M.load_models_from(path)
    spec = M.get_model("QL-810W")
    assert spec.name == "QL-810W" and spec.has_two_color
    for spec in M.all_models().values():
        M.register_model(spec)
