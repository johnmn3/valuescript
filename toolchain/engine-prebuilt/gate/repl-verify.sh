#!/usr/bin/env bash
# THE REPL ENTRY'S GATE. In a fresh clone (the packed engine unpacked), with every C compile forbidden:
#   1. `vs` with no arguments starts the REPL through the front, which keeps THE REPL ENTRY
#      (<cache home>/vs/repl-entry/<key>/: argv, env, paths, stats — vs.main.run repl-run);
#   2. the next start is the launcher's (aot/vs.c repl_fast): the front does not run. Told by the entry itself — the
#      front rewrites it at every start it makes (a new file, a new inode), the launcher never does;
#   3. VS_REPL_ENTRY=0 is the front again (the control: the entry is rewritten);
#   4. a source of the REPL touched is the front again, once, and then the entry;
#   5. the wall time of a start by each route is recorded.
# POSIX only: on Windows the launcher leaves the REPL to the front, and this gate records that.
# Usage: repl-verify.sh <tree-root> [summary-file]. Plain bash (3.2, the macOS /bin/bash, included); no python.
set -u
tree=$(cd "${1:?usage: repl-verify.sh <tree-root> [summary]}" && pwd)
summary=${2:-}
vs="$tree/bin/vs"
aot="$tree/src/engine/aot"
[ -x "$vs" ] || { echo "repl-verify: no $vs" >&2; exit 1; }
cache="${XDG_CACHE_HOME:-$HOME/.cache}"
work=$(mktemp -d "${TMPDIR:-/tmp}/vs-repl-verify.XXXXXX")
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    echo "repl-verify: Windows: the REPL is the front's (no REPL entry in the launcher); not gated here"
    if [ -n "$summary" ]; then echo "repl-verify  fail=0  skipped=windows" > "$summary"; fi
    rm -rf "$work"
    exit 0 ;;
esac

# No C compile may run (as snap-verify.sh): vs-aot refuses, any compiler on PATH is a stub that exits 69, and the
# packed clang.wasm launchers are set aside for the length of this script.
export VS_AOT_NO_COMPILE=1
unset CC VS_HOST_CC VS_CC_WASM VS_CC_WASM_RESOURCE VS_REPL_ENTRY VS_REPL_ENGINE VS_RUN_CACHE VS_COMPILE_CACHE || true
mkdir -p "$work/bin"
for c in cc gcc clang clang++ c++ g++ as ld ld.lld lld wasm-ld; do
  printf '#!/bin/sh\necho "repl-verify: %s is forbidden here" >&2\nexit 69\n' "$c" > "$work/bin/$c"
  chmod +x "$work/bin/$c"
done
export PATH="$work/bin:$PATH"
hidden=""
for b in cc-wasm cc-wasm-boot; do
  if [ -e "$aot/out/$b" ]; then mv "$aot/out/$b" "$aot/out/$b.repl-verify-hidden"; hidden="$hidden $b"; fi
done
touched=""
finish() {
  for b in $hidden; do
    if [ -e "$aot/out/$b.repl-verify-hidden" ]; then mv "$aot/out/$b.repl-verify-hidden" "$aot/out/$b"; fi
  done
  rm -rf "$work"
}
trap finish EXIT

fail=0
pass() { echo "  PASS  $*"; }
flunk() { echo "  FAIL  $*"; fail=$((fail + 1)); }
cd "$tree" || exit 1
TIMEFORMAT=%R

