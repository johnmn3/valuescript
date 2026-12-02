#!/usr/bin/env bash
# THE -e SNAPSHOT'S GATE. In a fresh clone (a git repository at a clean commit, the packed engine unpacked), with
# every C compile forbidden and no wasmtime needed:
#   1. the first `bin/vs -e` answers (the packed eval-any) and starts this commit's snapshot build;
#   2. that build PUBLISHES — snap.img and snap.so beside its log — having compiled nothing (its three modules are
#      packed objects: build-and-pack.sh snap_objects);
#   3. six forms through the snapshot print what the packed eval-any prints for them (VS_E_SNAP=0);
#   4. the peak RSS and the wall time of a snapshot -e are recorded.
# Until 2026-12-01 this compared the two routes without ever waiting for the snapshot — and the gate's tree was not
# a git repository, so no snapshot was attempted: it compared eval-any with itself.
# Usage: snap-verify.sh <tree-root> [summary-file]. Plain bash (3.2, the macOS /bin/bash, included); no python.
set -u
tree=$(cd "${1:?usage: snap-verify.sh <tree-root> [summary]}" && pwd)
summary=${2:-}
vs="$tree/bin/vs"
aot="$tree/spike/chicory-selfhost/aot"
[ -x "$vs" ] || { echo "snap-verify: no $vs" >&2; exit 1; }
cache="${XDG_CACHE_HOME:-$HOME/.cache}"
work=$(mktemp -d "${TMPDIR:-/tmp}/vs-snap-verify.XXXXXX")

# No C compile may run: vs-aot refuses, any compiler on PATH is a stub that exits 69, the packed clang.wasm
# launchers are set aside for the length of this script, and wasmtime is hidden too (the snapshot must not need it).
export VS_AOT_NO_COMPILE=1
unset CC VS_HOST_CC VS_CC_WASM VS_CC_WASM_RESOURCE VS_E_SNAP VS_E_SNAP_COMPILE || true
mkdir -p "$work/bin"
for c in cc gcc clang clang++ c++ g++ as ld ld.lld lld wasm-ld wasmtime; do
  printf '#!/bin/sh\necho "snap-verify: %s is forbidden here" >&2\nexit 69\n' "$c" > "$work/bin/$c"
  chmod +x "$work/bin/$c"
done
export PATH="$work/bin:$PATH"
export WASMTIME_BIN="$work/bin/wasmtime"
hidden=""
for b in cc-wasm cc-wasm-boot; do
  if [ -e "$aot/out/$b" ]; then mv "$aot/out/$b" "$aot/out/$b.snap-verify-hidden"; hidden="$hidden $b"; fi
done
finish() {
  for b in $hidden; do
    if [ -e "$aot/out/$b.snap-verify-hidden" ]; then mv "$aot/out/$b.snap-verify-hidden" "$aot/out/$b"; fi
  done
  rm -rf "$work"
}
trap finish EXIT

fail=0
cd "$tree" || exit 1
echo "======== snap-verify: the first -e, then this commit's snapshot ========"
first=$("$vs" -e '(+ 1 2)' 2> "$work/first.err")
if [ "$first" = 3 ]; then echo "  PASS  first -e (+ 1 2) => 3"
else echo "  FAIL  first -e (+ 1 2) => '$first'"; sed 's/^/    /' "$work/first.err" | head -20; fail=$((fail + 1)); fi

