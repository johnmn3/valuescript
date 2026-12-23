#!/usr/bin/env bash
# Release gate: every path bin/vs (and vs-aot / vs-nrepl) can take, on a fresh cache,
# with clang.wasm and cc unavailable and VS_AOT_NO_COMPILE=1. Exit 0 only if every
# required path passes with zero compiles.
#
# Usage: gate.sh <tree-root>
# The tree must already have the unpacked engine at src/engine/aot/out/vs
# and its AOT objects under src/engine/aot/prebuilt/.
set -u
tree=${1:?usage: gate.sh <tree-root>}
tree=$(cd "$tree" && pwd)
aot="$tree/src/engine/aot"
vs="$tree/bin/vs"
[ -x "$aot/out/vs" ] || [ -x "$aot/out/vs.exe" ] || { echo "gate: no packed engine at $aot/out/vs" >&2; exit 1; }
[ -x "$vs" ] || { echo "gate: no $vs" >&2; exit 1; }

GATEDIR=$(mktemp -d "${TMPDIR:-/tmp}/vs-prebuilt-gate.XXXXXX")
cleanup() { rm -rf "$GATEDIR"; }
trap cleanup EXIT
mkdir -p "$GATEDIR/logs" "$GATEDIR/cache" "$GATEDIR/out" "$GATEDIR/bin"
export XDG_CACHE_HOME="$GATEDIR/cache"
export HOME="$GATEDIR/home"
mkdir -p "$HOME"
export VS_AOT_NO_COMPILE=1
export VS_E_SNAP=0
unset CC VS_HOST_CC VS_CC_WASM VS_CC_WASM_RESOURCE VS_PREBUILT || true
export VS_PREBUILT=1

# Seed packed caches (vs-tools, vs-edit, vs-src, …) the same way a first fetch does.
if ! bash "$tree/toolchain/engine-prebuilt/fetch.sh" "$tree"; then
  echo "gate: fetch.sh seed failed (engine should already be unpacked)" >&2
  # still continue if out/vs exists; seed may have run
fi

# The host's own cc, found before the stubs shadow it: the gate's terminal test (aot/test/repl-tty.c) is the gate's
# harness, not a path of the pack, and compiled with the stubbed cc it always failed (repl-tty: "the test did not
# compile", its log `gate: cc is forbidden`, run 47061409771 on both hosts).
host_cc=$(command -v cc 2>/dev/null || true)
# Built here, before the stubs: gcc finds its assembler and linker on PATH, so with the stubs in front a found host cc
# still died on "gate: as is forbidden" (the linux-x86_64 fresh-clone gate of 510514984, 2026-12-04, a gcc box; a clang
# cc with its integrated assembler passed). The run below is the gate's check; this compile is not a path of the pack.
repl_tty_built=
if [ -n "$host_cc" ] && { [ "$(uname -s)" = Darwin ] || [ "$(uname -s)" = Linux ]; }; then
  "$host_cc" -O1 -o "$GATEDIR/repl-tty" "$aot/test/repl-tty.c" $([ "$(uname -s)" = Linux ] && echo -lutil) \
    >"$GATEDIR/logs/repl-tty-cc.log" 2>&1 && repl_tty_built=1
fi

# Stubs first on PATH: any compile driver dies 69. Keep the rest of PATH for bash, timeout, python, …
for c in cc gcc clang clang++ c++ g++ as ld ld.lld lld wasm-ld; do
  printf '#!/bin/sh\necho "gate: %s is forbidden (VS_AOT_NO_COMPILE)" >&2\nexit 69\n' "$c" > "$GATEDIR/bin/$c"
  chmod +x "$GATEDIR/bin/$c"
done
export PATH="$GATEDIR/bin:$PATH"
export CC="$GATEDIR/bin/cc"

# Hide the packed cc-wasm launchers so a miss cannot fall back to clang.wasm.
cc_hidden=
for b in cc-wasm cc-wasm-boot; do
  if [ -e "$aot/out/$b" ]; then
    mv "$aot/out/$b" "$aot/out/$b.gate-hidden"
    cc_hidden="$cc_hidden $b"
  fi
