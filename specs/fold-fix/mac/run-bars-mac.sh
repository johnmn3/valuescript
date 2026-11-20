#!/usr/bin/env bash
# run-bars-mac.sh — the four 1BRC bars for ValueScript, on John's Apple Silicon Mac.
#
# First run (the repos are private; git must already be able to see johnmn3/valuescript):
#   git clone --single-branch --branch grok/1brc-fold-fix \
#     https://github.com/johnmn3/valuescript.git ~/1brc-vs \
#     && bash ~/1brc-vs/specs/fold-fix/mac/run-bars-mac.sh
# Later runs (clone already at ~/1brc-vs): fetch the updated script, then re-run; never pushes.
#   git -C ~/1brc-vs fetch origin grok/1brc-fold-fix && git -C ~/1brc-vs merge --ff-only origin/grok/1brc-fold-fix \
#     && bash ~/1brc-vs/specs/fold-fix/mac/run-bars-mac.sh
#   SKIP_CALM=1 REPS=5 VS_BENCH=/path/to/official/inputs bash ~/1brc-vs/specs/fold-fix/mac/run-bars-mac.sh
#   ROWS=1e9 bash ~/1brc-vs/specs/fold-fix/mac/run-bars-mac.sh   # 1B-row streaming vanilla + cfast (needs ≥20 GB free)
#   WORKERS="1 4" ROWS=1e9 bash ...                            # default WORKERS is 1 4 8 10
#   VS_PAIR_DIR=$HOME/1brc-vs/specs/fold-fix/pair10c/pair bash ...  # default pair is pair11
#   bash ... --dry-run      # prereqs and plan only
#   bash ... --self-test    # shims, seeded-input pins, cfast smoke (safe on Linux too)
#
# Bars, each with the program's output hash equal to this machine's cfast on the same file:
#   1  vanilla <=113 ns/row at 1 worker and <=30 at 4 workers
#   2  vanilla fold-ms <= 1.1x bench_stream workers-ms
#   3  C parity at 5M+ (m5 vanilla <= 1.1x cfast)
#   4  past C cold, with content-addressed repeats
#
# Python/wasmtime is provisioned, not hinted: the ctime4 run-ctime5-mac.sh pattern
# (a venv in the work dir + pip install wasmtime; Mac r3, 2026-11-14) plus
# ladder-mac.sh's PATH prepend so pair7-ladder's python3, python3 -I, and env -i
# all resolve to it. wasmtime==45.0.0 supports Python >= 3.9 (Apple 3.9.6 is fine).
# Existing working interpreters (including ~/1brc-jobs/repro-pair6-mac/tree/vs/.venv)
# are reused when they already import wasmtime.
#
# wabt is pinned to 1.0.39 (the box's wasm2wat / the official GitHub release).
# John's stock wasm2wat 1.0.42 no longer accepts --enable-exceptions (exceptions
# are on by default there; the flag is --disable-exceptions) and exits 1, which
# is the TRANSFORM failure. The official 1.0.39 tarball is installed into
# $VS_WORK/tools and prepended to PATH, then preflighted with transform.py's flags.
#
# Env: VS_HOME (~ /1brc-vs)  VS_WORK (~ /1brc-jobs/mac-bars)  VS_BENCH  VS_PAIR_DIR
#      VS_REPO  VS_BRANCH  VS_PYTHON  REPS (3)  CALM_LOAD (max(3, 0.5*ncpu))  CALM_WAIT (2700)  SKIP_CALM=1
#      ROWS=1e9  (seeded 1B-row file + streaming vanilla + cfast, WORKERS best-of-REPS)
#      WORKERS  (default: 1 4 8 10 — 8- and 10-worker rows for a 10-core M5)
#      VS_PAIR_DIR  (default: banked pair11 in this repo, else pair10c, else pair 9 artifacts)
set -euo pipefail

VS_HOME=${VS_HOME:-$HOME/1brc-vs}
VS_WORK=${VS_WORK:-$HOME/1brc-jobs/mac-bars}
VS_REPO=${VS_REPO:-https://github.com/johnmn3/valuescript}
VS_BRANCH=${VS_BRANCH:-grok/1brc-fold-fix}
ART_REPO=${ART_REPO:-https://github.com/johnmn3/atom.broker}
ART_BRANCH=${ART_BRANCH:-claude/upbeat-fermi-4xc6x4}
REPS=${REPS:-3}
WORKERS=${WORKERS:-1 4 8 10}
CALM_WAIT=${CALM_WAIT:-2700}
PFX=${PFX:-9}
# Box pin: wasm2wat 1.0.39 (official release; byte-identical to the box's /home/box/.local/bin/wasm2wat).
WABT_VER=1.0.39
WABT_SHA_LINUX_X64=1df1254b6639f5f1f89665907ee8cd0cd30114f40483515e583cccb86240840f
WABT_SHA_MACOS_ARM64=168a83f22125a77d96ecb230341ed0e2b06b970aadb57eb89d2ed06f9b7f8aca
WABT_REL=https://github.com/WebAssembly/wabt/releases/download/${WABT_VER}

# Official box pins (generate.js is unseeded and cannot remake these). Prefer $VS_BENCH.
PIN_OFF_V=384cedfea6c567e34c842c5a7986c7e6298bf535276421b107dee99fce225818
PIN_OFF_M=d28af30855759fd06999d4672ec1b89e1c6c8af2bc4704ab0d85e2f4ae9120c0
# Seeded fallback (seeds 20261115 / 20261116, stations.js + Box-Muller, 407 stations).
PIN_SEED_V=dda738e7d0779be30cf849b222cfafd0e453c8e9e0f84e441ee8b42a083dca32
PIN_SEED_M=9113e71853c589740695a8ba8c175f8b33425d97c222704bcdfbfec08a867b90
SEED_V=20261115
SEED_M=20261116
SEED_1B=20261117
ROWS_1B=1000000000
# ROWS=1e9 or ROWS=1000000000 selects the 1B-row streaming mode.
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"

DRY=0
SELFTEST=0
case "${1:-}" in
  --dry-run) DRY=1;;
  --self-test) SELFTEST=1;;
  --lib) MAC_BARS_LIB=1;;
  -h|--help) sed -n '2,22p' "$0"; exit 0;;
esac

TREE=$VS_WORK/tree
BENCH=$VS_WORK/bench
LOGDIR=$VS_WORK/logs
SHIMS=$VS_WORK/shims
INPUT_KIND=
LAD=
mkdir -p "$VS_WORK/stamps" "$BENCH/bin" "$BENCH/runs" "$LOGDIR" "$SHIMS"
export PAIR7_BENCH=$BENCH VL_RUN_CAP=${VL_RUN_CAP:-600} VL_COMPILE_CAP=${VL_COMPILE_CAP:-900}
export TMPDIR=${TMPDIR:-$VS_WORK/tmp}
mkdir -p "$TMPDIR"

ts() { TZ=America/New_York date '+%I:%M:%S %p ET'; }
stamp() { TZ=America/New_York date '+%Y%m%d-%H%M%S-ET'; }
say() { printf '%s %s\n' "$(ts)" "$*"; }
die() { say "FAIL: $*"; exit 1; }
sha() {
  if [ $# -eq 0 ]; then
    if command -v sha256sum >/dev/null 2>&1; then sha256sum | awk '{print $1}'; else shasum -a 256 | awk '{print $1}'; fi
  else
    if command -v sha256sum >/dev/null 2>&1; then sha256sum < "$1" | awk '{print $1}'; else shasum -a 256 < "$1" | awk '{print $1}'; fi
  fi
}
pin8() { printf '%s' "$1" | cut -c1-8; }

# Sidecar cache key: one sha per input, space-separated. A missing sidecar or a
# mismatch is a miss — never reuse an unkeyed artifact (John's d495a1eb8 run
# rebuilt vans.wasm then reused a pre-fix vans.threads.wasm because transform
# only checked that the file existed).
cache_key() {
  local f s out=""
  for f in "$@"; do
    if [ -s "$f" ]; then s=$(sha "$f"); else s=MISSING; fi
    out="${out:+$out }$s"
  done
  printf '%s\n' "$out"
}
cache_hit() {
  local side=$1; shift
  [ -s "$side" ] || return 1
  [ "$(cat "$side")" = "$(cache_key "$@")" ]
}
cache_write() {
  local side=$1; shift
  cache_key "$@" > "$side"
}

load1() {
  if [ -z "${FORCE_DARWIN:-}" ] && [ -f /proc/loadavg ]; then cut -d' ' -f1 /proc/loadavg
  else sysctl -n vm.loadavg 2>/dev/null | awk '{print $2}'; fi
}
ncpu() {
  if [ -z "${FORCE_DARWIN:-}" ] && command -v nproc >/dev/null 2>&1; then nproc
  else sysctl -n hw.ncpu 2>/dev/null || sysctl -n hw.logicalcpu 2>/dev/null || echo 1; fi
}
# Mac-only threshold. The Linux box gate (pair9/calm-gate.sh) still uses CALM_MAX:-3.
# Default max(3, 0.5*ncpu) so a 10-core M5 whose idle load1 sits at 3.3-3.8 can pass; override with CALM_LOAD.
if [ -z "${CALM_LOAD:-}" ]; then
  CALM_LOAD=$(awk -v n="$(ncpu)" 'BEGIN{t=0.5*n; if (t<3) t=3; print t}')
fi

install_shims() {
  # GNU -> BSD translations used by vs-wasm-leg, pair7-ladder.sh (stat -c, timeout, sha256sum, nproc).
  cat > "$SHIMS/stat" <<'SH'
#!/usr/bin/env bash
Lflag=""; fmt=""; files=()
while [ $# -gt 0 ]; do case "$1" in
  -L) Lflag="-L"; shift;;
  -c|--format) fmt=$2; shift 2;;
  --) shift;;
  *) files+=("$1"); shift;;
