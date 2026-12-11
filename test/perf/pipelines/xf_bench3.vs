;; xf_bench3.vs — the sources and shapes xf_bench.vs and xf_bench2.vs left out: a vector source, a HAMT source, a
;; string source, mapcat / cat (and the JUXT buffering case: one input expanding to 100,000 outputs under sequence),
;; early termination over a 100,000,000-element range, partition-all, a sequence walked twice with its head held, and a
;; user lazy-seq recursion. Same ROW format and the same measure as xf_bench.vs.
;; The measurement behind docs/transducers-from-the-ground-up.md §4 (Table C).
;;
;;   vs compile test/perf/pipelines/xf_bench3.vs -o xf_bench3.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ xf_bench3.wasm
;;
;; RE-MEASURED 2026-12-11 5:49-6:00 PM ET on the shipped pair of main 118cc688a50 (`bin/vs run`, 4 cores), with the
;; sink-alone rows added for type-system unit 5: the rows are docs/receipts/2026-12-11-type-system-phase0/README.md §7
;; and u5-step0-rows.txt, the bar and the expected delta per row docs/type-system/U5-fused-pipelines.md §5.1. The block
;; below is the 2026-11-05 measurement the transducers doc cites; it is history, not this pair's numbers.
;;
;; MEASURED 2026-11-05 2:38-2:42 PM ET, pair e000a1ff8, wasmtime 45.0.1, 4 cores, 15 GB, no mesh host; compile 9.9 s warm:
;;   SIZE 100000 (map, string, early termination, buffering, user lazy-seq)
;;   ROW map-reduce-kv n=100000 result=4999950000 ms=7378 alloc=1372194752 freed=1210591392 kept=161603360 pages=16145
;;   ROW map-reduce-entries n=100000 result=4999950000 ms=2322 alloc=1103233184 freed=1103235904 kept=-2720 pages=16145
;;   ROW map-transduce-vals n=100000 result=4999950000 ms=6355 alloc=1819266336 freed=1819156096 kept=110240 pages=16161
;;   ROW map-lazy-vals n=100000 result=4999950000 ms=7303 alloc=1888862592 freed=1742668640 kept=146193952 pages=16657
;;   ROW str-lazy-count n=100000 result=100000 ms=4131 alloc=736194016 freed=590000064 kept=146193952 pages=16673
;;   ROW str-transduce-count n=100000 result=100000 ms=14090 alloc=2144368672 freed=2141302208 kept=3066464 pages=16673
;;   ROW take10-lazy n=100000000 result=45 ms=0 alloc=102976 freed=105696 kept=-2720 pages=16673
;;   ROW take10-xf n=100000000 result=45 ms=0 alloc=33920 freed=36448 kept=-2528 pages=16673
;;   ROW first-filter-lazy n=100000000 result=101 ms=0 alloc=100480 freed=103200 kept=-2720 pages=16673
;;   ROW first-filter-xf n=100000000 result=101 ms=0 alloc=108384 freed=110368 kept=-1984 pages=16673
;;   ROW juxt-first-sequence-mapcat n=100000 result=0 ms=304 alloc=41036416 freed=37969888 kept=3066528 pages=16785
;;   ROW juxt-first-lazy-mapcat n=100000 result=0 ms=100 alloc=16232432 freed=12378368 kept=3854064 pages=16865
;;   ROW lz-nats-take-reduce n=10000 result=49995000 ms=755 alloc=149304800 freed=121685120 kept=27619680 pages=16865
;;   ROW lz-nats-take-reduce n=100000 result=4999950000 ms=7744 alloc=1500024736 freed=1204565088 kept=295459648 pages=17569
;;   SIZE 100000
;;   ROW vec-reduce-plain n=100000 result=4999950000 ms=165 alloc=15990624 freed=15993312 kept=-2688 pages=17569
;;   ROW vec-lazy n=100000 result=2500000000 ms=1032 alloc=116891808 freed=101125632 kept=15766176 pages=17601
;;   ROW vec-transduce n=100000 result=2500000000 ms=1112 alloc=150177568 freed=150180128 kept=-2560 pages=17601
;;   ROW vec-into-xf n=100000 result=50000 ms=785 alloc=191364992 freed=191367552 kept=-2560 pages=17601
;;   ROW vec-sequence-twice n=100000 result=5000000000 ms=1315 alloc=161995504 freed=155487696 kept=6507808 pages=17617
;;   ROW mapcat-lazy n=100000 result=9999900000 ms=13710 alloc=2569808320 freed=2262547680 kept=307260640 pages=17665
;;   ROW mapcat-xf n=100000 result=9999900000 ms=2274 alloc=408055136 freed=404988672 kept=3066464 pages=17777
;;   ROW cat-xf n=100000 result=9999900000 ms=24298 alloc=3813151488 freed=3691687040 kept=121464448 pages=17921
;;   ROW partition-all-lazy n=100000 result=100000 ms=1148 alloc=165249408 freed=154208032 kept=11041376 pages=18033
;;   ROW partition-all-xf n=100000 result=100000 ms=1000 alloc=143545888 freed=139479008 kept=4066880 pages=18113
;;   SIZE 1000000
;;   ROW vec-reduce-plain n=1000000 result=499999500000 ms=1799 alloc=159990624 freed=159993312 kept=-2688 pages=19329
;;   ROW vec-lazy n=1000000 result=250000000000 ms=9873 alloc=1175291808 freed=1008325632 kept=166966176 pages=20401
;;   ROW vec-transduce n=1000000 result=250000000000 ms=12003 alloc=1520877440 freed=1504945696 kept=15931744 pages=20545
;;   ROW vec-into-xf n=1000000 result=500000 ms=7764 alloc=1948169984 freed=1932238240 kept=15931744 pages=21025
;;   ROW vec-sequence-twice n=1000000 result=500000000000 ms=13392 alloc=1636641744 freed=1567091408 kept=69550336 pages=21521
;;   ROW mapcat-xf n=1000000 result=999999000000 ms=22032 alloc=4097155136 freed=4065288672 kept=31866464 pages=22945
;;   ROW partition-all-lazy n=1000000 result=1000000 ms=11457 alloc=1660987392 freed=1529346080 kept=131641312 pages=24113
;;   ROW partition-all-xf n=1000000 result=1000000 ms=10298 alloc=1480634880 freed=1438768000 kept=41866880 pages=25121
;;   DONE
;; A first ordering of the same rows (2:34-2:37 PM ET) ran the 1,000,000 section before the map / string / early
;; termination / buffering / lazy-seq rows and died there, in mapcat-lazy at 1,000,000: `out of memory: no memory left
;; in the slab, building a vector` — 25.7 KB a element at 100,000 is 25 GB at 1,000,000. Its vector rows agreed with
;; the ones above within 4 %. The 1,000,000 section now leaves mapcat-lazy and cat-xf out.
(ns xfbench3
  (:require [vs.memstat :as m]
            [clojure.string :as str]))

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

