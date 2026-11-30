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
LUXARCH_VERSION  := 0.378.0
LUXLINT_VERSION  := 0.84.0
LUXAUDIT_VERSION := 0.22.1

LUXARCH_IMAGE  ?= $(LUX_REGISTRY)/luxardolabs/luxarch:$(LUXARCH_VERSION)
LUXLINT_IMAGE  ?= $(LUX_REGISTRY)/luxardolabs/luxlint:$(LUXLINT_VERSION)
LUXAUDIT_IMAGE ?= $(LUX_REGISTRY)/luxardolabs/luxaudit:$(LUXAUDIT_VERSION)

# The names the verbatim luxarch assets (gitleaks, guard-upgrade) reference.
REGISTRY = $(LUX_REGISTRY)
LUXLINT  = $(LUXLINT_IMAGE)

# luxarch:guard-run asset v16 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit guard-run`.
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
# exported (but GUARD_SLOT_SH, the slot code each recipe's shell reads), so neither `make -e` nor a parent's bare `export` can hand a sub-make other values.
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
# The slot code reaches the recipe's shell in GUARD_SLOT_SH, never in the recipe's text: a recipe line
# without `@` prints only `eval "$GUARD_SLOT_SH"; guard_slot_run <dir> <count> <job> docker run …`, so
# a log shows a wait only when a job waits. Set with `export override`: neither the environment nor
# `make -e` replaces it, and each make hands its recipes its own.
export override GUARD_SLOT_SH = guard_slot_run() ( $(guard_slot_body) $(guard_capped) )
override GUARD_RUN = eval "$$GUARD_SLOT_SH"; gs_mem='$(subst ','\'',$(guard_cap_says))'; guard_slot_run $(guard_slot_vals) docker run --rm $(guard_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(if $(GUARD_MAIN),$(if $(call guard_same,$(CURDIR),$(GUARD_MAIN)),,-v '$(subst ','\'',$(GUARD_MAIN))':'$(subst ','\'',$(GUARD_MAIN))':ro))
#
# ── Heavy-job slots (v5): at most HEAVY_SLOTS heavy jobs run on this machine at once ─────────────────
# A full guard scan, the full gate (`make check`) and the full test suite each hold one slot for as long
# as they run, counted across every checkout, session and user on the machine; the next one waits. Ten
# parallel full scans once held 40 GiB on one host, and its timing tests failed at load 60. A slot is a
# flock(2) lock on `<HEAVY_SLOT_DIR>/slot.<n>`, held on file descriptor 9 by the job's own processes:
# GUARD_RUN runs the guard's `docker run` through a shell function (`guard_slot_run`, a subshell that
# takes the slot and execs the client with it open), and the gate's and the suite's recipe shell
# opens it, so every command they start inherits it. The kernel releases it when the last of them
# exits, on a normal exit, Ctrl-C or kill -9 alike: there is no cleanup step and nothing goes stale.
# A guard's container runs under the docker daemon, not under the client that started it, so a kill
# -9 of the client frees the lock while the capped container runs on. So GUARD_RUN labels the
# container `fleet.heavy-slot=<slot file>`, and a slot whose lock is free while a running container
# carries its label (`docker ps -q --filter label=...` lists one) counts as held: the slot stays
# taken until that container ends (v9). Where docker cannot be asked, only the lock counts.
# Under the land queue a guard container also carries `fleet.land-run=<id>` (LUXARCH_LAND_RUN,
# which the queue sets per command): killing a docker CLI leaves its container running, so the
# queue removes a command's containers when it stops that command at its time limit.
# It is taken with util-linux flock(1), or where there is none (macOS, or another flock that may
# lack its options) with python3's fcntl.flock on the same descriptor; with neither, the job is
# refused, naming both. The code is POSIX sh, so macOS's /bin/sh (bash 3.2) and BSD tools run it.
# The slot code runs in the recipe's own shell and holds under `set -e` there, as the fleet's
# recipes run: a held slot, a slot file another job made first or an ancestor that exits mid-walk
# moves the job on, never ends it.
#   - WAITING polls each second and, once it has waited a second, prints one line on stderr naming
#     the jobs that hold the slots (each holder writes `slot.<n>.who` as it takes one, a job nested
#     through an ancestor as its own lock is granted). A job never fails for want of a slot, and
#     never runs without one.
#   - TARGETED runs take none: a GUARD_RUN naming `--rule <id>` (a value holding more than blanks
#     and commas, which luxarch drops, so `--rule ' '` runs every rule), or a flag that scans nothing
#     (`--emit*`, `--doc`, `--docs`, `--playbook`, `--version`, `--list-rules`, `--changelog`,
#     `--new-rules`, `--coverage-ratchet`, `--help`), a luxarch run with `--path <file>` (a value
#     holding more than blanks), which from luxarch 0.373.0 runs only the per-file rules on the named
#     files, and `make test-fast PYTEST_ARGS=<…>`. The image is read as docker reads it: the first
#     word after `docker run` that is no option and no option's value (`-v <mount>`, `--name <x>`,
#     `-e <K=V>`). It is `luxarch:<version>` at 0.373.0 or later, or a checkout's own
#     `luxarch:local-<hash>`. Only the words after it are the guard's, so `--path` and the modes that
#     read the whole repo (`--plan`, `--sweep`, `--ratchet`, `--json`) are read there, and an
#     `--entrypoint` anywhere makes it a full scan. Every other guard run is a full scan and takes
#     one: `--path` on an older image, under another tag, or on another guard, too.
#   - NESTED heavy jobs take no second slot: a job whose descriptor 9 is open on one of slots
#     1..HEAVY_SLOTS and holds its lock runs inside the job that took it (`check` running `test`
#     running a scan), so it starts at once, at HEAVY_SLOTS=1 too. So does a job one of whose
#     ancestor processes has descriptor 9 open on a slot while it is locked (read from /proc),
#     which finds the holder through a process that closed the descriptors it inherited (Python's
#     subprocess does by default). An ancestor's slot counts whatever this job's own HEAVY_SLOTS is
#     (every slot file in the directory, `slot.1` up to the first number with no file): a job that
#     reads a smaller count than its holder (another makefile, or the machine's size read when docker
#     could not answer) still runs inside the holder's slot, where waiting for a slot of its own
#     would hold one slot while waiting for another. Where neither the descriptor nor /proc leads
#     back (macOS has no /proc; a job reparented or started with its descriptors closed), the
#     environment does: every job that holds or runs in a slot exports FLEET_HEAVY_SLOT=<pid>:<start
#     time>:<slot file> (its shell's pid, that process's start time from `ps -o lstart=`, read in UTC
#     and the C locale so a child with another TZ or locale reads the same time, or /proc where
#     there is no ps), which sub-makes, parallel legs, background shells and Python children
#     inherit. A job trusts it only when that slot file is in its own HEAVY_SLOT_DIR, a process with
#     that pid runs and started at that time (a reused pid did not), and the slot's lock is held; a
#     stale or malformed token is ignored. That job opens the slot on
#     descriptor 9 itself and waits in the background to take the lock, so it keeps the slot
#     after its ancestor exits, for as long as it runs. The waiter holds descriptor 9 and no other:
#     it closes 0 and 3 to 8, so a lock its job holds there (a gate leg's place on 8, a recipe's
#     own `flock`) ends with the job, not with the slot the waiter waits for. A held lock is the proof on every path: no
#     descriptor or token earns a slot whose lock nobody holds.
#   - HOW MANY (v16): unset, HEAVY_SLOTS is a ceiling from the machine as docker reports it
#     (`docker info`, asked once per make): one slot per 2 CPUs, and no more than 85% of its memory
#     holds at 4096 MiB a job (what a full luxarch scan of the fleet's largest repo peaks at), at
#     least 1; 3 where docker cannot say. A 32-CPU, 57 GiB machine runs up to 12, a 32-CPU, 96 GiB
#     one up to 16, a 64-CPU, 128 GiB one up to 27. The ceiling bounds the CPUs; memory is judged per
#     job as it is admitted, below.
#   - EACH JOB'S CAP (v16): HEAVY_MEMORY, each container's hard cap, is by default the largest of
#     a third of two thirds of the machine (18.7 GiB on an 82 GiB machine), half of two thirds up to
#     9g, and two thirds up to 5461m: never less than a smaller machine gets, and a gate's two legs
#     run at half of it each, so a heavy suite keeps the memory it was measured to need. The cap is a
#     limit, not a reservation.
#   - ADMITTED BY USE (v16): below the ceiling, a job takes a free slot while no other slot is held,
#     or while the machine's available memory (`MemAvailable`, /proc/meminfo) covers its request,
#     half its HEAVY_MEMORY, plus what every running heavy job has yet to use of its own request
#     (each records its request and cap in `slot.<n>.rq` as it takes the slot; every slot file is
#     read, however high)
#     (the request less the memory its containers use now, their own and not the page cache
#     MemAvailable already counts as free: `anon` in each cgroup's memory.stat, found by the
#     `fleet.heavy-slot` label; all of it where that cannot be read). So the memory the running jobs
#     really use decides how many more start, and a job that has not grown yet still holds its
#     request. Where free memory cannot be read (no /proc, as on macOS; DOCKER_HOST naming another
#     machine's daemon; or a /proc whose total is not the memory docker reports, a docker context
#     or a VM) a job is admitted only while its cap and every running job's fit in 85% of the
#     memory docker has. Admission runs under one lock in HEAVY_SLOT_DIR (`.admit`), so jobs
#     starting together are counted one by one; a job takes the highest free slot, leaving the low
#     ones, which blocks that count fewer slots also use. A job that waits says why, naming only the
#     jobs that hold a slot: every slot in use, or the memory and what it needs.
#     Set HEAVY_SLOTS or HEAVY_MEMORY in Makefile.local to size a machine by hand; a HEAVY_MEMORY past
#     85% of the memory says so once on stderr.
#     HEAVY_MEMORY is read as docker reads a size (24g, 24GB, 24GiB and 24576MB are one size); a
#     value docker would not read is refused.
#   - A GATE'S LEGS SHARE ITS SLOT (v14): the check gate holds one slot and runs its legs at once,
#     so its legs split that slot's HEAVY_MEMORY. Each container a leg runs is capped at
#     HEAVY_LEG_MEMORY (half the slot's HEAVY_MEMORY, in whole MiB, unless Makefile.local sets it;
#     never more than the slot's HEAVY_MEMORY), and the gate runs at once only as many legs as fit
#     (HEAVY_MEMORY / HEAVY_LEG_MEMORY, at least 1: two by default); the next leg waits inside the gate until one ends. A leg reads its cap from
#     FLEET_HEAVY_LEG (MiB), which the gate exports after its fatal steps, which run alone at the
#     whole HEAVY_MEMORY. A value that is not a whole number of MiB at most this job's own budget is
#     ignored, so the variable can only lower a cap, never raise one. A gate that is itself a leg
#     shares out that leg's cap. A job outside a gate (a plain `make test`) keeps the whole
#     HEAVY_MEMORY. HEAVY_LEG_MEMORY is machine configuration, read as HEAVY_MEMORY is.
#   - HEAVY_SLOTS and HEAVY_SLOT_DIR are machine settings: set them in Makefile.local (`HEAVY_SLOTS :=
#     2`, a whole number from 1 to 9999). From the environment, the command line or `--eval` they
#     are refused, as check refuses CHECK_LEGS: a value set in passing would let one caller choose
#     how many heavy jobs the whole machine runs. So is `-I <dir>` (outside `make -n`), from which
#     make reads a Makefile.local this checkout lacks.
#   - THE DIRECTORY is `/var/tmp/fleet-heavy-slots`, not under TMPDIR: TMPDIR is per user on macOS and
#     per session in some agent harnesses, which would give each its own slots. `/var/tmp` exists,
#     sticky and writable by every user, on Linux and macOS, and it is not where per-run scratch
#     goes (`repo.makefile_no_fixed_tmp` reds a fixed `/tmp` path: the slots are shared on purpose).
#     The directory is made 1777 (sticky and world-writable, as /tmp is) so every user can add a slot
#     file, and each slot file 644 so every user can open it read-only, which is all a lock needs: two
#     users on one machine share one cap. A slot directory or file that is a symlink, not a plain
#     file, or unreadable is refused, naming it.
# The cap counts slots 1..HEAVY_SLOTS of each caller, so a caller with a larger setting
# (or a second makefile given with `-f` that sets one) uses more slots than one with a smaller; a
# process a job starts that outlives it (a backgrounded daemon) keeps the descriptor, and so the slot,
# until it exits; a job whose environment was cleared (`env -i`) and whose descriptors were closed
# is not seen as nested where there is no /proc (macOS), and waits for a slot of its own; a job
# a gate's leg starts with its environment cleared (`env -i`) loses FLEET_HEAVY_LEG and runs at the
# whole HEAVY_MEMORY beside the gate's other legs; a
# FLEET_HEAVY_SLOT copied from a live holder (its pid, start time and slot) makes a job read as
# nested in that slot; and an ancestor shell that opens
# a held slot file on descriptor 9 by hand makes its children read as nested in that slot.
# Also as built: a `--rule` substring that matches many rules (`--rule .`) is taken as
# targeted; a job nested through an ancestor runs unlocked from the moment it finds the ancestor's
# lock until its own background request reaches the kernel, so an ancestor that exits in that window
# (milliseconds; not hit unloaded in 50 tries) lets a new job share its slot; a slot file removed
# while held (`rm`; systemd-tmpfiles skips locked files) is made anew, and its next holder runs beside
# the old one; the ancestor walk cannot read another user's /proc entries, so a job started as
# another user through a process that closed its descriptors waits for a slot of its own (at
# HEAVY_SLOTS=1, on its own ancestor); a user who creates a slot file others cannot read makes their
# jobs refuse; a `slot.<n>.who` left by another user cannot be replaced, so waiters may name an
# earlier job; and a command that unlocks its inherited descriptor 9 (`flock -u 9`) frees its job's
# slot.
# The machine's size as docker reports it (its CPUs, and its memory in MiB), asked once per make.
override guard_machine = $(eval override guard_machine := $(shell docker info --format '{{.NCPU}} {{.MemTotal}}' 2>/dev/null | awk '$$1 ~ /^[0-9]+$$/ && $$2 ~ /^[0-9]+$$/ { printf "%d %d\n", $$1, $$2 / 1048576; exit }'))$(guard_machine)
# A size in MiB (the variable named), read as docker reads a size: a number, then an optional k, m,
# g, t or p (any case), an optional `i` and an optional `b`, so 24g, 24GB, 24GiB and 24576MB are one
# size, and a bare number is bytes. HEAVY_MEMORY and HEAVY_LEG_MEMORY are read so, once per make, and
# a value docker would not read is refused, naming it: read as no size, the slot count would follow
# the machine and overcommit it.
override guard_size_mib = $(shell printf '%s\n' '$(subst ','\'',$($(1)))' | awk '{ v = tolower($$0); sub(/b$$/, "", v); sub(/i$$/, "", v); u = substr(v, length(v)); if (u ~ /^[kmgtp]$$/) v = substr(v, 1, length(v) - 1); else u = ""; sub(/ $$/, "", v); if (v !~ /^[0-9]+(\.[0-9]+)?$$/) { print "x"; exit } n = v + 0; if (u == "p") n *= 1073741824; else if (u == "t") n *= 1048576; else if (u == "g") n *= 1024; else if (u == "k") n /= 1024; else if (u == "") n /= 1048576; if (n < 1) n = 1; printf "%d\n", n; exit }')
override guard_memory_mib = $(eval override guard_memory_mib := $(call guard_size_mib,HEAVY_MEMORY))$(if $(filter-out x,$(guard_memory_mib)),,$(error REFUSING: HEAVY_MEMORY is "$(HEAVY_MEMORY)", not a size docker reads (a number with k, m, g or t, as in 24g, 24GiB or 24576m): set it in Makefile.local))$(guard_memory_mib)
override guard_leg_mib = $(eval override guard_leg_mib := $(call guard_size_mib,HEAVY_LEG_MEMORY))$(if $(filter-out x,$(guard_leg_mib)),,$(error REFUSING: HEAVY_LEG_MEMORY is "$(HEAVY_LEG_MEMORY)", not a size docker reads (a number with k, m, g or t, as in 24g, 24GiB or 24576m): set it in Makefile.local))$(guard_leg_mib)
# The cap of one leg of a gate, in MiB: FLEET_HEAVY_LEG from the environment (the gate exports it) when
# it is a whole number no larger than HEAVY_MEMORY; else empty, and the job runs at HEAVY_MEMORY.
override guard_leg_env = $(eval override guard_leg_env := $(if $(filter environment%,$(origin FLEET_HEAVY_LEG)),$(shell awk -v v='$(subst ','\'',$(FLEET_HEAVY_LEG))' -v m='$(guard_memory_mib)' 'BEGIN { if (v ~ /^[1-9][0-9]*$$/ && length(v) < 10 && v + 0 <= m + 0) print v + 0 }')))$(guard_leg_env)
# The memory every capped container of this job runs at, and how a run killed at it names it.
override guard_cap = $(if $(guard_leg_env),$(guard_leg_env)m,$(HEAVY_MEMORY))
override guard_cap_says = $(if $(guard_leg_env),HEAVY_LEG_MEMORY $(guard_leg_env)m$(guard_comma) one leg of a gate,HEAVY_MEMORY $(HEAVY_MEMORY))
override guard_comma := ,
# A gate shares out this job's budget (HEAVY_MEMORY, or its own leg cap when the gate is itself a
# leg): each leg at HEAVY_LEG_MEMORY or the whole budget, whichever is less, as many at once as fit.
override guard_leg_cap = $(shell awk -v m='$(or $(guard_leg_env),$(guard_memory_mib))' -v l='$(guard_leg_mib)' 'BEGIN { print (l + 0 < m + 0 ? l : m) + 0 }')
override guard_leg_fit = $(shell awk -v m='$(or $(guard_leg_env),$(guard_memory_mib))' -v l='$(guard_leg_mib)' 'BEGIN { k = int(m / l); print (k < 1 ? 1 : k) }')
# The memory one job is counted at when it is admitted, in MiB: half its cap, HEAVY_MEMORY (at least 1).
override guard_per_slot = $(shell awk -v m='$(guard_memory_mib)' 'BEGIN { k = int(m / 2); print (k < 1 ? 1 : k) }')
override guard_default_slots = $(eval override guard_default_slots := $(or $(shell set -- $(guard_machine); [ $$# = 2 ] || exit 0; awk -v c="$$1" -v m="$$2" 'BEGIN { n = int(c / 2); k = int(m * 0.85 / 4096); if (k < n) n = k; if (n < 1) n = 1; if (n > 9999) n = 9999; print n }'),3))$(guard_default_slots)
HEAVY_SLOTS ?= $(guard_default_slots)
HEAVY_SLOT_DIR ?= /var/tmp/fleet-heavy-slots
# ── Heavy-job caps: how much of the machine one guard or test container may take ────────────────────
# Every guard run (and the test block's suite) runs with `--memory=HEAVY_MEMORY` (swap included, so it
# cannot spill), or at HEAVY_LEG_MEMORY as one leg of a gate (v14, above). Every container a gate's
# leg starts is capped so: the emitted db-verify and gitleaks blocks pass these caps too, and a leg
# that runs two containers at once splits its cap between them (`guard_caps_at`). Without it one run that
# grows (a full scan of a large repo reached 5-7 GB) shares the Docker VM's memory with the app and
# its database, and when the VM runs out the kernel's OOM killer
# picks whichever it likes: on one Mac it took the app and Postgres. Capped, a run that hits its own
# limit is the one killed, exit 137, and it says so. Machine configuration, like HEAVY_SLOTS, set in
# Makefile.local; unset, it is the largest of a third of two thirds of the Docker VM's memory, half
# of two thirds up to 9g, and two thirds up to 5461m (`docker info`); 6g where docker cannot say. HEAVY_CPUS, when set,
# adds `--cpus`; unset there is no CPU cap (a suite that sizes its workers from the host's cores, as
# pytest-xdist's `-n auto` does, would run them all inside the quota).
# Each also runs at `--oom-score-adj=500`, so when the VM runs out anyway the kernel kills a guard
# or test container before the app and its database, which compose ranks at -500
# (`repo.compose_oom_ranked`).
# (recursive, so `docker info` runs only when a heavy-job setting is expanded, once per make)
override guard_default_memory = $(or $(shell set -- $(guard_machine); [ $$# = 2 ] || exit 0; awk -v m="$$2" 'BEGIN { t = int(m * 2 / 3); k = int(t / 3); h = int(t / 2); if (h > 9216) h = 9216; if (h > k) k = h; s = (t < 5461 ? t : 5461); if (s > k) k = s; if (k < 1024) k = 1024; print k "m" }'),6g)
HEAVY_MEMORY ?= $(guard_default_memory)
# Unset, one leg of a gate is capped at half the slot's HEAVY_MEMORY (whole MiB, at least 1), so a
# gate runs two legs at once and each leg's suite keeps room for one test that grows.
override guard_default_leg_memory = $(shell awk -v m='$(guard_memory_mib)' 'BEGIN { k = int(m / 2); if (k < 1) k = 1; print k "m" }')
HEAVY_LEG_MEMORY ?= $(guard_default_leg_memory)
HEAVY_CPUS ?=
unexport HEAVY_SLOTS HEAVY_SLOT_DIR HEAVY_MEMORY HEAVY_LEG_MEMORY HEAVY_CPUS guard_slot guard_slot_vals guard_slot_body guard_caps guard_capped guard_machine guard_memory_mib guard_per_slot guard_default_slots guard_default_memory guard_default_leg_memory guard_size_mib guard_leg_mib guard_leg_env guard_cap guard_cap_says guard_comma guard_leg_cap guard_leg_fit guard_caps_from guard_cap_mib guard_caps_at
override guard_caps_from = $(foreach v,HEAVY_MEMORY HEAVY_LEG_MEMORY HEAVY_CPUS,$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the caller chose how much of this machine one heavy job may take: set it in Makefile.local)))
override guard_caps = $(guard_caps_from)$(if $(guard_memory_mib),)--oom-score-adj=500 --memory='$(subst ','\'',$(guard_cap))' --memory-swap='$(subst ','\'',$(guard_cap))'$(if $(HEAVY_CPUS), --cpus='$(subst ','\'',$(HEAVY_CPUS))')
# A job that runs several containers at once splits its cap among them: `$(call guard_caps_at,<MiB>)`
# caps one of them at that many MiB of this job's guard_cap_mib (its leg cap in a gate, else
# HEAVY_MEMORY), and the shares it hands out add up to no more than guard_cap_mib.
override guard_cap_mib = $(or $(guard_leg_env),$(guard_memory_mib))
override guard_caps_at = $(guard_caps_from)--oom-score-adj=500 --memory=$(strip $(1))m --memory-swap=$(strip $(1))m$(if $(HEAVY_CPUS), --cpus='$(subst ','\'',$(HEAVY_CPUS))')
# the run, then its exit: 137 is a SIGKILL, which for a capped container is almost always its own limit
override guard_capped = if [ -z "$$gs_x" ] && [ "$${1:-}" = docker ] && [ "$${2:-}" = run ]; then shift 2; set -- docker run --label "fleet.heavy-slot=$$gs_f" $${LUXARCH_LAND_RUN:+--label "fleet.land-run=$$LUXARCH_LAND_RUN"} "$$@"; fi; gs_rc=0; "$$@" || gs_rc=$$?; [ "$$gs_rc" != 137 ] || echo "$$gs_job: the container was killed (exit 137): at its memory cap ($$gs_mem), or by the kernel when the machine ran out of memory (\`dmesg\` says which): at its cap, raise $${gs_mem%% *} in Makefile.local; out of memory, lower HEAVY_SLOTS so the machine has room" >&2; exit "$$gs_rc"
# make's own flags are what MAKEFLAGS holds before ` -- `: a variable's value after it can read like a flag.
override guard_space := $(subst x,,x x)
override guard_flags = $(subst :SP:, ,$(firstword $(subst :CUT:, ,$(subst $(guard_space),:SP:,$(subst $(guard_space)--$(guard_space),:CUT:,x $(MAKEFLAGS))))))
override guard_slot_vals = $(foreach v,HEAVY_SLOTS HEAVY_SLOT_DIR,$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the caller chose how many heavy jobs this machine runs at once: set it in Makefile.local)))$(if $(filter --eval=%,$(MAKEFLAGS)),$(error REFUSING: --eval adds makefile text from the command line, which could choose the heavy-job slots: put it in Makefile.local))$(if $(guard_dry),,$(if $(filter -I% --include-dir%,$(guard_flags)),$(error REFUSING: -I lets make read a Makefile.local from another directory, which could choose the heavy-job slots: run without it)))'$(subst ','\'',$(HEAVY_SLOT_DIR))' '$(subst ','\'',$(HEAVY_SLOTS))' '$(subst ','\'',make $@ in $(CURDIR))' '$(guard_memory_mib):$(subst ','\'',$(HEAVY_MEMORY))' '$(guard_per_slot)' '$(word 2,$(guard_machine))'
override guard_slot = $(if $(guard_dry),:,set -- $(guard_slot_vals); $(guard_slot_body) :)
override guard_slot_body = gs_d=$$1 gs_n=$$2 gs_job=$$3 gs_ov=$$4 gs_rq=$$5 gs_dm=$$6; shift 6; gs_cp=$${gs_ov%%:*}; \
  case "$$gs_n" in (""|0*|*[!0-9]*|?????*) echo "REFUSING: HEAVY_SLOTS is \"$$gs_n\", not a whole number from 1 to 9999: set it in Makefile.local" >&2; exit 2;; esac; \
  gs_x=; gs_p=; gs_pa=; gs_nw=; gs_la=; gs_im=; gs_rn=; gs_sk=; for gs_a in "$$@"; do case "$$gs_p" in (--rule) case "$$gs_a" in (*[![:space:],]*) gs_x=1;; esac;; (--path) [ -z "$$gs_im" ] || case "$$gs_a" in (*[![:space:]]*) gs_pa=1;; (*) gs_nw=1;; esac;; esac; \
    case "$$gs_a" in (--rule=*[![:space:],]*|--emit|--emit=?*|--emit-*|--doc|--doc=?*|--docs|--playbook|--playbook=?*|--version|--list-rules|--changelog|--new-rules|--coverage-ratchet|--help) gs_x=1;; (--entrypoint|--entrypoint=*) gs_nw=1;; esac; \
    if [ -n "$$gs_im" ]; then case "$$gs_a" in (--path=*[![:space:]]*) gs_pa=1;; (--path=*|--pl*|--sw*|--ra*|--js*) gs_nw=1;; esac; \
    elif [ -z "$$gs_rn" ]; then [ "$$gs_a" != run ] || gs_rn=1; \
    elif [ -n "$$gs_sk" ]; then gs_sk=; \
    else case "$$gs_a" in (-v|--volume|-e|--env|--env-file|--name|-h|--hostname|-w|--workdir|--network|--net|--network-alias|-u|--user|-l|--label|--label-file|--mount|--platform|-m|--memory|--memory-swap|--memory-reservation|-c|--cpu-shares|--cpus|--cpuset-cpus|--oom-score-adj|--add-host|--cap-add|--cap-drop|--device|--dns|--group-add|--ipc|--pid|--uts|--userns|--cgroupns|--security-opt|--tmpfs|--ulimit|--shm-size|--log-driver|--log-opt|-p|--publish|--expose|--runtime|--gpus|--restart|--stop-signal|--stop-timeout|--cidfile|--pull|--volumes-from|--link|--ip|--ip6|--mac-address|--health-cmd|--health-interval|--health-retries|--health-timeout|--isolation|--attach|-a) gs_sk=1;; (-*) ;; \
      (*) gs_im=1; case "$$gs_a" in (luxarch:local-?*|*/luxarch:local-?*) gs_la=1;; (luxarch:[0-9]*|*/luxarch:[0-9]*) \
      gs_mj=$$(expr "x$$gs_a" : '.*luxarch:\([0-9][0-9]*\)\.' || :); gs_mn=$$(expr "x$$gs_a" : '.*luxarch:[0-9][0-9]*\.\([0-9][0-9]*\)' || :); \
      if [ -n "$$gs_mj" ] && [ -n "$$gs_mn" ] && { [ "$$gs_mj" -gt 0 ] || [ "$$gs_mn" -ge 373 ]; }; then gs_la=1; fi;; esac;; esac; fi; gs_p=$$gs_a; done; \
  [ -z "$$gs_pa" ] || [ -n "$$gs_nw" ] || [ -z "$$gs_la" ] || gs_x=1; \
  gs_who() { gs_t=$$(mktemp "$$gs_d/.who.XXXXXX") && { printf "%s\n" "$$gs_job (shell pid $$$$, user $$(id -un 2>/dev/null))" > "$$gs_t"; chmod 644 "$$gs_t"; mv -f "$$gs_t" "$$gs_f.who" 2>/dev/null || rm -f "$$gs_t"; }; }; \
  gs_free() { case "$${DOCKER_HOST:-}" in (""|unix://*) ;; (*) return 0;; esac; \
    awk -v dm="$$gs_dm" '$$1 == "MemTotal:" { t = int($$2 / 1024) } $$1 == "MemAvailable:" { a = int($$2 / 1024); f = 1 } \
      END { if (!f || (dm + 0 > 0 && (t < dm * 0.9 || t > dm * 1.1))) print ""; else print a }' /proc/meminfo 2>/dev/null; }; \
  gs_used() { gs_u=0; for gs_c in $$(docker ps -q --no-trunc --filter "label=fleet.heavy-slot=$$1" 2>/dev/null); do case "$$gs_c" in (*[!0-9a-f]*) continue;; esac; \
      for gs_cg in "/sys/fs/cgroup/system.slice/docker-$$gs_c.scope" "/sys/fs/cgroup/docker/$$gs_c"; do if [ -r "$$gs_cg/memory.stat" ]; then gs_b=$$(awk '$$1 == "anon" { print $$2; exit }' "$$gs_cg/memory.stat" 2>/dev/null); \
        case "$$gs_b" in (""|*[!0-9]*) gs_b=0;; esac; gs_u=$$((gs_u + gs_b / 1048576)); break; fi; done; done; echo "$$gs_u"; }; \
  gs_held() { [ -f "$$gs_d/slot.$$1" ] || return 1; ( exec 9<"$$gs_d/slot.$$1"; gs_lock ) 2>/dev/null; [ $$? = 75 ]; }; \
  gs_top() { gs_tp=$$gs_n; for gs_x in "$$gs_d"/slot.*; do gs_x=$${gs_x\#\#*/slot.}; case "$$gs_x" in (""|*[!0-9]*|?????*) continue;; esac; [ "$$gs_x" -le "$$gs_tp" ] || gs_tp=$$gs_x; done; echo "$$gs_tp"; }; \
  gs_sized() { gs_hr=$$gs_rq; gs_hc=$$gs_cp; if [ -f "$$gs_d/slot.$$1.rq" ] && [ ! -L "$$gs_d/slot.$$1.rq" ]; then read -r gs_a gs_b < "$$gs_d/slot.$$1.rq" || :; \
      case "$$gs_a:$$gs_b" in (*[!0-9:]*|:*|*:) ;; (*) gs_hr=$$gs_a; gs_hc=$$gs_b;; esac; fi; }; \
  gs_room() { gs_ot=0; gs_rs=0; gs_cs=0; gs_np=; gs_j=1; gs_tp=$$(gs_top); while [ "$$gs_j" -le "$$gs_tp" ]; do if [ "$$gs_j" != "$$1" ] && gs_held "$$gs_j"; then gs_ot=$$((gs_ot + 1)); \
      gs_sized "$$gs_j"; gs_cs=$$((gs_cs + gs_hc)); gs_u=$$(gs_used "$$gs_d/slot.$$gs_j"); [ "$$gs_u" -ge "$$gs_hr" ] || gs_rs=$$((gs_rs + gs_hr - gs_u)); fi; gs_j=$$((gs_j + 1)); done; \
    [ "$$gs_ot" = 0 ] && return 0; gs_fm=$$(gs_free); gs_nd=$$(( $${gs_rq:-0} + gs_rs )); \
    case "$$gs_fm" in (""|*[!0-9]*) case "$$gs_dm:$$gs_cp" in (*[!0-9:]*|:*|*:) return 0;; esac; gs_np=1; gs_fm=$$((gs_dm * 85 / 100)); gs_nd=$$((gs_cs + gs_cp));; esac; \
    [ "$$gs_fm" -ge "$$gs_nd" ]; }; \
  gs_admit() { gs_af=$$gs_d/.admit; if [ ! -e "$$gs_af" ] && [ ! -L "$$gs_af" ]; then gs_t=$$(mktemp "$$gs_d/.slot.XXXXXX") && { chmod 644 "$$gs_t"; ln "$$gs_t" "$$gs_af" 2>/dev/null || :; rm -f "$$gs_t"; }; fi; \
    [ -f "$$gs_af" ] && [ ! -L "$$gs_af" ] && exec 8<"$$gs_af" || return 0; \
    if [ -n "$$gs_fl" ]; then flock 8; else python3 -I -c "import fcntl; fcntl.flock(8, fcntl.LOCK_EX)"; fi; }; \
  gs_busy() { command -v docker >/dev/null 2>&1 && docker ps -q --filter "label=fleet.heavy-slot=$$1" 2>/dev/null | grep -qE '^[0-9a-f]{12,64}$$'; }; \
  gs_fl=; if command -v flock >/dev/null 2>&1 && flock --version 2>/dev/null | grep -q util-linux; then gs_fl=1; fi; \
  gs_lock() { if [ -n "$$gs_fl" ]; then flock -n -E 75 9; else python3 -I -c "import fcntl,os,sys; sys.excepthook=lambda t,v,b: os._exit(75 if t is BlockingIOError else 2); fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)"; fi; }; \
  gs_start() { gs_st=$$(TZ=UTC0 LC_ALL=C ps -o lstart= -p "$$1" 2>/dev/null | tr -d ' :') || gs_st=; [ -n "$$gs_st" ] || gs_st=$$(sed -e 's/.*) //' "/proc/$$1/stat" 2>/dev/null | cut -d ' ' -f 20) || gs_st=; printf '%s\n' "$$gs_st"; }; \
  gs_have=; if [ -z "$$gs_x" ]; then gs_i=1; while [ "$$gs_i" -le "$$gs_n" ]; do gs_f=$$gs_d/slot.$$gs_i; \
      if [ /dev/fd/9 -ef "$$gs_f" ] && gs_lock; then gs_have=1; break; fi; gs_i=$$((gs_i + 1)); done; \
    gs_m=$$gs_n; while [ "$$gs_m" -lt 9999 ] && [ -e "$$gs_d/slot.$$((gs_m + 1))" ]; do gs_m=$$((gs_m + 1)); done; \
    gs_tk=$${FLEET_HEAVY_SLOT:-}; gs_tp=$${gs_tk%%:*}; gs_tr=$${gs_tk\#*:}; gs_ts=$${gs_tr%%:*}; gs_tf=$${gs_tr\#*:}; gs_tn=$${gs_tf\#"$$gs_d"/slot.}; \
    case "$$gs_tp:$$gs_tn" in (*[!0-9:]*|:*|*:) ;; (*) if [ -z "$$gs_have" ] && [ "$$gs_tf" = "$$gs_d/slot.$$gs_tn" ] && [ -n "$$gs_ts" ] && [ -f "$$gs_tf" ] \
      && [ "$$(gs_start "$$gs_tp")" = "$$gs_ts" ] && { ( exec 9<"$$gs_tf"; gs_lock ); [ $$? = 75 ]; }; then gs_have=1; gs_anc=1; gs_f=$$gs_tf; fi;; esac; \
    gs_a=$$PPID; while [ -z "$$gs_have" ] && [ "$$gs_a" -gt 1 ] 2>/dev/null && [ -d "/proc/$$gs_a/fd" ]; do gs_i=1; \
      [ -e "/proc/$$gs_a/fd/9" ] || gs_i=$$((gs_m + 1)); \
      while [ "$$gs_i" -le "$$gs_m" ]; do gs_f=$$gs_d/slot.$$gs_i; \
        if [ "/proc/$$gs_a/fd/9" -ef "$$gs_f" ] && { ( exec 9<"$$gs_f"; gs_lock ); [ $$? = 75 ]; }; then gs_have=1; gs_anc=1; break; fi; gs_i=$$((gs_i + 1)); done; \
      gs_a=$$(sed -e "s/.*) . //" -e "s/ .*//" "/proc/$$gs_a/stat" 2>/dev/null) || gs_a=; done; \
    if [ -n "$${gs_anc:-}" ]; then exec 9<"$$gs_f"; ( if [ -n "$$gs_fl" ]; then flock 9; else python3 -I -c "import fcntl; fcntl.flock(9, fcntl.LOCK_EX)"; fi && gs_who ) </dev/null >/dev/null 2>&1 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- & fi; fi; \
  if [ -z "$$gs_x$$gs_have" ]; then \
    case "$$gs_dm:$$gs_cp" in (*[!0-9:]*|:*|*:) ;; (*) \
      awk -v p="$$gs_cp" -v v="$${gs_ov\#*:}" -v m="$$gs_dm" -v j="$$gs_job" 'BEGIN { if (p > m * 0.85) printf "%s: HEAVY_MEMORY %s is %d MiB, more than 85%% of the %d MiB docker has (%d MiB): one job that grows to it takes the memory the app and its database need, and the OOM killer takes guard and test containers mid-run; lower HEAVY_MEMORY in Makefile.local\n", j, v, p, m, int(m * 0.85) }' >&2;; esac; \
    if [ -L "$$gs_d" ] || { [ ! -d "$$gs_d" ] && ! mkdir -m 1777 "$$gs_d" 2>/dev/null && [ ! -d "$$gs_d" ]; }; then \
      echo "REFUSING: the heavy-job slot directory $$gs_d (HEAVY_SLOT_DIR) is not a directory this job can use" >&2; exit 2; fi; \
    gs_w=; gs_r=75; while :; do gs_admit; gs_i=$$gs_n; \
      while [ "$$gs_i" -ge 1 ]; do gs_f=$$gs_d/slot.$$gs_i; \
        if [ ! -e "$$gs_f" ] && [ ! -L "$$gs_f" ]; then gs_t=$$(mktemp "$$gs_d/.slot.XXXXXX") && { chmod 644 "$$gs_t"; ln "$$gs_t" "$$gs_f" 2>/dev/null || :; rm -f "$$gs_t"; }; fi; \
        if [ -L "$$gs_f" ] || [ ! -f "$$gs_f" ] || [ ! -r "$$gs_f" ]; then \
          echo "REFUSING: $$gs_f is not a plain file this job can read, so the heavy-job slots cannot be counted: remove it" >&2; exit 2; fi; \
        exec 9<"$$gs_f"; gs_r=0; gs_lock || gs_r=$$?; [ "$$gs_r" != 0 ] || ! gs_busy "$$gs_f" || gs_r=75; \
        if [ "$$gs_r" = 0 ] && ! gs_room "$$gs_i"; then exec 9<&-; gs_r=75; gs_mw=1; break; fi; [ "$$gs_r" = 75 ] || break 2; gs_i=$$((gs_i - 1)); done; \
      exec 8<&-; \
      if [ -z "$$gs_w" ]; then gs_w=0; elif [ "$$gs_w" = 0 ]; then gs_w=1; gs_h=; gs_hn=0; gs_i=1; gs_tp=$$(gs_top); while [ "$$gs_i" -le "$$gs_tp" ]; do gs_held "$$gs_i" || { gs_i=$$((gs_i + 1)); continue; }; gs_hn=$$((gs_hn + 1)); gs_o=; gs_f=$$gs_d/slot.$$gs_i.who; \
          if [ -f "$$gs_f" ] && [ ! -L "$$gs_f" ]; then read -r gs_o < "$$gs_f" || :; fi; gs_h="$$gs_h$${gs_h:+; }$${gs_o:-slot $$gs_i: holder unknown}"; gs_i=$$((gs_i + 1)); done; \
        if [ -n "$${gs_mw:-}" ] && [ -n "$$gs_np" ]; then echo "$$gs_job: waiting for memory: no free-memory reading here, so the caps of this job and the $$gs_ot running ($$gs_nd MiB, each its own HEAVY_MEMORY) must fit in 85% of the $$gs_dm MiB docker has; running ($$gs_hn): $$gs_h" >&2; \
        elif [ -n "$${gs_mw:-}" ]; then echo "$$gs_job: waiting for memory: $$gs_fm MiB available, this job needs $$gs_nd MiB (its request, $$gs_rq MiB, half of HEAVY_MEMORY, and what the $$gs_ot running have yet to use of their own); running ($$gs_hn): $$gs_h" >&2; \
        else echo "$$gs_job: waiting for a heavy-job slot ($$gs_n in use in $$gs_d, held by: $$gs_h)" >&2; fi; fi; gs_mw=; \
      sleep 1; done; \
    [ "$$gs_r" = 0 ] || { echo "REFUSING: could not lock the heavy-job slot $$gs_f with flock(1) or python3 (exit $$gs_r)" >&2; exit 2; }; \
    gs_who; gs_t=$$(mktemp "$$gs_d/.rq.XXXXXX") && { printf '%s %s\n' "$$gs_rq" "$$gs_cp" > "$$gs_t"; chmod 644 "$$gs_t"; mv -f "$$gs_t" "$$gs_f.rq" 2>/dev/null || rm -f "$$gs_t"; }; exec 8<&-; fi; \
  if [ -z "$$gs_x" ]; then FLEET_HEAVY_SLOT="$$$$:$$(gs_start $$$$):$$gs_f"; export FLEET_HEAVY_SLOT; fi;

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

# luxarch:check-gate asset v9 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit check-gate`.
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
# v3: the gate holds one of the machine's heavy-job slots (the guard-run block's `guard_slot`, v4) for
# its whole run, so a full gate counts once against HEAVY_SLOTS and every scan and suite it starts runs
# inside that slot instead of waiting for a second one. v7: it takes the slot before its two fatal
# steps, so their full scans run inside it too: a gate waits for a slot once, and never holds one
# while it waits for another.
# Each leg ends with a `── make <leg>: <N>s` line, its wall time, so a slow gate says which leg holds
# the time.
# v7: the legs run at once, each in its own sub-make with its output in a file of its own, so the gate
# takes as long as its slowest leg, not the sum of them. Each leg's output is printed whole, in
# CHECK_LEGS order, as soon as it and every leg before it have finished, and the summary names every
# red leg. A leg reads no terminal (its stdin is /dev/null).
# v8: the legs share the memory of the gate's one slot (the guard-run block, v14). Each container a
# leg runs is capped at HEAVY_LEG_MEMORY (half the slot's HEAVY_MEMORY unless Makefile.local sets
# it, never more than the slot's HEAVY_MEMORY), and the gate runs at once only as many legs as fit
# in HEAVY_MEMORY (HEAVY_MEMORY / HEAVY_LEG_MEMORY, at least 1: two by default). Each running leg holds one of those places, a lock
# on a file in the gate's own run directory that the kernel frees when the leg's last process
# exits; the next leg waits for a place in CHECK_LEGS order, and once it has waited a second says so
# on stderr, naming the legs that hold the places (a leg's name goes as the leg ends, so a place a
# process the ended leg started still holds reads as that). A leg only ever waits on a sibling leg
# that runs, so no leg waits on itself or on the gate. The fatal steps run first and alone, at the whole
# HEAVY_MEMORY; the legs read their cap from FLEET_HEAVY_LEG, which the gate exports after them.
# v9: a heavy leg (CHECK_HEAVY_LEGS, `test` by default) waits for the legs already running to end,
# then runs alone, capped at the whole slot's HEAVY_MEMORY, and the legs after it start when it
# ends. A test suite sizes its workers from the cap it is given, so at half the slot it ran half the
# workers and the gate took about 60% longer. The other legs still share the slot, so the caps of
# everything a gate runs never pass HEAVY_MEMORY.
# Under `make -n` nothing runs, so no place is taken and the printed commands show HEAVY_MEMORY.
# Three gates at HEAVY_SLOTS 3 would otherwise run 18 containers, each capped at the whole HEAVY_MEMORY.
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
# repository's `core.fsmonitor=true`, as macOS setups enable it) that would hold this gate's slot and
# a leg's place for as long as the daemon lives. Each gate on a clean tree deletes the records
# there that hold no pass from the last 24 hours. guard-version-check and honest run every time, and so
# do two legs that are never recorded: `audit`, whose verdict depends on what it fetches as it runs
# (the advisories, a released image), so an advisory published since its last pass makes the same
# tree red, and `gitleaks`, which judges the HISTORY, not the tree: a secret committed and then
# reverted leaves the tree it was committed on, and the history holds it. Under `make -n` nothing is
# recorded or reused.

# Setting: the legs, in order, set in the makefile. An app repo's are exactly these; a repo with more
# legs (a guard's own parity suite) appends them. Removing one reds repo.makefile_canonical ----------
CHECK_LEGS ?= lint mypy test arch audit gitleaks build-pins
unexport CHECK_LEGS
# Setting: the legs that run alone at the whole slot's memory (a test suite), set in the makefile.
CHECK_HEAVY_LEGS ?= test
unexport CHECK_HEAVY_LEGS
# The guard images the record is keyed on (their image IDs, as the docker daemon holds them).
override gate_images = $(sort $(foreach v,LUXARCH LUXLINT LUXAUDIT LUXARCH_IMAGE LUXLINT_IMAGE LUXAUDIT_IMAGE GITLEAKS_IMAGE,$($(v))))
unexport gate_images
# The build arguments the record is keyed on: BUILD_ARGS less the build's time stamp (both spellings).
override gate_build_args = $(filter-out --build-arg=BUILD_TIMESTAMP=% --label=org.opencontainers.image.created=%,$(subst --label org.opencontainers.image.created=,--label=org.opencontainers.image.created=,$(subst --build-arg BUILD_TIMESTAMP=,--build-arg=BUILD_TIMESTAMP=,$(strip $(BUILD_ARGS)))))
unexport gate_build_args

check: override MAKEOVERRIDES :=
.PHONY: check
check: ## THE fleet gate: runs every leg, then fails naming each red one
	@$(foreach v,MAKEFLAGS GNUMAKEFLAGS,$(if $(filter command,$(origin $(v))),$(error REFUSING: $(v) is given as a command-line variable, so every leg would inherit flags this gate never saw: pass make's flags as flags)))$(if $(filter-out default,$(origin MAKE_COMMAND)),$(error REFUSING: MAKE_COMMAND is set by the $(origin MAKE_COMMAND), so a leg would not be make))$(if $(filter-out override,$(origin MAKEOVERRIDES)),$(error REFUSING: check's own `override MAKEOVERRIDES :=` is missing or changed, so a command-line variable would reach the legs: re-emit the gate))$(if $(subst $$(MAKE_COMMAND),,$(value MAKE)),$(error REFUSING: MAKE is $(value MAKE), not make's own $$(MAKE_COMMAND), so a leg would not be make))$(if $(and $(filter 1,$(words $(SHELL))),$(filter /bin/sh /usr/bin/sh /bin/bash /usr/bin/bash /bin/dash /usr/bin/dash /bin/zsh /usr/bin/zsh,$(SHELL))),,$(error REFUSING: SHELL is $(SHELL), not a POSIX shell that returns each leg's status))$(if $(or $(findstring i,$(filter-out -%,$(firstword $(MAKEFLAGS)))),$(findstring t,$(filter-out -%,$(firstword $(MAKEFLAGS)))),$(findstring e,$(filter-out -%,$(firstword $(MAKEFLAGS))))),$(error REFUSING: make -i ignores every failure, -t touches the legs instead of running them, and -e lets the environment override the makefile's tools (flags: $(filter-out -%,$(firstword $(MAKEFLAGS)))), so a red leg could pass: run make check without them))$(if $(findstring n,$(filter-out -%,$(firstword $(MAKEFLAGS)))),,$(if $(filter -I% --include-dir%,$(MAKEFLAGS)),$(error REFUSING: -I lets an included file (Makefile.local) come from another directory, into every leg: run make check without it))$(if $(filter --eval=%,$(MAKEFLAGS)),$(error REFUSING: --eval adds makefile text from the command line to every leg: put it in the makefile))$(if $(strip $(MAKEFILES)),$(error REFUSING: MAKEFILES ($(MAKEFILES)) reads other makefiles into every leg: unset it))$(foreach v,CHECK_LEGS MAKE MAKE_COMMAND SHELL .SHELLFLAGS,$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the caller chose how the legs run: set it in the makefile))))$(if $(strip $(CHECK_LEGS)),,$(error REFUSING: CHECK_LEGS is empty, so no leg would run))$(foreach v,$(filter-out PATH PPID SHELLOPTS BASHOPTS OPTIND UID EUID BASH_VERSINFO,$(.VARIABLES)),$(if $(filter command,$(origin $(v))),case '$(subst ','\'',$(v))' in ([0-9]*|*[!A-Za-z0-9_]*) ;; (*) unset '$(subst ','\'',$(v))';; esac; )) \
	$(if $(value guard_slot),,$(error REFUSING: the gate holds a heavy-job slot from the guard-run block (v4), which this makefile does not define: paste luxarch --emit guard-run above it))$(if $(value guard_leg_fit),,$(error REFUSING: the gate shares its slot's memory among its legs with the guard-run block's HEAVY_LEG_MEMORY (v14), which this makefile does not define: re-emit luxarch --emit guard-run above it))$(if $(filter environment% command,$(origin HEAVY_LEG_MEMORY)),$(error REFUSING: HEAVY_LEG_MEMORY comes from the $(origin HEAVY_LEG_MEMORY), so the caller chose how much of this machine one leg may take: set it in Makefile.local))$(guard_slot); \
	$(MAKE) --no-print-directory guard-version-check || exit 2; $(MAKE) --no-print-directory honest || exit 2; \
	D=$$(mktemp -d) || exit 2; pids=; slots=; trap 'trap "" HUP INT TERM; [ -z "$$pids" ] || kill $$pids 2>/dev/null || :; rm -rf "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	gl_k=; $(if $(guard_dry),,FLEET_HEAVY_LEG=$(guard_leg_cap); export FLEET_HEAVY_LEG; gl_k=$(guard_leg_fit); gl_m=$(or $(guard_leg_env),$(guard_memory_mib));) \
	gl_fl=; if command -v flock >/dev/null 2>&1 && flock --version 2>/dev/null | grep -q util-linux; then gl_fl=1; fi; \
	gl_take() { if [ -n "$$gl_fl" ]; then flock -n -E 75 8; else python3 -I -c "import fcntl,os,sys; sys.excepthook=lambda t,v,b: os._exit(75 if t is BlockingIOError else 2); fcntl.flock(8, fcntl.LOCK_EX | fcntl.LOCK_NB)"; fi; }; \
	gl_place() { gl_w=; while :; do gl_j=1; while [ "$$gl_j" -le "$$gl_k" ]; do [ -f "$$D/leg.$$gl_j" ] || : > "$$D/leg.$$gl_j" || exit 2; \
	    exec 8<"$$D/leg.$$gl_j"; gl_r=0; gl_take || gl_r=$$?; if [ "$$gl_r" = 0 ]; then printf 'make %s\n' "$$1" > "$$D/leg.$$gl_j.who"; return 0; fi; exec 8<&-; \
	    [ "$$gl_r" = 75 ] || { echo "REFUSING: could not lock a leg's place in the gate with flock(1) or python3 (exit $$gl_r)" >&2; exit 2; }; gl_j=$$((gl_j + 1)); done; \
	  if [ -z "$$gl_w" ]; then gl_w=0; elif [ "$$gl_w" = 0 ]; then gl_w=1; gl_h=; gl_j=1; while [ "$$gl_j" -le "$$gl_k" ]; do gl_o=; [ ! -f "$$D/leg.$$gl_j.who" ] || read -r gl_o < "$$D/leg.$$gl_j.who" || :; gl_h="$$gl_h$${gl_h:+, }$${gl_o:-a process an ended leg left running}"; gl_j=$$((gl_j + 1)); done; \
	    printf '%s: make %s waits for a leg to end (this gate'"'"'s slot, %s MiB, holds %s at HEAVY_LEG_MEMORY %s MiB each; running: %s)\n' '$(subst ','\'',make check in $(CURDIR))' "$$1" "$$gl_m" "$$gl_k" "$$FLEET_HEAVY_LEG" "$$gl_h" >&2; fi; \
	  sleep 1; done; }; \
	gate_key() { s=$$(git -c core.fsmonitor=false status --porcelain --untracked-files=all 2>/dev/null 8<&- 9<&-) && [ -z "$$s" ] && t=$$(git rev-parse -q --verify 'HEAD^{tree}' 2>/dev/null) && c=$$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && k=$$({ printf '%s\n' "$$t" '$(subst ','\'',$(CHECK_LEGS))' 'OS_UPGRADE_DATE=$(subst ','\'',$(OS_UPGRADE_DATE))' 'BUILD_ARGS=$(subst ','\'',$(gate_build_args))'; $(if $(strip $(gate_images)),docker image inspect --format '{{.Id}}' -- $(foreach i,$(gate_images),'$(subst ','\'',$(i))') 2>&1 < /dev/null || :;) cat -- $(foreach f,$(MAKEFILE_LIST),'$(subst ','\'',$(f))'); } | git hash-object --stdin) && printf '%s/luxarch-gate/%s\n' "$$c" "$$k"; }; \
	R=; case '$(filter-out -%,$(firstword $(MAKEFLAGS)))' in *n*) ;; *) R=$$(gate_key) || R=;; esac; \
	i=0; for leg in $(CHECK_LEGS); do \
	  i=$$((i + 1)); n=$$(printf '%s' "$$leg" | tr -c 'A-Za-z0-9_.-' '_'); \
	  if [ -n "$$R" ] && [ "$$leg" != audit ] && [ "$$leg" != gitleaks ] && [ -n "$$(find "$$R/$$n" -mmin -1440 2>/dev/null)" ]; then slots="$$slots -"; continue; fi; \
	  hv=; if [ -n "$$gl_k" ]; then case ' $(strip $(CHECK_HEAVY_LEGS)) ' in (*" $$leg "*) hv=1; wait $$pids 2>/dev/null || :;; esac; fi; \
	  [ -n "$$hv" ] || [ -z "$$gl_k" ] || gl_place "$$leg"; \
	  ( [ -z "$$hv" ] || FLEET_HEAVY_LEG=$$gl_m; started=$$(date +%s); rc=0; $(MAKE) --no-print-directory "$$leg" > "$$D/$$i.log" 2>&1 < /dev/null || rc=$$?; [ -z "$$gl_k" ] || [ -n "$$hv" ] || rm -f "$$D/leg.$$gl_j.who"; printf '%s %s\n' "$$rc" "$$(($$(date +%s) - started))" > "$$D/$$i.rc" ) & pids="$$pids $$!"; slots="$$slots $$!"; \
	  [ -z "$$hv" ] || wait "$$!" 2>/dev/null || :; \
	  [ -n "$$hv" ] || [ -z "$$gl_k" ] || exec 8<&-; \
	done; \
	set -- $$slots; failed=; passed=; reused=; i=0; for leg in $(CHECK_LEGS); do \
	  i=$$((i + 1)); n=$$(printf '%s' "$$leg" | tr -c 'A-Za-z0-9_.-' '_'); p=$$1; shift; \
	  printf '\n── make %s\n' "$$leg"; \
	  if [ "$$p" = - ]; then reused="$$reused $$leg"; printf '── make %s: passed on this tree at %s, not run again\n' "$$leg" "$$(date -r "$$R/$$n" '+%F %T' 2>/dev/null || echo 'an earlier run')"; continue; fi; \
	  wait "$$p" 2>/dev/null || :; rc=; secs=; [ ! -f "$$D/$$i.rc" ] || read -r rc secs < "$$D/$$i.rc"; \
	  cat "$$D/$$i.log" 2>/dev/null || :; \
	  if [ "$$rc" != 0 ]; then failed="$$failed $$leg"; elif [ "$$leg" != audit ] && [ "$$leg" != gitleaks ]; then passed="$$passed $$n"; fi; \
	  printf '── make %s: %ss\n' "$$leg" "$${secs:-?}"; \
	done; pids=; \
	if [ -n "$$R" ] && [ -n "$$passed" ] && [ "$$(gate_key)" = "$$R" ] && mkdir -p "$$R"; then for n in $$passed; do : > "$$R/$$n"; done; fi; \
	if [ -n "$$R" ]; then for d in "$${R%/*}"/*/; do [ ! -d "$$d" ] || [ -n "$$(find "$$d" -type f -mmin -1440 2>/dev/null)" ] || find "$$d" -depth -delete 2>/dev/null || :; done; fi; \
	if [ -n "$$failed" ]; then printf '\n✗ make check FAILED:%s (every leg ran; each one is above)\n' "$$failed"; exit 1; fi; \
	case '$(filter-out -%,$(firstword $(MAKEFLAGS)))' in *n*) printf '\nmake -n: the legs above were printed, not run, so make check gives no verdict\n'; exit 1;; esac; \
	printf '\n✓ make check: every leg passed (%s)%s\n' '$(CHECK_LEGS)' "$${reused:+, on an earlier run on this tree:$$reused}"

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
	docker run --rm --user $(REPO_UID):$(REPO_GID) -v $(CHECKOUT):/repo $(LUXLINT_IMAGE) --format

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
# - a run alone holds one of the machine's heavy-job slots, and inside `check` shares the gate's;
#   the suite's container is capped like every guard run (guard_slot, guard_caps).
test: ## pytest against the INSTALLED package (canonical config), then the coverage ratchet
	@set +e; $(SKIP_NO_REGISTRY); $(guard_slot); D=$$(mktemp -d); trap 'rm -rf "$$D"' EXIT; trap 'exit 130' INT TERM HUP; \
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
	[ $$rc -ne 137 ] || echo "$@: the suite's container was killed (exit 137), most likely at its memory cap (HEAVY_MEMORY $(HEAVY_MEMORY)): raise HEAVY_MEMORY in Makefile.local, or lower HEAVY_SLOTS" >&2; \
	[ $$rc -eq 0 ] || exit $$rc; \
	c=0; docker run --rm -i -v $(CHECKOUT):/repo $(LUXLINT_IMAGE) --coverage-ratchet < "$$D/coverage.txt" > "$$D/ratchet.txt" || c=$$?; \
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
# luxarch:gitleaks asset v29 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit gitleaks`.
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
# `git status` start an fsmonitor daemon, which inherits a gate's open slot and leg locks and holds
# them for as long as it lives.
override GITLEAKS_GIT_CONFIG := GIT_CONFIG_COUNT=6 GIT_CONFIG_KEY_0=core.useReplaceRefs GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=i18n.logOutputEncoding GIT_CONFIG_VALUE_1=UTF-8 GIT_CONFIG_KEY_2=core.bigFileThreshold GIT_CONFIG_VALUE_2=512m GIT_CONFIG_KEY_3=diff.relative GIT_CONFIG_VALUE_3=false GIT_CONFIG_KEY_4=log.follow GIT_CONFIG_VALUE_4=false GIT_CONFIG_KEY_5=core.fsmonitor GIT_CONFIG_VALUE_5=false
override GITLEAKS_HISTORY_ENV := unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_GRAFT_FILE GIT_NAMESPACE GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM; export $(GITLEAKS_GIT_CONFIG);
.PHONY: gitleaks gitleaks-push gitleaks-staged gitleaks-commit-msg
# make's own flags are what MAKEFLAGS holds before ` -- `: a variable's value after it can read like a flag.
# Every container a scan runs is capped from the guard-run block (v14): at a gate leg's share of the
# gate's slot inside `make check`, else at HEAVY_MEMORY. The scan runs one container at a time.
# A makefile without the guard-run block has no caps to read, and its containers run uncapped.
override gitleaks_caps = $(if $(value guard_caps),$(guard_caps))
override gitleaks_space := $(subst x,,x x)
override gitleaks_flags = $(subst :SP:, ,$(firstword $(subst :CUT:, ,$(subst $(gitleaks_space),:SP:,$(subst $(gitleaks_space)--$(gitleaks_space),:CUT:,x $(MAKEFLAGS))))))
override gitleaks_refusals = $(foreach v,MAKEFLAGS GNUMAKEFLAGS,$(if $(filter command,$(origin $(v))),$(error REFUSING: $(v) is given as a command-line variable, so the scan would run under flags it never saw: pass make's flags as flags)))$(if $(or $(findstring i,$(filter-out -%,$(firstword $(MAKEFLAGS)))),$(findstring t,$(filter-out -%,$(firstword $(MAKEFLAGS))))),$(error REFUSING: make -i or -t would let a finding pass: run the scan without it))$(if $(filter --eval=% -I% --include-dir%,$(gitleaks_flags)),$(error REFUSING: --eval or -I adds makefile text from outside, which could set the identity allowance: run the scan without it))$(if $(strip $(MAKEFILES)),$(error REFUSING: MAKEFILES ($(MAKEFILES)) reads other makefiles before this one: unset it))$(foreach v,SHELL .SHELLFLAGS,$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the scan would run in another shell)))$(if $(filter environment% command,$(origin MAKEFILE_LIST)),$(error REFUSING: MAKEFILE_LIST comes from the $(origin MAKEFILE_LIST), so the identity pass would read other makefiles: unset it))$(if $(findstring n,$(filter-out -% %=%,$(firstword $(MAKEFLAGS)))),,$(if $(filter command,$(origin CURDIR)),$(error REFUSING: CURDIR is on the command line, so the scan would read another repository's history and report it as this one's: use make -C <dir>)))$(if $(filter 0,$(MAKELEVEL)),$(foreach v,LUXLINT LUXLINT_IMAGE,$(if $(filter environment% command,$(origin $(v))),$(error REFUSING: $(v) comes from the $(origin $(v)), so the caller chose the image that decides this scan: set it in the makefile or Makefile.local))))
override gitleaks_no_waiver = if [ -e "$$D/t/.gitleaksignore" ]; then mv "$$D/t/.gitleaksignore" "$$(mktemp -d "$$D/t/gitleaksignore.XXXXXXXX")/"; fi;
unexport gitleaks_refusals gitleaks_no_waiver gitleaks_flags gitleaks_space gitleaks_caps
# The builds this makefile's image block declares, one `<context><TAB><Dockerfile>` line each, for
# the working-tree pass: each image of IMAGES (or the one image) by the build core's `img_context` and
# `img_dockerfile`, the mirror when MIRROR_VERSION is set, and each `--build-context <name>=<dir>` in
# BUILD_ARGS (a named context reads its own `.dockerignore`, so its Dockerfile field is empty).
override gitleaks_q = '$(subst ','\'',$(1))'
override gitleaks_pair = printf '%s\t%s\n' $(call gitleaks_q,$(call img_context,$(1))) $(call gitleaks_q,$(call img_dockerfile,$(1)));
override gitleaks_named = $(patsubst --build-context=%,%,$(filter --build-context=%,$(BUILD_ARGS))) $(patsubst --build-context:NEXT:%,%,$(filter --build-context:NEXT:%,$(join $(BUILD_ARGS),$(addprefix :NEXT:,$(wordlist 2,$(words $(BUILD_ARGS)),$(BUILD_ARGS))))))
override gitleaks_declared = $(if $(value img_context),$(if $(IMAGE_LIST),$(foreach n,$(IMAGE_LIST),$(call gitleaks_pair,$(n))),$(call gitleaks_pair,))$(if $(strip $(MIRROR_VERSION)),$(call gitleaks_pair,MIRROR)))$(foreach x,$(strip $(gitleaks_named)),printf '%s\t\n' $(call gitleaks_q,$(patsubst $(firstword $(subst =, ,$(x)))=%,%,$(x)));)
unexport gitleaks_q gitleaks_pair gitleaks_named gitleaks_declared
# The working-tree pass's file work, in one process (python3 in the luxlint image, no network): `farm`
# lays out a link for each path in `cand` (a `dir/` entry: every file under it) for BuildKit to judge,
# and `copy` copies each path in `sent` out of the checkout, a link as a link and a file with its NUL
# bytes stripped. Paths are bytes end to end. `builds` asks make which `docker build` / `buildx build`
# each target of each makefile git lists runs, and prints `B <context> <Dockerfile>` for each (`N <dir>
# <Dockerfile>` for a named `--build-context`), repo-relative, and `U <Dockerfile>` for one whose
# context it cannot read (an empty Dockerfile when that cannot be read either), and `S <Dockerfile>` for
# one the image block (v31) builds in its commit copy, after the `cd GITLEAKS-COMMIT-SNAPSHOT` its
# `export_tree` prints under this dry run: that build sends only committed bytes, which history holds,
# so it adds no working-tree read (a directory of that name in the checkout is read as a directory). make never sees the
# repo's makefiles: it reads a mirror in which each is a rewritten copy (the MAKE variable renamed, `+`
# prefixes dropped, so no recipe line runs under `-n`; every file make's MAKEFILE_LIST names, whatever
# its name, and none it reads from outside the mirror) and every other entry links to the checkout,
# with CURDIR pinned to the real directory, as luxarch's own makefile rules read one. It runs as
# `nobody` (where the container lets it drop root), with the checkout read-only and no network. What
# runs is the makefiles' `$(shell ...)`, the same text `make gitleaks` itself has just evaluated. Each
# printed command is split as the shell splits it (`cd <dir>` followed, shell keywords and wrappers such
# as `timeout 900` read past, a command substitution one unreadable word, a docker build it still cannot
# read an unreadable build), and a build's context is its one positional word, each valued flag's value skipped.
override define gitleaks_stage_py
import os, sys
mode, w, d = sys.argv[1], os.fsencode(sys.argv[2]), os.fsencode(sys.argv[3])
def names(f):
    with open(os.path.join(d, f), "rb") as h:
        return [n for n in h.read().split(b"\n") if n]
def entry(p):
    return os.path.islink(p) or os.path.isfile(p)
if mode == "farm":
    for p in names(b"cand"):
        src, got = os.path.join(w, p.rstrip(b"/")), []
        if p.endswith(b"/"):
            for here, dirs, files in os.walk(src):
                got += [os.path.relpath(os.path.join(here, n), w) for n in files + dirs if entry(os.path.join(here, n))]
        elif entry(src):
            got.append(p)
        for q in got:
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
            for chunk in iter(lambda: i.read(1 << 20), b""):
                o.write(chunk.replace(b"\0", b""))
elif mode == "builds":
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
    for here, dirs, files in os.walk(wr):
        dirs[:] = [x for x in dirs if x not in (".git", "node_modules", ".venv", "venv", "__pycache__")]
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
    def run(args, cwd, rel):
        t = max(1, min(60, end - time.monotonic()))
        a = ["make", *args, "GITLEAKS_SUBMAKE=make", "CURDIR=" + posixpath.join(wr, rel).rstrip("/")]
        kw = dict(cwd=cwd, env=env, capture_output=True, text=True, errors="surrogateescape", timeout=t, check=False)
        if drop[0]:
            try:
                return subprocess.run(a, user=65534, group=65534, extra_groups=[], **kw)
            except PermissionError:
                drop[0] = False
        return subprocess.run(a, **kw)
    vf = set("-t --tag --target -f --file --platform --build-arg --output -o --label --cache-from --cache-to --secret --ssh --progress --builder --iidfile --metadata-file --network --build-context --shm-size --add-host --allow --annotation --attest --sbom --provenance --call --cgroup-parent --ulimit --memory -m --memory-swap --cpu-shares -c --cpu-period --cpu-quota --cpuset-cpus --cpuset-mems --isolation --security-opt --label-file --policy".split())
    gv = set("-H --host --context -c --config -l --log-level --tlscacert --tlscert --tlskey".split())
    found = set()
    # the image block's commit copy (v29): its builds send only committed bytes
    snap, incopy = "GITLEAKS-COMMIT-SNAPSHOT", "\0copy"
    def rel_of(p, cwd):
        if p.startswith("/"):
            for pre in (wr, top):
                if p == pre or p.startswith(pre.rstrip("/") + "/"):
                    return posixpath.normpath(p[len(pre):].lstrip("/") or ".")
            return posixpath.normpath(p)
        return posixpath.normpath(posixpath.join(cwd, p))
    def bad(x):
        return any(c in x for c in "$`*?[") or x == ""
    def build(words, cwd):
        i = 1
        while i < len(words) and words[i].startswith("-"):
            i += 2 if words[i] in gv else 1
        rest = words[i:]
        if rest[:1] == ["build"]:
            rest = rest[1:]
        elif len(rest) > 1 and rest[0] in ("buildx", "image", "builder") and rest[1] == "build":
            rest = rest[2:]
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
        if df == "-" or (len(pos) == 1 and ("://" in pos[0] or pos[0].startswith("git@"))):
            return True
        spelled = df if df is not None else posixpath.join(pos[0], "Dockerfile") if len(pos) == 1 else ""
        if cwd == incopy:
            found.add(("S", posixpath.normpath(spelled) if spelled else ""))
            return True
        if bad(spelled):
            key = ""
        elif cwd is None:
            key = posixpath.normpath(spelled)
        else:
            key = rel_of(spelled, cwd)
        if cwd is None or len(pos) != 1 or pos[0] == "-" or bad(pos[0]):
            found.add(("U", key))
            return True
        ctx, dfr = rel_of(pos[0], cwd), key
        found.add(("B", ctx, dfr))
        for n in named:
            v = n.split("=", 1)[1] if "=" in n else ""
            if v and "://" not in v and not v.startswith("docker-image:") and not v.startswith("oci-layout:"):
                found.add(("N", "U" if bad(v) else rel_of(v, cwd), dfr))
        return True
    keywords = {"then", "else", "elif", "do", "if", "while", "until", "{", "!"}
    wrappers = {"env": {"-u", "-C", "-S"}, "exec": {"-a"}, "command": set(), "nohup": set(), "time": set(),
                "sudo": {"-u", "-g", "-C", "-D", "-h", "-p", "-U"}, "nice": {"-n"},
                "xargs": {"-I", "-n", "-P", "-L", "-d", "-E", "-s", "-a"}, "timeout": {"-s", "-k"}}
    def redir(t):
        return bool(t) and set(t) <= set("<>&|") and ("<" in t or ">" in t)
    def flat(s):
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
            elif s.startswith("$(", i) or c == "`":
                j, depth = i + 1, 1
                if c == "`":
                    while j < len(s) and s[j] != "`":
                        j += 1
                else:
                    j += 1
                    while j < len(s) and depth:
                        depth += {"(": 1, ")": -1}.get(s[j], 0)
                        j += 1
                    j -= 1
                out.append("$S")
                i = j + 1
            else:
                if c in "'\"":
                    q = "" if q == c else (q or c)
                out.append(c)
                i += 1
        return "".join(out)
    def line(text, cwd):
        try:
            lx = shlex.shlex(flat(text), posix=True, punctuation_chars=";&|()<>")
            lx.whitespace_split = True
            lx.commenters = ""
            toks = list(lx)
        except ValueError:
            if "build" in text:
                found.add(("U", ""))
            return
        stack, seg, cur = [], [], cwd
        def seg_done(seg, cur):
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
            while out:
                if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", out[0]) or out[0] in keywords:
                    out.pop(0)
                elif out[0] in wrappers:
                    wrap = out.pop(0)
                    while out and out[0].startswith("-"):
                        flag = out.pop(0)
                        if flag in wrappers[wrap] and out:
                            out.pop(0)
                    if wrap == "timeout" and out:
                        out.pop(0)
                else:
                    break
            if not out:
                return cur
            if out[0] == "cd":
                if out[1:] == [snap] and cur not in (None, incopy) and not os.path.lexists(os.path.join(wr, cur, snap)):
                    return incopy
                if cur == incopy and len(out) == 2 and not out[1].startswith("/"):
                    return incopy
                if len(out) == 2 and not bad(out[1]) and cur is not None:
                    return rel_of(out[1], cur)
                return None
            # a command handed to a wrapper this does not know (a shell function: `bg docker build …`)
            # is read from its docker word on
            at = next((i for i, x in enumerate(out) if posixpath.basename(x) in ("docker", "podman")), None)
            read = at is not None and build(out[at:], cur)
            if not read and "build" in words and any(posixpath.basename(x) in ("docker", "podman") for x in words):
                found.add(("U", ""))
            return cur
        split = []
        for t in toks:
            if set(t) <= set(";&|()") and t:
                split += re.findall(r"&&|\|\||\|&|;;|[;&|()]", t)
            else:
                split.append(t)
        for t in split + [";"]:
            if t in ("&&", "||", ";", "|", "&", "|&", ";;"):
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
    def commands(out, cwd):
        buf = ""
        for raw in out.splitlines():
            if raw.endswith("\\"):
                buf += raw[:-1] + " "
                continue
            line(buf + raw, cwd)
            buf = ""
        if buf:
            line(buf, cwd)
    mine = ("gitleaks", "gitleaks-staged", "gitleaks-commit-msg")
    rule = re.compile(r"^([^\s#=:][^#=]*?):{1,2}(?!=)")
    with open(os.path.join(d, b"names"), "rb") as h:
        listed = {os.fsdecode(n) for n in h.read().split(b"\0") if n}
    for dd in sorted(need, key=len):
        r0 = dd[len(wr):].lstrip("/")
        names = set(os.listdir(top + dd[len(wr):]))
        ent = next((n for n in ents if n in names), None)
        if ent is None or posixpath.join(r0, ent) not in listed:
            continue
        cwd = top + dd[len(wr):]
        rel = dd[len(wr):].lstrip("/") or "."
        hold = [y for m in sorted(mks) if not os.path.relpath(m, dd).startswith("..") for y in ("-o", os.path.relpath(m, dd))]
        hold += [y for g in mine for y in ("-o", g)]
        try:
            db = run(["-qpR", "-f", ent, "__gitleaks_no_such_target__"], cwd, rel).stdout
            listed_mk = re.search(r"(?m)^MAKEFILE_LIST :?= ?(.*)$", db)
            mklist = shlex.split(listed_mk.group(1)) if listed_mk else []
            if not listed_mk or not all(own_copy(os.path.join(cwd, m)) for m in mklist):
                found.add(("U", ""))
                continue
            db = run(["-qpR", "-f", ent, "__gitleaks_no_such_target__"], cwd, rel).stdout
            hold += [y for m in mklist for y in ("-o", m)]
        except (OSError, subprocess.TimeoutExpired, ValueError):
            found.add(("U", ""))
            continue
        if "\n# Files\n" not in db:
            found.add(("U", ""))
            continue
        files = db.split("\n# Files\n", 1)[1]
        files = re.split(r"\n# (?:files hash-table stats|VPATH Search Paths)", files)[0]
        goals, prev = [], ""
        for ln in files.splitlines():
            m = rule.match(ln)
            if m and prev != "# Not a target:":
                g = m.group(1).strip()
                if not g.startswith(".") and "%" not in g and g not in mine and g not in goals:
                    goals.append(g)
            prev = ln
        if not goals:
            continue
        try:
            p = run(["-n", "-k", "-B", "--no-print-directory", *hold, "-f", ent, *goals], cwd, rel)
            ok = p.returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            p, ok = None, False
        if ok:
            commands(p.stdout, rel)
            continue
        def one(g, cwd=cwd, rel=rel, ent=ent, hold=hold):
            try:
                return run(["-n", "-B", "--no-print-directory", *hold, "-f", ent, g], cwd, rel)
            except (OSError, subprocess.TimeoutExpired):
                return None
        with ThreadPoolExecutor(max_workers=8) as pool:
            for g, q in zip(goals, pool.map(one, goals)):
                if q is None:
                    found.add(("U", ""))
                    continue
                commands(q.stdout, rel)
    for f in sorted(found):
        sys.stdout.write("\t".join(f) + "\n")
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
unexport gitleaks_objects gitleaks_objects_awk
gitleaks: override export GITLEAKS_OBJECTS_AWK = $(value gitleaks_objects_awk)
gitleaks: override export GIT_NO_REPLACE_OBJECTS := 1
gitleaks: override export GITLEAKS_STAGE_PY = $(value gitleaks_stage_py)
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
	@set -e; $(GITLEAKS_HISTORY_ENV) C=$$(mktemp); O=$$(mktemp); E=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$O" "$$E"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	[ "$$(git rev-parse --is-shallow-repository)" = false ] || { echo "REFUSING: this clone is shallow, so the scan would read only part of the published history: run git fetch --unshallow first."; exit 1; }; \
	if [ -n "$$(git config --get extensions.partialClone)" ] || git config --type=bool --get-regexp '^remote\..*\.promisor$$' | grep -q ' true$$'; then \
	  echo "REFUSING: this is a partial clone, so the scan cannot read the blobs it lacks: clone the repository in full first."; exit 1; fi; \
	gf=$$(git rev-parse --path-format=absolute --git-path info/grafts); [ ! -e "$$gf" ] || { echo "REFUSING: $$gf rewrites history's parents, so the scan would skip the commits it hides: remove it (git replace --convert-graft-file) first."; exit 1; }; \
	G=$$(git -C '$(subst ','\'',$(CURDIR))' rev-parse --path-format=absolute --git-common-dir); \
	A=$$(git -C '$(subst ','\'',$(CURDIR))' rev-parse --absolute-git-dir); \
	n=$$(git -C '$(subst ','\'',$(CURDIR))' rev-list --count --all); \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	rc=0; docker run --rm $(gitleaks_caps) -e GIT_NO_REPLACE_OBJECTS=1 $(foreach kv,$(GITLEAKS_GIT_CONFIG),-e $(kv)) -e GIT_DIR="$$A" -e GIT_WORK_TREE=/scan -v "$$G":"$$G":ro -v "$$C":/gl.toml:ro -v "$$E":/scan:ro -w /scan \
	  $(GITLEAKS_IMAGE) git /scan -c /gl.toml --redact -v --ignore-gitleaks-allow --gitleaks-ignore-path /scan \
	  --log-opts='--all --full-history --root --diff-merges=first-parent --no-textconv --no-ext-diff --no-color --pretty=medium --date=default --no-abbrev-commit' > "$$O" 2>&1 || rc=$$?; \
	cat "$$O"; [ "$$rc" -eq 0 ] || exit "$$rc"; \
	if LC_ALL=C grep -Eq 'stderr is not empty|ERR[^A-Za-z]*\[git\]' "$$O"; then \
	  echo "REFUSING: git failed partway through the history scan (ERR above), so what it had not read yet was never scanned."; exit 1; \
	fi; \
	if [ "$$n" -gt 0 ] && ! grep -Eq '(^|[^0-9])[1-9][0-9]* commits scanned' "$$O"; then \
	  echo "REFUSING: gitleaks scanned no commit of a history holding $$n: the history scan read nothing (above)."; exit 1; \
	fi
	@# v12: what `gitleaks git` never reads. It scans git's PATCHES, and git prints no patch for a file it
	@# treats as binary: a NUL byte, UTF-16 (a `Localizable.strings`), or a `binary` / `-diff` attribute.
	@# A token in any of them reached the remote with "no leaks found". So every path git ever showed as
	@# binary is re-read as text, NULs stripped, and scanned by path (the config's path allowlists hold).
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
	    LC_ALL=C grep -a '^+' "$$D/p" | LC_ALL=C tr -d '\000' > "$$D/t/$$f"; \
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
	@# the context's `.dockerignore`. The builds are the ones the image block declares
	@# (`gitleaks_declared` above), and each other Dockerfile git holds or would add (`Dockerfile`,
	@# `Dockerfile.*`, `*.Dockerfile`, `*.dockerfile`, `Containerfile`, `*.Containerfile`; tracked, or
	@# untracked and not gitignored) at each context a makefile recipe builds it from, as make prints
	@# the recipe (`gitleaks_stage_py`'s `builds`): a recipe building `-f apps/b/Dockerfile.lint` from `.`
	@# has it read at the root, under the root's ignore file. Every recipe that builds it is read, so several
	@# contexts are each judged. One no recipe builds is read at its own directory, the context a build
	@# of that directory gives it. One a recipe builds from a context it cannot read (a shell variable,
	@# a `cd` to one, stdin), or a build command it cannot read at all, is read at its own directory and
	@# at the checkout root, beside the contexts it can. A build the image block (v31) runs in its copy
	@# of the commit sends only committed bytes, which history holds: it adds no read. A context outside the checkout is
	@# refused. With no Dockerfile and no declared build, the untracked files git would add and the
	@# files changed against HEAD (staged included) are read instead: one commit puts them in history.
	@# What is sent is copied out and scanned by path, NULs stripped as the binary pass does. git reads
	@# this checkout as the work tree, whatever `core.worktree` the repository sets. A
	@# build no makefile recipe runs (a compose `build.context: .` for a nested Dockerfile, a script a
	@# recipe calls, a sub-make's own arguments) is judged at its Dockerfile's directory, a gitignored
	@# Dockerfile is not found, a `$(LUXLINT)` image with no make reads every undeclared
	@# Dockerfile at its own directory (a note says so), and the pass needs `docker buildx`
	@# wherever there is a Dockerfile. The host tools it runs (`cut`, `sort -u`, `dirname --`, `find
	@# -print0`, `tr`, `sed`) are POSIX (`-print0` since POSIX.1-2024), and macOS ships each of them.
	@set -e; $(GITLEAKS_HISTORY_ENV) unset GIT_INDEX_FILE; C=$$(mktemp); D=$$(mktemp -d); trap 'trap "" HUP INT TERM; rm -rf "$$C" "$$D"' EXIT; trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM; \
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	mkdir "$$D/t" "$$D/s" "$$D/none" "$$D/df"; : > "$$D/seen"; : > "$$D/sent"; T=$$(printf '\t'); \
	W='$(subst ','\'',$(CURDIR))'; A=$$(git -C "$$W" rev-parse --absolute-git-dir); \
	g() { git -C "$$W" --git-dir="$$A" --work-tree="$$W" -c core.quotePath=false "$$@"; }; \
	g ls-files -co --exclude-standard -z > "$$D/names"; \
	g ls-files -o -z > "$$D/c0"; \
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
	stage() { docker run --rm $(gitleaks_caps) --network none -u "$$(id -u):$$(id -g)" -v "$$W":/w:ro -v "$$D":/d --entrypoint python3 $(LUXLINT) -c "$$GITLEAKS_STAGE_PY" "$$1" /w /d; }; \
	{ $(gitleaks_declared) :; } > "$$D/builds"; \
	if [ -s "$$D/dockerfiles" ] || [ -s "$$D/builds" ]; then \
	  docker buildx version > /dev/null 2>&1 || { echo "REFUSING: this repository has a Dockerfile or declares a build, and docker buildx is not installed, so what an image build sends cannot be staged for the scan: install it."; exit 1; }; \
	  stage farm; printf 'FROM scratch\nCOPY . /\n' > "$$D/df/Dockerfile"; \
	  LC_ALL=C cut -f 2 "$$D/builds" | LC_ALL=C sed 's|^\(\./\)*||' > "$$D/used"; \
	  docker run --rm $(gitleaks_caps) --network none -v "$$W":/w:ro -v "$$D":/d:ro --entrypoint python3 $(LUXLINT) -c "$$GITLEAKS_STAGE_PY" builds /w /d > "$$D/made" \
	    || { echo "note: make could not be asked which builds the makefiles run, so each Dockerfile the image block does not declare is read at its own directory."; : > "$$D/made"; }; \
	  while IFS= read -r f; do \
	    ! LC_ALL=C grep -qxF -- "$$f" "$$D/used" || continue; \
	    F="$$f" LC_ALL=C awk -F "$$T" '$$3 == ENVIRON["F"] && $$1 == "B" { print $$2 FS $$3 } $$3 == ENVIRON["F"] && $$1 == "N" && $$2 != "U" { print $$2 FS }' "$$D/made" > "$$D/mine"; \
	    cat "$$D/mine" >> "$$D/builds"; \
	    LC_ALL=C grep -q . "$$D/mine" || printf '%s\t%s\n' "$$(dirname -- "$$f")" "$$f" >> "$$D/builds"; \
	    if F="$$f" LC_ALL=C awk -F "$$T" '$$1 == "U" && ($$2 == "" || $$2 == ENVIRON["F"] || substr(ENVIRON["F"], length(ENVIRON["F"]) - length($$2)) == "/" $$2) { u = 1 } $$1 == "N" && $$2 == "U" && $$3 == ENVIRON["F"] { u = 1 } END { exit !u }' "$$D/made"; then \
	      printf '%s\t%s\n' "$$(dirname -- "$$f")" "$$f" . "$$f" >> "$$D/builds"; \
	    fi; \
	  done < "$$D/dockerfiles"; \
	  while IFS="$$T" read -r c f; do \
	    case "$$c" in -|*://*|git@*) continue ;; esac; \
	    c=$$(printf '%s\n' "$$c" | LC_ALL=C sed 's|^\(\./\)*||; s|/*$$||'); \
	    case "$$c" in "$$W") c=. ;; "$$W"/*) c=$${c#"$$W"/} ;; "") c=. ;; esac; \
	    case "$$c" in /*|..|../*|*/../*|*/..) echo "REFUSING: the build context $$c is outside this checkout, so this scan cannot read what it sends: build from inside the repository."; exit 1 ;; esac; \
	    if [ -n "$$f" ] && [ -f "$$f.dockerignore" ]; then i="$$f.dockerignore"; elif [ -f "./$$c/.dockerignore" ]; then i="./$$c/.dockerignore"; else i=; fi; \
	    ! LC_ALL=C grep -qxF -- "$$c$$T$$i" "$$D/seen" || continue; printf '%s\t%s\n' "$$c" "$$i" >> "$$D/seen"; \
	    if [ -n "$$i" ]; then cp -- "$$i" "$$D/df/Dockerfile.dockerignore"; else : > "$$D/df/Dockerfile.dockerignore"; fi; \
	    rm -rf "$$D/x"; mkdir -p "$$D/x" "$$D/s/$$c"; \
	    docker buildx build -q --provenance=false --sbom=false --output "type=local,dest=$$D/x" -f "$$D/df/Dockerfile" "$$D/s/$$c" > /dev/null \
	      || { echo "REFUSING: BuildKit could not judge the context $$c (ignore file: $${i:-none}), so what it sends cannot be scanned: see its error above."; exit 1; }; \
	    (cd "$$D/x" && find . \( -type l -o -type f \) -print0) | LC_ALL=C tr '\000' '\n' \
	      | if [ "$$c" = . ]; then LC_ALL=C sed 's|^[.]/||'; else LC_ALL=C sed "s|^[.]/|$$(printf '%s' "$$c" | LC_ALL=C sed 's/[|&\\]/\\&/g')/|"; fi >> "$$D/sent"; \
	  done < "$$D/builds"; \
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
	  LC_ALL=C grep -a '^+' "$$D/p" | LC_ALL=C tr -d '\000' > "$$D/t/$$f"; \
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
gitleaks-push: override export GITLEAKS_OBJECTS_AWK = $(value gitleaks_objects_awk)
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
	docker run --rm $(gitleaks_caps) -v '$(subst ','\'',$(CURDIR))':/repo $(LUXLINT) --emit-config gitleaks > "$$C"; \
	rc=0; docker run --rm $(gitleaks_caps) -e GIT_NO_REPLACE_OBJECTS=1 $(foreach kv,$(GITLEAKS_GIT_CONFIG),-e $(kv)) -e GIT_DIR="$$A" -e GIT_WORK_TREE=/scan -v "$$G":"$$G":ro -v "$$C":/gl.toml:ro -v "$$E":/scan:ro -w /scan \
	  $(GITLEAKS_IMAGE) git /scan -c /gl.toml --redact -v --ignore-gitleaks-allow --gitleaks-ignore-path /scan \
	  --log-opts="$$RV --full-history --root --diff-merges=first-parent --no-textconv --no-ext-diff --no-color --pretty=medium --date=default --no-abbrev-commit" > "$$O" 2>&1 || rc=$$?; \
	cat "$$O"; [ "$$rc" -eq 0 ] || exit "$$rc"; \
	if LC_ALL=C grep -Eq 'stderr is not empty|ERR[^A-Za-z]*\[git\]' "$$O"; then \
	  echo "REFUSING: git failed partway through the history scan (ERR above), so what it had not read yet was never scanned."; exit 1; \
	fi; \
	if [ "$$n" -gt 0 ] && ! grep -Eq '(^|[^0-9])[1-9][0-9]* commits scanned' "$$O"; then \
	  echo "REFUSING: gitleaks scanned no commit of a history holding $$n: the scan of this push read nothing (above)."; exit 1; \
	fi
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
	    LC_ALL=C grep -a '^+' "$$D/p" | LC_ALL=C tr -d '\000' > "$$D/t/$$f"; \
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
	for g in luxlint:$(LUXLINT_IMAGE) luxarch:$(LUXARCH_IMAGE) luxaudit:$(LUXAUDIT_IMAGE); do \
	  rc=0; $(GUARD_RUN) $${g#*:} --json > ".$${g%%:*}-reds.json" || rc=$$?; \
	  [ $$rc -le 1 ] && [ -s ".$${g%%:*}-reds.json" ] || { echo "release: $${g%%:*} --json reached no verdict (exit $$rc)"; exit 1; }; \
	done

# `docker pull` FIRST (per every guard's ONBOARDING): `docker run …:latest --version` alone
# reads the LOCALLY-CACHED :latest, so a box that pulled weeks ago "confirms latest" while
# actually behind. Pulling re-points the local tag at the registry's current one.
guard-version-check: ## FATAL: fail if any guard pin is behind the published :latest (pulls :latest FIRST)
	@$(SKIP_NO_REGISTRY); rc=0; \
	for pair in "luxarch $(LUXARCH_VERSION)" "luxlint $(LUXLINT_VERSION)" "luxaudit $(LUXAUDIT_VERSION)"; do \
	  set -- $$pair; g=$$1; pin=$$2; img=$(LUX_REGISTRY)/luxardolabs/$$g; \
	  docker pull -q $$img:latest >/dev/null 2>&1 || { printf '✗ %s: could not pull %s:latest, so the pin %s was not judged\n' "$$g" "$$img" "$$pin"; rc=1; continue; }; \
	  latest=$$(docker run --rm $$img:latest --version 2>/dev/null | awk '{print $$2}'); \
	  if [ -z "$$latest" ]; then \
	    printf '✗ %s: could not read %s:latest, so the pin %s was not judged\n' "$$g" "$$img" "$$pin"; rc=1; \
	  elif [ "$$latest" != "$$pin" ]; then \
	    printf '✗ %s pinned %s, latest %s — behind. Preview: --new-rules --since %s; then make guard-upgrade\n' "$$g" "$$pin" "$$latest" "$$pin"; rc=1; \
	  fi; \
	done; exit $$rc

# luxarch:guard-upgrade asset v7 - DO NOT edit this marker line; it is how repo.emitted_assets_current knows your copy is current. Re-emit with `luxarch --emit guard-upgrade`.
# Bumps each guard pin to its latest release and prints the rules the new luxarch adds (`--new-rules`).
# The preview mounts `$(CURDIR)`, this makefile's directory, whatever directory `make -C` ran from.
# Latest is the registry's `:latest`, or with REGISTRY empty (guards loaded from the release tarball)
# the highest released `<guard>:X.Y.Z` on this machine, never `:local`. The pin is rewritten with `sed`
# into a temporary file beside the Makefile (its mode copied first), renamed over it (`mv`, one atomic
# step: a failed write leaves the Makefile as it was), then read back: the same on macOS and Linux.
# A guard whose latest cannot be read, or whose `:latest` could not be pulled (a copy cached here may
# be behind), is named and fails the run: "all pins already at latest" is printed only when every
# guard was read. A guard's own repo builds that guard from its source and holds no pin for it:
# where a VERSION file sits beside a pyproject.toml whose [project] name is a guard's and that
# guard has no pin, it is skipped with one line saying so; a pin it does hold is bumped as anywhere.
# Anywhere else a missing pin fails the run.
guard-upgrade:  ## Bump every guard pin to the published latest (prints what newly bites)
	@unread=; checked=; bumped=; self=; \
	if [ -f VERSION ] && [ -f pyproject.toml ]; then self=$$(sed -n -E '/^\[project\][[:space:]]*$$/,/^\[/s/^name[[:space:]]*=[[:space:]]*"([^"]*)".*/\1/p' pyproject.toml); fi; \
	for g in luxarch luxlint luxaudit; do \
	  var=$$(echo $$g | tr a-z A-Z)_VERSION; \
	  old=$$(sed -n -E "s/^$$var[[:space:]]*:=[[:space:]]*//p" Makefile); \
	  if [ -z "$$old" ] && [ -n "$$self" ] && [ "$$g" = "$$self" ]; then echo "$$g: this repo builds $$g from its own source (VERSION, pyproject.toml [project] name), so it holds no pin for it — skipped"; continue; fi; \
	  if [ -n "$(REGISTRY)" ]; then \
	    img=$(REGISTRY)/luxardolabs/$$g; src="$$img:latest"; \
	    if docker pull -q $$img:latest >/dev/null 2>&1; then latest=$$(docker run --rm $$img:latest --version 2>/dev/null | awk '{print $$2}'); \
	    else latest=; src="$$img:latest (the pull failed, and a copy cached here may be behind)"; fi; \
	  else \
	    img=$$g; src="a released $$g:X.Y.Z image on this machine (REGISTRY is empty)"; \
	    latest=$$(docker images --format '{{.Tag}}' $$g 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$$' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1); \
	  fi; \
	  if [ -z "$$old" ]; then echo "!! no $$var pin found in Makefile — NOT bumped"; unread="$$unread $$g"; continue; fi; \
	  if [ -z "$$latest" ]; then echo "!! could not read $$src — $$var left at $$old"; unread="$$unread $$g"; continue; fi; \
	  checked=1; \
	  tmp=$$(mktemp ./.guard-upgrade.XXXXXX) && cp -p Makefile "$$tmp" && sed -E "s|^($$var[[:space:]]*:=[[:space:]]*).*|\\1$$latest|" Makefile > "$$tmp" && mv -f "$$tmp" Makefile; rc=$$?; \
	  if [ "$$rc" != 0 ]; then rm -f "$$tmp"; echo "!! could not rewrite Makefile (it is unchanged) — $$var NOT bumped"; exit 1; fi; \
	  new=$$(sed -n -E "s/^$$var[[:space:]]*:=[[:space:]]*//p" Makefile); \
	  if [ "$$new" != "$$latest" ]; then echo "!! $$var did NOT change (still $$new)"; exit 1; fi; \
	  if [ "$$old" != "$$latest" ]; then echo "$$var $$old -> $$latest"; bumped=1; fi; \
	  [ "$$g" = luxarch ] && [ "$$old" != "$$latest" ] && docker run --rm -v '$(subst ','\'',$(CURDIR))':/repo $$img:$$latest --new-rules --since $$old || true; \
	done; \
	if [ -n "$$bumped" ]; then echo "pins bumped — re-run make check"; fi; \
	if [ -z "$$checked" ]; then echo "!! could not read any guard's latest (the registry, or with REGISTRY empty this machine's released images) — NO pin was checked; currency NOT established"; exit 1; fi; \
	if [ -n "$$unread" ]; then echo "!! NOT checked:$$unread (no pin, or its latest could not be read) — currency NOT established"; exit 1; fi; \
	if [ -z "$$bumped" ]; then echo "all pins already at latest"; fi

help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"; printf "\nbrother_ql — make targets\n"} \
	  /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) } \
	  /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo

.PHONY: onboard-check onboard-guards honest lint mypy arch audit audit-lock format test release release-reds build build-lock build-pins status guard-version-check guard-upgrade help
