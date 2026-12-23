# =============================================================================
# brother_ql — Brother QL label-printer library (a luxardolabs fork of pklaus/brother_ql)
#
# Fleet quality Makefile. See:
#   luxarch --doc FLEET-MAKEFILE-STANDARD       (gate composition, pins, guard-upgrade)
#   luxarch --doc FLEET-ONBOARDING-STANDARD     (what "onboarded" means — all three guards)
#   luxarch --doc FLEET-BUILD-DEPLOY-STANDARD   (everything in Docker, Makefile.local, VERSION)
#   luxarch --doc FLEET-STATUS                  (make status — the committed guard-status files)
#   luxarch --doc FLEET-LAYOUT-STANDARD         (library = src/<package>/)
#   luxlint --doc ONBOARDING · luxaudit --doc ONBOARDING
#
# HARD RULE — everything runs in Docker, no local .venv. Lint, type-check, test, audit and
# build are every one a `docker run`. A .venv is at most an editor convenience; it is
# gitignored and is NEVER how a check passes.
#
# brother_ql is a LIBRARY, not a deployed application: it is pip-installed and imported,
# it ships no service and no container image. So this Makefile carries NO deploy targets
# (dev-build-push, prod-sync, prod-deploy), and `release` is the LIBRARY ritual — tag,
# artifacts, GitHub Release — not an image build+deploy. Its single version source of
# truth is the VERSION file: pyproject reads it via hatchling ([tool.hatch.version]) and
# `brother_ql.__version__` derives it from the installed metadata — no other file carries
# the literal (luxarch repo.version_single_source).
# =============================================================================

.DEFAULT_GOAL := help

# ── Site-local config (FLEET-BUILD-DEPLOY-STANDARD, "Per-repo Makefile convention") ──
# The UNIVERSAL rule, public or private, no per-repo branching: every site/internal
# value — the private registry host above all — lives in a GITIGNORED Makefile.local.
# The committed Makefile references only the variable. Makefile.local.example is the
# committed template. This keeps the internal registry hostname out of git permanently,
# so this repo flipping public later needs no scrub.
# ORDER MATTERS: include FIRST, then default. `LUX_REGISTRY ?=` *defines* the variable
# (as empty), after which a `?=` inside Makefile.local is a silent no-op and the host
# never arrives — the skip branch then fires even though Makefile.local is present.
# Including first leaves it genuinely undefined, so Makefile.local's `?=` binds and this
# line is the fallback for a clean clone that has no Makefile.local at all.
-include Makefile.local
LUX_REGISTRY ?=

# ── Guard pins ───────────────────────────────────────────────────────────────────────
# Each guard is pinned to a SPECIFIC version (FLEET-MAKEFILE-STANDARD): reproducible, and
# you know which `--new-rules --since` to read. `make guard-version-check` FAILS when a pin
# trails the published :latest (it is the first step of `make check`), and
# `make guard-upgrade` bumps every pin and prints what newly bites. Keep the `:=` form —
# guard-upgrade's sed rewrites exactly these three lines.
LUXARCH_VERSION  := 0.390.0
LUXLINT_VERSION  := 0.89.0
LUXAUDIT_VERSION := 0.24.0

LUXARCH_IMAGE  ?= $(LUX_REGISTRY)/luxardolabs/luxarch:$(LUXARCH_VERSION)
LUXLINT_IMAGE  ?= $(LUX_REGISTRY)/luxardolabs/luxlint:$(LUXLINT_VERSION)
LUXAUDIT_IMAGE ?= $(LUX_REGISTRY)/luxardolabs/luxaudit:$(LUXAUDIT_VERSION)

# The names the verbatim luxarch assets (gitleaks, guard-upgrade) reference.
REGISTRY = $(LUX_REGISTRY)
LUXLINT  = $(LUXLINT_IMAGE)