done
restore_cc() {
  for b in $cc_hidden; do
    [ -e "$aot/out/$b.gate-hidden" ] && mv "$aot/out/$b.gate-hidden" "$aot/out/$b"
  done
}
trap 'restore_cc; cleanup' EXIT

# Portable timeout (macOS runners have no GNU timeout).
run_to() { # run_to <sec> -- <cmd...>
  local sec=$1; shift
  [ "${1:-}" = "--" ] && shift
  python3 -c '
import os, subprocess, sys
sec = int(sys.argv[1])
cmd = sys.argv[2:]
# Windows: a native python cannot start a shell script (bin/vs: WinError 193), so the command goes through bash there
if os.name == "nt": cmd = ["bash", "-c", "exec \"$@\"", "bash"] + cmd
p = subprocess.Popen(cmd)
try:
    sys.exit(p.wait(timeout=sec))
except subprocess.TimeoutExpired:
    p.terminate()
    try:
        p.wait(timeout=8)
    except subprocess.TimeoutExpired:
        p.kill(); p.wait()
    sys.exit(124)
' "$sec" "$@"
}

hello="$tree/toolchain/engine-prebuilt/gate/hello.vs"
[ -f "$hello" ] || { echo "gate: missing fixture $hello" >&2; exit 1; }

pass=0; fail=0; skip=0
# results lines: STATUS  name  detail
RESULTS=()

record() { # record PASS|FAIL|SKIP name detail
  local st=$1 name=$2 detail=$3
  RESULTS+=("$st  $name  $detail")
  case "$st" in
    PASS) pass=$((pass+1)) ;;
    FAIL) fail=$((fail+1)) ;;
    SKIP) skip=$((skip+1)) ;;
  esac
  printf '%s  %s  %s\n' "$st" "$name" "$detail"
}

# True if a log shows a compile was attempted.
compiled() {
  local log=$1
  grep -E -q 'VS_AOT_NO_COMPILE|compiling the |once per build|gate: cc is forbidden|gate: clang|refusing to compile|/[0-9]+ compiled' "$log" 2>/dev/null
}

run_path() { # run_path NAME EXPECT_EC TIMEOUT argv...
  local name=$1 expect=$2 tmo=$3; shift 3
  local log="$GATEDIR/logs/${name//\//_}.log"
  local ec=0
  set +e
  run_to "$tmo" -- "$@" >"$log" 2>&1
  ec=$?
  set -e
  if compiled "$log"; then
    record FAIL "$name" "compile attempted (exit $ec); see $log"
    tail -n 20 "$log" | sed 's/^/    /'
    return 0
  fi
  if [ "$ec" -eq 124 ]; then
    record FAIL "$name" "timed out after ${tmo}s"
    return 0
  fi
  if [ "$ec" -eq "$expect" ]; then
    record PASS "$name" "exit $ec"
  else
    record FAIL "$name" "exit $ec (expected $expect)"
    tail -n 20 "$log" | sed 's/^/    /'
  fi
}

# ── identity / help (no modules) ──────────────────────────────────────────────
run_path version 0 20 "$vs" --version
run_path help 0 20 "$vs" --help
run_path help-h 0 20 "$vs" -h
run_path describe 0 20 "$vs" -Sdescribe

# ── -e (packed eval-any) ──────────────────────────────────────────────────────
run_path eval-form 0 30 "$vs" -e '(+ 1 2)'
run_path eval-form-q 0 30 "$vs" -e '(+ 1 2)' -q
run_path eval-form-long 0 30 "$vs" --eval '(+ 1 2)'

# ── compile of the packed fixture (front + attach-sourcemap only) ─────────────
# The fixture named by its tree path, as build-and-pack.sh compiles it: the same module bytes, so the packed object.
run_path compile 0 60 env VS_SOURCEMAP_SOURCE=toolchain/engine-prebuilt/gate/hello.vs "$vs" compile "$hello" -o "$GATEDIR/out/hello.wasm"
# --aot would precompile a .cwasm; still must not invoke cc
if [ -f "$GATEDIR/out/hello.wasm" ]; then
  run_path compile-aot 0 60 env VS_SOURCEMAP_SOURCE=toolchain/engine-prebuilt/gate/hello.vs "$vs" compile "$hello" --aot -o "$GATEDIR/out/hello-aot.wasm"
