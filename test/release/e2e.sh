#!/usr/bin/env bash
# test/release/e2e.sh <release.wasm> — the release verbs end to end on a scratch tree (docs/release-model-PLAN.md §10
# steps 2-4, §11): base 0.9.4 -> delta 0.9.4.1 -> hydrate -> delta 0.9.4.2 -> upgrade (hydrate) -> refreeze 0.9.5 ->
# hydrate; and THE CAP GATE from the files: the negative fixture test/fixtures/release/caps/delta-unauth-cap refused
# at cut (RELEASE.edn unchanged), and a forged delta (written past the cut, pinned by hand) refused at hydrate with
# `current` unchanged. Prints E2E: PASS (exit 0) or the first failing step (exit 1).
set -uo pipefail
W=${1:?usage: e2e.sh <release.wasm>}
VS="$(cd "$(dirname "$0")/../.." && pwd)"
FX="$VS/test/fixtures/release/caps"
T=$(mktemp -d "${TMPDIR:-/tmp}/release-e2e.XXXXXX"); trap 'rm -rf "$T"' EXIT
rel() { wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ "$W" "$@"; }
fail() { echo "E2E: FAIL at $1"; exit 1; }
tree=$T/tree store=$T/store cache=$T/cache
mkdir -p "$tree/release/caps" "$tree/records/fixture.pure/f" "$tree/records/fixture.pure/g" "$tree/records/fixture.env/h"
printf 'vs-record 1\nname fixture.pure/f\nleaf fn 0 "fixture.pure/g"\n' > "$tree/records/fixture.pure/f/record"; echo fixture.pure/g > "$tree/records/fixture.pure/f/deps"
printf 'vs-record 1\nname fixture.pure/g\n' > "$tree/records/fixture.pure/g/record"; : > "$tree/records/fixture.pure/g/deps"
mkdir -p "$tree/records/fixture.pure/f/built"; echo old > "$tree/records/fixture.pure/f/built/fixture.pure%2fg@111111111111"
printf 'vs-record 1\nname fixture.env/h\nleaf fn 0 "System/getenv"\n' > "$tree/records/fixture.env/h/record"; echo System/getenv > "$tree/records/fixture.env/h/deps"
for lib in pure env; do
  case $lib in pure) c='#{}' r='{}' ;; env) c='#{"wasi:cli/environment"}' r='{"wasi:cli/environment" "fixture.env/h names System/getenv"}' ;; esac
  mkdir -p "$tree/release/caps/fixture"
  printf ";; fixture library %s\n" "$lib" > "$tree/release/caps/fixture/$lib.caps.edn"; echo "{:caps $c :dynamic false :library \"fixture/$lib\" :namespaces #{\"fixture.$lib\"} :review $r}" >> "$tree/release/caps/fixture/$lib.caps.edn"
done
rel base "$tree" 0.9.4 "$store" | tee "$T/o" | grep -q 'RELEASE base 0.9.4' || { cat "$T/o"; fail base; }
rel check "$tree" | grep -q 'RELEASE-CHECK: OK 0.9.4 ' || fail check
rel status "$tree" "$cache" | grep -q '0.9.4 pinned · none installed' || fail status-none
# G4 layout: a flat release/caps/<ns>.caps.edn (the census bootstrap's) is refused, not skipped; a file whose :library is not its path is refused
cp "$tree/release/caps/fixture/pure.caps.edn" "$tree/release/caps/flat.caps.edn"
rel check "$tree" > "$T/o"; rc=$?
[ $rc = 1 ] && grep -q 'flat caps file' "$T/o" || { cat "$T/o"; fail flat-caps-refused; }
rm "$tree/release/caps/flat.caps.edn"
sed 's/fixture\/pure/fixture\/other/' "$tree/release/caps/fixture/pure.caps.edn" > "$tree/release/caps/fixture/liar.caps.edn"
rel check "$tree" > "$T/o"; rc=$?
[ $rc = 1 ] && grep -q 'names library "fixture/other", not fixture/liar' "$T/o" || { cat "$T/o"; fail misnamed-caps-refused; }
rm "$tree/release/caps/fixture/liar.caps.edn"
# delta 1: g rewritten (still pure)
printf 'vs-record 1\nname fixture.pure/g\nleaf fn 0 "str"\n' > "$T/g1"; echo "records/fixture.pure/g/record fn fixture.pure/g base" > "$T/rows1"
rel delta "$tree" "$store" fixture/pure "$T/rows1" records/fixture.pure/g/record "$T/g1" | grep -q 'RELEASE delta 0.9.4.1' || fail delta1
rel hydrate "$tree" "$store" "$cache" | tee "$T/o" | grep -q 'none -> 0.9.4.1' || { cat "$T/o"; fail hydrate1; }
cmp -s "$cache/layout/$(head -1 "$cache/current")/records/fixture.pure/g/record" "$T/g1" || fail layout1
# THE CAP GATE at cut: the negative fixture refused, the manifest unchanged
cp "$tree/release/RELEASE.edn" "$T/m1"
echo "records/fixture.pure/f/record fn fixture.pure/f base" > "$T/rowsx"
rel delta "$tree" "$store" fixture/pure "$T/rowsx" records/fixture.pure/f/record "$FX/delta-unauth-cap/records/fixture.pure/f/record" \
  records/fixture.pure/f/deps "$FX/delta-unauth-cap/records/fixture.pure/f/deps" > "$T/o"; rc=$?