esac; done
if [ -n "$fmt" ]; then
  bsd=$(printf '%s' "$fmt" | sed -e 's/%.9Y/%m/g' -e 's/%Y/%m/g' -e 's/%y/%m/g' -e 's/%n/%N/g' -e 's/%s/%z/g')
  exec /usr/bin/stat $Lflag -f "$bsd" "${files[@]}"
fi
exec /usr/bin/stat "$@"
SH
  # Do not poll with sleep 1: that added a ~1s floor to every ROW wall, cfast included.
  # fork/waitpid + setitimer, exit 124 on expiry. If TIMEOUT_WALL_FILE is set, write the
  # child's monotonic seconds (not including this interpreter's startup).
  cat > "$SHIMS/timeout" <<'SH'
#!/usr/bin/env python3
import os, sys, signal, time, errno

args = sys.argv[1:]
if args and args[0] == "-k":
    args = args[2:]
while args and args[0].startswith("--"):
    args = args[1:]
if len(args) < 2:
    sys.stderr.write("timeout: usage: timeout SECONDS COMMAND [ARGS]\n")
    sys.exit(125)
try:
    secs = float(args[0])
except ValueError:
    sys.stderr.write("timeout: invalid duration '%s'\n" % args[0])
    sys.exit(125)
cmd = args[1:]

def write_wall(t0):
    path = os.environ.get("TIMEOUT_WALL_FILE") or ""
    if not path:
        return
    try:
        with open(path, "w") as f:
            f.write("%.6f\n" % (time.monotonic() - t0))
    except OSError:
        pass

t0 = time.monotonic()
pid = os.fork()
if pid == 0:
    try:
        os.execvp(cmd[0], cmd)
    except OSError:
        os._exit(127)

stage = [0]
def on_alrm(signum, frame):
    if stage[0] == 0:
        stage[0] = 1
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
        signal.setitimer(signal.ITIMER_REAL, 3)
    else:
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass

signal.signal(signal.SIGALRM, on_alrm)
if secs > 0:
    signal.setitimer(signal.ITIMER_REAL, secs)
else:
    on_alrm(signal.SIGALRM, None)

while True:
    try:
        _wpid, status = os.waitpid(pid, 0)
        break
    except OSError as e:
        if e.errno == errno.EINTR:
            continue
        write_wall(t0)
        raise
signal.setitimer(signal.ITIMER_REAL, 0)
write_wall(t0)
if stage[0]:
    sys.exit(124)
if os.WIFEXITED(status):
    sys.exit(os.WEXITSTATUS(status))
if os.WIFSIGNALED(status):
    sys.exit(128 + os.WTERMSIG(status))
sys.exit(1)
SH
  cat > "$SHIMS/sha256sum" <<'SH'
#!/usr/bin/env bash
if ! command -v shasum >/dev/null 2>&1; then exec /usr/bin/sha256sum "$@"; fi
if [ "${1:-}" = "-c" ] || [ "${1:-}" = "--check" ]; then exec shasum -a 256 "$@"; fi
digest() { shasum -a 256 "$@" | awk '{print $1}'; }
if [ $# -eq 0 ] || [ "${1:-}" = "-" ]; then printf '%s  -\n' "$(digest)"; exit 0; fi
ec=0
for f in "$@"; do
  if [ "$f" = "-" ]; then printf '%s  -\n' "$(digest)"; continue; fi
  if [ ! -f "$f" ]; then echo "sha256sum: $f: No such file or directory" >&2; ec=1; continue; fi
  printf '%s  %s\n' "$(digest "$f")" "$f"
done
exit $ec
SH
  cat > "$SHIMS/nproc" <<'SH'
#!/usr/bin/env bash
sysctl -n hw.ncpu 2>/dev/null || sysctl -n hw.logicalcpu 2>/dev/null || echo 1
SH
  chmod +x "$SHIMS"/stat "$SHIMS"/timeout "$SHIMS"/sha256sum "$SHIMS"/nproc
  export PATH="$SHIMS:$PATH"
  say "shims: stat/timeout/sha256sum/nproc at $SHIMS"
}

# Select a Python that can `import wasmtime`, or build $VS_WORK/venv and pip-install
# wasmtime==45.0.0 there. Pattern: ctime4/run-ctime5-mac.sh (venv in the work dir)
# + ladder-mac.sh (venv bin first on PATH so pair7-ladder's python3 / python3 -I /
# env -i all resolve to it). Never stop just to print a pip hint.
py_wasmtime_ok() { "$1" -c "import wasmtime; from wasmtime import SharedMemory" >/dev/null 2>&1; }

ensure_python() {
  local p resolved base venv=$VS_WORK/venv ver
  PY=""
  mkdir -p "$VS_WORK"
  for p in ${VS_PYTHON:+"$VS_PYTHON"} \
           "$venv/bin/python3" \
           "$HOME/1brc-jobs/repro-pair6-mac/tree/vs/.venv/bin/python3" \
           "$HOME/pair6-src/vs/.venv/bin/python3" \
           /opt/homebrew/bin/python3 /usr/local/bin/python3 \
           python3.13 python3.12 python3.11 python3.10 python3.9 python3; do
    [ -n "$p" ] || continue
    if [ -x "$p" ]; then resolved=$p
    elif command -v "$p" >/dev/null 2>&1; then resolved=$(command -v "$p")
    else continue
    fi
    if py_wasmtime_ok "$resolved"; then
      PY=$resolved
      say "python: $PY already imports wasmtime"
      break
    fi
  done
  if [ -z "$PY" ]; then
    base=""
    for p in /opt/homebrew/bin/python3 /usr/local/bin/python3 \
             python3.13 python3.12 python3.11 python3.10 python3.9 python3; do
      command -v "$p" >/dev/null 2>&1 || continue
      resolved=$(command -v "$p")
      if "$resolved" -c "import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)" 2>/dev/null; then
        base=$resolved; break
      fi
    done
    [ -n "$base" ] || die "no python3 >= 3.9 found (wasmtime==45.0.0 requires it)"
    if [ $DRY -eq 1 ]; then
      say "would build venv at $venv from $base ($($base --version 2>&1)) and pip install wasmtime==45.0.0"
      PY=$base
    else
      say "python wasmtime module missing; building venv at $venv from $base ($($base --version 2>&1))"
      "$base" -m venv "$venv" || die "venv creation failed at $venv"
      if ! "$venv/bin/python3" -m pip --version >/dev/null 2>&1; then
        "$venv/bin/python3" -m ensurepip --upgrade || die "ensurepip failed in $venv"
      fi
      "$venv/bin/python3" -m pip install -q "wasmtime==45.0.0" || die "pip install wasmtime==45.0.0 failed"
      py_wasmtime_ok "$venv/bin/python3" || die "venv wasmtime still unimportable after pip install"
      PY="$venv/bin/python3"
      say "python wasmtime module: installed wasmtime==45.0.0 in $venv"
    fi
  fi
  local pydir
  pydir=$(cd "$(dirname "$PY")" && pwd)
  export PATH="$pydir:$PATH"
  ver=$("$PY" -c "import importlib.metadata as m; print(m.version('wasmtime'))" 2>/dev/null || echo present)
  say "python $($PY --version 2>&1) at $PY; wasmtime-py $ver"
}

