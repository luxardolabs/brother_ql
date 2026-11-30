# Changelog

All notable changes to brother_ql. This is a **library**, so it is [SemVer](https://semver.org/) and this file holds the content itself (the fleet's per-version `change_logs/` + `release_notes/` split is for deployable apps).

Each released version is anchored by an annotated `v<VERSION>` git tag and a matching GitHub Release carrying that version's notes.

## 3.0.0 — 2026-11-30

An adversarial pass over the whole inherited library (BROTHERQL-63). Untrusted images are bounded in memory and opened only as the listed formats. Jobs that printed wrong now print right. Override files and `convert()` options are checked strictly.

### Breaking

What used to be accepted and is now a `ValueError`. To upgrade, pass real `True`/`False` flags, fix any override file the loader now refuses, and expect a `ValueError` for an image the label cannot print:

- **`convert()` options are checked** (BROTHERQL-63):
  - `dither`, `compress`, `red`, `dpi_600` and `hq` take `True` or `False` only. A string `"false"` used to be read as on.
  - `rotate` takes `'auto'`, 0, 90, 180 or 270, as a number or as text (`'90'`).
  - `offset_x` must be a whole number.
  - `threshold` must be 0-100.
  - A label wider than the model's head is refused before the image is read.
- **Label and model JSON override files are validated whole** (BROTHERQL-63):
  - Refused: an unknown key (`comment` is allowed), a dot count outside 0-65535, millimetres outside (0, 255\], a flag that is not a JSON boolean, a positioning setting outside the five the bundled file uses, and an unknown label kind.
  - A refused file applies none of its entries, and the error names the entry and what is wrong.
  - `register_model` refuses a non-canonical name.
- **Images** (BROTHERQL-63):
  - A path opens only as PNG, JPEG (MPO included), GIF, BMP, TIFF, WebP or PPM (`IMAGE_FORMATS`). A `.png` holding PostScript is no longer rendered through Ghostscript.
  - An empty image is refused, and so is an image in Pillow's decompression-bomb zone.
  - A die-cut image larger than the label can print is refused.
  - On endless labels, an image wider than 1,048,576 px (`BAND_PIXELS`) or longer than the model's maximum is refused.

### Features

- `convert()` takes a lone image or path as a one-page job (BROTHERQL-63).

### Fixes

All in BROTHERQL-63:

- Transparency and colour: a palette image's transparent index, a tRNS colour key (1-bit, 8-bit and 16-bit) and alpha (LA, PA, RGBA, La) now print as background, not ink. CMYK margins no longer fill with ink.
- Grayscale depth: 16-bit grayscale is scaled, not clipped to white. A float image in 0-1 prints, and so does one with a NaN or infinite pixel.
- Images wider than an endless label are prepared and resampled a band of rows at a time, so memory stays bounded. Thin lines survive the shrink.
- EXIF orientation is applied to images the library opens.
- A truncated or corrupt upload is a `ValueError`, opened as a path or lazily by the caller.
- 600 DPI on a model without expanded mode no longer doubles the length.
- An empty image list no longer makes a job with no page.
- Compression no longer leaks into the next job on a reused raster.
- The raster is built in a bytearray: a 60-page job no longer takes 13 times as long as a 20-page one.
- A label's `restricted_to_models` matches any spelling of the model, and `enums.PrinterModel` names PT-P900W.

### Release actions

- BROTHERQL-63: tell consumers that label and model JSON files and `convert()` options are now checked strictly, and that very wide or long images are refused with a `ValueError` (the Breaking section above, which this entry is).

### Infra / Ops

- Fleet guards at luxarch 0.378.0 (BROTHERQL-64, -65), with every emitted asset and the hooks re-emitted.

## 2.1.0 — 2026-11-28

Print N copies of a label as one job with a single cut after the last label, so the labels stay joined on the roll.

### Features

- **`cut="end"`: one cut, after the last label** (BROTHERQL-61). Ask for it with:

  ```python
  instructions = convert(BrotherQLRaster("QL-810W"), [img] * 50, "23x23", cut="end")
  ```

  It sends auto cut off (`ESC i M` bit 6 clear, no `ESC i A`) and cut at end on (`ESC i K` bit 3) on every page. These are two separate switches in Brother's QL-800/810W/820NWB Raster Command Reference v1.01, p. 35, and the manual states no dependency between them. `cut` now takes `True` / `"each"` (cut every label, the default), `"end"`, and `False` / `"none"`; any other value raises `ValueError`. It works on endless tape too. A model with no cutter (QL-500) is sent no cut command. On the CLI: `brother-ql convert ... --cut-at-end`.

- **`convert(images=[...])` is one multi-page job** (BROTHERQL-61). It follows the reference (pp. 5, 7, 32):

  - Every page except the last ends with `0x0C` and the last ends with `0x1A`.
  - Only page 1 is marked as the starting page in `ESC i z`. `BrotherQLRaster.add_print()` now advances `page_number`, and `add_initialize()` resets it.
  - Every page carries its own control codes, and the status request is sent once per job.
  - Before this release, N images were N back-to-back jobs.

### Fixes

- **`add_cut_every(n)` refuses `n` outside 1-255** (BROTHERQL-61) with `ValueError`, instead of sending `n & 0xFF`, which turned 256 into 0. The range is p. 34 of the reference.

### Infra / Ops

- Fleet guards at luxarch 0.377.6, luxlint 0.84.0 and luxaudit 0.22.1 (BROTHERQL-57, -58, -59, -62), with every emitted asset re-emitted.
- `make release` refuses a red deferred to green on any gate, and ships over a guard-leg red only when it is owner-approved and recorded under `### Known reds` (BROTHERQL-39, -60).
- Release artifacts are built and tested with hash-pinned build tools on a digest-pinned image, and the suite runs against the installed wheel with `src/` hidden (BROTHERQL-47).
- `onboard-guards`, `test` and `status` stop on Ctrl-C (BROTHERQL-42).

### Notes

- **Upgrading from 2.0.x:**
  - One label prints byte-for-byte as in 2.0.3 for `cut=True` and `cut=False`; tests check sha256 values taken from tag v2.0.3.
  - Several images now print as one job. With the default `cut=True` every label is still cut.
  - Change your code only if it passes `cut` something other than `True`/`False` (for example `cut=1`): that is now refused.
- **Not confirmed without hardware:**
  - Whether the QL-810W actually cuts at the end with auto cut off. The reference describes the two bits separately and never ties them together.
  - Whether a cut setting stored in the printer, from its front panel or Brother's Printer Setting Tool, overrides the job's commands. The reference does not say.
  - BROTHERQL-56 tested the 0x0C paging on a QL-810W with every label cut, and saw no difference from the old form.
- Guard escalations fixed upstream and closed since 2.0.3: BROTHERQL-36, -49, -51.

## 2.0.3 — 2026-11-07

Four print-path bugs fixed, found by reading the library in full and proven against the raster bytes a printer receives. The release tooling behind this repo was also rebuilt; none of that ships in the package.

### Fixes

- **600 DPI on endless labels works** (BROTHERQL-55). Every `convert(..., dpi_600=True)` on an endless label raised `Wrong pixel width`, because the target width was doubled twice.
- **600 DPI on die-cut labels prints full width** (BROTHERQL-55). A label-sized image was halved to half the label's width. It now takes an image drawn at 600 DPI, twice the printable width and height.
- **1-bit images no longer print black margins** (BROTHERQL-55). On a label narrower than the print head (29x90 on a 720-dot head, for example), a mode `"1"` image was padded with black.
- **P-touch models get P-touch rows however their name is spelled** (BROTHERQL-55). `BrotherQLRaster("pt-p750w")` sent QL row commands; `BrotherQLRaster.model` now holds the canonical name.

### Infra / Ops

- **`make release` judges exactly the commit it ships** (BROTHERQL-41, 45, 48, 52, 53, 54): a preflight refuses arguments, a dirty or linked checkout, a personal tag identity and changed TLS trust; the gate runs in a fresh clone of the commit; the artifacts are built from a raw export, checked against their sums, and uploaded from a private copy; every line that talks to GitHub runs with a named environment and only gh's token; gh must be signed in as `luxardolabs` and new enough for `--verify-tag`.
- Fleet guards at luxarch 0.353.0, luxlint 0.75.0 and luxaudit 0.17.0, with the gate, privacy, guard-upgrade and adversarial blocks re-emitted.

### Notes

- **Upgrading from 2.0.2:** if you call `convert(..., dpi_600=True)` for a die-cut label, pass an image twice the printable width and height; a label-sized one is now refused rather than printed at half width. Nothing else is needed.
- Multi-image jobs were checked on a QL-810W: the paging bytes print identically to Brother's documented form (BROTHERQL-56), so they are unchanged.
- Guard escalations fixed upstream: BROTHERQL-28 to -35, -37, -38, -40 (luxarch 0.349.0), -31 (luxlint 0.75.0), -46 (luxarch 0.352.0). Open: BROTHERQL-36, -49, -51.
- `make check` is green at this release: lint 20/0 (3 N/A), mypy 0, 368 tests, coverage 91.46%, arch 43/0 (35 N/A), audit 3 packages 0 vulnerable, gitleaks clean. No `## Known reds`.

## 2.0.2 — 2026-11-06

**Upgrade to Pillow 13 before installing this release.** It requires `Pillow>=13.0`. The library API and code are unchanged: `git diff v2.0.1..v2.0.2 -- src` is empty.

### Fixes

- **Pillow's floor is raised from `>=10.0` to `>=13.0`** (BROTHERQL-23). Earlier releases have known CVEs, including arbitrary code execution (CVE-2023-50447), and could still be resolved under the old range. `make audit` scans only the newest release a range admits, so it could not see them. Auditing the lowest admitted versions now gives 3 packages, 0 vulnerable, where it gave 53 vulnerable, all of them Pillow. click's floor stays at `>=8.0`, which has no findings.

### Infra / Ops

- `tests/test_dependency_floors.py` fails if the Pillow floor drops below 13.0.
- `docs/development.md` says why a dependency floor must itself exclude every release with a known advisory.

### Notes

- **Upgrading from 2.0.1:** if you hold Pillow at 10, 11 or 12, move to 13 first, because this release will not resolve against those versions. Nothing else is needed.
- Open escalations against the guards, including the secret-scan gate, are unchanged: BROTHERQL-28 to -38 and -40.
- `make check` is green at this release: lint 20/0 (3 N/A), mypy 0, 88 tests, coverage 90.36%, arch 43/0 (35 N/A), audit 3 packages 0 vulnerable, gitleaks clean. No `## Known reds`.

## 2.0.1 — 2026-11-06

Docs, packaging and tooling. No library code changed: `git diff v2.0.0..v2.0.1 -- src` is empty, so the installed package behaves exactly as 2.0.0 does.

### Features

- **The docs are a `docs/` tree**: usage, API, CLI, configuration, advanced, troubleshooting and development pages replace the long README and `ADVANCED.md`. The README's sections describing a repo layout that no longer exists are gone.
- **The sdist now carries `CHANGELOG.md` and `docs/`.**

### Fixes

- **`make check` and `make release` refuse an empty `LUX_REGISTRY`** (BROTHERQL-27). Every guard-backed target skips without one, so the gate could exit 0 having judged almost nothing, and `make release` would then publish.
- **`make -i release` no longer publishes past a red gate** (BROTHERQL-27), and `release` refuses `-t`, `-e`, `--eval`, `-I`, and a `MAKE` or `SHELL` chosen from outside. Other ways to talk the recipe past a red by typing make arguments remain open (BROTHERQL-41).
- **`make test` holds a heavy-job slot and runs under the memory cap**, like every guard run (BROTHERQL-27).
- **`guard-version-check` fails when it cannot pull or read the latest image**, rather than reading a stale or missing one as current (BROTHERQL-27).
- **`onboard-check` judges the audit's exit status** and no longer runs its guards under `make -n` (BROTHERQL-27).
- **Recipes mount the checkout quoted and by its own path**, not the caller's directory, so a directory name holding shell syntax stays a name and `make -C` reads the right tree (BROTHERQL-22, BROTHERQL-27).
- **`make test` emits its pytest config checked and per run, and reports coverage to two decimals**, so 89.5% no longer rounds up past a floor of 90 (BROTHERQL-19, BROTHERQL-21).

### Infra / Ops

- Fleet guards at luxarch 0.345.2, luxlint 0.74.0 and luxaudit 0.16.0, with guard-run v7, gitleaks v20 and hooks re-emitted (BROTHERQL-18, BROTHERQL-20, BROTHERQL-22, BROTHERQL-27, BROTHERQL-43).
- `make check` is the emitted check-gate: every leg runs, and it fails at the end naming each red one. `make -k check` is no longer needed.
- `git commit` also scans the commit message for secrets (`hooks/commit-msg`). Guard-status files and a signed LuxPM sync receipt are committed.
- `requirements/audit.txt` resolves `pillow==13.0.0`. It is audit-only: nothing installs from it.

### Notes

- **Upgrading from 2.0.0:** nothing to do.
- **Pillow's floor is unchanged at `>=10.0`** (BROTHERQL-23), so a consumer can still resolve an older Pillow with known CVEs. If you pin dependencies, pin `Pillow>=13.0.0`.
- Guard escalations raised from this repo and fixed upstream: BROTHERQL-17 (luxarch 0.255.0), -19 (luxlint 0.64.0), -21 (luxlint 0.67.0), -24 and -25 (luxarch 0.329.0). Open escalations against the guards, including the secret-scan gate, are BROTHERQL-28 to -38 and -40.
- `make check` is green at this release: lint 20/0 (3 N/A), mypy 0, 87 tests, coverage 90.36%, arch 43/0 (35 N/A), audit 3 packages 0 vulnerable, gitleaks clean. No `## Known reds`.

## 2.0.0 — 2026-09-26

Fleet-guard onboarding, and the config-override feature finally does what the docs always said.

### Breaking

- **Requires Python 3.14+** (was 3.13+). One version, agreeing everywhere: `requires-python`, the ruff/mypy target, and the test/build image.
- **The library no longer reads configuration from the filesystem.** `~/.brother_ql/`, `~/.config/brother_ql/` and `/etc/brother_ql/` are not searched. They never actually worked — the bundled config came first in the search order and always exists, so those paths were unreachable — but the documented behaviour is gone deliberately, replaced by an explicit API (below) and by the new CLI, which does the searching. A program gets only the definitions it asks for.
- **A malformed label/model entry raises `ValueError`** naming the file and identifier, instead of being logged and skipped. A skipped definition resurfaced later as a misleading "Unknown label identifier".
- **`load_image()` returns a decoded copy** rather than a lazily-opened image, so the file handle is closed before it returns.
- **`brother_ql.backends` is gone.** It was an empty module — a docstring claiming "backwards compatibility for code that used the old backend system" over no code at all, so `from brother_ql.backends import …` failed anyway. Upstream's transport layer (pyusb / network / linux_kernel) is not part of this fork by design: the library returns raster instructions as bytes and you send them, per "Sending to Printer" in the README.
- **The `dev` extra is gone.** `pip install brother_ql[dev]` no longer resolves. It listed black, ruff, mypy, pytest, pytest-cov and types-Pillow — a host toolchain nothing here installs or runs: linting, type-checking and tests all execute in Docker from pinned images (`make lint` / `make mypy` / `make test`).
- **`pyusb` and `attrs` are no longer dependencies** (BROTHERQL-16). Neither was ever imported: `pyusb` was declared for a USB backend this fork never brought over, and the specs are stdlib dataclasses. Every consumer was installing and scanning both for nothing. If you were relying on `brother_ql` to pull `pyusb` in for your own USB code, declare it yourself.

### Features

- **Explicit extension API** (BROTHERQL-7): `load_labels_from(path)` / `load_models_from(path)`, `register_label(spec)` / `register_model(spec)`, `all_labels()` / `all_models()`, `reset_labels()` / `reset_models()`. Definitions merge **by identifier**, so an override names only the fields it changes — a positioning override is a two-line file — and unmentioned definitions stay available. Previously a user file would have replaced the whole set.
- **`BROTHER_QL_LABELS` / `BROTHER_QL_MODELS`** name one or more JSON files (`os.pathsep`-separated, applied left to right) for the no-code case.
- **`brother-ql` CLI** (BROTHERQL-15): `labels`, `models`, `config`, `convert`. It owns per-machine config discovery — `/etc/brother_ql` → `$XDG_CONFIG_HOME/brother_ql` → `~/.brother_ql` → `--labels` / `--models` flags — and passes what it finds to the library's loaders. `--no-user-config` ignores discovered files for a reproducible run; `brother-ql config` prints what was searched and loaded. This also gives the long-declared `click` dependency its first importer.
- **Lazy loading**: importing `brother_ql` touches no files and cannot fail on someone else's config. `LABEL_SPECS` / `PRINTER_MODELS` still resolve, via module `__getattr__`.

### Fixes

- **`filtered_hsv` no longer calls `Image.getdata()`** (BROTHERQL-9), deprecated and removed in Pillow 14, which would have broken all red/black printing. Replaced with `tobytes()`; byte-identical output on 120 cases, and the Pillow floor did not move.
- **`load_image` no longer leaks a file handle** for every path input (BROTHERQL-10). Its only caller never closed the image.

### Refactors

- Package moved to `src/brother_ql/` (import name unchanged) so tests and type-checking resolve the installed artifact.
- Build backend is now **hatchling**, with the version read from the `VERSION` file (`dynamic = ["version"]`); `MANIFEST.in` and the setuptools tables are gone. `__version__` derives from installed metadata instead of repeating the literal.
- f-string logging calls converted to lazy `%`-style (ruff `G004`).

### Infra / Ops

- Onboarded to the three fleet guards (BROTHERQL-1): luxarch, luxlint and luxaudit are pinned in the Makefile and wired into `make check` (`guard-version-check honest lint mypy test arch audit gitleaks`), with `make status` publishing the committed `.lux*-status.json` files.
- `make format` is `luxlint --format` (the canonical fixer); `make audit-lock` compiles `requirements/audit.txt`, an audit-only pinned set so luxaudit has something to scan (BROTHERQL-6) — nothing installs from it and the declared ranges are unchanged.
- Committed git hooks run gitleaks on every commit and push; the fleet Claude Code hooks are installed from the pinned image.

### Notes

- **Upgrading from 1.0.0:** if you relied on a config file in `~/.brother_ql/` (it would not have been read), either use the `brother-ql` CLI, which reads that exact path, or call `load_labels_from()` / `load_models_from()`, or set `BROTHER_QL_LABELS` / `BROTHER_QL_MODELS`. Partial overrides now merge instead of replacing the set.
- **Not on PyPI, by choice.** `pip install brother-ql` fetches the original pklaus library (0.9.4), not this fork. Install from the repository: `pip install 'brother_ql @ git+https://github.com/luxardolabs/brother_ql.git@v2.0.0'`, or from the sdist/wheel attached to the release — those artifacts are the distribution channel.
- Guard escalations raised from this repo and fixed upstream: BROTHERQL-2, -3, -4 (luxarch 0.184.0), -13 (0.185.0), -5 (luxaudit 0.8.0), -12 (luxlint 0.55.0).
- `make check` is green at this release: lint 18/0 (3 N/A), mypy 0, 73 tests, arch 34/0 (11 N/A), audit 3 packages 0 vulnerable, gitleaks clean. No `## Known reds`.

## 1.0.0 — 2025-11-14

The published baseline: the modernized fork of [pklaus/brother_ql](https://github.com/pklaus/brother_ql) — type hints throughout, JSON-driven label and printer specifications, and a simplified `convert()` interface. It predates this changelog; the entry is here so the version history is complete.