[ $rc = 1 ] && grep -q 'CAP REFUSED: record fixture.pure/f (library fixture/pure) reaches wasi:cli/environment' "$T/o" || { cat "$T/o"; fail cut-refusal; }
cmp -s "$tree/release/RELEASE.edn" "$T/m1" || fail cut-left-manifest
# delta 2 (f, pure) and upgrade
printf 'vs-record 1\nname fixture.pure/f\n' > "$T/f2"; echo "records/fixture.pure/f/record fn fixture.pure/f base" > "$T/rows2"
rel delta "$tree" "$store" fixture/pure "$T/rows2" records/fixture.pure/f/record "$T/f2" | grep -q 'RELEASE delta 0.9.4.2' || fail delta2
# the swarm verb on a tree BEHIND the chain (its f and g are the base's, both superseded): refused, manifest unchanged
cp "$tree/release/RELEASE.edn" "$T/m3"
rel cut "$tree" "$store" fixture/pure > "$T/o"; rc=$?
[ $rc = 1 ] && grep -q 'in this tree is the version before delta' "$T/o" || { cat "$T/o"; fail cut-behind; }
cmp -s "$tree/release/RELEASE.edn" "$T/m3" || fail cut-behind-manifest
rel status "$tree" "$cache" | grep -q '0.9.4.2 pinned · 0.9.4.1 installed' || fail status-behind
rel hydrate "$tree" "$store" "$cache" | grep -q '0.9.4.1 -> 0.9.4.2' || fail upgrade
# refreeze -> 0.9.5, byte-identical and reproducible (the tool refuses otherwise), then hydrate onto it
rel refreeze "$tree" "$store" | tee "$T/o" | grep -q 'RELEASE refreeze 0.9.4.2 -> 0.9.5: .* byte-identical to base + 2 deltas · reproducible' || { cat "$T/o"; fail refreeze; }
rel check "$tree" | grep -q 'RELEASE-CHECK: OK 0.9.5 ' || fail check-refrozen
rel hydrate "$tree" "$store" "$cache" | grep -q '0.9.4.2 -> 0.9.5' || fail hydrate-refrozen
# THE CAP GATE at hydrate: the unauthorized delta written past the cut and pinned by hand
cp "$tree/release/RELEASE.edn" "$T/m2"; cur=$(cat "$cache/current")
base=$(grep -oE ':sha256 "[0-9a-f]{64}"' "$T/m2" | head -1 | grep -oE '[0-9a-f]{64}')
bundle=$(grep -oE ':bundle "[0-9a-f]{64}"' "$T/m2" | grep -oE '[0-9a-f]{64}')
mkdir -p "$T/forge/META-INF/vs" "$T/forge/records/fixture.pure/f"
cp "$FX/delta-unauth-cap/records/fixture.pure/f/record" "$FX/delta-unauth-cap/records/fixture.pure/f/deps" "$T/forge/records/fixture.pure/f/"
echo "{:image {:base \"$base\" :cap-verdict {:against \"$bundle\" :checked 1 :ok true} :delta true :library \"fixture/pure\" :owner-grants #{} :parent \"$base\" :touches {\"fixture.pure/f\" \"base\"}}}" > "$T/forge/META-INF/vs/caps.edn"
echo "records/fixture.pure/f/record fn fixture.pure/f base" > "$T/forge/META-INF/vs/delta.manifest"
python3 -c 'import sys,os,zipfile
z=zipfile.ZipFile(sys.argv[2],"w",zipfile.ZIP_STORED)
for r,_,fs in os.walk(sys.argv[1]):
    for f in sorted(fs): p=os.path.join(r,f); z.write(p,os.path.relpath(p,sys.argv[1]))
