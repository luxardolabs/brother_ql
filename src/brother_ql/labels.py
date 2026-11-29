"""Label specifications and management.

The definitions bundled in ``config/labels.json`` are the starting point. Callers
extend or override them explicitly::

    from brother_ql.labels import load_labels_from, register_label

    load_labels_from("my_labels.json")   # merged over the bundled set
    register_label(my_spec)              # or build one in code

Without writing code, point ``BROTHER_QL_LABELS`` at one or more JSON files
(``os.pathsep``-separated, applied left to right).

Definitions merge BY IDENTIFIER: an entry for ``62x29`` changes only the fields it
names and leaves the rest of the bundled entry intact, while identifiers nobody
mentions stay available. Nothing is read from the home directory or /etc, and
nothing is read at import — the first lookup loads.

Copyright (C) 2025 Luxardo Labs
Licensed under GPL-3.0-or-later
"""

import json
import logging
import os
from dataclasses import dataclass, replace
from enum import Enum
from pathlib import Path
from typing import Any

from brother_ql.models import canonical_model_name

logger = logging.getLogger(__name__)

#: Environment variable naming extra label JSON files, merged over the bundled set.
LABELS_ENV_VAR = "BROTHER_QL_LABELS"

_BUNDLED_LABELS = Path(__file__).parent / "config" / "labels.json"


class LabelKind(Enum):
    """Type of label."""

    DIE_CUT = "die-cut"
    ENDLESS = "endless"
    ROUND_DIE_CUT = "round-die-cut"
    PTOUCH_ENDLESS = "ptouch-endless"


_KIND_BY_NAME = {kind.value: kind for kind in LabelKind}


@dataclass(frozen=True)
class LabelSpec:
    """Complete specification for a label type."""

    identifier: str
    name: str
    width_mm: float
    height_mm: float | None
    kind: LabelKind
    printable_width: int
    printable_height: int | None
    total_width: int
    total_height: int | None
    right_margin_dots: int = 0
    feed_margin: int = 35
    restricted_to_models: list[str] | None = None

    def __post_init__(self) -> None:
        """Refuse a label the printer cannot be given, wherever it was defined.

        A zero width, or a die-cut label with no printable height, otherwise fails
        deep inside convert() with a ZeroDivisionError or TypeError that reaches a CLI
        user as a traceback.
        """
        if self.printable_width <= 0:
            raise ValueError(
                f"Label {self.identifier!r}: printable_width must be positive"
            )
        if not self.is_endless and (
            self.printable_height is None or self.printable_height <= 0
        ):
            raise ValueError(
                f"Label {self.identifier!r}: a {self.kind.value} label needs a "
                "positive printable_height"
            )

    @property
    def dots_printable(self) -> tuple[int, int]:
        """Legacy property for compatibility."""
        return (self.printable_width, self.printable_height or 0)

    @property
    def dots_total(self) -> tuple[int, int]:
        """Legacy property for compatibility."""
        return (self.total_width, self.total_height or 0)

    @property
    def tape_size(self) -> tuple[float, float | None]:
        """Get tape size in mm."""
        return (self.width_mm, self.height_mm)

    def allows_model(self, model_name: str) -> bool:
        """Whether this label prints on `model_name`, in any case or with `_`."""
        if not self.restricted_to_models:
            return True
        wanted = canonical_model_name(model_name)
        return any(canonical_model_name(m) == wanted for m in self.restricted_to_models)

    @property
    def is_endless(self) -> bool:
        """Check if this is an endless label."""
        return self.kind in (LabelKind.ENDLESS, LabelKind.PTOUCH_ENDLESS)


_labels: dict[str, LabelSpec] | None = None


def _spec_from_json(
    label_id: str, raw: dict[str, Any], base: LabelSpec | None
) -> LabelSpec:
    """Convert one JSON entry to a LabelSpec, overlaying `base` when it exists.

    Only the keys present in `raw` are applied, so an override can name a single
    field. Without a `base` the entry is new and must carry the fields that have
    no sensible default.
    """
    if not isinstance(raw, dict):
        raise ValueError("a label entry must be an object")
    # A misspelt key ("feed_margni") would be skipped and the override never applied.
    unknown = sorted(set(raw) - _LABEL_KEYS)
    if unknown:
        raise ValueError(f"unknown key(s) {unknown}; use {sorted(_LABEL_KEYS)}")

    fields: dict[str, Any] = {}
    if "name" in raw:
        fields["name"] = str(raw["name"])
    if "width_mm" in raw:
        fields["width_mm"] = _millimetres(raw["width_mm"], "width_mm")
    if "height_mm" in raw:
        fields["height_mm"] = (
            _millimetres(raw["height_mm"], "height_mm") if raw["height_mm"] else None
        )
    if "kind" in raw:
        # An unknown kind ("Endless") is refused: read as die-cut, it fails much later
        # with a TypeError on the missing printable height.
        if raw["kind"] not in _KIND_BY_NAME:
            raise ValueError(
                f"unknown kind {raw['kind']!r}; use one of {sorted(_KIND_BY_NAME)}"
            )
        fields["kind"] = _KIND_BY_NAME[raw["kind"]]
    for key in _DOT_KEYS:
        if key in raw:
            value = raw[key]
            nullable = key in _NULLABLE_DOT_KEYS
            fields[key] = None if nullable and not value else _dots(value, key)
    if "restricted_to_models" in raw:
        restricted = raw["restricted_to_models"]
        if restricted is not None and (
            not isinstance(restricted, list)
            or not all(isinstance(m, str) for m in restricted)
        ):
            raise ValueError("restricted_to_models must be a list of model names")
        fields["restricted_to_models"] = (
            [canonical_model_name(m) for m in restricted] if restricted else None
        )

    if base is not None:
        return replace(base, **fields)

    return LabelSpec(
        identifier=label_id,
        name=fields.get("name", label_id),
        width_mm=fields["width_mm"],
        height_mm=fields.get("height_mm"),
        kind=fields.get("kind", LabelKind.DIE_CUT),
        printable_width=fields["printable_width"],
        printable_height=fields.get("printable_height"),
        total_width=fields.get("total_width", fields["printable_width"]),
        total_height=fields.get("total_height"),
        right_margin_dots=fields.get("right_margin_dots", 0),
        feed_margin=fields.get("feed_margin", 35),
        restricted_to_models=fields.get("restricted_to_models"),
    )


