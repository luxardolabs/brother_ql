"""Image processing utilities for label generation.

This module provides image manipulation functions including loading,
rotation, resizing, dithering, and color separation for red/black printing.

Copyright (C) 2025 Luxardo Labs
Licensed under GPL-3.0-or-later
"""

import logging
from collections.abc import Callable
from pathlib import Path

from PIL import Image, ImageChops, ImageMath, ImageOps

logger = logging.getLogger(__name__)


def filtered_hsv(
    im: Image.Image,
    filter_h: Callable[[int], int],
    filter_s: Callable[[int], int],
    filter_v: Callable[[int], int],
    default_col: tuple[int, int, int] = (255, 255, 255),
) -> Image.Image:
    """Filter image by HSV values to extract specific colors."""
    hsv_im = im.convert("HSV")
    H, S, V = 0, 1, 2
    hsv = hsv_im.split()
    mask_h = hsv[H].point(filter_h)
    mask_s = hsv[S].point(filter_s)
    mask_v = hsv[V].point(filter_v)

    # Each mask is a single-band "L" image, so tobytes() is one byte per pixel — the same
    # values getdata() yielded, without the API Pillow removes in 14.
    Mdat = [
        255 if (h and s and v) else 0
        for h, s, v in zip(
            mask_h.tobytes(), mask_s.tobytes(), mask_v.tobytes(), strict=True
        )
    ]

    mask = Image.new("L", im.size)
    mask.putdata(Mdat)

    im_result = Image.new("RGB", im.size, default_col)
    im_result.paste(im, mask=mask)
    return im_result


def load_image(image: Image.Image | str | Path) -> Image.Image:
    """
    Load image from various sources.

    Args:
        image: PIL Image, filename string, or Path object

    Returns:
        PIL Image object

    Raises:
        ValueError: If image cannot be loaded
    """
    if isinstance(image, Image.Image):
        # The caller's own image is used as given: an EXIF orientation on it may
        # already have been applied by the caller (`im.rotate(180)` keeps the tag).
        # Its size is known before its pixels are read, so a lazily opened upload is
        # refused before it is decoded, as a path is.
        _check_pixels(image)
        # A lazily opened file still holds its undecoded tiles; decoding one in a
        # format outside IMAGE_FORMATS (EPS runs Ghostscript) is refused here too.
        if getattr(image, "tile", None) and image.format not in IMAGE_FORMATS:
            raise ValueError(
                f"Image format {image.format} is not one of {', '.join(IMAGE_FORMATS)}"
            )
        # Decoded here, so a truncated or corrupt upload is refused as a path is.
        try:
            image.load()
        except (OSError, SyntaxError) as e:
            raise ValueError(f"Cannot decode image: {e}") from e
        return image

    try:
        # Pillow identifies a file by its content, not its name, so an upload saved as
        # .png may be PostScript, which Pillow decodes by running Ghostscript. Only
        # raster formats a label is drawn in are opened.
        with Image.open(image, formats=_openers()) as opened:
            _check_pixels(opened)
            # Image.open() is lazy and holds the file open until someone closes the
            # image, which convert() never does. load() decodes the pixels, so the
            # file closes here.
            opened.load()
            # The EXIF orientation says how the image is meant to be seen: a phone
            # photo stored sideways or upside down prints as displayed. In place, so
            # a large photo is not held twice.
            ImageOps.exif_transpose(opened, in_place=True)
            return opened
    except (Image.DecompressionBombError, Image.DecompressionBombWarning) as e:
        raise ValueError(f"Image too large to be a label: {e}") from e
    except ValueError:
        raise
    except Exception as e:
        raise ValueError(
            f"Cannot load image. Expected PIL Image, filename, or Path object. Got: {type(image)}"
        ) from e


#: The file formats load_image opens: raster formats, each decoded by Pillow itself.
#: MPO is a JPEG carrying more pictures (phones and cameras write it), read by the JPEG
#: decoder.
IMAGE_FORMATS = ("PNG", "JPEG", "MPO", "GIF", "BMP", "TIFF", "WEBP", "PPM")


def _openers() -> list[str]:
    """IMAGE_FORMATS as Image.open() names its openers.

    Image.open() refuses a name with no opener of its own: Pillow's JPEG opener reads
    MPO files and registers no "MPO" opener.
    """
    Image.init()
    return [name for name in IMAGE_FORMATS if name in Image.OPEN]


