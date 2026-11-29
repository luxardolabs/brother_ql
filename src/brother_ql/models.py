"""Printer model specifications and management.

The definitions bundled in ``config/models.json`` are the starting point. Callers
extend or override them explicitly::

    from brother_ql.models import load_models_from, register_model

    load_models_from("my_models.json")   # merged over the bundled set
    register_model(my_spec)              # or build one in code

Without writing code, point ``BROTHER_QL_MODELS`` at one or more JSON files
(``os.pathsep``-separated, applied left to right).

Definitions merge BY IDENTIFIER, which is what makes a positioning override a
two-line file: an entry for ``QL-810W`` naming only ``positioning`` keeps every
other field of the bundled model. Nothing is read from the home directory or
/etc, and nothing is read at import — the first lookup loads.

Copyright (C) 2025 Luxardo Labs
Licensed under GPL-3.0-or-later
"""

import json
import logging
import os
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any

from brother_ql.constants import DEFAULT_BYTES_PER_ROW

logger = logging.getLogger(__name__)

#: Environment variable naming extra model JSON files, merged over the bundled set.
MODELS_ENV_VAR = "BROTHER_QL_MODELS"

_BUNDLED_MODELS = Path(__file__).parent / "config" / "models.json"

_FLAG_FIELDS = (
    "has_cutting",
    "has_mode_setting",
    "has_expanded_mode",
    "has_compression",
    "has_two_color",
    "has_600_dpi",
)


@dataclass(frozen=True)
class PrinterModel:
    """Complete printer model specification."""

    name: str
    min_max_length_dots: tuple[int, int]
    bytes_per_row: int = DEFAULT_BYTES_PER_ROW
    additional_offset_r: int = 0

    # Feature flags
    has_cutting: bool = True
    has_mode_setting: bool = True
    has_expanded_mode: bool = True
    has_compression: bool = True
    has_two_color: bool = False
    has_600_dpi: bool = False

    # Positioning overrides (optional)
    positioning: dict[str, dict[str, int]] | None = None

    @property
    def identifier(self) -> str:
        """Get string identifier for compatibility."""
        return self.name

    @property
    def pixel_width(self) -> int:
        """Calculate pixel width from bytes per row."""
        return self.bytes_per_row * 8

    @property
    def is_two_color(self) -> bool:
        """Check if model supports red/black printing."""
        return self.has_two_color

    @property
    def is_wide_format(self) -> bool:
        """Check if this is a wide format model."""
        return self.bytes_per_row > DEFAULT_BYTES_PER_ROW


_models: dict[str, PrinterModel] | None = None


def _spec_from_json(
    model_id: str, raw: dict[str, Any], base: PrinterModel | None
) -> PrinterModel:
    """Convert one JSON entry to a PrinterModel, overlaying `base` when it exists.

    Only the keys present in `raw` are applied, so a positioning-only override
    keeps the bundled model's dimensions and capabilities.
    """
    if not isinstance(raw, dict):
        raise ValueError("a model entry must be an object")
    # A misspelt key would be skipped and the override never applied.
    unknown = sorted(set(raw) - _MODEL_KEYS)
    if unknown:
        raise ValueError(f"unknown key(s) {unknown}; use {sorted(_MODEL_KEYS)}")

    fields: dict[str, Any] = {}
    # get_model looks a model up by its canonical name (upper case, `-`), so the entry
    # is stored under that name; a `name` naming another model is refused, since the
    # entry could then never be found by either.
    if "name" in raw and canonical_model_name(str(raw["name"])) != model_id:
        raise ValueError(f"name {raw['name']!r} does not match its key")
    fields["name"] = model_id
    if "min_max_length_dots" in raw:
        lengths = raw["min_max_length_dots"]
        if not isinstance(lengths, list) or len(lengths) != 2:
            raise ValueError("min_max_length_dots must be [shortest, longest]")
        low = _count(lengths[0], "min_max_length_dots")
        high = _count(lengths[1], "min_max_length_dots")
        if not 0 < low <= high:
            raise ValueError(
                f"min_max_length_dots {lengths} must be 0 < shortest <= longest"
            )
        fields["min_max_length_dots"] = (low, high)
    if "bytes_per_row" in raw:
        fields["bytes_per_row"] = _count(raw["bytes_per_row"], "bytes_per_row")
        if fields["bytes_per_row"] == 0:
            raise ValueError("bytes_per_row must be positive")
    if "additional_offset_r" in raw:
        fields["additional_offset_r"] = _count(
            raw["additional_offset_r"], "additional_offset_r"
        )
    for flag in _FLAG_FIELDS:
        if flag in raw:
            # bool("false") is True: a flag is a JSON true or false, nothing else.
            if not isinstance(raw[flag], bool):
                raise ValueError(f"{flag} must be true or false, not {raw[flag]!r}")
            fields[flag] = raw[flag]
    if "positioning" in raw:
        fields["positioning"] = _positioning_from_json(raw["positioning"])

    if base is not None:
        return replace(base, **fields)

    return PrinterModel(
        name=fields["name"],
        min_max_length_dots=fields["min_max_length_dots"],
        bytes_per_row=fields.get("bytes_per_row", DEFAULT_BYTES_PER_ROW),
        additional_offset_r=fields.get("additional_offset_r", 0),
        has_cutting=fields.get("has_cutting", True),
        has_mode_setting=fields.get("has_mode_setting", True),
        has_expanded_mode=fields.get("has_expanded_mode", True),
        has_compression=fields.get("has_compression", True),
        has_two_color=fields.get("has_two_color", False),
        has_600_dpi=fields.get("has_600_dpi", False),
        positioning=fields.get("positioning"),
    )


