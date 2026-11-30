"""Banded preparation: an image's last rows weigh what its first rows weigh.

A shrink in height must not weight the image's last rows more than their share: a 1-px
frame line at the image's bottom edge prints exactly as the same line at its top edge.

Each image is a white upload with a 1-px line on its first and last row (a frame, a
scan's edge): it reads the same from both ends, so its label must too.
"""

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


def _rows(data, tag):
    """The raster rows sent with one tag (b"\\x67\\x00" black, b"\\x77\\x02" red)."""
    out = []
    i = 0
    while True:
        i = data.find(tag, i)
        if i == -1:
            return out
        n = data[i + 2]
        out.append(data[i + 3 : i + 3 + n])
        i += 3 + n


def _framed(mode, w, h, ink):
    im = Image.new(mode, (w, h), "white")
    im.paste(ink, (0, 0, w, 1))
    im.paste(ink, (0, h - 1, w, h))
    return im


def _ends(rows):
    return any(rows[0]), any(rows[-1])


# --- controls: a height that is a whole number of blocks --------------------------


def test_control_frame_whose_rows_fill_blocks_prints_both_ends_alike():
    # 6000 x 4000 onto 62 mm: blocks of 4 rows, 1000 of them.
    data = convert(BrotherQLRaster("QL-810W"), [_framed("L", 6000, 4000, 0)], "62")
    first, last = _ends(_rows(data, b"\x67\x00"))
    assert first == last, f"first row ink {first}, last row ink {last}"


def test_control_unshrunk_frame_prints_both_ends():
    # Label-wide: no blocks; both lines print.
    data = convert(BrotherQLRaster("QL-810W"), [_framed("L", 696, 400, 0)], "62")
    assert _ends(_rows(data, b"\x67\x00")) == (True, True)


# --- the last block's few rows weighted as a whole block ----------------------------


@pytest.mark.parametrize(
    "w,h",
    [
        (6000, 4001),  # blocks of 4: the last holds 1 row
        (3000, 4003),  # blocks of 2: the last holds 1 row
        (4000, 6001),  # a portrait scan, blocks of 2
    ],
)
def test_frame_prints_its_bottom_line_as_it_prints_its_top_line(w, h):
    data = convert(BrotherQLRaster("QL-810W"), [_framed("L", w, h, 0)], "62")
    first, last = _ends(_rows(data, b"\x67\x00"))
    assert first == last, (
        f"{w}x{h}: first row ink {first}, last row ink {last}; the bottom 1-px line "
        "printed as a solid row"
    )


def test_red_frame_prints_its_bottom_line_as_it_prints_its_top_line():
    im = _framed("RGB", 6000, 4001, (255, 0, 0))
    data = convert(BrotherQLRaster("QL-810W"), [im], "62", red=True)
    first, last = _ends(_rows(data, b"\x77\x02"))
    assert first == last, f"first red row {first}, last red row {last}"


def _full_columns(rows):
    """Dot columns inked in every raster row."""
    full = None
    for row in rows:
        bits = int.from_bytes(row, "big")
        full = bits if full is None else full & bits
    return bin(full or 0).count("1")


def test_control_turned_frame_whose_rows_fill_blocks_prints_sides_alike():
    im = _framed("L", 6000, 4000, 0)
    data = convert(BrotherQLRaster("QL-810W"), [im], "62", rotate=90)
    assert _full_columns(_rows(data, b"\x67\x00")) in (0, 2)


def test_turned_frame_prints_its_two_sides_alike():
    # Turned by 90, the image's first and last rows are the label's two long edges.
    im = _framed("L", 6000, 4001, 0)
    data = convert(BrotherQLRaster("QL-810W"), [im], "62", rotate=90)
    full = _full_columns(_rows(data, b"\x67\x00"))
    assert full in (0, 2), f"{full} edge printed as a solid line along the label"
