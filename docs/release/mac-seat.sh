#!/usr/bin/env bash
# mac-seat.sh — the cold-cache verification run on John's Mac, the way a user runs vs (dispatch 1207, Agent C, step C5).
# Run it from the top of a FRESH clone (never ~/src/valuescript), with bash (macOS's /bin/bash 3.2 is fine; zsh never
# parses this file):
#
#   bash docs/release/mac-seat.sh            # writes docs/release/receipts/mac-<YYYYMMDD-HHMM>.txt and prints its path
#
# It uses an empty XDG_CACHE_HOME of its own (mktemp -d), runs each step under nice -n 10 with a bound of SEAT_CAP
# seconds (default 120; perl alarm: macOS has no timeout(1)). A step that hits the bound has its whole process group
# killed, so nothing it started runs on. One step at a time, nothing in parallel but the 5 ms process poll. Steps:
#   1 host, tip, free space
#   2 vs --version (fetches the pack)
#   3 vs upgrade (timed; its phases)
#   4 release check
#   5 -e '(+ 1 2 3)' twice, cold. THE GATE is the FIRST: prints 6, <= 50 ms, and builds nothing in the background
#     (John 2026-12-07: "stop forcing users to compile what can already be pre-compiled, other than the expression or
#     file itself, before they try on the first time" — the install and the upgrade above leave -e prepared)
#   6 settle: wait (cap 600 s) until the background work the first -e started (the expression's native compile, the
#     fast evaluator's build) has ended; records how long that took and what it was; then -e '(+ 1 2 3)' once, warm
#   7 fib 25 -e three times, fib 30 -e once
#   8 a NEW expression: first run, then every 0.5 s until its wall is <= 100 ms (the tier-up), 120 s cap
#   9 the process poll: a compiled -e with ps every 5 ms; a cc-wasm-boot, wasmtime or clang that is a DESCENDANT of
#     that launch is the finding (background builds of earlier steps are not the launch's and are not counted)
#  10 settle again (cap 300 s), stop what is still running against this run's cache, delete the cache
# Wall times are milliseconds (perl Time::HiRes). Nothing here builds a pack, links a pair or compiles the engine; if a
# step starts a compile, the receipt shows it in that step's stderr and that is the finding.
set -u
top=$(cd "$(dirname "$0")/../.." && pwd)
cd "$top" || exit 1
stamp=$(date +%Y%m%d-%H%M)
mkdir -p docs/release/receipts
R="docs/release/receipts/mac-$stamp.txt"
export XDG_CACHE_HOME
XDG_CACHE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/vs-seat-cache.XXXXXX")
now() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
# step <label> <cmd…>: run under nice and the bound, stdout+stderr into the receipt, then `wall <ms> rc <rc>`
CAP=${SEAT_CAP:-120}
# bounded <seconds> <cmd…>: run cmd at nice 10 in its own process group; past the bound, TERM then KILL the whole
# group, exit 142
bounded() {
  perl -e '
    my $s = shift; my $pid = fork; die "fork: $!" unless defined $pid;
    if (!$pid) { setpgrp(0, 0); setpriority(0, 0, 10); exec @ARGV or die "exec: $!" }
    $SIG{ALRM} = sub { kill "TERM", -$pid; sleep 2; kill "KILL", -$pid;
                       print STDERR "seat: exceeded $s s: killed the step and its process group\n"; exit 142 };
    alarm $s; waitpid $pid, 0; exit(($? & 127) ? 128 + ($? & 127) : $? >> 8)' "$@"
}
# background work of this run: its engine binaries, its cache, its per-run temp dirs (not this script's own perl/ps)
ours() { ps -axo pid=,args= | grep -E 'src/engine/aot/out/|vs-run\.|'"$XDG_CACHE_HOME" | grep -vE 'grep -E|ps -axo' ; }
# settle <cap s>: wait until ours() is empty; prints what was running first and how long it took
settle() {
  local cap=$1 t0 t1 first
  t0=$(now); first=$(ours)
  echo "running at the start (pid args):"; echo "${first:-  (nothing)}" | cut -c1-200 | sed 's/^/  /'
  while [ -n "$(ours)" ]; do
    t1=$(now); [ $((t1 - t0)) -ge $((cap * 1000)) ] && { echo "settle: still running after ${cap} s"; return 1; }
    perl -e 'select undef, undef, undef, 0.5'
  done
  t1=$(now); echo "settle: background work ended after $((t1 - t0)) ms"
}
step() {
  local label=$1 t0 t1 rc
  shift
  echo "== $label" >> "$R"
  t0=$(now)
  bounded "$CAP" "$@" >> "$R" 2>&1
  rc=$?
  t1=$(now)
  echo "wall $((t1 - t0)) ms rc $rc" >> "$R"
  LAST_MS=$((t1 - t0))
}

{
  echo "== host"
  uname -a
  sw_vers 2>/dev/null | tr '\n' ' '; echo
  sysctl -n machdep.cpu.brand_string 2>/dev/null
  echo "tip $(git rev-parse HEAD) key $(bash toolchain/engine-prebuilt/check-pin.sh --key HEAD)"
  echo "clone $top  XDG_CACHE_HOME $XDG_CACHE_HOME (empty)"
  ls src/engine/aot/out >/dev/null 2>&1 && echo "WARNING: src/engine/aot/out exists: this is not a fresh clone" || echo "src/engine/aot/out absent (fresh)"
  date
  uptime
  df -h "$top" | tail -1
  echo "wasmtime: $(command -v wasmtime || echo none) $(wasmtime --version 2>/dev/null)"
  echo "cc on PATH: $(command -v cc || echo none)"
} >> "$R" 2>&1

