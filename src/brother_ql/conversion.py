"""Image to raster instruction conversion.

This module provides the main convert() function that transforms images
into Brother QL printer instructions. It handles all aspects of the
conversion process including image loading, processing, positioning,
and raster generation.

Example:
    Basic label printing::

        from brother_ql import BrotherQLRaster, convert
        from PIL import Image

        img = Image.new('RGB', (202, 202), 'white')
        qlr = BrotherQLRaster('QL-810W')
        instructions = convert(qlr, [img], '23x23')

        with open('/dev/usb/lp0', 'wb') as printer:
            printer.write(instructions)

    Photo printing with dithering::

        photo = Image.open('photo.jpg')
        instructions = convert(qlr, [photo], '62x100', dither=True)

Copyright (C) 2025 Luxardo Labs
Licensed under GPL-3.0-or-later
"""

import contextlib
import logging
from pathlib import Path
from typing import Any

from PIL import Image

from brother_ql.constants import DEFAULT_THRESHOLD_PERCENT
from brother_ql.enums import MediaType
from brother_ql.exceptions import BrotherQLUnsupportedCmd
from brother_ql.image_processing import (
    load_image,
    prepare_image_mode,
    process_monochrome,
    process_red_black,
    rotate_image,
    value_scale,
)
from brother_ql.label_positioning import (
    position_image_on_label,
    validate_image_dimensions,
)
from brother_ql.labels import LabelKind, get_label
from brother_ql.models import get_model
from brother_ql.raster import BrotherQLRaster

logger = logging.getLogger(__name__)


def convert(
    qlr: BrotherQLRaster,
    images: list[Image.Image | str | Path] | Image.Image | str | Path,
    label: str,
    **kwargs: Any,
) -> bytes:
    """
    Convert images to Brother QL raster instructions.

    This is the main entry point for image conversion. It orchestrates
    the entire process of loading, processing, positioning, and converting
    images to printer instructions.

    Args:
        qlr: BrotherQLRaster instance configured for target printer
        images: List of images to print (PIL Images, filenames, or Paths), or one
            of them alone
        label: Label identifier (e.g., '23x23', '62')
        **kwargs: Additional options

    All images are printed as one job: one page per image.

    Keyword Args:
        cut (bool|str): Where the cutter cuts (default: True). ``"each"`` (or
            ``True``) cuts after every label; ``"end"`` cuts once, after the last
            label of the job, so the labels stay joined; ``"none"`` (or
            ``False``) never cuts. A model with no cutter ignores it.
        dither (bool): Use dithering for grayscale (default: False)
        compress (bool): Enable compression if supported (default: False)
        red (bool): Enable red/black printing (default: False)
        rotate (str|int): Rotation angle or 'auto' (default: 'auto')
        dpi_600 (bool): Use 600 DPI mode if supported (default: False). The
            image is drawn at 600 DPI both ways: for a die-cut label, twice the
            printable width and height; for an endless one, its rows print at
            twice the density along the tape.
        hq (bool): High quality printing (default: True)
        threshold (float): B/W threshold percentage (default: 70)
        offset_x (int): Horizontal offset in pixels (default: 0)

    Returns:
        Bytes containing raster instructions ready to send to printer

    Raises:
        ValueError: If label or image specifications are invalid
        BrotherQLUnsupportedCmd: If feature not supported by printer model
    """
    # Parse options
    options = _parse_options(kwargs)

    # Get label and model specifications
    label_spec = get_label(label)
    if not label_spec:
        raise ValueError(f"Unknown label identifier: {label}")

    model_spec = get_model(qlr.model)
    if not model_spec:
        raise ValueError(f"Unknown printer model: {qlr.model}")

    # Validate compatibility
    _validate_compatibility(label_spec, model_spec, options)

    # Each image is one page of a single job (Brother's QL-800/810W/820NWB Raster
    # Command Reference v1.01, p. 5): every page but the last ends with 0x0C, the
    # last with 0x1A. A job with no page would initialise the printer and print
    # nothing.
    # A lone image or path is one page; iterating a path string would take its letters.
    if isinstance(images, Image.Image | str | Path):
        sources: list[Image.Image | str | Path] = [images]
    else:
        sources = list(images)
    if not sources:
        raise ValueError("No images to print")

    # Initialize printer
    _initialize_printer(qlr)

    for index, image_source in enumerate(sources):
        last_page = index == len(sources) - 1
        # Load and prepare image
        # No name holds the loaded image, so the gate can release it once shrunk.
        im = _bound_and_prepare(
            load_image(image_source), label_spec, model_spec, options
        )

        # Process based on label type
        if label_spec.is_endless:
            im = _process_endless(im, label_spec, model_spec, options)
        else:
            im = _process_die_cut(im, label_spec, model_spec, options)

        # Convert to monochrome or red/black
        if options["red"]:
            black_im, red_im = process_red_black(im, options["threshold"])
            _configure_and_print(
                qlr, label_spec, model_spec, black_im, red_im, options, last_page
            )
        else:
            im = process_monochrome(im, options["dither"], options["threshold"])
            _configure_and_print(
                qlr, label_spec, model_spec, im, None, options, last_page
            )

    return qlr.data