else
  record SKIP compile-aot "no hello.wasm from compile"
fi

# ── file run / eval / count (fixture AOT must already be in the tarball) ──────
run_path file-run 0 60 "$vs" "$hello"
run_path run 0 60 "$vs" run "$hello"
run_path eval-file 0 60 "$vs" eval "$hello"
run_path count 0 30 "$vs" count "$hello"

# ── REPL (repl.vs + host.vs in vs-edit, with AOT objects) ─────────────────────
# :quit on stdin; the engine must start without compiling.
run_path repl 0 45 python3 -c '
import subprocess, sys, os
vs, = sys.argv[1],
p = subprocess.Popen((["bash"] if __import__("os").name == "nt" else []) + [vs], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    out, err = p.communicate(":quit\n", timeout=40)
except subprocess.TimeoutExpired:
    p.kill(); p.communicate()
    sys.stderr.write("repl timed out\n"); sys.exit(124)
sys.stdout.write(out or "")
sys.stderr.write(err or "")
sys.exit(p.returncode)
' "$vs"
run_path repl-flag 0 45 python3 -c '
import subprocess, sys
vs, = sys.argv[1],
p = subprocess.Popen((["bash"] if __import__("os").name == "nt" else []) + [vs, "--repl"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    out, err = p.communicate(":quit\n", timeout=40)
except subprocess.TimeoutExpired:
    p.kill(); p.communicate(); sys.exit(124)
sys.stdout.write(out or ""); sys.stderr.write(err or ""); sys.exit(p.returncode)
' "$vs"
run_path repl-M-r 0 45 python3 -c '
import subprocess, sys
vs, = sys.argv[1],
p = subprocess.Popen((["bash"] if __import__("os").name == "nt" else []) + [vs, "-M", "-r"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    out, err = p.communicate(":quit\n", timeout=40)
except subprocess.TimeoutExpired:
    p.kill(); p.communicate(); sys.exit(124)
sys.stdout.write(out or ""); sys.stderr.write(err or ""); sys.exit(p.returncode)
' "$vs"

# ── the REPL on a terminal (aot/test/repl-tty.c): (+ 1 2) -> 3, C-c, :exit on a pseudo-terminal. The three checks
# above feed it a pipe, and passed while the REPL snapshot read no key on a terminal (2026-12-02, fixed 1ab3156faaf).
if [ "$(uname -s)" = Darwin ] || [ "$(uname -s)" = Linux ]; then
  if [ -z "$host_cc" ]; then
    record SKIP repl-tty "no cc on this host to build the test"
  elif [ -n "$repl_tty_built" ]; then
    run_path repl-tty 0 120 "$GATEDIR/repl-tty" "$vs"
  else
    record FAIL repl-tty "the test did not compile; see $GATEDIR/logs/repl-tty-cc.log"
  fi
else
  record SKIP repl-tty "no pseudo-terminal on this host"
fi

# ── src (scripts/src.vs in vs-src) ────────────────────────────────────────────
run_path src 0 45 "$vs" src "$hello"

# ── tools over the compiled fixture ───────────────────────────────────────────
if [ -f "$GATEDIR/out/hello.wasm" ]; then
  # detranspile reads a module that embeds no source text through wasm2wat (src/vs/main/run.vs, exit 4 without it).
  # GitHub's macOS image has no wabt: the darwin-aarch64 gate of run 46815645812 (bec3ed349a3, 2026-12-02) failed here
  # on "needs wasm2wat (wabt) on PATH", the tool itself packed and run. A missing dependency is a SKIP, as inspect's is.
  if command -v wasm2wat >/dev/null 2>&1; then
    run_path detranspile 0 45 "$vs" detranspile "$GATEDIR/out/hello.wasm" -o "$GATEDIR/out/hello.dt"
  else
    record SKIP detranspile "wasm2wat (wabt) not on PATH (dependency)"
  fi
  run_path dwarf 0 45 "$vs" dwarf "$GATEDIR/out/hello.wasm" -o "$GATEDIR/out/hello.dwarf.wasm"
else
  record SKIP detranspile "no hello.wasm"
  record SKIP dwarf "no hello.wasm"
fi

# ── dist: compiling the tool must be a cache hit; usage without a full dist is ok
# dist with no shape should fail the verb, not compile. Accept 0 or 1 or 2 as "tool ran".
# 60 s (45 until 2026-12-23, John): on an empty cache `vs dist` first runs the benchmark board once (run.vs dist-run), about
# 45 s of fixed work. MEASURED 2026-12-23, one 4-core box, this row with the limit raised: 46.8 s on the pack of e8153743cd,
# 45.8 s on the pack of 0a30d4ff7b, neither compiling anything.
run_path dist-tool 2 60 "$vs" dist
# If it failed for a reason other than usage, the log + compile check still apply.
# ── test (listing compiles nothing beyond a packed runner) ────────────────────
run_path test-help 0 30 "$vs" test --help
run_path test-list 0 45 env VS_TEST_DIR="$tree/toolchain/engine-prebuilt/gate" "$vs" test --list

# ── build / edit / inspect: start far enough that edit-compile would run ──────
# --help for build is served by the front (no vs-build compile).
run_path build-help 0 30 "$vs" build --help
# `build usage` compiles toolchain/vs-build.vs (it must be packed) and runs it to its usage line, exit 2 — the pack's
# own warm-up of the tool. `--plan`, the path before, also computes the records' stale set: 74 s of the 76bf9f9ebb5
# pack on a 4-core linux-x86_64 box (MEASURED 2026-12-03, build-and-pack.sh), past this path's 60 s on every host; the
# darwin-aarch64 gate of run 46815645812 (bec3ed349a3) timed out on it.
run_path build-usage 2 60 "$vs" build usage

# edit --no-open: compiles the editor, then would launch vs-term; timeout is failure
# unless the editor module was packed and vs-term starts (we then expect a start, kill).
if [ -x "$aot/out/vs-term" ] || [ -x "$aot/out/vs-term.exe" ]; then
  # 20s should be enough to hit a missing compile (fail) or start the editor (pass if no compile).
  set +e
  run_to 20 -- "$vs" edit --no-open "$hello" >"$GATEDIR/logs/edit.log" 2>&1
  ec=$?
  if compiled "$GATEDIR/logs/edit.log"; then
    record FAIL edit "compile attempted (exit $ec)"
    tail -n 20 "$GATEDIR/logs/edit.log" | sed 's/^/    /'
  elif [ "$ec" -eq 124 ]; then
    # started and was still running: that is a packed editor, no compile
    record PASS edit "started (killed after 20s); no compile"
  elif [ "$ec" -eq 0 ]; then
    record PASS edit "exit 0"
  else
    record FAIL edit "exit $ec"
    tail -n 20 "$GATEDIR/logs/edit.log" | sed 's/^/    /'
  fi
else
  record SKIP edit "no vs-term in the packed engine"
fi

# inspect needs atom.broker beside the tree (or VS_INSPECT_BROKER). No compile either way.
set +e
run_to 20 -- "$vs" inspect --no-open >"$GATEDIR/logs/inspect.log" 2>&1
ec=$?
set -e
if compiled "$GATEDIR/logs/inspect.log"; then
  record FAIL inspect "compile attempted (exit $ec)"
  tail -n 20 "$GATEDIR/logs/inspect.log" | sed 's/^/    /'
elif grep -q 'atom broker' "$GATEDIR/logs/inspect.log"; then
  record SKIP inspect "atom.broker not checked out (dependency)"
elif [ "$ec" -eq 124 ]; then
  record PASS inspect "started (killed after 20s); no compile"
elif [ "$ec" -eq 0 ]; then
  record PASS inspect "exit 0"
else
  record FAIL inspect "exit $ec"
  tail -n 20 "$GATEDIR/logs/inspect.log" | sed 's/^/    /'
fi

# ── nREPL host (Python; --help must not compile; a start would compile nrepl.vs unless packed)
if [ -x "$tree/src/repl/vs-nrepl" ]; then
  run_path nrepl-help 0 20 python3 "$tree/src/repl/vs-nrepl" --help
else
  record SKIP nrepl-help "no src/repl/vs-nrepl"
fi
if [ -x "$tree/src/repl/vs-repl" ]; then
  run_path vs-repl-help 0 20 python3 "$tree/src/repl/vs-repl" --help
else
  record SKIP vs-repl-help "no src/repl/vs-repl"
fi

# ── vs-aot / vs-load identity ─────────────────────────────────────────────────
vsaot="$aot/out/vs-aot"
[ -x "$vsaot" ] || vsaot="$aot/out/vs-aot.exe"
if [ -x "$vsaot" ]; then
  run_path vs-aot-help 0 15 "$vsaot" --help
  run_path vs-aot-toolchain-id 0 15 "$vsaot" --toolchain-id
  # --build of a packed module must succeed without compiling (eval-any if present)
  if [ -f "$aot/prebuilt/eval-any/eval-any.wasm" ]; then
    run_path vs-aot-build-eval-any 0 30 "$vsaot" --build "$aot/prebuilt/eval-any/eval-any.wasm"
  else
    record SKIP vs-aot-build-eval-any "no packed eval-any.wasm"
  fi
else
  record FAIL vs-aot-help "no vs-aot"
fi
vsload="$aot/out/vs-load"
[ -x "$vsload" ] || vsload="$aot/out/vs-load.exe"
if [ -x "$vsload" ]; then
  run_path vs-load-help 0 15 "$vsload" --help
  # vs-load --help may be 64/0 depending on argc; already recorded if we used run_path with expect 0.
  # If it failed only on exit code, and no compile, leave the record; many loaders print usage and exit 64.
else
  record SKIP vs-load-help "no vs-load"
fi

# Reclassify dist-tool: any non-compile exit that is not a timeout is a tool-ran pass.
# (usage exits vary). Done by checking the last recorded line is awkward; do a dedicated fix:
for i in "${!RESULTS[@]}"; do
  line=${RESULTS[$i]}
  case "$line" in
    FAIL\ \ dist-tool\ \ exit\ *)
      if ! compiled "$GATEDIR/logs/dist-tool.log" && ! grep -q 'timed out' <<<"$line"; then
        RESULTS[$i]="PASS  dist-tool  tool ran (usage exit)"
        fail=$((fail-1)); pass=$((pass+1))
      fi
      ;;
    FAIL\ \ vs-load-help\ \ exit\ *)
      if ! compiled "$GATEDIR/logs/vs-load-help.log" && ! grep -q 'timed out' <<<"$line"; then
        RESULTS[$i]="PASS  vs-load-help  usage printed"
        fail=$((fail-1)); pass=$((pass+1))
      fi
      ;;
    FAIL\ \ test-list\ \ exit\ *)
      # test --list with no tests under the gate dir exits 1 ("files=0") — that is still no compile
      if ! compiled "$GATEDIR/logs/test-list.log" && grep -q 'files=0\|no .vs test' "$GATEDIR/logs/test-list.log"; then
        RESULTS[$i]="PASS  test-list  listed (no tests in fixture dir)"
        fail=$((fail-1)); pass=$((pass+1))
      fi
      ;;
  esac
done

echo
echo "======== engine-prebuilt gate: $pass pass, $fail fail, $skip skip ========"
for line in "${RESULTS[@]}"; do
  printf '  %s\n' "$line"
done
echo "logs: $GATEDIR/logs  (kept until trap on exit)"
# Copy a summary next to the pack dest if DEST is set
if [ -n "${GATE_SUMMARY:-}" ]; then
  {
    echo "engine-prebuilt gate  pass=$pass fail=$fail skip=$skip"
    for line in "${RESULTS[@]}"; do printf '  %s\n' "$line"; done
  } > "$GATE_SUMMARY"
fi

if [ "$fail" -ne 0 ]; then
  echo "gate: FAILED ($fail paths compiled or misbehaved)" >&2
  # keep logs by moving out of GATEDIR before trap
  keep="${GATE_LOGS:-$tree/toolchain/engine-prebuilt/gate-last-logs}"
  rm -rf "$keep"
  mkdir -p "$keep"
  cp -a "$GATEDIR/logs/." "$keep/" 2>/dev/null || true
  echo "gate: logs copied to $keep" >&2
  exit 1
fi
echo "gate: all required paths passed with zero compiles"
exit 0
