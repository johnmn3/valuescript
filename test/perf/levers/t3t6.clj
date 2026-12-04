;; levers T3 / T6 — the tally's own bookkeeping, one straight-line allocate and free (docs/perf-research/
;; GEOMEAN-LEVERS.md §4.1 T3, T6). Commit: c84ffd1049c (kernel tally.vs; branch coord/lever-tally).
;; What it changes: a block's descriptor (tl_desc) is derived ONCE per operation — tally_store, tally_release,
;; tally_scope_keep, the strict and floor keeps, tally_store_rel and the scope close's hold reuse it (THE DESCRIPTOR'S
;; STABILITY S1/S2) where each entry point derived it again (five times on tally_store's logged arm); tl_flush_round takes
;; its todo chunk only at the first push and skips the round when it listed nothing; tl_zp_drain returns before its xchg
;; when nothing is pended; the log note tests the lazy scope inline (T6).
;; Every row here builds a block every iteration and lets the previous one go — a log note, a keep of the carried value,
;; a release of the old one, a flush that frees it: exactly the operations whose descriptor derivations the commit
;; merges. No row is a pure number loop (that builds nothing and enters none of them).
;; Scoreboard rows (prim_rows.clj, verbatim): alloc-vec2, alloc-map2, record-new, map-assoc, vec-nth (a number box past
;; 65,535 made and freed every iteration), protocol-mono (the same box), str-concat (a fresh string a call) — §4.1 T3's
;; tl_desc and flush shares (alloc-vec2 35 % flush, map-assoc 15 % tl_desc, vec-nth 16/27 %) and T6's alloc share — and
;; stored-vec2, here a ROW: the stored table's reset! is tally_store_rel, whose derivations the commit merges.
;; Expected: faster on the lever pair, by part of the 10-17 % tl_desc share and the idle-flush share; the frees stay.
;; Micro rows:
;;   t3t6-vec1-carry   a one-element vector built from the carried one: one block made, kept into the carry scope, the
;;                     old one released and flushed each iteration, with one nth of other work. Expected: faster.
;;   t3t6-stored-vec1  (reset! a [i]) through an atom argument: one block a store, tally_store_rel holding the new and
;;                     dropping the old (one derivation each now). Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/t3t6.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/t3t6.clj -e '(perfc.lever-t3t6/-main "100000")'
(ns perfc.lever-t3t6)

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defrecord R [a b])

(defn map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn record-new [n] (loop [i 0 r (R. 0 0)] (if (< i n) (recur (inc i) (R. i (:a r))) (+ (:a r) (:b r)))))
(defn str-concat [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str "k" i)))) acc)))
(defn alloc-vec2 [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn alloc-map2 [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))
(defn stored-vec2 [n a] (loop [i 0] (if (< i n) (do (reset! a [i i]) (recur (inc i))) (nth @a 0))))

(defn t3t6-vec1-carry [n] (loop [i 0 v [0]] (if (< i n) (recur (inc i) [(+ (nth v 0) (rem i 3))]) (nth v 0))))
(defn t3t6-stored-vec1 [n a] (loop [i 0] (if (< i n) (do (reset! a [i]) (recur (inc i))) (nth @a 0))))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row* [tag nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println tag nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn row [nm n g] (row* "ROW" nm n g))

(defn -main [& args]
  (let [n (parse-long (first args))   ;; NOT Long/parseLong (prim_rows.clj)
        v (vec (range 1000))
        sa (atom nil)]                ;; the stored rows' atom, an argument made here (prim_rows.clj's stored table)
    (row "alloc-vec2" n #(alloc-vec2 n))
    (row "alloc-map2" n #(alloc-map2 n))
    (row "record-new" n #(record-new n))
    (row "map-assoc" n #(map-assoc n))
    (row "vec-nth" n #(vec-nth n v))
    (row "protocol-mono" n #(protocol-mono n))
    (row "str-concat" n #(str-concat n))
    (row "stored-vec2" n #(stored-vec2 n sa))
    (row "t3t6-vec1-carry" n #(t3t6-vec1-carry n))
    (row "t3t6-stored-vec1" n #(t3t6-stored-vec1 n sa))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
