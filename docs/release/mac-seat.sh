#!/usr/bin/env bash
# mac-seat.sh — the cold-cache verification run on John's Mac, the way a user runs vs (dispatch 1207, Agent C, step C5).
# Run it from the top of a FRESH clone (never ~/src/valuescript), with bash (macOS's /bin/bash 3.2 is fine; zsh never
# parses this file):
#
#   bash docs/release/mac-seat.sh            # writes docs/release/receipts/mac-<YYYYMMDD-HHMM>.txt and prints its path
#
# It uses an empty XDG_CACHE_HOME of its own (mktemp -d), runs each step under nice -n 10 with a 120 s bound (perl
# alarm: macOS has no timeout(1)), one step at a time, nothing in parallel but the 5 ms process poll. Steps, in order:
#   1 host, tip, free space          4 release check               7 fib 30 -e once
#   2 vs --version (fetches the pack) 5 -e '(+ 1 2 3)' twice (gate:  8 a NEW expression: first run, then every 0.5 s
#   3 vs upgrade (timed; its phases)    6, second <= 50 ms)            until its wall is <= 100 ms (the tier-up), 120 s cap
#                                    6 fib 25 -e three times       9 the process poll during a compiled -e (no cc-wasm-boot
#                                                                     or wasmtime may appear)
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
step() {
  local label=$1 t0 t1 rc
  shift
  echo "== $label" >> "$R"
  t0=$(now)
  nice -n 10 perl -e '$s = shift; alarm $s; exec @ARGV or die "exec: $!"' 120 "$@" >> "$R" 2>&1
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
step "-e (+ 1 2 3) #1" bin/vs -e '(+ 1 2 3)'
step "-e (+ 1 2 3) #2 (gate: prints 6, <= 50 ms)" bin/vs -e '(+ 1 2 3)'
gate=$LAST_MS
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
  out=$(nice -n 10 perl -e '$s = shift; alarm $s; exec @ARGV or die' 120 bin/vs -e "$newe" 2>&1 | tail -1)
  t1=$(now)
  echo "run $i at +$((t0 - start)) ms: wall $((t1 - t0)) ms -> $out" >> "$R"
  if [ $((t1 - t0)) -le 100 ]; then tier=$((t1 - start)); break; fi
  if [ $((t1 - start)) -ge 120000 ]; then break; fi
  perl -e 'select undef, undef, undef, 0.5'
done
echo "tier-up: ${tier:-not within 120 s} ms after the first run started ($i runs)" >> "$R"

# the process poll: a compiled -e (fib 25, warm) with ps every 5 ms; any cc-wasm-boot or wasmtime is a finding
echo "== process poll during a compiled -e (5 ms)" >> "$R"
poll="$XDG_CACHE_HOME/poll.txt"
perl -MTime::HiRes=sleep -e 'my $end = time + 15; while (time < $end) { my @p = `ps -axo comm`; print grep { /cc-wasm-boot|wasmtime|clang/ } @p; sleep 0.005; last if -e $ARGV[0] }' "$poll.done" > "$poll" 2>/dev/null &
pp=$!
bin/vs -e "$fib" >> "$R" 2>&1
: > "$poll.done"
wait "$pp" 2>/dev/null
if [ -s "$poll" ]; then echo "poll: SEEN $(sort -u "$poll" | tr '\n' ' ')" >> "$R"; else echo "poll: none of cc-wasm-boot, wasmtime, clang seen" >> "$R"; fi

{
  echo "== summary"
  echo "gate: -e (+ 1 2 3) second run ${gate} ms (bar <= 50 ms)"
  grep -E '^wall|^tier-up|^poll' "$R" | tr '\n' ';'; echo
  date
  uptime
} >> "$R"
rm -rf "$XDG_CACHE_HOME"
echo "$R"