# one start of the REPL, `:exit` its only line: exit code in $rc, wall seconds in $wall, output in $work/<name>.out/.err
start() { # start <name> [VAR=value]
  local name=$1 kv=${2:-}
  wall=$( { time { if [ -n "$kv" ]; then printf ':exit\n' | env "$kv" "$vs" > "$work/$name.out" 2> "$work/$name.err"
                   else printf ':exit\n' | "$vs" > "$work/$name.out" 2> "$work/$name.err"; fi
                   echo "$?" > "$work/$name.rc"; }; } 2>&1 )
  rc=$(cat "$work/$name.rc" 2>/dev/null || echo 999)
}
compiled() { grep -E -q 'building module|refusing to compile|is forbidden here|[0-9]+ to compile' "$1"; }
# the entry's argv file and its inode ("" when there is none)
entry_argv() { for d in "$cache"/vs/repl-entry/*/; do if [ -f "$d/argv" ]; then echo "${d%/}/argv"; return 0; fi; done; return 1; }
inode() { ls -i "$1" 2>/dev/null | awk '{print $1}'; }

echo "======== repl-verify: the first start (the front), then the kept entry ========"
start first
if [ "$rc" = 0 ] && ! compiled "$work/first.err"; then pass "first start: exit 0, no compile (${wall} s)"
else flunk "first start: exit $rc"; sed 's/^/    /' "$work/first.err" | tail -20; fi
wall_first=$wall
argvf=$(entry_argv || true)
if [ -n "$argvf" ]; then pass "the front kept the entry: $argvf ($(wc -l < "$argvf" | tr -d ' ') arguments, $(wc -l < "${argvf%/argv}/paths" | tr -d ' ') files)"
else flunk "no REPL entry under $cache/vs/repl-entry after the first start"; fi

i0=$(inode "${argvf:-/nonexistent}")
walls=""
ok=1
for k in 1 2 3; do
  start "entry$k"
  walls="$walls $wall"
  if [ "$rc" != 0 ] || [ "$(inode "${argvf:-/nonexistent}")" != "$i0" ] || [ -z "$i0" ]; then ok=0; fi
done
if [ "$ok" = 1 ]; then pass "three more starts: exit 0, the entry untouched — the launcher started the REPL, the front did not run (wall s:$walls)"
else flunk "a later start exited non-zero or rewrote the entry (the front ran): wall s:$walls"; sed 's/^/    /' "$work/entry3.err" | tail -10; fi

start control VS_REPL_ENTRY=0
i1=$(inode "${argvf:-/nonexistent}")
if [ "$rc" = 0 ] && [ -n "$i1" ] && [ "$i1" != "$i0" ]; then pass "VS_REPL_ENTRY=0: the front ran and kept the entry again (${wall} s)"
else flunk "VS_REPL_ENTRY=0: exit $rc, entry inode $i0 -> $i1 (expected the front to rewrite it)"; fi
wall_front=$wall

# a source of the REPL touched (its bytes the same: nothing to compile): the front once, then the entry again
if [ -f "$tree/src/repl/host.vs" ]; then
  touch "$tree/src/repl/host.vs"
  start touched
  i2=$(inode "${argvf:-/nonexistent}")
  start after
  i3=$(inode "${argvf:-/nonexistent}")
  if [ "$rc" = 0 ] && [ -n "$i2" ] && [ "$i2" != "$i1" ] && [ "$i3" = "$i2" ] && ! compiled "$work/touched.err"; then
    pass "src/repl/host.vs touched: the front once (entry rewritten), then the entry again"
  else
    flunk "src/repl/host.vs touched: entry inode $i1 -> $i2 -> $i3, exit $rc"; sed 's/^/    /' "$work/touched.err" | tail -10
  fi
fi

echo "REPL start to exit, wall s: first $wall_first · by the launcher's entry:$walls · by the front $wall_front · host $(uname -s) $(uname -m)"
if [ -n "$summary" ]; then
  echo "repl-verify  fail=$fail  first_s=$wall_first  entry_s=$(echo $walls | tr ' ' ',')  front_s=$wall_front  host=$(uname -s)-$(uname -m)" > "$summary"
fi
if [ "$fail" -ne 0 ]; then echo "repl-verify: FAILED ($fail checks)" >&2; exit 1; fi
echo "repl-verify: the REPL starts from the kept entry, with no compile"
exit 0