def canonical_model_name(name: str) -> str:
    """The name a model is stored and looked up under: upper case, `-` for `_`."""
    return name.upper().replace("_", "-")


# standard_position is the one setting convert() reads; the others record the
# measurements it was taken from.
_POSITIONING_SETTINGS = frozenset(
    {
        "standard_position",
        "full_bleed_center",
        "physical_label_start",
        "physical_label_end",
        "physical_label_center",
    }
)


def _positioning_from_json(raw: object) -> dict[str, dict[str, int]]:
    """Positioning overrides as {label id: {setting: dots}}, refused when malformed.

    Read as-is, a string ("450") loads fine and fails later inside convert() with a
    TypeError that reaches the CLI user as a traceback.
    """
    if not isinstance(raw, dict):
        raise ValueError("positioning must map label ids to settings")
    result: dict[str, dict[str, int]] = {}
    for label_id, settings in raw.items():
        if not isinstance(settings, dict):
            raise ValueError(f"positioning for {label_id!r} must be an object")
        unknown = sorted(set(settings) - _POSITIONING_SETTINGS)
        if unknown:
            raise ValueError(
                f"positioning for {label_id!r}: unknown setting(s) {unknown}; "
                f"use {sorted(_POSITIONING_SETTINGS)}"
            )
        for key, value in settings.items():
            if isinstance(value, bool) or not isinstance(value, int):
                raise ValueError(
                    f"positioning {label_id!r} {key!r} must be a whole number of dots"
                )
        result[str(label_id)] = dict(settings)
    return result


_MODEL_KEYS = frozenset(
    {
        "name",
        "comment",
        "min_max_length_dots",
        "bytes_per_row",
        "additional_offset_r",
        "positioning",
    }
    | set(_FLAG_FIELDS)
)

# The raster commands carry dot counts in at most two bytes.
_MAX_COUNT = 0xFFFF


def _count(value: object, key: str) -> int:
    """A whole number from 0 to 65535, never a bool or a string."""
    if isinstance(value, bool) or not isinstance(value, int):
        raise ValueError(f"{key} must be a whole number, not {value!r}")
    if not 0 <= value <= _MAX_COUNT:
        raise ValueError(f"{key} must be 0 to {_MAX_COUNT}, not {value}")
    return value


def _merge_file(path: Path, into: dict[str, PrinterModel]) -> None:
    """Merge one JSON file of model definitions into `into`, keyed by identifier.

    The file is applied whole or not at all: a refused entry leaves `into` as it was.
    """
    try:
        with open(path) as f:
            data = json.load(f)
    except json.JSONDecodeError as exc:
        raise ValueError(f"{path} is not valid JSON") from exc
    if not isinstance(data, dict):
        raise ValueError(f"{path} must hold an object of model definitions")

    merged = dict(into)
    for key, raw in data.items():
        model_id = canonical_model_name(key)
        try:
            merged[model_id] = _spec_from_json(model_id, raw, merged.get(model_id))
        except (AttributeError, KeyError, TypeError, ValueError) as exc:
            # Naming the file and the entry is the whole value here: the caller has
            # to know WHICH definition to fix, and a skipped entry would resurface
            # later as a misleading "Unknown printer model".
            raise ValueError(
                f"Malformed model entry {model_id!r} in {path}: {exc}"
            ) from exc
    into.clear()
    into.update(merged)

    logger.debug("Loaded %d model definition(s) from %s", len(data), path)


def _env_paths() -> list[Path]:
    """The model files named by BROTHER_QL_MODELS, in the order given."""
    return [Path(p) for p in os.environ.get(MODELS_ENV_VAR, "").split(os.pathsep) if p]


def _registry() -> dict[str, PrinterModel]:
    """The live model set, loaded on first use from bundled + env-named files."""
    global _models
    if _models is None:
        models: dict[str, PrinterModel] = {}
        _merge_file(_BUNDLED_MODELS, models)
        for path in _env_paths():
            if not path.exists():
                raise FileNotFoundError(
                    f"{MODELS_ENV_VAR} names {path}, which is missing"
                )
            _merge_file(path, models)
        _models = models
    return _models


def load_models_from(path: str | Path) -> None:
    """Merge a JSON file of model definitions over the current set."""
    _merge_file(Path(path), _registry())


def register_model(spec: PrinterModel) -> None:
    """Add or replace a single model definition programmatically.

    Raises:
        ValueError: If the name is not canonical (upper case, `-`), so get_model
            could never find it
    """
    if spec.name != canonical_model_name(spec.name):
        raise ValueError(
            f"Model name {spec.name!r} must be {canonical_model_name(spec.name)!r}"
        )
    _registry()[spec.name] = spec


def reset_models() -> None:
    """Drop runtime additions; the next lookup reloads bundled + env-named files."""
    global _models
    _models = None


def all_models() -> dict[str, PrinterModel]:
    """Every known model by identifier, as a copy (add via register_model)."""
    return dict(_registry())


def get_model(identifier: str) -> PrinterModel | None:
    """Get a printer model by string identifier."""
    return _registry().get(canonical_model_name(identifier))


def get_two_color_models() -> list[PrinterModel]:
    """Get all models that support two-color printing."""
    return [m for m in _registry().values() if m.has_two_color]


def get_models_with_compression() -> list[PrinterModel]:
    """Get all models that support compression."""
    return [m for m in _registry().values() if m.has_compression]


def get_wide_format_models() -> list[PrinterModel]:
    """Get all wide format models."""
    return [m for m in _registry().values() if m.is_wide_format]


def __getattr__(name: str) -> object:
    """Serve the legacy PRINTER_MODELS mapping without loading it at import."""
    if name == "PRINTER_MODELS":
        return all_models()
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")