# luxarch:guard-run asset v20 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit guard-run`.
# ── GUARD_RUN: how every guard sees this checkout ───────────────────────────────────────────────────
# Emitted by `luxarch --emit guard-run`; paste it above the targets that run the guards (`status:`, and
# `arch:` / `lint:` / `audit:` where they run a guard image).
#
# Agents work in linked worktrees (`<repo parent>/.worktrees/<repo>/<ISSUE-KEY>`). A worktree's `.git` is a file
# pointing into the MAIN checkout's `.git`, and the hooks keep their session state (the heartbeat) in
# the main checkout's `.claude/`. A guard that mounts only the worktree at /repo can read neither:
# every rule that reads git or the heartbeat goes INERT there, and `make status` run in a worktree
# commits those INERT verdicts as the repo's record. So GUARD_RUN also mounts the main checkout,
# read-only, at its own path, where the worktree's `.git` file points. In the main checkout itself
# there is nothing more to mount. Not covered: a worktree whose `.git` names its gitdir by a RELATIVE
# path (`worktree.useRelativePaths`), which resolves from /repo to somewhere else; its git-reading
# rules stay INERT. The worktree hook makes worktrees with `git worktree add`, which writes absolute
# pointers unless that setting is on. A worktree beside the repository gets the same two mounts.
# The main checkout is mounted only from a linked worktree: git's own directory differs from the
# common one. A plain subdirectory of a checkout is not a worktree and gets no second mount. A
# worktree of a submodule or of a bare repository has a common directory not named `.git`: that
# directory itself is mounted. A git hook's GIT_DIR is not this checkout's, so it is ignored here.
override GUARD_MAIN := $(if $(filter command,$(origin GUARD_MAIN)),$(GUARD_MAIN),$(shell unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR; cd -P -- '$(subst ','\'',$(CURDIR))' 2>/dev/null && g=$$(git rev-parse --path-format=absolute --git-dir 2>/dev/null) && d=$$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && [ "$$g" != "$$d" ] && if [ "$$(basename "$$d")" = .git ]; then dirname "$$d"; else printf '%s\n' "$$d"; fi))
#
# Every emitted block mounts `$(CURDIR)` as this checkout, and a relative `-include Makefile.local`
# is read from it. Under `make -f <path>` started in another directory, `$(CURDIR)` is that other
# directory: the guards would judge the wrong tree, and Makefile.local would not be read. So a run
# whose first makefile is not in the directory make runs in is refused; `make -C <dir>` is the way to
# run it from elsewhere. The makefile is found by joining MAKEFILE_LIST's words until they name a
# file (a path may hold spaces), and its directory is compared, as a whole string, with the shell's
# real one and with CURDIR; the longest joining that names a file wins, so a stray file named like
# the path's first word does not. MAKEFILES (makefiles read first) is refused. A CURDIR given on the
# top make's command line names the tree deliberately and is honoured; a sub-make, which inherits
# it, is judged like any run, except under `make -n`, which runs no guard. v3: the dry runs luxarch and
# luxlint read a makefile with (`make -n`, in a copy of the tree, CURDIR naming the real one, each
# sub-make at its own MAKELEVEL) were refused at the first sub-make, so a correctly wired repo read
# red. The block's own variables are set with `override` and never
# exported, so neither `make -e` nor a parent's bare `export` can hand a sub-make other values.
# Refused rather than misread: a `-f` path holding two spaces in a row or a tab
# (MAKEFILE_LIST collapses them: run `make -C`), and a checkout path holding `:` (docker reads it
# as a mount option). Not refused: under `make -n`, a guard line that make runs anyway (a `+` line,
# or one naming `$(MAKE)`) in a sub-make that inherited a command-line CURDIR.
override guard_same = $(and $(findstring |$(1)|,|$(2)|),$(findstring |$(2)|,|$(1)|))
override guard_dry := $(findstring n,$(filter-out -% %=%,$(firstword $(MAKEFLAGS))))
$(if $(strip $(MAKEFILES)),$(error REFUSING: MAKEFILES ($(MAKEFILES)) reads other makefiles first, so the guards' tree is not this makefile's: unset it))
unexport CURDIR GUARD_MAIN GUARD_HERE GUARD_PWD GUARD_RUN guard_same guard_dry
override GUARD_HERE := $(shell set -- $(foreach w,$(MAKEFILE_LIST),'$(subst ','\'',$(w))'); p=; for w do p="$${p:+$$p }$$w"; if [ -f "$$p" ]; then h=$$(cd -P -- "$$(dirname -- "$$p")" && pwd -P); fi; done; printf '%s\n' "$$h")
override GUARD_PWD := $(shell pwd -P)
$(if $(and $(filter command,$(origin CURDIR)),$(or $(filter 0,$(MAKELEVEL)),$(guard_dry))),,$(if $(and $(GUARD_HERE),$(call guard_same,$(GUARD_HERE),$(GUARD_PWD)),$(call guard_same,$(GUARD_HERE),$(CURDIR))),,$(if $(filter environment%,$(origin GUARD_MAIN)),$(error REFUSING: GUARD_MAIN comes from the environment, so the caller chose a tree to mount: unset it))$(error REFUSING: make runs in $(GUARD_PWD) (CURDIR $(CURDIR)), not in this makefile's directory $(or $(GUARD_HERE),(not found)), so every guard would read the wrong tree: run make -C <the makefile's directory>)))
override GUARD_RUN = docker run --rm $(guard_caps) $${LUXARCH_LAND_RUN:+--label "fleet.land-run=$$LUXARCH_LAND_RUN"} -v '$(subst ','\'',$(CURDIR))':/repo -v luxaudit-cache:/root/.cache/trivy $(if $(GUARD_MAIN),$(if $(call guard_same,$(CURDIR),$(GUARD_MAIN)),,-v '$(subst ','\'',$(GUARD_MAIN))':'$(subst ','\'',$(GUARD_MAIN))':ro))
# The trivy cache (v17): every guard run mounts the `luxaudit-cache` volume at /root/.cache/trivy, the
# one the image scan mounts, so luxaudit downloads its vulnerability database (1.8 GB) only when the
# cached copy is out of date, not on every `make audit`. The other guards do not read it.
# Under the land queue a guard container also carries `fleet.land-run=<id>` (LUXARCH_LAND_RUN, which
# the queue sets per command): killing a docker CLI leaves its container running, so the queue removes
# a command's containers when it stops that command at its time limit.
#
# ── Caps: every guard and test container runs bounded ─────────────────────────────────────────────
# Each container a guard block starts is capped at HEAVY_MEMORY, memory and swap alike, with its OOM
# score raised to 500, so a run that grows is the one the kernel kills, never an app or its database.
# HEAVY_MEMORY defaults to half the memory docker reports (6g when docker gives no answer); HEAVY_CPUS
# adds a CPU quota (unset, a suite sizes its workers from the host's cores). Both are set in
# Makefile.local, never from the environment or the command line. A HEAVY_MEMORY past 85% of the
# memory docker reports says so once on stderr: one run that grows to it takes the memory the app
# and its database need.
#
# Nothing counts jobs and nothing waits for a turn: every gate, leg and suite starts at once. The
# machine-wide bound is the kernel's. On a machine with a `fleet-ci.slice` systemd slice
# (FLEET_CI_SLICE; systemd names its cgroup, `systemctl show -p ControlGroup`, and nests a
# hyphenated name: fleet-ci.slice is fleet.slice/fleet-ci.slice), every capped container also runs inside it
# (`--cgroup-parent`), so all of them together stay within the slice's MemoryHigh, where the kernel
# throttles and reclaims, and its MemoryMax. App stacks and databases run outside the slice. Without
# the slice (macOS, where Docker Desktop's VM memory is the bound, or a machine nobody set up) each
# container keeps its own cap. The slice's unit file is in `luxarch --doc FLEET-AGENT-CONDUCT-STANDARD`,
# "Shared machine".
override guard_machine = $(eval override guard_machine := $(shell docker info --format '{{.NCPU}} {{.MemTotal}}' 2>/dev/null | awk '$$1 ~ /^[0-9]+$$/ && $$2 ~ /^[0-9]+$$/ { printf "%d %d\n", $$1, $$2 / 1048576; exit }'))$(guard_machine)
# A size of 0 is refused like any size docker cannot read: docker takes `--memory=0` as no limit.
override guard_size_mib = $(shell printf '%s\n' '$(subst ','\'',$($(1)))' | awk '{ v = tolower($$0); sub(/b$$/, "", v); sub(/i$$/, "", v); u = substr(v, length(v)); if (u ~ /^[kmgtp]$$/) v = substr(v, 1, length(v) - 1); else u = ""; sub(/ $$/, "", v); if (v !~ /^[0-9]+(\.[0-9]+)?$$/) { print "x"; exit } n = v + 0; if (u == "p") n *= 1073741824; else if (u == "t") n *= 1048576; else if (u == "g") n *= 1024; else if (u == "k") n /= 1024; else if (u == "") n /= 1048576; if (n <= 0) { print "x"; exit } if (n < 1) n = 1; printf "%d\n", n; exit }')
override guard_memory_mib = $(eval override guard_memory_mib := $(call guard_size_mib,HEAVY_MEMORY))$(if $(filter-out x,$(guard_memory_mib)),,$(error REFUSING: HEAVY_MEMORY is "$(HEAVY_MEMORY)", not a size docker reads (a number with k, m, g or t, as in 24g, 24GiB or 24576m): set it in Makefile.local))$(guard_memory_mib)
override guard_default_memory = $(or $(shell set -- $(guard_machine); [ $$# = 2 ] || exit 0; awk -v m="$$2" 'BEGIN { k = int(m / 2); if (k < 1024) k = 1024; print k "m" }'),6g)
HEAVY_MEMORY ?= $(guard_default_memory)
override guard_over = $(eval override guard_over := $(shell set -- $(guard_machine); [ $$# = 2 ] || exit 0; awk -v p='$(guard_memory_mib)' -v m="$$2" 'BEGIN { if (p > m * 0.85) print m }'))$(if $(guard_over),$(warning HEAVY_MEMORY $(HEAVY_MEMORY) is more than 85% of the $(guard_over) MiB docker has: one run that grows to it takes the memory the app and its database need; lower it in Makefile.local))$(guard_over)
HEAVY_CPUS ?=
FLEET_CI_SLICE ?= fleet-ci.slice
unexport HEAVY_MEMORY HEAVY_CPUS FLEET_CI_SLICE guard_machine guard_size_mib guard_memory_mib guard_default_memory guard_over guard_caps_from guard_slice_cgroup guard_slice guard_caps guard_caps_at guard_cap_mib guard_slot
override guard_caps_from = $(foreach v,HEAVY_MEMORY HEAVY_CPUS FLEET_CI_SLICE,$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the caller chose how much of this machine a run may take: set it in Makefile.local)))
override guard_slice_cgroup = $(eval override guard_slice_cgroup := $(shell systemctl show -p ControlGroup --value '$(subst ','\'',$(FLEET_CI_SLICE))' 2>/dev/null < /dev/null))$(guard_slice_cgroup)
override guard_slice = $(if $(guard_slice_cgroup), --cgroup-parent='$(subst ','\'',$(FLEET_CI_SLICE))')
override guard_caps = $(guard_caps_from)$(if $(guard_memory_mib)$(guard_over),)--oom-score-adj=500 --memory='$(subst ','\'',$(HEAVY_MEMORY))' --memory-swap='$(subst ','\'',$(HEAVY_MEMORY))'$(guard_slice)$(if $(HEAVY_CPUS), --cpus='$(subst ','\'',$(HEAVY_CPUS))')
# A job that splits its cap between containers (db-verify) reads it in MiB and caps each at a share.
override guard_cap_mib = $(guard_memory_mib)
override guard_caps_at = $(guard_caps_from)--oom-score-adj=500 --memory=$(strip $(1))m --memory-swap=$(strip $(1))m$(guard_slice)$(if $(HEAVY_CPUS), --cpus='$(subst ','\'',$(HEAVY_CPUS))')
# guard_slot is `:`, so a repo recipe that starts with `$(guard_slot);` runs as written.
override guard_slot = :

# The test/build base. Matches requires-python (>=3.14) and .luxlint.toml [python].target,
# so the suite runs on the interpreter the code targets (luxarch repo.python_version_consistent).
# Pinned by digest, so the interpreter and pip that test and build an artifact are the commit's
# choice, not the tag's on the day. `override` beats a later plain setting, the environment and the
# command line; a target-specific setting would still win for its targets, so the recipe tests
# refuse any second definition of this name. To move it: `docker pull python:3.14-slim`,
# then put the digest `docker image inspect python:3.14-slim --format '{{index .RepoDigests 0}}'`
# prints here.
override TAIL_IMAGE = python:3.14-slim@sha256:9aaa474097d094040649f2162a627c0049b408f52138d980916788d80f04802f

# Keep files written by containers owned by the repo owner, not root.
REPO_UID := $(shell id -u)
REPO_GID := $(shell id -g)

# A clean clone without registry access still has a working Makefile: each guard-backed
# target run on its own skips with a message instead of failing on an unreachable pull.
# `gitleaks` and `gitleaks-staged` do not skip: with no registry they fail on the image name.
# A skip is not a pass, so `check` and `release` refuse an empty registry, as make reads this file:
# a prerequisite could be skipped with `-o`. A registry given on the command line is refused too,
# because the gate keeps command-line variables from its legs, which would then skip. Dry runs are
# how the guards read this makefile, so they pass.
$(if $(filter command environment%,$(origin MAKECMDGOALS)),$(error REFUSING: MAKECMDGOALS comes from the $(origin MAKECMDGOALS), so make cannot tell which goals are running: unset it))
$(if $(and $(filter check release,$(MAKECMDGOALS)),$(if $(guard_dry),,1)),$(if $(strip $(LUX_REGISTRY)),,$(error REFUSING: LUX_REGISTRY is unset, so every guard would skip and nothing would be judged: copy Makefile.local.example to Makefile.local))$(if $(filter command,$(origin LUX_REGISTRY)),$(error REFUSING: LUX_REGISTRY on the command line never reaches the gate's legs, so they would skip: set it in Makefile.local)))
SKIP_NO_REGISTRY = if [ -z "$(LUX_REGISTRY)" ]; then echo "$@: LUX_REGISTRY unset (see Makefile.local.example) — skipping"; exit 0; fi

# This checkout as a bind-mount source, quoted so a directory name holding shell syntax stays a name.
override CHECKOUT = '$(subst ','\'',$(CURDIR))'

# A CURDIR on the command line is how GUARD_RUN is told to judge another tree. `status` acts in this
# tree (it stamps its commit), so it refuses one; `release` takes no command-line variable at all.
# Dry runs are how the guards read this makefile, so they pass.
override REFUSE_OTHER_TREE = $(if $(and $(filter command,$(origin CURDIR)),$(if $(guard_dry),,1)),$(if $(call guard_same,$(CURDIR),$(GUARD_PWD)),,$(error REFUSING: CURDIR on the command line names another tree, so $@ would read it and act in this one: run make -C <that tree>)))

# Refused as make expands a recipe's first line, a `+` line that `-t` runs too: an expansion $(error)
# stops make under `-i`, and a recipe's own refusal in a sub-make is discarded by a parent's `-i`.
# MAKEFLAGS typed as a variable, or emptied with --eval, hides the flags in force from every test
# that reads it, so that comes first. It holds under a dry run too: it is how one would be faked.
override REFUSE_IGNORED = $(if $(filter-out default,$(origin MAKE_COMMAND))$(subst $$(MAKE_COMMAND),,$(value MAKE)),$(error REFUSING: MAKE is not make's own, so make $@ would report what never ran))$(if $(filter command override,$(origin MAKEFLAGS))$(filter command,$(origin GNUMAKEFLAGS)),$(error REFUSING: MAKEFLAGS or GNUMAKEFLAGS was set from the command line, so make $@ cannot tell which flags are in force: pass make's flags as flags))$(if $(or $(findstring i,$(filter-out -%,$(firstword $(MAKEFLAGS)))),$(findstring t,$(filter-out -%,$(firstword $(MAKEFLAGS)))),$(findstring e,$(filter-out -%,$(firstword $(MAKEFLAGS))))),$(error REFUSING: make -i ignores failures, -t touches what it should run and -e lets the environment override the makefile, so make $@ could report what never passed: run it without them))

##@ Gates

# luxarch:check-gate asset v15 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit check-gate`.
# ── The fleet gate: every leg runs, then the gate fails naming each red leg ───────────────────────
# Emitted by `luxarch --emit check-gate`; it replaces a hand-written `check:` line. A gate written as a
# prerequisite list (`check: … lint mypy test arch …`) stops at the FIRST failing leg: one ruff finding
# hid a 4,700-test suite, every hidden red cost one more fix-and-rerun cycle, and agents reached for
# `make -k`, which keeps going but also throws away the fatal steps' fatality.
#
# `guard-version-check` and `honest` are fatal and run first, as sub-makes the recipe starts: a stale
# guard or a rule family that scanned nothing makes every later verdict meaningless, and `make -o` can
# skip a prerequisite, which the recipe could never see. Each ends `|| exit 2`, so it stays fatal
# under `.ONESHELL`. Every other leg then runs. A leg that fails is recorded, never skipped, and the gate exits non-zero naming
# each one. `repo.makefile_canonical` credits CHECK_LEGS only when this recipe is the asset's own, so
# a hand-written loop that drops an exit code earns nothing.
#
# The recipe refuses, as make expands it, every way found for a caller to end the gate in a pass over
# a red leg. An expansion `$(error)` stops make even under `make -i` (which throws away every exit
# status, the gate's own included), and it is reached wherever `check` runs in this make, as a goal or
# as a prerequisite. A parent recipe that runs `$(MAKE) check` under its own `-i` still discards it.
#   - make's flags `-i` (errors ignored), `-t` (legs touched, not run) and `-e` (the environment
#     overrides the makefile's tool settings), in any spelling: MAKEFLAGS, GNUMAKEFLAGS, `+=`;
#   - `--eval`, `-I` (it can supply an included file such as Makefile.local) and MAKEFILES: each adds
#     makefile text from outside to this make and every leg, so the caller would choose what the
#     legs run, or which legs count;
#   - CHECK_LEGS, MAKE, MAKE_COMMAND, SHELL or .SHELLFLAGS from the environment or the command line,
#     and an empty CHECK_LEGS.
# A variable given on the command line never reaches a leg: `check` empties MAKEOVERRIDES for its
# sub-makes and unsets each such variable in the shell that starts them (make exports it there
# too; never PATH or a name the shell owns, like PPID or OPTIND), so each leg runs with the makefile's
# settings and `make release ALLOW_RETAG=1` still runs
# the gate. MAKEFLAGS or
# GNUMAKEFLAGS given as a command-line variable is refused, and MAKE and SHELL are checked as the
# recipe runs: make's own MAKE, and a POSIX shell.
# Under `make -n` the legs dry-run (each sub-make prints its commands) and the gate exits 1 with no
# verdict: nothing ran, so nothing passed. A second makefile given with `-f` is part
# of the makefile as far as make can tell, and a variable a leg runs that the makefile sets with `?=`
# or never sets (an image, a tool, its arguments) takes a value from the environment; the gate can
# tell neither from your own. `make -o check`, or `-o` in MAKEFLAGS in the environment, marks `check`
# itself as made, so nothing here runs, and an untracked Makefile.local can say `.IGNORE`: neither
# reaches a recipe. The emitted git hooks clear make's flags before they run it.
# Each leg ends with a `── make <leg>: <N>s` line, its wall time, so a slow gate says which leg holds
# the time.
# v7: the legs run at once, each in its own sub-make with its output in a file of its own, so the gate
# takes as long as its slowest leg, not the sum of them. Each leg's output is printed whole, in
# CHECK_LEGS order, as soon as it and every leg before it have finished, and the summary names every
# red leg. A leg reads no terminal (its stdin is /dev/null).
# The gate counts no jobs and takes no lock: every leg starts at once. The kernel keeps a gate from
# taking the machine. Each container a leg runs is capped at HEAVY_MEMORY (the guard-run block), and
# on a machine with a `fleet-ci.slice` systemd slice every container a guard block starts runs
# inside it, so together they stay within the slice's MemoryHigh and MemoryMax, and the app stacks
# and their databases, outside the slice, are never the ones reclaimed or killed. On a Linux
# machine without the slice (a cgroup v2 root and no slice cgroup) the gate says so once on stderr
# before its legs: each container is then capped alone, and nothing bounds them together.
# v7: a leg that passed is recorded against the tree it passed on, and not run again on that tree for
# 24 hours: a second `make check` on the same commit (the land queue's retry of a red gate,
# `make release` after the queue gated that commit) runs only the legs that have not passed there,
# and says which it took from the record. The record is kept only for a clean checkout (`git status`
# shows nothing, untracked files included) and is keyed on everything outside the tree a leg reads
# besides the tree itself: the commit's tree, the legs, the text of every makefile make read
# (Makefile.local included), the build arguments every image build passes (OS_UPGRADE_DATE, which
# changes each UTC day, and BUILD_ARGS, as make expands them, less the build's time stamp), and the
# image ID the docker daemon holds for each guard image the makefile names (LUXARCH, LUXLINT,
# LUXAUDIT, their _IMAGE forms and GITLEAKS_IMAGE): a leg that builds the image tested yesterday's OS
# layer, and one that runs a guard ran the image it found, so a new day or a re-tagged image is a new
# key. The key holds what changes the content a leg tests. The time stamp (`--build-arg
# BUILD_TIMESTAMP=…` and the `--label org.opencontainers.image.created=…` it feeds) names when an
# image was built, not what it holds, and it changes every run, so it stays out of the key; every
# other build argument (BUILD_VERSION, BUILD_COMMIT, which the tree decides) stays in. It lives in
# git's common directory (`<git dir>/luxarch-gate/`, shared by every worktree of the repository);
# delete that directory to make every leg run again. The record's `git status` runs with
# `core.fsmonitor=false` and descriptors 8 and 9 closed, so it starts no fsmonitor daemon (a
# repository's `core.fsmonitor=true`, as macOS setups enable it) that would outlive
# the gate. Each gate on a clean tree deletes the records
# there that hold no pass from the last 24 hours. guard-version-check and honest run every time, and so
# do two legs that are never recorded: `audit`, whose verdict depends on what it fetches as it runs
# (the advisories, a released image), so an advisory published since its last pass makes the same
# tree red, and `gitleaks`, which judges the HISTORY, not the tree: a secret committed and then
# reverted leaves the tree it was committed on, and the history holds it. Under `make -n` nothing is
# recorded or reused.
# v12: `make land-gate` is the land queue's gate (its default where the Makefile has the target): this
# gate, every refusal and leg the same, with the `test` leg replaced by the test block's
# `test-affected` (test-block v20), which runs only the tests the change can reach and the whole suite
# when it cannot tell. Only `make land-gate` given alone narrows it: `make check`, and a `check` any
# other goal reaches, runs the whole suite. A makefile without the test block (no `land_test_leg`
# set with `override` there) keeps `test`. What `test-affected` runs depends on the
# change, not only the tree, so it has a record of its own (v15). The full suite runs in `make check` (release, and prod-deploy v8
# before a deploy). The record's key also holds every value that narrows the test leg (PYTEST_ARGS,
# TEST_SUITES, TEST_FILES, FILES, SUITE, as this make sees them), so a narrowed run never stands for
# the whole one.
# v13: `make land-gate` is every agent's close-out gate, and it runs only the legs the change can
# reach. It reads the paths the branch changes: `git diff` from the merge base of HEAD and
# LAND_GATE_BASE (a makefile setting: the test block's TEST_AFFECTED_BASE where the makefile sets it,
# else `main`) to the working tree, plus untracked files. Each leg is then picked by a FIXED table:
#   lint, arch, gitleaks, the test leg, and every leg the table does not name (a guard's parity)
#       run whatever the change is: lint formats markdown, arch reads docs (playbooks, the CLAUDE.md
#       pointer, every standard a rule cites), gitleaks judges history and every file, and the test
#       leg is `test-affected` (the test block's, which picks the tests from the change itself, so a
#       test that reads a doc still runs) or the whole `test`;
#   mypy and audit are skipped only when EVERY changed path is documentation: a `*.md` or `*.rst`
#       file anywhere, or a .png/.jpg/.jpeg/.gif/.svg/.webp file under docs/, AND the leg is the
#       emitted guard-run leg, as make's database (`make -pRrq`) shows it: one rule whose only recipe
#       line is `@$(GUARD_RUN) $(LUXLINT) --mypy` or `@$(GUARD_RUN) $(LUXAUDIT)`, no target-specific
#       or pattern-specific variable, no prerequisite but another emitted guard-run leg (lint, mypy,
#       arch, audit, each with no prerequisite of its own), GUARD_RUN the guard-run block's
#       `override`, and the image one reference. luxlint's mypy reads Python and its configuration,
#       luxaudit the dependency manifests, lockfiles, Python imports and released images: neither
#       reads documentation. A leg of any other form (one that builds an image first, which can COPY
#       a doc) runs, and the gate says why; a database it cannot read runs both. Audit also runs where
#       `.luxaudit.toml` can declare vendored files (it names `vendored`, or holds an escape that can
#       spell it) or cannot be read: luxaudit hashes every file a vendored manifest lists, a doc
#       among them.
# Every leg runs, and the gate says why, whenever the table cannot classify the change: a path of any
# other kind (a Makefile, a lockfile, a template, source), a symlink or submodule, a path git quotes
# (a control character or non-ASCII byte in it), no change at all, a base git cannot read or no merge
# base, or a file git is told to hide changes to (assume-unchanged or skip-worktree). What git ignores
# (Makefile.local, an `.env`) is not the branch's change. The gate prints the table's verdict before
# the legs, each skipped leg in its place, and its summary names the legs that ran and those it
# skipped. A skipped leg is never recorded: the next `make check` on that tree runs it, so a narrowed
# run never stands for the whole gate. LAND_GATE_BASE from the environment or the command line is
# refused: the caller would choose which legs run. `make check`, the whole gate, runs every leg: a
# release preflight, a release and a deploy run it.
# v14: a leg's sub-make inherits nothing from the gate: no variable the gate exports, and no value
# the recipe's shell exports (each value the table's reader needs is given to that reader alone). The
# gitleaks block asks each goal of the makefile on its own, so a leg the gate starts is a build it has
# read; a leg run with a value of the gate's would be a build it could not read.
# The gate reports progress while its legs run. Each leg's output still prints whole, under its own
# heading, once the leg ends. Meanwhile the gate names each running leg's log (`tail -f` it), and every
# GATE_PROGRESS_SECS seconds it prints one line per leg still running: its elapsed time and its log's
# last line (the test leg's is pytest's progress). The progress lines change no verdict, leg or exit.
# A leg is running while it has written no result file and its process is still the gate's own child
# (read from /proc where the system has it): a process id alone is not proof, because the kernel hands
# an ended leg's id to the next process.
# v15: a gate that ran to its end on a clean checkout, red or green, writes `.gate` beside the record of
# its green legs: the commit, the legs that ran (a reused one among them) and the legs that failed.
# `worktree.py ready` and `land` read it and refuse a branch no gate passed. A run the caller's environment narrowed
# (PYTEST_ARGS, TEST_SUITES, TEST_FILES, FILES, SUITE) writes none, nor does one whose checkout was not
# clean at its start and at its end, or whose HEAD moved; the gate then says NOT RECORDED and why. It is
# written under the key as it is at the end: a guard image a leg pulled changes the key, not the tree.
# v15: under `make land-gate` the tests that passed for a branch are not run again for the same code when
# the land queue gates it. The queue commits the guards' three status files before it gates, so its tree
# is never the branch's own; every other leg reads that new tree. A pass of the tests is kept for every
# file of the commit but those three, with the legs, makefiles, build inputs and guard images of the tree's
# own record, and it records the commit it passed at. Where no test names a status file, it stands (the
# test selectors read none of them as a change, and the guards' ratchet judges them). Where a test names
# one, it stands for a tree whose status files are its commit's; on a tree that differs from that commit
# in the status files alone, `test-affected` runs again with LUXARCH_LAND_BASE and LUXARCH_GATE_PASSED_AT
# set to that commit (never from the caller), so it runs the tests those files reach, not the branch's
# whole selection. Less the commit an image is stamped with. A narrowed pass is kept for the merge base and the test map
# its selection was read from, too: when either moved, another test may be selected, so it runs. A pass of
# the whole suite (`test`, or a `test-affected` whose first lines say it could not narrow) stands for any
# selection. The names of the files git ignores in the checkout are in the key as well, caches aside: a
# test may read one the queue's clean checkout does not hold. `make check` takes neither: its own `test` is kept for the whole tree alone.

# Setting: the legs, in order, set in the makefile. An app repo's are exactly these; a repo with more
# legs (a guard's own parity suite) appends them. Removing one reds repo.makefile_canonical ----------
CHECK_LEGS ?= lint mypy test arch audit gitleaks build-pins
unexport CHECK_LEGS
# Setting: legs that run before the others, one at a time, and end the gate at the first red (v15): checks
# of the whole repository that take seconds. Everything they check is in another leg too, so a makefile
# that sets none tests no less. `worktree.py ready` runs them on the branch. Read from the makefile alone.
# `lint`, `mypy`, `arch` and `audit` are left out: each stays red while a repo has standing guard reds, and
# would end every gate before a test ran.
GATE_FIRST ?=
unexport GATE_FIRST
override gate_first = $(if $(filter environment% command,$(origin GATE_FIRST)),,$(filter-out lint mypy arch audit,$(GATE_FIRST)))
unexport gate_first
# Setting: seconds between the gate's progress lines while legs run; 0 prints none ------------------
GATE_PROGRESS_SECS ?= 60
unexport GATE_PROGRESS_SECS
# Setting: the branch `make land-gate` reads the change from (v13), the merge base with it to the working
# tree: the test block's TEST_AFFECTED_BASE where the makefile sets it, else main ------------------
LAND_GATE_BASE ?= $(if $(filter file override,$(origin TEST_AFFECTED_BASE)),$(TEST_AFFECTED_BASE),main)
# Set (to 1) when this run is `make land-gate` given alone (v12): the only run that narrows the gate.
override land_gate_alone = $(if $(and $(filter default,$(origin MAKECMDGOALS)),$(filter land-gate,$(MAKECMDGOALS)),$(filter 1,$(words $(MAKECMDGOALS)))),1)
unexport land_gate_alone
# The recipe reads it as LUXARCH_LAND_GATE_RUN, the `override` `land-gate` sets for its prerequisite
# `check` alone, and only in a run that is `make land-gate` given alone: never a value from the
# caller's environment or command line, and never an `override` of the flag a makefile writes (an
# untracked Makefile.local), which `make check` would otherwise read. It is a make variable, never
# exported: a leg's sub-make inherits nothing from the gate (v14).
unexport LUXARCH_LAND_GATE_RUN
# The legs this run takes: CHECK_LEGS, with `test` replaced by the test block's leg under `make land-gate`
# alone (v12).
override check_legs = $(if $(and $(land_gate_alone),$(filter override,$(origin land_test_leg)),$(filter test-affected,$(land_test_leg))),$(patsubst test,test-affected,$(CHECK_LEGS)),$(CHECK_LEGS))
unexport check_legs
# The guard images the record is keyed on (their image IDs, as the docker daemon holds them).
override gate_images = $(sort $(foreach v,LUXARCH LUXLINT LUXAUDIT LUXARCH_IMAGE LUXLINT_IMAGE LUXAUDIT_IMAGE GITLEAKS_IMAGE,$($(v))))
unexport gate_images
# The build arguments the record is keyed on: BUILD_ARGS less the build's time stamp (both spellings).
override gate_build_args = $(filter-out --build-arg=BUILD_TIMESTAMP=% --label=org.opencontainers.image.created=%,$(subst --label org.opencontainers.image.created=,--label=org.opencontainers.image.created=,$(subst --build-arg BUILD_TIMESTAMP=,--build-arg=BUILD_TIMESTAMP=,$(strip $(BUILD_ARGS)))))
unexport gate_build_args
# The same for a pass of the tests, less the commit an image is stamped with: the status commit moves it.
override gate_test_args = $(filter-out --build-arg=BUILD_COMMIT=% --label=org.opencontainers.image.revision=%,$(subst --label org.opencontainers.image.revision=,--label=org.opencontainers.image.revision=,$(subst --build-arg BUILD_COMMIT=,--build-arg=BUILD_COMMIT=,$(gate_build_args))))
unexport gate_test_args
# The base `test-affected` reads the change from when LUXARCH_LAND_BASE names none.
override gate_test_base = $(or $(strip $(TEST_AFFECTED_BASE)),$(strip $(LAND_GATE_BASE)))
unexport gate_test_base
# The values that narrow the test leg the record is keyed on (v12): a narrowed suite is another run.
override gate_narrowing = $(foreach v,PYTEST_ARGS TEST_SUITES TEST_FILES FILES SUITE,$(v)=$(strip $($(v))))
unexport gate_narrowing
# Those of them the caller's environment or command line set (v15): such a run writes no `.gate`.
override gate_narrowed = $(strip $(foreach v,PYTEST_ARGS TEST_SUITES TEST_FILES FILES SUITE,$(if $(filter environment% command,$(origin $(v))),$(if $(strip $($(v))),$(v)))))
unexport gate_narrowed

check: override MAKEOVERRIDES :=
.PHONY: check
check: ## THE fleet gate: runs every leg, then fails naming each red one
	@$(foreach v,MAKEFLAGS GNUMAKEFLAGS,$(if $(filter command,$(origin $(v))),$(error REFUSING: $(v) is given as a command-line variable, so every leg would inherit flags this gate never saw: pass make's flags as flags)))$(if $(filter-out default,$(origin MAKE_COMMAND)),$(error REFUSING: MAKE_COMMAND is set by the $(origin MAKE_COMMAND), so a leg would not be make))$(if $(filter-out override,$(origin MAKEOVERRIDES)),$(error REFUSING: check's own `override MAKEOVERRIDES :=` is missing or changed, so a command-line variable would reach the legs: re-emit the gate))$(if $(subst $$(MAKE_COMMAND),,$(value MAKE)),$(error REFUSING: MAKE is $(value MAKE), not make's own $$(MAKE_COMMAND), so a leg would not be make))$(if $(and $(filter 1,$(words $(SHELL))),$(filter /bin/sh /usr/bin/sh /bin/bash /usr/bin/bash /bin/dash /usr/bin/dash /bin/zsh /usr/bin/zsh,$(SHELL))),,$(error REFUSING: SHELL is $(SHELL), not a POSIX shell that returns each leg's status))$(if $(or $(findstring i,$(filter-out -%,$(firstword $(MAKEFLAGS)))),$(findstring t,$(filter-out -%,$(firstword $(MAKEFLAGS)))),$(findstring e,$(filter-out -%,$(firstword $(MAKEFLAGS))))),$(error REFUSING: make -i ignores every failure, -t touches the legs instead of running them, and -e lets the environment override the makefile's tools (flags: $(filter-out -%,$(firstword $(MAKEFLAGS)))), so a red leg could pass: run make check without them))$(if $(findstring n,$(filter-out -%,$(firstword $(MAKEFLAGS)))),,$(if $(filter -I% --include-dir%,$(MAKEFLAGS)),$(error REFUSING: -I lets an included file (Makefile.local) come from another directory, into every leg: run make check without it))$(if $(filter --eval=%,$(MAKEFLAGS)),$(error REFUSING: --eval adds makefile text from the command line to every leg: put it in the makefile))$(if $(strip $(MAKEFILES)),$(error REFUSING: MAKEFILES ($(MAKEFILES)) reads other makefiles into every leg: unset it))$(foreach v,CHECK_LEGS MAKE MAKE_COMMAND SHELL .SHELLFLAGS $(if $(land_gate_alone),LAND_GATE_BASE),$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the caller chose how the legs run: set it in the makefile))))$(if $(strip $(CHECK_LEGS)),,$(error REFUSING: CHECK_LEGS is empty, so no leg would run))$(foreach v,$(filter-out PATH PPID SHELLOPTS BASHOPTS OPTIND UID EUID BASH_VERSINFO,$(.VARIABLES)),$(if $(filter command,$(origin $(v))),case '$(subst ','\'',$(v))' in ([0-9]*|*[!A-Za-z0-9_]*) ;; (*) unset '$(subst ','\'',$(v))';; esac; )) \
	$(if $(and $(value guard_slice),$(wildcard /sys/fs/cgroup/cgroup.controllers)),$(if $(guard_slice),,printf '%s\n' 'make check: this machine has no $(subst ','\'',$(FLEET_CI_SLICE)) (systemd gives it no cgroup: systemctl show -p ControlGroup $(subst ','\'',$(FLEET_CI_SLICE))), so each container is capped alone and nothing bounds them together: install it (luxarch --doc FLEET-AGENT-CONDUCT-STANDARD, "Shared machine")' >&2;)) \
	$(MAKE) --no-print-directory guard-version-check || exit 2; $(MAKE) --no-print-directory honest || exit 2; \
	D=$$(mktemp -d) || exit 2; pids=; slots=; running=; trap 'trap "" HUP INT TERM; [ -z "$$pids" ] || kill $$pids 2>/dev/null || :; rm -rf "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	gate_in() { printf '%s\n' '$(subst ','\'',$(CHECK_LEGS))' 'OS_UPGRADE_DATE=$(subst ','\'',$(OS_UPGRADE_DATE))' "BUILD_ARGS=$$1" 'NARROWING=$(subst ','\'',$(gate_narrowing))'; $(if $(strip $(gate_images)),docker image inspect --format '{{.Id}}' -- $(foreach i,$(gate_images),'$(subst ','\'',$(i))') 2>&1 < /dev/null || :;) cat -- $(foreach f,$(MAKEFILE_LIST),'$(subst ','\'',$(f))'); }; \
	gate_key() { s=$$(git -c core.fsmonitor=false status --porcelain --untracked-files=all 2>/dev/null 8<&- 9<&-) && [ -z "$$s" ] && t=$$(git rev-parse -q --verify 'HEAD^{tree}' 2>/dev/null) && c=$$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && k=$$({ printf '%s\n' "$$t"; gate_in '$(subst ','\'',$(gate_build_args))'; } | git hash-object --stdin) && printf '%s/luxarch-gate/%s\n' "$$c" "$$k"; }; \
	test_key() { c=$$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && t=$$(git ls-tree -r --full-tree HEAD 2>/dev/null | awk -F '\t' '$$2 !~ /^[.]lux(arch|lint|audit)-status[.]json$$/') && [ -n "$$t" ] && k=$$({ printf 'tests\n%s\n' "$$t"; git -c core.fsmonitor=false ls-files --others --ignored --exclude-standard --directory 2>/dev/null 8<&- 9<&- | grep -vE '(^|/)([.]claude|__pycache__|htmlcov|[.](pytest|ruff|mypy)_cache)/|[.]pyc$$|(^|/)[.]coverage[^/]*$$'; gate_in '$(subst ','\'',$(gate_test_args))'; } | git hash-object --stdin) && printf '%s/luxarch-gate/%s\n' "$$c" "$$k"; }; \
	pick_key() { b=$${LUXARCH_LAND_BASE:-}; [ -n "$$b" ] || b='$(subst ','\'',$(gate_test_base))'; case "$$b" in ''|-*) return 1;; esac; b=$$(git rev-parse -q --verify "$$b^{commit}" 2>/dev/null) && b=$$(git merge-base HEAD "$$b" 2>/dev/null) && c=$$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && m=$$({ cat -- "$$c/luxarch-test-map.json" 2>/dev/null || echo none; } | git hash-object --stdin) && printf 'test-affected.%s.%s\n' "$$b" "$$m"; }; \
	gc=$$(git rev-parse -q --verify HEAD 2>/dev/null) || gc=; R=; case '$(filter-out -%,$(firstword $(MAKEFLAGS)))' in *n*) ;; *) R=$$(gate_key) || R=; [ -n "$$R" ] || printf '%s\n' 'gate: this checkout has uncommitted changes (or git cannot read it), so this run is not recorded; worktree.py ready and land take only a recorded one: commit, then run it' >&2;; esac; \
	T=; P=; if [ -n "$$R" ]; then T=$$(test_key) || T=; P=$$(pick_key) || P=; fi; \
	passed_at() { case "$$1" in audit|gitleaks) return 0;; test-affected) ;; *) find "$$R/$$2" -mmin -1440 2>/dev/null;; esac; [ "$$G" = land-gate ] && [ -n "$$T" ] || return 0; for m in $$(t_marks "$$1"); do ! t_same "$$m" || printf '%s\n' "$$m"; done; }; \
	t_marks() { case "$$1" in test|test-affected) find "$$T/test" -mmin -1440 2>/dev/null;; esac; [ "$$1" != test-affected ] || [ -z "$$P" ] || find "$$T/$$P" -mmin -1440 2>/dev/null; }; \
	t_named() { git grep -lE 'lux(arch|lint|audit)-status|-status.{0,2}json' HEAD 2>/dev/null | grep -qE '[:/](tests?/|test_[^/]*$$|conftest[.]py$$)'; }; \
	t_at() { c=$$(head -n 1 "$$1" 2>/dev/null) && case "$$c" in ''|-*) return 1;; esac && c=$$(git rev-parse -q --verify "$$c^{commit}" 2>/dev/null) && d=$$(git -c core.quotepath=on diff --name-only --no-renames --no-ext-diff --no-textconv --no-relative "$$c" HEAD -- 2>/dev/null) && [ -z "$$(printf '%s\n' "$$d" | grep -vxE '[.]lux(arch|lint|audit)-status[.]json' | sed '/^$$/d')" ] && printf '%s %s\n' "$$c" "$$(printf '%s' "$$d" | grep -c . || :)"; }; \
	t_same() { ! t_named || { a=$$(t_at "$$1") && [ "$${a#* }" = 0 ]; }; }; \
	t_since() { [ "$$G" = land-gate ] && [ -n "$$T" ] && t_named || return 1; for m in $$(t_marks test-affected); do a=$$(t_at "$$m") || continue; printf '%s\n' "$${a% *}"; return 0; done; return 1; }; \
	G=check; S=; W=; if [ '$(if $(and $(land_gate_alone),$(filter override,$(origin LUXARCH_LAND_GATE_RUN))),$(LUXARCH_LAND_GATE_RUN))' = 1 ]; then G=land-gate; lg_b='$(subst ','\'',$(LAND_GATE_BASE))'; lg_v=; lg_mb=; \
	  case "$$lg_b" in ''|-*) W="LAND_GATE_BASE ($$lg_b) is not a branch name";; *) \
	    if lg_mb=$$(git rev-parse -q --verify "$$lg_b^{commit}" 2>/dev/null 8<&- 9<&-) && lg_mb=$$(git merge-base HEAD "$$lg_mb" 2>/dev/null 8<&- 9<&-) && lg_h=$$(git -c core.fsmonitor=false ls-files -v --full-name -- :/ 2>/dev/null 8<&- 9<&-) && lg_p=$$(git -c core.quotepath=on -c core.fsmonitor=false diff --raw --no-abbrev --no-renames --no-color --no-ext-diff --no-relative --ignore-submodules=none "$$lg_mb" -- 2>/dev/null 8<&- 9<&-) && lg_u=$$(git -c core.quotepath=on -c core.fsmonitor=false ls-files --others --exclude-standard --full-name -- :/ 2>/dev/null 8<&- 9<&-); then \
	      lg_h=$$(printf '%s\n' "$$lg_h" | awk '/^(S|[abcdefghijklmnopqrstuvwxyz]) / { print substr($$0, 3); exit }'); \
	      if [ -n "$$lg_h" ]; then W="git is told to hide changes to $$lg_h (assume-unchanged or skip-worktree)"; \
	      else lg_v=$$({ printf '%s\n' "$$lg_p"; printf '%s\n' "$$lg_u" | sed '/^$$/d; s/^/? /'; } | awk '$$0 == "" { next } { p = ""; k = 1 } substr($$0, 1, 1) == ":" && (t = index($$0, "\t")) { p = substr($$0, t + 1); k = (substr($$0, 2, 6) " " substr($$0, 9, 6)) ~ /1[26]0000/ } substr($$0, 1, 2) == "? " { p = substr($$0, 3); k = 0 } { n++ } !k && p !~ /^"/ && (p ~ /[.](md|rst)$$/ || p ~ /^docs[/].*[.](png|jpg|jpeg|gif|svg|webp)$$/) { d = 1; next } { o = 1; if (f == "") f = (p == "" ? $$0 : p) } END { printf "%s %d %s\n", (o ? "other" : (d ? "docs" : "none")), n, f }'); fi; \
	    else W="the change cannot be read against $$lg_b (git cannot read it, or HEAD has no merge base with it)"; fi;; esac; \
	  lg_n=$$(printf '%s' "$$lg_v" | awk '{ print $$2 + 0 }'); lg_f=$$(printf '%s' "$$lg_v" | cut -d ' ' -f 3-); \
	  case "$$lg_v" in docs\ *) lg_r=$$($(MAKE) -pRrq --no-print-directory -- .luxarch-land-gate-database < /dev/null 2>/dev/null | lg_i_mypy='$(subst ','\'',$(LUXLINT))' lg_i_audit='$(subst ','\'',$(LUXAUDIT))' lg_gr='$(origin GUARD_RUN)' awk 'BEGIN { want["mypy"] = "@$$(GUARD_RUN) $$(LUXLINT) --mypy"; want["audit"] = "@$$(GUARD_RUN) $$(LUXAUDIT)"; img["mypy"] = ENVIRON["lg_i_mypy"]; img["audit"] = ENVIRON["lg_i_audit"]; ok["@$$(GUARD_RUN) $$(LUXLINT)"] = 1; ok["@$$(GUARD_RUN) $$(LUXARCH)"] = 1; ok[want["mypy"]] = 1; ok[want["audit"]] = 1 } /^# Make data base/ { db = 1 } /^# No pattern-specific variable values/ { nopat = 1 } /^# Files/ { files = 1; next } !files { next } $$0 == "" { cur = ""; skip = 0; next } $$0 == "# Not a target:" { skip = 1; next } substr($$0, 1, 1) == "\t" { if (cur != "") { nr[cur]++; rec[cur] = substr($$0, 2) } next } substr($$0, 1, 1) == "#" { next } !skip && match($$0, /^[^:#= \t]+:/) { t = substr($$0, 1, RLENGTH - 1); lines[t]++; r = substr($$0, RLENGTH + 1); if (r ~ /^:/ || r ~ /=/) bad[t] = 1; else { pre[t] = r; cur = t } next } END { if (!db || !files) { print "unread"; exit } for (t in want) { why = ""; if (!nopat) why = "the makefile sets pattern-specific variables"; else if (lines[t] != 1 || bad[t] || nr[t] != 1 || rec[t] != want[t]) why = "its rule is not the emitted guard-run leg (" want[t] ", nothing else in its rule)"; else if (ENVIRON["lg_gr"] != "override") why = "GUARD_RUN is not the override of the guard-run block"; else if (img[t] !~ /^[A-Za-z0-9][A-Za-z0-9._:\/@-]*$$/) why = "its image is not one image reference"; else { n = split(pre[t], P, /[ \t|]+/); for (i = 1; i <= n; i++) { q = P[i]; if (q == "") continue; if (lines[q] != 1 || bad[q] || nr[q] != 1 || !(rec[q] in ok) || pre[q] ~ /[^ \t]/) why = "its prerequisite " q " is not an emitted guard-run leg" } } if (why == "") print "skip " t; else print "run " t " " why ", so nothing shows what it reads" } }'); lg_a=; if [ -e .luxaudit.toml ] || [ -L .luxaudit.toml ]; then lg_a=0; grep -qs -e vendored -e '\\' -- .luxaudit.toml < /dev/null 8<&- 9<&- || lg_a=$$?; case "$$lg_a" in 0) lg_a=".luxaudit.toml can declare vendored files (it names vendored, or holds an escape that can spell it), and luxaudit hashes every file a vendored manifest lists, a doc among them";; 1) lg_a=;; *) lg_a=".luxaudit.toml cannot be read, and it can declare vendored files, which luxaudit hashes, a doc among them";; esac; fi; [ -z "$$lg_a" ] || lg_r=$$(printf '%s\n' "$$lg_r" | awk -v w="$$lg_a" '$$1 == "skip" && $$2 == "audit" { print "run audit " w; next } { print }'); \
	    case "$$lg_r" in skip\ *|run\ *) S=$$(printf '%s\n' "$$lg_r" | awk '$$1 == "skip" { printf " %s", $$2 }'); printf '%s\n' "$$lg_r" | awk '$$1 == "run" { l = $$2; $$1 = ""; $$2 = ""; sub(/^ +/, ""); printf "make land-gate: %s runs on this documentation-only change: %s (the table: check-gate v13)\n", l, $$0 }'; [ -n "$$S" ] || W="neither mypy nor audit can be skipped (above)";; *) W="make's database could not be read, so nothing shows what mypy and audit read";; esac;; other\ *) W="$$lg_f is not documentation, so any leg can read it";; none\ *) W="the branch changes nothing against $$lg_b, so nothing shows which legs it can reach";; esac; \
	  if [ -n "$$S" ]; then printf 'make land-gate: the %s path(s) the branch changes against %s (merge base %s) are all documentation (*.md, *.rst, an image under docs/), which the emitted guard-run mypy and audit legs do not read: skipped:%s; every other leg runs (the table: check-gate v13)\n' "$$lg_n" "$$lg_b" "$$(printf '%s' "$$lg_mb" | cut -c1-12)" "$$S"; \
	  else printf 'make land-gate: every leg runs: %s (the table: check-gate v13)\n' "$$W"; fi; fi; \
	first=; fran=; fpassed=; for fl in $(gate_first); do n=$$(printf '%s' "$$fl" | tr -c 'A-Za-z0-9_.-' '_'); fran="$$fran $$fl"; \
	  if [ -n "$$R" ] && [ -n "$$(find "$$R/$$n" -mmin -1440 2>/dev/null)" ]; then printf '\n── make %s: passed on this tree, not run again\n' "$$fl"; continue; fi; \
	  printf '\n── make %s (it runs first)\n' "$$fl"; if $(MAKE) --no-print-directory "$$fl" < /dev/null; then fpassed="$$fpassed $$n"; else first=" $$fl"; break; fi; done; \
	i=0; for leg in $(check_legs); do [ -z "$$first" ] || break; \
	  i=$$((i + 1)); n=$$(printf '%s' "$$leg" | tr -c 'A-Za-z0-9_.-' '_'); \
	  case " $$S " in *" $$leg "*) slots="$$slots +"; continue;; esac; \
	  if [ -n "$$R" ] && [ -n "$$(passed_at "$$leg" "$$n")" ]; then slots="$$slots -"; continue; fi; \
	  na=; [ "$$leg" != test-affected ] || [ -z "$$R" ] || na=$$(t_since) || na=; \
	  ( unset LUXARCH_GATE_PASSED_AT; started=$$(date +%s); rc=0; : > "$$D/$$i.log"; if [ -n "$$na" ]; then printf '── make %s: its tests passed at %s, whose tree is this one but for the guards'"'"' status files: it runs what they reach (check-gate v15)\n' "$$leg" "$$na" > "$$D/$$i.log"; fi; $(if $(filter test-affected,$(check_legs)),if [ -n "$$na" ]; then LUXARCH_LAND_BASE="$$na" LUXARCH_GATE_PASSED_AT="$$na" $(MAKE) --no-print-directory test-affected >> "$$D/$$i.log" 2>&1 < /dev/null || rc=$$?; else )$(MAKE) --no-print-directory "$$leg" >> "$$D/$$i.log" 2>&1 < /dev/null || rc=$$?$(if $(filter test-affected,$(check_legs)),; fi); printf '%s %s\n' "$$rc" "$$(($$(date +%s) - started))" > "$$D/$$i.rc" ) & pids="$$pids $$!"; slots="$$slots $$!"; running="$$running $$i:$$!:$$leg"; \
	done; \
	gp='$(subst ','\'',$(strip $(GATE_PROGRESS_SECS)))'; case "$$gp" in ''|*[!0-9]*) gp=0;; esac; gs=$$(date +%s); \
	lg_alive() { [ ! -f "$$D/$$1.rc" ] || return 1; if [ -r "/proc/$$2/stat" ]; then [ "$$(sed 's/.*) [A-Za-z] //' "/proc/$$2/stat" 2>/dev/null | cut -d ' ' -f 1)" = "$$$$" ]; else kill -0 "$$2" 2>/dev/null; fi; }; \
	progress() { now=$$(date +%s); for e in $$running; do ei=$${e%%:*}; ep=$${e#*:}; el=$${ep#*:}; ep=$${ep%%:*}; lg_alive "$$ei" "$$ep" || continue; et=$$((now - gs)); last=$$(tail -n 40 "$$D/$$ei.log" 2>/dev/null | tr -d '\r' | sed '/^[[:space:]]*$$/d' | tail -n 1 | cut -c 1-160); printf '── make %s: running %sm %ss · %s\n' "$$el" "$$((et / 60))" "$$((et % 60))" "$${last:-(no output yet)}"; done; }; \
	if [ "$$gp" -gt 0 ] && [ -n "$$running" ]; then for e in $$running; do ei=$${e%%:*}; el=$${e#*:}; el=$${el#*:}; printf '── %s runs; its output so far: tail -f %s/%s.log\n' "$$el" "$$D" "$$ei"; done; fi; \
	set -- $$slots; failed=$$first; passed=$$fpassed; tpassed=; reused=; skipped=; ran=$$fran; i=0; for leg in $(check_legs); do [ -z "$$first" ] || break; \
	  i=$$((i + 1)); n=$$(printf '%s' "$$leg" | tr -c 'A-Za-z0-9_.-' '_'); p=$$1; shift; \
	  case "$$p" in +|-) ;; *) if [ "$$gp" -gt 0 ]; then while lg_alive "$$i" "$$p"; do w=0; while [ "$$w" -lt "$$gp" ] && lg_alive "$$i" "$$p"; do sleep 1; w=$$((w + 1)); done; ! lg_alive "$$i" "$$p" || progress; done; fi;; esac; \
	  printf '\n── make %s\n' "$$leg"; \
	  if [ "$$p" = + ]; then skipped="$$skipped $$leg"; printf '── make %s: skipped: no path the branch changes can reach it (every one is documentation)\n' "$$leg"; continue; fi; ran="$$ran $$leg"; \
	  if [ "$$p" = - ]; then reused="$$reused $$leg"; printf '── make %s: passed on this tree at %s, not run again\n' "$$leg" "$$(date -r "$$(passed_at "$$leg" "$$n" | head -n 1)" '+%F %T' 2>/dev/null || echo 'an earlier run')"; continue; fi; \
	  wait "$$p" 2>/dev/null || :; rc=; secs=; [ ! -f "$$D/$$i.rc" ] || read -r rc secs < "$$D/$$i.rc"; \
	  cat "$$D/$$i.log" 2>/dev/null || :; \
	  if [ "$$rc" != 0 ]; then failed="$$failed $$leg"; elif [ "$$leg" != audit ] && [ "$$leg" != gitleaks ] && [ "$$leg" != test-affected ]; then passed="$$passed $$n"; fi; \
	  if [ "$$rc" = 0 ]; then case "$$leg" in test) tpassed=test;; test-affected) tpassed=$$P; ! awk '/^── make test-affected: its tests passed at / { next } !/^test-affected: / { exit } /^test-affected: the whole suite/ { f = 1; exit } END { exit !f }' "$$D/$$i.log" || tpassed=test;; esac; fi; \
	  printf '── make %s: %ss\n' "$$leg" "$${secs:-?}"; \
	done; pids=; \
	if [ -n "$$R" ] && [ -n "$$passed" ] && [ "$$(gate_key)" = "$$R" ] && mkdir -p "$$R"; then for n in $$passed; do : > "$$R/$$n"; done; fi; \
	if [ -n "$$T" ] && [ -n "$$tpassed" ] && [ "$$(gate_key)" = "$$R" ] && [ "$$(test_key)" = "$$T" ] && { [ "$$tpassed" = test ] || [ "$$(pick_key)" = "$$tpassed" ]; } && mkdir -p "$$T"; then printf '%s\n' "$$gc" > "$$T/$$tpassed"; fi; \
	case '$(filter-out -%,$(firstword $(MAKEFLAGS)))' in *n*) ;; *) gw=; gk=; if [ -z "$$R" ]; then gw='the checkout had uncommitted changes when it started'; elif [ -n '$(gate_narrowed)' ]; then gw='$(gate_narrowed) from the environment narrowed it: unset it'; elif [ "$$(git rev-parse -q --verify HEAD 2>/dev/null)" != "$$gc" ]; then gw='HEAD moved while it ran'; elif ! gk=$$(gate_key) || [ -z "$$gk" ]; then gw="a leg left files git sees as changes (remove them, or add them to .gitignore): $$(git -c core.fsmonitor=false status --porcelain --untracked-files=all 2>/dev/null 8<&- 9<&- | head -n 5 | tr '\n' ';')"; elif ! { mkdir -p "$$gk" && printf 'commit %s\nran%s\nfailed%s\n' "$$gc" "$$ran" "$$failed" > "$$gk/.gate.$$$$" && mv -f "$$gk/.gate.$$$$" "$$gk/.gate"; }; then gw='its record could not be written'; fi; [ -z "$$gw" ] || printf '\ngate: NOT RECORDED: %s. worktree.py ready and land will ask for this gate again\n' "$$gw" >&2;; esac; \
	if [ -n "$$R" ]; then for d in "$${R%/*}"/*/; do [ ! -d "$$d" ] || [ -n "$$(find "$$d" -type f -mmin -1440 2>/dev/null)" ] || find "$$d" -depth -delete 2>/dev/null || :; done; fi; \
	if [ -n "$$first" ]; then printf '\n✗ make check FAILED:%s (every leg ran that runs first, up to this one; the others were not run)\n' "$$first"; exit 1; fi; \
	if [ -n "$$failed" ]; then printf '\n✗ make check FAILED:%s (every leg ran%s; each one is above)\n' "$$failed" "$${skipped:+ that the change can reach; skipped:$$skipped}"; exit 1; fi; \
	case '$(filter-out -%,$(firstword $(MAKEFLAGS)))' in *n*) printf '\nmake -n: the legs above were printed, not run, so make %s gives no verdict\n' "$$G"; exit 1;; esac; \
	printf '\n✓ make %s: every leg passed (%s)%s%s\n' "$$G" "$${ran# }" "$${reused:+, on an earlier run on this tree:$$reused}" "$${skipped:+; skipped, as no path the change makes can reach them:$$skipped (make check runs them)}"

# The close-out gate (v13): `make check` with only the legs the change can reach, its test leg the test
# block's `test-affected`.
.PHONY: land-gate
land-gate: override LUXARCH_LAND_GATE_RUN = $(land_gate_alone)
land-gate: check ## The close-out gate (and the land queue's): make check with only the legs the change can reach (every leg when it cannot tell)
	@:

# FLEET-ONBOARDING-STANDARD §5: proves the repo is ONBOARDED (all three guards wired and
# honest, privacy wired, history clean). It never judges red/green: that is `check`, so a
# luxaudit exit of 1 (findings) is fine here and anything above it means no verdict.
# make EXECUTES any line naming `$(MAKE)`, even under `make -n`, so the guards sit in a sub-make,
# which dry-runs them, and a dry run prints no verdict.
onboard-check: ## Prove the repo is onboarded: all three guards on + honest + privacy wired (NOT green)
	+@$(REFUSE_IGNORED)true
	@$(SKIP_NO_REGISTRY); fail=0; \
	$(MAKE) --no-print-directory onboard-guards || fail=1; \
	$(MAKE) -s gitleaks >/dev/null 2>&1 || { echo "gitleaks failed over FULL history (secrets or a non-fleet commit identity) — scrub before onboarding is complete"; fail=1; }; \
	case '$(filter-out -%,$(firstword $(MAKEFLAGS)))' in *n*) exit 0;; esac; \
	[ $$fail -eq 0 ] && echo "onboard-check: all three guards on + honest + privacy wired + history clean ✓" || { echo "onboard-check FAILED"; exit 1; }

onboard-guards:
	@set +e; $(SKIP_NO_REGISTRY); fail=0; A=$$(mktemp); trap 'rm -f "$$A"' EXIT; trap 'exit 130' INT TERM HUP; \
	$(GUARD_RUN) $(LUXARCH_IMAGE)  --version      >/dev/null || { echo "luxarch not wired"; fail=1; }; \
	$(GUARD_RUN) $(LUXARCH_IMAGE)  --assert-scans >/dev/null 2>&1 || { echo "luxarch: a rule family scanned NOTHING (hollow green)"; fail=1; }; \
	$(GUARD_RUN) $(LUXLINT_IMAGE)  --preflight    >/dev/null || { echo "mypy tail NOT honest (luxlint --preflight)"; fail=1; }; \
	a=0; $(GUARD_RUN) $(LUXAUDIT_IMAGE) >"$$A" 2>&1 || a=$$?; \
	grep -q "scan could not run" "$$A" && { echo "luxaudit can't scan — supply-chain blind"; fail=1; }; \
	[ "$$a" -le 1 ] || { echo "luxaudit exited $$a without a verdict — supply-chain blind"; fail=1; }; \
	$(GUARD_RUN) $(LUXLINT_IMAGE)  --version      >/dev/null || { echo "luxlint not wired"; fail=1; }; \
	$(GUARD_RUN) $(LUXAUDIT_IMAGE) --version      >/dev/null || { echo "luxaudit not wired"; fail=1; }; \
	[ -f hooks/pre-commit ] || { echo "secret git-hooks NOT wired (luxlint --emit-hooks | sh, commit hooks/)"; fail=1; }; \
	[ "$$(git config core.hooksPath)" = hooks ] || { echo "core.hooksPath is not hooks/ — the secret hooks never fire"; fail=1; }; \
	[ ! -d .github/workflows ] || { echo "public CI present — make check is the sole gate (remove .github/workflows)"; fail=1; }; \
	! sed 's/#.*//' Makefile | grep -qE '^[[:space:]]+[^#]*\bruff[[:space:]]+format\b' || { echo "Makefile runs a bare 'ruff format' — use 'luxlint --format'"; fail=1; }; \
	exit $$fail

##@ Quality

honest: ## HONESTY gate — fails iff a rule family scanned nothing or the mypy run is dishonest (never on reds)
	@set +e; $(SKIP_NO_REGISTRY); \
	$(GUARD_RUN) $(LUXARCH_IMAGE) --assert-scans >/dev/null; scans=$$?; \
	$(GUARD_RUN) $(LUXLINT_IMAGE) --preflight; preflight=$$?; \
	if [ $$scans -ne 0 ] || [ $$preflight -ne 0 ]; then \
	  echo "honest FAILED (luxarch --assert-scans=$$scans luxlint --preflight=$$preflight)"; exit 1; \
	fi

lint: ## luxlint — canonical ruff + format + markdown + repo rules (mount-only)
	@$(SKIP_NO_REGISTRY); \
	$(GUARD_RUN) $(LUXLINT_IMAGE)

# The type leg is mount-only: the fleet's typed dependency set is baked into the luxlint
# image, so there is no in-repo tail and nothing is pip-installed (luxlint --doc ONBOARDING §3).
mypy: ## luxlint --mypy — canonical mypy config + [mypy].baseline ratchet (mount-only)
	@$(SKIP_NO_REGISTRY); \
	$(GUARD_RUN) $(LUXLINT_IMAGE) --mypy

# TAIL AUDIT (luxarch --doc ONBOARDING, "Required in-repo tails"): brother_ql has NO
# required in-repo tail. It does not use import-linter, and the `library` rule pack is
# entirely static, so luxarch's mount-only run covers it.
arch: ## Architecture conformance via luxarch (pinned; mount-only; reads .luxarch.toml)
	@$(SKIP_NO_REGISTRY); \
	$(GUARD_RUN) $(LUXARCH_IMAGE)

audit: ## Dependency CVEs via luxaudit (pinned; mount-only; live advisory feed; reads .luxaudit.toml)
	@$(SKIP_NO_REGISTRY); \
	$(GUARD_RUN) $(LUXAUDIT_IMAGE)

# The audit-only pinned set luxaudit scans (luxaudit --doc DEPENDENCY-DECLARATION, "A library
# with dependency RANGES and no lockfile"). brother_ql ships ranges on purpose — pinning is
# the consuming application's job — so this compiles today's resolution of those ranges.
# A REPORTING artifact, never an install or deploy input. Rerun whenever
# [project].dependencies changes: a stale compile is a stale audit. `--upgrade` because uv
# otherwise keeps the pins already in the output file, so a rerun never picks up a fixed release.
#
# Runs as the repo owner (like format/build), so the compiled file is never root-owned;
# HOME=/tmp gives the user-level uv install and its cache somewhere writable.
audit-lock: ## Recompile requirements/audit.txt from the pyproject ranges (audit-only; rerun when deps change or before trusting make audit)
	docker run --rm --user $(REPO_UID):$(REPO_GID) -e HOME=/tmp -v $(CHECKOUT):/repo -w /repo $(TAIL_IMAGE) \
	  sh -c 'pip install -q --user --root-user-action=ignore uv >/dev/null \
	         && mkdir -p requirements \
	         && python -m uv pip compile --upgrade pyproject.toml -o requirements/audit.txt'

# The canonical fixer (FLEET-ONBOARDING-STANDARD §2.1): ruff safe fixes + ruff format with
# the CHECKED config, and mdformat-gfm for Markdown (GFM tables survive). It prints which
# rules it applied, so any surprising rewrite is attributable. Never a bare `ruff format`
# or `mdformat` — either one formats with a config the gate does not check.
format: ## Apply every canonical formatter in place (luxlint --format) — writes to host
	@$(SKIP_NO_REGISTRY); \
	$(GUARD_RUN) --user $(REPO_UID):$(REPO_GID) $(LUXLINT_IMAGE) --format

# The canonical pytest config is emitted by luxlint and run in the tail image — a local
# pytest config is a red (test.no_local_pytest_config).
#
# src-layout discipline, and the whole reason a library uses src/: the package is
# installed NON-editable first, so `import brother_ql` resolves to site-packages. The
# repo root carries no importable `brother_ql/` directory to shadow it, so the suite is
# provably exercising the INSTALLED artifact — a packaging bug (a missing module, absent
# package-data) fails the tests instead of hiding behind a repo-relative import.
#
# pytest-asyncio is required, not optional: the canonical config sets `asyncio_mode =
# auto` under `--strict-config`, so without the plugin pytest aborts on an unknown ini
# key (exit 4, "no tests ran") — which reads as a pass in a careless tail.
#
# Coverage is the library recipe from `luxlint --playbook test-suite`: measure (branch
# coverage under sysmon, --source the installed package), then feed `coverage report` to
# `--coverage-ratchet` against [test].coverage_min in a SECOND step. Never a pipe: under
# /bin/sh the pipe's status is the ratchet's, so a failing suite would exit 0. A failing
# suite exits with its own status before the ratchet runs; otherwise the ratchet's wins.
#
# Hardened by an adversarial pass, matching `luxarch --emit test-block`:
# - the emitted config must arrive (`|| exit 2`), or pytest silently runs WITHOUT it
#   (no --strict-config, no filterwarnings=error) and passes;
# - the config lives in the run's own temp dir, never the repo root, so two runs in one
#   tree cannot delete each other's config mid-run;
# - the source is mounted read-only with PYTHONDONTWRITEBYTECODE, so nothing lands in it;
# - the wheel is built in a container of its own with the pinned build tools (what `make build`
#   builds), and the suite's container sees the repo with src/ hidden under an empty tmpfs, so no
#   import, runpy, exec or subprocess can test the tree in the wheel's place;
# - `coverage report --precision=2`: a whole-percent report rounds 89.5% up to "90%" and
#   passes a floor of 90;
# - the suite's container is capped like every guard run (guard_caps).
test: ## pytest against the INSTALLED package (canonical config), then the coverage ratchet
	@set +e; $(SKIP_NO_REGISTRY); D=$$(mktemp -d); trap 'rm -rf "$$D"' EXIT; trap 'exit 130' INT TERM HUP; \
	$(GUARD_RUN) $(LUXLINT_IMAGE) --emit-config pytest > "$$D/pytest.ini" || exit 2; \
	docker run --rm $(guard_caps) -v $(CHECKOUT):/repo:ro -w /repo -v "$$D":/out -e PYTHONDONTWRITEBYTECODE=1 $(TAIL_IMAGE) \
	  sh -c '$(PIN_BUILD_TOOLS) && python -m build -q --no-isolation --wheel --outdir /out/wheel . >/dev/null' \
	  || { echo "$@: the wheel did not build with the pinned build tools" >&2; exit 2; }; \
	docker run --rm $(guard_caps) -v $(CHECKOUT):/repo:ro --mount type=tmpfs,destination=/repo/src -w /repo -v "$$D":/out -e PYTHONDONTWRITEBYTECODE=1 $(TAIL_IMAGE) \
	  sh -c 'pip install -q --root-user-action=ignore pytest pytest-asyncio coverage >/dev/null \
	         && pip install -q --root-user-action=ignore /out/wheel/*.whl >/dev/null \
	         && export COVERAGE_CORE=sysmon COVERAGE_FILE=/out/.coverage \
	         && python -m coverage run --branch --source=brother_ql -m pytest -c /out/pytest.ini --rootdir=/repo -p no:cacheprovider \
	         && python -m coverage report --precision=2 > /out/coverage.txt'; rc=$$?; \
	[ $$rc -ne 137 ] || echo "$@: the suite's container was killed (exit 137), most likely at its memory cap (HEAVY_MEMORY $(HEAVY_MEMORY)): raise HEAVY_MEMORY in Makefile.local" >&2; \
	[ $$rc -eq 0 ] || exit $$rc; \
	c=0; $(GUARD_RUN) -i $(LUXLINT_IMAGE) --coverage-ratchet < "$$D/coverage.txt" > "$$D/ratchet.txt" || c=$$?; \
	sed -n '/coverage ratchet/,$$p' "$$D/ratchet.txt"; exit $$c

##@ Secrets

# gitleaks (luxlint --doc ONBOARDING §4a). The config is FLEET-OWNED and emitted at scan
# time, NEVER committed — it carries the org denylist (internal infra domain / retired
# identity), so a committed copy would print the very strings it forbids.
# `secret.no_local_gitleaks_config` reds a repo that carries its own .gitleaks.toml.
# Per-repo known-non-secret carve-outs belong in .luxlint.toml [gitleaks].allow.
#
# Both targets fire on their own via the committed git hooks in hooks/ (core.hooksPath,
# installed by `luxlint --emit-hooks | sh`): pre-commit runs gitleaks-staged, pre-push runs
# gitleaks. That is the belt; `make check` is the braces.
# luxarch:gitleaks asset v35 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit gitleaks`.
# ── The privacy gate: EVERY surface a commit publishes ──────────────────────────────────────────
# Emitted by `luxarch --emit gitleaks`. Drop in verbatim.
#
# `gitleaks` scans DIFF CONTENT. A commit's author/committer address lives in the commit object
# HEADER and never appears in a patch, so no content rule can ever match it — it is a surface the
# scanner does not read. A repo reported `no leaks found` over 963 commits while 29 of them carried a
# personal address in both the author and committer fields, and it would have reported exactly the
# same thing after the scrub: identical output, opposite truth. Measured across the fleet, EIGHT
# repos carry a personal address in history and two of them are PUBLIC.
#
# v13: the commit MESSAGE is a third surface, and through v12 nothing read it. It is neither a patch
# nor the header, so a message naming an org-denylisted host passed the staged scan, the full-history
# scan and the push hook: seven commits in one public repo, found only when a file repeated the name.
# Every commit and annotated-tag message in history is now scanned with the same config as file
# content, and `gitleaks-commit-msg` scans the message being written (run by hooks/commit-msg).

# The fleet's makefiles need GNU make 4 or later. macOS ships GNU make 3.81, which cannot read this
# block (nor some others) and would stop every target with a parse error. make reads lines in order,
# so this refusal comes first and says what to do: `brew install make`, then run `gmake` (or put
# "$(brew --prefix)/opt/make/libexec/gnubin" first on PATH, so `make` is GNU make 4).
$(if $(filter 3.%,$(MAKE_VERSION)),$(error REFUSING: GNU make $(MAKE_VERSION) is too old for this Makefile; it needs GNU make 4 or later. On macOS: brew install make; then run gmake))

# Commit identities this repo accepts. The fleet account's `users.noreply.github.com` address, plus
# GitHub's own web-UI committer. Widen ONLY for a real outside contributor, with a comment saying who.
# NOT for the org account's real address: a role mailbox in commit metadata is published with every
# clone exactly like a personal one (six fleet repos carried it, one PUBLIC). Its
# omission here is the policy, not an oversight: the answer is the scrub printed below, and the
# repo's agent performs it once the OWNER approves the force-push.
# Anchored on the CLOSING BRACKET, because the compared line is `Name <email>` — not a bare
# address. The first cut allowed `^noreply@github.com$$`, which can NEVER match a
# `Name <email>` line, so the GitHub web-UI identity was silently DENIED and the canonical
# recipe would have refused on any repo carrying a web-UI commit. Measured across the fleet: it
# denied 4 of 6 distinct identity lines instead of the 3 real offenders.
# It was missed because the only repo it was tested on has no web-UI commits, so the broken
# branch never ran. The bracket also closes a substring hole: unanchored,
# `<x@users.noreply.github.com.attacker.test>` would have been allowed.
# v11: the noreply address is `<local@users.noreply.github.com>`, and the local part has no `@`. v10's
# `<[^>]*users…` admitted `<dev.real@gmail.com.users.noreply.github.com>`, a real address in the clear.
# v12: the fleet ACCOUNT, not any noreply address. v11 accepted `<anyone@users.noreply.github.com>`, so a
# stranger's (or a second account's) noreply committer passed. Measured: the fleet's whole history holds
# exactly two noreply identities, the fleet account and GitHub's web-UI committer.
# The allowance is read from the makefile only: set it there, above this block, to add an identity.
# The identity pass refuses one from the environment or the command line, where a value left in
# the shell (`GIT_IDENTITY_OK=.`) would match every author and pass any identity. It is never
# exported, so a bare `export` in the makefile does not hand it to a sub-make as such a value.
# v27: an allowance other than this default is honoured only while every makefile make reads is a
# file this repository commits, unchanged from HEAD (its content compared): an untracked, edited,
# other-repository or space-named makefile refuses it, whatever that makefile holds.
GIT_IDENTITY_OK ?= <214140984\+luxardolabs@users\.noreply\.github\.com>$$|<noreply@github\.com>$$
unexport GIT_IDENTITY_OK

# The secret scanner, PINNED and MIRRORED in the fleet registry. The fleet bans a moving tag
# everywhere it can see one, and this used to ship `ghcr.io/gitleaks/gitleaks:latest` inside the asset every
# repo adopts verbatim: the privacy gate could not run with ghcr unreachable or the local copy pruned, and
# nothing recorded which scanner said "no leaks found". New detection rules still arrive, through the fleet's
# own mechanism: luxarch bumps this pin in a release, and `repo.emitted_assets_current` tells you to re-emit.
# v5: the HOST is never written here. v4 inlined the private registry, so dropping
# this asset in "verbatim" put the host into a committed Makefile, and on a public repo the fleet's
# own gitleaks disclosure tier refused the commit. The mirror lives beside the guards, so the ref is
# derived from wherever this repo already pulls luxlint (`$(LUXLINT)`, which the scan below needs
# anyway). It works whichever variable holds your guard registry (REGISTRY, LUXARCH_REGISTRY, …).
# Recursive `=` so it resolves at use, whatever order LUXLINT is defined in.
# v9: PINNED BY DIGEST, and buildable off-network. The digest is the scanner's identity; the registry is
# only where it is fetched from. Beside a registry-qualified `$(LUXLINT)` it pulls the fleet mirror; with
# a local guard build (`luxlint:local`, on a machine with no access to the fleet registry, such as an
# airgapped laptop) it pulls the public image. v8 derived `./gitleaks:…` there, an unpullable reference, so the
# privacy gate could not run at all. The mirror and the public image share the digest, so both
# resolve to the same bits, and a tampered or re-tagged copy fails the pull instead of scanning.
override GITLEAKS_IMAGE = $(if $(findstring /,$(LUXLINT)),$(dir $(LUXLINT)),zricethezav/)gitleaks:v8.30.1@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f

# v13: `/repo` is `$(CURDIR)`, this makefile's directory. v1-v12 mounted `$(PWD)`, the CALLER's shell
# directory, so `make -C <repo> gitleaks` run from another repo scanned THAT repo's history with THAT
# repo's config while the identity pass read this one: two repos' answers, reported as this one's.
# v15: a WORKTREE's `.git` is a file naming `<main>/.git/worktrees/<name>`, outside the `/repo` mount, so
# git failed in the container and gitleaks logged "not a git repository", scanned 0 commits and passed:
# from every agent worktree, the history scan before a push read nothing. git's common directory is now
# mounted at its own absolute path, where that pointer leads, and a scan that reports no commit scanned
# while the repo has commits is refused, whatever the cause.
# v16: every `tr` that reads history bytes runs under `LC_ALL=C`, as the `awk` beside it does. BSD/macOS
# `tr` checks its input against the locale and aborts ("Illegal byte sequence") on a non-UTF-8 byte, so
# on a Mac the commit-message pass died before gitleaks ran, and a credential in a commit message was
# never reported.
# v17: the same for every `sed`, `sort` and `grep` that reads history bytes. BSD `grep` erroring on a
# non-UTF-8 author name inside `|| true` left the identity pass empty, so it PASSED having read nothing.
# Every pass reads this checkout's repository, never one a caller's GIT_DIR (or a git hook's) names:
# the variables that point git elsewhere or change what it reads are unset for each pass.
# Every pass reads the commits a push publishes, never a local `git replace` that shows git another
# commit (another identity, message, path or content) in their place.
# The repository's own config cannot change what a pass reads either: each pass, the history scan's
# container included, runs git with these settings as command-line config, which outranks every config
# file. `core.useReplaceRefs=false`: git 2.39 (the git macOS ships) lets a repository's `true` turn
# replace refs back on over GIT_NO_REPLACE_OBJECTS. `i18n.logOutputEncoding=UTF-8`: a repository set to
# UTF-16 or UTF-32 output re-encodes every record git prints, the passes' header lines included, and
# the message and identity passes then read nothing. `core.bigFileThreshold=512m` (git's default): a
# lower one makes git treat every file as binary and print no patch. `diff.relative=false`: a relative
# diff drops every path outside the directory git runs in. `log.follow=false`: the binary pass reads
# one path per `git log`, which `log.follow` turns into following a rename to another file.
# `core.fsmonitor=false`: a repository's `true` (or a hook) has the passes' `git ls-files` and
# `git status` start an fsmonitor daemon, which inherits the gate's open descriptors and outlives
# the gate.
override GITLEAKS_GIT_CONFIG := GIT_CONFIG_COUNT=6 GIT_CONFIG_KEY_0=core.useReplaceRefs GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=i18n.logOutputEncoding GIT_CONFIG_VALUE_1=UTF-8 GIT_CONFIG_KEY_2=core.bigFileThreshold GIT_CONFIG_VALUE_2=512m GIT_CONFIG_KEY_3=diff.relative GIT_CONFIG_VALUE_3=false GIT_CONFIG_KEY_4=log.follow GIT_CONFIG_VALUE_4=false GIT_CONFIG_KEY_5=core.fsmonitor GIT_CONFIG_VALUE_5=false
override GITLEAKS_HISTORY_ENV := unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_GRAFT_FILE GIT_NAMESPACE GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM; export $(GITLEAKS_GIT_CONFIG);
.PHONY: gitleaks gitleaks-push gitleaks-staged gitleaks-commit-msg
# make's own flags are what MAKEFLAGS holds before ` -- `: a variable's value after it can read like a flag.
# Every container a scan runs is capped at HEAVY_MEMORY from the guard-run block. The scan runs one
# container at a time.
# A makefile without the guard-run block has no caps to read, and its containers run uncapped; one
# that defines `guard_caps` and leaves it empty is refused.
override gitleaks_caps = $(if $(strip $(value guard_caps)),$(guard_caps),$(if $(filter undefined,$(origin guard_caps)),,$(error REFUSING: guard_caps is defined and empty, so every scan container would run uncapped: re-emit luxarch --emit guard-run and do not set guard_caps again)))
override gitleaks_space := $(subst x,,x x)
override gitleaks_flags = $(subst :SP:, ,$(firstword $(subst :CUT:, ,$(subst $(gitleaks_space),:SP:,$(subst $(gitleaks_space)--$(gitleaks_space),:CUT:,x $(MAKEFLAGS))))))
override gitleaks_refusals = $(foreach v,MAKEFLAGS GNUMAKEFLAGS,$(if $(filter command,$(origin $(v))),$(error REFUSING: $(v) is given as a command-line variable, so the scan would run under flags it never saw: pass make's flags as flags)))$(if $(or $(findstring i,$(filter-out -%,$(firstword $(MAKEFLAGS)))),$(findstring t,$(filter-out -%,$(firstword $(MAKEFLAGS))))),$(error REFUSING: make -i or -t would let a finding pass: run the scan without it))$(if $(filter --eval=% -I% --include-dir%,$(gitleaks_flags)),$(error REFUSING: --eval or -I adds makefile text from outside, which could set the identity allowance: run the scan without it))$(if $(strip $(MAKEFILES)),$(error REFUSING: MAKEFILES ($(MAKEFILES)) reads other makefiles before this one: unset it))$(foreach v,SHELL .SHELLFLAGS,$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the scan would run in another shell)))$(if $(filter environment% command,$(origin MAKEFILE_LIST)),$(error REFUSING: MAKEFILE_LIST comes from the $(origin MAKEFILE_LIST), so the identity pass would read other makefiles: unset it))$(if $(findstring n,$(filter-out -% %=%,$(firstword $(MAKEFLAGS)))),,$(if $(filter command,$(origin CURDIR)),$(error REFUSING: CURDIR is on the command line, so the scan would read another repository's history and report it as this one's: use make -C <dir>)))$(if $(filter 0,$(MAKELEVEL)),$(foreach v,LUXLINT LUXLINT_IMAGE,$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the caller chose the image that decides this scan: set it in the makefile or Makefile.local))))
override gitleaks_no_waiver = if [ -e "$$D/t/.gitleaksignore" ]; then mv "$$D/t/.gitleaksignore" "$$(mktemp -d "$$D/t/gitleaksignore.XXXXXXXX")/"; fi;
unexport gitleaks_refusals gitleaks_no_waiver gitleaks_flags gitleaks_space gitleaks_caps
# The working-tree pass's make reading (python3 in the luxlint image, no network); what the builds it
# finds send is laid out and copied by the gitleaks-context block, pasted below the gitleaks-objects
# block (`luxarch --emit gitleaks-context`), which also holds the rest of this reader (`gitleaks_asker_py`,
# run after the text below). `builds` asks make which `docker build` / `buildx build`
# each target of each makefile git lists runs, and prints `B <context> <Dockerfile>` for each (`N <dir>
# <Dockerfile>` for a named `--build-context`), repo-relative, and `U <Dockerfile>` for one whose
# context it cannot read (an empty Dockerfile when that cannot be read either), with `R <Dockerfile>
# <makefile>: <target>` naming the recipe it is in (make is asked goal by goal for it), and `S <Dockerfile>` for
# one the image block (v31) builds in its commit copy, after the `cd GITLEAKS-COMMIT-SNAPSHOT` its
# `export_tree` prints under this dry run: that build sends only committed bytes, which history holds,
# so it adds no working-tree read (a directory of that name in the checkout is read as a directory).
# The copy is credited only in a recipe make's database places between the image block's or the
# artifact-image block's markers (v34), whose runtime guards keep each block's recipes its own: a
# recipe of the repo's that calls `export_tree` may add a working-tree file to the copy before it
# builds, so there the `cd` is unread. `A <makefile>: <target>` names the artifact-image block's
# (v2) artifact build, which this dry run cannot read and the block scans with gitleaks at publish. make never sees the
# repo's makefiles: it reads a mirror in which each is a rewritten copy (the MAKE variable renamed, `+`
# prefixes dropped, so no recipe line runs under `-n`; every file make's MAKEFILE_LIST names, whatever
# its name, and none it reads from outside the mirror) and every other entry links to the checkout,
# with CURDIR pinned to the real directory, as luxarch's own makefile rules read one. It runs as
# `nobody` (where the container lets it drop root), with the checkout read-only and no network. What
# runs is the makefiles' `$(shell ...)`, the same text `make gitleaks` itself has just evaluated. Each
# printed command is split as the shell splits it (`cd <dir>` followed, shell keywords and wrappers such
# as `timeout 900` read past, a command substitution one unreadable word, a docker build it still cannot
# read an unreadable build), and a build's context is its one positional word, each valued flag's value skipped.
# Each goal is asked alone (MAKECMDGOALS is that goal), the default goal with none, a name no rule makes
# where `.DEFAULT` has a recipe; a goal whose dry run fails, or a makefile make generates as it reads
# it, is unread, named. A pattern rule is asked for each name that instances it, each sub-make for its
# goals with its `NAME=value` arguments, inherited variables and the environment make (`$(MAKE)` reads
# as `make GITLEAKS_ENV=<hex>`) and the shell hand it: a `for` variable with each word, another shell
# value as a stand-in and without it (unread where the stand-in reaches a build). Under `.ONESHELL`
# each line is read in every directory the recipe may have moved to; what cannot be asked is unread.
# A build that may run on the legacy builder (DOCKER_BUILDKIT not true by the line, the shell, make
# or the caller; podman) reads the context's `.dockerignore` and each Dockerfile's own.
override define gitleaks_stage_py
import os, sys
mode, w, d = sys.argv[1], os.fsencode(sys.argv[2]), os.fsencode(sys.argv[3])
if mode == "builds":
    import posixpath, re, shlex, subprocess, tempfile, time
    from concurrent.futures import ThreadPoolExecutor
    wr = os.fsdecode(w)
    base = tempfile.mkdtemp()
    os.chmod(base, 0o755)
    top = os.path.join(base, "r")
    ents = ("GNUmakefile", "makefile", "Makefile")
    def mkfile(n):
        return n in ents or n.startswith("Makefile") or n.endswith(".mk")
    mks, need = set(), {wr}
    with open(os.path.join(d, b"names"), "rb") as h:
        listed = {os.fsdecode(n) for n in h.read().split(b"\0") if n}
    held = set()  # each directory git lists a file under
    for x in listed:
        x = posixpath.dirname(x.rstrip("/"))
        while x and x not in held:
            held.add(x)
            x = posixpath.dirname(x)
    for here, dirs, files in os.walk(wr):
        # a nested repository git lists no file of (a submodule, an agent's worktree) holds no makefile
        # this checkout's make starts from; one a makefile includes is copied on demand
        dirs[:] = [x for x in dirs if x not in (".git", "node_modules", ".venv", "venv", "__pycache__") and not (os.path.lexists(os.path.join(here, x, ".git")) and os.path.relpath(os.path.join(here, x), wr) not in held)]
        for f in files:
            if mkfile(f):
                mks.add(os.path.join(here, f))
                p = here
                while p not in need:
                    need.add(p)
                    p = os.path.dirname(p)
    sub = re.compile(r"\$([({])MAKE([)}])")
    plus = re.compile(r"(?m)^(\t[@\- ]*)\+")
    for real in sorted(need, key=len):
        dst = top + real[len(wr):]
        os.makedirs(dst, exist_ok=True)
        os.chmod(dst, 0o755)
        for e in os.scandir(real):
            out = os.path.join(dst, e.name)
            if e.path in need and e.is_dir(follow_symlinks=False):
                continue
            if e.path in mks and e.is_file(follow_symlinks=False):
                with open(e.path, encoding="utf-8", errors="surrogateescape") as h:
                    t = h.read()
                with open(out, "w", encoding="utf-8", errors="surrogateescape") as h:
                    h.write(plus.sub(r"\1", sub.sub(r"$\1GITLEAKS_SUBMAKE\2", t)))
                os.chmod(out, 0o644)
            else:
                os.symlink(e.path, out)
    def own_copy(q):
        # the mirror path `q` becomes a rewritten copy of the file it stands for, each directory on the
        # way a real mirror directory; False when it is not under the mirror or names no file
        q = os.path.normpath(q)
        if q != top and not q.startswith(top + "/"):
            return False
        at = top
        for part in q[len(top) + 1:].split("/")[:-1]:
            at = os.path.join(at, part)
            if os.path.islink(at):
                real = os.readlink(at)
                if not os.path.isdir(real):
                    return False
                os.unlink(at)
                os.mkdir(at, 0o755)
                for e in os.scandir(real):
                    os.symlink(e.path, os.path.join(at, e.name))
            elif not os.path.isdir(at):
                return False
        if not os.path.islink(q):
            return os.path.isfile(q)
        real = os.readlink(q)
        if not os.path.isfile(real):
            return False
        with open(real, encoding="utf-8", errors="surrogateescape") as h:
            t = h.read()
        os.unlink(q)
        with open(q, "w", encoding="utf-8", errors="surrogateescape") as h:
            h.write(plus.sub(r"\1", sub.sub(r"$\1GITLEAKS_SUBMAKE\2", t)))
        os.chmod(q, 0o644)
        return True
    env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": "/nonexistent", "LANG": "C.UTF-8",
           "GIT_DIR": os.path.join(wr, ".git"), "GIT_WORK_TREE": wr, "GIT_CONFIG_COUNT": "1",
           "GIT_CONFIG_KEY_0": "safe.directory", "GIT_CONFIG_VALUE_0": "*"}
    drop = [os.geteuid() == 0]
    end = time.monotonic() + 240
    # `$(MAKE)` is `make GITLEAKS_ENV=<hex>`: the environment make hands that line (its exports, the
    # target's own included), so a sub-make is asked under the variables it would get
    submk = "GITLEAKS_SUBMAKE=make GITLEAKS_ENV=$(shell env -0 | od -An -v -tx1 | tr -d ' \\n')"
    def run(args, cwd, rel, more=None, cvars=()):
        t = max(1, min(60, end - time.monotonic()))
        a = ["make", *args, *cvars, submk, "CURDIR=" + posixpath.join(wr, rel).rstrip("/")]
        kw = dict(cwd=cwd, env={**env, **(more or {})}, capture_output=True, text=True, errors="surrogateescape", timeout=t, check=False)
        if drop[0]:
            try:
                return subprocess.run(a, user=65534, group=65534, extra_groups=[], **kw)
            except PermissionError:
                drop[0] = False
        return subprocess.run(a, **kw)
    vf = set("-t --tag --target -f --file --platform --build-arg --output -o --label --cache-from --cache-to --secret --ssh --progress --builder --iidfile --metadata-file --network --build-context --shm-size --add-host --allow --annotation --attest --sbom --provenance --call --cgroup-parent --ulimit --memory -m --memory-swap --cpu-shares -c --cpu-period --cpu-quota --cpuset-cpus --cpuset-mems --isolation --security-opt --label-file --policy".split())
    gv = set("-H --host --context -c --config -l --log-level --tlscacert --tlscert --tlskey".split())
    runs = set("run exec create start push pull tag rm rmi ps images inspect logs cp kill stop restart network volume login logout save load".split())
    found = set()
    # where an unread build comes from, for the refusal to name: `<makefile>: <target>`, or the
    # makefile alone when make could not be asked about it
    whence = [""]
    def unread(key):
        found.add(("U", key))
        found.add(("R", key, re.sub(r"[\x00-\x1f\x7f]", "?", whence[0])))
    # the image block's commit copy (v29): its builds send only committed bytes
    snap, incopy = "GITLEAKS-COMMIT-SNAPSHOT", "\0copy"
    # v34: which emitted block each recipe a dry run prints is written in. The dry runs are asked
    # with `--trace`, so before each recipe's lines make names the file, line and target it reads the
    # recipe from (a prerequisite's, a dot-named target's, each its own). Only the lines of a recipe
    # between the image block's or the artifact-image block's markers, which their runtime guards
    # confine to the block, build in the copy as the block writes it; a recipe of the repo's own that
    # calls `export_tree` can add a working-tree file to the copy before it builds, so there the `cd`
    # into the copy is unread, as it is in a block recipe that a target- or pattern-specific value
    # set outside the markers reaches. `artifact` (v2 and later) scans what ARTIFACT_BUILD writes
    # before the image is built.
    emit = [frozenset()]
    marks = (("image", re.compile(r"# luxarch:image-block asset v(\d+) "), "# luxarch:image-block end"),
             ("artifact", re.compile(r"# luxarch:artifact-image asset v(\d+) "), "# luxarch:artifact-image end"))
    traced = re.compile(r"(.+?):(\d+): (?:update target|target) '(.*?)'(?: due to: .*| does not exist\.?)?")
    setat = re.compile(r"# (?:makefile|'override' directive) \(from '(.*)', line (\d+)\)$")
    def emitted_at(cwd, f, n):
        # the blocks line n of makefile f is inside: each block's one marker and one end marker in f
        try:
            with open(os.path.join(cwd, f), encoding="utf-8", errors="surrogateescape") as h:
                lines = h.read().split("\n")
        except OSError:
            return frozenset()
        here = set()
        for kind, start, end in marks:
            s = [(i, int(m.group(1))) for i, x in enumerate(lines, 1) for m in [start.match(x)] if m]
            e = [i for i, x in enumerate(lines, 1) if x.startswith(end)]
            if len(s) == 1 and len(e) == 1 and s[0][0] < n < e[0]:
                here.add(kind if kind == "image" or s[0][1] >= 2 else kind + "-v1")
        return frozenset(here)
    graphs = {}
    def db_graph(db):
        # from make's database: each target's prerequisites and where its recipe is written, and
        # each target- and pattern-specific value with where it is set
        if db not in graphs:
            pre, where, tvals, pvals = {}, {}, [], []
            for blk in db.split("\n# Files\n", 1)[-1].split("\n\n"):
                ls = blk.strip("\n").split("\n")
                m = rule.match(block(blk)[0])
                for t in m.group(1).split() if m else ():
                    pre.setdefault(t, set()).update(w for w in block(blk)[0][m.end():].split(";", 1)[0].split() if w != "|")
                    for x in ls:
                        r = re.match(r"#  recipe to execute \(from '(.*)', line (\d+)\):$", x)
                        if r:
                            where.setdefault(t, set()).add((r.group(1), int(r.group(2))))
                for i, x in enumerate(ls[:-1]):
                    r = setat.match(x)
                    if r and tvar.match(ls[i + 1]):
                        tvals.append((ls[i + 1].split(":", 1)[0].strip(), r.group(1), int(r.group(2))))
            if "\n# Pattern-specific Variable Values\n" in db:
                pat = None
                sect = db.split("\n# Pattern-specific Variable Values\n", 1)[1]
                for x in re.split(r"\n# (?:Directories|Implicit Rules|Files)\n", sect, maxsplit=1)[0].split("\n"):
                    if re.fullmatch(r"\S.* :", x):
                        pat = x[:-2].strip()
                    r = setat.match(x)
                    if r and pat:
                        pvals.append((pat, r.group(1), int(r.group(2))))
            graphs[db] = (pre, where, tvals, pvals)
        return graphs[db]
    def credited(ctx, key):
        # the emitted blocks a recipe the dry run printed (key: the file, line and target `--trace`
        # named) is written in: its target one this dry run reaches from its goals, make's database
        # placing that target's one recipe there, and no target- or pattern-specific value set
        # outside the markers reaching it (its own, or one it inherits from a target that reaches it)
        if ctx is None or key is None:
            return frozenset()
        (db, cwd, goals), (f, n, t) = ctx, key
        pre, where, tvals, pvals = db_graph(db)
        if where.get(t) != {(f, n)}:
            return frozenset()
        def down(g):
            seen, todo = set(), [g]
            while todo:
                x = todo.pop()
                if x not in seen:
                    seen.add(x)
                    todo += pre.get(x, ())
            return seen
        reach = set().union(*(down(g) for g in goals)) if goals else set()
        if t not in reach:
            return frozenset()
        up = {a for a in reach if t in down(a)}
        if any(T in up and not emitted_at(cwd, F, N) for T, F, N in tvals) or any(
                not emitted_at(cwd, F, N) and any(re.fullmatch(re.escape(P).replace("%", ".*", 1), a) for a in up)
                for P, F, N in pvals):
            return frozenset()
        return emitted_at(cwd, f, n)
    def rel_of(p, cwd):
        if p.startswith("/"):
            for pre in (wr, top):
                if p == pre or p.startswith(pre.rstrip("/") + "/"):
                    return posixpath.normpath(p[len(pre):].lstrip("/") or ".")
            return posixpath.normpath(p)
        return posixpath.normpath(posixpath.join(cwd, p))
    def spelled(p):
        # p (relative to the checkout) as its directories spell it. On a case-insensitive mount
        # (Docker Desktop on macOS) `makefile` opens `Makefile`, as make finds it there; the mirror,
        # on the container's case-sensitive filesystem, holds each file under its entry's own name
        out = ""
        for part in p.split("/"):
            if part in ("", ".", ".."):
                out = posixpath.join(out, part) if part else out
                continue
            try:
                names = os.listdir(os.path.join(wr, out))
            except OSError:
                return p
            if part not in names and os.path.lexists(os.path.join(wr, out, part)):
                m = [n for n in names if n.casefold() == part.casefold()]
                part = m[0] if len(m) == 1 else part
            out = posixpath.join(out, part)
        return posixpath.normpath(out) if out else p
    home = os.path.realpath(wr)
    def real(p):
        # a path through a symlink is the file or directory it reaches, which the build reads; one
        # that leaves the checkout is absolute, so the context is refused as outside it
        r = os.path.realpath(os.path.join(home, p))
        return "." if r == home else r[len(home) + 1:] if r.startswith(home + "/") else r
    def bad(x):
        # an expansion, a glob, a placeholder another program fills (xargs' `{}`) or a stand-in
        return any(c in x for c in "$`*?[{\x01") or x == ""
    def build(words, cwd, legacy=False):
        i = 1
        while i < len(words) and words[i].startswith("-"):
            i += 2 if words[i] in gv else 1
        rest = words[i:]
        # buildx always builds with BuildKit; podman is another builder, read as one that may not be
        legacy = posixpath.basename(words[0]) == "podman" or legacy and rest[:1] != ["buildx"]
        if rest[:1] == ["build"]:
            rest = rest[1:]
        elif len(rest) > 1 and rest[0] in ("buildx", "image", "builder") and rest[1] == "build":
            rest = rest[2:]
        elif rest[:1] and rest[0] in runs:
            return None  # a command that builds nothing (`docker run … pnpm build`)
        else:
            return False
        pos, df, named, j = [], None, [], 0
        while j < len(rest):
            a = rest[j]
            if a in ("-f", "--file") and j + 1 < len(rest):
                df, j = rest[j + 1], j + 2
                continue
            if a.startswith("--file="):
                df = a[7:]
            elif a.startswith("-f") and not a.startswith("--") and len(a) > 2:
                df = a[2:].lstrip("=")
            elif a == "--build-context" and j + 1 < len(rest):
                named.append(rest[j + 1])
                j += 2
                continue
            elif a.startswith("--build-context="):
                named.append(a[16:])
            elif a in vf:
                j += 2
                continue
            elif a == "-" or not a.startswith("-"):
                pos.append(a)
            j += 1
        if len(pos) == 1 and ("://" in pos[0] or pos[0].startswith("git@")):
            return True
        spelled = df if df is not None else posixpath.join(pos[0], "Dockerfile") if len(pos) == 1 else ""
        if cwd == incopy:
            found.add(("S", posixpath.normpath(spelled) if spelled else ""))
            return True
        if df == "-":  # a Dockerfile from stdin: which one it is cannot be read
            unread("")
            return True
        if bad(spelled):
            key = ""
        elif cwd is None:
            key = posixpath.normpath(spelled)
        else:
            key = real(rel_of(spelled, cwd))
        if cwd is None or len(pos) != 1 or pos[0] == "-" or bad(pos[0]):
            unread(key)
            return True
        # BuildKit reads `<Dockerfile>.dockerignore` by the name the build spells, a symlink's own
        # name included, so a build's Dockerfile field is that spelling; `key` is the file it reaches
        # the legacy builder reads only the context's `.dockerignore` (docker/cli, cli/command/image/
        # build.go runBuild: `build.ReadDockerignore(contextDir)`), never `<Dockerfile>.dockerignore`:
        # an empty Dockerfile field reads the context under each ignore file either builder may take
        ctx, dfr = real(rel_of(pos[0], cwd)), "" if bad(spelled) or legacy else rel_of(spelled, cwd)
        found.add(("B", ctx, dfr))
        for n in named:
            v = n.split("=", 1)[1] if "=" in n else ""
            if v and "://" not in v and not v.startswith("docker-image:") and not v.startswith("oci-layout:"):
                found.add(("N", "U" if bad(v) else real(rel_of(v, cwd)), key))
                if bad(v):
                    found.add(("R", key, re.sub(r"[\x00-\x1f\x7f]", "?", whence[0])))
        return True
    keywords = {"then", "else", "elif", "do", "if", "while", "until", "{", "!"}
    def fresh():  # a shell: what it sets (None: unset), exports, loops over, and whether that is unknown
        return {"v": {}, "x": set(), "blind": False, "loop": {}}
    shs, curtext, legacy_env = [fresh()], [""], [False]  # its text; DOCKER_BUILDKIT may pick the legacy builder
    wrappers = {"env": {"-u", "-C", "-S", "--chdir", "--unset", "--split-string"}, "exec": {"-a"}, "command": set(), "nohup": set(), "time": set(),
                "sudo": {"-u", "-g", "-C", "-D", "-h", "-p", "-U", "--chdir"}, "nice": {"-n"},
                "xargs": {"-I", "-n", "-P", "-L", "-d", "-E", "-s", "-a"}, "timeout": {"-s", "-k"}}
    def redir(t):
        return bool(t) and set(t) <= set("<>&|") and ("<" in t or ">" in t)
    def ansi_end(s, j):
        # the index of the `'` that closes bash's `$'...'` opened at s[j] (backslash escapes inside)
        j += 2
        while j < len(s) and s[j] != "'":
            j += 2 if s[j] == "\\" else 1
        if j >= len(s):
            raise ValueError("an ANSI-C quote never closes")
        return j
    def flat(s, subs):
        # each command substitution stands in as one word, `$S<n>`, and its body goes to `subs[n]` to be
        # read as a command of its own (a build inside one, `img=$(docker build -q ...)`, is a build), in
        # the directory the segment holding it runs in. A
        # substitution, backtick or quote that never closes raises: the line cannot be read
        if "\x01" in s:
            raise ValueError("the text holds the stand-in's marker")
        out, i, q = [], 0, ""
        while i < len(s):
            c = s[i]
            if q == "'":
                q = "" if c == "'" else q
                out.append(c)
                i += 1
            elif c == "\\" and i + 1 < len(s):
                out.append(s[i:i + 2])
                i += 2
            elif not q and s.startswith("$'", i):
                out.append("$S")
                i = ansi_end(s, i) + 1
            elif s.startswith("$(", i) or c == "`":
                j = i + 1
                if c == "`":
                    while j < len(s) and s[j] != "`":
                        j += 2 if s[j] == "\\" else 1
                    if j >= len(s):
                        raise ValueError("a backtick never closes")
                    # the shell drops one level of backslash from a backtick body before running it
                    subs.append(re.sub(r"\\([`$\\])", r"\1", s[i + 1:j]))
                else:
                    # count the parentheses the shell counts: none inside quotes or after a backslash
                    # (a sed pattern's `\(` or `'(every …'` is text, not a nested command)
                    # each open paren keeps the quote it opened in: a nested `$(` starts unquoted and
                    # its `)` returns to the quote around it; a plain `(` changes no quote
                    j += 1
                    sq, opened = "", [""]
                    while j < len(s) and opened:
                        d = s[j]
                        if sq == "'":
                            sq = "" if d == "'" else sq
                        elif d == "\\":
                            j += 1
                        elif not sq and s.startswith("$'", j):
                            j = ansi_end(s, j)
                        elif s.startswith("$(", j):
                            opened.append(sq)
                            sq = ""
                            j += 1
                        elif d in "'\"":
                            sq = "" if sq == d else (sq or d)
                        elif not sq and d == "(":
                            opened.append(None)
                        elif not sq and d == ")":
                            back = opened.pop()
                            if back is not None:
                                sq = back
                        j += 1
                    if opened:
                        raise ValueError("a command substitution never closes")
                    j -= 1
                    subs.append(s[i + 2:j])
                # numbered, so the body is read in the directory in force where it stands; marked
                # with a control character no recipe holds, so no shell variable reads as one
                out.append(f"\x01S{len(subs) - 1}\x01")
                i = j + 1
            else:
                if c in "'\"":
                    q = "" if q == c else (q or c)
                out.append(c)
                i += 1
        return "".join(out)
    shells = {"sh", "bash", "dash", "zsh", "ksh"}
    def line(text, cwd):
        subs, done = [], set()
        try:
            lx = shlex.shlex(flat(text, subs), posix=True, punctuation_chars=";&|()<>")
            lx.whitespace_split = True
            lx.commenters = ""
            toks = list(lx)
        except ValueError:
            if "build" in text or "bake" in text:
                unread("")
            return None
        stack, seg, cur = [], [], cwd
        def seg_done(seg, cur):
            # each substitution in this segment runs before its command, in the directory in force here
            for t in seg:
                for n in re.findall("\x01S(\\d+)\x01", t):
                    if int(n) >= len(subs):
                        unread("")
                    elif int(n) not in done:
                        done.add(int(n))
                        line(subs[int(n)], cur)
            k, out = 0, []
            while k < len(seg):
                t = seg[k]
                if redir(t):
                    k += 2
                elif t.isdigit() and k + 1 < len(seg) and redir(seg[k + 1]):
                    k += 3
                else:
                    out.append(t)
                    k += 1
            words = list(out)
            here = cur  # the directory this command runs in (a wrapper may change it for it alone)
            pre, blind, st = [], False, shs[0]  # its `NAME=value` prefixes; an environment it cannot know
            while out:
                if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", out[0]):
                    pre.append(tuple(out.pop(0).split("=", 1)))
                elif out[0] in keywords:
                    out.pop(0)
                elif out[0] in wrappers:
                    wrap = out.pop(0)
                    blind = blind or wrap == "sudo"
                    while out and out[0].startswith("-"):
                        flag = out.pop(0)
                        gone = (out[0] if flag in ("-u", "--unset") and out else flag[8:] if flag.startswith("--unset=")
                                else flag[2:] if re.fullmatch(r"-u[^-].*", flag) else None)
                        if wrap == "env" and gone:
                            pre.append((gone, None))  # `env -u NAME`: NAME unset
                        else:  # `env -i`, `-S`: what the command gets is not read
                            blind = blind or wrap == "env" and flag not in ("-0", "--null", "-v", "--debug")
                        if (wrap == "env" and (flag in ("-C", "--chdir") or flag.startswith("--chdir=")
                                               or (flag.startswith("-C") and len(flag) > 2))) or (
                                wrap == "sudo" and (flag in ("-D", "--chdir") or flag.startswith("--chdir="))):
                            here = None  # `env -C dir` runs the command elsewhere: unread
                        if flag in wrappers[wrap] and out:
                            out.pop(0)
                    if wrap == "timeout" and out:
                        out.pop(0)
                else:
                    break
            if not out:  # a shell assignment: a later sub-make gets it where it is exported
                st["v"].update(pre)
                return cur
            if out[0] == "for" and len(out) > 1:  # `for s in a b`: s is each word, read where they are
                st["loop"][out[1]] = out[3:] if out[2:3] == ["in"] and not any(bad(x) for x in out[3:]) else None
                return cur
            if out[0] in ("export", "declare", "typeset", "readonly", "local", "unset"):
                x = out[0] == "export" or any(re.fullmatch(r"-[A-Za-z]*x[A-Za-z]*", a) for a in out[1:])
                for a in out[1:]:
                    n, eq, v = a.partition("=")
                    if a.startswith("-"):
                        st["blind"] = st["blind"] or (out[0] == "export" and "n" in a)
                    elif out[0] == "unset":
                        st["v"][n] = None
                    else:
                        st["v"].update([(n, v)] if eq else [])
                        st["x"].update([n] if x else [])
                return cur
            # `set -a`, or a file sourced into the shell, sets what a later command's environment holds
            if out[0] in (".", "source") and len(out) > 1 or out[0] == "set" and any(re.fullmatch(r"-[A-Za-z]*a[A-Za-z]*", a) or a == "allexport" for a in out[1:]):
                st["blind"] = True
                return cur
            bk = dict(pre).get("DOCKER_BUILDKIT", st["v"].get("DOCKER_BUILDKIT", ""))
            legacy = (bk not in (None, "") and (bad(bk) or bk not in ("1", "t", "T", "TRUE", "true", "True"))) or (
                "DOCKER_BUILDKIT" not in dict(pre) and "DOCKER_BUILDKIT" not in st["v"] and (st["blind"] or legacy_env[0] or "DOCKER_BUILDKIT" in curtext[0]))
            if out[0] == "cd":
                if out[1:] == [snap] and cur not in (None, incopy) and not os.path.lexists(os.path.join(wr, cur, snap)):
                    if emit[0] & {"image", "artifact", "artifact-v1"}:
                        return incopy
                    unread("")  # a copy only an emitted block's recipe is credited with
                    return None
                if cur == incopy and len(out) == 2 and not out[1].startswith("/"):
                    return incopy
                if len(out) == 2 and not bad(out[1]) and cur is not None:
                    return rel_of(out[1], cur)
                return None
            if out[0] == "pushd":  # a cd that popd undoes; after popd the directory is unknown
                if len(out) == 2 and not bad(out[1]) and cur not in (None, incopy):
                    return rel_of(out[1], cur)
                return None
            if out[0] == "popd":
                return None
            # a command string handed to a shell (`sh -c '...'`) or to eval is read as a command
            if posixpath.basename(out[0]) in shells:
                flag = next((i for i, x in enumerate(out[1:], 1) if re.fullmatch(r"-[A-Za-z]*c[A-Za-z]*", x)), None)
                if flag is not None and flag + 1 < len(out):
                    line(out[flag + 1], here)
                    return cur
            if out[0] == "eval" and len(out) > 1:
                said = " ".join(out[1:])
                line(said, here)
                # a cd that eval runs moves this shell: where it lands is not read
                return None if re.search(r"(?:^|[\s;&|(])(?:cd|pushd|popd)\b", said) else cur
            # a sub-make of another makefile or directory is asked for its own builds below
            if posixpath.basename(out[0]) in ("make", "gmake"):
                submake(out[1:], here, pre, st, blind or st["blind"])
                return cur
            # `find ... -execdir docker build ...` builds in each found file's directory: unread
            if posixpath.basename(out[0]) == "find" and "-execdir" in out and "build" in words:
                unread("")
                return cur
            # a command handed to a wrapper this does not know (a shell function: `bg docker build …`)
            # is read from its docker word on; a build it does not read (`compose build`, `buildx bake`,
            # whose contexts its own file names) is unread
            at = next((i for i, x in enumerate(out) if posixpath.basename(x) in ("docker", "podman")), None)
            read = build(out[at:], here, legacy) if at is not None else False
            if read is False and ("build" in words or "bake" in words) and any(posixpath.basename(x) in ("docker", "podman") for x in words):
                unread("")
            return cur
        # a function runs its body where it is called, which this reading does not follow: a line
        # that defines one whose own body names a build is unread (a wrapper such as `bg() { "$@" & }`
        # names none, and the build it is handed is read at its call)
        for m in re.finditer(r"(?:^|[\s;&|(])(?:function\s+[A-Za-z_][\w-]*|[A-Za-z_][\w-]*\s*\(\s*\))\s*\{", text):
            k, depth = m.end(), 1
            while k < len(text) and depth:
                depth += {"{": 1, "}": -1}.get(text[k], 0)
                k += 1
            if re.search(r"(?:^|[\s;&|({`])(?:\S*/)?(?:docker|podman)\s(?:(?![;&|]).)*?(?<=\s)(?:buildx\s+|image\s+|builder\s+)?build(?=[\s;&|)}]|$)", text[m.end():k]):
                unread("")
                return None
        split = []
        for t in toks:
            if set(t) <= set(";&|()") and t:
                split += re.findall(r"&&|\|\||\|&|;;|[;&|()]", t)
            else:
                split.append(t)
        in_case = 0
        for t in split + [";"]:
            if t == "case" and not seg:
                in_case += 1
                seg.append(t)
            elif t == "esac" and not seg and in_case:
                in_case -= 1
            elif t == ")" and in_case:
                seg = []  # a case pattern ends here: no subshell closes
            elif t in ("&&", "||", ";", "|", "&", "|&", ";;"):
                cur = seg_done(seg, cur)
                seg = []
            elif t == "(":
                cur = seg_done(seg, cur)
                seg = []
                stack.append(cur)
            elif t == ")":
                seg_done(seg, cur)
                seg = []
                cur = stack.pop() if stack else cur
            else:
                seg.append(t)
        return cur  # the directory the shell is in after this line (None: unknown)
    def commands(out, cwd, one=False):
        # under .ONESHELL a recipe is one shell, and a dry run does not show where one recipe ends
        # and the next begins: each line is read in every directory it may run in, the recipe's
        # own (a new recipe) and each one the lines before it may have moved to
        buf, curs = "", {cwd}
        shs[0], curtext[0] = fresh(), ""
        def read(text):
            nonlocal curs
            if not one:  # each line is a shell of its own: what it sets ends with it
                shs[0], curtext[0] = fresh(), ""
            curtext[0] += "\n" + text
            got = {line(text, c) for c in sorted(curs, key=str)}
            curs = got | {cwd} if one else {cwd}
        for raw in out.splitlines():
            if not buf and raw.lstrip().startswith("#"):
                continue  # a comment: the shell ends it at this newline, a trailing `\` included
            if raw.endswith("\\"):
                buf += raw[:-1] + " "
                continue
            read(buf + raw)
            buf = ""
        if buf:
            read(buf)
    def oneshell(db):
        return re.search(r"(?m)^\.ONESHELL:", db.split("\n# Files\n", 1)[-1]) is not None
    # each `make -f <file>` / `make -C <dir>` a recipe runs: (directory, makefiles, goals, recipe)
    submakes, made_subs = [], set()
    mflags = set("-I -j -l -o -W --include-dir --jobs --load-average --old-file --assume-old --new-file --assume-new --what-if".split())
    # the make whose dry run is being read: its directory, makefiles, command-line variables and
    # environment, and the environment it exports to every recipe (asked once, for a line that
    # spells `make` itself rather than `$(MAKE)`)
    parent, genv = [None], {}
    skipenv = {"MAKEFLAGS", "MFLAGS", "GNUMAKEFLAGS", "MAKELEVEL", "MAKEOVERRIDES", "MAKE_TERMOUT", "MAKE_TERMERR",
               "MAKE_RESTARTS", "GITLEAKS_SUBMAKE", "GITLEAKS_ENV", "CURDIR"}
    def global_env(p):
        key = (p["cwd"], p["args"], tuple(sorted(p["env"].items())), tuple(p["cvars"].values()))
        if key not in genv:
            genv[key] = None
            try:
                q = run(["-n", "--no-print-directory", *p["hold"], *p["args"], "--eval=__gitleaks_env__: ; @: $(GITLEAKS_SUBMAKE)",
                         "__gitleaks_env__"], p["cwd"], p["rel"], p["env"], tuple(p["cvars"].values()))
                m = re.search(r"GITLEAKS_ENV=([0-9a-f]*)", q.stdout) if q.returncode == 0 else None
                if m:
                    genv[key] = dict(x.split("=", 1) for x in bytes.fromhex(m.group(1)).decode("utf-8", "surrogateescape").split("\0") if "=" in x)
                    genv[key]["MAKEFLAGS"] = re.sub(r"--eval=__gitleaks_env__:.*?GITLEAKS_SUBMAKE\)", "", genv[key].get("MAKEFLAGS", ""))
            except (OSError, subprocess.TimeoutExpired, ValueError):
                pass
        return genv[key]
    def submake(args, here, pre=(), st=None, blind=False):
        st = st or fresh()
        # a make that runs no recipe (`-q`, `-p`, `-n`) builds nothing, and nor does one whose every
        # goal an `--eval` defines with a recipe naming no docker, podman, make or $(shell)
        if any(a in ("--question", "--print-data-base", "--just-print", "--dry-run", "--recon")
               or (re.fullmatch(r"-[A-Za-z]+", a) and set(a[1:]) & set("pqn")) for a in args):
            return
        evals = [a[7:] for a in args if a.startswith("--eval=")]
        aims, i = [], 0
        while i < len(args):
            a = args[i]
            i += 2 if a in ("-f", "--file", "--makefile", "-C", "--directory", "-I") or a in mflags else 1
            if not a.startswith("-") and "=" not in a:
                aims.append(a)
        if evals and aims and not re.search(r"docker|podman|\bg?make\b|\$[({]shell", " ".join(evals)) and all(
                any(e.split(":", 1)[0].split() and g in e.split(":", 1)[0].split() for e in evals) for g in aims):
            return
        # the artifact-image block's (v2) artifact build in the copy: what it writes into
        # ARTIFACT_OUT cannot be read ahead of the run, and the block scans all of it with
        # gitleaks before it builds the image, so it is named as scanned at publish
        if here == incopy and "artifact" in emit[0]:
            found.add(("A", re.sub(r"[\x00-\x1f\x7f]", "?", whence[0])))
            return
        if blind:  # `env -i`, sudo, `set -a`, a sourced file: its environment is unknown
            unread("")
            return
        # its directory and makefiles (each `-f` read from the last `-C`), goals, command-line variables
        # (inherited ones too), reading flags, and the environment make, the shell and the line give it
        p = parent[0]
        base, raw, goals, cv, fl, unk, blob, i = here, [], [], dict(p["cvars"]), [], set(), None, 0
        while i < len(args):
            a, v = args[i], None
            if a.startswith("GITLEAKS_ENV="):
                blob, i = a[13:], i + 1
                continue
            if a in ("-f", "--file", "--makefile", "-C", "--directory", "-I", "--include-dir"):
                v, i = (args[i + 1] if i + 1 < len(args) else ""), i + 2
            elif a.startswith(("--file=", "--makefile=", "--directory=", "--include-dir=")):
                a, v, i = a.split("=", 1)[0], a.split("=", 1)[1], i + 1
            elif re.match(r"-[fCI].", a):
                a, v, i = a[:2], a[2:].lstrip("="), i + 1
            elif a in mflags:
                i += 2
                continue
            else:
                m = re.match(r"(?:override\s+)?([^\s=:+?!$]+)\s*(?:::?=|:::=|\+=|\?=|!=|=)", a)
                if m:
                    cv[m.group(1)] = a
                    unk.update([m.group(1)] if bad(a[m.end():]) else [])
                elif a.startswith("--eval=") or a in ("-e", "--environment-overrides", "-r", "-R", "--no-builtin-rules", "--no-builtin-variables"):
                    fl.append(a)
                elif re.fullmatch(r"-[A-Za-z]+", a):
                    fl += ["-" + c for c in a[1:] if c in "erR"]
                elif not a.startswith("-"):
                    goals.append(a)
                i += 1
                continue
            if base is None or base == incopy or bad(v) or v.startswith("~"):
                unread("")
                return
            if a in ("-C", "--directory"):
                base = spelled(rel_of(v, base))
            elif a in ("-f", "--file", "--makefile"):
                raw.append(v)
            else:
                fl += ["-I", v]
        if base is None:
            unread("")
            return
        files = tuple(spelled(rel_of(f, base)) for f in raw) or tuple(spelled(rel_of(n, base)) for n in ents if os.path.lexists(os.path.join(wr, base, n)))[:1]
        g0 = global_env(p)
        got = g0 if blob is None else None
        if blob is not None:
            try:
                got = dict(x.split("=", 1) for x in bytes.fromhex(blob).decode("utf-8", "surrogateescape").split("\0") if "=" in x)
            except ValueError:
                got = None
        if got is None or g0 is None:
            unread("")
            return
        mf = got.get("MAKEFLAGS", "").split(" -- ")[0].split()
        if any(x.startswith(("--eval", "-I", "--include-dir")) for x in mf):
            unread("")
            return
        fl += ["-" + c for c in (mf[0] if mf and not mf[0].startswith("-") else "") if c in "erR"]
        envx = {k: v for k, v in got.items() if env.get(k) != v and k not in skipenv}
        over = bool(pre) or len(cv) > len(p["cvars"]) or any(cv[k] != p["cvars"].get(k) for k in cv) or any(
            got.get(k) != g0.get(k) for k in set(got) | set(g0) if k not in skipenv)
        for n, v in list(st["v"].items()) + list(pre):
            if n in st["x"] or n in envx or (n, v) in pre:
                over = True
                if v is None:
                    envx.pop(n, None)
                else:
                    envx[n] = v
                    unk.update([n] if bad(v) else [])
        # a stand-in this sub-make inherits stays one; a parent asked with values of its own is not
        # the makefile asked on its own
        unk |= {n for n, c in cv.items() if sentinel in c} | {k for k, v in envx.items() if sentinel in v}
        over = over or bool(p["cvars"]) or bool(p["env"])
        same = base == p["rel"] and files == p["files"]
        if same and not over and (len(goals) < 2 or any(bad(g) for g in goals)):
            return  # each goal of this makefile is asked on its own already
        if any(bad(g) for g in goals) or not files:
            unread("")
            return
        # a value that is a `for` loop's variable (`SUITE="$s"`) is asked with each word it takes
        def words(v):
            m = re.fullmatch(r"\$\{?([A-Za-z_]\w*)\}?", v or "")
            return st["loop"].get(m.group(1)) if m else None
        each = {n: words(c.split("=", 1)[1]) for n, c in cv.items() if n in unk} | {n: words(v) for n, v in envx.items() if n in unk}
        each = {n: w for n, w in each.items() if w}
        combos = [{}]
        for n, ws in each.items():
            combos = [dict(c, **{n: w}) for c in combos for w in ws]
        if len(combos) > 64:
            unread("")
            return
        for c in combos:
            cv1 = {n: (re.match(r"[^=]*=", x).group(0) + c[n] if n in c else x) for n, x in cv.items()}
            ev1 = {n: (c[n] if n in c else v) for n, v in envx.items()}
            submakes.append((base, files, tuple(goals), tuple(sorted(cv1.items())), tuple(sorted(ev1.items())), tuple(fl), tuple(sorted(unk - set(c))), whence[0]))
    mine = ("gitleaks", "gitleaks-staged", "gitleaks-commit-msg")
    rule = re.compile(r"^([^\s#=:][^#=]*?):{1,2}(?!=)")
    tvar = re.compile(r"[^\t#][^:]*: (?:override |export )?[^\s=:#]+ (?::{1,3}|\+|\?|!)?= ")
    def block(blk):
        # one rule in make's database: its head, whether it has a recipe, and the recipe as make
        # prints it, every line after `#  recipe to execute` to the blank line ending the rule (a
        # continuation as written, any .RECIPEPREFIX); None where a `\` runs it into that blank line
        ls = blk.strip("\n").split("\n")
        k = next((i for i, x in enumerate(ls) if x.startswith("#  recipe to execute")), len(ls))
        head = next((x for x in ls[:k] if x and not x.startswith(("#", ".RECIPEPREFIX = ")) and not tvar.match(x)), "")
        rec = ls[k + 1:]
        return head, k < len(ls), None if rec and rec[-1].endswith("\\") else "\n".join(rec)
    def goals_of(db, mk, extra=()):
        # every target the makefiles define, and each name a rule, a prerequisite or a sub-make's
        # goals give that a pattern rule matches (`image-%` runs as `image-backend`); a pattern
        # rule whose recipe runs docker or make and that no name instances is unread
        files = db.split("\n# Files\n", 1)[1]
        files = re.split(r"\n# (?:files hash-table stats|VPATH Search Paths)", files)[0]
        goals, named, prev = [], set(extra), ""
        for ln in files.splitlines():
            m = rule.match(ln)
            if m:
                named.update(m.group(1).split() + [w for w in ln[m.end():].split() if w != "|"])
                g = m.group(1).strip()
                if prev != "# Not a target:" and not g.startswith(".") and "%" not in g and g not in mine and g not in goals:
                    goals.append(g)
            prev = ln
        imp = db.split("\n# Implicit Rules\n", 1)[1].split("\n# Files\n", 1)[0] if "\n# Implicit Rules\n" in db else ""
        for blk in imp.split("\n\n"):
            head, _has, rec = block(blk)
            if ":" not in head:
                continue
            pats = [p for p in head.split(":", 1)[0].split() if "%" in p]
            hit = [w for w in sorted(named) for p in pats if len(w) >= len(p) and w.startswith(p.split("%", 1)[0])
                   and w.endswith(p.split("%", 1)[1]) and not w.startswith(".") and w not in mine]
            goals += [w for w in hit if w not in goals]
            if not hit and (rec is None or re.search(r"docker|podman|GITLEAKS_SUBMAKE|\bg?make\b", rec)):
                was, whence[0] = whence[0], mk + ": " + head.split(":", 1)[0].strip()
                unread("")
                whence[0] = was
        return goals
endef
unexport gitleaks_stage_py
# Every object a push publishes, read raw: each commit on a branch, a tag or HEAD, and every annotated
# tag object, the tags a tag points at included (a tag of a tag shows `for-each-ref` only its outer
# tagger and message). The identity and message passes both read this list. `$$X` names the list file
# and `$$N` the run's nonce; each git call writes a file, so a failing one stops the pass (`set -e`).
override gitleaks_objects = git rev-list --branches --tags --glob='refs/notes/*' HEAD > "$$X"; \
  git for-each-ref refs/heads refs/tags refs/notes --format='%(objecttype) %(objectname)' > "$$X.r"; \
  LC_ALL=C sed -n 's/^tag //p' "$$X.r" > "$$X.n"; LC_ALL=C sort -u "$$X.n" > "$$X.t"; \
  while [ -s "$$X.t" ]; do cat "$$X.t" >> "$$X"; \
    git cat-file --batch="$$N %(objectname) %(objecttype)" < "$$X.t" > "$$X.r"; LC_ALL=C tr -d '\000' < "$$X.r" > "$$X.c"; \
    LC_ALL=C awk -v n="$$N" -v mode=nested "$$GITLEAKS_OBJECTS_AWK" "$$X.c" > "$$X.n"; LC_ALL=C sort -u "$$X.n" > "$$X.t"; \
  done; \
  git cat-file --batch="$$N %(objectname) %(objecttype)" < "$$X" > "$$X.r"; LC_ALL=C tr -d '\000' < "$$X.r" > "$$X.c";
# v28: `gitleaks-push` reads the range its first recipe line wrote, in a directory of the git dir
# named for the make process that runs the recipe (each line's shell has it as its parent), so every
# pass of one run reads the same range and two runs never share one.
override gitleaks_push_dir = P="$$(git rev-parse --absolute-git-dir)/luxarch-gitleaks-push.$$PPID";
override gitleaks_push_load = $(gitleaks_push_dir) [ -f "$$P/tips" ] || { echo "REFUSING: no pushed range was read (the first step of gitleaks-push writes it), so nothing says what this push publishes."; exit 1; }; T=$$(cat "$$P/tips"); [ -n "$$T" ] || exit 0; RV=$$(echo $$T --not $$(cat "$$P/not"));
# The objects one push publishes, read raw: each pushed commit and each pushed tag object (the tags a
# tag points at included), walked as `gitleaks_objects` walks the whole history's.
override gitleaks_push_objects = git rev-list $$RV > "$$X"; cat "$$P/tags" > "$$X.r"; \
  LC_ALL=C sed -n 's/^tag //p' "$$X.r" > "$$X.n"; LC_ALL=C sort -u "$$X.n" > "$$X.t"; \
  while [ -s "$$X.t" ]; do cat "$$X.t" >> "$$X"; \
    git cat-file --batch="$$N %(objectname) %(objecttype)" < "$$X.t" > "$$X.r"; LC_ALL=C tr -d '\000' < "$$X.r" > "$$X.c"; \
    LC_ALL=C awk -v n="$$N" -v mode=nested "$$GITLEAKS_OBJECTS_AWK" "$$X.c" > "$$X.n"; LC_ALL=C sort -u "$$X.n" > "$$X.t"; \
  done; \
  git cat-file --batch="$$N %(objectname) %(objecttype)" < "$$X" > "$$X.r"; LC_ALL=C tr -d '\000' < "$$X.r" > "$$X.c";
unexport gitleaks_push_dir gitleaks_push_load gitleaks_push_objects

# The object reader every identity, message and push pass runs (`$$GITLEAKS_OBJECTS_AWK`) is the
# gitleaks-objects block, pasted directly below this one (`luxarch --emit gitleaks-objects`).
unexport gitleaks_objects
gitleaks: override export GITLEAKS_OBJECTS_AWK = $(or $(value gitleaks_objects_awk),$(error REFUSING: the gitleaks-objects block is missing, so no commit identity or tag message could be read: run `luxarch --emit gitleaks-objects` and paste it directly below the gitleaks block))
gitleaks: override export GIT_NO_REPLACE_OBJECTS := 1
# A scan's shell starts with no startup file: bash sources BASH_ENV before every recipe line.
gitleaks gitleaks-push gitleaks-staged gitleaks-commit-msg: override export BASH_ENV :=
gitleaks gitleaks-push gitleaks-staged gitleaks-commit-msg: override export ENV :=
override define gitleaks_nl


endef
gitleaks: override export GITLEAKS_STAGE_PY = $(value gitleaks_stage_py)$(gitleaks_nl)$(value gitleaks_asker_py)
gitleaks: override export GITLEAKS_CONTEXT_PY = $(or $(value gitleaks_context_py),$(error REFUSING: the gitleaks-context block is missing, so what an image build sends could not be staged: run `luxarch --emit gitleaks-context` and paste it directly below the gitleaks-objects block))
gitleaks: ## secret scan over FULL HISTORY, what an image build sends, + the commit-identity pass (the hooks cover commit/push)
	+@$(gitleaks_refusals)true
	@# A caller cannot change what this scan reads or how its failures count: make's -i and -t, in any
	@# spelling, makefile text from --eval, -I or MAKEFILES (each could set the identity allowance), a
	@# SHELL or .SHELLFLAGS from outside, a CURDIR on the command line, and at the top level a LUXLINT or
	@# LUXLINT_IMAGE from outside (`GITLEAKS_IMAGE` cannot be set at all) are refused before any pass runs,
	@# on the first line, a `+` line: make runs it under -t too, and under .ONESHELL the first line's
	@# prefix is the recipe's. Under `make check`, a variable that reached the environment of a leg
	@# is not told apart from the makefile's own, since a bare `export` in it looks the same, and a
	@# MAKELEVEL from outside looks like a leg. `-o` and `-n` from outside never reach a recipe (the
	@# emitted git hooks clear make's flags), and an untracked Makefile.local can say `.IGNORE`.
	@# A shallow clone and a graft file each make git (and so every pass) read part of the history,
	@# and the scanned-nothing check below agrees with them: both are refused before any pass. A
	@# merge commit's own changes are read against its first parent (`--diff-merges=first-parent`), in
	@# this scan and the binary and path passes: git shows a merge no diff by default, so a secret
	@# only a merge added passed every pass. A partial clone (blobs fetched on demand, which the scan
	@# container cannot do) is refused like a shallow one, and so is a scan whose git log failed partway
	@# (gitleaks reports `ERR` and still exits 0). Every log reads the root commit (`--root`), without
	@# the repository's textconv drivers or display settings, which could hide a file or the output.
	@# The scan reads the repository's git directory, never the checkout: gitleaks runs in an empty
	@# directory with `GIT_DIR` naming that git directory and that empty directory as the work tree, so
	@# no `core.worktree` the repository sets (a submodule's points outside the mounts) and no
	@# `.gitattributes` in the checkout applies. gitleaks reads a `.gitleaksignore` from the
	@# directory it scans and from its ignore path, and both are that empty directory, so no file in the
	@# checkout (tracked, untracked or excluded) waives a finding. A leak that reached history is
	@# removed from it, never waived.
	@# gitleaks counts only commits that add a text line (as it reads them: first-parent, renames, no textconv);
	@# with none there is nothing to read and the scan passes, saying so. Binary files are the binary pass's.
	@set -e; $(GITLEAKS_HISTORY_ENV) C=$$(mktemp); O=$$(mktemp); E=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$O" "$$E"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	[ "$$(git rev-parse --is-shallow-repository)" = false ] || { echo "REFUSING: this clone is shallow, so the scan would read only part of the published history: run git fetch --unshallow first."; exit 1; }; \
	if [ -n "$$(git config --get extensions.partialClone)" ] || git config --type=bool --get-regexp '^remote\..*\.promisor$$' | grep -q ' true$$'; then \
	  echo "REFUSING: this is a partial clone, so the scan cannot read the blobs it lacks: clone the repository in full first."; exit 1; fi; \
	gf=$$(git rev-parse --path-format=absolute --git-path info/grafts); [ ! -e "$$gf" ] || { echo "REFUSING: $$gf rewrites history's parents, so the scan would skip the commits it hides: remove it (git replace --convert-graft-file) first."; exit 1; }; \
	G=$$(git -C '$(subst ','\'',$(CURDIR))' rev-parse --path-format=absolute --git-common-dir); \
	A=$$(git -C '$(subst ','\'',$(CURDIR))' rev-parse --absolute-git-dir); \
	n=$$(git -C '$(subst ','\'',$(CURDIR))' rev-list --count --all); \
	a=$$(git -C "$$E" --git-dir="$$A" --work-tree="$$E" -c color.ui=never log --all --full-history --format=tformat:C --numstat --root \
	  --diff-merges=first-parent --no-ext-diff --no-textconv > "$$O" && LC_ALL=C awk '$$0 == "C" { c = 0; next } !c && $$1 ~ /^[0-9]+$$/ && $$1 > 0 { c = 1; k++ } END { print k + 0 }' "$$O"); \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	rc=0; docker run --rm $(gitleaks_caps) -e GIT_NO_REPLACE_OBJECTS=1 $(foreach kv,$(GITLEAKS_GIT_CONFIG),-e $(kv)) -e GIT_DIR="$$A" -e GIT_WORK_TREE=/scan -v "$$G":"$$G":ro -v "$$C":/gl.toml:ro -v "$$E":/scan:ro -w /scan \
	  $(GITLEAKS_IMAGE) git /scan -c /gl.toml --redact -v --ignore-gitleaks-allow --gitleaks-ignore-path /scan \
	  --log-opts='--all --full-history --root --diff-merges=first-parent --no-textconv --no-ext-diff --no-color --pretty=medium --date=default --no-abbrev-commit' > "$$O" 2>&1 || rc=$$?; \
	cat "$$O"; [ "$$rc" -eq 0 ] || exit "$$rc"; \
	if LC_ALL=C grep -Eq 'stderr is not empty|ERR[^A-Za-z]*\[git\]' "$$O"; then \
	  echo "REFUSING: git failed partway through the history scan (ERR above), so what it had not read yet was never scanned."; exit 1; \
	fi; \
	if [ "$$a" -gt 0 ] && ! grep -Eq '(^|[^0-9])[1-9][0-9]* commits scanned' "$$O"; then \
	  echo "REFUSING: gitleaks scanned no commit of a history holding $$n ($$a adding a line): the history scan read nothing (above)."; exit 1; \
	fi; \
	[ "$$n" -eq 0 ] || [ "$$a" -gt 0 ] || echo "gitleaks: the $$n commit(s) of this history add no line: nothing to scan (a deletion or an empty commit publishes no content)"
	@# v12: what `gitleaks git` never reads. It scans git's PATCHES, and git prints no patch for a file it
	@# treats as binary: a NUL byte, UTF-16 (a `Localizable.strings`), or a `binary` / `-diff` attribute.
	@# A token in any of them reached the remote with "no leaks found". So every path git ever showed as
	@# binary is re-read as text, each added line as written (without the diff's `+`), and scanned by path
	@# (the config's path allowlists hold). In a file holding NUL bytes, NULs are deleted (UTF-16 reads as
	@# text), and each line that held one is added again with each run of NULs as one line break and no
	@# empty line kept (a NUL-separated table keeps each entry's edges, at near its text's size). NULs are taken
	@# out before sed reads a line: busybox sed cuts a line there.
	@# Which paths are binary is read from an empty work tree, run there, as the history scan reads
	@# them, so a `.gitattributes` in the checkout (committed or not) calls no file text here that the
	@# scan saw no patch for.
	@set -e; $(GITLEAKS_HISTORY_ENV) C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	mkdir "$$D/t" "$$D/none"; \
	git log --branches --tags HEAD --format= --name-only -z --root --diff-merges=first-parent > "$$D/names"; \
	nl=$$(LC_ALL=C tr -cd '\n' < "$$D/names" | wc -c); \
	[ "$$nl" -eq 0 ] || { echo "REFUSING: a path in history holds a newline, which this scan cannot name: rename it."; exit 1; }; \
	A=$$(git -C '$(subst ','\'',$(CURDIR))' rev-parse --absolute-git-dir); \
	git -C "$$D/none" --git-dir="$$A" --work-tree="$$D/none" -c color.ui=never log --branches --tags HEAD --format= --numstat -z --no-renames --root \
	  --diff-merges=first-parent --no-ext-diff --no-textconv > "$$D/numstat"; \
	T=$$(printf '\t'); LC_ALL=C tr '\000' '\n' < "$$D/numstat" | LC_ALL=C sed -n "s/^-$$T-$$T//p" \
	  | LC_ALL=C sort -u > "$$D/binary"; \
	if [ -s "$$D/binary" ]; then \
	  while IFS= read -r f; do \
	    mkdir -p "$$D/t/$$(dirname "$$f")"; \
	    git -c color.ui=never -c diff.noprefix=false --literal-pathspecs log --branches --tags HEAD \
	      --format= -p --text --no-color --src-prefix=a/ --dst-prefix=b/ --root --diff-merges=first-parent \
	      --no-ext-diff --no-textconv -- "$$f" > "$$D/p"; \
	    { LC_ALL=C tr -d '\000' < "$$D/p" | LC_ALL=C sed -n 's/^+//p'; [ "$$(LC_ALL=C tr -cd '\000' < "$$D/p" | wc -c)" -eq 0 ] \
	      || LC_ALL=C tr -s '\000' '\001' < "$$D/p" | LC_ALL=C sed -n 's/^+//p' | LC_ALL=C grep -a "$$(printf '\001')" \
	      | LC_ALL=C tr '\001' '\n' | LC_ALL=C sed '/^$$/d'; } > "$$D/t/$$f"; \
	  done < "$$D/binary"; \
	  $(gitleaks_no_waiver) \
	  docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	    $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	    --gitleaks-ignore-path /none; \
	fi
	@# v13: every commit and annotated-tag MESSAGE, scanned as a file with the same config (credential
	@# rules and the denylist). One `git log` and one `for-each-ref`, split on a header line carrying a
	@# per-run nonce, so a message cannot forge a header and steer its own lines out of the scan.
	@set -e; $(GITLEAKS_HISTORY_ENV) C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	N=$$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n'); [ $${#N} -eq 32 ]; \
	mkdir -p "$$D/t/commit-message" "$$D/t/tag-message" "$$D/t/mergetag-message" "$$D/none"; \
	git log --branches --tags HEAD --format="$$N commit-message/%H%n%B" > "$$D/raw"; \
	X="$$D/objs"; $(gitleaks_objects) LC_ALL=C awk -v n="$$N" -v mode=msg "$$GITLEAKS_OBJECTS_AWK" "$$X.c" >> "$$D/raw"; \
	LC_ALL=C tr -d '\000' < "$$D/raw" > "$$D/msgs"; \
	LC_ALL=C awk -v n="$$N" -v d="$$D/t" \
	  '$$1 == n && NF == 2 { if (f != "") close(f); f = d "/" $$2; printf "" > f; next } \
	   f != "" { print > f }' "$$D/msgs"; \
	docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	  $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	  --gitleaks-ignore-path /none || { \
	  echo "REFUSING: a commit or tag MESSAGE carries a finding (the File above names it:"; \
	  echo "  commit-message/<sha>, tag-message/<object> or mergetag-message/<commit>-<n>). A message is"; \
	  echo "  published with its commit"; \
	  echo "  forever. Reword it (git rebase -i, or git filter-repo --message-callback for older"; \
	  echo "  history), re-run, and ask the OWNER to approve the force-push. Never force-push unapproved."; \
	  exit 1; }
	@# v14: what a push publishes besides content and messages: every file PATH in history and every
	@# branch and tag NAME. A path is not a patch line, so `gitleaks git` never read one, and a file or
	@# a branch named for an internal host passed every gate into a public remote.
	@set -e; $(GITLEAKS_HISTORY_ENV) C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	mkdir -p "$$D/t" "$$D/none"; \
	git -c core.quotePath=false -c color.ui=never log --branches --tags HEAD --format= --name-only \
	  --root --diff-merges=first-parent > "$$D/names"; LC_ALL=C sort -u < "$$D/names" > "$$D/t/paths"; \
	git for-each-ref --format='%(refname:short)' refs/heads refs/tags > "$$D/t/ref-names"; \
	docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	  $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	  --gitleaks-ignore-path /none || { \
	  echo "REFUSING: a file PATH or a branch/tag NAME carries a finding (File: paths or ref-names above)."; \
	  echo "  A name is published with the history it is in. Rename it (git mv; git branch -m; for older"; \
	  echo "  history git filter-repo --path-rename), re-run, and ask the OWNER to approve the force-push."; \
	  exit 1; }
	@# v23: what an image build SENDS. The passes above read history, and a file git does not hold (one
	@# that is untracked, or gitignored and not dockerignored) still reaches the builder, where `COPY . .`
	@# puts it in the image. History holds every tracked file as HEAD has it, so what is left to read is
	@# each file git lists as untracked (gitignored included), changed against HEAD, marked
	@# assume-unchanged or skip-worktree, under a clean/smudge `filter` attribute (git-crypt, LFS: HEAD
	@# holds the cleaned bytes, the build sends the checkout's), or inside a submodule or a nested
	@# repository. BuildKit decides
	@# which of those each build sends, by its own ignore matcher: the paths are laid out as links and
	@# built as the context (`FROM scratch`, `COPY . /`, exported with `--output type=local`) under the
	@# ignore file BuildKit reads for that build, `<Dockerfile>.dockerignore` beside its Dockerfile, else
	@# the context's `.dockerignore`. v30: only what some build would send is laid out. git names an
	@# untracked directory once (`dir/`) and each build's ignore file is read first, so a tree every build
	@# leaves out (agents' worktrees under `.claude/worktrees/`, dockerignored) is never listed or walked;
	@# BuildKit still judges each path that is laid out. The builds are the ones the image block declares
	@# (`gitleaks_declared`, gitleaks-context block), and each other Dockerfile git holds or would add (`Dockerfile`,
	@# `Dockerfile.*`, `*.Dockerfile`, `*.dockerfile`, `Containerfile`, `*.Containerfile`; tracked, or
	@# untracked and not gitignored) at each context a makefile recipe builds it from, as make prints
	@# the recipe (`gitleaks_stage_py`'s `builds`): a recipe building `-f apps/b/Dockerfile.lint` from `.`
	@# has it read at the root, under the root's ignore file. Every recipe that builds it is read, so several
	@# contexts are each judged. One no recipe builds is read at its own directory, the context a build
	@# of that directory gives it. One a recipe builds from a context it cannot read (a shell variable,
	@# a `cd` to one, stdin), or a build command it cannot read at all, is read at its own directory and
	@# at the checkout root, beside the contexts it can. Every context a recipe spells is read,
	@# whatever Dockerfile it names (a path through a symlink is the file it reaches; one it cannot
	@# name is read under the context's ignore file and under each `<Dockerfile>.dockerignore` here,
	@# either of which that build may read). A Dockerfile the image block declares is read at its
	@# declared context and at every other context a recipe builds it from (the test block's build, a
	@# second build of it naming it with `-f`); one a recipe builds from a context it cannot read, or a build
	@# whose Dockerfile it cannot name (`-f -`, a shell variable, a path naming no Dockerfile here),
	@# is refused beside it, naming the recipe: what that build sends is unknown, so no read can
	@# stand in for it, as is a goal whose dry run fails. Where make cannot be asked at all, every
	@# build is read as one it cannot read. A build the image block (v31) runs in its copy
	@# of the commit sends only committed bytes, which history holds: it adds no read. A context outside the checkout is
	@# refused. With no Dockerfile and no declared build, the untracked files git would add and the
	@# files changed against HEAD (staged included) are read instead: one commit puts them in history.
	@# What is sent is copied out and scanned by path, NULs stripped as the binary pass does. git reads
	@# this checkout as the work tree, whatever `core.worktree` the repository sets. A
	@# build no makefile recipe runs (a compose `build.context: .` for a nested Dockerfile, a
	@# `docker buildx bake` target, a script a recipe calls) is judged at its Dockerfile's directory
	@# (a recipe running `compose build` or `buildx bake` is refused beside it, unread), a gitignored
	@# Dockerfile is not found, and the pass needs `docker buildx`
	@# wherever there is a Dockerfile. The host tools it runs (`cut`, `sort -u`, `dirname --`, `find
	@# -print0`, `tr`, `sed`) are POSIX (`-print0` since POSIX.1-2024), and macOS ships each of them.
	@set -e; $(GITLEAKS_HISTORY_ENV) unset GIT_INDEX_FILE; C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	mkdir "$$D/t" "$$D/s" "$$D/none" "$$D/df"; : > "$$D/seen"; : > "$$D/sent"; T=$$(printf '\t'); \
	W='$(subst ','\'',$(CURDIR))'; A=$$(git -C "$$W" rev-parse --absolute-git-dir); \
	g() { git -C "$$W" --git-dir="$$A" --work-tree="$$W" -c core.quotePath=false "$$@"; }; \
	g ls-files -co --exclude-standard -z > "$$D/names"; \
	g ls-files -o --directory -z > "$$D/c0"; \
	if git --git-dir="$$A" rev-parse -q --verify 'HEAD^{tree}' > /dev/null; then g diff --name-only --no-renames --no-ext-diff -z HEAD >> "$$D/c0"; else g ls-files -c -z >> "$$D/c0"; fi; \
	g ls-files -v -z >> "$$D/c1"; g ls-files -s -z >> "$$D/c2"; g ls-files -z | g check-attr -z --stdin filter > "$$D/c3"; \
	nl=$$(cat "$$D/names" "$$D/c0" "$$D/c1" "$$D/c2" "$$D/c3" | LC_ALL=C tr -cd '\n' | wc -c); \
	[ "$$nl" -eq 0 ] || { echo "REFUSING: a path in the working tree holds a newline, which this scan cannot name: rename it."; exit 1; }; \
	{ LC_ALL=C tr '\000' '\n' < "$$D/c0"; \
	  LC_ALL=C tr '\000' '\n' < "$$D/c1" | { LC_ALL=C grep -E '^([a-z]|S) ' || true; } | LC_ALL=C cut -c 3-; \
	  LC_ALL=C tr '\000' '\n' < "$$D/c2" | LC_ALL=C sed -n "s|^160000 [0-9a-f]* [0-9]*$$T\(.*\)|\1/|p"; \
	  LC_ALL=C tr '\000' '\n' < "$$D/c3" | paste - - - | LC_ALL=C sed -n -e "/$${T}filter$${T}unspecified$$/d" -e "/$${T}filter$${T}unset$$/d" -e "s/$${T}filter$${T}[^$$T]*$$//p"; } | LC_ALL=C sort -u > "$$D/cand"; \
	LC_ALL=C tr '\000' '\n' < "$$D/names" \
	  | { LC_ALL=C grep -E '(^|/)(Dockerfile([._-][^/]+)?|dockerfile|[^/]+[._-][Dd]ockerfile|Containerfile([._-][^/]+)?|[^/]+[.]Containerfile)$$' || true; } \
	  | { LC_ALL=C grep -v '[.]dockerignore$$' || true; } > "$$D/dockerfiles"; \
	stage() { docker run --rm $(gitleaks_caps) --network none -u "$$(id -u):$$(id -g)" -v "$$W":/w:ro -v "$$D":/d --entrypoint python3 $(LUXLINT) -c "$$GITLEAKS_CONTEXT_PY" "$$1" /w /d; }; \
	{ $(gitleaks_declared) :; } > "$$D/builds"; printf '%s' "$${DOCKER_BUILDKIT-}" > "$$D/bk"; \
	if [ -s "$$D/dockerfiles" ] || [ -s "$$D/builds" ]; then \
	  docker buildx version > /dev/null 2>&1 || { echo "REFUSING: this repository has a Dockerfile or declares a build, and docker buildx is not installed, so what an image build sends cannot be staged for the scan: install it."; exit 1; }; \
	  printf 'FROM scratch\nCOPY . /\n' > "$$D/df/Dockerfile"; \
	  LC_ALL=C cut -f 2 "$$D/builds" | W="$$W" LC_ALL=C awk '{ p = $$0; w = ENVIRON["W"] "/"; if (index(p, w) == 1) p = substr(p, length(w) + 1); while (gsub(/\/[.]\//, "/", p)) {} gsub(/\/\/+/, "/", p); while (substr(p, 1, 2) == "./") p = substr(p, 3); if (p != "") print p }' | LC_ALL=C sort -u > "$$D/used"; \
	  docker run --rm $(gitleaks_caps) --network none -v "$$W":/w:ro -v "$$D":/d:ro --entrypoint python3 $(LUXLINT) -c "$$GITLEAKS_STAGE_PY" builds /w /d > "$$D/made" \
	    || { echo "note: make could not be asked which builds the makefiles run, so every build is read as one whose context cannot be read."; printf 'U\t\nR\t\tthe makefiles (make could not be asked which builds they run)\n' > "$$D/made"; }; \
	  LC_ALL=C awk -F "$$T" '$$1 == "A" && !s[$$2]++ { print "note: " $$2 ": what its artifact build writes is scanned by gitleaks at publish (artifact-image v2), before the image is built" }' "$$D/made"; \
	  LC_ALL=C awk -F "$$T" '$$1 == "D" { print $$2 }' "$$D/made" >> "$$D/used"; \
	  LC_ALL=C sort -u "$$D/dockerfiles" "$$D/used" > "$$D/every"; \
	  LC_ALL=C awk -F "$$T" -v OFS="$$T" 'NR == FNR { e[$$0] = 1; next } { k = ($$1 == "N" && $$2 == "U") ? $$3 : (($$1 == "U" || $$1 == "R") ? $$2 : ""); if (k == "") next; for (f in e) if (f == k || substr(f, length(f) - length(k)) == "/" k) next; if ($$1 == "N") print "U", ""; else { $$2 = ""; print } }' "$$D/every" "$$D/made" > "$$D/stray"; \
	  cat "$$D/stray" >> "$$D/made"; \
	  LC_ALL=C awk -F "$$T" '$$1 == "B" { print $$2 FS $$3 } $$1 == "N" && $$2 != "U" { print $$2 FS }' "$$D/made" >> "$$D/builds"; \
	  while IFS= read -r f; do \
	    [ ! -f "$$f.dockerignore" ] || F="$$f" LC_ALL=C awk -F "$$T" '$$1 == "B" && $$3 == "" { print $$2 FS ENVIRON["F"] }' "$$D/made" >> "$$D/builds"; \
	    F="$$f" LC_ALL=C awk -F "$$T" '$$3 == ENVIRON["F"] && ($$1 == "B" || ($$1 == "N" && $$2 != "U")) { print }' "$$D/made" > "$$D/mine"; \
	    F="$$f" LC_ALL=C awk -F "$$T" '($$1 == "U" || $$1 == "R") && ($$2 == "" || $$2 == ENVIRON["F"] || substr(ENVIRON["F"], length(ENVIRON["F"]) - length($$2)) == "/" $$2) { print } $$1 == "N" && $$2 == "U" && $$3 == ENVIRON["F"] { print "U" }' "$$D/made" > "$$D/blind"; \
	    if LC_ALL=C grep -qxF -- "$$f" "$$D/used"; then \
	      LC_ALL=C grep -q '^U' "$$D/blind" || continue; \
	      echo "REFUSING: $$f, a Dockerfile the image block declares, is also built from a context this scan cannot read, so what that build sends cannot be scanned. The recipe:"; \
	      LC_ALL=C awk -F "$$T" '$$1 == "R" { print "  " $$3 }' "$$D/blind" | LC_ALL=C sort -u; \
	      echo "  Spell that build's context and Dockerfile as paths of this checkout (no shell variable, cd or stdin), or let the image block build it."; \
	      echo "  A recipe an emitted block writes is read once that block is current (the test block from v21, the image block's commit copy from v31): re-emit it."; \
	      exit 1; \
	    fi; \
	    LC_ALL=C grep -q . "$$D/mine" || printf '%s\t%s\n' "$$(dirname -- "$$f")" "$$f" >> "$$D/builds"; \
	    if LC_ALL=C grep -q '^U' "$$D/blind"; then \
	      printf '%s\t%s\n' "$$(dirname -- "$$f")" "$$f" . "$$f" >> "$$D/builds"; \
	    fi; \
	  done < "$$D/every"; \
	  mkdir "$$D/ig"; : > "$$D/ctx"; k=0; \
	  while IFS="$$T" read -r c f; do \
	    case "$$c" in -|*://*|git@*) continue ;; esac; \
	    c=$$(printf '%s\n' "$$c" | LC_ALL=C sed 's|^\(\./\)*||; s|/*$$||'); \
	    case "$$c" in "$$W") c=. ;; "$$W"/*) c=$${c#"$$W"/} ;; "") c=. ;; esac; \
	    case "$$c" in /*|..|../*|*/../*|*/..) echo "REFUSING: the build context $$c is outside this checkout, so this scan cannot read what it sends: build from inside the repository."; exit 1 ;; esac; \
	    if [ -n "$$f" ] && [ -f "$$f.dockerignore" ]; then i="$$f.dockerignore"; elif [ -f "./$$c/.dockerignore" ]; then i="./$$c/.dockerignore"; else i=; fi; \
	    ! LC_ALL=C grep -qxF -- "$$c$$T$$i" "$$D/seen" || continue; printf '%s\t%s\n' "$$c" "$$i" >> "$$D/seen"; \
	    k=$$((k + 1)); if [ -n "$$i" ]; then cp -- "$$i" "$$D/ig/$$k"; else : > "$$D/ig/$$k"; fi; \
	    printf '%s\t%s\t%s\n' "$$k" "$$c" "$$i" >> "$$D/ctx"; \
	  done < "$$D/builds"; \
	  stage farm; \
	  while IFS="$$T" read -r k c i; do \
	    cp -- "$$D/ig/$$k" "$$D/df/Dockerfile.dockerignore"; \
	    rm -rf "$$D/x"; mkdir -p "$$D/x" "$$D/s/$$c"; \
	    docker buildx build -q --provenance=false --sbom=false --output "type=local,dest=$$D/x" -f "$$D/df/Dockerfile" "$$D/s/$$c" > /dev/null \
	      || { echo "REFUSING: BuildKit could not judge the context $$c (ignore file: $${i:-none}), so what it sends cannot be scanned: see its error above."; exit 1; }; \
	    (cd "$$D/x" && find . \( -type l -o -type f \) -print0) | LC_ALL=C tr '\000' '\n' \
	      | if [ "$$c" = . ]; then LC_ALL=C sed 's|^[.]/||'; else LC_ALL=C sed "s|^[.]/|$$(printf '%s' "$$c" | LC_ALL=C sed 's/[|&\\]/\\&/g')/|"; fi >> "$$D/sent"; \
	  done < "$$D/ctx"; \
	  what="a file an image build would send"; fix="remove it from the working tree, or exclude it in the ignore file that build reads (.dockerignore, or <Dockerfile>.dockerignore beside the Dockerfile)"; \
	else \
	  { g ls-files -o --exclude-standard -z; \
	    if git --git-dir="$$A" rev-parse -q --verify 'HEAD^{tree}' > /dev/null; then g diff --name-only --no-renames --no-ext-diff -z HEAD; else g ls-files -c -z; fi; } \
	    | LC_ALL=C tr '\000' '\n' > "$$D/sent"; \
	  what="an untracked file git would add"; fix="remove it from the working tree, or gitignore it"; \
	fi; \
	LC_ALL=C sort -u "$$D/sent" > "$$D/n"; mv -f "$$D/n" "$$D/sent"; \
	[ ! -s "$$D/sent" ] || stage copy; \
	$(gitleaks_no_waiver) \
	docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	  $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	  --gitleaks-ignore-path /none || { \
	  echo "REFUSING: $$what carries a finding (the File above is its path in the repository)."; \
	  echo "  History does not hold it, so the passes above never read it. To fix: $$fix."; \
	  exit 1; }
	@# The identity pass — the half gitleaks structurally cannot do. It reads every author, committer
	@# and tagger, from git's formats and from the raw objects (nested tags and `mergetag` headers
	@# included), and every address a header or a signature carries. An address in a name field, and an
	@# identity line holding more than one `<` or `>`, is refused whatever the allowance says: the
	@# allowance is anchored on the line's end, and git's formats read only the first `<...>`.
	@# v27: one name holding an address passes, a name that is exactly its own address (`a@corp <a@corp>`,
	@# byte for byte), and only when the allowance accepts that address: the shape a hosting platform's
	@# commit tool writes, which discloses nothing the address does not. Any other address in a name
	@# stays refused, including another allowed address, or the line's own in another case or with
	@# anything around it.
	@# v27: a branch, tag or notes NAME holding an `@` is an identity line too (`a ref named <refs/…>`),
	@# and notes commits (`refs/notes/*`, which a push carries when the remote is set to) are read like
	@# branches. Remote-tracking refs stay unread, as above.
	@# v27: every control byte in an identity (a NUL in a decoded signer UID, a CR in a raw header) is
	@# written as `?` before anything compares the list, and grep reads it as text (`-a`): one NUL made
	@# GNU grep call the whole list a binary file, print only that, and find no identity at all.
	@# Walks what THIS repo publishes (branches, tags, HEAD), NOT `--all`: a remote-tracking ref caches the
	@# remote's state, which during a scrub is by definition the un-rewritten history you are about to
	@# force-push over — `--all` refused the verified fix, and any `git fetch` re-armed it.
	@$(if $(filter environment% command,$(origin GIT_IDENTITY_OK)),$(error REFUSING: GIT_IDENTITY_OK comes from the $(origin GIT_IDENTITY_OK), so the caller chose which authors pass the identity pass: set it in the makefile))set -e; $(GITLEAKS_HISTORY_ENV) unset GIT_INDEX_FILE; I="$$(mktemp)"; Y="$$(mktemp -d)"; trap 'trap "" HUP INT TERM; rm -rf "$$I" "$$Y"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	if [ '$(subst ','\'',$(value GIT_IDENTITY_OK))' != '<214140984\+luxardolabs@users\.noreply\.github\.com>$$$$|<noreply@github\.com>$$$$' ]; then \
	  top=$$(git rev-parse --show-toplevel) && top=$$(CDPATH= cd -P -- "$$top" && pwd -P) || exit 1; \
	  rp() { readlink -f -- "$$1" 2>/dev/null || { [ ! -L "$$1" ] && d=$$(CDPATH= cd -P -- "$$(dirname -- "$$1")" 2>/dev/null && pwd -P) && printf '%s/%s\n' "$$d" "$$(basename -- "$$1")"; }; }; \
	  for f in $(foreach f,$(MAKEFILE_LIST),'$(subst ','\'',$(f))'); do \
	    r=; [ -f "$$f" ] && r=$$(rp "$$f") || r=; rel=$${r#"$$top"/}; \
	    if [ -z "$$r" ] || [ "$$rel" = "$$r" ] || ! git -c core.fsmonitor=false -C "$$top" ls-files --error-unmatch -- "$$rel" >/dev/null 2>&1 \
	      || [ "$$(git -C "$$top" hash-object -- "$$rel" 2>/dev/null)" != "$$(git -C "$$top" rev-parse -q --verify "HEAD:$$rel" 2>/dev/null)" ]; then \
	      echo "REFUSING: GIT_IDENTITY_OK is not the block's own allowance, and make reads $$f, which is not a file this repository commits, unchanged from HEAD (untracked, edited, in another repository, or named with a space): the allowance is honoured only when every makefile make reads is committed here."; exit 1; \
	    fi; \
	  done; \
	fi; \
	git log --branches --tags --glob='refs/notes/*' HEAD --pretty='%an <%ae>%n%cn <%ce>' > "$$I"; \
	git for-each-ref refs/tags --format='%(taggername) %(taggeremail)' | LC_ALL=C sed '/^ *$$/d' >> "$$I"; \
	git for-each-ref refs/heads refs/tags refs/notes --format='%(refname)' > "$$Y/refs"; LC_ALL=C sed -n 's/^\(.*@.*\)$$/a ref named <\1>/p' "$$Y/refs" >> "$$I"; \
	N=$$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n'); [ $${#N} -eq 32 ]; X="$$Y/objs"; $(gitleaks_objects) \
	LC_ALL=C awk -v n="$$N" -v mode=id "$$GITLEAKS_OBJECTS_AWK" "$$X.c" > "$$Y/w0"; LC_ALL=C tr '\000-\010\013-\037\177' '?' < "$$Y/w0" > "$$Y/where"; LC_ALL=C cut -f1 "$$Y/where" >> "$$I"; \
	LC_ALL=C tr '\000-\011\013-\037\177' '?' < "$$I" > "$$Y/ids"; cat "$$Y/ids" > "$$I"; \
	bad=$$({ LC_ALL=C grep -avE '$(GIT_IDENTITY_OK)' "$$I" || true; LC_ALL=C awk '/^[^<]*@[^<]*</ { i = index($$0, " <"); if (i > 1 && substr($$0, length($$0)) == ">" && substr($$0, 1, i - 1) == substr($$0, i + 2, length($$0) - i - 2)) next; print }' "$$I" || true; LC_ALL=C grep -avE '^[^<>]* <[^<>]*>$$' "$$I" || true; } | LC_ALL=C sort -u); \
	if [ -n "$$bad" ]; then \
	  echo "REFUSING: a non-fleet identity appears in commit or tag METADATA (author/committer/tagger/signer):"; \
	  echo "$$bad" | LC_ALL=C sed 's/^/    /'; \
	  echo "$$bad" > "$$Y/bad"; w=$$(LC_ALL=C awk -F '\t' 'NR == FNR { b[$$0]; next } ($$1 in b) { print "    " $$2 ": " $$1 }' "$$Y/bad" "$$Y/where" | LC_ALL=C sort -u); \
	  if [ -n "$$w" ]; then echo "  read from the raw objects:"; echo "$$w"; \
	    echo "  A signature carries its signer's user ID when the key is named by address: name it by"; \
	    echo "  fingerprint (git config user.signingKey <fingerprint>) or sign as the fleet identity, then rewrite."; fi; \
	  echo "gitleaks cannot see this — it scans diffs, not commit headers, so it reported no leaks."; \
	  echo "An address here is attached to every affected commit forever, not to one line of one file."; \
	  echo "Scrub per FLEET-ONBOARDING-STANDARD §2: mirror backup -> git filter-repo -> re-verify with"; \
	  echo "  git log --branches --tags --glob='refs/notes/*' HEAD --pretty='%an <%ae>%n%cn <%ce>' | sort -u"; \
	  echo "-> ask the OWNER to approve the force-push, then do it yourself. Never force-push unapproved."; \
	  exit 1; \
	fi

# v6: the STAGED scan the commit hook calls (`hooks/pre-commit` → `make gitleaks-staged`) is part of the
# asset now. v5 shipped only the full-history half, so 9 of 10 adopting repos hand-wrote this target
# and the tenth had none, leaving its pre-commit hook pointing at a missing recipe. If your Makefile
# carries its own `gitleaks-staged`, delete it when you re-emit: this one replaces it.
# v7: `-w /repo` is LOAD-BEARING. Without it git runs outside the repo, falls back to `git diff
# --no-index`, rejects `--staged`, and gitleaks EXITS 0: v6 let a staged secret through while printing
# a git error (measured on a planted GitHub token: v6 exit 0, v7 "leaks found: 1" exit 1).
# v8: the denylist goes to a PER-RUN `mktemp` file, removed on exit. v7 wrote a fixed
# `/tmp/gl.toml` that outlived the run: on a host where commit and push run as different users, the
# next user's redirect was refused (`fs.protected_regular=1`, the Fedora default, blocks O_CREAT on
# another user's file in sticky /tmp even for root), so the privacy gate failed every commit or push
# after a user switch (2 of 2 measured). Two repos scanning at once also shared one file, so one could
# scan with the other's carve-outs. The full-history scan now also passes `-w /repo`, like the staged one.
# v12: the staged bytes are read on the HOST and scanned as files, by path. v11 ran `protect --staged`
# inside the container, which read `.git/index`, not the temporary index git hands the hook in
# `$$GIT_INDEX_FILE`: `git commit -a` and `git commit <path>` were never scanned. It also read git's
# patches, which skip binary, NUL, UTF-16 and `-diff` files, and it honoured a `# gitleaks:allow` on
# the secret's own line and a committed `.gitleaksignore`, so a commit's author could waive their own
# leak. No pass reads a `.gitleaksignore`: neither new content nor history gets a waiver. A repo file
# with that name, copied to the scan root, is renamed there before the scan and scanned like any file.
gitleaks-staged: ## secret scan of the STAGED changes (run by hooks/pre-commit)
	+@$(gitleaks_refusals)true
	@set -e; C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	mkdir "$$D/t" "$$D/none"; \
	git -c core.quotePath=false diff --cached --name-only --diff-filter=ACMRT -z > "$$D/names"; \
	nl=$$(LC_ALL=C tr -cd '\n' < "$$D/names" | wc -c); \
	[ "$$nl" -eq 0 ] || { echo "REFUSING: a staged path holds a newline, which this scan cannot name: rename it."; exit 1; }; \
	LC_ALL=C tr '\000' '\n' < "$$D/names" | while IFS= read -r f; do \
	  [ -n "$$f" ] || continue; \
	  mkdir -p "$$D/t/$$(dirname "$$f")"; \
	  git -c core.quotePath=false -c color.ui=never --literal-pathspecs diff --cached --text --no-color --no-ext-diff --no-textconv -U0 -- "$$f" \
	    > "$$D/p"; \
	  { LC_ALL=C tr -d '\000' < "$$D/p" | LC_ALL=C sed -n 's/^+//p'; [ "$$(LC_ALL=C tr -cd '\000' < "$$D/p" | wc -c)" -eq 0 ] \
	    || LC_ALL=C tr -s '\000' '\001' < "$$D/p" | LC_ALL=C sed -n 's/^+//p' | LC_ALL=C grep -a "$$(printf '\001')" \
	      | LC_ALL=C tr '\001' '\n' | LC_ALL=C sed '/^$$/d'; } > "$$D/t/$$f"; \
	done; \
	$(gitleaks_no_waiver) \
	docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	  $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	  --gitleaks-ignore-path /none

# v13: the message being WRITTEN, run by hooks/commit-msg (pre-commit cannot see it: git writes the
# message after that hook runs). The hook passes the file in `GITLEAKS_COMMIT_MSG`. The WHOLE file is
# scanned, comment lines included: `--cleanup=verbatim` publishes them, and a cut at the scissors line
# would let a verbatim message hide everything below one. No file to read is a refusal, never a pass.
gitleaks-commit-msg: ## secret + denylist scan of the commit MESSAGE being written (run by hooks/commit-msg)
	+@$(gitleaks_refusals)true
	@set -e; M="$${GITLEAKS_COMMIT_MSG:-}"; \
	if [ -z "$$M" ] || [ ! -f "$$M" ] || [ ! -r "$$M" ]; then \
	  echo "REFUSING: no commit message to scan (GITLEAKS_COMMIT_MSG='$$M'). hooks/commit-msg" >&2; \
	  echo "  passes the file git hands it; re-emit the hooks with luxlint --emit-hooks." >&2; \
	  exit 1; \
	fi; \
	C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	mkdir -p "$$D/t/commit-message" "$$D/none"; \
	LC_ALL=C tr -d '\000' < "$$M" > "$$D/t/commit-message/COMMIT_EDITMSG"; \
	docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	  $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	  --gitleaks-ignore-path /none || { \
	  echo "REFUSING: this commit's MESSAGE carries a finding. A message is published with the" >&2; \
	  echo "  commit forever: reword it and commit again. Never --no-verify." >&2; \
	  exit 1; }

# v28: what ONE push publishes, for the pre-push hook. `gitleaks` reads the whole history (every
# commit, every tag, every name) and its time grows with the repository: one repository's push spent
# ten minutes in it, twice per release (the branch and the tag). `gitleaks-push` runs the same passes,
# content (binary files read as text), messages, paths and names, and identities, over exactly what
# this push sends: the lines git hands the pre-push hook on stdin (`<local ref> <local sha> <remote
# ref> <remote sha>`), each commit reachable from a pushed sha and not from a commit the remote holds,
# and each pushed tag object (the tags it points at included). What the remote holds is read from the
# URL this push goes to (GITLEAKS_PUSH_URL, the hook's second argument): each ref `git ls-remote` of it
# lists whose commit is here, and each line's remote sha. Remote-tracking refs are never read: they
# describe the fetch URL as of the last fetch, so after `git remote set-url`, with a distinct pushurl,
# or after another clone rewrote the remote, they name commits this remote does not hold. ls-remote
# never asks for anything: no terminal prompt (GIT_TERMINAL_PROMPT=0), ssh in BatchMode (added to
# your GIT_SSH_COMMAND or core.sshCommand, which it keeps), and it is given 60 seconds. With no URL,
# or one ls-remote cannot read in that time without a prompt, nothing says what the remote holds:
# every pushed ref is scanned with its whole history, and the scan says why.
# A tag whose commit the remote holds is its tag object alone. A deleted ref publishes nothing. A line
# that is not git's is refused, never skipped. The working tree is not read: a push sends history.
# `make check` keeps the full-history `gitleaks`, so a gate still reads everything.
gitleaks-push: override export GITLEAKS_OBJECTS_AWK = $(or $(value gitleaks_objects_awk),$(error REFUSING: the gitleaks-objects block is missing, so no pushed identity or tag message could be read: run `luxarch --emit gitleaks-objects` and paste it directly below the gitleaks block))
gitleaks-push: override export GIT_NO_REPLACE_OBJECTS := 1
gitleaks-push: ## secret + identity scan of what THIS push publishes (run by hooks/pre-push, with the refs git hands it on stdin)
	+@$(gitleaks_refusals)true
	@set -e; $(GITLEAKS_HISTORY_ENV) $(gitleaks_push_dir) \
	[ "$$(git rev-parse --is-shallow-repository)" = false ] || { echo "REFUSING: this clone is shallow, so a pushed commit's history may not be here to scan: run git fetch --unshallow first."; exit 1; }; \
	gf=$$(git rev-parse --path-format=absolute --git-path info/grafts); [ ! -e "$$gf" ] || { echo "REFUSING: $$gf rewrites history's parents, so the scan would skip the commits it hides: remove it (git replace --convert-graft-file) first."; exit 1; }; \
	find "$${P%/*}" -maxdepth 1 -name 'luxarch-gitleaks-push.*' -mmin +60 -exec rm -rf -- {} + 2>/dev/null || :; \
	rm -rf -- "$$P"; mkdir -m 700 -- "$$P"; : > "$$P/tags"; : > "$$P/refs"; tips=; nots=; \
	while IFS=' ' read -r lr ls rr rs more; do \
	  [ -n "$$lr$$ls$$rr$$rs$$more" ] || continue; \
	  if [ -z "$$rr" ] || [ -n "$$more" ] || ! printf '%s\n%s\n' "$$ls" "$$rs" | LC_ALL=C grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}' \
	    || printf '%s\n%s\n' "$$ls" "$$rs" | LC_ALL=C grep -Eqvx '[0-9a-f]{40}|[0-9a-f]{64}'; then \
	    echo "REFUSING: '$$lr $$ls $$rr $$rs$${more:+ $$more}' is not a line git hands hooks/pre-push (<local ref> <local sha> <remote ref> <remote sha>), so what this push publishes is unknown: make gitleaks-push runs from that hook."; exit 1; \
	  fi; \
	  printf '%s\n%s\n' "$$lr" "$$rr" >> "$$P/refs"; \
	  case "$$rs" in *[!0]*) if git cat-file -e "$$rs^{commit}" 2>/dev/null < /dev/null; then nots="$$nots $$rs"; fi;; esac; \
	  case "$$ls" in *[!0]*) ;; *) continue;; esac; \
	  git cat-file -e "$$ls" < /dev/null || { echo "REFUSING: the pushed object $$ls is not in this repository, so it cannot be scanned."; exit 1; }; \
	  tips="$$tips $$ls"; [ "$$(git cat-file -t "$$ls" < /dev/null)" != tag ] || printf 'tag %s\n' "$$ls" >> "$$P/tags"; \
	done; \
	U="$${GITLEAKS_PUSH_URL:-}"; rc=0; \
	lsr() { if command -v timeout >/dev/null 2>&1; then timeout 60 "$$@"; elif command -v gtimeout >/dev/null 2>&1; then gtimeout 60 "$$@"; elif command -v perl >/dev/null 2>&1; then perl -e 'alarm shift; exec @ARGV or exit 127' 60 "$$@"; else "$$@"; fi; }; \
	if [ -n "$$U" ]; then sshc=$${GIT_SSH_COMMAND:-$$(git config --get core.sshCommand 2>/dev/null || :)}; \
	  ( export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never SSH_ASKPASS_REQUIRE=never; if [ -n "$$sshc" ] || [ -z "$${GIT_SSH:-}" ]; then GIT_SSH_COMMAND="$${sshc:-ssh} -o BatchMode=yes -o ConnectTimeout=20"; export GIT_SSH_COMMAND; fi; lsr git ls-remote -- "$$U" ) > "$$P/held" 2> "$$P/held.err" < /dev/null || rc=$$?; fi; \
	if [ -n "$$U" ] && [ "$$rc" = 0 ]; then \
	  LC_ALL=C cut -f1 "$$P/held" | LC_ALL=C sed 's/$$/^{commit}/' | git cat-file --batch-check='%(objectname)' > "$$P/held.c"; \
	  nots="$$nots $$(LC_ALL=C grep -Ex '[0-9a-f]{40}|[0-9a-f]{64}' "$$P/held.c" | tr '\n' ' ')"; \
	else \
	  case "$$rc" in 124|142) why="git ls-remote did not answer within 60s";; *) why="git ls-remote failed (exit $$rc)";; esac; [ -n "$$U" ] || why="the hook passed no GITLEAKS_PUSH_URL"; \
	  nots=; echo "gitleaks-push: what the push URL holds could not be read ($$why), so every pushed ref is scanned with its whole history"; \
	  [ -z "$$U" ] || LC_ALL=C sed 's/^/  /' "$$P/held.err"; fi; \
	printf '%s\n' "$$tips" > "$$P/tips"; printf '%s\n' "$$nots" > "$$P/not"; \
	n=0; [ -z "$$tips" ] || n=$$(git rev-list --count $$tips --not $$nots); t=$$(LC_ALL=C grep -c . "$$P/tags" || :); \
	echo "gitleaks-push: this push publishes $$n commit(s) and $$t tag object(s); only they are scanned"
	@set -e; $(GITLEAKS_HISTORY_ENV) $(gitleaks_push_load) C=$$(mktemp); O=$$(mktemp); E=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$O" "$$E"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	[ "$$(git rev-parse --is-shallow-repository)" = false ] || { echo "REFUSING: this clone is shallow, so the scan would read only part of the published history: run git fetch --unshallow first."; exit 1; }; \
	if [ -n "$$(git config --get extensions.partialClone)" ] || git config --type=bool --get-regexp '^remote\..*\.promisor$$' | grep -q ' true$$'; then \
	  echo "REFUSING: this is a partial clone, so the scan cannot read the blobs it lacks: clone the repository in full first."; exit 1; fi; \
	gf=$$(git rev-parse --path-format=absolute --git-path info/grafts); [ ! -e "$$gf" ] || { echo "REFUSING: $$gf rewrites history's parents, so the scan would skip the commits it hides: remove it (git replace --convert-graft-file) first."; exit 1; }; \
	G=$$(git -C '$(subst ','\'',$(CURDIR))' rev-parse --path-format=absolute --git-common-dir); \
	A=$$(git -C '$(subst ','\'',$(CURDIR))' rev-parse --absolute-git-dir); \
	n=$$(git -C '$(subst ','\'',$(CURDIR))' rev-list --count $$RV); \
	a=$$(git -C "$$E" --git-dir="$$A" --work-tree="$$E" -c color.ui=never log $$RV --full-history --format=tformat:C --numstat --root \
	  --diff-merges=first-parent --no-ext-diff --no-textconv > "$$O" && LC_ALL=C awk '$$0 == "C" { c = 0; next } !c && $$1 ~ /^[0-9]+$$/ && $$1 > 0 { c = 1; k++ } END { print k + 0 }' "$$O"); \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	rc=0; docker run --rm $(gitleaks_caps) -e GIT_NO_REPLACE_OBJECTS=1 $(foreach kv,$(GITLEAKS_GIT_CONFIG),-e $(kv)) -e GIT_DIR="$$A" -e GIT_WORK_TREE=/scan -v "$$G":"$$G":ro -v "$$C":/gl.toml:ro -v "$$E":/scan:ro -w /scan \
	  $(GITLEAKS_IMAGE) git /scan -c /gl.toml --redact -v --ignore-gitleaks-allow --gitleaks-ignore-path /scan \
	  --log-opts="$$RV --full-history --root --diff-merges=first-parent --no-textconv --no-ext-diff --no-color --pretty=medium --date=default --no-abbrev-commit" > "$$O" 2>&1 || rc=$$?; \
	cat "$$O"; [ "$$rc" -eq 0 ] || exit "$$rc"; \
	if LC_ALL=C grep -Eq 'stderr is not empty|ERR[^A-Za-z]*\[git\]' "$$O"; then \
	  echo "REFUSING: git failed partway through the history scan (ERR above), so what it had not read yet was never scanned."; exit 1; \
	fi; \
	if [ "$$a" -gt 0 ] && ! grep -Eq '(^|[^0-9])[1-9][0-9]* commits scanned' "$$O"; then \
	  echo "REFUSING: gitleaks scanned no commit of a history holding $$n ($$a adding a line): the scan of this push read nothing (above)."; exit 1; \
	fi; \
	[ "$$n" -eq 0 ] || [ "$$a" -gt 0 ] || echo "gitleaks-push: the $$n pushed commit(s) add no line: nothing to scan (a deletion or an empty commit publishes no content)"
	@set -e; $(GITLEAKS_HISTORY_ENV) $(gitleaks_push_load) C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	mkdir "$$D/t" "$$D/none"; \
	git log $$RV --format= --name-only -z --root --diff-merges=first-parent > "$$D/names"; \
	nl=$$(LC_ALL=C tr -cd '\n' < "$$D/names" | wc -c); \
	[ "$$nl" -eq 0 ] || { echo "REFUSING: a path in history holds a newline, which this scan cannot name: rename it."; exit 1; }; \
	A=$$(git -C '$(subst ','\'',$(CURDIR))' rev-parse --absolute-git-dir); \
	git -C "$$D/none" --git-dir="$$A" --work-tree="$$D/none" -c color.ui=never log $$RV --format= --numstat -z --no-renames --root \
	  --diff-merges=first-parent --no-ext-diff --no-textconv > "$$D/numstat"; \
	T=$$(printf '\t'); LC_ALL=C tr '\000' '\n' < "$$D/numstat" | LC_ALL=C sed -n "s/^-$$T-$$T//p" \
	  | LC_ALL=C sort -u > "$$D/binary"; \
	if [ -s "$$D/binary" ]; then \
	  while IFS= read -r f; do \
	    mkdir -p "$$D/t/$$(dirname "$$f")"; \
	    git -c color.ui=never -c diff.noprefix=false --literal-pathspecs log $$RV \
	      --format= -p --text --no-color --src-prefix=a/ --dst-prefix=b/ --root --diff-merges=first-parent \
	      --no-ext-diff --no-textconv -- "$$f" > "$$D/p"; \
	    { LC_ALL=C tr -d '\000' < "$$D/p" | LC_ALL=C sed -n 's/^+//p'; [ "$$(LC_ALL=C tr -cd '\000' < "$$D/p" | wc -c)" -eq 0 ] \
	      || LC_ALL=C tr -s '\000' '\001' < "$$D/p" | LC_ALL=C sed -n 's/^+//p' | LC_ALL=C grep -a "$$(printf '\001')" \
	      | LC_ALL=C tr '\001' '\n' | LC_ALL=C sed '/^$$/d'; } > "$$D/t/$$f"; \
	  done < "$$D/binary"; \
	  $(gitleaks_no_waiver) \
	  docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	    $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	    --gitleaks-ignore-path /none; \
	fi
	@set -e; $(GITLEAKS_HISTORY_ENV) $(gitleaks_push_load) C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	N=$$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n'); [ $${#N} -eq 32 ]; \
	mkdir -p "$$D/t/commit-message" "$$D/t/tag-message" "$$D/t/mergetag-message" "$$D/none"; \
	git log $$RV --format="$$N commit-message/%H%n%B" > "$$D/raw"; \
	X="$$D/objs"; $(gitleaks_push_objects) LC_ALL=C awk -v n="$$N" -v mode=msg "$$GITLEAKS_OBJECTS_AWK" "$$X.c" >> "$$D/raw"; \
	LC_ALL=C tr -d '\000' < "$$D/raw" > "$$D/msgs"; \
	LC_ALL=C awk -v n="$$N" -v d="$$D/t" \
	  '$$1 == n && NF == 2 { if (f != "") close(f); f = d "/" $$2; printf "" > f; next } \
	   f != "" { print > f }' "$$D/msgs"; \
	docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	  $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	  --gitleaks-ignore-path /none || { \
	  echo "REFUSING: a commit or tag MESSAGE carries a finding (the File above names it:"; \
	  echo "  commit-message/<sha>, tag-message/<object> or mergetag-message/<commit>-<n>). A message is"; \
	  echo "  published with its commit"; \
	  echo "  forever. Reword it (git rebase -i, or git filter-repo --message-callback for older"; \
	  echo "  history), re-run, and ask the OWNER to approve the force-push. Never force-push unapproved."; \
	  exit 1; }
	@set -e; $(GITLEAKS_HISTORY_ENV) $(gitleaks_push_load) C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	mkdir -p "$$D/t" "$$D/none"; \
	git -c core.quotePath=false -c color.ui=never log $$RV --format= --name-only \
	  --root --diff-merges=first-parent > "$$D/names"; LC_ALL=C sort -u < "$$D/names" > "$$D/t/paths"; \
	LC_ALL=C sed -e 's|^refs/heads/||' -e 's|^refs/tags/||' "$$P/refs" > "$$D/t/ref-names"; \
	docker run --rm $(gitleaks_caps) -v "$$D/t":/scan:ro -w /scan -v "$$D/none":/none:ro -v "$$C":/gl.toml:ro \
	  $(GITLEAKS_IMAGE) dir . -c /gl.toml --redact -v --ignore-gitleaks-allow \
	  --gitleaks-ignore-path /none || { \
	  echo "REFUSING: a file PATH or a branch/tag NAME carries a finding (File: paths or ref-names above)."; \
	  echo "  A name is published with the history it is in. Rename it (git mv; git branch -m; for older"; \
	  echo "  history git filter-repo --path-rename), re-run, and ask the OWNER to approve the force-push."; \
	  exit 1; }
	@$(if $(filter environment% command,$(origin GIT_IDENTITY_OK)),$(error REFUSING: GIT_IDENTITY_OK comes from the $(origin GIT_IDENTITY_OK), so the caller chose which authors pass the identity pass: set it in the makefile))set -e; $(GITLEAKS_HISTORY_ENV) unset GIT_INDEX_FILE; $(gitleaks_push_dir) I="$$(mktemp)"; Y="$$(mktemp -d)"; trap 'trap "" HUP INT TERM; rm -rf "$$I" "$$Y" "$$P"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	if [ '$(subst ','\'',$(value GIT_IDENTITY_OK))' != '<214140984\+luxardolabs@users\.noreply\.github\.com>$$$$|<noreply@github\.com>$$$$' ]; then \
	  top=$$(git rev-parse --show-toplevel) && top=$$(CDPATH= cd -P -- "$$top" && pwd -P) || exit 1; \
	  rp() { readlink -f -- "$$1" 2>/dev/null || { [ ! -L "$$1" ] && d=$$(CDPATH= cd -P -- "$$(dirname -- "$$1")" 2>/dev/null && pwd -P) && printf '%s/%s\n' "$$d" "$$(basename -- "$$1")"; }; }; \
	  for f in $(foreach f,$(MAKEFILE_LIST),'$(subst ','\'',$(f))'); do \
	    r=; [ -f "$$f" ] && r=$$(rp "$$f") || r=; rel=$${r#"$$top"/}; \
	    if [ -z "$$r" ] || [ "$$rel" = "$$r" ] || ! git -c core.fsmonitor=false -C "$$top" ls-files --error-unmatch -- "$$rel" >/dev/null 2>&1 \
	      || [ "$$(git -C "$$top" hash-object -- "$$rel" 2>/dev/null)" != "$$(git -C "$$top" rev-parse -q --verify "HEAD:$$rel" 2>/dev/null)" ]; then \
	      echo "REFUSING: GIT_IDENTITY_OK is not the block's own allowance, and make reads $$f, which is not a file this repository commits, unchanged from HEAD (untracked, edited, in another repository, or named with a space): the allowance is honoured only when every makefile make reads is committed here."; exit 1; \
	    fi; \
	  done; \
	fi; \
	$(gitleaks_push_load) git log $$RV --pretty='%an <%ae>%n%cn <%ce>' > "$$I"; \
	cp "$$P/refs" "$$Y/refs"; LC_ALL=C sed -n 's/^\(.*@.*\)$$/a ref named <\1>/p' "$$Y/refs" >> "$$I"; \
	N=$$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n'); [ $${#N} -eq 32 ]; X="$$Y/objs"; $(gitleaks_push_objects) \
	LC_ALL=C awk -v n="$$N" -v mode=id "$$GITLEAKS_OBJECTS_AWK" "$$X.c" > "$$Y/w0"; LC_ALL=C tr '\000-\010\013-\037\177' '?' < "$$Y/w0" > "$$Y/where"; LC_ALL=C cut -f1 "$$Y/where" >> "$$I"; \
	LC_ALL=C tr '\000-\011\013-\037\177' '?' < "$$I" > "$$Y/ids"; cat "$$Y/ids" > "$$I"; \
	bad=$$({ LC_ALL=C grep -avE '$(GIT_IDENTITY_OK)' "$$I" || true; LC_ALL=C awk '/^[^<]*@[^<]*</ { i = index($$0, " <"); if (i > 1 && substr($$0, length($$0)) == ">" && substr($$0, 1, i - 1) == substr($$0, i + 2, length($$0) - i - 2)) next; print }' "$$I" || true; LC_ALL=C grep -avE '^[^<>]* <[^<>]*>$$' "$$I" || true; } | LC_ALL=C sort -u); \
	if [ -n "$$bad" ]; then \
	  echo "REFUSING: a non-fleet identity appears in commit or tag METADATA (author/committer/tagger/signer):"; \
	  echo "$$bad" | LC_ALL=C sed 's/^/    /'; \
	  echo "$$bad" > "$$Y/bad"; w=$$(LC_ALL=C awk -F '\t' 'NR == FNR { b[$$0]; next } ($$1 in b) { print "    " $$2 ": " $$1 }' "$$Y/bad" "$$Y/where" | LC_ALL=C sort -u); \
	  if [ -n "$$w" ]; then echo "  read from the raw objects:"; echo "$$w"; \
	    echo "  A signature carries its signer's user ID when the key is named by address: name it by"; \
	    echo "  fingerprint (git config user.signingKey <fingerprint>) or sign as the fleet identity, then rewrite."; fi; \
	  echo "gitleaks cannot see this — it scans diffs, not commit headers, so it reported no leaks."; \
	  echo "An address here is attached to every affected commit forever, not to one line of one file."; \
	  echo "Scrub per FLEET-ONBOARDING-STANDARD §2: mirror backup -> git filter-repo -> re-verify with"; \
	  echo "  git log --branches --tags --glob='refs/notes/*' HEAD --pretty='%an <%ae>%n%cn <%ce>' | sort -u"; \
	  echo "-> ask the OWNER to approve the force-push, then do it yourself. Never force-push unapproved."; \
	  exit 1; \
	fi

# luxarch:gitleaks-objects asset v1 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit gitleaks-objects`.
# ── The gitleaks block's object reader: every header and signature a commit or tag publishes ──
# Emitted by `luxarch --emit gitleaks-objects`. Paste it into the Makefile directly BELOW the gitleaks
# block: the identity, message and push passes of that block run this program, and each refuses when it
# is missing. It is its own block because it is its own domain (git's raw object format, OpenPGP,
# X.509 and SSH signatures), and the gitleaks block with it inline was past the 1500 lines an emitted
# file may hold.
# Reads the raw objects `git cat-file --batch` prints, each after a `<nonce> <sha> <type>` line, and
# reads every header line a commit or tag carries, continuation lines included:
#   mode=id      prints `<identity><TAB><where>` for each author, committer and tagger line (the date
#                cut off), each address an unknown header holds, and each address a signature carries.
#   mode=msg     prints each tag message, a `mergetag` header's embedded tag included, as
#                `<nonce> tag-message/<sha>` (or `mergetag-message/<commit>-<n>`) and its lines.
#   mode=nested  prints the object each tag of a tag points at.
# A signature is a `gpgsig` / `gpgsig-sha256` header, or a signature block at the end of a tag message.
# An address in one is published with the object: gpg writes the signing user ID (subpacket 28) when
# the key is named by address, an X.509 signature carries the signer's certificate (gitsign's names
# the signer's address), and an armor header can say anything. OpenPGP packets are parsed: the
# signer's user ID, a User ID packet, a human-readable notation, an embedded signature and an
# embedded key block (subpacket 38, `gpg --include-key-block`: the signer's key with every user ID)
# are read;
# an issuer key ID or fingerprint names a key, not an address, and is not an identity. An SSHSIG is
# parsed and each printable string it holds is read; a certificate key and an X.509 signature are read
# for every address-shaped printable run. A signature in a form this cannot parse is refused as
# unreadable, never passed. awk has no bitwise operators, so bits are read with division, and powers of two come from a table
# (busybox awk can be built without `^`).
override define gitleaks_objects_awk
function b64init(   s, i) {
  s = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  for (i = 1; i <= 64; i++) B64[substr(s, i, 1)] = i - 1
  P2[0] = 1
  for (i = 1; i <= 8; i++) P2[i] = P2[i - 1] * 2
}
function decode(text,   L, nl, k, i, c, acc, bits, cnt) {
  cnt = 0; acc = 0; bits = 0; nl = split(text, L, "\n")
  for (k = 1; k <= nl; k++) {
    if (L[k] ~ /^=/) break
    for (i = 1; i <= length(L[k]); i++) {
      c = substr(L[k], i, 1)
      if (c == "=") break
      if (!(c in B64)) return -1
      acc = acc * 64 + B64[c]; bits += 6
      if (bits >= 8) { bits -= 8; BY[++cnt] = int(acc / P2[bits]); acc = acc % P2[bits] }
    }
  }
  return cnt
}
function str(p, e,   s, i) {
  s = ""
  for (i = p; i <= e; i++) s = s sprintf("%c", BY[i])
  return s
}
function num(p, w,   v, k) {
  v = 0
  for (k = 0; k < w; k++) v = v * 256 + BY[p + k]
  return v
}
# v27: a header git writes is skipped only when its value has the shape git writes there (an object
# id, a type word, an encoding name, a tag name with no `@`); any other header is judged, its name
# and value together, so `encoding <an address>` and a header named by an address are identities.
function shaped(hn, hv) {
  if (hn == "tree" || hn == "parent" || hn == "object") return hv ~ /^[0-9a-f]+$/ && (length(hv) == 40 || length(hv) == 64)
  if (hn == "type") return hv ~ /^(commit|tree|blob|tag)$/
  if (hn == "encoding") return hv ~ /^[A-Za-z0-9._:+-]+$/
  if (hn == "tag") return hv !~ /@/
  return 0
}
function out(s, where) {
  if (QUIET) return
  gsub(/[\t\n\r]/, " ", s)
  print s "\t" where
}
function emit(s, where) {
  if (s ~ /[<>]/) out(s, where)
  else if (s ~ /@/) out("signer <" s ">", where)
}
function unreadable(where) {
  out("a signature this pass cannot read <?>", where)
}
# v27: an X.509 signature (CMS) is read as DER, by tag and length (indefinite lengths too): every
# IA5, UTF8, Printable, Teletex, Visible and BMP string, and every email and URI name, holding an `@`
# is an identity; an OCTET STRING that is itself DER is read too. DER it cannot read is unreadable.
# Read as printable runs, the length byte before an emailAddress joined the address.
function bmp(p, e,   s, i) {
  if ((e - p + 1) % 2) return "?"
  s = ""
  for (i = p; i < e; i += 2) s = s ((BY[i] == 0 && BY[i + 1] >= 32 && BY[i + 1] <= 126) ? sprintf("%c", BY[i + 1]) : "?")
  return s
}
function der(p, e, where, indef,   t, l1, n, len, k, s, q) {
  while (p <= e) {
    if (indef && p + 1 <= e && BY[p] == 0 && BY[p + 1] == 0) return p + 2
    t = BY[p++]
    if (t % 32 == 31 || p > e) return -1
    l1 = BY[p++]
    if (l1 < 128) len = l1
    else if (l1 == 128) len = -1
    else { n = l1 - 128; if (n > 4 || p + n - 1 > e) return -1; len = 0; for (k = 0; k < n; k++) len = len * 256 + BY[p + k]; p += n }
    if (len < 0) {
      if (int(t / 32) % 2 == 0) return -1
      p = der(p, e, where, 1)
      if (p < 0) return -1
      continue
    }
    if (p + len - 1 > e) return -1
    if (int(t / 32) % 2 == 1) { if (len > 0 && der(p, p + len - 1, where, 0) < 0) return -1 }
    else if (t == 30) { s = bmp(p, p + len - 1); if (s ~ /@/) emit(s, where) }
    else if (t == 12 || t == 19 || t == 20 || t == 22 || t == 26 || t == 129 || t == 134) { s = str(p, p + len - 1); if (s ~ /@/) emit(s, where) }
    else if (t == 4 && len > 1 && BY[p] == 48) {
      q = QUIET; QUIET = 1; k = der(p, p + len - 1, where, 0); QUIET = q
      if (k == p + len) der(p, p + len - 1, where, 0)
    }
    p += len
  }
  return indef ? -1 : p
}
function subs(p, e, where,   l1, len, t, nl, vl) {
  while (p <= e) {
    l1 = BY[p++]
    if (l1 < 192) len = l1
    else if (l1 < 255) { if (p > e) return 0; len = (l1 - 192) * 256 + BY[p++] + 192 }
    else { if (p + 3 > e) return 0; len = num(p, 4); p += 4 }
    if (len < 1 || p + len - 1 > e) return 0
    t = BY[p] % 128
    if (t == 28) emit(str(p + 1, p + len - 1), where)
    else if (t == 32) { if (!sig(p + 1, p + len - 1, where)) return 0 }
    else if (t == 38) { if (len < 3 || !pgp(p + 2, p + len - 1, where)) return 0 }
    else if (t == 20) {
      if (len < 9) return 0
      nl = num(p + 5, 2); vl = num(p + 7, 2)
      if (9 + nl + vl != len) return 0
      if (BY[p + 1] >= 128) emit(str(p + 9 + nl, p + 8 + nl + vl), where)
    }
    p += len
  }
  return p == e + 1
}
function sig(p, e, where,   v, w, cnt) {
  if (p > e) return 0
  v = BY[p]
  if (v == 3) return 1
  if (v != 4 && v != 5 && v != 6) return 0
  w = (v == 6) ? 4 : 2
  p += 4
  if (p + w - 1 > e) return 0
  cnt = num(p, w); p += w
  if (p + cnt - 1 > e || !subs(p, p + cnt - 1, where)) return 0
  p += cnt
  if (p + w - 1 > e) return 0
  cnt = num(p, w); p += w
  if (p + cnt - 1 > e || !subs(p, p + cnt - 1, where)) return 0
  return 1
}
function pgp(p, e, where,   h, tag, len, l1, lt, w) {
  while (p <= e) {
    h = BY[p++]
    if (h < 128) return 0
    if (int(h / 64) % 2) {
      tag = h % 64
      if (p > e) return 0
      l1 = BY[p++]
      if (l1 < 192) len = l1
      else if (l1 < 224) { if (p > e) return 0; len = (l1 - 192) * 256 + BY[p++] + 192 }
      else if (l1 == 255) { if (p + 3 > e) return 0; len = num(p, 4); p += 4 }
      else return 0
    } else {
      tag = int(h / 4) % 16; lt = h % 4
      if (lt == 3) len = e - p + 1
      else { w = (lt == 0) ? 1 : (lt == 1) ? 2 : 4; if (p + w - 1 > e) return 0; len = num(p, w); p += w }
    }
    if (p + len - 1 > e) return 0
    if (tag == 2) { if (!sig(p, p + len - 1, where)) return 0 }
    else if (tag == 13) emit(str(p, p + len - 1), where)
    else if (tag != 4 && tag != 6 && tag != 12 && tag != 14 && tag != 17) return 0
    p += len
  }
  return 1
}
function sshstrings(p, e, where,   len, s) {
  while (p <= e) {
    if (p + 3 > e) return 0
    len = num(p, 4); p += 4
    if (p + len - 1 > e) return 0
    s = str(p, p + len - 1)
    if (s ~ /^[ -~]*$/ && s ~ /@/ && s !~ /^[a-z0-9.-]+@openssh[.]com$/) emit(s, where)
    p += len
  }
  return 1
}
# v27: an SSH certificate (PROTOCOL.certkeys), field by field: its key id and principals are judged as
# identities, and its key type and extension names (`…@openssh.com`) are not. Read as printable runs,
# the key type `ssh-ed25519-cert-v01@openssh.com` was an address, so every certificate was refused.
function sshfield(p, e,   len) {
  if (p + 3 > e) return -1
  len = num(p, 4)
  return (p + 3 + len > e) ? -1 : p + 4 + len
}
function sshprincipals(p, e, where,   len, s) {
  while (p <= e) {
    if (p + 3 > e) return 0
    len = num(p, 4); p += 4
    if (p + len - 1 > e) return 0
    s = str(p, p + len - 1)
    if (s ~ /@/) emit(s, where)
    p += len
  }
  return 1
}
# (name, data) pairs; data is empty or a string holding the value. A name is a name, never an
# identity (GitHub's SSH CA names an extension `login@github.com`); a value holding an `@` is judged.
function sshopts(p, e, where,   len, s) {
  while (p <= e) {
    if (p + 3 > e) return 0
    len = num(p, 4); p += 4; if (p + len - 1 > e) return 0
    p += len
    if (p + 3 > e) return 0
    len = num(p, 4); p += 4; if (p + len - 1 > e) return 0
    if (len >= 4 && num(p, 4) == len - 4) s = str(p + 4, p + len - 1)
    else s = str(p, p + len - 1)
    if (s ~ /@/) emit(s, where)
    p += len
  }
  return 1
}
function sshkey(p, e, where,   len, t, q0, q1, s) {
  if (!sshstrings(p, e, where)) return 0
  len = num(p, 4); t = str(p + 4, p + 3 + len)
  if (t !~ /^sk-/) return 1
  while (p <= e) { len = num(p, 4); q0 = p + 4; q1 = p + 3 + len; p = q1 + 1 }
  s = str(q0, q1); if (s ~ /@/) emit(s, where)
  return 1
}
function sshcert(p, e, where,   len, t, n, k, q, q0) {
  if (p + 3 > e) return 0
  len = num(p, 4); if (p + 3 + len > e) return 0
  t = str(p + 4, p + 3 + len); p += 4 + len
  if (t ~ /^ssh-ed25519-cert/) n = 2
  else if (t ~ /^sk-ssh-ed25519-cert/) n = 3
  else if (t ~ /^ecdsa-sha2-[a-z0-9]+-cert/ || t ~ /^ssh-rsa-cert/) n = 3
  else if (t ~ /^sk-ecdsa-sha2-[a-z0-9]+-cert/) n = 4
  else if (t ~ /^ssh-dss-cert/) n = 5
  else return 0
  for (k = 1; k <= n; k++) {
    q0 = p; p = sshfield(p, e); if (p < 0) return 0
    if (k == n && t ~ /^sk-/) { q = str(q0 + 4, p - 1); if (q ~ /@/) emit(q, where) }
  }
  p += 12
  if (p + 3 > e) return 0
  len = num(p, 4); p += 4; if (p + len - 1 > e) return 0
  if (len > 0) { q = str(p, p + len - 1); if (q ~ /@/) emit(q, where) }
  p += len
  if (p + 3 > e) return 0
  len = num(p, 4); p += 4; if (p + len - 1 > e || !sshprincipals(p, p + len - 1, where)) return 0
  p += len + 16
  for (k = 1; k <= 2; k++) {
    if (p + 3 > e) return 0
    len = num(p, 4); p += 4; if (p + len - 1 > e || !sshopts(p, p + len - 1, where)) return 0
    p += len
  }
  for (k = 1; k <= 3; k++) { p = sshfield(p, e); if (p < 0) return 0 }
  return p == e + 1
}
function ssh(e, where,   p, i, len) {
  if (e < 10 || str(1, 6) != "SSHSIG") return 0
  p = 11
  for (i = 1; i <= 5; i++) {
    if (p + 3 > e) return 0
    len = num(p, 4); p += 4
    if (p + len - 1 > e) return 0
    if (i == 1) {
      if (len >= 4 && num(p, 4) <= len - 4 && str(p + 4, p + 3 + num(p, 4)) ~ /-cert-/) { if (!sshcert(p, p + len - 1, where)) return 0 }
      else if (!sshkey(p, p + len - 1, where)) return 0
    } else if (i < 5 && str(p, p + len - 1) ~ /@/) emit(str(p, p + len - 1), where)
    p += len
  }
  return p == e + 1
}
# v27: each line is read as git reads it, a trailing `\r` and spaces dropped and a BEGIN line matched by
# its prefix; a line after the checksum (`=…`) or after base64 padding makes it unreadable; in a `gpgsig` value (`required`) a line outside an armor block is judged too, and one
# with no `@` makes the signature unreadable: the value is armor blocks and nothing else. Before a
# tag's signature is its message, which the message pass reads.
function armor(text, where, required,   L, nl, i, k, ty, body, found, ok, nb, hv, tail, bad) {
  nl = split(text, L, "\n"); found = 0
  for (k = 1; k <= nl; k++) sub(/[ \t\r]+$/, "", L[k])
  for (i = 1; i <= nl; i++) {
    if (!match(L[i], /^-----BEGIN (PGP SIGNATURE|PGP MESSAGE|SSH SIGNATURE|SIGNED MESSAGE)-----/)) {
      if (required && L[i] ~ /@/) emit(L[i], where)
      else if (required && L[i] != "") unreadable(where)
      continue
    }
    ty = substr(L[i], 12, RLENGTH - 16); body = ""; ok = 0; found++; tail = 0; bad = 0
    for (i++; i <= nl; i++) {
      if (index(L[i], "-----END " ty "-----") == 1) { ok = 1; break }
      if (L[i] ~ /^=/) { if (tail == 2) bad = 1; tail = 2 }
      else if (tail && L[i] != "") bad = 1
      else if (L[i] ~ "^[A-Za-z0-9+/=]+$") { body = body L[i] "\n"; if (L[i] ~ /=/) tail = 1 }
      else if (L[i] ~ /@/) { hv = L[i]; sub(/^[^:]*:[ ]*/, "", hv); emit(hv, where) }
    }
    nb = (ok && !bad) ? decode(body) : -1
    if (nb <= 0) { unreadable(where); continue }
    if (ty ~ /^PGP/) ok = pgp(1, nb, where)
    else if (ty == "SSH SIGNATURE") ok = ssh(nb, where)
    else ok = (der(1, nb, where, 0) == nb + 1)
    if (!ok) unreadable(where)
  }
  if (required && !found) unreadable(where)
}
function object(text, otyp, osha, where, name, top,   L, nl, i, hn, hv, sp, body, j, target) {
  nl = split(text, L, "\n"); i = 1
  while (i <= nl && L[i] != "") {
    hn = L[i]; sp = index(hn, " "); hv = (sp && sp < length(hn)) ? substr(hn, sp + 1) : ""; hn = (sp > 1) ? substr(hn, 1, sp - 1) : (sp ? "" : hn)
    for (i++; i <= nl && L[i] ~ /^ /; i++) hv = hv "\n" (length(L[i]) > 1 ? substr(L[i], 2) : "")
    if (mode == "nested") {
      if (hn == "object") target = hv
      else if (hn == "type" && hv == "tag" && top) print target
    } else if (hn == "mergetag") {
      object(hv, "tag", osha, "the mergetag in commit " osha, "mergetag-message/" osha "-" (++MT), 0)
    } else if (mode != "id") {
      continue
    } else if (hn == "author" || hn == "committer" || hn == "tagger") {
      sub(/ [0-9]+ [-+][0-9][0-9][0-9][0-9]$/, "", hv); out(hv, where)
    } else if (hn == "gpgsig" || hn == "gpgsig-sha256") {
      armor(hv, "the signature of " where, 1)
    } else if ((hn " " hv) ~ /@/ && !shaped(hn, hv)) {
      out(hn " <" hv ">", where)
    }
  }
  if (otyp != "tag") return
  body = ""
  for (j = i + 1; j <= nl; j++) body = body L[j] "\n"
  if (mode == "msg") printf "%s %s\n%s", n, name, body
  else if (mode == "id") armor(body, "the signature of " where, 0)
}
function flush() {
  if (typ == "commit") object(buf, typ, sha, "commit " sha, "", 1)
  else if (typ == "tag") object(buf, typ, sha, "tag " sha, "tag-message/" sha, 1)
  buf = ""; typ = ""
}
BEGIN { b64init(); buf = ""; typ = ""; sha = ""; MT = 0 }
NF == 3 && $1 == n { flush(); sha = $2; typ = $3; next }
{ buf = buf $0 "\n" }
END { flush() }
endef
unexport gitleaks_objects_awk