# Official wabt 1.0.39 into $VS_WORK/tools, first on PATH. 1.0.42 (John's Mac) rejects
# --enable-exceptions, which transform.py always passes; the disassemble then exits 1.
ensure_wabt() {
  local os arch pkg sha dest bindir tarball gotver tmp
  os=$(uname -s); arch=$(uname -m)
  case "$os-$arch" in
    Darwin-arm64) pkg=wabt-${WABT_VER}-macos-arm64.tar.gz; sha=$WABT_SHA_MACOS_ARM64 ;;
    Linux-x86_64|Linux-amd64) pkg=wabt-${WABT_VER}-linux-x64.tar.gz; sha=$WABT_SHA_LINUX_X64 ;;
    *) die "no official wabt ${WABT_VER} tarball for $os $arch (need macOS arm64 or Linux x64)" ;;
  esac
  dest=$VS_WORK/tools
  bindir=$dest/wabt-${WABT_VER}/bin
  mkdir -p "$dest"
  if [ -x "$bindir/wasm2wat" ] && [ "$( "$bindir/wasm2wat" --version 2>/dev/null )" = "$WABT_VER" ]; then
    say "wabt ${WABT_VER} already at $bindir"
  elif [ $DRY -eq 1 ]; then
    say "would download official $pkg into $dest and preflight transform.py flags"
    return 0
  else
    tarball=$dest/$pkg
    say "download official wabt ${WABT_VER}: $WABT_REL/$pkg"
    curl -fsSL -o "$tarball" "$WABT_REL/$pkg" || die "failed to download $WABT_REL/$pkg"
    got=$(sha "$tarball")
    [ "$got" = "$sha" ] || die "wabt tarball sha mismatch want $(pin8 "$sha") got $(pin8 "$got")"
    tar -xzf "$tarball" -C "$dest"
    [ -x "$bindir/wasm2wat" ] || die "tarball did not contain $bindir/wasm2wat"
  fi
  export PATH="$bindir:$PATH"
  gotver=$(command -v wasm2wat >/dev/null && wasm2wat --version 2>/dev/null || echo missing)
  [ "$gotver" = "$WABT_VER" ] || die "wasm2wat on PATH is '$gotver' at $(command -v wasm2wat 2>/dev/null), want $WABT_VER (1.0.42 rejects --enable-exceptions)"
  tmp=$dest/wabt-preflight
  mkdir -p "$tmp"
  printf '\000asm\001\000\000\000' > "$tmp/empty.wasm"
  if ! wasm2wat --enable-threads --enable-exceptions --no-debug-names "$tmp/empty.wasm" -o "$tmp/empty.wat" 2>"$tmp/wasm2wat.err"; then
    say "wasm2wat preflight stderr:"; cat "$tmp/wasm2wat.err"
    die "wasm2wat $gotver rejected transform.py flags --enable-threads --enable-exceptions --no-debug-names"
  fi
  printf '(module)\n' > "$tmp/mod.wat"
  if ! wat2wasm --enable-threads --enable-exceptions "$tmp/mod.wat" -o "$tmp/mod.wasm" 2>"$tmp/wat2wasm.err"; then
    say "wat2wasm preflight stderr:"; cat "$tmp/wat2wasm.err"
    die "wat2wasm $gotver rejected transform.py flags --enable-threads --enable-exceptions"
  fi
  command -v wasm-objdump >/dev/null || say "WARN: wasm-objdump not on PATH (transform falls back to assuming no active data)"
  say "wabt $gotver at $bindir (wasm2wat/wat2wasm flags preflight ok; wasm-objdump=$(command -v wasm-objdump >/dev/null && echo ok || echo absent))"
}

prereq() {
  local miss=0
  hint() { say "  install: $1"; miss=1; }
  command -v git >/dev/null || hint "xcode-select --install   (or brew install git)"
  command -v python3 >/dev/null || hint "brew install python"
  command -v node >/dev/null || hint "brew install node"
  if ! command -v clang >/dev/null && ! command -v cc >/dev/null; then hint "xcode-select --install   (clang for cfast)"; fi
  if ! command -v wasmtime >/dev/null; then hint "brew install wasmtime    (CLI; vs compile uses it)  — or: curl https://wasmtime.dev/install.sh -sSf | bash"; fi
  if ! command -v sha256sum >/dev/null && ! command -v shasum >/dev/null; then hint "shasum (macOS) or sha256sum"; fi
  local free_k; free_k=$(df -k "$HOME" | awk 'END{print $4}')
  [ "${free_k:-0}" -ge 2000000 ] || say "WARN: ${free_k}K free in HOME; 2GB is a comfortable floor (repo + pair 9 + 75MB inputs)"
  command -v git >/dev/null && say "git $(git --version | awk '{print $3}')"
  command -v python3 >/dev/null && say "python3 $(python3 -c 'import sys; print(".".join(map(str,sys.version_info[:3])))') ($(command -v python3))"
  command -v node >/dev/null && say "node $(node --version 2>/dev/null)"
  command -v wasmtime >/dev/null && say "wasmtime CLI $(wasmtime --version 2>/dev/null | head -1)"
  if command -v python3 >/dev/null && python3 -c 'import wasmtime' 2>/dev/null; then
    python3 -c 'import importlib.metadata as m; print("wasmtime py", m.version("wasmtime"))' 2>/dev/null || true
  fi
  say "host: $(uname -s) $(uname -m) ncpu=$(ncpu) load1=$(load1 2>/dev/null || echo '?')"
  [ $miss -eq 0 ] || die "missing prerequisites (install the hints above, then re-run)"
}

sync_repo() {
  if [ ! -d "$VS_HOME/.git" ]; then
    [ $DRY -eq 1 ] && { say "would clone $VS_REPO ($VS_BRANCH) -> $VS_HOME"; return 0; }
    say "clone $VS_REPO ($VS_BRANCH) -> $VS_HOME"
    mkdir -p "$(dirname "$VS_HOME")"
    git clone --single-branch --branch "$VS_BRANCH" "$VS_REPO" "$VS_HOME" \
      || die "git clone failed (private repo: you need access to $VS_REPO)"
  else
    [ $DRY -eq 1 ] && { say "would fetch + ff-only $VS_BRANCH in $VS_HOME"; return 0; }
    say "fetch + ff-only $VS_BRANCH in $VS_HOME"
    git -C "$VS_HOME" fetch --prune origin "$VS_BRANCH" || die "git fetch failed"
    local cur; cur=$(git -C "$VS_HOME" rev-parse --abbrev-ref HEAD)
    if [ "$cur" != "$VS_BRANCH" ]; then
      git -C "$VS_HOME" checkout "$VS_BRANCH" || die "cannot checkout $VS_BRANCH (uncommitted changes?)"
    fi
    git -C "$VS_HOME" merge --ff-only "origin/$VS_BRANCH" \
      || die "refusing to move $VS_BRANCH: not a fast-forward (local commits or divergence). I will not reset or force-push."
  fi
  say "repo HEAD $(git -C "$VS_HOME" rev-parse --short=12 HEAD) $VS_HOME"
}

sync_tree() {
  [ $DRY -eq 1 ] && return 0
  if [ ! -d "$TREE/.git" ]; then
    git clone --reference "$VS_HOME" --branch "$VS_BRANCH" "$VS_HOME" "$TREE"
  else
    git -C "$TREE" fetch "$VS_HOME" "$VS_BRANCH"
    git -C "$TREE" checkout -q --detach FETCH_HEAD
  fi
  say "work tree $(git -C "$TREE" rev-parse --short=12 HEAD) $TREE"
}