def _parse_options(kwargs: dict[str, Any]) -> dict[str, Any]:
    """Parse and validate conversion options."""
    options = {
        "cut": _parse_cut(kwargs.get("cut", True)),
        "dither": kwargs.get("dither", False),
        "compress": kwargs.get("compress", False),
        "red": kwargs.get("red", False),
        "rotate": kwargs.get("rotate", "auto"),
        "dpi_600": kwargs.get("dpi_600", False),
        "hq": kwargs.get("hq", True),
        "threshold": kwargs.get("threshold", DEFAULT_THRESHOLD_PERCENT),
        "offset_x": kwargs.get("offset_x", 0),
    }

    # A form or query string sends "false", which is truthy: only a real bool is read.
    for flag in _BOOL_OPTIONS:
        if not isinstance(options[flag], bool):
            raise ValueError(f"Invalid {flag}: {options[flag]!r}; use True or False")

    # Convert threshold from percentage to 0-255. Outside 0-100 it inverts the image
    # (150 prints a white image as a solid black label) or prints nothing.
    threshold = options["threshold"]
    if (
        isinstance(threshold, bool)
        or not isinstance(threshold, int | float)
        or not 0 <= threshold <= 100
    ):
        raise ValueError(f"Invalid threshold: {threshold!r}; use 0 to 100 (percent)")
    threshold_pct = 100.0 - threshold
    options["threshold"] = min(255, max(0, int(threshold_pct / 100.0 * 255)))

    rotate = options["rotate"]
    # Degrees given as text ("90", the CLI's and a form's spelling) are read as a number.
    # isdecimal, not isdigit: "²" is a digit that int() refuses.
    if isinstance(rotate, str) and rotate.lstrip("-").isdecimal():
        rotate = int(rotate)
    if rotate != "auto":
        if not _is_whole_number(rotate) or rotate not in (0, 90, 180, 270):
            raise ValueError(
                f"Invalid rotation: {rotate!r}; use 'auto', 0, 90, 180 or 270"
            )
        options["rotate"] = int(rotate)

    if not _is_whole_number(options["offset_x"]):
        raise ValueError(
            f"Invalid offset_x: {options['offset_x']!r}; use a whole number of dots"
        )

    return options


def _is_whole_number(value: object) -> bool:
    """An int, not a bool (which Python counts as one) and not a numeric string."""
    return isinstance(value, int) and not isinstance(value, bool)


_BOOL_OPTIONS = ("dither", "compress", "red", "dpi_600", "hq")

CUT_MODES = ("each", "end", "none")


def _parse_cut(value: object) -> str:
    """The cut mode for a `cut` option: True is "each", False is "none"."""
    if value is True:
        return "each"
    if value is False:
        return "none"
    if isinstance(value, str) and value in CUT_MODES:
        return value
    raise ValueError(
        f"Invalid cut: {value!r}; use True, False, 'each', 'end' or 'none'"
    )


