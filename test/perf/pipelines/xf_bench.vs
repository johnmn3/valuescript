;; xf_bench.vs — lazy-seq pipelines vs transducer pipelines on the shipped VS runtime, one thread.
;; The measurement behind docs/transducers-from-the-ground-up.md §4 (Table A).
;;
;;   vs compile test/perf/pipelines/xf_bench.vs -o xf_bench.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ xf_bench.wasm
;;
;; Each ROW: the variant, n, its result (the sum variants must agree; the count variants answer n/2), wall ms by
;; System/nanoTime, and the vs.memstat lap over the call: bytes allocated, bytes freed by the lap, kept = alloc - freed,
;; slab pages after. One call of a fn per row, so L24's scope per fn body applies.
;;
;; RE-MEASURED 2026-12-11 5:49-6:00 PM ET on the shipped pair of main 118cc688a50 (`bin/vs run`, 4 cores), with the
;; sink-alone rows added for type-system unit 5: the rows are docs/receipts/2026-12-11-type-system-phase0/README.md §7
;; and u5-step0-rows.txt, the bar and the expected delta per row docs/type-system/U5-fused-pipelines.md §5.1. The block
;; below is the 2026-11-05 measurement the transducers doc cites; it is history, not this pair's numbers.
;;
;; MEASURED 2026-11-05 2:01-2:04 PM ET, pair e000a1ff8 (builder d96a5aa51e72963b / core d05c7d289148e479), wasmtime
;; 45.0.1, 4 cores, 15 GB, no mesh host; compile 8.9 s warm:
;;   SIZE 10000
;;   ROW loop n=10000 result=25000000 ms=0 alloc=70112 freed=7136 kept=62976 pages=785
;;   ROW transduce n=10000 result=25000000 ms=115 alloc=14113952 freed=14067264 kept=46688 pages=785
;;   ROW into-xf n=10000 result=5000 ms=88 alloc=19560928 freed=19552640 kept=8288 pages=785
;;   ROW filterv-mapv n=10000 result=5000 ms=31 alloc=5447808 freed=5450400 kept=-2592 pages=785
;;   ROW eduction n=10000 result=25000000 ms=127 alloc=14627040 freed=14400416 kept=226624 pages=801
;;   ROW sequence n=10000 result=25000000 ms=118 alloc=14621536 freed=14394912 kept=226624 pages=801
;;   ROW thread-last n=10000 result=25000000 ms=240 alloc=31338416 freed=30838864 kept=499552 pages=817
;;   ROW thread-last-nofuse n=10000 result=25000000 ms=105 alloc=12019488 freed=11317632 kept=701856 pages=833
;;   ROW lazy-nested n=10000 result=25000000 ms=103 alloc=12019488 freed=11317632 kept=701856 pages=833
;;   ROW seq-walk n=10000 result=10000 ms=91 alloc=11083744 freed=10198240 kept=885504 pages=833
;;   ROW vec-lazy n=10000 result=5000 ms=100 alloc=13189312 freed=12487424 kept=701888 pages=833
;;   ROW hold-head n=10000 result=50000000 ms=114 alloc=13001520 freed=12299664 kept=701856 pages=833
;;   ROW iterate-take-xf n=10000 result=49995000 ms=460 alloc=83953888 freed=70050720 kept=13903168 pages=1073
;;   ROW iterate-take-lazy n=10000 result=49995000 ms=832 alloc=146104960 freed=118485312 kept=27619648 pages=1313
;;   SIZE 100000
;;   ROW loop n=100000 result=2500000000 ms=0 alloc=70144 freed=7168 kept=62976 pages=1313
;;   ROW transduce n=100000 result=2500000000 ms=1315 alloc=165713536 freed=162482624 kept=3230912 pages=1457
;;   ROW into-xf n=100000 result=50000 ms=944 alloc=206747872 freed=203670592 kept=3077280 pages=1601
;;   ROW filterv-mapv n=100000 result=50000 ms=427 alloc=67850496 freed=64784128 kept=3066368 pages=1793
;;   ROW eduction n=100000 result=2500000000 ms=1376 alloc=168431616 freed=158854208 kept=9577408 pages=1873
;;   ROW sequence n=100000 result=2500000000 ms=1425 alloc=168426112 freed=158848704 kept=9577408 pages=1953
;;   ROW thread-last n=100000 result=2500000000 ms=2433 alloc=319029904 freed=308213072 kept=10816832 pages=2049
;;   ROW thread-last-nofuse n=100000 result=2500000000 ms=1075 alloc=132251552 freed=113426688 kept=18824864 pages=2193
;;   ROW lazy-nested n=100000 result=2500000000 ms=1083 alloc=132251552 freed=113426688 kept=18824864 pages=2273
;;   ROW seq-walk n=100000 result=100000 ms=933 alloc=124389760 freed=107836096 kept=16553664 pages=2385
;;   ROW vec-lazy n=100000 result=50000 ms=1018 alloc=146272768 freed=127447872 kept=18824896 pages=2433
;;   ROW hold-head n=100000 result=5000000000 ms=1175 alloc=142143280 freed=123318416 kept=18824864 pages=2513
;;   ROW iterate-take-xf n=100000 result=4999950000 ms=5341 alloc=850034400 freed=700771264 kept=149263136 pages=4449
;;   ROW iterate-take-lazy n=100000 result=4999950000 ms=8767 alloc=1468024960 freed=1172565344 kept=295459616 pages=6961
;;   SIZE 1000000
;;   ROW loop n=1000000 result=250000000000 ms=1 alloc=4608 freed=7200 kept=-2592 pages=6961
;;   ROW transduce n=1000000 result=250000000000 ms=12534 alloc=1680249824 freed=1632448480 kept=47801344 pages=8369
;;   ROW into-xf n=1000000 result=500000 ms=9238 alloc=2107542624 freed=2059741280 kept=47801344 pages=10513
;;   ROW filterv-mapv n=1000000 result=500000 ms=3186 alloc=747444096 freed=699643424 kept=47800672 pages=13105
;;   ROW eduction n=1000000 result=250000000000 ms=13649 alloc=1706528160 freed=1605108224 kept=101419936 pages=14609
;;   ROW sequence n=1000000 result=250000000000 ms=13349 alloc=1706522656 freed=1605102720 kept=101419936 pages=16097
;;   ROW thread-last n=1000000 result=250000000000 ms=23942 alloc=3196435440 freed=3085496112 kept=110939328 pages=17633
;;   ROW thread-last-nofuse n=1000000 result=250000000000 ms=10880 alloc=1334651552 freed=1135826688 kept=198824864 pages=19377
;;   ROW lazy-nested n=1000000 result=250000000000 ms=10797 alloc=1334651552 freed=1135826688 kept=198824864 pages=20417
;;   ROW seq-walk n=1000000 result=1000000 ms=9646 alloc=1257489760 freed=1086136096 kept=171353664 pages=21873
;;   ROW vec-lazy n=1000000 result=500000 ms=10057 alloc=1504982144 freed=1306127264 kept=198854880 pages=22641
;;   ROW hold-head n=1000000 result=500000000000 ms=11841 alloc=1433643280 freed=1234818416 kept=198824864 pages=24049
;;   out of memory: no memory left in the slab, building an atom. A compiled program frees only what an atom's write replaces (docs/architecture.md, Memory).
;; The 1,000,000 run died in iterate-take-xf, building an atom, with 24,049 pages (1.5 GB) already claimed by the
;; earlier rows' kept blocks.
;;
;; The compiler's rewrite shapes, read back from the same builder (vs -e):
;;   (auto-explain (->> (range 10) (filter even?) (map inc) (reduce + 0)))
;;   => (reduce + 0 (sequence (comp (filter even?) (map inc)) (range 10)))
;;   (macroexpand-1 '(auto-par>> (range n) (filter even?) (map inc) (reduce + 0)))
;;   => (reduce + 0 (apply concat (pmap-sync (fn [chunk__par] (clojure.core/vec (sequence (comp (filter even?) (map inc)) chunk__par))) (partition-all 1024 (range n)))))
;;   (macroexpand-1 '(=>> (range n) (filter even?) (map inc) (take 5)))
;;   => (apply concat (pmap-sync (fn [chunk__par] (clojure.core/vec (sequence (comp (filter even?) (map inc) (take 5)) chunk__par))) (partition-all 1024 (range n))))
;;   (macroexpand-1 '(x>> (range n) (filter even?) (map inc) (reduce + 0)))
;;   => (reduce + 0 (sequence (comp (filter even?) (map inc)) (range n)))
(ns xfbench
  (:require [vs.memstat :as m]))

(defn measure [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (f n)
        t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!)
        ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " result=" r " ms=" (long t)
                  " alloc=" (nth ab 0) " freed=" (nth ab 1) " kept=" (- (nth ab 0) (nth ab 1))
                  " pages=" (:pages (m/snapshot))))))

