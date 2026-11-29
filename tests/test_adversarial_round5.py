"""Memory and time bounds on untrusted jobs, option types, and override values.

Each test states the behaviour it protects; the controls show the harness reads a
correct job as correct.
"""

import json
import subprocess
import sys
import time

import pytest
from click.testing import CliRunner
from PIL import Image, ImageChops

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


def _ink_rows(data):
    return sum(1 for r in _ql_rows(data) if any(r))


def test_control_green():
    data = convert(
        BrotherQLRaster("QL-810W"), [Image.new("L", (696, 271), 255)], "62x29"
    )
    assert len(_ql_rows(data)) == 271
    assert _ink_rows(data) == 0


# --- 1. security: memory from an endless upload at twice the label width ----------

# The generator writes a raw PNG row by row (tiny memory) in its own process; the
# measuring child reads VmHWM, the peak RSS of its own process image. ru_maxrss is
# not used: Linux carries the parent's peak through fork and exec, which hides the
# child's growth behind pytest's.
_GEN = r"""
import struct, sys, zlib

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

kind, w, h, path = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
extra = b""
if kind == "rgba":
    depth, ctype, row = 8, 6, b"\xff" * (w * 4)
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

model, label, dpi, path = sys.argv[1], sys.argv[2], sys.argv[3] == "1", sys.argv[4]
before = hwm()
try:
    convert(BrotherQLRaster(model), [path], label, dpi_600=dpi)
    outcome = "accepted"
except ValueError as e:
    outcome = "refused: " + str(e)[:60]
print(hwm() - before, outcome)
"""


def _growth(tmp_path, kind, model, label, w, h, dpi):
    path = tmp_path / "upload.png"
    subprocess.run(
        [sys.executable, "-c", _GEN, kind, str(w), str(h), str(path)], check=True
    )
    r = subprocess.run(
        [sys.executable, "-c", _MEASURE, model, label, "1" if dpi else "0", str(path)],
        capture_output=True,
        text=True,
        check=False,
    )
    assert r.returncode == 0, r.stderr[-800:]
    grew, outcome = r.stdout.strip().split(" ", 1)
    return int(grew), outcome, path.stat().st_size


def test_control_twice_width_rgba_on_62mm_stays_under_700mb(tmp_path):
    # 1392 x 23622 RGBA: twice the 62 mm width, the QL-810W's longest job. ~500 MB.
    grew, outcome, size = _growth(tmp_path, "rgba", "QL-810W", "62", 1392, 23622, False)
    assert grew < 700, f"peak grew {grew} MB ({outcome}) for a {size} byte upload"


@pytest.mark.parametrize(
    "kind,model,label,w,h,dpi",
    [
        # 2400 x 37282 = 89.5 MP, just under MAX_IMAGE_PIXELS: twice the 102 mm
        # label (QL-1050) and its longest job; a 430 KB PNG.
        ("rgba", "QL-1050", "102", 2400, 37282, False),
        # The same shape as a transparent palette PNG of 87 KB.
        ("p_trns", "QL-1050", "102", 2400, 37282, False),
        # 600 DPI on the QL-810W doubles the target: a 246 KB 16-bit grayscale PNG.
        ("i16", "QL-810W", "62", 2784, 32140, True),
    ],
)
def test_twice_width_endless_upload_stays_under_700mb(
    tmp_path, kind, model, label, w, h, dpi
):
    grew, outcome, size = _growth(tmp_path, kind, model, label, w, h, dpi)
    assert grew < 700, f"peak grew {grew} MB ({outcome}) for a {size} byte upload"


# --- 1. security / availability: loading -----------------------------------------


def _mpo(tmp_path):
    # A JPEG carrying a second picture (MPF): what many phones and cameras write.
    path = tmp_path / "photo.jpg"
    a = Image.new("RGB", (696, 271), "white")
    b = Image.new("RGB", (100, 40), "white")
    a.save(path, "MPO", save_all=True, append_images=[b])
    return path


def test_control_mpo_jpeg_path_converts(tmp_path):
    data = convert(BrotherQLRaster("QL-810W"), [_mpo(tmp_path)], "62x29")
    assert len(_ql_rows(data)) == 271