# luxarch:gitleaks-context asset v3 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit gitleaks-context`.
# ── The gitleaks block's build-context stager: what each image build would send, laid out and copied ──
# Emitted by `luxarch --emit gitleaks-context`. Paste it into the Makefile directly BELOW the
# gitleaks-objects block: the gitleaks block's working-tree pass runs this program, and refuses when it
# is missing. It is its own block because it is its own domain (BuildKit's ignore matcher), and the
# gitleaks block with it inline was past the 1500 lines an emitted file may hold.
# One process (python3 in the luxlint image, no network): `farm` lays out a link for each path in
# `cand` (a `dir/` entry: every file under it) for BuildKit to judge, only where one of the builds in
# `ctx` would send it (each build's own ignore file, read as BuildKit reads it, a directory it leaves
# out whole never walked; an ignore file holding an escape or a class `kind` does not read, or a byte
# outside printable ASCII, is not read here, so every path in that context is laid out), and `copy`
# copies each path in `sent` out of the checkout, a link as a link and a file with its NUL bytes
# stripped, below one empty line: gitleaks drops a file, and says nothing, when its first bytes are
# those of a program, a PDF or another binary type (so a finding's line reads one higher than the
# file's). Paths are bytes end to end.
# The builds this makefile's image block declares, one `<context><TAB><Dockerfile>` line each, for
# the working-tree pass: each image of IMAGES (or the one image) by the build core's `img_context` and
# `img_dockerfile`, the mirror when MIRROR_VERSION is set, and each `--build-context <name>=<dir>` in
# BUILD_ARGS (a named context reads its own `.dockerignore`, so its Dockerfile field is empty).
override gitleaks_q = '$(subst ','\'',$(1))'
override gitleaks_pair = printf '%s\t%s\n' $(call gitleaks_q,$(call img_context,$(1))) $(call gitleaks_q,$(call img_dockerfile,$(1)));
override gitleaks_named = $(patsubst --build-context=%,%,$(filter --build-context=%,$(BUILD_ARGS))) $(patsubst --build-context:NEXT:%,%,$(filter --build-context:NEXT:%,$(join $(BUILD_ARGS),$(addprefix :NEXT:,$(wordlist 2,$(words $(BUILD_ARGS)),$(BUILD_ARGS))))))
override gitleaks_declared = $(if $(value img_context),$(if $(IMAGE_LIST),$(foreach n,$(IMAGE_LIST),$(call gitleaks_pair,$(n))),$(call gitleaks_pair,))$(if $(strip $(MIRROR_VERSION)),$(call gitleaks_pair,MIRROR)))$(foreach x,$(strip $(gitleaks_named)),printf '%s\t\n' $(call gitleaks_q,$(patsubst $(firstword $(subst =, ,$(x)))=%,%,$(x)));)
unexport gitleaks_q gitleaks_pair gitleaks_named gitleaks_declared
override define gitleaks_context_py
import os, sys
mode, w, d = sys.argv[1], os.fsencode(sys.argv[2]), os.fsencode(sys.argv[3])
def names(f):
    with open(os.path.join(d, f), "rb") as h:
        return [n for n in h.read().split(b"\n") if n]
