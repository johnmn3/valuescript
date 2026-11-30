(ns perfc.p4b-vec-return (:require [vs.memstat :as ms]))
;; P4b (wave 8), the hand gate: a small vector returned by a callee and only destructured by its caller.
;; args: <n>. Every number stays below 65,536 (bit-and), so no boxed long is made anywhere: the allocations a row
;; shows are the vector's. Allocator claims (vs.memstat/allocator, field 1) and THE TALLY's freed counter
;; (VS_TALLY_STATS=1) are read before and after each row, as bench p4_scope_count.clj does.
;;   V0  today: pair's body ends in [x (inc x)]; the caller destructures it.
;;   V1  the vector literal written at the binding site (SBV: a literal vector at a binding site is never built).
;;   V2  the hand shape of a two-value return: one call answers a, b is the callee's second value computed beside it
;;       (a wasm multi-value return adds one i64 to the call's results; nothing else).
;;   V3  two scalar calls, one a value (the upper bound of the hand shape).
;;   U0/U2  V0/V2 with the callee in a local (not inlined): the crossing a call view or a two-value return removes.
;;   V4  today, the vector escapes (kept in a vector of results): it must still be built.
(defn pair [x] [x (inc x)])
(defn pair-a [x] x)
(defn pair-b [x] (inc x))
(defn pair3 [x y] [(+ x y) (- x y)])
;; the same through a callee the caller does not know (an fn in a local): the call is not inlined
(defn u0 [g n] (loop [i 0 acc 0] (if (< i n) (let [[a b] (g (bit-and i 1023))] (recur (inc i) (bit-and (+ acc a b) 4095))) acc)))
(defn u2 [g n] (loop [i 0 acc 0] (if (< i n) (let [x (bit-and i 1023) a (g x) b (inc x)] (recur (inc i) (bit-and (+ acc a b) 4095))) acc)))

(defn v0 [n] (loop [i 0 acc 0] (if (< i n) (let [[a b] (pair (bit-and i 1023))] (recur (inc i) (bit-and (+ acc a b) 4095))) acc)))
(defn v1 [n] (loop [i 0 acc 0] (if (< i n) (let [x (bit-and i 1023) [a b] [x (inc x)]] (recur (inc i) (bit-and (+ acc a b) 4095))) acc)))
(defn v2 [n] (loop [i 0 acc 0] (if (< i n) (let [x (bit-and i 1023) a (pair-a x) b (inc x)] (recur (inc i) (bit-and (+ acc a b) 4095))) acc)))
(defn v3 [n] (loop [i 0 acc 0] (if (< i n) (let [x (bit-and i 1023) a (pair-a x) b (pair-b x)] (recur (inc i) (bit-and (+ acc a b) 4095))) acc)))
(defn v4 [n] (loop [i 0 acc 0 keep nil] (if (< i n) (let [p (pair (bit-and i 1023)) [a b] p] (recur (inc i) (bit-and (+ acc a b) 4095) p)) [acc keep])))
(defn w0 [n] (loop [i 0 acc 0] (if (< i n) (let [[a b] (pair3 (bit-and i 1023) 7)] (recur (inc i) (bit-and (+ acc a b) 4095))) acc)))

(defn snap []
  (let [a (ms/allocator)
        c (:counters (ms/tally))]
    (into [(nth a 1)] c)))
(defn per [d n] (/ (double (long (* 100 (/ (double d) n)))) 100.0))
(defn row [nm n g]
  (g)
  (let [a (snap)
        t0 (System/nanoTime)
        r (g)
        t1 (System/nanoTime)
        b (snap)
        d (mapv - b a)]
    (println "ROW" nm "ns/op" (per (- t1 t0) n) "claims" (per (nth d 0) n) "holds" (per (nth d 1) n) "drops" (per (nth d 2) n) "freed" (per (nth d 5) n)
             "lostfree" (per (nth d 8) n) "made" (per (nth d 10) n) "=" (pr-str r))))
(let [n (parse-long (first *command-line-args*))]
  (dotimes [_ 3]
    (row "v0-today" n #(v0 n))
    (row "v1-literal-at-site" n #(v1 n))
    (row "v2-one-call-two-values" n #(v2 n))
    (row "v3-two-calls" n #(v3 n))
    (row "v4-escapes" n #(v4 n))
    (row "w0-today-2arg" n #(w0 n))
    (row "u0-today-unknown-callee" n #(u0 pair n))
    (row "u2-unknown-callee-one-scalar" n #(u2 pair-a n))))