def _validate_compatibility(
    label_spec: Any, model_spec: Any, options: dict[str, Any]
) -> None:
    """Validate that requested features are compatible."""
    # Check label restrictions
    if not label_spec.allows_model(model_spec.identifier):
        raise ValueError(
            f"Label {label_spec.identifier} not compatible with {model_spec.identifier}"
        )
    # A label wider than the head cannot be printed: refused before the image is read.
    if label_spec.printable_width > model_spec.pixel_width:
        raise ValueError(
            f"Label {label_spec.identifier} ({label_spec.printable_width} dots) is "
            f"wider than {model_spec.identifier}'s head ({model_spec.pixel_width} dots)"
        )

    # Check two-color support
    if options["red"] and not model_spec.has_two_color:
        raise BrotherQLUnsupportedCmd(
            f"Red/black printing not supported on {model_spec.identifier}"
        )

    # 600 DPI is a bit of the expanded mode command (ESC i K). A model without it would
    # be sent the doubled rows with no 600 DPI flag and print twice the length.
    if options["dpi_600"] and not model_spec.has_expanded_mode:
        raise BrotherQLUnsupportedCmd(
            f"600 DPI printing not supported on {model_spec.identifier}"
        )

    # Check compression support
    if options["compress"] and not model_spec.has_compression:
        logger.warning("Compression not supported on %s", model_spec.identifier)
        options["compress"] = False


def _bound_and_prepare(
    im: Image.Image, label_spec: Any, model_spec: Any, options: dict[str, Any]
) -> Image.Image:
    """The one size gate: every image is checked and bounded here, then prepared.

    Mode preparation makes full-size copies (an RGBA upload composited on white, a
    palette image expanded to RGBA), so it only ever sees a label-sized image. This
    runs right after loading and reads only the image's size until it has decided:

    - a die-cut label takes at most the head's width by the label's height (a rotation
      keeps the pixel count), so a larger image is refused, as it would be later;
    - an endless job's printed length is checked against the model's maximum, in the
      frame the explicit rotation gives, so an over-long upload is refused unread;
    - an endless image is prepared and resampled to the size it prints at (the
      label's width; at 600 DPI, twice the rows along the tape) a band at a time
      (`_prepare_in_bands`), whatever its width, so no copy of it is made whole.

    A die-cut image is at most the label's size and is prepared whole. The result is
    in the mode prepare_image_mode gives: "1" or "L", or "RGB" when printing red.
    """
    scale = 2 if options["dpi_600"] else 1
    width, height = im.size

    if not label_spec.is_endless:
        most = model_spec.pixel_width * scale * label_spec.printable_height * scale
        if width * height > most:
            raise ValueError(
                f"Image {width}x{height} is larger than label "
                f"{label_spec.identifier} can print"
            )
        return prepare_image_mode(im, options["red"])

    # The explicit rotation is applied later, to the bounded image; here the image is
    # measured as it will print.
    turned = options["rotate"] in (90, 270)
    across, along = (height, width) if turned else (width, height)

    # A band is at least one row of the image: a row wider than a band's budget could
    # not be prepared within it. No label is drawn from an image that wide.
    if width > BAND_PIXELS:
        raise ValueError(
            f"Image is {width} pixels wide; an endless label is drawn from at most "
            f"{BAND_PIXELS}"
        )

    target = label_spec.printable_width * scale
    # The rows it prints: its length scaled as its width is to the label's (to twice
    # the label's width at 600 DPI, so the rows are twice as dense along the tape).
    rows = along if across == target else max(1, int(along * (target / across)))
    max_rows = model_spec.min_max_length_dots[1] * scale
    if rows > max_rows:
        raise ValueError(
            f"Image prints {rows} dots long; {model_spec.identifier} prints at most "
            f"{max_rows} on endless tape"
        )

    label_width = label_spec.printable_width
    size = (rows, label_width) if turned else (label_width, rows)
    held = [im]
    del im
    return _prepare_in_bands(held, size, options["red"])


#: Pixels prepared and resampled at a time: a band's copies are all that is copied at
#: once, whatever the image's shape.
BAND_PIXELS = 1 << 20