def entry(p):
    return os.path.islink(p) or os.path.isfile(p)
if mode == "farm":
    import posixpath, re
    def dec(b):
        return b.decode("utf-8", "surrogateescape")
    def clean(p):  # Go's filepath.Clean on a slash path
        p = posixpath.normpath(p)
        return p[1:] if p.startswith("//") else p
    def kind(p):
        # moby patternmatcher Pattern.compile. A `\` escapes one punctuation character and a `[...]` class
        # holds no `[`, `*`, `?` or `\`; any other escape or class raises ValueError (not judged here)
        reg, k, i, n = "^", "exact", 0, 0
        while i < len(p):
            ch, i, n = p[i], i + 1, n + 1
            if ch == "\\":
                if i >= len(p) or p[i].isalnum() or not p[i].isprintable():
                    raise ValueError(p)
                reg, k, i = reg + "\\" + p[i], "regexp", i + 1
            elif ch == "[":
                j = p.find("]", i)
                body = p[i:j] if j > 0 else ""
                if not body.lstrip("^") or re.search(r"[\[*?\\]", body):
                    raise ValueError(p)
                reg, k, i = reg + "[" + re.sub(r"([.+()|{}$])", r"\\\1", body) + "]", "regexp", j + 1
            elif ch == "]":
                raise ValueError(p)
            elif ch == "*" and p[i:i + 1] == "*":
                i += 2 if p[i + 1:i + 2] == "/" else 1
                if i < len(p) or k != "exact":
                    reg, k = reg + ("(.*/)?" if i < len(p) else ".*"), "regexp"
                k = "suffix" if n == 1 else k if i < len(p) or k != "exact" else "prefix"
            elif ch in "*?":
                reg, k = reg + ("[^/]*" if ch == "*" else "[^/]"), "regexp"
            else:  # Go leaves `^` unescaped: in a regexp pattern it anchors, as in Python
                reg += ch if ch == "^" else re.escape(ch)
        rx = re.compile(reg + r"\Z")
        return {"exact": lambda s: s == p, "prefix": lambda s: s.startswith(p[:-2]),
                "suffix": lambda s: s.endswith(p[2:]) or (p[2:3] == "/" and s == p[3:]),
                "regexp": lambda s: rx.match(s) is not None}[k]
    class Ignore:
        # one build's ignore file as BuildKit applies it: moby ignorefile.ReadAll and patternmatcher.New,
        # each path matched with its directory's results (MatchesUsingParentResults), and an excluded
        # directory left out whole when no exception can reach into it (fsutil filterFS.Walk)
        def __init__(self, pats):
            bare = [(e, p.removesuffix("/**").removesuffix("/*")) for e, _m, p in pats]
            self.pats, self.memo, self.exc = pats, {}, [p + "/" for e, p in bare if e]
            self.prefix = not any(e and re.search(r"[*?^\[\]\\]", p) for e, p in bare)
        def judge(self, path, parent):
            hit, info = False, [False] * len(self.pats)
            for j, (e, m, _p) in enumerate(self.pats):
                got = parent[j] if parent else False
                if not got and e == hit:
                    up = path.split("/")
                    got = m(path) or (not parent and any(m("/".join(up[:k])) for k in range(1, len(up))))
                info[j] = got
                hit = not e if got else hit
            return hit, info
        def skipped(self, dp):
            if dp not in self.memo:
                up = dp.rpartition("/")[0]
                gone, info = self.skipped(up) if up else (False, None)
                if not gone:
                    hit, info = self.judge(dp, info)
                    gone = hit and self.prefix and not any(x.startswith(dp + "/") for x in self.exc)
                self.memo[dp] = (gone, info)
            return self.memo[dp]
        def sends(self, path):
            up = path.rpartition("/")[0]
            gone, info = self.skipped(up) if up else (False, None)
            return not gone and not self.judge(path, info)[0]
    def ignore(b):
        # None where this cannot judge as BuildKit does (an escape or class `kind` does not read, a byte
        # outside printable ASCII, an over-long line, a bare `!`): every path in that context is laid out
        try:
            t, pats = b.decode("ascii"), []
            if re.search(r"[\x00-\x08\x0e-\x1f\x7f]|[^\n]{60000}", t):
                return None
            for ln in t.split("\n"):
                ln = ln.removesuffix("\r")
                if ln.startswith("#") or not ln.strip():
                    continue
                inv = ln.strip().startswith("!")
                ln = ln.strip()[1:].strip() if inv else ln.strip()
                ln = clean(ln) if ln else ln
                ln = clean(("!" if inv else "") + (ln[1:] if len(ln) > 1 and ln.startswith("/") else ln))
                if ln == "!":
                    return None
                e = ln.startswith("!")
                pats.append((e, kind(ln[e:]), ln[e:]))
        except (UnicodeDecodeError, ValueError, re.error):
            return None
        return Ignore(pats)
    # each build this pass stages: `<n> TAB <context> TAB <ignore file>`, its ignore file copied to ig/<n>
    ctx = []
    for ln in names(b"ctx"):
        n, c = ln.split(b"\t")[:2]
        with open(os.path.join(d, b"ig", n), "rb") as h:
            ctx.append((clean(dec(c)), ignore(h.read())))
    def inside(p, c):
        return p if c == "." else p[len(c) + 1:] if p.startswith(c + "/") else None
    def reaches(dp):  # a build sends something under the directory dp, or its context lies below it
        return any(c == dp or c.startswith(dp + "/") if (r := inside(dp, c)) is None else ig is None or not ig.skipped(r)[0] for c, ig in ctx)
    def sent(p):
        return any((r := inside(p, c)) is not None and (ig is None or ig.sends(r)) for c, ig in ctx)
    for p in names(b"cand"):
        src, got, s = os.path.join(w, p.rstrip(b"/")), [], dec(p.rstrip(b"/"))
        if p.endswith(b"/") and reaches(s):
            for here, dirs, files in os.walk(src):
                at = dec(os.path.relpath(here, w))
                dirs[:] = [n for n in dirs if os.path.islink(os.path.join(here, n)) or reaches(at + "/" + dec(n))]
                got += [os.path.relpath(os.path.join(here, n), w) for n in files + dirs if entry(os.path.join(here, n)) and sent(at + "/" + dec(n))]
        elif not p.endswith(b"/") and entry(src) and sent(s):
            got.append(p)
        for q in got:
            if b"\n" in q:
                print("REFUSING: a path in the working tree holds a newline, which this scan cannot name: rename it.")
                sys.exit(1)
            dst = os.path.join(d, b"s", q)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if not os.path.lexists(dst):
                os.symlink(b"-", dst)
