#!/usr/bin/env bash
# key-touch.sh <base> <head>   what landing <head> onto <base> costs in packs: does it move the source key, which key
#                              inputs it changes, does it change an engine source, does it change the protected kernel set.
#                              Typical: key-touch.sh origin/main origin/disp-1207/<branch>
#
# It compares <base> with THE LANDING: <head> itself when <base> is its ancestor, else the tree `git merge-tree
# --write-tree <base> <head>` makes (no worktree, no ref, nothing written but objects). So a branch forked from an older
# main is charged only for what it brings, never for what main moved since its fork (a plain base..head tree diff
# charges it for main's own harvest: 9,225 records/ files on 2026-12-07).
#
# Prints, one fact a line:
#   base <sha> key <16hex>
#   head <sha> landing <fast-forward|merge clean|merge CONFLICTS> key <16hex>   (then `  conflict <path>` per path)
#   key-touching: yes|no             (check-pin.sh --key <base> vs --key <landing>; yes = both packs go stale)
#   key-function: changed|unchanged  (check-pin.sh's src_key line differs between <base> and the landing: every rev's
#                                     key moves; the integrator rebuilds both packs whatever else the branch holds)
#   key-inputs: <n> files            then one line per changed key-input prefix: `  <prefix>  <count>`
#   engine-sources: changed|unchanged  then `  <name>` per changed file of src/engine/aot/engine-sources.h's ENGINE_SOURCES
#                                     (a standing engine exits 78 on it: a new pack, even where the key did not move)
#   kernel: yes|no                    then `  <file>` per changed file of the protected kernel set below
#
# The key-input filter is check-pin.sh's own (read from the check-pin.sh beside this file, so one definition): a path is
# a key input when check-pin.sh's src_key keeps it. key-inputs is computed from the same filter over `git diff --raw`, so
# key-touching=yes exactly when key-inputs > 0 (the script checks that and says so if it ever disagrees).
# Prefixes are the top-level dir, split one level deeper under src/, test/ and toolchain/ (src/vs, test/perf, ...).
# Reads trees only (ls-tree, diff --raw): no blob is fetched except the two small files it parses, so it is fast on the
# partial (blob:none) clone. Exit 0 always on a successful report; 2 on usage or an unknown rev.
#
# Lives in toolchain/engine-prebuilt/, outside the key: adding or editing it moves no pack.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ $# -eq 2 ] || { echo "usage: key-touch.sh <base> <head>" >&2; exit 2; }
base=$1 head=$2
for r in "$base" "$head"; do
  git rev-parse -q --verify "$r^{commit}" >/dev/null || { echo "key-touch: $r is not a commit here" >&2; exit 2; }
done
bsha=$(git rev-parse --short=10 "$base^{commit}")
hsha=$(git rev-parse --short=10 "$head^{commit}")

# the landing tree
conf=""
if git merge-base --is-ancestor "$base" "$head"; then
  land=$(git rev-parse "$head^{tree}") how=fast-forward
else
  set +e; mt=$(git merge-tree --write-tree --name-only "$base" "$head" 2>/dev/null); rc=$?; set -e
  case $rc in
    0) how="merge clean" ;;
    1) how="merge CONFLICTS"; conf=$(printf '%s\n' "$mt" | sed -n '2,/^$/p' | grep -v '^$' || true) ;;
    *) echo "key-touch: git merge-tree failed (exit $rc; needs git >= 2.38)" >&2; exit 2 ;;
  esac
  land=$(printf '%s\n' "$mt" | head -1)
fi

# the key: check-pin.sh is the one definition (src_key runs git ls-tree -r, which takes a tree as well as a commit)
bkey=$(bash "$here/check-pin.sh" --key "$base")
hkey=$(bash "$here/check-pin.sh" --key "$land")

