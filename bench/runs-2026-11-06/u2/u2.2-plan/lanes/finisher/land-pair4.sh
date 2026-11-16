#!/usr/bin/env bash
# LAND DRIVER PAIR-4 (U2.2 finisher successor seat, HB37): the HB34/HB35
# repair. Pair 3's tree carries 79 records minted by defective pair 2
# (minter af5660254784c243) across the wave-2 walk surface (analyzer /
# macros / core); the sources are innocent. Repair = re-mint those three
# files with the PAIR-1 builder, harvest exactly the records whose bytes
# change (the divergence set — the mint is its own proof), probe the
# resulting pair on the F5 repros, then link + land under pair-1 tooling
# (the pair-3 link arrangement, land-pair3-linkonly2.sh).
#
# Tooling discipline: the nine installed files are swapped to pair 1
# (a7f8941451) BEFORE the mints and stay pair 1 through link+land; the
# tree's tracked wasm files are restored to HEAD at the end (the landed
# pair-4 files are copied in and committed by the seat, as pair 3's were).
# Verdicts from records checks + probe rcs + land output only.
set -u
W=/home/john/j/u22-pickup/vs/.work
P=/home/john/j/u22-pickup
exec 9>"$W/land-pair3.lock"
flock -n 9 || { echo "LOCK-BUSY"; exit 3; }
export PATH=/home/john/.local/bin:$PATH HOME=/home/john
export TMPDIR=/home/john/j/u22-pair4-tmp
mkdir -p "$TMPDIR" "$W/p4s"
step() { echo "STEP $1 $(date -u +%FT%TZ)"; }
fail() { echo "PAIR4LAND-FAIL $1"; git -C "$P" checkout HEAD -- vs/src/vs/kernel/wasm/ 2>/dev/null; exit 1; }
chk() { python3 toolchain/records.py check "$1" 2>/dev/null | grep -E "^RECORDS-CHECK:"; }
echo "LOAD $(cat /proc/loadavg)"
df -h / | tail -1
FREE_G=$(df -BG --output=avail / | tail -1 | tr -dc '0-9')
echo "FREE_G=$FREE_G"
[ "${FREE_G:-0}" -ge 5 ] || fail disk-space
step sync-tree
cd $P || fail cd
git fetch -q origin claude/vs-1brc-u22-finish || fail fetch
git reset -q --hard origin/claude/vs-1brc-u22-finish || fail reset
SRC0=$(git rev-parse HEAD); echo "SRC0=$SRC0"
cd $P/vs || fail cd-vs
step tooling-swap-pair1
git -C "$P" checkout a7f8941451 -- vs/src/vs/kernel/wasm/ || fail swap
echo "builder $(sha256sum src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) core $(sha256sum src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)"
step stage-copy
rm -rf $W/p4s/records; mkdir -p $W/p4s
cp -r records $W/p4s/records || fail copy
chk $W/p4s/records
mint() { step mint-$1; toolchain/mint-records $W/p4s/mintw $W/p4s/records --serial --into-existing "src/vs/$1.vs=src/vs/$1.vs" > $W/p4s/mint-$1.out 2>&1; echo "MINT $1 rc=$? :: $(grep -E '^SERIAL' $W/p4s/mint-$1.out | tail -1)"; chk $W/p4s/records; }
mint analyzer
mint macros
mint core
step check-copy-final
chk $W/p4s/records | grep -E "stale 0" | grep -E "doubled 0" || fail check-copy
step divergence-harvest
diff -rq records $W/p4s/records > $W/p4s/divergence.txt 2>&1 || true
echo "DIVERGENCE-COUNT $(grep -c . $W/p4s/divergence.txt)"
cat $W/p4s/divergence.txt
step sync-live
rsync -a --delete $W/p4s/records/ records/ || fail sync
chk records | grep -E "stale 0" | grep -E "doubled 0" || fail check-live
step commit-records
cd $P && git add vs/records && git commit -q -m "PAIR-4 RECORDS HARVEST: pair-1 re-mint of analyzer/macros/core over the pair-3 tree (repair of the 79 pair-2-minted walk-surface records, HB34/HB35); divergence set in .work/p4s/divergence.txt on J; whole-tree check stale 0 doubled 0" || fail commit
git push -q origin HEAD:refs/heads/claude/vs-1brc-u22-finish || fail push
SRC=$(git rev-parse HEAD); echo "SRC=$SRC"
git ls-remote origin claude/vs-1brc-u22-finish
cd $P/vs
step linkstream
mkdir -p $W/p4s/link
timeout 600 python3 toolchain/records.py linkstream records $W/p4s/link/stream || fail linkstream
step byform-link
timeout 7200 toolchain/byform-link $W/p4s/link $W/p4s/link/stream || fail link
step byform-land
timeout 3600 toolchain/byform-land $W/p4s/link $SRC || fail land
step pair-shas-landdir
( cd $W/p4s/link/land && for f in *; do echo "$f $(sha256sum "$f" | cut -d' ' -f1)"; done )
step probe-pair
cp $W/p4s/link/land/* src/vs/kernel/wasm/ || fail probe-install
echo "probe builder $(sha256sum src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)"
mkdir -p $W/p4s/probe
timeout 900 "$P/vs/bin/vs" compile /home/john/j/u22-runs/agg-validate.vs -o $W/p4s/probe/agg.wasm > $W/p4s/probe/agg.log 2>&1; ARC=$?
echo "PROBE agg-validate rc=$ARC (pair 3: rc=75 X vs.core/strict-equal?)"
tail -3 $W/p4s/probe/agg.log
printf '(ns v4)\n(defn main [] (println (reduce + 0 [1 2 3 4])))\n' > $W/p4s/probe/v4.vs
timeout 900 "$P/vs/bin/vs" compile $W/p4s/probe/v4.vs -o $W/p4s/probe/v4.wasm > $W/p4s/probe/v4.log 2>&1; VRC=$?
echo "PROBE v4-reduce4 rc=$VRC (pair 3: rc=75)"
tail -3 $W/p4s/probe/v4.log
git -C "$P" checkout HEAD -- vs/src/vs/kernel/wasm/ || fail restore
[ "$ARC" = 0 ] && [ "$VRC" = 0 ] || fail probe
echo "PAIR4LAND-DONE $(date -u +%FT%TZ)"