step "vs --version (first launch: fetches and unpacks the pinned engine pack)" bin/vs --version
step "vs upgrade (engine pack, then records; its RELEASE line names fetch/verify/layout)" bin/vs upgrade
step "vs release check" bin/vs release check
n0=$(wc -l < "$R")
step "-e (+ 1 2 3) #1 (THE GATE: prints 6, <= 50 ms, starts no build)" bin/vs -e '(+ 1 2 3)'
gate=$LAST_MS
first=$(tail -n +"$((n0 + 1))" "$R")
step "-e (+ 1 2 3) #2" bin/vs -e '(+ 1 2 3)'
echo "== settle (the background work the cold runs started; cap 600 s)" >> "$R"
settle 600 >> "$R" 2>&1
step "-e (+ 1 2 3) #3, after the settle (warm; informative, not the gate)" bin/vs -e '(+ 1 2 3)'
warm=$LAST_MS
fib='(do (defn- fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (println (fib 25)))'
step "fib 25 -e #1" bin/vs -e "$fib"
step "fib 25 -e #2" bin/vs -e "$fib"
step "fib 25 -e #3" bin/vs -e "$fib"
step "fib 30 -e" bin/vs -e '(do (defn- fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (println (fib 30)))'

# a NEW expression (a name this clone has never seen): its first run, then every 0.5 s until a run's wall is <= 100 ms
nonce="s$(date +%s)"
newe="(do (defn- $nonce [n] (if (< n 2) n (+ ($nonce (- n 1)) ($nonce (- n 2))))) (println ($nonce 25)))"
echo "== new expression tier-up: $newe" >> "$R"
start=$(now)
tier=""
i=0
while :; do
  i=$((i + 1))
  t0=$(now)
  out=$(bounded 120 bin/vs -e "$newe" 2>&1 | tail -1)
  t1=$(now)
  echo "run $i at +$((t0 - start)) ms: wall $((t1 - t0)) ms -> $out" >> "$R"
  if [ $((t1 - t0)) -le 100 ]; then tier=$((t1 - start)); break; fi
  if [ $((t1 - start)) -ge 120000 ]; then break; fi
  perl -e 'select undef, undef, undef, 0.5'
done
if [ -n "$tier" ]; then echo "tier-up: ${tier} ms after the first run started ($i runs)" >> "$R"
else echo "tier-up: not within 120 s of the first run ($i runs)" >> "$R"; fi

# the process poll: a compiled -e launched as a child of the poller, ps every 5 ms; a cc-wasm-boot, wasmtime or clang
# among the launch's descendants is the finding. Anything else running is listed, not counted. The form is
# (+ 1 2 3): step 6's settle saw its native compile end, so it is the one -e form this run knows is compiled (a form
# still being tiered up starts its compile as the launch's own child, which this poll would count).
echo "== process poll during a compiled -e (5 ms)" >> "$R"
echo "running before the launch (not counted):" >> "$R"; ours | cut -c1-200 | sed 's/^/  /' >> "$R"
perl -MTime::HiRes=sleep -MPOSIX=:sys_wait_h -e '
  my $pid = fork; die "fork: $!" unless defined $pid;
  if (!$pid) { setpriority(0, 0, 10); exec @ARGV or die "exec: $!" }
  my (%seen, $polls);
  while (waitpid($pid, WNOHANG) == 0) {
    my (%par, %comm);
    for (`ps -axo pid=,ppid=,comm=`) { /^\s*(\d+)\s+(\d+)\s+(.*)$/ or next; $par{$1} = $2; $comm{$1} = $3 }
    for my $p (keys %par) {
      next unless $comm{$p} =~ /cc-wasm-boot|wasmtime|clang/;
      my ($q, $n) = ($par{$p}, 0);
      while ($q > 1 && $n++ < 64) { if ($q == $pid) { $seen{$comm{$p}}++; last } $q = $par{$q} // 0 }
    }
    $polls++; sleep 0.005;
  }
  my $rc = $?;
  print STDERR "poll: $polls polls; ", (%seen ? "SEEN under the launch: " . join(" ", sort keys %seen)
                                               : "none of cc-wasm-boot, wasmtime, clang under the launch"), "\n";
  exit(($rc & 127) ? 128 + ($rc & 127) : $rc >> 8)' bin/vs -e '(+ 1 2 3)' >> "$R" 2>&1

{
  echo "== summary"
  g=PASS; why=""
  [ "$gate" -le 50 ] || { g=FAIL; why="$why slower than 50 ms;"; }
  printf '%s\n' "$first" | grep -qx 6 || { g=FAIL; why="$why did not print 6;"; }
  ! printf '%s\n' "$first" | grep -q 'in the background' || { g=FAIL; why="$why started a background build;"; }
  echo "gate: $g: -e (+ 1 2 3) FIRST run after the install, ${gate} ms (bar <= 50 ms, prints 6, builds nothing)${why:+ —$why}; after the settle ${warm} ms"
  grep -E '^wall|^tier-up|^poll|^settle' "$R" | tr '\n' ';'; echo
  date
  uptime
} >> "$R"
echo "== cleanup: settle (cap 300 s), then stop what still runs against this run's cache" >> "$R"
settle 300 >> "$R" 2>&1 || {
  left=$(ours | awk '{print $1}')
  echo "stopping: $left" >> "$R"
  [ -n "$left" ] && kill $left 2>/dev/null
}
rm -rf "$XDG_CACHE_HOME"
echo "$R"
