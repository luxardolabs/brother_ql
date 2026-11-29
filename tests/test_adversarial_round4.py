"""Untrusted uploads, the size gate's shrink, override files and caller options.

Each test states the behaviour it protects; the controls show the harness reads a
correct job as correct.
"""

import json

import pytest
from click.testing import CliRunner
from PIL import EpsImagePlugin, Image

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


# --- untrusted files: only raster formats Pillow decodes itself ---------------------

_EPS = b"""%!PS-Adobe-3.0 EPSF-3.0
%%BoundingBox: 0 0 100 50
newpath 0 0 moveto 100 50 lineto stroke
showpage
%%EOF
"""


def _spy_ghostscript(monkeypatch):
    calls = []

    def fake(*args, **kwargs):
        calls.append(args)
        raise OSError("Ghostscript would run on the upload here")

    monkeypatch.setattr(EpsImagePlugin, "Ghostscript", fake)
    return calls


def test_control_png_upload_does_not_reach_ghostscript(monkeypatch, tmp_path):
    calls = _spy_ghostscript(monkeypatch)
    path = tmp_path / "upload.png"
    Image.new("L", (696, 50), 255).save(path)
    convert(BrotherQLRaster("QL-810W"), [path], "62")
    assert not calls


def test_uploaded_postscript_named_png_is_refused_unrendered(monkeypatch, tmp_path):
    # Pillow identifies a file by content: PostScript saved as .png opens as EPS, which
    # Pillow renders by running Ghostscript on it.
    calls = _spy_ghostscript(monkeypatch)
    path = tmp_path / "upload.png"
    path.write_bytes(_EPS)
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [path], "62")
    assert not calls, "load_image handed the uploaded PostScript to Ghostscript"


def test_lazily_opened_postscript_from_the_caller_is_refused_unrendered(
    monkeypatch, tmp_path
):
    calls = _spy_ghostscript(monkeypatch)
    path = tmp_path / "upload.png"
    path.write_bytes(_EPS)
    with Image.open(path) as im, pytest.raises(ValueError, match="EPS"):
        convert(BrotherQLRaster("QL-810W"), [im], "62")
    assert not calls


@pytest.mark.parametrize("size", [(0, 50), (600, 0)])
def test_empty_image_is_a_value_error(size):
    with pytest.raises(ValueError, match="empty"):
        convert(BrotherQLRaster("QL-810W"), [Image.new("L", size, 255)], "62")


# --- the size gate's shrink keeps indices and colour keys exact ----------------------