def _prepare_in_bands(
    held: list[Image.Image], size: tuple[int, int], red: bool
) -> Image.Image:
    """Prepare an image and resample it to `size` with LANCZOS, a band of rows at a time.

    Each band is prepared first (prepare_image_mode: composited on white, palette and
    colour keys resolved, 16-bit scaled), so every mode is averaged as the brightness
    it prints as, and thin lines are kept. The width is resampled band by band (a
    width-only resample mixes pixels within a row only, so it is exact per band), then
    the height in one pass over the label-wide result. A shrink by a large factor first
    averages whole blocks of pixels, as Pillow's reducing_gap does, so the resample's
    filter spans a bounded number of source pixels. The image is taken out of `held`
    and released after the first pass: the caller passes the only reference, so the
    source and the second pass's copies are never in memory together.
    """
    im = held.pop()
    width, height = size
    lanczos = Image.Resampling.LANCZOS
    # How values are scaled to 8 bits is the whole image's answer, not each band's.
    scale = value_scale(im)

    # Every band prepares to the same mode; a 1-bit one would be resampled NEAREST, so
    # it is averaged as grayscale.
    mode = prepare_image_mode(im.crop((0, 0, im.width, 1)), red, scale).mode
    mode = "L" if mode == "1" else mode

    # A large shrink in height averages whole blocks of rows inside each band first:
    # a band holds a whole number of blocks, so the blocks are the same as the whole
    # image's. The label-wide image then holds one row per block, not per source row.
    rows_per_band = max(1, BAND_PIXELS // im.width)
    block = max(1, min(int(im.height / height / _GAP), rows_per_band))
    rows_per_band -= rows_per_band % block
    narrow = Image.new(mode, (width, -(-im.height // block)))
    for top in range(0, im.height, rows_per_band):
        band = im.crop((0, top, im.width, min(top + rows_per_band, im.height)))
        band = prepare_image_mode(band, red, scale).convert(mode)
        if block > 1:
            band = band.reduce((1, block))
        if band.width != width:
            band = band.resize((width, band.height), lanczos, reducing_gap=_GAP)
        narrow.paste(band, (0, top // block))
    del im, band

    if narrow.height == height:
        return narrow
    return narrow.resize((width, height), lanczos, reducing_gap=_GAP)


# A shrink beyond this factor averages blocks first; the LANCZOS filter then shrinks
# by at most this much, so its coefficients stay a small multiple of the output.
_GAP = 2.0


def _initialize_printer(qlr: BrotherQLRaster) -> None:
    """Initialize printer for printing."""
    # A model without the mode-setting command is already in raster mode, so skipping
    # the switch is correct rather than fatal. BrotherQLRaster only raises here when
    # exception_on_warning is set; by default it logs and returns.
    with contextlib.suppress(BrotherQLUnsupportedCmd):
        qlr.add_switch_mode()

    qlr.add_invalidate()
    qlr.add_initialize()

    with contextlib.suppress(BrotherQLUnsupportedCmd):
        qlr.add_switch_mode()


def _process_endless(
    im: Image.Image, label_spec: Any, model_spec: Any, options: dict[str, Any]
) -> Image.Image:
    """Process image for endless label."""
    # Rotate if needed
    if options["rotate"] != "auto" and options["rotate"] != 0:
        im = im.rotate(float(options["rotate"]), expand=True)

    # _bound_and_prepare checked the printed length and resampled the image to the
    # label's width, with the rows' density along the tape that 600 DPI doubles.

    # Position on device width if needed
    if im.size[0] < model_spec.pixel_width:
        im = position_image_on_label(
            im,
            model_spec.pixel_width,
            im.size[1],
            label_spec.printable_width,
            label_spec.right_margin_dots,
            model_spec.identifier,
            label_spec.identifier,
            options["offset_x"],
        )

    return im


def _process_die_cut(
    im: Image.Image, label_spec: Any, model_spec: Any, options: dict[str, Any]
) -> Image.Image:
    """Process image for die-cut label."""
    # At 600 DPI the image is drawn at 600 DPI both ways: twice the printable size. The
    # head prints 300 dots across, so its width is halved and its rows are kept.
    scale = 2 if options["dpi_600"] else 1
    expected_size = (
        label_spec.printable_width * scale,
        label_spec.printable_height * scale,
    )

    # Handle rotation
    im = rotate_image(im, options["rotate"], expected_size)

    # Validate dimensions (allow full-bleed)
    validate_image_dimensions(
        im, expected_size, model_spec.pixel_width * scale, allow_full_bleed=True
    )

    if options["dpi_600"]:
        im = im.resize((im.size[0] // 2, im.size[1]))

    # Position on label
    im = position_image_on_label(
        im,
        model_spec.pixel_width,
        expected_size[1],
        label_spec.printable_width,
        label_spec.right_margin_dots + model_spec.additional_offset_r,
        model_spec.identifier,
        label_spec.identifier,
        options["offset_x"],
    )

    return im


def _configure_and_print(
    qlr: BrotherQLRaster,
    label_spec: Any,
    model_spec: Any,
    black_im: Image.Image,
    red_im: Image.Image | None,
    options: dict[str, Any],
    last_page: bool,
) -> None:
    """Add one page: its control codes, its raster data and its print command.

    Brother's QL-800/810W/820NWB Raster Command Reference v1.01, p. 5: the control
    codes (dynamic command mode, print information, various mode, cut each, expanded
    mode, margin, compression) are sent at the start of every page. The status
    request is sent once, at the start of the job (p. 36, 5.1).
    """
    if qlr.page_number == 0:
        # Page 1: dynamic command mode was just switched by _initialize_printer.
        qlr.add_status_information()
    else:
        with contextlib.suppress(BrotherQLUnsupportedCmd):
            qlr.add_switch_mode()

    # Set media type
    if (
        label_spec.kind == LabelKind.DIE_CUT
        or label_spec.kind == LabelKind.ROUND_DIE_CUT
    ):
        qlr.mtype = MediaType.DIE_CUT_LABEL
    elif label_spec.kind == LabelKind.ENDLESS:
        qlr.mtype = MediaType.ENDLESS_LABEL
    elif label_spec.kind == LabelKind.PTOUCH_ENDLESS:
        qlr.mtype = MediaType.PTOUCH_ENDLESS

    # Set media dimensions (convert to int)
    qlr.mwidth = int(label_spec.width_mm)
    qlr.mlength = int(label_spec.height_mm or 0)

    # Print quality
    qlr.pquality = bool(options["hq"])
    qlr.add_media_and_quality(black_im.size[1])

    # Cutting: two separate switches (Raster Command Reference v1.01, p. 35). Auto cut
    # (ESC i M bit 6, with ESC i A n, p. 34) cuts after every n labels; cut at end
    # (ESC i K bit 3) cuts after the last page. The manual gives no dependency between
    # them, so "end" is auto cut off and cut at end on. A model with no cutter is sent
    # neither.
    cut = options["cut"] if model_spec.has_cutting else "none"
    if cut == "each":
        qlr.add_autocut(True)
        # Only use cut_every for endless labels; die-cut takes the default of 1.
        if label_spec.is_endless:
            qlr.add_cut_every(1)
    elif cut == "end":
        qlr.add_autocut(False)

    # Expanded mode settings
    with contextlib.suppress(BrotherQLUnsupportedCmd):
        qlr.dpi_600 = options["dpi_600"]
        qlr.cut_at_end = cut != "none"
        qlr.two_color_printing = bool(red_im)
        qlr.add_expanded_mode()

    # Margins
    qlr.add_margins(label_spec.feed_margin)

    # Compression
    if options["compress"]:
        with contextlib.suppress(BrotherQLUnsupportedCmd):
            qlr.add_compression(True)

    # Add raster data
    if red_im:
        qlr.add_raster_data(black_im, red_im)
    else:
        qlr.add_raster_data(black_im)

    # Print command: 0x0C between pages, 0x1A after the last (p. 7)
    qlr.add_print(last_page=last_page)
