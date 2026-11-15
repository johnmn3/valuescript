(ns gp-attrib (:require [vs.mmap :as mmap]))
;; N-A / N-B (L14 unit 7 round 3): the M3 attribution as a probe in the tree, re-runnable: the slab a compiled program's
;; garbage costs per operation (a compiled program frees only what an atom's write replaces). Each line:
;;   gp:<what>:<operations>:<regions the slab claimed>:<bytes per operation>
;; the per-operation figure includes the loop's own cost (gp:noop: a loop counter past 4,095 boxes, ~105 B): subtract it.
;; usage: run.py gp_attrib.vs GP_N=20000          The pieces round 2's commit 08650e7f2 named in d50c9ae's :file policy:
;;   vec2      a two-element vector per op (d50c9ae's request! answered [result size]: the body's ~2.2 KB)
;;   str-addr  (str addr) per op (d50c9ae's check! stringified the address on every request: ~0.2 KB)
;;   kw        a keyword lookup into a small map (resident-bitmap's per-region test: ~290 B)
;;   set3      a persistent set of 1,000 ints edited as a transient by 3 conj!s per run, kept with swap! (d50c9ae's evicted
;;             SET): per RUN, divided by 3 evictions it is the body's ~14 KB per eviction
;;   adopted64 N-J: vs.tier/-memory-policy's -adopted per run at the bound: 64 two-element vectors [base seq] (mapv over 64 pages)
;;   page-text N-J: vs.tier/page-text's `(apply str acc)` of the 17 base64 chunks of one 1 MiB page (a ~1.4 MB string; per call)
;;   evict-req the request itself as now written: mmap/evict! of a non-resident region (one value, no composite)
(def n (parse-long (or (System/getenv "GP_N") "20000")))
(defn- measure-n [what n f]
  (let [c0 (mmap/claimed-regions)]
    (dotimes [i n] (f (rem i 97)))
    (let [d (- (mmap/claimed-regions) c0)]
      (println (str "gp:" what ":" n ":" d ":" (quot (* d 1048576) n))))))
(defn- measure [what f] (measure-n what n f))
(measure "noop" (fn [i] i))
(measure "vec2" (fn [i] (vector i 1)))
(measure "str-addr" (fn [i] (str (+ 65536 (* i 1048576)))))
(def m {:count 3 :bits [1 2 3]})
(measure "kw" (fn [i] (get m :bits)))
(def s0 (set (range 1000)))
(def st (atom s0))
(measure "set3" (fn [i] (swap! st (fn [s] (persistent! (reduce conj! (transient s) [(+ 2000 i) (+ 3000 i) (+ 4000 i)]))))))
(measure "evict-req" (fn [i] (mmap/evict! (+ 65536 (* 1000 1048576)) 1048576)))
;; 64 vectors per op, so far fewer ops than the others: GP_N ops of it would be 64 x GP_N vectors (the slab ends first)
(measure-n "adopted64" 200 (fn [i] (mapv (fn [j] [(+ 65536 (* j 1048576)) j]) (range 64))))
(def chunk (apply str (repeat 8192 "0123456789")))
(measure-n "page-text" 20 (fn [i] (count (apply str (vec (repeat 17 chunk))))))