install_pair() {
  local src=${VS_PAIR_DIR:-} k=$TREE/src/vs/kernel/wasm f got h
  [ $DRY -eq 1 ] && { say "pair: VS_PAIR_DIR or banked pair11, else pair10c, else atom.broker pair 9"; return 0; }
  if [ -z "$src" ]; then
    for cand in \
        "$VS_HOME/specs/fold-fix/pair11/pair" "$TREE/specs/fold-fix/pair11/pair" \
        "$VS_HOME/specs/fold-fix/pair10c/pair" "$TREE/specs/fold-fix/pair10c/pair"; do
      if [ -s "$cand/valuescript.wasm" ] && [ -s "$cand/valuescript-core.wasm" ] && [ -s "$cand/kernel.wasm" ]; then
        src=$cand
        if [[ "$src" == *pair11* ]]; then
          say "pair: using banked pair11 at $src"
        else
          say "pair: using banked pair10c at $src"
        fi
        break
      fi
    done
  fi
  if [ -z "$src" ]; then
    src=$VS_WORK/artifacts/pair9
    if [ ! -s "$src/valuescript.wasm" ]; then
      say "fetch pair 9 artifacts from $ART_REPO ($ART_BRANCH)"
      local ab=$VS_WORK/artifacts/atom.broker
      if [ ! -d "$ab/.git" ]; then
        git clone --depth 1 --filter=blob:none --sparse --branch "$ART_BRANCH" "$ART_REPO" "$ab" \
          || die "cannot clone $ART_REPO (needed for banked pair 9 wasm; not committed on valuescript)"
      fi
      # Cone-mode sparse-checkout (git 2.25+, default on 2.54) accepts directories
      # only. Listing MANIFEST.sha256 made 2.54 die: "is not a directory; rerun
      # with --skip-checks". Checkout the pair9 directory (pair/ + MANIFEST).
      git -C "$ab" sparse-checkout set --cone specs/fold-fix/pair9 \
        || git -C "$ab" sparse-checkout set specs/fold-fix/pair9 \
        || die "sparse-checkout of specs/fold-fix/pair9 failed"
      if [ ! -d "$ab/specs/fold-fix/pair9/pair" ]; then
        git -C "$ab" checkout "$ART_BRANCH" -- specs/fold-fix/pair9 \
          || die "cannot materialize specs/fold-fix/pair9 from $ART_REPO"
      fi
      mkdir -p "$src"
      cp -R "$ab/specs/fold-fix/pair9/pair/." "$src/"
      [ -f "$ab/specs/fold-fix/pair9/MANIFEST.sha256" ] && cp "$ab/specs/fold-fix/pair9/MANIFEST.sha256" "$src/MANIFEST.sha256"
    fi
    if [ -f "$src/MANIFEST.sha256" ]; then
      while read -r h f; do
        [ -z "${h:-}" ] && continue
        case "$f" in */*) f=${f##*/};; esac
        [ -f "$src/$f" ] || continue
        got=$(sha "$src/$f")
        [ "$got" = "$h" ] || die "pair artifact $f pin mismatch want $(pin8 "$h") got $(pin8 "$got")"
      done < "$src/MANIFEST.sha256"
    fi
  fi
  if [ ! -s "$src/valuescript.wasm" ] || [ ! -s "$src/valuescript-core.wasm" ] || [ ! -s "$src/kernel.wasm" ]; then
    die "pair dir $src is missing valuescript.wasm / valuescript-core.wasm / kernel.wasm (set VS_PAIR_DIR)"
  fi
  mkdir -p "$k"
  for f in $PAIR_FILES kernel.wasm runtime.wasm; do
    [ -e "$src/$f" ] || continue
    cp -a "$src/$f" "$k/$f"
  done
  say "pair builder=$(pin8 "$(sha "$k/valuescript.wasm")") core=$(pin8 "$(sha "$k/valuescript-core.wasm")") kernel=$(pin8 "$(sha "$k/kernel.wasm")")"
}

build_cfast() {
  local src=$VS_HOME/bench/1brc/cfast.c out=$BENCH/cfast wrk=$VS_WORK/cfast.c sm=$VS_WORK/cfast-smoke.txt cc
  [ $DRY -eq 1 ] && { say "cfast: clang -O3 -pthread $src -> $out (Linux pin 6d35feb5 will not be used)"; return 0; }
  [ -f "$src" ] || src=$TREE/bench/1brc/cfast.c
  [ -f "$src" ] || die "cfast.c not found"
  # Portable mmap slack: macOS may refuse a file mapping that extends a full page past EOF.
  python3 - "$src" "$wrk" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
t = open(src).read()
old = """  char *buf = mmap(NULL, len + 4096, PROT_READ, MAP_PRIVATE, fd, 0);
  if (buf == MAP_FAILED) { perror("mmap"); return 1; }
  if ((len & 4095) == 0) mmap(buf + len, 4096, PROT_READ, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0);"""
new = """  char *buf = mmap(NULL, len + 4096, PROT_READ, MAP_PRIVATE, fd, 0);
  if (buf == MAP_FAILED) {
    size_t flen = (len + 4095) & ~(size_t)4095; if (!flen) flen = 4096;
    buf = mmap(NULL, flen + 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (buf == MAP_FAILED) { perror("mmap"); return 1; }
    if (lseek(fd, 0, SEEK_SET) != 0) { perror("lseek"); return 1; }
    { size_t off = 0; while (off < len) { size_t ch = len - off; if (ch > ((size_t)1 << 30)) ch = (size_t)1 << 30;
      ssize_t n = read(fd, buf + off, ch); if (n <= 0) { perror("read"); return 1; } off += (size_t)n; } }
  } else if ((len & 4095) == 0) {
    mmap(buf + len, 4096, PROT_READ, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0);
  }"""
if old not in t:
    sys.exit("cfast.c mmap block not found; source moved?")
open(dst, "w").write(t.replace(old, new, 1))
PY
  cc=$(command -v clang || command -v cc)
  if [ -x "$out" ] && cache_hit "$out.key" "$wrk" "$cc"; then
    say "reuse $out ($(pin8 "$(sha "$out")") ; not the Linux 6d35feb5 pin)"
    return 0
  fi
  if [ -x "$out" ]; then
    say "stale or unkeyed $out; rebuilding cfast"
  fi
  "$cc" -O3 -pthread -o "$out" "$wrk" || die "cfast compile failed"
  printf 'Hamburg;12.0\nBulawayo;8.9\n' > "$sm"
  "$out" "$sm" --workers 1 >/dev/null || die "cfast smoke run failed"
  cache_write "$out.key" "$wrk" "$cc"
  say "cfast built with $cc -O3 -pthread ($(pin8 "$(sha "$out")") ; not the Linux 6d35feb5 pin)"
}

generate_seeded() {
  local stations=$1 vpath=$2 mpath=$3
  python3 - "$stations" "$vpath" "$mpath" "$SEED_V" "$SEED_M" <<'PY'
import math, random, re, sys
stations_js, vpath, mpath, seed_v, seed_m = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
src = open(stations_js, encoding="utf-8").read()
stations = [(m.group(1).replace("\\'", "'"), float(m.group(2)))
            for m in re.finditer(r"\{name:'((?:\\'|[^'])*)',meanTemp:(-?\d+\.?\d*)\}", src)]
if len(stations) < 400:
    sys.exit("stations.js parsed %d rows, expected ~407" % len(stations))
def write(path, rows, seed):
    rng = random.Random(seed)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        buf = []
        for _ in range(rows):
            name, mean = stations[rng.randrange(len(stations))]
            u1 = rng.random()
            while u1 == 0.0:
                u1 = rng.random()
            u2 = rng.random()
            z = math.sqrt(-2.0 * math.log(u1)) * math.cos(2.0 * math.pi * u2)
            t = max(-99.9, min(99.9, mean + 10.0 * z))
            t = round(t * 10) / 10.0
            buf.append("%s;%.1f\n" % (name, t))
            if len(buf) >= 20000:
                f.write("".join(buf)); buf.clear()
        if buf:
            f.write("".join(buf))
write(vpath, 500000, seed_v)
write(mpath, 5000000, seed_m)
PY
}

# One seeded 1BRC file of N rows (same Box-Muller / stations.js rule as generate_seeded).
generate_seeded_n() {
  local stations=$1 path=$2 rows=$3 seed=$4
  python3 - "$stations" "$path" "$rows" "$seed" <<'PY'
import math, random, re, sys, os
stations_js, path, rows, seed = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
src = open(stations_js, encoding="utf-8").read()
stations = [(m.group(1).replace("\\'", "'"), float(m.group(2)))
            for m in re.finditer(r"\{name:'((?:\\'|[^'])*)',meanTemp:(-?\d+\.?\d*)\}", src)]
if len(stations) < 400:
    sys.exit("stations.js parsed %d rows, expected ~407" % len(stations))
tmp = path + ".part"
rng = random.Random(seed)
with open(tmp, "w", encoding="utf-8", newline="\n") as f:
    buf = []
    for i in range(rows):
        name, mean = stations[rng.randrange(len(stations))]
        u1 = rng.random()
        while u1 == 0.0:
            u1 = rng.random()
        u2 = rng.random()
        z = math.sqrt(-2.0 * math.log(u1)) * math.cos(2.0 * math.pi * u2)
        t = max(-99.9, min(99.9, mean + 10.0 * z))
        t = round(t * 10) / 10.0
        buf.append("%s;%.1f\n" % (name, t))
        if len(buf) >= 20000:
            f.write("".join(buf)); buf.clear()
        if i and i % 10000000 == 0:
            sys.stderr.write("generated %d / %d rows\n" % (i, rows))
    if buf:
        f.write("".join(buf))
os.rename(tmp, path)
PY
}

rows_1e9() {
  case "${ROWS:-}" in
    1e9|1E9|1000000000) return 0 ;;
    *) return 1 ;;
  esac
}