elif mode == "copy":
    for p in names(b"sent"):
        src, dst = os.path.join(w, p), os.path.join(d, b"t", p)
        if not entry(src):
            continue
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if os.path.islink(src):
            os.symlink(os.readlink(src), dst)
            continue
        with open(src, "rb") as i, open(dst, "wb") as o:
            o.write(b"\n")
            for chunk in iter(lambda: i.read(1 << 20), b""):
                o.write(chunk.replace(b"\0", b""))
endef
unexport gitleaks_context_py
# The rest of the gitleaks block's `builds` reader (its `gitleaks_stage_py` runs this after its own
# text, in the same scope): which goals may build, by make's database; asking each of them, and each
# sub-make, as a dry run; and printing what was read.
override define gitleaks_asker_py
    buildy = re.compile(r"\b(?:docker|podman)\b(?![ \t]+(?:" + "|".join(runs | {"login", "logout", "info", "version"}) + r")\b)|\b(?:buildx|g?make)\b|GITLEAKS_SUBMAKE|\$[({](?:shell|eval)\b|\$[({]\$")
    def builder(db):
        # which goals may build, by make's database: a recipe, its prerequisites' (explicit, pattern or
        # `.DEFAULT`), and every variable they reference, followed to the end, naming docker or podman
        # (but for a subcommand that builds nothing: run, push, login), buildx or make; `$(shell)`,
        # `$(eval)`, a computed name and a second expansion count as naming one
        vals, rules = {}, {}
        for m in re.finditer(r"(?m)^(?:# )?(?:[^#\s:]+: )?(?:override |export )?([^\s=:#]+) (?::{1,3}|\+|\?|!)?= ?(.*)$", db):
            vals.setdefault(m.group(1), []).append(m.group(2))
        for m in re.finditer(r"(?ms)^define (\S+)\n(.*?)^endef$", db):
            vals.setdefault(m.group(1), []).append(m.group(2))
        def taints(text):
            todo, seen = [text], set()
            while todo:
                t = todo.pop()
                if buildy.search(t):
                    return True
                for a, b in re.findall(r"\$[({]\s*(?:call\s+|value\s+)?([^\s:,=()${}]+)|\$([A-Za-z0-9_])", t):
                    if (a or b) not in seen:
                        seen.add(a or b)
                        todo += vals.get(a or b, [])
            return False
        files, pats = db.split("\n# Files\n", 1)[1], []
        imp = db.split("\n# Implicit Rules\n", 1)[1].split("\n# Files\n", 1)[0] if "\n# Implicit Rules\n" in db else ""
        for sect, into in ((files, None), (imp, pats)):
            for blk in sect.split("\n\n"):
                line0, has, rec = block(blk)
                m = rule.match(line0)
                if m:
                    head = (line0[m.end():].split(";", 1) + [""])[:2]
                    dirty = rec is None or taints(rec + head[1]) or "$" in head[0]
                    for t in m.group(1).split():
                        if into is None:
                            rules.setdefault(t, []).append((head[0].replace("|", " ").split(), dirty, has))
                        else:
                            pats.append((t, dirty))
        dflt = any(d for _p, d, _h in rules.get(".DEFAULT", []))
        memo = {}
        def builds(g):
            if g not in memo:
                memo[g] = False
                rs = rules.get(g, [])
                if not any(h for _p, _d, h in rs):  # no recipe of its own: make runs a pattern rule's or .DEFAULT's
                    memo[g] = dflt or any(d for p, d in pats if re.fullmatch(re.escape(p).replace("%", ".*", 1), g))
                memo[g] = memo[g] or any(d or any(builds(x) for x in ps) for ps, d, _h in rs)
            return memo[g]
        return builds
    dummy, sentinel, truthy = "gitleaks-default-goal", "gitleaks-unread-value", ("", "1", "t", "T", "TRUE", "true", "True")
    with open(os.path.join(d, b"bk") if os.path.isfile(os.path.join(d, b"bk")) else os.devnull, "rb") as h:
        ubk = h.read().decode("utf-8", "surrogateescape")
    def database(args, cwd, rel, hold, more, cv):
        # make's database, each makefile a rewritten copy (`hold` gains them); None, unread, where it
        # cannot be read or make generates a makefile the checkout lacks (its recipe writes nothing here)
        try:
            for k in (0, 1):
                db = run(["-qpR", "--debug=m", *hold, *args, "__gitleaks_no_such_target__"], cwd, rel, more, cv).stdout
                listed_mk = re.search(r"(?m)^MAKEFILE_LIST :?= ?(.*)$", db)
                mklist = shlex.split(listed_mk.group(1)) if listed_mk else []
                if not listed_mk or not all(own_copy(os.path.join(cwd, m)) for m in mklist):
                    unread("")
                    return None
            hold += [y for m in mklist for y in ("-o", m)]
        except (OSError, subprocess.TimeoutExpired, ValueError):
            unread("")
            return None
        made = [m for m in re.findall(r"Must remake target '([^']*)'", db.split("Updating goal targets", 1)[0]) if not os.path.exists(os.path.join(cwd, m))
                and "#  recipe to execute" in (re.search(r"(?ms)^" + re.escape(m) + r":.*?(?:\n\n|\Z)", db.split("\n# Files\n", 1)[-1]) or re.match("", "")).group(0)]
        if "\n# Files\n" not in db or made:
            was = whence[0]
            whence[0] += " (make remakes " + made[0] + " as it reads the makefiles)" if made else ""
            unread("")
            whence[0] = was
            return None
        m = re.search(r"(?m)^DOCKER_BUILDKIT :?= ?(.*)$", db)
        legacy_env[0] = ubk not in truthy or m is not None and m.group(1).strip() not in truthy
        return db
    norule = re.compile(r"(?:\S+: )?\*\*\* No rule to make target '([^']*)'\.(?:  Stop\.)?")
    flagword = re.compile(r"\b(?:MAKEFLAGS|MFLAGS|MAKEOVERRIDES|GNUMAKEFLAGS)\b")
    flag_memo = {}
    def reads_flags(ctx):
        # a recipe this run reaches that is not written in an image or artifact-image block, or a
        # variable it references followed to the end, names make's own flags: it can print a line only
        # under `--trace` (a line printed as make reads the makefiles is followed by make's own trace
        # before any recipe, so it moves no recipe's place)
        if ctx is None:
            return True
        db, cwd, goals = ctx
        if (db, cwd, tuple(goals)) not in flag_memo:
            pre, where, _tv, _pv = db_graph(db)
            vals, recs = {}, {}
            for m in re.finditer(r"(?m)^(?:# )?(?:[^#\s:]+: )?(?:override |export )?([^\s=:#]+) (?::{1,3}|\+|\?|!)?= ?(.*)$", db):
                vals.setdefault(m.group(1), []).append(m.group(2))
            for m in re.finditer(r"(?ms)^define (\S+)\n(.*?)^endef$", db):
                vals.setdefault(m.group(1), []).append(m.group(2))
            for blk in db.split("\n# Files\n", 1)[-1].split("\n\n"):
                line0, _has, rec = block(blk)
                m = rule.match(line0)
                for t in m.group(1).split() if m and rec else ():
                    recs.setdefault(t, []).append(rec + line0[m.end():])
            reach, todo = set(), list(goals)
            while todo:
                x = todo.pop()
                if x not in reach:
                    reach.add(x)
                    todo += pre.get(x, ())
            def names_flags(text):
                todo, seen = [text], set()
                while todo:
                    s = todo.pop()
                    if flagword.search(s):
                        return True
                    for a, b in re.findall(r"\$[({]\s*(?:call\s+|value\s+)?([^\s:,=()${}]+)|\$([A-Za-z0-9_])", s):
                        if (a or b) not in seen:
                            seen.add(a or b)
                            todo += vals.get(a or b, [])
                return False
            flag_memo[(db, cwd, tuple(goals))] = any(
                names_flags(r) for t in reach for r in recs.get(t, ())
                if not any(emitted_at(cwd, F, N) for F, N in where.get(t, ())))
        return flag_memo[(db, cwd, tuple(goals))]
    def dry(q, rel, one1, label, is_default=False, goals=(), ctx=None, alone=None):
        # one dry run, read; one make stopped (an `$(error)`, a prerequisite no rule makes) printed part
        # of what it runs, so it is unread, named, as is a `.DEFAULT` build from the goal's name.
        # Each recipe it prints is read on its own, under the place `--trace` names for it, with the
        # emitted blocks it is written in (v2; ctx: the database, directory and goals asked). A recipe
        # prints text too, a line shaped like a trace among it, so before any recipe is credited the
        # same dry run is asked without `--trace` (alone()): a line it prints that is shaped like a
        # trace is a recipe's own, and then nothing in this run is credited (every build in the copy
        # is read as the repo's). A recipe can print such a line only under `--trace` by reading make's
        # flags, so neither is anything credited where a recipe this run reaches outside the blocks
        # reads them (reads_flags)
        whence[0] = label
        if q is None:
            unread("")
            return
        f0, n0 = set(found), len(submakes)
        segs, key, buf = [], None, []
        for ln in q.stdout.split("\n"):
            m = traced.fullmatch(ln)
            if m:
                segs.append((key, buf))
                key, buf = (m.group(1), int(m.group(2)), m.group(3)), []
            else:
                buf.append(ln)
        segs.append((key, buf))
        segs = [(k, b) for k, b in segs if "".join(b).strip()]
        credit = [credited(ctx, key) for key, _b in segs]
        if any(credit):
            p = alone() if alone is not None else None
            if p is None or any(traced.fullmatch(x) for x in p.stdout.split("\n")) or reads_flags(ctx):
                credit = [frozenset()] * len(segs)
        for (key, buf), c in zip(segs, credit):
            emit[0] = c
            commands("\n".join(buf), rel, one1)
        emit[0] = frozenset()
        if is_default and (any(dummy in "\t".join(x) for x in found - f0) or any(dummy in str(s[:3]) for s in submakes[n0:])):
            found.intersection_update(f0)
            del submakes[n0:]
            whence[0] = label + " (its recipe builds from the goal's name)"
            unread("")
        # a goal with no rule at all runs nothing, there as here (`$(MAKE) smoke` with no smoke block)
        err = [x.strip() for x in (q.stderr or "").splitlines() if "***" in x]
        if q.returncode != 0 and not (err and all((m := norule.fullmatch(x)) and m.group(1) in goals for x in err)):
            whence[0] = label + " (its dry run failed: " + (err[-1] if err else "make exited " + str(q.returncode))[:200] + ")"
            unread("")
    def asked(fn):
        # what fn adds to the builds read and the sub-makes queued, taken back out
        f0, n0 = set(found), len(submakes)
        fn()
        got, subs = found - f0, submakes[n0:]
        found.intersection_update(f0)
        del submakes[n0:]
        return got, subs
    for dd in sorted(need, key=len):
        r0 = dd[len(wr):].lstrip("/")
        names = set(os.listdir(top + dd[len(wr):]))
        ent = next((n for n in ents if n in names), None)
        if ent is None or posixpath.join(r0, ent) not in listed:
            continue
        cwd = top + dd[len(wr):]
        rel = dd[len(wr):].lstrip("/") or "."
        whence[0] = posixpath.join(r0, ent)
        hold = [y for m in sorted(mks) if not os.path.relpath(m, dd).startswith("..") for y in ("-o", os.path.relpath(m, dd))]
        hold += [y for g in mine for y in ("-o", g)]
        mk = whence[0]
        db = database(["-f", ent], cwd, rel, hold, {}, ())
        if db is None:
            continue
        goals, one1 = goals_of(db, mk), oneshell(db)
        parent[0] = {"cwd": cwd, "rel": rel, "args": ("-f", ent), "env": {}, "cvars": {}, "hold": tuple(hold),
                     "files": (rel_of(ent, rel),)}
        # every goal on its own (MAKECMDGOALS is that goal alone), the default goal with none, and
        # a name no rule makes when `.DEFAULT` has a recipe; only a goal whose recipes may build is asked
        dg, builds = re.search(r"(?m)^\.DEFAULT_GOAL :?= ?(\S.*)$", db), builder(db)
        asks = ([None] if dg and builds(dg.group(1).strip()) else []) + [g for g in goals if builds(g)]
        asks += [dummy] if builds(dummy) and re.search(r"(?m)^\.DEFAULT:.*\n(?:#.*\n)*?#  recipe to execute", db.split("\n# Files\n", 1)[1]) else []
        def one(g, cwd=cwd, rel=rel, ent=ent, hold=hold, trace=True):
            try:
                return run(["-n", "-B", *(["--trace"] if trace else []), "--no-print-directory", *hold, "-f", ent, *([g] if g else [])], cwd, rel)
            except (OSError, subprocess.TimeoutExpired):
                return None
        with ThreadPoolExecutor(max_workers=8) as pool:
            for g, q in zip(asks, pool.map(one, asks)):
                dry(q, rel, one1, mk + ": " + (".DEFAULT" if g == dummy else g or "(its default goal)"), g == dummy, [g],
                    None if g == dummy else (db, cwd, [g] if g else [dg.group(1).strip()] if dg else []), lambda g=g: one(g, trace=False))
    # each sub-make a recipe runs (`$(MAKE) -f docker.mk image`, `$(MAKE) -C dir`), asked for the
    # builds of the goals it is given, in the directory it runs in; one it cannot ask is unread
    while submakes:
        base, fs, gs, cv, ev, fl, unk, via = submakes.pop(0)
        if (base, fs, gs, cv, ev, fl) in made_subs:
            continue
        made_subs.add((base, fs, gs, cv, ev, fl))
        whence[0] = via + " (make -C " + " ".join([base, *(y for f in fs for y in ("-f", f)), *fl, *gs, *(c for _, c in cv)]) + ")"
        here = posixpath.normpath(posixpath.join(top, base))
        # a directory or makefile the checkout does not hold (one a recipe makes as it runs), one
        # outside it, and more sub-makes than a real tree runs, are unread
        if base.startswith(("/", "..")) or here != top and not here.startswith(top + "/") or len(made_subs) > 200 or not (
                os.path.isdir(os.path.join(wr, base)) and all(os.path.lexists(os.path.join(wr, f)) for f in fs)
                and all(own_copy(os.path.join(top, f)) for f in fs)):
            unread("")
            continue
        args = [y for f in fs for y in ("-f", posixpath.relpath(f, base))] + list(fl)
        def sub(cvd, envd, base=base, here=here, args=args, gs=gs, fs=fs, lab=whence[0]):
            hold = [y for f in fs for y in ("-o", posixpath.relpath(f, base))] + [y for g in mine for y in ("-o", g)]
            cvl, whence[0] = tuple(cvd.values()), lab
            db = database(args, here, base, hold, envd, cvl)
            if db is None:
                return
            goals_of(db, via, gs)
            dg, builds = re.search(r"(?m)^\.DEFAULT_GOAL :?= ?(\S.*)$", db), builder(db)
            if not any(builds(g) for g in gs or [dg.group(1).strip() if dg else dummy]):
                return
            parent[0] = {"cwd": here, "rel": base, "args": tuple(args), "env": envd, "cvars": cvd, "hold": tuple(hold), "files": fs}
            legacy_env[0] = legacy_env[0] or envd.get("DOCKER_BUILDKIT", "") not in truthy
            def ask(trace):
                try:
                    return run(["-n", "-k", "-B", *(["--trace"] if trace else []), "--no-print-directory", *hold, *args, *gs], here, base, envd, cvl)
                except (OSError, subprocess.TimeoutExpired):
                    return None
            dry(ask(True), base, oneshell(db), lab, False, gs, (db, here, list(gs) or ([dg.group(1).strip()] if dg else [])), lambda: ask(False))
        cvd, envd = dict(cv), dict(ev)
        if not unk:
            sub(cvd, envd)
            continue
        # a value the shell fills in: asked as a stand-in and with the variable not given at all, and
        # both read; unread where the stand-in reaches a build's context, Dockerfile or a sub-make
        a = asked(lambda: sub({n: (n + "=" + sentinel if n in unk else c) for n, c in cvd.items()}, {k: sentinel if k in unk else v for k, v in envd.items()}))
        b = asked(lambda: sub({n: c for n, c in cvd.items() if n not in unk}, {k: v for k, v in envd.items() if k not in unk}))
        if any(sentinel in "\t".join(x) for x in a[0]) or any(sentinel in str(s[:3]) for s in a[1]):
            unread("")
            continue
        found.update(a[0] | b[0])
        submakes.extend(a[1] + b[1])
    # each Dockerfile the image block declares, as the file it is (`D`), so a recipe's build of it
    # under another spelling is known for a build of it
    declared = os.path.join(d, b"builds")
    with open(declared if os.path.isfile(declared) else os.devnull, "rb") as h:
        for x in h.read().split(b"\n"):
            x = os.fsdecode(x).split("\t")
            if len(x) > 1 and x[1] and not bad(x[1]):
                found.add(("D", real(rel_of(x[1], "."))))
    for f in sorted(found):
        sys.stdout.write("\t".join(f) + "\n")