def test_lazily_opened_mpo_jpeg_is_accepted_like_its_path(tmp_path):
    # The module docstring's own pattern: convert(qlr, [Image.open("photo.jpg")]).
    # Pillow reports a multi-picture JPEG as format "MPO".
    path = _mpo(tmp_path)
    expected = convert(BrotherQLRaster("QL-810W"), [path], "62x29")
    with Image.open(path) as opened:
        assert opened.format == "MPO"
        assert convert(BrotherQLRaster("QL-810W"), [opened], "62x29") == expected


# --- 2. data integrity ------------------------------------------------------------


def test_16bit_png_mid_grey_colour_key_is_background(tmp_path):
    # A 16-bit grayscale PNG whose tRNS key is 32768: the key matches the 16-bit
    # values, not the 8-bit ones they are scaled to.
    path = tmp_path / "key.png"
    Image.new("I;16", (696, 100), 32768).save(path, transparency=32768)
    data = convert(BrotherQLRaster("QL-810W"), [path], "62")
    assert _ink_rows(data) == 0, f"{_ink_rows(data)} of 100 rows printed solid"


def test_control_bool_flags_false_match_the_defaults():
    img = Image.new("L", (696, 271), 128)
    a = convert(BrotherQLRaster("QL-810W"), [img], "62x29", dither=False, red=False)
    b = convert(BrotherQLRaster("QL-810W"), [img], "62x29")
    assert a == b


@pytest.mark.parametrize("kw", ["dither", "red", "hq", "compress"])
def test_flag_given_as_text_false_is_not_read_as_true(kw):
    # A form or query string sends "false", which is truthy.
    img = Image.new("L", (696, 271), 128)
    try:
        got = convert(BrotherQLRaster("QL-810W"), [img], "62x29", **{kw: "false"})
    except ValueError:
        return  # refused: correct
    want = convert(BrotherQLRaster("QL-810W"), [img], "62x29", **{kw: False})
    assert got == want, f'{kw}="false" printed a different job from {kw}=False'


def test_dpi_600_given_as_text_is_a_value_error():
    with pytest.raises(ValueError):
        convert(
            BrotherQLRaster("QL-810W"),
            [Image.new("L", (1392, 542), 255)],
            "62x29",
            dpi_600="false",
        )


# --- 1/5. unexpected exception types ----------------------------------------------


def test_single_image_not_in_a_list_is_one_page():
    img = Image.new("L", (696, 271), 255)
    alone = convert(BrotherQLRaster("QL-810W"), img, "62x29")
    assert alone == convert(BrotherQLRaster("QL-810W"), [img], "62x29")


def test_single_path_not_in_a_list_is_one_page(tmp_path):
    path = tmp_path / "in.png"
    Image.new("L", (696, 271), 255).save(path)
    alone = convert(BrotherQLRaster("QL-810W"), str(path), "62x29")
    assert alone == convert(BrotherQLRaster("QL-810W"), [path], "62x29")


def test_every_allowed_label_model_pair_fails_with_a_value_error_if_at_all():
    # The bundled QL endless labels carry no restricted_to_models, so they pass the
    # model check on the PT-P750W (128 dots) and PT-P900W (560 dots), wider than
    # either head.
    bad = []
    for name in M.all_models():
        for lab in L.get_labels_for_model(name):
            img = Image.new(
                "L", (lab.printable_width, lab.printable_height or 200), 255
            )
            try:
                convert(BrotherQLRaster(name), [img], lab.identifier)
            except ValueError:
                pass
            except Exception as e:  # a non-ValueError is the finding, recorded
                bad.append(f"{name}/{lab.identifier}: {type(e).__name__}")
    assert not bad, bad


def test_cli_rotate_with_a_non_ascii_digit_is_a_clean_error(tmp_path):
    # "²".isdigit() is True, and int("²") refuses it.
    ipath = tmp_path / "in.png"
    Image.new("L", (696, 271), 255).save(ipath)
    r = CliRunner().invoke(
        main,
        [
            "--no-user-config",
            "convert",
            "--model",
            "QL-810W",
            "--label",
            "62x29",
            "--rotate",
            "²",
            "-o",
            str(tmp_path / "o.bin"),
            str(ipath),
        ],
    )
    assert isinstance(r.exception, SystemExit), repr(r.exception)


