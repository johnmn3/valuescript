;; lever T1 — numbers stay raw across loop carries (docs/perf-research/GEOMEAN-LEVERS.md §4.1 T1; gate nth-acc-small §6).
;; Commits: b45b3950f60 (jit_wasm.vs: the raw accumulator carry in the byte emitter), 58106181991 (wasm/backend.vs: its
;; DSL twin). Test: test/vs/t1_raw_carry_test.vs (branch coord/lever-t1). BEHIND AN ENV FLAG: the lever pair runs these
;; rows only with VS_T1=1 (w5-t1?, mask bit 2048); without it both pairs emit the same loop.
;; What it changes: a loop whose one boxed binding is an accumulator fed `(+ acc x)` / `(- acc x)` with x a call the rung
;; does not class (nth, get, a keyword, a protocol method, @a) is emitted twice — a rung copy with the accumulator a raw
;; i64 (each feed through a door that unboxes a Long in i32) and the boxed loop as the bail landing (w5-t1-plan,
;; w5-emit-t1-loop). Today each iteration boxes the sum past 65,535 (mk_lng → alloc_block), keeps it (leg:r.cy) and
;; frees the old box.
;; Scoreboard rows (prim_rows.clj, verbatim): vec-nth, protocol-mono, protocol-bi, record-field, kw-lookup, map-get-int —
;; §4.1 T1's shares, the same six shapes t1_raw_carry_test.vs pins (vec-sum-rem, proto-mono, proto-bi, rec-sum, kw-sum,
;; map-sum). Expected: faster on the lever pair (gate: vec-nth 720 → 131-158 ns when no box is made).
;; Micro rows:
;;   t1-deref-acc  `(+ acc @a)` — the test's deref-sum shape: the cheapest unclassed feed (one deref), so the box, keep
;;                 and free the door removes are most of the row. Expected: faster.
;;   t1-nth-sub    `(- acc (nth v ...))` — the `-` feed (w5-t1-feed-ok? admits + and -; test vec-diff). Expected: faster.
;;   t1-nth-bail   vec-nth over a vector whose element 0 is a Double: the door sees a non-Long at the first iteration
;;                 and leaves to the boxed copy for the rest (THE BAIL ENTRY, w5-emit-loop-at2). The control: expected
;;                 flat (no raw iterations), a slowdown here is the bail machinery's cost.
;;   VS:   VS_T1=1 VS_MAX_THREADS=1 bin/vs run test/perf/levers/t1.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/t1.clj -e '(perfc.lever-t1/-main "100000")'
(ns perfc.lever-t1)

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(deftype T2 [k] P (pm [_ x] (- x k)))
(defrecord R [a b])

(defn kw-lookup [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn protocol-bi [n] (let [a (T1. 3) b (T2. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (if (even? i) a b) i))) acc))))
(defn record-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))

(defn t1-deref-acc [n a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc @a)) acc)))
(defn t1-nth-sub [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (- acc (nth v (rem i 1000)))) acc)))
(defn t1-nth-bail [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))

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
        m (zipmap (range 1000) (range 1000))
        m3 (zipmap [:a :b :c] (map inc (range 3)))   ;; kw-lookup's map, built at run time: {:a 1 :b 2 :c 3}
        rr (R. (+ 5 (rem n 7)) 2)                    ;; record-field's record, made at run time
        a7 (atom (+ 7 (rem n 1)))                    ;; t1-deref-acc's atom, its value made at run time: 7
        vd (vec (cons (+ 0.5 (rem n 1)) (range 1 1000)))]   ;; t1-nth-bail's vector: element 0 the Double 0.5
    (row "vec-nth" n #(vec-nth n v))
    (row "protocol-mono" n #(protocol-mono n))
    (row "protocol-bi" n #(protocol-bi n))
    (row "record-field" n #(record-field n rr))
    (row "kw-lookup" n #(kw-lookup n m3))
    (row "map-get-int" n #(map-get-int n m))
    (row "t1-deref-acc" n #(t1-deref-acc n a7))
    (row "t1-nth-sub" n #(t1-nth-sub n v))
    (row "t1-nth-bail" n #(t1-nth-bail n vd))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