endef
unexport gitleaks_asker_py

##@ Release

# brother_ql is a LIBRARY, so it releases the library way (luxarch --doc
# FLEET-RELEASE-PROCESS's carve-out, --doc FLEET-BUILD-DEPLOY-STANDARD "Version scheme"):
# SemVer in the VERSION file, a root CHANGELOG.md holding the content, an annotated
# v$(VERSION) tag, and a GitHub Release carrying that version's notes. A release is a TAG
# PLUS A RELEASE OBJECT — a bare tag leaves /releases empty and the notes unused. The
# ordered ritual (including the LuxPM mirror) is .claude/skills/release/SKILL.md.
RELEASE_VERSION := $(shell git show HEAD:VERSION 2>/dev/null)
RELEASE_HEAD := $(shell git rev-parse HEAD 2>/dev/null)
RELEASE_REPO := luxardolabs/brother_ql
# Every signal that would end a recipe shell without its EXIT trap, since a clone holds the registry host.
override RELEASE_SIGNALS = INT TERM HUP QUIT USR1 USR2 ALRM PIPE XCPU VTALRM
# Every line that talks to GitHub or makes the tag runs with only the environment this script names.
override RELEASE_RUN = /bin/sh scripts/release-run.sh
# git, reaching GitHub: an empty value clears every helper config set, so only gh's token is offered.
override RELEASE_GIT = $(RELEASE_RUN) git --no-pager -c credential.helper= -c 'credential.helper=!gh auth git-credential'
# gh, asked at the start, again before the tag, and by the upload itself: scripts/release-gh.sh holds the
# checks, so the command printed for a person to finish by hand makes them too.
override RELEASE_GH = /bin/sh scripts/release-gh.sh
# The artifacts' checksums, recorded at the build. Before the tag the artifacts are copied to a private
# directory and the copy is checked, so the upload is what was built though dist/ stays writable. The sums
# are kept in git's directory, which no build writes, and replaced rather than rewritten, since a release
# run as another user leaves the file its own.
override RELEASE_SUMS = "$$(git rev-parse --path-format=absolute --git-path release-dist.sha256)"

