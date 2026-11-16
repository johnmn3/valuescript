#!/usr/bin/env bash
# hint-check.sh <vs-tree> — the first look at a landed pair's hinted reduce: hint_probe compiled and run under the mesh
# at 1 and 4 workers (the dispatch counters), a bare hinted reduce by `vs run`, VS_F5=0 compile of main's vanilla.
set -u -o pipefail
NEW=${1:-/home/user/wt-collate/vs}; S=/home/user/build/scripts/vladder.sh; D=/home/user/build/bench; R=$D/runs; L=$R/hint-check.log; : > $L
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
echo "$(ts) pair $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)" >> $L
bash $S build hint-new $NEW $D/hint/hint_probe.vs >> $L 2>&1
for w in 1 4; do ( cd $D/bin && timeout 60 python3 $NEW/term/hosts/wasmtime/vs-mesh hint-new.threads.wasm --workers $w -- 2>&1 | grep -a 'HINT\|trap\|rror' | sed "s/^/${w}w /" | cut -c1-200 >> $L ); done
mkdir -p $D/hint; cat > $D/hint/h2.vs <<'EOP'
(js/kr.par_reset)
(def a (reduce ^{:combiner +} + 0 (range 100000)))
(println "H2 range:" a "units" (+ (js/kr.par_spawned) (js/kr.par_serial)))
(js/kr.par_reset)
(def v (vec (range 1000)))
(def b (reduce ^{:combiner +} + 0 v))
(println "H2 vector var:" b "units" (+ (js/kr.par_spawned) (js/kr.par_serial)))
(js/kr.par_reset)
(def c (reduce ^{:combiner max} max 0 [3 9 2 7]))
(println "H2 max over a literal:" c "units" (+ (js/kr.par_spawned) (js/kr.par_serial)))
(js/kr.par_reset)
(def d (reduce ^{:combiner conj} conj [] (range 10)))
(println "H2 conj:" d "units" (+ (js/kr.par_spawned) (js/kr.par_serial)))
(js/kr.par_reset)
(def e (reduce ^{:combiner +} + 0.5 [1 2 3]))
(println "H2 + with a double init:" e "units" (+ (js/kr.par_spawned) (js/kr.par_serial)))
(defn ug [a b] (+ a b))
(js/kr.par_reset)
(def f (reduce ^{:combiner ug} ug 0 (range 1000)))
(println "H2 a user combiner (refused: serial):" f "units" (+ (js/kr.par_spawned) (js/kr.par_serial)))
(def g (reduce + 0 (range 1000)))
(println "H2 no hint:" g)
EOP
( cd $NEW && timeout 60 ./bin/vs run $D/hint/h2.vs ) > $R/hint-h2.out 2>&1; echo "$(ts) h2 by vs run rc=$? ::" >> $L; grep -a "H2\|^X\|rror" $R/hint-h2.out | cut -c1-200 >> $L
( cd $NEW && VS_F5=0 VS_COMPILE_CACHE=0 timeout 120 ./bin/vs compile /home/user/build/probes/vanilla_main.vs -o $D/bin/van-f5off.wasm ) > $R/build-van-f5off.log 2>&1; echo "$(ts) VS_F5=0 compile of vanilla rc=$? :: $(tail -1 $R/build-van-f5off.log | cut -c1-120)" >> $L
echo "$(ts) HINT-CHECK DONE" >> $L