# Seeded 1B-row file once into $BENCH/v1e9.txt. Refuses to start without ≥20 GB free.
ensure_1e9() {
  local path=$BENCH/v1e9.txt avail n stations
  avail=$(df -k "$BENCH" | awk 'NR==2{print $4}')
  if [ "${avail:-0}" -lt 20971520 ]; then
    die "ROWS=1e9 needs ≥20 GB free on the filesystem of $BENCH; have ${avail:-0}K"
  fi
  local key=$path.key want bytes
  if [ -f "$path" ] && [ ! -L "$path" ]; then
    n=$(wc -l < "$path" | tr -d " ")
    bytes=$(wc -c < "$path" | tr -d " ")
    want="rows=$ROWS_1B seed=$SEED_1B bytes=$bytes"
    if [ "$n" = "$ROWS_1B" ]; then
      if [ -s "$key" ]; then
        if [ "$(cat "$key")" = "$want" ]; then
          say "reuse $path ($n rows, $bytes bytes, seed $SEED_1B)"
          return 0
        fi
        die "existing $path key mismatch (want $want, have $(cat "$key"); move or delete $path and $key to regenerate)"
      fi
      # Legacy unkeyed file with the right row count: accept once and write the key.
      printf "%s\n" "$want" > "$key"
      say "reuse $path ($n rows, $bytes bytes, seed $SEED_1B; wrote cache key)"
      return 0
    fi
    die "existing $path has $n rows, want $ROWS_1B (move or delete it)"
  fi
  stations=$VS_HOME/bench/1brc/stations.js
  [ -f "$stations" ] || stations=$TREE/bench/1brc/stations.js
  [ -f "$stations" ] || die "stations.js not found"
  say "generate seeded $ROWS_1B-row file at $path (seed $SEED_1B; ~14 GB; may take a while)"
  generate_seeded_n "$stations" "$path" "$ROWS_1B" "$SEED_1B"
  n=$(wc -l < "$path" | tr -d " ")
  [ "$n" = "$ROWS_1B" ] || die "generated $path has $n rows, want $ROWS_1B"
  bytes=$(wc -c < "$path" | tr -d " ")
  printf "%s\n" "rows=$ROWS_1B seed=$SEED_1B bytes=$bytes" > "$key"
  say "generated $path rows=$n bytes=$bytes sha=$(pin8 "$(sha "$path")") seed=$SEED_1B"
}


write_inputs() {
  local v=$BENCH/v500k.txt m=$BENCH/m5.txt kind="" hv hm lv lm
  [ $DRY -eq 1 ] && { say "inputs: official pins v500k $(pin8 "$PIN_OFF_V") m5 $(pin8 "$PIN_OFF_M") if VS_BENCH is set; else seeded $(pin8 "$PIN_SEED_V") / $(pin8 "$PIN_SEED_M")"; return 0; }
  # Real files only (a symlink can leave the wasi preopen and fail with errno 63).
  for f in v500k.txt m5.txt; do [ -L "$BENCH/$f" ] && rm -f "$BENCH/$f"; done
  try_copy() {
    local dir=$1 hv hm
    [ -f "$dir/v500k.txt" ] && [ -f "$dir/m5.txt" ] || return 1
    if [ -L "$dir/v500k.txt" ] || [ -L "$dir/m5.txt" ]; then return 1; fi
    hv=$(sha "$dir/v500k.txt"); hm=$(sha "$dir/m5.txt")
    if [ "$hv" = "$PIN_OFF_V" ] && [ "$hm" = "$PIN_OFF_M" ]; then kind=official
    elif [ "$hv" = "$PIN_SEED_V" ] && [ "$hm" = "$PIN_SEED_M" ]; then kind=seeded
    else return 1; fi
    if [ "$dir" != "$BENCH" ]; then
      ln "$dir/v500k.txt" "$v" 2>/dev/null || cp -p "$dir/v500k.txt" "$v"
      ln "$dir/m5.txt" "$m" 2>/dev/null || cp -p "$dir/m5.txt" "$m"
    fi
    return 0
  }
  if [ -f "$v" ] && [ -f "$m" ] && try_copy "$BENCH"; then
    :
  elif [ -n "${VS_BENCH:-}" ] && try_copy "$VS_BENCH"; then
    :
  else
    say "generate seeded inputs (generate.js is unseeded; official 384cedfe/d28af308 cannot be remade)"
    local stations=$VS_HOME/bench/1brc/stations.js
    [ -f "$stations" ] || stations=$TREE/bench/1brc/stations.js
    [ -f "$stations" ] || die "stations.js not found"
    generate_seeded "$stations" "$v" "$m"
    kind=seeded
  fi
  hv=$(sha "$v"); hm=$(sha "$m")
  if [ "$kind" = official ]; then
    if [ "$hv" != "$PIN_OFF_V" ] || [ "$hm" != "$PIN_OFF_M" ]; then
      die "official input pin drift v500k=$(pin8 "$hv") m5=$(pin8 "$hm")"
    fi
  else
    if [ "$hv" != "$PIN_SEED_V" ] || [ "$hm" != "$PIN_SEED_M" ]; then
      die "seeded input pin drift v500k=$(pin8 "$hv") (want $(pin8 "$PIN_SEED_V")) m5=$(pin8 "$hm") (want $(pin8 "$PIN_SEED_M"))"
    fi
  fi
  lv=$(wc -l < "$v" | tr -d ' '); lm=$(wc -l < "$m" | tr -d ' ')
  if [ "$lv" != 500000 ] || [ "$lm" != 5000000 ]; then
    die "input row counts $lv / $lm, want 500000 / 5000000"
  fi
  INPUT_KIND=$kind
  say "inputs $kind v500k=$(pin8 "$hv") ($lv rows) m5=$(pin8 "$hm") ($lm rows)  [real files]"
}

calm_gate() {
  [ "${SKIP_CALM:-0}" = 1 ] && { say "calm-gate skipped (SKIP_CALM=1)"; return 0; }
  local s=0 w=0 L=99
  say "calm-gate: need load1 < $CALM_LOAD x3, max ${CALM_WAIT}s (now $(load1))"
  while [ $s -lt 3 ]; do
    L=$(load1)
    if awk "BEGIN{exit !($L < $CALM_LOAD)}"; then s=$((s+1)); else s=0; fi
    if [ $s -lt 3 ]; then
      sleep 20; w=$((w+20))
      [ $((w % 300)) -eq 0 ] && say "calm-gate still waiting ${w}s, load1 $L (need < $CALM_LOAD)"
    fi
    [ $w -gt "$CALM_WAIT" ] && { say "calm-gate: NOT calm after ${w}s (load1 $L, need < $CALM_LOAD) — running anyway, load printed per row"; return 1; }
  done
  say "calm-gate: calm after ${w}s (load1 $L, need < $CALM_LOAD)"
  return 0
}

compile_prog() {
  local tag=$1 src=$2 a rc want
  local wasm=$BENCH/bin/$tag.wasm
  local key=$BENCH/bin/$tag.wasm.key
  local legacy=$BENCH/bin/$tag.src.sha256
  local pair=$TREE/src/vs/kernel/wasm/valuescript.wasm
  want=$(cache_key "$src" "$pair")
  # Hit if the new sidecar or the legacy src.sha256 matches. A missing sidecar
  # is a miss, even when $tag.wasm is present (first run after this key was added).
  if [ -s "$wasm" ] && { cache_hit "$key" "$src" "$pair" || { [ -s "$legacy" ] && [ "$(cat "$legacy")" = "$want" ]; }; }; then
    [ -s "$key" ] || printf "%s\n" "$want" > "$key"
    say "reuse $wasm ($(wc -c < "$wasm" | tr -d " ") bytes)"
    return 0
  fi
  say "source or pair changed for $tag (or cache miss); rebuilding wasm"
  # Always drop downstream artifacts when the input wasm is about to be rebuilt.
  rm -f "$wasm" "$BENCH/bin/$tag.threads.wasm" "$BENCH/bin/$tag.threads.wasm.key" \
        "$BENCH/bin/$tag.names" "$legacy" "$key"
  cp "$src" "$BENCH/bin/$tag.vs"
  a=$(python3 -c 'import time; print(time.time())')
  set +e
  ( cd "$TREE" && VS_COMPILE_CACHE=0 timeout "${VL_COMPILE_CAP:-600}" ./bin/vs compile "$BENCH/bin/$tag.vs" -o "$wasm" ) > "$BENCH/runs/build-$tag.log" 2>&1
  rc=$?
  set -e
  say "BUILD $tag compile rc=$rc wall=$(awk -v a="$a" -v b="$(python3 -c 'import time; print(time.time())')" 'BEGIN{printf "%.1f", b-a}')s wasm=$(wc -c < "$wasm" 2>/dev/null | tr -d " ")"
  if [ $rc != 0 ]; then
    say "BUILD failed; $BENCH/runs/build-$tag.log follows:"
    cat "$BENCH/runs/build-$tag.log"
    die "BUILD $tag failed (rc=$rc)"
  fi
  printf "%s\n" "$want" > "$key"
  printf "%s\n" "$want" > "$legacy"
}