def _check_pixels(im: Image.Image) -> None:
    """Refuse an empty image, or one over Pillow's MAX_IMAGE_PIXELS, before its pixels
    are read.

    Pillow itself only WARNS between MAX_IMAGE_PIXELS and twice that, then decodes; an
    image that large is never a label. An image with no width or height has nothing to
    scale to the label.
    """
    if im.size[0] <= 0 or im.size[1] <= 0:
        raise ValueError(f"Image is empty: {im.size[0]}x{im.size[1]} pixels")
    limit = Image.MAX_IMAGE_PIXELS
    if limit and im.size[0] * im.size[1] > limit:
        raise ValueError(
            f"Image too large to be a label: {im.size[0]}x{im.size[1]} pixels "
            f"is over {limit}"
        )


def prepare_image_mode(
    im: Image.Image, red: bool = False, scale: float | None = None
) -> Image.Image:
    """
    Prepare image mode for processing.

    Args:
        im: Input image
        red: Whether red/black printing is enabled
        scale: The factor that brings the image's values to 0-255 (value_scale); read
            from the image when not given. A band of a larger image is given the
            whole image's answer, so every band is scaled alike.

    Returns:
        Image in mode "1" or "L", or "RGB" when printing red, so the rest of the
        pipeline (white canvas fills, thresholds) reads its values as 8-bit brightness
    """
    if scale is None:
        scale = value_scale(im)
    if scale != 1:
        key = im.info.get("transparency")
        wide = im if im.mode == "F" else im.convert("I")
        im = wide.point(lambda v: v * scale).convert("L")
        # A 16-bit colour key matches the unscaled pixels, so the mask is taken from
        # them and the scaled image carries it as alpha.
        if isinstance(key, int) and wide.mode == "I":
            mask = ImageMath.lambda_eval(lambda a: (a["px"] != key) * 255, px=wide)
            im.putalpha(mask.convert("L"))
    elif im.mode in ("I", "F"):
        im = im.convert("L")

    # A transparent palette index or colour key (GIF, PNG tRNS) is background, not ink.
    if "transparency" in im.info and im.mode in ("1", "P", "L", "RGB"):
        im = im.convert("RGBA")

    # Pillow converts premultiplied "La" only to "LA".
    if im.mode == "La":
        im = im.convert("LA")

    # Handle transparency
    if im.mode in ("LA", "PA", "RGBA", "RGBa"):
        # Place on a white background. The alpha band is the only copy taken: split()
        # would copy every band.
        if im.mode != "RGBA":
            im = im.convert("RGBA")
        bg = Image.new("RGB", im.size, (255, 255, 255))
        bg.paste(im, mask=im.getchannel("A"))
        im = bg
    # Handle palette images (GIF)
    elif im.mode == "P":
        im = im.convert("RGB" if red else "L")
    # CMYK, YCbCr, LAB, HSV: their "white" is not (255, 255, 255)
    elif im.mode not in ("1", "L", "RGB"):
        im = im.convert("RGB")

    # Handle grayscale when printing red
    if im.mode in ("1", "L") and red:
        im = im.convert("RGB")
    # Black-only printing reads brightness alone: one byte a pixel, not three.
    elif im.mode == "RGB" and not red:
        im = im.convert("L")

    return im


_WIDE_INT_MODES = ("I;16", "I;16L", "I;16B", "I;16N")


def value_scale(im: Image.Image) -> float:
    """The factor prepare_image_mode multiplies `im`'s values by to read them as 0-255.

    16-bit integer grayscale (a scanner's PNG) runs 0-65535, and a plain convert("L")
    clips it at 255, so all but the darkest ink would turn white: it is divided by 257.
    Mode "I" is also what ImageMath and L.convert("I") make, holding 0-255, so it is
    scaled only when its values are wider than 8 bits. Floating-point grayscale (a
    32-bit TIFF) holding 0.0-1.0 is multiplied by 255. Everything else is 1.
    """
    if im.mode in _WIDE_INT_MODES or (im.mode == "I" and _band_max(im) > 255):
        return 1 / 257
    if im.mode == "F":
        finite = _finite_range(im)
        if finite is not None and finite[0] >= 0 and finite[1] <= 1:
            return 255
    return 1


# Above any finite 32-bit float: a pixel beyond it is infinite.
_FLOAT_MAX = 3.0e38

# Pixels read at a time by _finite_range, so its copies stay small.
_RANGE_BAND_PIXELS = 1 << 20