# Builds the sdist and wheel of the tree mounted from $(1), a quoted path, with the frontend and
# backend the commit pins (requirements/build.txt, hash-checked) and no isolated build environment,
# so nothing that builds an artifact is chosen from the network at build time.
override BUILD_ARTIFACTS = docker run --rm --user $(REPO_UID):$(REPO_GID) -e HOME=/tmp -v $(1):/repo -w /repo $(TAIL_IMAGE) sh -c '$(PIN_BUILD_TOOLS) && python -m build --no-isolation --outdir dist'
override PIN_BUILD_TOOLS = pip install -q --root-user-action=ignore --no-deps --require-hashes -r requirements/build.txt >/dev/null

# One shell per step, and `$(MAKE)` on lines of its own: make EXECUTES any line that
# mentions $(MAKE) even under `make -n`, so a single-line recipe would really tag, push and
# publish on a dry run. Under `make -n` the gate exits 1 with no verdict, which ends the dry run
# there, so it prints neither the tag nor the publish.
# It takes no arguments, and a check reading make's own variables cannot hold that, because makefile
# text from `--eval` rewrites them. So the first line asks scripts/release-preflight.sh, which reads how
# make was really started. It is written out here, not in a variable, and an expansion error stops make
# under `.IGNORE`, where a failing shell line would not. A first argument of exactly `-n` is how the
# guards read this recipe, from a mirror that need not hold the script, so it passes there; a later word
# that undoes the dry run meets the preflight on the last line, which refuses it before the tag. The
# commit judged is the commit shipped: the gate runs in a fresh clone of it (scripts/release-clone.sh)
# and the artifacts are built from a raw export of it, so no filter or ignored file can reach either,
# and the last line asks the preflight again before it tags and pushes that commit by name. A dry run
# prints the gate where it stands, because a mirror need not hold the script or a repository to clone.
# A red gate ships only as FLEET-RELEASE-PROCESS 0 allows: when only the guard legs (lint, mypy, arch,
# audit) failed, each with a verdict, the clone's `make release-reds` names each red, and scripts/release-known-reds.py requires
# every one recorded under `### Known reds` in this version's CHANGELOG.md entry with its issue and
# reason, and no record of a red that is not red. A failing test, secret scan or build-pins, or a gate
# stopped by a stale pin or a hollow scan, stops the release whatever is recorded. On every gate,
# green or red, a red a guard defers to green (a deferred or XFAIL rule, an ignore row) stops it.
# The sub-make stays on a line of its own, whose words the guards read as make's arguments. The tag is
# never signed, because a signature carries the signer's address past the tagger check. From the
# tag on, an interrupt keeps the notes and says how to finish.
release: ## Tag, push, build and publish the GitHub Release for the VERSION file's version
	+@$(if $(filter-out /bin/sh -c,$(SHELL) $(.SHELLFLAGS)),$(error REFUSING: SHELL or .SHELLFLAGS was changed, so make $@ cannot read how it was started))$(if $(filter ok,$(shell /usr/bin/env -i HOME="$$HOME" XDG_CONFIG_HOME="$$XDG_CONFIG_HOME" PATH=/usr/bin:/bin LC_ALL=C /bin/sh -c 'if [ "$$(tr "\n\0" "\001\n" <"$$1/cmdline" | sed -n 2p)" = -n ]; then echo ok; else /bin/sh scripts/release-preflight.sh "$$1"; fi' preflight /proc/$$PPID)),,$(error REFUSING: make $@ stopped: scripts/release-preflight.sh did not answer ok, and any reason it gave is above))true
	@set -e; \
	command -v gh >/dev/null || { echo "release: gh is not installed, and the Release is the last step"; exit 1; }; \
	$(RELEASE_GH) ready; \
	$(RELEASE_GIT) fetch -q origin; \
	if git rev-parse -q --verify refs/remotes/origin/main >/dev/null; then \
	  git merge-base --is-ancestor origin/main HEAD || { echo "release: origin/main has commits this checkout does not: pull first"; exit 1; }; \
	fi; \
	[ -z "$$($(RELEASE_GIT) ls-remote --tags origin refs/tags/v$(RELEASE_VERSION))" ] || { echo "release: tag v$(RELEASE_VERSION) already exists on origin"; exit 1; }
	@case '$(filter-out -%,$(firstword $(MAKEFLAGS)))' in *n*) exec $(MAKE) --no-print-directory check;; esac; \
	set -e; D=$$(mktemp -d); L=$$(mktemp); R=$$(mktemp); trap 'rm -rf "$$D" "$$L" "$$R"' EXIT; trap 'rm -rf "$$D" "$$L" "$$R"; exit 130' $(RELEASE_SIGNALS); \
	/usr/bin/env -i HOME="$$HOME" XDG_CONFIG_HOME="$$XDG_CONFIG_HOME" PATH=/usr/bin:/bin LC_ALL=C /bin/sh scripts/release-clone.sh $(RELEASE_HEAD) "$$D"; \
	cd "$$D"; \
	{ rc=0; LC_ALL=C LANGUAGE= $(MAKE) --no-print-directory check || rc=$$?; echo $$rc > "$$R"; } 2>&1 | tee "$$L"; \
	legs=; \
	if [ "$$(cat "$$R")" != 0 ]; then \
	  legs=$$(LC_ALL=C sed -n 's/^✗ make check FAILED:\(.*\) (every leg ran.*/\1/p' "$$L"); \
	  [ -n "$$legs" ] || { echo "release: make check stopped before its legs ran (a stale guard pin or a hollow scan), and no Known red approves that"; exit 1; }; \
	fi; \
	$(MAKE) --no-print-directory release-reds; \
	docker run --rm -i -v "$$D":/repo:ro -w /repo -e PYTHONDONTWRITEBYTECODE=1 $(TAIL_IMAGE) python3 -I scripts/release-known-reds.py $(RELEASE_VERSION) $$legs < "$$L"
	@set -e; D=$$(mktemp -d); trap 'rm -rf "$$D"' EXIT; trap 'rm -rf "$$D"; exit 130' $(RELEASE_SIGNALS); \
	/usr/bin/env -i HOME="$$HOME" XDG_CONFIG_HOME="$$XDG_CONFIG_HOME" PATH=/usr/bin:/bin LC_ALL=C /bin/sh scripts/release-export.sh $(RELEASE_HEAD) "$$D"; \
	$(call BUILD_ARTIFACTS,"$$D"); \
	rm -rf dist; mv "$$D/dist" dist; \
	[ "$$(ls dist | wc -l)" = 2 ] && [ -f dist/brother_ql-$(RELEASE_VERSION).tar.gz ] && ls dist/brother_ql-$(RELEASE_VERSION)-*.whl >/dev/null || { echo "release: dist/ is not the sdist and wheel of $(RELEASE_VERSION):"; ls dist; exit 1; }; \
	( S=$(RELEASE_SUMS); rm -f "$$S"; cd dist && sha256sum brother_ql-$(RELEASE_VERSION)* >"$$S" )
	@set -e; N=$$(mktemp); U=$$(mktemp -d); trap 'rm -rf "$$N" "$$U"' EXIT; trap 'rm -rf "$$N" "$$U"; exit 130' $(RELEASE_SIGNALS); \
	[ "$$(git rev-parse HEAD)" = "$(RELEASE_HEAD)" ] || { echo "release: HEAD moved during the gate, so that commit was not judged: run it again"; exit 1; }; \
	[ "$$(/usr/bin/env -i HOME="$$HOME" XDG_CONFIG_HOME="$$XDG_CONFIG_HOME" PATH=/usr/bin:/bin LC_ALL=C /bin/sh scripts/release-preflight.sh /proc/$$PPID)" = ok ] || { echo "release: the tree or its settings changed during the gate: run it again"; exit 1; }; \
	$(RELEASE_GH) ready; \
	cp dist/brother_ql-$(RELEASE_VERSION)* "$$U"/; \
	[ "$$(ls "$$U" | wc -l)" = 2 ] && ( S=$(RELEASE_SUMS); cd "$$U" && sha256sum --check --quiet --strict "$$S" >/dev/null 2>&1 ) || { echo "release: dist/ changed after the build, so it is not what was built from the judged commit: run it again"; exit 1; }; \
	git show $(RELEASE_HEAD):CHANGELOG.md | awk -v h='## $(RELEASE_VERSION) ' 'index($$0, h) == 1 { f = 1; next } /^## / { f = 0 } f' > "$$N"; \
	FINISH="$(RELEASE_GH) publish $(RELEASE_REPO) $(RELEASE_VERSION) '$$N' '$$U'"; \
	trap - EXIT; trap 'echo "release: interrupted after tagging. Check with: $(RELEASE_RUN) git ls-remote --tags origin. If v$(RELEASE_VERSION) arrived, finish with: $$FINISH. If not: git tag -d v$(RELEASE_VERSION); rm -rf \"$$N\" \"$$U\""; exit 130' $(RELEASE_SIGNALS); \
	$(RELEASE_RUN) git tag --no-sign --cleanup=verbatim -a v$(RELEASE_VERSION) -m "v$(RELEASE_VERSION)" $(RELEASE_HEAD) || { rm -rf "$$N" "$$U"; exit 1; }; \
	[ "$$(git rev-parse 'refs/tags/v$(RELEASE_VERSION)^{commit}')" = "$(RELEASE_HEAD)" ] || { echo "release: the tag v$(RELEASE_VERSION) does not name the judged commit, and nothing was pushed. Compare them, then: git tag -d v$(RELEASE_VERSION)"; rm -rf "$$N" "$$U"; exit 1; }; \
	$(RELEASE_GIT) -c push.followTags=false push --atomic origin $(RELEASE_HEAD):refs/heads/main refs/tags/v$(RELEASE_VERSION) || { \
	  if ! R=$$($(RELEASE_GIT) ls-remote --tags origin refs/tags/v$(RELEASE_VERSION) 'refs/tags/v$(RELEASE_VERSION)^{}'); then echo "release: the push failed and origin cannot be read, so whether v$(RELEASE_VERSION) arrived is unknown. The local tag is kept. Check with: $(RELEASE_RUN) git ls-remote --tags origin. If it arrived, finish with: $$FINISH. If not: git tag -d v$(RELEASE_VERSION); rm -rf \"$$N\" \"$$U\""; exit 1; fi; \
	  if [ -z "$$R" ]; then git tag -d v$(RELEASE_VERSION); rm -rf "$$N" "$$U"; echo "release: the push failed and v$(RELEASE_VERSION) is not on origin, so nothing was published and the local tag was removed"; exit 1; fi; \
	  P=$$(printf '%s\n' "$$R" | tail -n 1 | cut -f1); \
	  if [ "$$P" = "$(RELEASE_HEAD)" ]; then echo "release: the push reported a failure, but v$(RELEASE_VERSION) is on origin at the judged commit, and this run made no Release. Unless someone else has, finish with: $$FINISH"; else rm -rf "$$N" "$$U"; echo "release: v$(RELEASE_VERSION) on origin names $$P, not the judged $(RELEASE_HEAD), so someone else tagged it. Nothing of this run was published on that tag. The local tag is kept: compare them, then: git tag -d v$(RELEASE_VERSION)"; fi; \
	  exit 1; }; \
	$(RELEASE_GH) publish $(RELEASE_REPO) $(RELEASE_VERSION) "$$N" "$$U" || { echo "release: v$(RELEASE_VERSION) is pushed but has no Release. Finish with: $$FINISH"; exit 1; }; \
	rm -rf "$$N" "$$U"; \
	echo "released v$(RELEASE_VERSION) — now mirror it to LuxPM (see .claude/skills/release/SKILL.md)"