def _keyed_rgb(width):
    # Black background made transparent by a tRNS colour key, white box on it:
    # nothing on this label is ink.
    im = Image.new("RGB", (width, 200), (0, 0, 0))
    im.paste((255, 255, 255), (width // 4, 50, 3 * width // 4, 150))
    return im


def test_control_colour_keyed_rgb_at_twice_label_width_prints_no_ink(tmp_path):
    path = tmp_path / "key.png"
    _keyed_rgb(1392).save(path, transparency=(0, 0, 0))  # not shrunk by the gate
    data = convert(BrotherQLRaster("QL-810W"), [path], "62")
    assert _ink_rows(data) == 0


def test_wide_colour_keyed_rgb_prints_no_ink_halo(tmp_path):
    # Blended edge pixels no longer match the key, stay opaque and print as an outline.
    path = tmp_path / "key.png"
    _keyed_rgb(2800).save(path, transparency=(0, 0, 0))
    data = convert(BrotherQLRaster("QL-810W"), [path], "62")
    assert _ink_rows(data) == 0, f"{_ink_rows(data)} rows of ink halo"


def _white_pa(width):
    return Image.new("RGBA", (width, 100), (255, 255, 255, 255)).convert("PA")


def test_control_label_width_pa_image_prints_white():
    data = convert(BrotherQLRaster("QL-810W"), [_white_pa(696)], "62")
    assert _ink_rows(data) == 0


def test_wide_pa_image_prints_white():
    # Blended palette indices point at other colours: an all-white image turns to ink.
    data = convert(BrotherQLRaster("QL-810W"), [_white_pa(2800)], "62")
    assert _ink_rows(data) == 0, f"{_ink_rows(data)} of 25 rows printed as ink"


def test_control_la_image_prints_white():
    im = Image.new("LA", (696, 100), (255, 255))
    data = convert(BrotherQLRaster("QL-810W"), [im], "62")
    assert _ink_rows(data) == 0


def test_premultiplied_la_image_prints():
    im = Image.new("LA", (696, 100), (255, 255)).convert("La")
    data = convert(BrotherQLRaster("QL-810W"), [im], "62")
    assert _ink_rows(data) == 0


# --- override files: whole or not at all, every value checked ----------------------


def _write(tmp_path, name, data):
    path = tmp_path / name
    path.write_text(json.dumps(data))
    return path


def test_control_valid_override_is_applied(tmp_path):
    L.load_labels_from(_write(tmp_path, "labels.json", {"62x29": {"feed_margin": 10}}))
    assert L.get_label("62x29").feed_margin == 10


def test_refused_label_file_leaves_the_registry_unchanged(tmp_path):
    path = _write(
        tmp_path,
        "labels.json",
        {
            "62x29": {"printable_width": 500},
            "bad": {"width_mm": 10, "kind": "Endless", "printable_width": 5},
        },
    )
    with pytest.raises(ValueError):
        L.load_labels_from(path)
    assert L.get_label("62x29").printable_width == 696


def test_refused_model_file_leaves_the_registry_unchanged(tmp_path):
    path = _write(
        tmp_path,
        "models.json",
        {"QL-810W": {"has_two_color": False}, "QL-800": {"positioning": "450"}},
    )
    with pytest.raises(ValueError):
        M.load_models_from(path)
    assert M.get_model("QL-810W").has_two_color


@pytest.mark.parametrize(
    "entry",
    [
        {"feed_margni": 10},
        {"feed_margin": -1},
        {"feed_margin": 70000},
        {"feed_margin": "10"},
        {"right_margin_dots": True},
        {"printable_width": 69.5},
        {"width_mm": 0},
        {"width_mm": "62"},
        {"height_mm": -29},
    ],
    ids=lambda e: next(iter(e.items())).__repr__(),
)
def test_malformed_label_value_is_refused_at_load(tmp_path, entry):
    with pytest.raises(ValueError, match="62x29"):
        L.load_labels_from(_write(tmp_path, "labels.json", {"62x29": entry}))


@pytest.mark.parametrize(
    "entry",
    [
        {"has_two_color": "false"},
        {"has_cutting": 0},
        {"positionning": {}},
        {"min_max_length_dots": [295]},
        {"min_max_length_dots": "295,11811"},
        {"min_max_length_dots": [11811, 295]},
        {"min_max_length_dots": [0, 295]},
        {"bytes_per_row": 0},
        {"bytes_per_row": "90"},
        {"additional_offset_r": -3},
    ],
    ids=lambda e: next(iter(e.items())).__repr__(),
)
def test_malformed_model_value_is_refused_at_load(tmp_path, entry):
    with pytest.raises(ValueError, match="QL-810W"):
        M.load_models_from(_write(tmp_path, "models.json", {"QL-810W": entry}))


@pytest.mark.parametrize("kind", ["labels", "models"])
def test_override_entry_that_is_not_an_object_is_refused(tmp_path, kind):
    load = L.load_labels_from if kind == "labels" else M.load_models_from
    with pytest.raises(ValueError, match="must be an object"):
        load(_write(tmp_path, f"{kind}.json", {"QL-810W": ["62"]}))


def _cli(tmp_path, kind, content):
    p = tmp_path / f"{kind}.json"
    p.write_text(content)
    ipath = tmp_path / "in.png"
    Image.new("L", (696, 271), 255).save(ipath)
    return CliRunner().invoke(
        main,
        [
            "--no-user-config",
            f"--{kind}",
            str(p),
            "convert",
            "--model",
            "QL-810W",
            "--label",
            "62x29",
            "-o",
            str(tmp_path / "out.bin"),
            str(ipath),
        ],
    )


def test_control_cli_with_valid_override(tmp_path):
    r = _cli(tmp_path, "labels", json.dumps({"62x29": {"feed_margin": 10}}))
    assert r.exit_code == 0, repr(r.exception)


def test_cli_negative_feed_margin_is_a_clean_error(tmp_path):
    r = _cli(tmp_path, "labels", json.dumps({"62x29": {"feed_margin": -1}}))
    assert isinstance(r.exception, SystemExit), repr(r.exception)


@pytest.mark.parametrize("kind", ["labels", "models"])
def test_cli_override_file_holding_a_list_is_a_clean_error(kind, tmp_path):
    r = _cli(tmp_path, kind, json.dumps(["QL-810W"]))
    assert isinstance(r.exception, SystemExit), repr(r.exception)


# --- caller options ------------------------------------------------------------------


@pytest.mark.parametrize(
    "kw",
    [
        {"offset_x": "5"},
        {"offset_x": True},
        {"rotate": None},
        {"rotate": 45},
        {"rotate": True},
        {"rotate": 90.0},
    ],
)
def test_bad_option_is_a_value_error(kw):
    with pytest.raises(ValueError):
        convert(
            BrotherQLRaster("QL-810W"), [Image.new("L", (600, 50), 255)], "62", **kw
        )


def test_rotation_given_as_text_is_read_as_degrees():
    im = Image.new("L", (50, 600), 255)
    as_text = convert(BrotherQLRaster("QL-810W"), [im], "62", rotate="90")
    as_int = convert(BrotherQLRaster("QL-810W"), [im], "62", rotate=90)
    assert as_text == as_int