;; the floor: a hand-written loop
(defn v-loop [n]
  (loop [i 0 acc 0]
    (if (< i n) (recur (inc i) (if (even? i) (+ acc (inc i)) acc)) acc)))

;; explicit transducers
(defn v-transduce [n] (transduce (comp (filter even?) (map inc)) + 0 (range n)))
(defn v-into-xf [n] (count (into [] (comp (filter even?) (map inc)) (range n))))
(defn v-eduction [n] (reduce + 0 (eduction (filter even?) (map inc) (range n))))
;; laziness on top of transducers: sequence/2 (the chunked pull over the run)
(defn v-sequence [n] (reduce + 0 (sequence (comp (filter even?) (map inc)) (range n))))
;; eager builders
(defn v-filterv-mapv [n] (count (mapv inc (filterv even? (range n)))))

;; the compiler's own rewrite of a thread-last chain (the whole-program hook)
(defn v-thread-last [n] (->> (range n) (filter even?) (map inc) (reduce + 0)))
;; the same chain with the rewrite refused: plain lazy threading
(defn v-thread-last-nofuse [n] (no-fuse (->> (range n) (filter even?) (map inc) (reduce + 0))))
;; nested lazy calls (no ->>, so the hook never sees them)
(defn v-lazy-nested [n] (reduce + 0 (map inc (filter even? (range n)))))
(defn v-vec-lazy [n] (count (vec (map inc (filter even? (range n))))))
;; the seq protocol itself: first/next over a chunked lazy map
(defn v-seq-walk [n] (loop [s (seq (map inc (range n))) c 0] (if s (recur (next s) (inc c)) c)))
;; a held head walked twice (the realized cells stay for the second walk)
(defn v-hold-head [n] (let [s (map inc (filter even? (range n)))] (+ (reduce + 0 s) (reduce + 0 s))))
;; an unbounded generator: lazy take vs the take transducer (sum 0..n-1)
(defn v-iterate-take-xf [n] (transduce (take n) + 0 (iterate inc 0)))
(defn v-iterate-take-lazy [n] (reduce + 0 (take n (iterate inc 0))))