transform_prog() {
  local tag=$1 rc
  local log=$BENCH/runs/transform-$tag.log
  local twasm=$BENCH/bin/$tag.threads.wasm
  local key=$BENCH/bin/$tag.threads.wasm.key
  local wasm=$BENCH/bin/$tag.wasm
  local pair=$TREE/src/vs/kernel/wasm/valuescript.wasm
  local xform=$TREE/wasm-threads/transform.py
  local wabtbin
  wabtbin=$(command -v wasm2wat || true)
  [ -s "$wasm" ] || die "TRANSFORM $tag: missing $wasm"
  [ -f "$xform" ] || xform=$VS_HOME/wasm-threads/transform.py
  [ -f "$xform" ] || die "transform.py not found"
  # Key = sha(fresh $tag.wasm) + pair + transform.py (+ wasm2wat when present).
  # A missing key is a miss, so a rebuilt vans.wasm never reuses a stale threads.wasm.
  if [ -s "$twasm" ] && cache_hit "$key" "$wasm" "$pair" "$xform" ${wabtbin:+"$wabtbin"}; then
    say "reuse $twasm"
    return 0
  fi
  if [ -s "$twasm" ]; then
    say "stale or unkeyed $twasm; re-running TRANSFORM $tag"
  fi
  rm -f "$twasm" "$key"
  set +e
  python3 -I "$xform" "$wasm" "$BENCH/bin/$tag.names" "$twasm" > "$log" 2>&1
  rc=$?
  set -e
  say "TRANSFORM $tag rc=$rc threads=$(wc -c < "$twasm" 2>/dev/null | tr -d " ")"
  if [ $rc != 0 ]; then
    say "TRANSFORM failed; $log follows (wasm2wat/wat2wasm stderr included):"
    cat "$log"
    die "TRANSFORM $tag failed (rc=$rc)"
  fi
  cache_write "$key" "$wasm" "$pair" "$xform" ${wabtbin:+"$wabtbin"}
}

build_progs() {
  local lad=$VS_HOME/specs/fold-fix/pair7/pair7-ladder.sh
  [ -f "$lad" ] || lad=$TREE/specs/fold-fix/pair7/pair7-ladder.sh
  [ -f "$lad" ] || die "pair7-ladder.sh not found"
  LAD=$lad
  if rows_1e9; then
    [ $DRY -eq 1 ] && { say "compile vans (vanilla_stream.vs) for ROWS=1e9"; return 0; }
    local src=$TREE/specs/fold-fix/probes/vanilla_stream.vs
    [ -f "$src" ] || src=$VS_HOME/specs/fold-fix/probes/vanilla_stream.vs
    [ -f "$src" ] || die "vanilla_stream.vs not found"
    compile_prog vans "$src"
    transform_prog vans
    return 0
  fi
  [ $DRY -eq 1 ] && { say "compile van$PFX + bs$PFX (reuse $BENCH/bin/*.wasm if present, then transform)"; return 0; }
  compile_prog "van$PFX" "$TREE/specs/fold-fix/probes/vanilla_main.vs"
  transform_prog "van$PFX"
  compile_prog "bs$PFX" "$TREE/bench/1brc/bench_stream.vs"
  transform_prog "bs$PFX"
}

run_bars() {
  if rows_1e9; then
    [ $DRY -eq 1 ] && { say "ROWS=1e9: best-of-$REPS  v1e9  workers=$WORKERS  cfast/vans"; return 0; }
    VL_RUN_CAP=${VL_RUN_CAP:-600}
    export VL_RUN_CAP
    local r w line rows
    for r in $(seq 1 "$REPS"); do
      for w in $WORKERS; do
        say "load1=$(load1) calm_load=$CALM_LOAD rep=$r v1e9 ${w}w"
        VL_REP=$r bash "$LAD" ref "$BENCH/v1e9.txt" "$w" || true
        VL_REP=$r bash "$LAD" run vans "$TREE" "$BENCH/v1e9.txt" "$w" 250000 phases || true
        line=$(grep "ROW vans-" "$LOG" | tail -1 || true)
        rows=$(printf '%s\n' "$line" | sed -n 's/.*MAIN rows \([0-9][0-9]*\).*/\1/p')
        if [ -z "${rows:-}" ] || [ "$rows" != "$ROWS_1B" ]; then
          die "vans MAIN rows ${rows:-missing} != $ROWS_1B (32-bit size/offset truncation or a short read; not a cfast wall sanity failure)"
        fi
      done
    done
    return 0
  fi
  [ $DRY -eq 1 ] && { say "bars: best-of-$REPS  m5+v500k  workers=$WORKERS  cfast/van$PFX/bs$PFX"; return 0; }
  local r d w
  for r in $(seq 1 "$REPS"); do
    for d in m5 v500k; do
      for w in $WORKERS; do
        say "load1=$(load1) calm_load=$CALM_LOAD rep=$r $d ${w}w"
        VL_REP=$r bash "$LAD" ref "$BENCH/$d.txt" "$w" || true
        VL_REP=$r bash "$LAD" run "van$PFX" "$TREE" "$BENCH/$d.txt" "$w" 250000 phases || true
        VL_REP=$r bash "$LAD" run "bs$PFX" "$TREE" "$BENCH/$d.txt" "$w" "$w" 8388608 phases || true
      done
    done
  done
}

