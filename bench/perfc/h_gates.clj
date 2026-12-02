;; h_gates — bench seat, perf research: the hand gates the lever analysts proposed (2026-12-02), plus the seat's own.
;; Each gate is a row's loop with ONE thing changed, so the difference to the row measures a lever today, before
;; anything is built. Not a scoreboard row file. Same harness and n as prim_rows.clj.
;;   VS:   bin/vs run bench/perfc/h_gates.clj 100000
;;   JVM:  clojure -M -i bench/perfc/h_gates.clj -e '(perfc.h-gates/-main "1000000")'
(ns perfc.h-gates)

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defrecord R [a b])

;; ── the rows the gates are read against (copies of prim_rows.clj's) ──
(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn aget-long [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn vec-reduce [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))
(defn str-concat [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str "k" i)))) acc)))

;; ── numbers that stay raw (levers num-carry-unboxed, raw-acc-guarded-unbox, long-acc-typed-read) ──
;; the accumulator kept under 65,536, so no number block is ever made: vec-nth without M4
(defn nth-acc-small [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (nth v (rem i 1000))) 1023)) acc)))
;; the read's result declared long: does the loop then keep a raw accumulator?
(defn nth-acc-long [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nth v (rem i 1000))))) acc)))
;; a protocol call whose result is only nil?-tested: the call without the boxed sum
(defn proto-result-unused [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (pm t 1)) acc (inc acc))) acc))))
;; a deref whose result is only nil?-tested
(defn deref-result-unused [n] (let [a (atom 7)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? @a) acc (inc acc))) acc))))

;; ── the scope (levers scope-elide-proofs, empty-scope-inline, typed-loop-no-scope) ──
;; aget-long's loop with no aget: what the row costs once its iteration opens no scope
(defn aget-shape-no-read [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (rem i 1000))) acc)))
;; two reads in one iteration: is the scope paid once per iteration or per read?
(defn aget-2x [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)) (aget a (rem (inc i) 1000)))) acc)))
;; a mutable cell as a long-array slot: what a thread-confined counter costs in typed code today
(defn cell-array [n ^longs a] (loop [i 0] (if (< i n) (do (aset a 0 (+ (aget a 0) i)) (recur (inc i))) (aget a 0))))
;; a walk as an index loop over a typed array: the cursor a seq walk could lower to
(defn walk-array [n ^longs a] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [j 0 s acc] (if (< j 1000) (recur (inc j) (+ s (aget a j))) s))) acc)))

;; ── equality on small integers and literals (levers typed-eq-raw-tag-tests, scalar-eq-door, eq-fast-reject) ──
(defn eq-count [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (count v) 1000) (inc acc) acc)) acc)))
(defn eq-small-int [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v 0) 1) acc (inc acc))) acc)))
(defn char-ident [n c] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? c \b) (inc acc) acc)) acc)))
(defn char-eq [n c] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= c \b) (inc acc) acc)) acc)))

;; ── aggregates (levers frame-aggregates-never-built, small-vector-tuple-default, record-struct) ──
;; alloc-vec2's work with the pair held in two locals: the floor of a pair that is never built
(defn pair-locals [n] (loop [i 0 a 0 b 0] (if (< i n) (recur (inc i) i a) (+ a b))))
;; a carried two-element vector whose elements are declared long
(defn vec2-long [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (long (nth v 0))]) (+ (nth v 0) (nth v 1)))))
;; a deftype built and read through its protocol method each iteration
(defn deftype-new-call [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (T1. i) 0))) acc)))

;; ── seqs, strings (levers seq-loop-cursor, seq-entry-kind-first, vec-reduce-kernel, nth-direct-leaf, str-concat-once) ──
(defn list-nth0 [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [i 0 a acc] (if (< i 1000) (recur (inc i) (+ a (nth l 0))) a))) acc)))
(defn list-first-rest [n l] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first (rest l)))) acc)))
(defn reduce-fn [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce (fn [a x] (+ a x)) acc v)) acc)))
(defn charat-63 [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (.charAt ^String s 63)) acc (inc acc))) acc)))
(defn str-of-int [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str i)))) acc)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn -main [& args]
  (let [n (parse-long (first args))
        v (vec (range 1000))
        l (apply list (range 1000))
        s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
        a (long-array 1000)
        c (.charAt ^String s 0)]
    (row "long-add" n #(long-add n))
    (row "vec-nth" n #(vec-nth n v))
    (row "nth-acc-small" n #(nth-acc-small n v))
    (row "nth-acc-long" n #(nth-acc-long n v))
    (row "protocol-mono" n #(protocol-mono n))
    (row "proto-result-unused" n #(proto-result-unused n))
    (row "deref-result-unused" n #(deref-result-unused n))
    (row "aget-long" n #(aget-long n a))
    (row "aget-shape-no-read" n #(aget-shape-no-read n a))
    (row "aget-2x" n #(aget-2x n a))
    (row "cell-array" n #(cell-array n a))
    (row "walk-array" n #(walk-array n a))
    (row "eq-count" n #(eq-count n v))
    (row "eq-small-int" n #(eq-small-int n v))
    (row "char-ident" n #(char-ident n c))
    (row "char-eq" n #(char-eq n c))
    (row "pair-locals" n #(pair-locals n))
    (row "vec2-long" n #(vec2-long n))
    (row "deftype-new-call" n #(deftype-new-call n))
    (row "list-nth0" n #(list-nth0 n l))
    (row "list-first-rest" n #(list-first-rest n l))
    (row "vec-reduce" n #(vec-reduce n v))
    (row "reduce-fn" n #(reduce-fn n v))
    (row "charat-63" n #(charat-63 n s))
    (row "str-concat" n #(str-concat n))
    (row "str-of-int" n #(str-of-int n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