;; THE SINK ALONE (type-system unit 5's bar for a vector sink, docs/type-system/U5-fused-pipelines.md §2.6 and §5):
;; into-xf's outputs — (inc i) for each even i below n — pushed into one builder and sealed once. No source carrier, no
;; stage, no reducing fn: what a fused (into [] xf xs) may allocate, and `loop` + this is what it may take.
;; `sink-alone` grows its builder; `sink-alone-sized` is given the output count up front (what a pipeline whose stages
;; keep the count is given: :prealloc :source-count).
(defn v-sink-alone [n]
  (loop [i 0 b (vs.core/rt-accnew)]
    (if (< i n)
      (recur (inc i) (if (even? i) (vs.core/rt-accpush b (inc i)) b))
      (count (vs.core/rt-accvec b)))))
(defn v-sink-alone-sized [n]
  (loop [i 0 b (vs.core/rt-acc-sized (quot (inc n) 2))]
    (if (< i n)
      (recur (inc i) (if (even? i) (vs.core/rt-accpush b (inc i)) b))
      (count (vs.core/rt-accvec b)))))

(defn run-size [n]
  (println (str "SIZE " n))
  (measure "loop" n v-loop)
  (measure "sink-alone" n v-sink-alone)
  (measure "sink-alone-sized" n v-sink-alone-sized)
  (measure "transduce" n v-transduce)
  (measure "into-xf" n v-into-xf)
  (measure "filterv-mapv" n v-filterv-mapv)
  (measure "eduction" n v-eduction)
  (measure "sequence" n v-sequence)
  (measure "thread-last" n v-thread-last)
  (measure "thread-last-nofuse" n v-thread-last-nofuse)
  (measure "lazy-nested" n v-lazy-nested)
  (measure "seq-walk" n v-seq-walk)
  (measure "vec-lazy" n v-vec-lazy)
  (measure "hold-head" n v-hold-head)
  (measure "iterate-take-xf" n v-iterate-take-xf)
  (measure "iterate-take-lazy" n v-iterate-take-lazy))

(m/lap!)
(run-size 10000)
(run-size 100000)
(run-size 1000000)
(println "DONE")
