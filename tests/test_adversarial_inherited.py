"""Adversarial reproductions against the inherited src/brother_ql/ (BROTHERQL-63).

Every test asserts the CORRECT behaviour; each one failed on the inherited code
before its fix. test_control_green is a normal label that converts cleanly.
"""

import io
import json

import pytest
from PIL import Image, ImageOps

from brother_ql import BrotherQLRaster, convert
from brother_ql.exceptions import BrotherQLError
from brother_ql.image_processing import load_image
from brother_ql.labels import get_label, load_labels_from, reset_labels
from brother_ql.models import get_model, load_models_from, reset_models


@pytest.fixture(autouse=True)
def _fresh_registries():
    reset_labels()
    reset_models()
    yield
    reset_labels()
    reset_models()


def _ql_rows(data: bytes) -> list[bytes]:
    """Raster rows of an uncompressed, one-colour QL job (`g 0x00 n` + n bytes)."""
    out = []
    i = data.find(b"\x67\x00")
    while i != -1 and data[i : i + 2] == b"\x67\x00":
        n = data[i + 2]
        out.append(data[i + 3 : i + 3 + n])
        i += 3 + n
    return out


def _dots(data: bytes) -> int:
    return sum(bin(b).count("1") for row in _ql_rows(data) for b in row)


def _span(row: bytes) -> tuple[int, int]:
    bits = "".join(f"{b:08b}" for b in row)
    return bits.find("1"), bits.rfind("1")


def _raster_number(data: bytes) -> int:
    i = data.find(b"\x1biz")
    return int.from_bytes(data[i + 7 : i + 11], "little")


# --- controls ---------------------------------------------------------------


def test_control_green():
    data = convert(BrotherQLRaster("QL-810W"), [Image.new("RGB", (696, 271), "white")], "62x29")
    assert _raster_number(data) == 271
    assert len(_ql_rows(data)) == 271
    assert _dots(data) == 0
    assert data.endswith(b"\x1a")


# --- 1. security: resource exhaustion from an uploaded image -----------------


class _Blowup(Exception):
    pass


def test_tall_thin_upload_is_refused_before_a_huge_resize(monkeypatch, tmp_path):
    # A 1.6 KB, 10 x 20000 px PNG. Endless scaling multiplies it by 69.6 to
    # 696 x 1,392,000 px (2.9 GB RGB); a 1 GiB container is OOM-killed (probe).
    path = tmp_path / "strip.png"
    Image.new("RGB", (10, 20000), "white").save(path)
    real_resize = Image.Image.resize

    def guarded(self, size, *a, **k):
        if size[0] * size[1] > Image.MAX_IMAGE_PIXELS:
            raise _Blowup(f"resize to {size} = {size[0] * size[1]} px")
        return real_resize(self, size, *a, **k)

    monkeypatch.setattr(Image.Image, "resize", guarded)
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [path], "62")


def test_decompression_bomb_warning_zone_is_refused(tmp_path):
    # 9500 x 9500 = 90.25M px: Pillow only WARNS between 89M and 179M px, and
    # load_image goes on to decode (and copy) it. A 144M px RGB PNG of 440 KB
    # peaks at 1029 MiB RSS through convert() (probe).
    path = tmp_path / "bomb.png"
    Image.new("1", (9500, 9500), 1).save(path)
    with pytest.raises(ValueError):
        load_image(path)


# --- 2. data integrity: silently wrong jobs ----------------------------------


def test_palette_png_transparent_background_prints_white():
    im = Image.new("P", (696, 271), 0)
    im.putpalette([0, 0, 0, 255, 255, 255] + [0] * 762)
    im.info["transparency"] = 0  # index 0 (black in the palette) is transparent
    buf = io.BytesIO()
    im.save(buf, "PNG")
    buf.seek(0)
    data = convert(BrotherQLRaster("QL-810W"), [Image.open(buf)], "62x29")
    assert _dots(data) == 0, f"{_dots(data)} of {720 * 271} dots printed black"


def test_cmyk_image_narrower_than_head_gets_white_margins():
    white = Image.new("CMYK", (600, 271), (0, 0, 0, 0))
    data = convert(BrotherQLRaster("QL-810W"), [white], "62x29")
    assert _dots(data) == 0, f"{_dots(data)} dots printed for an all-white image"


def test_16bit_grayscale_dark_ink_is_printed():
    # 16-bit grayscale (a scanner's PNG): ink at 3000/65535 is ~5% brightness.
    dark = Image.new("I;16", (720, 271), 3000)
    data = convert(BrotherQLRaster("QL-810W"), [dark], "62x29")
    assert _dots(data) == 720 * 271, f"only {_dots(data)} dots printed"


