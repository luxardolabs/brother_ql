"""Cut modes and multi-page jobs, read back from the raster stream a printer receives.

The stream is split into commands with Brother's QL-800/810W/820NWB Raster Command
Reference v1.01 (pp. 21-35), so a 0x0C or 0x1A byte inside raster data is never read
as a print command.

Copyright (C) 2025 Luxardo Labs
Licensed under GPL-3.0-or-later
"""

import hashlib
import logging

import pytest
from click.testing import CliRunner
from PIL import Image, ImageDraw

from brother_ql import BrotherQLRaster, convert
from brother_ql.cli import main

ESC_I = b"\x1b\x69"
# ESC i <letter>: the number of parameter bytes that follow
ESC_I_PARAMS = {b"a": 1, b"S": 0, b"z": 10, b"M": 1, b"A": 1, b"K": 1, b"d": 2}


def commands(data: bytes) -> list[tuple[str, bytes]]:
    """The job as (command, parameters), in order; raster rows as ("row", b"")."""
    out: list[tuple[str, bytes]] = []
    at = 0
    while at < len(data):
        byte = data[at : at + 1]
        if byte == b"\x00":
            end = at
            while end < len(data) and data[end] == 0:
                end += 1
            out.append(("invalidate", b""))
            at = end
        elif data[at : at + 2] == b"\x1b\x40":
            out.append(("ESC @", b""))
            at += 2
        elif data[at : at + 2] == ESC_I:
            letter = data[at + 2 : at + 3]
            n = ESC_I_PARAMS[letter]
            out.append((f"ESC i {letter.decode()}", data[at + 3 : at + 3 + n]))
            at += 3 + n
        elif byte == b"M":
            out.append(("M", data[at + 1 : at + 2]))
            at += 2
        elif byte in (b"g", b"w"):
            length = data[at + 2]
            out.append(("row", b""))
            at += 3 + length
        elif byte in (b"\x0c", b"\x1a"):
            out.append((byte.hex(), b""))
            at += 1
        else:
            raise AssertionError(f"unknown command byte {byte!r} at {at}")
    return out


def params(cmds: list[tuple[str, bytes]], name: str) -> list[bytes]:
    return [p for c, p in cmds if c == name]


def print_commands(cmds: list[tuple[str, bytes]]) -> list[str]:
    return [c for c, _ in cmds if c in ("0c", "1a")]


def page_bytes(cmds: list[tuple[str, bytes]]) -> list[int]:
    """The starting-page byte (n9) of every ESC i z."""
    return [p[8] for p in params(cmds, "ESC i z")]