def _finite_range(im: Image.Image) -> tuple[float, float] | None:
    """The lowest and highest finite values of a mode "F" image, or None if it has none.

    getextrema() starts from the first pixel and compares with < and >, so one NaN
    there makes both ends NaN, and an infinity is an end. NaN and infinite pixels
    (a float TIFF's no-data) are set past the other end before each band is read.
    """
    low = high = None
    rows = max(1, _RANGE_BAND_PIXELS // im.width)
    for top in range(0, im.height, rows):
        band = im.crop((0, top, im.width, min(top + rows, im.height)))
        odd = ImageMath.lambda_eval(
            lambda a: ((a["x"] != a["x"]) + (abs(a["x"]) > _FLOAT_MAX)) * 255, x=band
        ).convert("L")
        for_low, for_high = band.copy(), band
        for_low.paste(_FLOAT_MAX, mask=odd)
        for_high.paste(-_FLOAT_MAX, mask=odd)
        band_low = _extreme(for_low, 0)
        band_high = _extreme(for_high, 1)
        if band_low <= band_high:
            low = band_low if low is None else min(low, band_low)
            high = band_high if high is None else max(high, band_high)
    if low is None or high is None:
        return None
    return (low, high)


def _extreme(im: Image.Image, end: int) -> float:
    """getextrema()'s low (end 0) or high (end 1) of a single-band image."""
    value = im.getextrema()[end]
    if isinstance(value, tuple):
        raise ValueError(f"Expected a single-band image, got mode {im.mode}")
    return float(value)


def _band_max(im: Image.Image) -> float:
    """The largest value in a single-band image.

    getextrema() gives (min, max) for one band and a (min, max) pair per band for
    several, so a multi-band image is refused rather than misread.
    """
    extrema = im.getextrema()
    high = extrema[1]
    if isinstance(high, tuple):
        raise ValueError(f"Expected a single-band image, got mode {im.mode}")
    return high


def rotate_image(
    im: Image.Image, rotate: str | int, expected_size: tuple[int, int]
) -> Image.Image:
    """
    Handle image rotation.

    Args:
        im: Input image
        rotate: 'auto' or rotation angle in degrees
        expected_size: Expected (width, height) for auto-rotation

    Returns:
        Rotated image
    """
    if rotate == "auto":
        # Auto-rotate if image dimensions are swapped
        if im.size[0] == expected_size[1] and im.size[1] == expected_size[0]:
            return im.rotate(90, expand=True)
    elif rotate != 0:
        return im.rotate(float(rotate), expand=True)

    return im


def process_monochrome(im: Image.Image, dither: bool, threshold: int) -> Image.Image:
    """
    Convert image to monochrome (black and white).

    Args:
        im: Input image
        dither: Whether to use dithering
        threshold: Threshold value (0-255) for B/W conversion

    Returns:
        Monochrome image
    """
    # Convert to grayscale
    if im.mode != "L":
        im = im.convert("L")

    # Invert (white background to black background for thermal printing)
    im = ImageOps.invert(im)

    # Convert to 1-bit
    if dither:
        im = im.convert("1", dither=Image.Dither.FLOYDSTEINBERG)
    else:
        im = im.point(lambda x: 0 if x < threshold else 255, mode="1")

    return im


def process_red_black(
    im: Image.Image, threshold: int
) -> tuple[Image.Image, Image.Image]:
    """
    Process image for red/black printing.

    Args:
        im: Input RGB image
        threshold: Threshold value for black/white conversion

    Returns:
        Tuple of (black_image, red_image)
    """

    # Extract red channel
    def filter_h_red(h: int) -> int:
        return 255 if (h < 40 or h > 210) else 0

    def filter_s_red(s: int) -> int:
        return 255 if s > 100 else 0

    def filter_v_red(v: int) -> int:
        return 255 if v > 80 else 0

    red_im = filtered_hsv(im, filter_h_red, filter_s_red, filter_v_red)
    red_im = red_im.convert("L")
    red_im = ImageOps.invert(red_im)
    red_im = red_im.point(lambda x: 0 if x < threshold else 255, mode="1")

    # Extract black channel
    def filter_v_black(v: int) -> int:
        return 255 if v < 80 else 0

    black_im = filtered_hsv(im, lambda h: 255, lambda s: 255, filter_v_black)
    black_im = black_im.convert("L")
    black_im = ImageOps.invert(black_im)
    black_im = black_im.point(lambda x: 0 if x < threshold else 255, mode="1")

    # Remove red pixels from black channel
    black_im = ImageChops.subtract(black_im, red_im)

    return black_im, red_im


def resize_image(
    im: Image.Image, target_size: tuple[int, int], dpi_600: bool = False
) -> Image.Image:
    """
    Resize image to target size.

    Args:
        im: Input image
        target_size: Target (width, height)
        dpi_600: Whether to adjust for 600 DPI mode

    Returns:
        Resized image
    """
    # At 600 DPI the rows are twice as dense along the tape as across: the height is
    # scaled as if the width were doubled. One resample, straight to that size.
    width = target_size[0]
    across = width * 2 if dpi_600 else width
    height = int(im.size[1] * (across / im.size[0]))
    if im.size != (width, height):
        im = im.resize((width, height), Image.Resampling.LANCZOS)
        logger.info("Resized image to %sx%s", width, height)
    return im