def test_16bit_grayscale_narrow_image_does_not_crash_with_typeerror():
    im = Image.new("I;16", (696, 271), 65535)
    try:
        convert(BrotherQLRaster("QL-810W"), [im], "62x29")
    except TypeError as exc:
        pytest.fail(f"TypeError escapes convert (CLI shows a traceback): {exc}")


def test_empty_image_list_is_refused():
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [], "62")


def test_600dpi_on_a_model_without_600dpi_is_refused():
    # QL-500: has_600_dpi false, no expanded mode, so ESC i K is never sent but the
    # rows are still doubled: 542 rows for a 271-row die-cut label.
    with pytest.raises((ValueError, BrotherQLError)):
        convert(
            BrotherQLRaster("QL-500"),
            [Image.new("L", (1392, 542), 255)],
            "62x29",
            dpi_600=True,
        )


def test_compression_does_not_leak_into_the_next_job():
    qlr = BrotherQLRaster("QL-810W")
    convert(qlr, [Image.new("L", (696, 271), 255)], "62x29", compress=True)
    qlr.data = b""
    data = convert(qlr, [Image.new("L", (696, 271), 255)], "62x29", compress=False)
    assert b"M\x02" not in data
    rows = _ql_rows(data)
    assert all(len(r) == 90 for r in rows), f"row length {len(rows[0])}, ESC @ reset the printer to uncompressed"


def test_endless_job_longer_than_the_model_maximum_is_refused():
    # QL-810W min_max_length_dots = [150, 11811] (1 m); nothing reads it.
    with pytest.raises(ValueError):
        convert(BrotherQLRaster("QL-810W"), [Image.new("L", (696, 12000), 255)], "62")


def test_pt12_on_pt_p750w_lands_on_the_tape_pins():
    # PT-P750W, 12 mm tape: 29 margin pins + 70 print pins + 29 margin pins.
    data = convert(BrotherQLRaster("PT-P750W"), [Image.new("L", (70, 10), 0)], "pt12")
    idx = data.find(b"\x47", data.find(b"\x1bid"))
    n = data[idx + 1] + 256 * data[idx + 2]
    assert _span(data[idx + 3 : idx + 3 + n]) == (29, 98)


def test_ql1050_endless_uses_the_model_offset_like_die_cut():
    endless = convert(BrotherQLRaster("QL-1050"), [Image.new("L", (696, 10), 0)], "62")
    die_cut = convert(BrotherQLRaster("QL-1050"), [Image.new("L", (696, 271), 0)], "62x29")
    assert _span(_ql_rows(endless)[0]) == _span(_ql_rows(die_cut)[0])


def test_exif_orientation_is_honoured(tmp_path):
    im = Image.new("L", (696, 271), 255)
    im.paste(0, (0, 0, 100, 50))  # ink in the stored top-left corner
    exif = Image.Exif()
    exif[0x0112] = 3  # rotate 180 to display
    path = tmp_path / "photo.jpg"
    im.save(path, "JPEG", exif=exif, quality=100)
    expected = convert(
        BrotherQLRaster("QL-810W"),
        [ImageOps.exif_transpose(Image.open(path))],
        "62x29",
    )
    assert convert(BrotherQLRaster("QL-810W"), [path], "62x29") == expected


def test_threshold_outside_0_to_100_is_refused():
    # --threshold 150 turns an all-white image into a solid black label.
    with pytest.raises(ValueError):
        convert(
            BrotherQLRaster("QL-810W"),
            [Image.new("L", (696, 271), 255)],
            "62x29",
            threshold=150,
        )


# --- 3. user override files: fail at load, not late or silently ---------------


def test_label_kind_typo_is_refused_at_load(tmp_path):
    path = tmp_path / "labels.json"
    path.write_text(json.dumps({"my62": {"width_mm": 62, "printable_width": 696, "kind": "Endless"}}))
    with pytest.raises(ValueError):
        load_labels_from(path)
    assert get_label("my62") is None


def test_lowercase_model_key_is_reachable_or_refused(tmp_path):
    path = tmp_path / "models.json"
    path.write_text(
        json.dumps({"ql-1110nwb": {"name": "QL-1110NWB", "min_max_length_dots": [150, 35433], "bytes_per_row": 162}})
    )
    try:
        load_models_from(path)
    except ValueError:
        return
    assert get_model("QL-1110NWB") is not None, "loaded silently, unreachable by any spelling"


def test_malformed_positioning_is_refused_at_load(tmp_path):
    path = tmp_path / "models.json"
    path.write_text(json.dumps({"QL-810W": {"positioning": {"23x23": {"standard_position": "450"}}}}))
    with pytest.raises(ValueError):
        load_models_from(path)
