#!/usr/bin/env bash
# test/release/fresh-clone.sh [<branch>] [<dir>] — the release verbs on a FRESH clone with no src/engine/aot/out (John's
# M5 receipt docs/release/receipts/mac-20261206-1702.txt: the first `bin/vs upgrade` compiled the release tool, AOT-built
# the front, then ran a vs-aot the pack does not ship by a path made relative before a cd). Runs bin/vs by a RELATIVE
# path from the clone's root, each verb timed: hydrate, release status, release check (the pinned precompiled tool,
# fetched from the release store, no engine needed), then upgrade (the engine pack, then the records release). Fails on
# any compile (a "compiling" / "building module" / "C files" line), any debug row on the user's terminal, or a red verb;
# exit 3 (PASS for the release, ENGINE-PACK STALE) when upgrade's engine half had to build the front's object.
# The clone and its caches go under <dir> (default /var/tmp/vs-fresh.<pid>; never deleted by this script).
set -uo pipefail
B=${1:-claude/amazing-dijkstra-uj6ahi}; D=${2:-/var/tmp/vs-fresh.$$}
URL=${VS_FRESH_URL:-https://github.com/johnmn3/valuescript}
mkdir -p "$D"; export XDG_CACHE_HOME="$D/cache"
fail() { echo "FRESH-CLONE: FAIL at $1"; exit 1; }
t=$(date +%s); git clone -q --depth 1 -b "$B" "$URL" "$D/vs" || fail clone; echo "STEP clone $(( $(date +%s) - t ))s $(git -C "$D/vs" rev-parse --short=10 HEAD)"
cd "$D/vs" || fail cd
[ -e src/engine/aot/out ] && fail "clone-has-out"
step() { local name=$1; shift; local t=$(date +%s); "$@" > "$D/$name.out" 2>&1; local rc=$?
  echo "STEP $name rc=$rc $(( $(date +%s) - t ))s: $(tail -1 "$D/$name.out" | cut -c1-200)"
  if grep -E -q 'compiling toolchain|building module|C files|^(S|E|Z|I|B|L|N|V) [0-9]|^LINK-TEMPLATE' "$D/$name.out"; then
    grep -E -m3 'compiling toolchain|building module|C files|^(S|E|Z|I|B|L|N|V) [0-9]|^LINK-TEMPLATE' "$D/$name.out"; fail "$name-compiled-or-debug"; fi
  [ $rc = 0 ] || { cat "$D/$name.out"; fail "$name"; }; }
step hydrate bin/vs hydrate
grep -q 'RELEASE hydrate: none -> ' "$D/hydrate.out" || fail hydrate-line
step status bin/vs release status
grep -q 'installed (current)' "$D/status.out" || fail status-line
step check bin/vs release check
grep -q 'RELEASE-CHECK: OK' "$D/check.out" || fail check-line
# upgrade = the engine pack, then the records release. The release half must compile nothing; the engine half builds the
# front's object locally when the pinned pack lacks it — that is the PACK's staleness (re-pack on CI), reported apart
t=$(date +%s); bin/vs upgrade > "$D/upgrade.out" 2>&1; rc=$?
echo "STEP upgrade rc=$rc $(( $(date +%s) - t ))s"
[ $rc = 0 ] || { cat "$D/upgrade.out"; fail upgrade; }
grep -q '^RELEASE hydrate: ' "$D/upgrade.out" || fail upgrade-release-line
if grep -E -q 'compiling toolchain|^(S|E|Z|I|B|L|N|V) [0-9]|^LINK-TEMPLATE' "$D/upgrade.out"; then fail upgrade-release-compiled-or-debug; fi
stale=$(grep -oE 'building module [^ ]+ [0-9a-f]+ \(key [0-9a-f]+\)' "$D/upgrade.out" | tr '\n' ';')
if [ -n "$stale" ]; then
  echo "FRESH-CLONE: PASS (the release verbs) · ENGINE-PACK STALE: the pinned $(uname -s)-$(uname -m) pack lacks $stale — compiled locally; re-pack ($D)"
  exit 3
fi
echo "FRESH-CLONE: PASS ($D)"