# the filter: src_key's own grep pattern, lifted from check-pin.sh's src_key (the $'...' string of its grep -Ev line;
# src_key is one line before 2026-12-09 and a function body after, so both are read from its first line to its `}`)
keybody() { awk '/^src_key\(\)/{p=1} p{print} p&&/}$/{exit}'; }
keyline() { git show "$1:toolchain/engine-prebuilt/check-pin.sh" 2>/dev/null | keybody || true; }
pat=$(keybody < "$here/check-pin.sh" | grep -m1 "grep -Ev \\$'" | sed -n "s/.*grep -Ev \\\$'\\(.*\\)' |.*/\\1/p")
[ -n "$pat" ] || { echo "key-touch: cannot read src_key's filter from $here/check-pin.sh" >&2; exit 2; }
pat=$(printf '%b' "$pat")   # the $'...' escapes: \t -> tab, \\. -> \.

echo "base $bsha key $bkey"
echo "head $hsha landing $how key $hkey"
for f in $conf; do echo "  conflict $f"; done
if [ "$bkey" = "$hkey" ]; then echo "key-touching: no"; else echo "key-touching: yes"; fi
if [ "$(keyline "$base")" = "$(keyline "$land")" ]; then echo "key-function: unchanged"; else echo "key-function: changed"; fi

# changed paths (both sides of a rename, mode changes included), as ls-tree-shaped lines so the filter applies verbatim
changed=$(git diff --raw --no-renames -z "$base" "$land" | tr '\0' '\n' | grep -v '^:' | sed 's/^/x x x\t/' || true)
kin=$(printf '%s\n' "$changed" | grep -v '^$' | grep -Ev "$pat" | cut -f2 || true)
# records' sources are out of the key too (check-pin.sh, 2026-12-09): the landing's record sources leave key-inputs
rsrc=$( { echo; git grep -h '^source ' "$land" -- records/ 2>/dev/null | sed 's/^source //' | sort -u || true; } )
kin=$(printf '%s\n' "$kin" | grep -v '^$' | grep -vxFf <(printf '%s\n' "$rsrc" | grep -v '^$'; echo ' ') || true)
n=$(printf '%s\n' "$kin" | grep -c . || true)
echo "key-inputs: $n files"
if [ "$n" -gt 0 ]; then
  printf '%s\n' "$kin" | awk -F/ '{ p = $1; if (NF > 2 && (p == "src" || p == "test" || p == "toolchain")) p = p "/" $2; print p }' \
    | sort | uniq -c | awk '{ printf "  %-28s %d\n", $2, $1 }'
fi
if { [ "$n" -gt 0 ] && [ "$bkey" = "$hkey" ]; } || { [ "$n" -eq 0 ] && [ "$bkey" != "$hkey" ]; }; then
  echo "key-touch: WARNING the path filter and the key disagree (key-inputs $n, keys $bkey/$hkey): trust the keys" >&2
fi

# the engine sources: ENGINE_SOURCES[] of src/engine/aot/engine-sources.h, union of base's and head's lists
esrc() { git show "$1:src/engine/aot/engine-sources.h" 2>/dev/null \
  | sed -n '/ENGINE_SOURCES\[\] = {/,/^ *0};/p' | grep -o '"[^"]*"' | tr -d '"' || true; }
names=$( { esrc "$base"; esrc "$land"; } | sort -u)
ech=$(printf '%s\n' "$changed" | cut -f2 | grep -v '^$' || true)
eng=""
for f in $names; do
  if printf '%s\n' "$ech" | grep -qxF "src/engine/aot/$f"; then eng="$eng $f"; fi
done
if [ -n "$eng" ]; then
  echo "engine-sources: changed"
  for f in $eng; do echo "  $f"; done
else
  echo "engine-sources: unchanged ($(printf '%s\n' "$names" | grep -c .) listed)"
fi

# the protected kernel set (one kernel landing per window: docs/dispatch-1207/PLAN.md §4.3)
kset="boot slab_io vars closures program_runtime thread_word eve hamt hmemo attest"
ker=""
for k in $kset; do
  if printf '%s\n' "$ech" | grep -qxF "src/vs/kernel/wasm/$k.vs"; then ker="$ker src/vs/kernel/wasm/$k.vs"; fi
done
if [ -n "$ker" ]; then
  echo "kernel: yes"
  for f in $ker; do echo "  $f"; done
else
  echo "kernel: no"
fi