summarize() {
  python3 - "$LOG" "$REPS" "${INPUT_KIND:-seeded}" "$WORKERS" "${ROWS:-}" "$ROWS_1B" <<'PY'
import re, sys
log, reps, kind = sys.argv[1], int(sys.argv[2]), sys.argv[3]
workers = [int(x) for x in sys.argv[4].split()] if len(sys.argv) > 4 and sys.argv[4].strip() else [1, 4]
expect_rows = None
if len(sys.argv) > 6 and sys.argv[6].strip():
    expect_rows = int(sys.argv[6])
if len(sys.argv) > 5 and sys.argv[5] in ("1e9", "1000000000"):
    expect_rows = int(sys.argv[6]) if len(sys.argv) > 6 and sys.argv[6].strip() else 1000000000
text = open(log, encoding="utf-8", errors="replace").read()
pat = re.compile(
    r"ROW (?P<tag>van\w+|bs\w+|cfast)-(?P<data>m5|v500k|v1e9)-(?P<w>\d+)w(?:-r(?P<rep>\d+))?"
    r" (?P<body>.*)$", re.M)
rows = []
for m in pat.finditer(text):
    body = m.group("body")
    failed = "FAILED" in body
    def grab(k):
        mm = re.search(r"%s=([^\s]+)" % re.escape(k), body)
        if not mm:
            return None
        return mm.group(1).rstrip("s")
    fold = re.search(r"fold-ms (\d+)", body)
    workers_ms = re.search(r"workers-ms (\d+)", body)
    fmtms = re.search(r"format-ms (\d+)", body)
    wms = re.search(r"wall_ms=(\d+)", body)
    mainr = re.search(r"MAIN rows (\d+)", body)
    ns = grab("ns/row")
    wall = grab("wall")
    rows.append(dict(
        tag=m.group("tag"), data=m.group("data"), w=int(m.group("w")),
        rep=int(m.group("rep") or 1), failed=failed,
        ns=None if failed or ns is None else float(ns),
        wall=None if failed or wall is None else float(wall),
        hash=(grab("hash") or ""),
        fold=int(fold.group(1)) if fold else None,
        workers=int(workers_ms.group(1)) if workers_ms else None,
        format=int(fmtms.group(1)) if fmtms else None,
        wall_ms=int(wms.group(1)) if wms else None,
        main_rows=int(mainr.group(1)) if mainr else None,
    ))

def pick(prefix, data, w, metric, pred=None):
    cand = [r for r in rows
            if r["tag"].startswith(prefix) and r["data"] == data and r["w"] == w
            and not r["failed"] and r[metric] is not None
            and (pred is None or pred(r))]
    if not cand:
        return None
    return min(cand, key=lambda r: r[metric])

def best(prefix, data, w, metric="wall"):
    return pick(prefix, data, w, metric)

def first(prefix, data, w, metric="wall"):
    return pick(prefix, data, w, metric, lambda r: r["rep"] == 1)

def later_best(prefix, data, w, metric="wall"):
    return pick(prefix, data, w, metric, lambda r: r["rep"] > 1)

def hashes_ok(data):
    refs = [r["hash"] for r in rows if r["tag"].startswith("cfast") and r["data"] == data and r["hash"]]
    if not refs:
        return False, "?"
    ref = refs[0]
    bad = [r for r in rows if r["data"] == data and r["hash"] and r["hash"] != ref]
    return (not bad), ref

def fmt_ns(v, cap=None):
    if v is None:
        return "n/a"
    s = "%.0f" % v
    if cap is not None:
        s += " PASS" if v <= cap else " FAIL"
    return s

def fmt_r(r):
    if r is None:
        return "n/a"
    return "%.2fx %s" % (r, "PASS" if r <= 1.1 else "FAIL")

def fmt_c(van, c):
    if van is None or not c:
        return "n/a"
    return "%.2fx" % (van / c)

if any(r["data"] == "v1e9" for r in rows):
    print()
    print("ROWS=1e9  streaming vanilla (vans) vs cfast, best-of-N wall")
    ok, href = hashes_ok("v1e9")
    notes = []
    reasons = []
    ws = workers if workers else sorted({r["w"] for r in rows if r["data"] == "v1e9"})
    for w in ws:
        v = best("van", "v1e9", w)
        c = best("cfast", "v1e9", w)
        vs = "n/a" if not v or v["ns"] is None else "%.0f ns/row wall=%.3fs" % (v["ns"], v["wall"] or 0)
        if v and v["fold"] is not None:
            vs += " MAIN fold-ms %s format-ms %s" % (v["fold"], v["format"] if v["format"] is not None else "?")
        if v and v.get("main_rows") is not None:
            vs += " rows %s" % v["main_rows"]
        cs = "n/a" if not c or c["ns"] is None else "%.0f ns/row wall=%.3fs wall_ms=%s" % (
            c["ns"], c["wall"] or 0, c["wall_ms"] if c["wall_ms"] is not None else "?")
        print("  %dw  vans  %s" % (w, vs))
        print("       cfast %s" % cs)
        notes.append("%dw hash %s" % (w, "ok" if ok else "MISMATCH"))
    print("hash: %s %s  (%s)" % ("PASS" if ok else "FAIL", (href or "?")[:16], "; ".join(notes)))
    print("inputs: 1e9 seeded (seed 20261117)   log: %s" % log)
    for r in rows:
        if r["failed"]:
            print("  FAILED %s-%s-%dw-r%d" % (r["tag"], r["data"], r["w"], r["rep"]))
    row_fail = []
    if expect_rows is not None:
        for r in rows:
            if not r["tag"].startswith("van") or r["failed"]:
                continue
            got = r.get("main_rows")
            if got is None or got != expect_rows:
                row_fail.append(
                    "vans v1e9/%dw r%d MAIN rows %s != %s (32-bit size/offset truncation or a short read)"
                    % (r["w"], r["rep"], "?" if got is None else got, expect_rows))
    for msg in row_fail:
        print("SANITY FAIL: " + msg)
        reasons.append(msg)
    sanity_fail = []
    for r in rows:
        if not r["tag"].startswith("cfast") or r["failed"] or r["wall"] is None or r["wall_ms"] is None:
            continue
        cap = 3.0 * max(r["wall_ms"], 1) / 1000.0
        if r["wall_ms"] == 0:
            cap = 0.1
        if r["wall"] > cap:
            sanity_fail.append(
                "cfast v1e9/%dw r%d external wall=%.3fs exceeds 3x cfast wall_ms=%d (cap %.3fs)"
                % (r["w"], r["rep"], r["wall"], r["wall_ms"], cap))
    for msg in sanity_fail:
        print("SANITY FAIL: " + msg)
        reasons.append(msg)
    if not ok:
        reasons.append("hash mismatch")
    if reasons:
        print("FAIL reasons: " + "; ".join(reasons))
        sys.exit(1)
    sys.exit(0)

print()
print("%-7s %13s %13s  %10s %10s  %7s %7s  %s" % (
    "input", "1w ns", "4w ns", "fold 1w", "fold 4w", "C 1w", "C 4w", "hash"))
bar1 = True
bar2 = True
cells = {}
for data in ("m5", "v500k"):
    ok, href = hashes_ok(data)
    van1 = best("van", data, 1)
    van4 = best("van", data, 4)
    c1 = best("cfast", data, 1)
    c4 = best("cfast", data, 4)
    v1 = van1["ns"] if van1 else None
    v4 = van4["ns"] if van4 else None
    c1n = c1["ns"] if c1 else None
    c4n = c4["ns"] if c4 else None
    def fold_ratio(w):
        v = best("van", data, w)
        b = best("bs", data, w)
        if not v or v["fold"] is None or not b or not b["workers"]:
            return None
        return v["fold"] / float(b["workers"])
    r1, r4 = fold_ratio(1), fold_ratio(4)
    h = "yes" if ok else "NO"
    if href and href != "?":
        h += " " + href[:8]
    print("%-7s %13s %13s  %10s %10s  %7s %7s  %s" % (
        data, fmt_ns(v1, 113), fmt_ns(v4, 30), fmt_r(r1), fmt_r(r4), fmt_c(v1, c1n), fmt_c(v4, c4n), h))
    for v, cap in ((v1, 113), (v4, 30)):
        if v is None or v > cap:
            bar1 = False
    for r in (r1, r4):
        if r is None or r > 1.1:
            bar2 = False
    cells[data] = (v1, v4, r1, r4, c1n, c4n, ok, href)

print()
v1, v4, r1, r4, c1n, c4n, ok, href = cells["m5"]
b3 = (v1 is not None and c1n and v1 / c1n <= 1.1)
b3s = "%.2fx cfast" % (v1 / c1n) if v1 and c1n else "n/a"
print("BAR 1  vanilla <=113 ns/row 1w, <=30 4w:  " + ("PASS" if bar1 else "FAIL"))
print("BAR 2  fold <=1.1x bench_stream:          " + ("PASS" if bar2 else "FAIL"))
line3 = "BAR 3  C parity at 5M+ (m5 1w <=1.1x):    " + ("PASS" if b3 else "FAIL") + "  (%s)" % b3s
if v4 and c4n:
    line3 += ", 4w %.2fx" % (v4 / c4n)
print(line3)
b4_ok = True
notes = []
for data, w in (("m5", 1), ("m5", 4), ("v500k", 1), ("v500k", 4)):
    cold = first("van", data, w)
    warm = later_best("van", data, w)
    cref = best("cfast", data, w)
    if not cold or not warm or not cref or not cold["ns"] or not warm["ns"] or not cref["ns"]:
        b4_ok = False
        notes.append("%s/%dw n/a" % (data, w))
        continue
    faster_than_cold = warm["ns"] <= 0.85 * cold["ns"]
    past_c = warm["ns"] <= cref["ns"]
    if not (faster_than_cold and past_c):
        b4_ok = False
    notes.append("%s/%dw warm %.0f vs cold %.0f vs cfast %.0f" % (data, w, warm["ns"], cold["ns"], cref["ns"]))
print("BAR 4  past C cold, repeats:              " + ("PASS" if b4_ok else "FAIL") + "  (" + "; ".join(notes) + ")")
print()
print("timing (best-of-N wall vs in-program MAIN / cfast wall_ms):")
sanity_fail = []
for data, w in (("m5", 1), ("m5", 4), ("v500k", 1), ("v500k", 4)):
    for prefix, label in (("van", "van"), ("bs", "bs"), ("cfast", "cfast")):
        r = best(prefix, data, w)
        if r is None or r["wall"] is None:
            print("  %s/%dw %-5s  n/a" % (data, w, label))
            continue
        if prefix == "cfast":
            extra = "wall_ms=%s" % (r["wall_ms"] if r["wall_ms"] is not None else "?")
            if r["wall_ms"]:
                extra += "  (%.2fx)" % (r["wall"] * 1000.0 / r["wall_ms"])
        elif r["fold"] is not None:
            extra = "MAIN fold-ms %s format-ms %s" % (
                r["fold"], r["format"] if r["format"] is not None else "?")
        elif r["workers"] is not None:
            extra = "MAIN workers-ms %s format-ms %s" % (
                r["workers"], r["format"] if r["format"] is not None else "?")
        else:
            extra = ""
        print("  %s/%dw %-5s  wall=%.3fs  %s" % (data, w, label, r["wall"], extra))

for r in rows:
    if not r["tag"].startswith("cfast") or r["failed"] or r["wall"] is None or r["wall_ms"] is None:
        continue
    cap = 3.0 * max(r["wall_ms"], 1) / 1000.0
    if r["wall_ms"] == 0:
        cap = 0.1
    if r["wall"] > cap:
        sanity_fail.append(
            "cfast %s/%dw r%d wall=%.3fs exceeds 3x wall_ms=%d (cap %.3fs) — timeout shim or clock is padding the wall"
            % (r["data"], r["w"], r["rep"], r["wall"], r["wall_ms"], cap))
print("inputs: %s   log: %s" % (kind, log))
for r in rows:
    if r["failed"]:
        print("  FAILED %s-%s-%dw-r%d" % (r["tag"], r["data"], r["w"], r["rep"]))
for msg in sanity_fail:
    print("SANITY FAIL: " + msg)
if sanity_fail:
    sys.exit(1)
PY
}