z.close()' "$T/forge" "$T/forged.jar" || fail forge-zip
fh=$(rel put "$store" "$T/forged.jar")
python3 - "$tree/release/RELEASE.edn" "$fh" "$base" <<'PY' || fail forge-pin
import sys,re
p,h,b=sys.argv[1:]; s=open(p).read()
s=s.replace(':chain []', ':chain [{:cap-verdict {:checked 1 :ok true} :d 1 :parent "%s" :sha256 "%s"}]' % (b,h))
i=s.rindex(':version "0.9.5"'); s=s[:i]+':version "0.9.5.1"'+s[i+len(':version "0.9.5"'):]
open(p,'w').write(s)
PY
grep -q '0.9.5.1' "$tree/release/RELEASE.edn" || fail forge-version
rel hydrate "$tree" "$store" "$cache" > "$T/o"; rc=$?
[ $rc = 1 ] && grep -q 'RELEASE REFUSED 0.9.5.1: delta 1: CAP REFUSED: record fixture.pure/f' "$T/o" || { cat "$T/o"; fail hydrate-refusal; }
[ "$(cat "$cache/current")" = "$cur" ] || fail hydrate-moved-current
grep -q ':version "0.9.5"' "$cache/installed.edn" || fail hydrate-moved-installed
# THE SWARM VERB from a tree in sync with 0.9.5 (f2, g1): an env-reaching edit refused at cut, then a pure edit cut,
# hydrated, laid out
cp "$T/m2" "$tree/release/RELEASE.edn"; cp "$T/g1" "$tree/records/fixture.pure/g/record"; cp "$T/f2" "$tree/records/fixture.pure/f/record"
rel cut "$tree" "$store" fixture/pure > "$T/o"; rc=$?
[ $rc = 1 ] && grep -q 'no records differ' "$T/o" || { cat "$T/o"; fail cut-nothing; }
printf 'vs-record 1\nname fixture.pure/g\nleaf fn 0 "System/getenv"\n' > "$tree/records/fixture.pure/g/record"
rel cut "$tree" "$store" fixture/pure > "$T/o"; rc=$?
[ $rc = 1 ] && grep -q 'CAP REFUSED: record fixture.pure/f .*System/getenv' "$T/o" || { cat "$T/o"; fail cut-tree-refusal; }
printf 'vs-record 1\nname fixture.pure/g\nleaf fn 0 "count"\n' > "$tree/records/fixture.pure/g/record"
rel cut "$tree" "$store" fixture/pure | tee "$T/o" | grep -q 'RELEASE delta 0.9.5.1: .* records 1 ' || { cat "$T/o"; fail cut-tree; }
rel hydrate "$tree" "$store" "$cache" | tee "$T/o" | grep -q '0.9.5 -> 0.9.5.1' || { cat "$T/o"; fail hydrate-cut; }
cmp -s "$cache/layout/$(head -1 "$cache/current")/records/fixture.pure/g/record" "$tree/records/fixture.pure/g/record" || fail layout-cut
# A HARVEST'S SHAPE: a built/ stamp renamed (one stamp file added under its definition's built/, the old one gone):
# the stamp belongs to its definition (not a directory of its own), the old stamp is a `del` row, and the hydrated
# layout has the new stamp and not the old
mv "$tree/records/fixture.pure/f/built/fixture.pure%2fg@111111111111" "$T/old-stamp"
echo new > "$tree/records/fixture.pure/f/built/fixture.pure%2fg@222222222222"
rel cut "$tree" "$store" fixture/pure | tee "$T/o" | grep -q 'RELEASE delta 0.9.5.2: .* records 1 ' || { cat "$T/o"; fail cut-stamp; }
dj="$store/sha256/$(grep -oE ':sha256 "[0-9a-f]{64}"' "$tree/release/RELEASE.edn" | tail -1 | grep -oE '[0-9a-f]{64}')"
python3 -c 'import sys,zipfile; print(zipfile.ZipFile(sys.argv[1]).read("META-INF/vs/delta.manifest").decode())' "$dj" \
  | grep -q '^records/fixture.pure/f/built/fixture.pure%2fg@111111111111 del fixture.pure/f ' || fail cut-stamp-del-row
rel hydrate "$tree" "$store" "$cache" | tee "$T/o" | grep -q '0.9.5.1 -> 0.9.5.2' || { cat "$T/o"; fail hydrate-stamp; }
L="$cache/layout/$(head -1 "$cache/current")/records/fixture.pure/f/built"
[ -f "$L/fixture.pure%2fg@222222222222" ] && [ ! -e "$L/fixture.pure%2fg@111111111111" ] || { ls "$L"; fail layout-stamp; }
# THE FRESH CLONE (opt-in: network, ~150 MB): RELEASE_E2E_FRESH=1 runs test/release/fresh-clone.sh against the pushed
# branch — the release verbs on a clone with no engine built, by a relative bin/vs (exit 3: the engine pack is stale)
if [ "${RELEASE_E2E_FRESH:-0}" = 1 ]; then bash "$VS/test/release/fresh-clone.sh" "${RELEASE_E2E_BRANCH:-claude/amazing-dijkstra-uj6ahi}" "$T/fresh"; rc=$?
  [ $rc = 0 ] || [ $rc = 3 ] || fail fresh-clone; fi
echo "E2E: PASS (base, 2 deltas, cut refusal, upgrade, refreeze 0.9.5, hydrate refusal of a forged delta, swarm cut from the tree: behind refused, cap refused, cut + hydrate; a renamed built/ stamp cut as add + del)"