_DOT_KEYS = (
    "printable_width",
    "printable_height",
    "total_width",
    "total_height",
    "right_margin_dots",
    "feed_margin",
)
_NULLABLE_DOT_KEYS = ("printable_height", "total_height")
_LABEL_KEYS = frozenset(
    {"name", "comment", "width_mm", "height_mm", "kind", "restricted_to_models"}
    | set(_DOT_KEYS)
)

# The raster commands carry dot counts in two bytes (the feed margin is ESC i d n1 n2).
_MAX_DOTS = 0xFFFF


def _dots(value: object, key: str) -> int:
    """A count of dots: a whole number from 0 to 65535, never a bool or a string."""
    if isinstance(value, bool) or not isinstance(value, int):
        raise ValueError(f"{key} must be a whole number of dots, not {value!r}")
    if not 0 <= value <= _MAX_DOTS:
        raise ValueError(f"{key} must be 0 to {_MAX_DOTS} dots, not {value}")
    return value


# The media width and length are one byte each in the print information command
# (ESC i z), in whole millimetres.
_MAX_MM = 255


def _millimetres(value: object, key: str) -> float:
    """A length in millimetres, above 0 and at most 255 (JSON's 1e999 is infinity)."""
    if (
        isinstance(value, bool)
        or not isinstance(value, int | float)
        or not 0 < value <= _MAX_MM
    ):
        raise ValueError(
            f"{key} must be a number of millimetres above 0 and at most {_MAX_MM}, "
            f"not {value!r}"
        )
    return float(value)


def _merge_file(path: Path, into: dict[str, LabelSpec]) -> None:
    """Merge one JSON file of label definitions into `into`, keyed by identifier.

    The file is applied whole or not at all: a refused entry leaves `into` as it was.
    """
    try:
        with open(path) as f:
            data = json.load(f)
    except json.JSONDecodeError as exc:
        raise ValueError(f"{path} is not valid JSON") from exc
    if not isinstance(data, dict):
        raise ValueError(f"{path} must hold an object of label definitions")

    merged = dict(into)
    for label_id, raw in data.items():
        try:
            merged[label_id] = _spec_from_json(label_id, raw, merged.get(label_id))
        except (AttributeError, KeyError, TypeError, ValueError) as exc:
            # Naming the file and the entry is the whole value here: the caller has
            # to know WHICH definition to fix, and a skipped entry would resurface
            # later as a misleading "Unknown label identifier".
            raise ValueError(
                f"Malformed label entry {label_id!r} in {path}: {exc}"
            ) from exc
    into.clear()
    into.update(merged)

    logger.debug("Loaded %d label definition(s) from %s", len(data), path)


def _env_paths() -> list[Path]:
    """The label files named by BROTHER_QL_LABELS, in the order given."""
    return [Path(p) for p in os.environ.get(LABELS_ENV_VAR, "").split(os.pathsep) if p]


def _registry() -> dict[str, LabelSpec]:
    """The live label set, loaded on first use from bundled + env-named files."""
    global _labels
    if _labels is None:
        labels: dict[str, LabelSpec] = {}
        _merge_file(_BUNDLED_LABELS, labels)
        for path in _env_paths():
            if not path.exists():
                raise FileNotFoundError(
                    f"{LABELS_ENV_VAR} names {path}, which is missing"
                )
            _merge_file(path, labels)
        _labels = labels
    return _labels


def load_labels_from(path: str | Path) -> None:
    """Merge a JSON file of label definitions over the current set."""
    _merge_file(Path(path), _registry())


def register_label(spec: LabelSpec) -> None:
    """Add or replace a single label definition programmatically."""
    _registry()[spec.identifier] = spec


def reset_labels() -> None:
    """Drop runtime additions; the next lookup reloads bundled + env-named files."""
    global _labels
    _labels = None


def all_labels() -> dict[str, LabelSpec]:
    """Every known label by identifier, as a copy (add via register_label)."""
    return dict(_registry())


def get_label(identifier: str) -> LabelSpec | None:
    """Get label specification by identifier."""
    return _registry().get(identifier)


def get_labels_for_model(model_name: str) -> list[LabelSpec]:
    """Get all labels compatible with a specific model."""
    return [label for label in _registry().values() if label.allows_model(model_name)]


def get_die_cut_labels() -> list[LabelSpec]:
    """Get all die-cut labels."""
    return [
        label
        for label in _registry().values()
        if label.kind in (LabelKind.DIE_CUT, LabelKind.ROUND_DIE_CUT)
    ]


def get_endless_labels() -> list[LabelSpec]:
    """Get all endless labels."""
    return [
        label
        for label in _registry().values()
        if label.kind in (LabelKind.ENDLESS, LabelKind.PTOUCH_ENDLESS)
    ]


def __getattr__(name: str) -> object:
    """Serve the legacy LABEL_SPECS mapping without loading it at import."""
    if name == "LABEL_SPECS":
        return all_labels()
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")