##@ Build

build: ## Build the sdist + wheel in Docker (hatchling; version from VERSION)
	$(call BUILD_ARTIFACTS,$(CHECKOUT))

# A leg of `make check`. It asks this make itself (`make -qp`, which runs none of the Makefile's
# recipes) what builds and tests the artifacts, and fails unless it is the pinned build;
# scripts/check-build-pins.sh says what it checks. Changing the build or test recipe on purpose
# means updating scripts/build-pins/ with it.
build-pins: ## Check, from make's own database, that the artifacts are built and tested as pinned
	@BUILD_PINS_MAKE='$(subst ','\'',$(MAKE_COMMAND))' /bin/sh scripts/check-build-pins.sh

# Recompiles the pinned build tools from requirements/build.in, with hashes. Rerun to take a newer
# build or hatchling, then run `make test` and `make build` on the result before committing it.
build-lock: ## Recompile requirements/build.txt (build + hatchling, hash-pinned) from requirements/build.in
	docker run --rm --user $(REPO_UID):$(REPO_GID) -e HOME=/tmp -v $(CHECKOUT):/repo -w /repo $(TAIL_IMAGE) \
	  sh -c 'pip install -q --user --root-user-action=ignore uv >/dev/null \
	         && python -m uv pip compile --upgrade --generate-hashes requirements/build.in -o requirements/build.txt'

##@ Meta

# FLEET-STATUS: the fleet reads these committed files instead of re-running every guard.
# The guards stay read-only on /repo, so this RECIPE stamps the commit + time and writes.
# `|| true` because --json exits non-zero on a red repo (the verdict is IN the JSON);
# `set -e` so a failed stamp (empty/invalid --json) aborts instead of claiming "wrote".
STAMP = python3 -c 'import json,sys,os; d=json.load(open(sys.argv[1])); d["commit"]=os.environ["SHA"]; d["generated_at"]=os.environ["TS"]; json.dump(d,open(sys.argv[2],"w"),indent=2)'

status: ## Regenerate committed guard-status files (.lux*-status.json) — commit them
	@$(REFUSE_OTHER_TREE)$(SKIP_NO_REGISTRY); \
	set -e; C=$$(mktemp); trap 'rm -f "$$C"' EXIT; trap 'exit 130' INT TERM HUP; \
	export SHA=$$(git rev-parse HEAD) TS=$$(date -u +%FT%TZ); \
	$(GUARD_RUN) $(LUXLINT_IMAGE)  --json > "$$C" || true; $(STAMP) "$$C" .luxlint-status.json; \
	$(GUARD_RUN) -e LUXARCH_STATUS_WRITE=1 $(LUXARCH_IMAGE) --json > "$$C" || true; $(STAMP) "$$C" .luxarch-status.json; \
	$(GUARD_RUN) $(LUXAUDIT_IMAGE) --json > "$$C" || true; $(STAMP) "$$C" .luxaudit-status.json; \
	echo "wrote .lux*-status.json at $$SHA — commit them"

# The reds `make release` judges in its clone of a red gate: each guard's --json run the way the
# gate's legs run it (luxarch not in status-write mode, which makes repo.guard_status_current INERT),
# into .lux*-reds.json. A guard that reaches no verdict (exit above 1, or no JSON) stops it.
release-reds:
	@$(REFUSE_OTHER_TREE)$(SKIP_NO_REGISTRY); \
	set -e; trap 'exit 130' INT TERM HUP; \
	judged() { [ $$rc -le 1 ] && [ -s ".$$1-reds.json" ] || { echo "release: $$1 --json reached no verdict (exit $$rc)"; exit 1; }; }; \
	rc=0; $(GUARD_RUN) $(LUXLINT_IMAGE) --json > .luxlint-reds.json || rc=$$?; judged luxlint; \
	rc=0; $(GUARD_RUN) $(LUXARCH_IMAGE) --json > .luxarch-reds.json || rc=$$?; judged luxarch; \
	rc=0; $(GUARD_RUN) $(LUXAUDIT_IMAGE) --json > .luxaudit-reds.json || rc=$$?; judged luxaudit

# luxarch:guard-version-check asset v2 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit guard-version-check`.
# FATAL currency check, the first step of `make check`: fails when any guard pin is behind the
# guard's published latest, so no agent works off a stale guard. `make guard-upgrade` clears it.
# Every guard it runs goes through the guard-run block's `$(GUARD_RUN)` (`luxarch --emit guard-run`,
# pasted above it), so each run is capped and labelled.
# Latest is the registry's `:latest`, pulled first (a cached `:latest` may be behind, so a failed
# pull fails the check), or with REGISTRY empty (guards loaded from the release tarball) the highest
# released `<guard>:X.Y.Z` on this machine. A guard whose latest cannot be read fails the check, as
# does a missing pin. The pin and latest are compared as versions (0.10.0 is above 0.9.0), never
# only for a difference: a pin newer than the latest this machine can see, or one that is not a
# released X.Y.Z (a pre-release, a moving tag), fails the check as currency NOT established, never
# as a pin to move back. A guard's own repo builds that guard from its source and holds no pin for
# it: where a VERSION file sits beside a pyproject.toml whose [project] name is a guard's and that
# guard has no pin, it is skipped with one line saying so.
# In the land queue's own worktree the queue keeps a record of the run (`luxarch-land-guards`, in that
# worktree's git directory): the first check of a run writes each latest it reads there, and every later
# one, the gate's included, compares with that, so a guard published while the run goes on fails the
# next run, never this one after an hour of work. A pin above the recorded latest (the base took a
# newer bump while the run went on) is compared with the published one, read again. The record opens
# with the queue's process id, and counts only in that worktree and while that process runs.
guard-version-check:  ## FATAL: fail if any guard pin is behind the published latest
	@rc=0; self=; run=$$(git rev-parse --absolute-git-dir 2>/dev/null)/luxarch-land-guards; case "$$run" in */worktrees/land-queue/*|*/worktrees/land-queue[0-9]/*) ;; *) run=;; esac; \
	if [ -n "$$run" ]; then qpid=$$(sed -n '1s/^queue \([0-9][0-9]*\)$$/\1/p' "$$run" 2>/dev/null); if [ -z "$$qpid" ] || ! kill -0 "$$qpid" 2>/dev/null; then run=; fi; fi; \
	if [ -f VERSION ] && [ -f pyproject.toml ]; then self=$$(sed -n -E '/^\[project\][[:space:]]*$$/,/^\[/s/^name[[:space:]]*=[[:space:]]*"([^"]*)".*/\1/p' pyproject.toml); fi; \
	for g in luxarch luxlint luxaudit; do \
	  pin=$$(case $$g in luxarch) echo $(LUXARCH_VERSION);; luxlint) echo $(LUXLINT_VERSION);; luxaudit) echo $(LUXAUDIT_VERSION);; esac); \
	  if [ -z "$$pin" ] && [ -n "$$self" ] && [ "$$g" = "$$self" ]; then echo "$$g: this repo builds $$g from its own source (VERSION, pyproject.toml [project] name), so it holds no pin for it — skipped"; continue; fi; \
	  if [ -z "$$pin" ]; then printf '✗ %s: no pin in this makefile, so currency is NOT established\n' "$$g"; rc=1; continue; fi; \
	  ref="$(REGISTRY)/luxardolabs/$$g"; latest=; [ -z "$$run" ] || latest=$$(awk -v r="$$ref" '$$1 == r { v = $$2 } END { print v }' "$$run"); \
	  if [ -n "$$latest" ] && [ "$$latest" != "$$pin" ] && [ "$$(printf '%s\n%s\n' "$$pin" "$$latest" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)" = "$$pin" ]; then latest=; fi; kept=$$latest; \
	  if [ -n "$$latest" ]; then printf '%s: compared with %s, its latest when this land queue run started\n' "$$g" "$$latest"; \
	  elif [ -n "$(REGISTRY)" ]; then \
	    if docker pull -q $(REGISTRY)/luxardolabs/$$g:latest >/dev/null 2>&1; then latest=$$($(GUARD_RUN) $(REGISTRY)/luxardolabs/$$g:latest --version 2>/dev/null | awk '{print $$2}' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$$'); \
	    else printf '✗ %s: could not pull its latest, and a copy cached here may be behind, so currency is NOT established\n' "$$g"; rc=1; continue; fi; \
	  else \
	    latest=$$(docker images --format '{{.Tag}}' $$g 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$$' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1); \
	  fi; \
	  if [ -n "$$run" ] && [ -n "$$latest" ] && [ -z "$$kept" ]; then printf '%s %s\n' "$$ref" "$$latest" >> "$$run"; fi; \
	  if [ -z "$$latest" ]; then \
	    printf '✗ %s: could not read its latest, so currency is NOT established\n' "$$g"; rc=1; \
	  elif [ "$$latest" = "$$pin" ]; then :; \
	  elif ! printf '%s\n' "$$pin" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$'; then \
	    printf '✗ %s pinned %s, which is not a released X.Y.Z, so it cannot be compared with latest %s: currency is NOT established\n' "$$g" "$$pin" "$$latest"; rc=1; \
	  elif [ "$$(printf '%s\n%s\n' "$$pin" "$$latest" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)" != "$$latest" ]; then \
	    printf '✗ %s pinned %s, newer than the latest this machine can see (%s), so currency is NOT established. Keep the pin: load the newer release here (the guards bundle, or the registry), then re-run\n' "$$g" "$$pin" "$$latest"; rc=1; \
	  else \
	    printf '✗ %s pinned %s, latest %s — behind. Preview: --new-rules --since %s; then make guard-upgrade\n' "$$g" "$$pin" "$$latest" "$$pin"; rc=1; \
	  fi; done; exit $$rc

# luxarch:guard-upgrade asset v9 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit guard-upgrade`.
# Bumps each guard pin to its latest release and prints the rules the new luxarch adds (`--new-rules`).
# Every guard it runs goes through the guard-run block's `$(GUARD_RUN)` (`luxarch --emit guard-run`,
# pasted above it), so each run is capped and labelled, and the preview mounts `$(CURDIR)`, this
# makefile's directory, whatever directory `make -C` ran from.
# Latest is the registry's `:latest`, or with REGISTRY empty (guards loaded from the release tarball)
# the highest released `<guard>:X.Y.Z` on this machine, never `:local`. The pin is rewritten with `sed`
# into a temporary file beside the Makefile (its mode copied first), renamed over it (`mv`, one atomic
# step: a failed write leaves the Makefile as it was), then read back: the same on macOS and Linux.
# A guard whose latest cannot be read, or whose `:latest` could not be pulled (a copy cached here may
# be behind), is named and fails the run: "all pins already at latest" is printed only when every
# guard was read. A pin only ever moves up. The pin and latest are compared as versions (0.10.0 is
# above 0.9.0); a pin newer than the latest this machine can see, or one that is not a released
# X.Y.Z (a pre-release, a moving tag), is left as it is, named, and fails the run. A guard's own
# repo builds that guard from its source and holds no pin for it: where a VERSION file sits beside a
# pyproject.toml whose [project] name is a guard's and that guard has no pin, it is skipped with one
# line saying so; a pin it does hold is bumped as anywhere. Anywhere else a missing pin fails the
# run.
guard-upgrade:  ## Bump every guard pin to the published latest (prints what newly bites)
	@unread=; checked=; bumped=; self=; \
	if [ -f VERSION ] && [ -f pyproject.toml ]; then self=$$(sed -n -E '/^\[project\][[:space:]]*$$/,/^\[/s/^name[[:space:]]*=[[:space:]]*"([^"]*)".*/\1/p' pyproject.toml); fi; \
	for g in luxarch luxlint luxaudit; do \
	  var=$$(echo $$g | tr a-z A-Z)_VERSION; \
	  old=$$(sed -n -E "s/^$$var[[:space:]]*:=[[:space:]]*([^[:space:]#]*).*/\\1/p" Makefile); \
	  if [ -z "$$old" ] && [ -n "$$self" ] && [ "$$g" = "$$self" ]; then echo "$$g: this repo builds $$g from its own source (VERSION, pyproject.toml [project] name), so it holds no pin for it — skipped"; continue; fi; \
	  if [ -n "$(REGISTRY)" ]; then \
	    img=$(REGISTRY)/luxardolabs/$$g; src="$$img:latest"; \
	    if docker pull -q $$img:latest >/dev/null 2>&1; then latest=$$($(GUARD_RUN) $$img:latest --version 2>/dev/null | awk '{print $$2}' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$$'); \
	    else latest=; src="$$img:latest (the pull failed, and a copy cached here may be behind)"; fi; \
	  else \
	    img=$$g; src="a released $$g:X.Y.Z image on this machine (REGISTRY is empty)"; \
	    latest=$$(docker images --format '{{.Tag}}' $$g 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$$' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1); \
	  fi; \
	  if [ -z "$$old" ]; then echo "!! no $$var pin found in Makefile — NOT bumped"; unread="$$unread $$g"; continue; fi; \
	  if [ -z "$$latest" ]; then echo "!! could not read $$src — $$var left at $$old"; unread="$$unread $$g"; continue; fi; \
	  checked=1; \
	  if [ "$$old" = "$$latest" ]; then continue; fi; \
	  if ! printf '%s\n' "$$old" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$'; then echo "!! $$var is $$old, not a released X.Y.Z, so it cannot be compared with latest $$latest — left as it is"; unread="$$unread $$g"; continue; fi; \
	  if [ "$$(printf '%s\n%s\n' "$$old" "$$latest" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)" != "$$latest" ]; then echo "!! $$var is $$old, newer than $$latest, the latest from $$src — left at $$old"; unread="$$unread $$g"; continue; fi; \
	  tmp=$$(mktemp ./.guard-upgrade.XXXXXX) && cp -p Makefile "$$tmp" && sed -E "s|^($$var[[:space:]]*:=[[:space:]]*).*|\\1$$latest|" Makefile > "$$tmp" && mv -f "$$tmp" Makefile; rc=$$?; \
	  if [ "$$rc" != 0 ]; then rm -f "$$tmp"; echo "!! could not rewrite Makefile (it is unchanged) — $$var NOT bumped"; exit 1; fi; \
	  new=$$(sed -n -E "s/^$$var[[:space:]]*:=[[:space:]]*([^[:space:]#]*).*/\\1/p" Makefile); \
	  if [ "$$new" != "$$latest" ]; then echo "!! $$var did NOT change (still $$new)"; exit 1; fi; \
	  echo "$$var $$old -> $$latest"; bumped=1; \
	  [ "$$g" = luxarch ] && $(GUARD_RUN) $$img:$$latest --new-rules --since $$old || true; \
	done; \
	if [ -n "$$bumped" ]; then echo "pins bumped — re-run make check"; fi; \
	if [ -z "$$checked" ]; then echo "!! could not read any guard's latest (the registry, or with REGISTRY empty this machine's released images) — NO pin was checked; currency NOT established"; exit 1; fi; \
	if [ -n "$$unread" ]; then echo "!! NOT checked:$$unread (no pin, its latest could not be read, or the pin is not one latest can replace) — currency NOT established"; exit 1; fi; \
	if [ -z "$$bumped" ]; then echo "all pins already at latest"; fi

help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"; printf "\nbrother_ql — make targets\n"} \
	  /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) } \
	  /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo

.PHONY: onboard-check onboard-guards honest lint mypy arch audit audit-lock format test release release-reds build build-lock build-pins status guard-version-check guard-upgrade help