(def xf (comp (filter even?) (map inc)))

;; a user lazy-seq recursion, the shape of lazy_seq_test.vs's lz-nats
(defn lz-nats [i] (lazy-seq (cons i (lz-nats (inc i)))))

;; THE FLOOR AND THE SINK ALONE over a vector source (type-system unit 5's bar for the vec-* rows,
;; docs/type-system/U5-fused-pipelines.md §2.6 and §5). `vec-loop`: the vector walked by index, xf's outputs summed —
;; the cursor and nothing else. `vec-sink-alone`: the same walk, xf's outputs pushed into one builder and sealed once —
;; no stage, no reducing fn; grown, or (`-sized`) given the output count up front. The element is read (long (nth v i)),
;; the hand-typed chain. On this pair the hand walk is NOT the floor of a vector source: MEASURED 2026-12-11 5:54 and
;; 5:59 PM ET, main 118cc688a50, n = 10^6 — vec-loop as (nth v i) 372 ms and 60,849,312 B; as (long (nth v i)) 206 ms
;; and 29,906,016 B; the fused vec-transduce of the same fold (F1's arm 2, THE LONG LOOP) 12 ms and 81,552 B. So
;; vec-sink-alone carries the hand walk's 28.3 MB over xf_bench.vs's sink-alone (96,494,272 B against 68,151,984 B for
;; the same 500,000 outputs): read a vector row's allocation bar from xf_bench.vs's sink-alone, its time bar from here.
(defn vec-loop [v]
  (let [k (count v)]
    (loop [i 0 acc 0]
      (if (< i k)
        (recur (inc i) (let [x (long (nth v i))] (if (even? x) (+ acc (inc x)) acc)))
        acc))))
(defn vec-sink-alone [v sized?]
  (let [k (count v)]
    (loop [i 0 b (if sized? (vs.core/rt-acc-sized (quot (inc k) 2)) (vs.core/rt-accnew))]
      (if (< i k)
        (recur (inc i) (let [x (long (nth v i))] (if (even? x) (vs.core/rt-accpush b (inc x)) b)))
        (count (vs.core/rt-accvec b))))))

(defn run-size [n]
  (println (str "SIZE " n))
  (let [v (vec (range n))]
    ;; a vector source
    (measure "vec-loop" n (fn [_] (vec-loop v)))
    (measure "vec-sink-alone" n (fn [_] (vec-sink-alone v false)))
    (measure "vec-sink-alone-sized" n (fn [_] (vec-sink-alone v true)))
    (measure "vec-reduce-plain" n (fn [_] (reduce + 0 v)))
    (measure "vec-lazy" n (fn [_] (reduce + 0 (map inc (filter even? v)))))
    (measure "vec-transduce" n (fn [_] (transduce xf + 0 v)))
    (measure "vec-into-xf" n (fn [_] (count (into [] xf v))))
    (measure "vec-sequence-twice" n (fn [_] (let [s (sequence xf v)] (+ (reduce + 0 s) (reduce + 0 s)))))
    ;; mapcat / cat
    (measure "mapcat-lazy" n (fn [_] (reduce + 0 (mapcat (fn [i] [i i]) (range n)))))
    (measure "mapcat-xf" n (fn [_] (transduce (mapcat (fn [i] [i i])) + 0 (range n))))
    (measure "cat-xf" n (fn [_] (transduce (comp (map (fn [i] [i i])) cat) + 0 (range n))))
    ;; partition-all
    (measure "partition-all-lazy" n (fn [_] (reduce + 0 (map count (partition-all 32 (range n))))))
    (measure "partition-all-xf" n (fn [_] (transduce (comp (partition-all 32) (map count)) + 0 (range n))))))

(defn run-100k-only []
  (let [n 100000
        mp (into {} (map (fn [i] [i i])) (range n))
        s (str/join "" (repeat n "a"))]
    (println (str "SIZE " n " (map, string, early termination, buffering, user lazy-seq)"))
    ;; a HAMT source: reduce-kv, reduce over entries (the MapEntry vector of pitems), a transducer over entries
    (measure "map-reduce-kv" n (fn [_] (reduce-kv (fn [a k x] (+ a x)) 0 mp)))
    (measure "map-reduce-entries" n (fn [_] (reduce (fn [a e] (+ a (nth e 1))) 0 mp)))
    (measure "map-transduce-vals" n (fn [_] (transduce (map (fn [e] (nth e 1))) + 0 mp)))
    (measure "map-lazy-vals" n (fn [_] (reduce + 0 (map (fn [e] (nth e 1)) mp))))
    ;; a string source
    (measure "str-lazy-count" n (fn [_] (count (filter (fn [c] (= c \a)) s))))
    (measure "str-transduce-count" n (fn [_] (transduce (filter (fn [c] (= c \a))) (completing (fn [a _] (inc a))) 0 s)))
    ;; early termination over a 100,000,000-element range: only what is read should cost
    (measure "take10-lazy" 100000000 (fn [_] (reduce + 0 (take 10 (range 100000000)))))
    (measure "take10-xf" 100000000 (fn [_] (transduce (take 10) + 0 (range 100000000))))
    (measure "first-filter-lazy" 100000000 (fn [_] (first (filter (fn [x] (> x 100)) (range 100000000)))))
    (measure "first-filter-xf" 100000000 (fn [_] (transduce (comp (filter (fn [x] (> x 100))) (take 1)) + 0 (range 100000000))))
    ;; the JUXT buffering case: one input expanding to 100,000 outputs, only the first output read
    (measure "juxt-first-sequence-mapcat" n (fn [_] (first (sequence (mapcat (fn [_] (range n))) [1 2 3]))))
    (measure "juxt-first-lazy-mapcat" n (fn [_] (first (mapcat (fn [_] (range n)) [1 2 3]))))
    ;; a user lazy-seq recursion
    (measure "lz-nats-take-reduce" 10000 (fn [_] (reduce + 0 (take 10000 (lz-nats 0)))))
    (measure "lz-nats-take-reduce" n (fn [_] (reduce + 0 (take n (lz-nats 0)))))))

;; the 1,000,000 rows without the two lazy shapes that exhaust the slab there (mapcat-lazy: 25.7 KB a element at
;; 100,000; cat-xf: 38 KB)
(defn run-size-1m []
  (let [n 1000000
        v (vec (range n))]
    (println (str "SIZE " n))
    (measure "vec-loop" n (fn [_] (vec-loop v)))
    (measure "vec-sink-alone" n (fn [_] (vec-sink-alone v false)))
    (measure "vec-sink-alone-sized" n (fn [_] (vec-sink-alone v true)))
    (measure "vec-reduce-plain" n (fn [_] (reduce + 0 v)))
    (measure "vec-lazy" n (fn [_] (reduce + 0 (map inc (filter even? v)))))
    (measure "vec-transduce" n (fn [_] (transduce xf + 0 v)))
    (measure "vec-into-xf" n (fn [_] (count (into [] xf v))))
    (measure "vec-sequence-twice" n (fn [_] (let [s (sequence xf v)] (+ (reduce + 0 s) (reduce + 0 s)))))
    (measure "mapcat-xf" n (fn [_] (transduce (mapcat (fn [i] [i i])) + 0 (range n))))
    (measure "partition-all-lazy" n (fn [_] (reduce + 0 (map count (partition-all 32 (range n))))))
    (measure "partition-all-xf" n (fn [_] (transduce (comp (partition-all 32) (map count)) + 0 (range n))))))

(m/lap!)
(run-100k-only)
(run-size 100000)
(run-size-1m)
(println "DONE")
