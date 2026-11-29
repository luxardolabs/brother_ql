"""Every listed format opens by path, thin lines survive the shrink, decode errors.

Each test states the behaviour it protects; the controls show the harness reads a
correct job as correct.
"""

import io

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
    out = []
    i = data.find(b"\x67\x00")
    while i != -1 and data[i : i + 2] == b"\x67\x00":
        n = data[i + 2]
        out.append(data[i + 3 : i + 3 + n])
        i += 3 + n
    return out


def _ink_runs(data):
    """Separate stretches of inked rows: one per horizontal rule on a ruled label."""
    runs, prev = 0, False
    for row in _ql_rows(data):
        ink = any(row)
        if ink and not prev:
            runs += 1
        prev = ink
    return runs


# --- every listed format opens by path ----------------------------------------------
#
# Pillow registers no "MPO" opener (its JPEG opener reads MPO files), and Image.open()
# refuses a format name it has no opener for.


def _save(tmp_path, fmt):
    path = tmp_path / f"label.{fmt.lower()}"
    Image.new("L", (696, 271), 255).save(path, fmt)
    return path


@pytest.mark.parametrize("fmt", ["PNG", "JPEG"])
def test_control_png_and_jpeg_paths_convert(tmp_path, fmt):
    data = convert(BrotherQLRaster("QL-810W"), [_save(tmp_path, fmt)], "62x29")
    assert len(_ql_rows(data)) == 271


@pytest.mark.parametrize("fmt", ["GIF", "BMP", "TIFF", "WEBP", "PPM"])
def test_listed_format_path_converts(tmp_path, fmt):
    data = convert(BrotherQLRaster("QL-810W"), [_save(tmp_path, fmt)], "62x29")
    assert len(_ql_rows(data)) == 271


def test_cli_converts_a_gif(tmp_path):
    out = tmp_path / "job.bin"
    result = CliRunner().invoke(
        main,
        [
            "--no-user-config",
            "convert",
            str(_save(tmp_path, "GIF")),
            "--model",
            "QL-810W",
            "--label",
            "62x29",
            "-o",
            str(out),
        ],
    )
    assert result.exit_code == 0, result.output


# --- thin lines survive the shrink ---------------------------------------------------
#
# A ruled form or table saved as an 8-bit PNG (palette, or RGB with a colour key) at
# 1.5x the 62 mm width, with 1 px rules. Averaged as brightness, each rule becomes a
# grey row the threshold prints; a NEAREST shrink at 1.5x would skip every third
# source row, and every rule on one.

_W, _H, _GAP = 1044, 450, 16


def _ruled():
    im = Image.new("L", (_W, _H), 255)
    for y in range(_GAP // 2, _H, _GAP):
        im.paste(0, (0, y, _W, y + 1))
    return im


_RULES = len(range(_GAP // 2, _H, _GAP))  # 28


def _save_ruled(tmp_path, kind):
    path = tmp_path / "form.png"
    src = _ruled()
    if kind == "L":
        src.save(path)
    elif kind == "P":
        src.convert("P").save(path)
    else:  # RGB with a tRNS colour key the drawing never uses
        rgb = Image.merge("RGB", (src, src, src))
        rgb.save(path, transparency=(0, 255, 0))
    return path


def _reference(path):
    """The reference: prepare the whole image, then LANCZOS to the label width."""
    with Image.open(path) as opened:
        opened.load()
        im = opened.copy()
    if "transparency" in im.info:
        im = im.convert("RGBA")
        bg = Image.new("RGB", im.size, "white")
        bg.paste(im, mask=im.split()[-1])
        im = bg
    elif im.mode == "P":
        im = im.convert("L")
    width = 696
    im = im.resize((width, int(_H * width / _W)), Image.Resampling.LANCZOS)
    # Already the label's width: the current convert() only positions and thresholds.
    return convert(BrotherQLRaster("QL-810W"), [im], "62")


@pytest.mark.parametrize("kind", ["P", "RGB-key"])
def test_control_reference_pipeline_prints_every_rule(tmp_path, kind):
    assert _ink_runs(_reference(_save_ruled(tmp_path, kind))) == _RULES


def test_control_grayscale_ruled_form_prints_every_rule(tmp_path):
    data = convert(BrotherQLRaster("QL-810W"), [_save_ruled(tmp_path, "L")], "62")
    assert _ink_runs(data) == _RULES


@pytest.mark.parametrize("kind", ["P", "RGB-key"])
def test_palette_or_keyed_ruled_form_keeps_every_rule(tmp_path, kind):
    data = convert(BrotherQLRaster("QL-810W"), [_save_ruled(tmp_path, kind)], "62")
    assert _ink_runs(data) == _RULES, (
        f"{_ink_runs(data)} of {_RULES} rules printed; the reference prints all"
    )


# --- a lazily opened broken upload is a ValueError ---------------------------------
#
# The same bytes as a path or file object raise the documented ValueError; an image
# the caller opened lazily is decoded only when its pixels are read.


def _broken_uploads():
    buf = io.BytesIO()
    Image.new("L", (696, 300), 0).save(buf, "PNG")
    good = buf.getvalue()
    corrupt = bytearray(good)
    corrupt[good.find(b"IDAT") + 10] ^= 0xFF
    return {"truncated": good[:-200], "corrupt": bytes(corrupt)}


@pytest.mark.parametrize("name", ["truncated", "corrupt"])
def test_control_broken_upload_as_file_object_is_a_value_error(name):
    data = _broken_uploads()[name]
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [io.BytesIO(data)], "62")


@pytest.mark.parametrize("name", ["truncated", "corrupt"])
def test_lazily_opened_broken_upload_is_a_value_error(name):
    data = _broken_uploads()[name]
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [Image.open(io.BytesIO(data))], "62")