self_test() {
  say "self-test: shims + seeded pins + cfast smoke"
  FORCE_DARWIN=1 install_shims
  local tmp=$VS_WORK/self-test; mkdir -p "$tmp"
  printf 'hello\n' > "$tmp/a"
  local g b
  g=$(sha256sum < "$tmp/a" | awk '{print $1}')
  b=$(shasum -a 256 < "$tmp/a" | awk '{print $1}')
  if [ "$g" != "$b" ] || [ ${#g} -ne 64 ]; then
    die "sha256sum shim mismatch"
  fi
  timeout 5 true || die "timeout shim true failed"
  set +e
  timeout 1 sleep 5
  trc=$?
  set -e
  [ "$trc" = 124 ] || die "timeout shim did not return 124 (got $trc)"
  # The old sleep-1 poll added a ~1s floor to every row. The wall file is the child alone.
  python3 - "$tmp/timeout-wall" <<'TS'
import os, sys, time, subprocess
wallf = sys.argv[1]
os.environ["TIMEOUT_WALL_FILE"] = wallf
t0 = time.monotonic()
r = subprocess.run(["timeout", "5", "true"])
outer = time.monotonic() - t0
inner = float(open(wallf).read()) if os.path.exists(wallf) else 99
if r.returncode != 0 or inner >= 0.25 or outer >= 0.5:
    sys.stderr.write("timeout true: rc=%s child=%.3fs outer=%.3fs (want child<0.25 outer<0.5)\n" % (r.returncode, inner, outer))
    sys.exit(1)
t0 = time.monotonic()
r = subprocess.run(["timeout", "5", "sleep", "0.2"])
outer = time.monotonic() - t0
inner = float(open(wallf).read())
if r.returncode != 0 or not (0.15 <= inner <= 0.45) or outer >= 0.8:
    sys.stderr.write("timeout sleep 0.2: rc=%s child=%.3fs outer=%.3fs\n" % (r.returncode, inner, outer))
    sys.exit(1)
TS
  local stations=
  for p in "$VS_HOME/bench/1brc/stations.js" "$TREE/bench/1brc/stations.js" \
           /workspace/jobs/vol/1brc/valuescript/bench/1brc/stations.js; do
    [ -f "$p" ] && stations=$p && break
  done
  [ -n "$stations" ] || die "stations.js not found for self-test"
  generate_seeded "$stations" "$tmp/v500k.txt" "$tmp/m5.txt"
  local hv hm; hv=$(sha "$tmp/v500k.txt"); hm=$(sha "$tmp/m5.txt")
  if [ "$hv" != "$PIN_SEED_V" ] || [ "$hm" != "$PIN_SEED_M" ]; then
    die "seeded pin mismatch v500k=$(pin8 "$hv") m5=$(pin8 "$hm")"
  fi
  local src=
  for p in "$VS_HOME/bench/1brc/cfast.c" /workspace/jobs/vol/1brc/valuescript/bench/1brc/cfast.c; do
    [ -f "$p" ] && src=$p && break
  done
  [ -n "$src" ] || die "cfast.c not found for self-test"
  # Reuse build_cfast against a throwaway bench? It writes $BENCH/cfast. Fine if VS_WORK is isolated.
  VS_HOME=$(dirname "$(dirname "$src")")/../..
  # The path above is messy; just compile the patched copy here.
  python3 - "$src" "$tmp/cfast.c" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
t = open(src).read()
old = """  char *buf = mmap(NULL, len + 4096, PROT_READ, MAP_PRIVATE, fd, 0);
  if (buf == MAP_FAILED) { perror("mmap"); return 1; }
  if ((len & 4095) == 0) mmap(buf + len, 4096, PROT_READ, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0);"""
new = """  char *buf = mmap(NULL, len + 4096, PROT_READ, MAP_PRIVATE, fd, 0);
  if (buf == MAP_FAILED) {
    size_t flen = (len + 4095) & ~(size_t)4095; if (!flen) flen = 4096;
    buf = mmap(NULL, flen + 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (buf == MAP_FAILED) { perror("mmap"); return 1; }
    if (lseek(fd, 0, SEEK_SET) != 0 || read(fd, buf, len) != (ssize_t)len) { perror("read"); return 1; }
  } else if ((len & 4095) == 0) {
    mmap(buf + len, 4096, PROT_READ, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0);
  }"""
if old not in t:
    sys.exit("cfast.c mmap block not found")
open(dst, "w").write(t.replace(old, new, 1))
PY
  local cc; cc=$(command -v clang || command -v cc)
  "$cc" -O3 -pthread -o "$tmp/cfast" "$tmp/cfast.c" || die "self-test cfast compile failed"
  "$tmp/cfast" "$tmp/v500k.txt" --workers 1 >"$tmp/out" 2>"$tmp/err" || die "self-test cfast run failed"
  grep -q 'stations=407' "$tmp/out" || die "self-test cfast output missing stations=407"
  # Exercise the ctime4 venv provision path even if system python already has wasmtime.
  local base venvpy
  base=$(command -v python3)
  say "self-test: building venv at $tmp/venv from $base and pip installing wasmtime==45.0.0"
  "$base" -m venv "$tmp/venv" || die "self-test venv creation failed"
  if ! "$tmp/venv/bin/python3" -m pip --version >/dev/null 2>&1; then
    "$tmp/venv/bin/python3" -m ensurepip --upgrade || die "self-test ensurepip failed"
  fi
  "$tmp/venv/bin/python3" -m pip install -q "wasmtime==45.0.0" || die "self-test pip install wasmtime==45.0.0 failed"
  venvpy=$tmp/venv/bin/python3
  py_wasmtime_ok "$venvpy" || die "self-test venv wasmtime unimportable"
  "$venvpy" -c "import importlib.metadata as m; v=m.version('wasmtime'); assert v.startswith('45.'), v"
  say "self-test PASS  sha shim ok, timeout shim ok, seeded pins dda738e7/9113e718, cfast smoke ok, venv wasmtime==45.0.0 ok"
}

# When sourced (MAC_BARS_LIB=1 or --lib), stop after defining helpers so a
# Linux proof can call compile_prog / transform_prog / build_cfast directly.
if [ "${MAC_BARS_LIB:-}" = 1 ]; then
  return 0 2>/dev/null || exit 0
fi

# ----- main -----
OS=$(uname -s)
if [ "$OS" = Darwin ] || [ -n "${FORCE_DARWIN:-}" ]; then install_shims; fi

if [ $SELFTEST -eq 1 ]; then
  # Isolate work files so a self-test cannot touch a real run dir the user already has.
  VS_WORK=${VS_WORK_SELF:-$VS_WORK/self-test-run}
  SHIMS=$VS_WORK/shims; BENCH=$VS_WORK/bench; TREE=$VS_WORK/tree; LOGDIR=$VS_WORK/logs
  mkdir -p "$SHIMS" "$BENCH" "$LOGDIR" "$VS_WORK"
  self_test
  exit 0
fi

say "1BRC bars for ValueScript   host=$OS $(uname -m)   VS_HOME=$VS_HOME   VS_WORK=$VS_WORK"
if [ $DRY -eq 1 ]; then
  set +e
  ensure_python
  ensure_wabt
  prereq
  set -e
  sync_repo
  install_pair
  build_cfast
  write_inputs
  if rows_1e9; then ensure_1e9; fi
  build_progs
  run_bars
  say "dry-run complete; no clone/build/bars were started unless already present"
  exit 0
fi

ensure_python
ensure_wabt
prereq
LOG=$LOGDIR/bars-$(stamp).log
say "log $LOG"
# Keep a copy on disk and on the terminal. process substitution is in bash 3.2 on macOS.
exec > >(tee -a "$LOG") 2>&1
say "1BRC bars for ValueScript   host=$OS $(uname -m)   HEAD will follow"

sync_repo
sync_tree
install_pair
build_cfast
write_inputs
if rows_1e9; then ensure_1e9; fi
calm_gate || true
build_progs
run_bars
summarize || die "bars failed (see SANITY FAIL / hash / MAIN rows above)"
say "DONE rows"
say "paste-back log: $LOG"