# --- 3. override files --------------------------------------------------------------


def test_control_finite_millimetres_load(tmp_path):
    path = tmp_path / "labels.json"
    path.write_text('{"62": {"width_mm": 62.5}}')
    L.load_labels_from(path)
    assert L.get_label("62").width_mm == 62.5


def test_infinite_millimetres_are_refused_at_load(tmp_path):
    # 1e999 is valid JSON and parses as infinity.
    path = tmp_path / "labels.json"
    path.write_text('{"62": {"width_mm": 1e999}}')
    with pytest.raises(ValueError, match="at most 255"):
        L.load_labels_from(path)


@pytest.mark.parametrize("value", ["256", "1000.5", "NaN"])
def test_millimetres_that_do_not_fit_the_media_byte_are_refused(tmp_path, value):
    # The media width and length are one byte each, in millimetres.
    path = tmp_path / "labels.json"
    path.write_text(f'{{"62": {{"width_mm": {value}}}}}')
    with pytest.raises(ValueError, match="at most 255"):
        L.load_labels_from(path)


def test_control_positioning_override_is_applied(tmp_path):
    path = tmp_path / "models.json"
    path.write_text(
        json.dumps({"QL-810W": {"positioning": {"23x23": {"standard_position": 400}}}})
    )
    M.load_models_from(path)
    assert M.get_model("QL-810W").positioning["23x23"]["standard_position"] == 400


def test_misspelt_positioning_setting_is_refused_at_load(tmp_path):
    # "standard_positon" would load and never be read: the label would print at the
    # default position.
    path = tmp_path / "models.json"
    path.write_text(
        json.dumps({"QL-810W": {"positioning": {"23x23": {"standard_positon": 400}}}})
    )
    with pytest.raises(ValueError):
        M.load_models_from(path)


# --- 1. security: CPU ------------------------------------------------------------------


def test_multi_page_job_time_is_linear_in_pages():
    # Three times the pages costs about three times the CPU, not nine. CPU time, not
    # wall time: other jobs on a shared machine do not count against it.
    img = Image.new("1", (696, 11811), 1)
    times = []
    for n in (20, 60):
        start = time.process_time()
        convert(BrotherQLRaster("QL-810W"), [img] * n, "62")
        times.append(time.process_time() - start)
    assert times[1] < 4.5 * times[0], (
        f"20 pages {times[0]:.2f}s, 60 pages {times[1]:.2f}s"
    )


# --- the banded shrink matches a whole-image resample --------------------------------


def _gradient_rgba(width, height):
    im = Image.new("RGBA", (width, height))
    im.putdata(
        [
            ((x * 7) % 256, (y * 5) % 256, (x + y) % 256, (x * y) % 256)
            for y in range(height)
            for x in range(width)
        ]
    )
    return im


def test_banded_shrink_matches_a_whole_image_resample():
    from brother_ql.conversion import _shrink_alpha_in_bands

    im = _gradient_rgba(1500, 1300)  # more than one band each way
    size = (600, 520)
    banded = _shrink_alpha_in_bands([im.copy()], size)
    whole = im.resize(size, Image.Resampling.LANCZOS)
    assert banded.size == size
    # Compared as printed, on white: the colour of a nearly transparent pixel is
    # rounding noise that compositing hides.
    printed = [
        Image.alpha_composite(Image.new("RGBA", size, "white"), im).convert("RGB")
        for im in (banded, whole)
    ]
    worst = max(high for _, high in ImageChops.difference(*printed).getextrema())
    # Both round to 8 bits between passes and when composited: a few levels.
    assert worst <= 3, f"banded differs by up to {worst} levels"


def test_wide_rgba_turned_by_90_prints_like_the_caller_turned_it():
    im = Image.new("RGBA", (300, 2000), (255, 255, 255, 255))
    im.paste((0, 0, 0, 255), (100, 500, 200, 1500))
    turned_here = convert(BrotherQLRaster("QL-810W"), [im], "62", rotate=90)
    turned_first = convert(
        BrotherQLRaster("QL-810W"), [im.rotate(90, expand=True)], "62"
    )
    assert _ink_rows(turned_here) == _ink_rows(turned_first) > 0
