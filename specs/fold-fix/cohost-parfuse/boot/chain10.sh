#!/bin/bash
# chain10.sh <boot.wasm> — the cohost-on-VS chain on the installed pair, after the boot program is built: the boot program
# runs record-emit10.repl (stock core.clj booted through cohost with the :vs policy seam, vanilla 1BRC through
# cohost.boot/eval-str, the session recorded and emitted as /home/user/w/cp10/cohost_vanilla10.vs), the emitted file's
# row-path census, then cp6/mesh-run.sh measures it through `vs mesh` on NK1 (/home/user/work/nk1). ONE log on stdout;
# failures write DIE. Replaces chain9.sh (lost with its box): no post-emit patch — emit-cp.repl writes the host's
# defonce itself.
set -uo pipefail
V=/home/user/valuescript; D=$V/specs/fold-fix/cohost-parfuse; OUT=/home/user/w/cp10; B=${1:?boot.wasm}
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
mkdir -p $OUT /home/user/w/nk1
[ -s /home/user/w/nk1/v2k.txt ] || head -2000 /home/user/work/nk1/v500k.txt > /home/user/w/nk1/v2k.txt
say "CHAIN10 boot=$(sha256sum $B | cut -c1-16) cohost=$(git -C /home/user/wt/cohost-main rev-parse --short=9 HEAD) load=$(cut -d' ' -f1 /proc/loadavg)"
timeout 3600 bash $D/boot/boot.sh run $B $D/boot/record-emit10.repl > $OUT/record.log 2>&1
grep -aE 'BOOT:|ROW-PATH|CHECK:|STAGE|EMIT:|EVAL-STR THREW|DIE|RUN rc' $OUT/record.log | cut -c1-300 | sed 's/^/  /'
[ -s $OUT/cohost_vanilla10.vs ] || { say "DIE no emitted program"; tail -20 $OUT/record.log | cut -c1-300; exit 1; }
E=$OUT/cohost_vanilla10.vs
# an EXPANDED stock defonce reads a gensym'd local, (.hasRoot v__N); defonce's own macro body keeps (.hasRoot v#) as template data
say "EMITTED $(wc -c < $E) B sha $(sha256sum $E | cut -c1-16) · host defonces $(grep -o 'clojure.core/defonce' $E | wc -l) · expanded defonce shapes left $(grep -o '(\.hasRoot v__[0-9]' $E | wc -l)"
# THE GATE BEFORE THE GRID: the warm call (compile + one cold v500k run at 1 worker) with mesh-run.sh's own switches, so
# its compile is the one the grid's calls reuse (THE MESH RUN CACHE keys on them). The last emitted program folded v500k
# in ~1,018 s; the grid is 12 runs with m5 at 10x the rows, so it runs only when the first fold is near the bar (38 ms).
CS=/home/user/wt/cohost-main/src N=/home/user/work/nk1
export VS_HOST_ROOTS=$CS VS_CLJ_ROOTS=$CS VS_JAVA_QUOTED=0 VS_RUNG=why VS_ROW_TRACE=1
cd $OUT; s=$(date +%s)
VS_MESH_FOLD=0 timeout 5400 $V/bin/vs mesh "$E" --workers 1 -- $N/v500k.txt 250000 phases > $OUT/warm.out 2> $OUT/warm.err; rc=$?
fm=$(grep -ao 'fold-ms [0-9]*' $OUT/warm.out | cut -d' ' -f2)
say "WARM rc=$rc $(( $(date +%s) - s ))s fold-ms ${fm:-?} $(grep -a '^MAIN' $OUT/warm.out | cut -c1-200)"
[ $rc = 0 ] && [ -n "$fm" ] || { say "DIE warm"; grep -a -E '^X |^E |Unable|rror|trap' $OUT/warm.err | sort | uniq -c | sort -rn | head -12 | cut -c1-260; exit 1; }
if [ "$fm" -gt 60000 ]; then say "GRID SKIPPED: the first fold took ${fm} ms (bar 38 ms); the row path is still slow"; exit 0; fi
bash $D/cp6/mesh-run.sh $E $N
say "CHAIN10-END"
