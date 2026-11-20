#!/usr/bin/env bash
# LAND DRIVER PAIR-3 (finisher successor seat): serial mints of the three
# changed compiler files (analyzer/macros/core) into a staged copy of the
# pair-2 records -> asserted check (stale 0 / doubled 0) -> rsync to live ->
# harvest commit + push -> linkstream -> byform-link -> byform-land ->
# land-dir pair shas. Verdicts from records checks + land output only;
# mint rc is polluted by the global check until the last file lands
# (pair-2 lesson), so mints are judged by their SERIAL line + check.
set -u
W=/home/john/j/u22-pickup/vs/.work
P=/home/john/j/u22-pickup
exec 9>"$W/land-pair3.lock"
flock -n 9 || { echo "LOCK-BUSY"; exit 3; }
export PATH=/home/john/.local/bin:$PATH HOME=/home/john
step() { echo "STEP $1 $(date -u +%FT%TZ)"; }
fail() { echo "PAIR3LAND-FAIL $1"; exit 1; }
chk() { python3 toolchain/records.py check "$1" 2>/dev/null | grep -E "^RECORDS-CHECK:"; }
echo "LOAD $(cat /proc/loadavg)"
cd $P/vs || fail cd
step stage-copy
rm -rf $W/p3s; mkdir -p $W/p3s
cp -r records $W/p3s/records || fail copy
chk $W/p3s/records
mint() { step mint-$1; toolchain/mint-records $W/p3s/mintw $W/p3s/records --serial --into-existing "src/vs/$1.vs=src/vs/$1.vs" > $W/p3s/mint-$1.out 2>&1; echo "MINT $1 rc=$? :: $(grep -E '^SERIAL' $W/p3s/mint-$1.out | tail -1)"; chk $W/p3s/records; }
mint analyzer
mint macros
mint core
step check-copy-final
chk $W/p3s/records | grep -E "stale 0" | grep -E "doubled 0" || fail check-copy
step sync-live
rsync -a --delete $W/p3s/records/ records/ || fail sync
chk records | grep -E "stale 0" | grep -E "doubled 0" || fail check-live
step commit-records
cd $P && git add vs/records && git commit -q -m "PAIR-3 RECORDS HARVEST: serial mints of analyzer/macros/core over the pair-3 assembly (ENGINE+HOOKFWD merges, rangearm arm (c), adapter alpha) on the pair-2 records; whole-tree check stale 0 doubled 0" || fail commit
git push -q origin HEAD:refs/heads/claude/vs-1brc-u22-finish || fail push
SRC=$(git rev-parse HEAD); echo "SRC=$SRC"
git ls-remote origin claude/vs-1brc-u22-finish
cd $P/vs
step linkstream
mkdir -p $W/p3s/link
timeout 600 python3 toolchain/records.py linkstream records $W/p3s/link/stream || fail linkstream
step byform-link
timeout 7200 toolchain/byform-link $W/p3s/link $W/p3s/link/stream || fail link
step byform-land
timeout 3600 toolchain/byform-land $W/p3s/link $SRC || fail land
step pair-shas-landdir
sha256sum $W/p3s/link/land/valuescript.wasm $W/p3s/link/land/valuescript-core.wasm
echo "PAIR3LAND-DONE $(date -u +%FT%TZ)"