# The build is detached; its directory holds `commit` when it has ended: "<sha>" published, "<sha> failed" not.
state=absent; snapdir=""; waited=0
while [ "$waited" -lt 600 ]; do
  for d in "$cache"/vs/run-e-snap/*/; do
    if [ -f "$d/commit" ]; then
      snapdir=${d%/}
      if grep -q ' failed' "$d/commit"; then state=failed; else state=published; fi
    elif [ -d "$d" ]; then snapdir=${d%/}; state=building; fi
  done
  case "$state" in published|failed) break ;; esac
  sleep 1
  waited=$((waited + 1))
done
native=no
if [ "$state" = published ] && [ -f "$snapdir/snap.img" ] && [ -f "$snapdir/snap.so" ]; then native=yes; fi
if [ "$native" = yes ]; then
  echo "  PASS  snapshot published natively after ${waited} s (snap.img $(wc -c < "$snapdir/snap.img" | tr -d ' ') B, snap.so $(wc -c < "$snapdir/snap.so" | tr -d ' ') B)"
else
  echo "  FAIL  snapshot: $state after ${waited} s, native image: $native (dir: ${snapdir:-none})"
  if [ -n "$snapdir" ] && [ -f "$snapdir/log" ]; then sed 's/^/    log: /' "$snapdir/log" | tail -30; fi
  fail=$((fail + 1))
fi
compiled=no
if [ -n "$snapdir" ] && [ -f "$snapdir/log" ] && grep -E -q 'building module|refusing to compile|is forbidden here|[0-9]+ to compile' "$snapdir/log"; then
  compiled=yes
  echo "  FAIL  the snapshot build tried to compile:"; grep -E 'building module|refusing to compile|is forbidden here|[0-9]+ to compile' "$snapdir/log" | sed 's/^/    /' | head -8
  fail=$((fail + 1))
fi

echo "======== snap-verify: six forms (snapshot vs the packed eval-any) ========"
i=0
for form in '(+ 1 2)' '(+ 1 2 6)' '(* 6 7)' '(str "hello" " " "world")' '(count [1 2 3 4 5])' '(mapv inc [1 2 3])'; do
  i=$((i + 1))
  snap=$("$vs" -e "$form" 2> "$work/snap.err")
  sec=$(VS_E_SNAP=0 "$vs" -e "$form" 2> "$work/nosnap.err")
  if [ -n "$snap" ] && [ "$snap" = "$sec" ]; then
    printf '  PASS  form %d  %s  => %s\n' "$i" "$form" "$(printf '%s' "$snap" | tr '\n' ' ')"
  else
    printf '  FAIL  form %d  %s\n    snapshot: %s\n    eval-any: %s\n' "$i" "$form" "$snap" "$sec"
    fail=$((fail + 1))
  fi
done

# wall time of five snapshot runs (bash's own `time`, seconds with milliseconds), and the peak RSS of one
TIMEFORMAT=%R
walls=""
for k in 1 2 3 4 5; do
  t=$( { time "$vs" -e '(+ 1 2 6)' > /dev/null 2>&1; } 2>&1 )
  walls="$walls $t"
done
rss_kb=""
if /usr/bin/time -f '%M' -o "$work/rss.txt" -- "$vs" -e '(+ 1 2 6)' > /dev/null 2> "$work/rss.err"; then
  rss_kb=$(tr -d ' \n' < "$work/rss.txt")
elif /usr/bin/time -l "$vs" -e '(+ 1 2 6)' > /dev/null 2> "$work/rss.err"; then
  b=$(awk '/maximum resident set size/{print $1}' "$work/rss.err")
  if [ -n "$b" ]; then rss_kb=$((b / 1024)); fi
fi
echo "snapshot -e '(+ 1 2 6)': wall s:$walls · peak RSS ${rss_kb:-unknown} kB · host $(uname -s) $(uname -m)"
if [ -n "$summary" ]; then
  echo "snap-verify  fail=$fail  snapshot=$state  native=$native  compiled=$compiled  build_wait_s=$waited  wall_s=$(echo $walls | tr ' ' ',')  rss_kb=${rss_kb:-}  host=$(uname -s)-$(uname -m)" > "$summary"
fi
if [ "$fail" -ne 0 ]; then echo "snap-verify: FAILED ($fail checks)" >&2; exit 1; fi
echo "snap-verify: the snapshot published with no compile and all six forms matched"
exit 0