def label_image(size: tuple[int, int]) -> Image.Image:
    """A fixed test label; the golden hashes below were made from this image."""
    img = Image.new("L", size, 255)
    d = ImageDraw.Draw(img)
    w, h = size
    d.rectangle((w // 8, h // 8, w // 2, h // 2), fill=0)
    d.line((0, h - 1, w - 1, 0), fill=0, width=3)
    return img


SQUARE = (202, 202)  # 23x23 printable area
ENDLESS = (696, 120)  # 62 mm endless, 120 rows


# --- cut="end": one job, one cut after the last label ---------------------------


def test_cut_at_end_on_three_die_cut_labels_is_one_job_cut_once():
    data = convert(
        BrotherQLRaster("QL-810W"), [label_image(SQUARE)] * 3, "23x23", cut="end"
    )
    cmds = commands(data)

    # Auto cut off on every page (ESC i M bit 6 clear), no "cut each n" sent.
    assert params(cmds, "ESC i M") == [b"\x00"] * 3
    assert params(cmds, "ESC i A") == []
    # Cut at end on (ESC i K bit 3).
    assert all(p[0] & 0x08 for p in params(cmds, "ESC i K"))
    assert len(params(cmds, "ESC i K")) == 3

    # Two form feeds between pages, one 0x1A as the very last byte.
    assert print_commands(cmds) == ["0c", "0c", "1a"]
    assert cmds[-1] == ("1a", b"")

    # Only page 1 is the starting page.
    assert page_bytes(cmds) == [0, 1, 1]


def test_every_page_carries_its_control_codes_and_the_status_request_is_sent_once():
    cmds = commands(
        convert(
            BrotherQLRaster("QL-810W"), [label_image(SQUARE)] * 3, "23x23", cut="end"
        )
    )
    names = [c for c, _ in cmds]
    assert names.count("ESC i S") == 1
    # Raster Command Reference p. 5: per page, dynamic command mode, print
    # information, various mode, expanded mode, margin.
    pages: list[list[str]] = [[]]
    for name in names:
        pages[-1].append(name)
        if name in ("0c", "1a"):
            pages.append([])
    pages = [p for p in pages if p]
    assert len(pages) == 3
    for page in pages[1:]:
        controls = [n for n in page if n.startswith("ESC i")]
        assert controls == ["ESC i a", "ESC i z", "ESC i M", "ESC i K", "ESC i d"]
    # Page 1: the job start's mode switch, then the status request.
    assert [n for n in pages[0] if n.startswith("ESC")] == [
        "ESC i a",
        "ESC @",
        "ESC i a",
        "ESC i S",
        "ESC i z",
        "ESC i M",
        "ESC i K",
        "ESC i d",
    ]


def test_cut_at_end_on_endless_tape_cuts_once_at_the_end():
    cmds = commands(
        convert(BrotherQLRaster("QL-810W"), [label_image(ENDLESS)] * 2, "62", cut="end")
    )
    assert params(cmds, "ESC i M") == [b"\x00"] * 2
    assert params(cmds, "ESC i A") == []
    assert all(p[0] & 0x08 for p in params(cmds, "ESC i K"))
    assert print_commands(cmds) == ["0c", "1a"]
    assert page_bytes(cmds) == [0, 1]


def test_cut_at_end_with_red_keeps_two_color_mode():
    img = Image.new("RGB", SQUARE, "white")
    cmds = commands(
        convert(BrotherQLRaster("QL-810W"), [img] * 2, "23x23", cut="end", red=True)
    )
    assert [p[0] for p in params(cmds, "ESC i K")] == [0x09, 0x09]
    assert print_commands(cmds) == ["0c", "1a"]


def test_cut_at_end_on_a_model_with_no_cutter_sends_no_cut_command(caplog):
    qlr = BrotherQLRaster("QL-500")
    qlr.exception_on_warning = True  # any cut command reaching the model would raise
    with caplog.at_level(logging.WARNING):
        data = convert(qlr, [label_image(ENDLESS)] * 2, "62", cut="end")
    cmds = commands(data)
    assert params(cmds, "ESC i M") == []
    assert params(cmds, "ESC i A") == []
    assert params(cmds, "ESC i K") == []
    assert print_commands(cmds) == ["0c", "1a"]
    assert not [r for r in caplog.records if "cut" in r.getMessage()]


# --- cut=True / "each": unchanged, every label cut -------------------------------


# sha256 of convert(BrotherQLRaster(model), [label_image(size)], label, **kw) at
# v2.0.3 (tag v2.0.3), made in python:3.14-slim from the tag's own src/.
GOLDEN_V2_0_3 = [
    (
        "QL-810W",
        "23x23",
        SQUARE,
        {"cut": True},
        19026,
        "f8f247a31a28070e1f8394d93f4d23507bfe40e21a4048d031b574a633325dd5",
    ),
    (
        "QL-810W",
        "62",
        ENDLESS,
        {"cut": True},
        11404,
        "f558a5fdafb144772613a0a23417b9144da91b4e937ad837e858f856930cb0ad",
    ),
    (
        "QL-810W",
        "23x23",
        SQUARE,
        {"cut": False},
        19022,
        "fbc091f91278c1136c7e6850f0d07fcbd65e6404397fec1be3157471fa8a715d",
    ),
    (
        "QL-570",
        "62",
        ENDLESS,
        {"cut": True, "compress": True},
        11396,
        "4bad2234b67267656870921835bfd5e520858ab084eace66ddfa074cb2376278",
    ),
    (
        "QL-500",
        "62",
        ENDLESS,
        {"cut": True},
        11384,
        "91788494c36f53deafc90a8539eabfcf261934984ab05d8b1f3b9ee4aa5794b7",
    ),
    (
        "QL-500",
        "62",
        ENDLESS,
        {"cut": False},
        11384,
        "91788494c36f53deafc90a8539eabfcf261934984ab05d8b1f3b9ee4aa5794b7",
    ),
]


@pytest.mark.parametrize(
    ("model", "label", "size", "kw", "length", "sha"), GOLDEN_V2_0_3
)
def test_one_label_is_byte_identical_to_v2_0_3(model, label, size, kw, length, sha):
    data = convert(BrotherQLRaster(model), [label_image(size)], label, **kw)
    assert len(data) == length
    assert hashlib.sha256(data).hexdigest() == sha


@pytest.mark.parametrize("cut", [True, "each"])
def test_cut_each_on_three_die_cut_labels_cuts_every_label(cut):
    cmds = commands(
        convert(BrotherQLRaster("QL-810W"), [label_image(SQUARE)] * 3, "23x23", cut=cut)
    )
    # Auto cut on for every page; die-cut takes the default "cut each 1 label".
    assert params(cmds, "ESC i M") == [b"\x40"] * 3
    assert params(cmds, "ESC i A") == []
    assert all(p[0] & 0x08 for p in params(cmds, "ESC i K"))
    assert print_commands(cmds) == ["0c", "0c", "1a"]
    assert page_bytes(cmds) == [0, 1, 1]


def test_cut_each_on_endless_tape_cuts_every_label():
    cmds = commands(
        convert(BrotherQLRaster("QL-810W"), [label_image(ENDLESS)] * 3, "62", cut=True)
    )
    assert params(cmds, "ESC i M") == [b"\x40"] * 3
    assert params(cmds, "ESC i A") == [b"\x01"] * 3


@pytest.mark.parametrize("cut", [False, "none"])
def test_no_cut_sends_neither_switch(cut):
    cmds = commands(
        convert(BrotherQLRaster("QL-810W"), [label_image(SQUARE)] * 2, "23x23", cut=cut)
    )
    assert params(cmds, "ESC i M") == []
    assert params(cmds, "ESC i A") == []
    assert [p[0] & 0x08 for p in params(cmds, "ESC i K")] == [0, 0]
    assert print_commands(cmds) == ["0c", "1a"]


@pytest.mark.parametrize("cut", ["End", "EACH", "", None, 0, 1, "yes"])
def test_an_unknown_cut_value_is_refused(cut):
    with pytest.raises(ValueError, match="Invalid cut"):
        convert(BrotherQLRaster("QL-810W"), [label_image(SQUARE)], "23x23", cut=cut)


def test_a_second_convert_on_the_same_raster_starts_a_new_job_at_page_one():
    qlr = BrotherQLRaster("QL-810W")
    convert(qlr, [label_image(SQUARE)] * 2, "23x23", cut="end")
    first = len(qlr.data)
    convert(qlr, [label_image(SQUARE)] * 2, "23x23", cut="end")
    assert page_bytes(commands(qlr.data[first:])) == [0, 1]


# --- raster primitives -----------------------------------------------------------


@pytest.mark.parametrize("n", [0, 256, -1, 1000, True, 1.0, "1"])
def test_cut_every_refuses_a_value_outside_1_to_255(n):
    qlr = BrotherQLRaster("QL-810W")
    with pytest.raises(ValueError, match="1 to 255"):
        qlr.add_cut_every(n)
    assert qlr.data == b""


@pytest.mark.parametrize("n", [1, 50, 255])
def test_cut_every_sends_its_value(n):
    qlr = BrotherQLRaster("QL-810W")
    qlr.add_cut_every(n)
    assert qlr.data == b"\x1b\x69\x41" + bytes([n])


def test_add_print_moves_the_page_on_and_initialize_resets_it():
    qlr = BrotherQLRaster("QL-810W")
    assert qlr.page_number == 0
    qlr.add_print(last_page=False)
    qlr.add_print(last_page=True)
    assert qlr.data == b"\x0c\x1a"
    assert qlr.page_number == 2
    qlr.add_initialize()
    assert qlr.page_number == 0


# --- CLI -------------------------------------------------------------------------


def _cli_convert(tmp_path, *flags):
    png = tmp_path / "label.png"
    label_image(SQUARE).save(png)
    out = tmp_path / "out.bin"
    args = ["--no-user-config", "convert", str(png), str(png), "--model", "QL-810W"]
    result = CliRunner().invoke(
        main, [*args, "--label", "23x23", "-o", str(out), *flags]
    )
    return result, out


def test_cli_cut_at_end(tmp_path):
    result, out = _cli_convert(tmp_path, "--cut-at-end")
    assert result.exit_code == 0, result.output
    cmds = commands(out.read_bytes())
    assert params(cmds, "ESC i M") == [b"\x00"] * 2
    assert print_commands(cmds) == ["0c", "1a"]


def test_cli_default_still_cuts_each_label(tmp_path):
    result, out = _cli_convert(tmp_path)
    assert result.exit_code == 0, result.output
    assert params(commands(out.read_bytes()), "ESC i M") == [b"\x40"] * 2


def test_cli_cut_at_end_with_no_cut_is_a_usage_error(tmp_path):
    result, out = _cli_convert(tmp_path, "--cut-at-end", "--no-cut")
    assert result.exit_code == 2
    assert "contradict" in result.output
    assert not out.exists()
