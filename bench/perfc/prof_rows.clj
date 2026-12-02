;; prof_rows — bench seat, perf research Q1/Q6 (a profiling driver, not a scoreboard row file): ONE named operation
;; in a loop for a fixed wall time, so `perf record` (native) or `wasmtime --profile=perfmap` (the leg) samples that
;; operation alone. GENERATED from prim_rows.clj's rows (as fixed 2026-12-02) and q6_gates.clj's variants — the
;; defns below are copies; regenerate when either file changes.
;;   bin/vs run bench/perfc/prof_rows.clj <op> <n> <seconds>      prints  PROF <op> <answer> ns/op <x> calls <k>
(ns perfc.prof-rows)

(defn f1 [x] (+ x 3))
(defn fd [x y] (+ (* x y) 0.5))
(defn apply-f [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc)))
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(deftype T2 [k] P (pm [_ x] (- x k)))
(defrecord R [a b])
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [x] 1)
(defmethod mm :b [x] 2)

(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn double-add [n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x 1.5)) x)))
(defn double-mul-add [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (+ (* x 0.999) 0.5)) x)))
(defn double-cmp [n] (loop [i 0 x 0.25 c 0] (if (< i n) (recur (inc i) (+ (* x 0.5) 0.75) (if (> x 1.0) (inc c) c)) c)))
(defn defn-call-long [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (f1 i))) acc)))
(defn defn-call-double [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (fd x 0.999)) x)))
(defn closure-call [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc))))
(defn hof-call [n] (apply-f f1 n))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn protocol-bi [n] (let [a (T1. 3) b (T2. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (if (even? i) a b) i))) acc))))
(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))
;; kw-lookup, alloc-vec2, alloc-map2 — REWRITTEN 2026-12-02 (bench seat, perf research Q3; docs/perf-research/
;; BENCH-VALIDITY.md §3.1). As first written they measured no work on either side: VS folded the literal map's
;; lookup and the literal's count to constants (0.92 ns on the leg = the bare loop; 0.006 ns on native, where the C
;; compiler then closed the loop), and JVM escape analysis erased the allocations (alloc-vec2 0.81 ns, 23.0 with
;; -XX:-DoEscapeAnalysis). Now: the map is an argument built at run time; the built value is carried to the next
;; iteration and read, so it must exist on both sides (JVM 16.1 / 12.2 ns with EA, 13.8 / 19.8 without).
(defn kw-lookup [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))
(defn map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn record-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn record-new [n] (loop [i 0 r (R. 0 0)] (if (< i n) (recur (inc i) (R. i (:a r))) (+ (:a r) (:b r)))))
(defn str-concat [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str "k" i)))) acc)))
(defn char-scan [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))
(defn aget-long [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn aset-long [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (aget a 999))))
(defn list-walk [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn vec-seq-walk [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq v) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn vec-reduce [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))
(defn lazy-map-reduce [n] (reduce + 0 (map f1 (range n))))
(defn atom-swap [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))
(defn alloc-vec2 [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn alloc-map2 [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))
;; kw-eq — REWRITTEN 2026-12-02 (BENCH-VALIDITY.md §3.2): with `k` a constant the JVM folded the compare (0.16 ns = its
;; bare loop; 3.4 ns with -XX:-DoEscapeAnalysis) while VS ran it, so the row compared a call to nothing. Now the keyword
;; is an argument made at run time, and both sides compare (JVM 1.14 ns).
(defn kw-eq [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc)))

;; ── q6_gates.clj's variants ──
;; char-scan: is the cost per character, or does it grow with the index? (rt-str-char-at: O(1) on an ASCII leaf, says
;; its comment) · `nth` on the string without the `.charAt` arm's receiver test · the compare alone
(defn char-at-0 [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s 0) \a) (inc acc) acc)) acc)))
(defn char-at-999 [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s 999) \a) (inc acc) acc)) acc)))
(defn char-nth [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth s (rem i 1000)) \a) (inc acc) acc)) acc)))
(defn char-at-only [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (.charAt ^String s (rem i 1000))) acc (inc acc))) acc)))
(defn char-eq-only [n c] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= c \a) (inc acc) acc)) acc)))

;; kw-eq: `=` of a keyword literal lowers to identical? (analyzer.vs kw-eq-form) — the call, or the count?
(defn kw-ident [n] (let [k :a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? k :a) (inc acc) acc)) acc))))
(defn kw-eq-arg [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc)))
(defn bool-branch [n] (let [b true] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if b (inc acc) acc)) acc))))

;; list-walk / vec-seq-walk: per element, first vs next vs seq; a walk with no sum
(defn list-next-only [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (inc a)) a))) acc)))
(defn list-first-only [n l] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first l))) acc)))
(defn list-rest-walk [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s l a acc] (if (seq s) (recur (rest s) (inc a)) a))) acc)))
(defn vec-next-only [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq v) a acc] (if s (recur (next s) (inc a)) a))) acc)))
(defn vec-seq-only [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (seq v) (inc acc) acc)) acc)))

;; atom-swap: the swap protocol, or the number it stores? (the row's value passes 65,535 at its 363rd swap: M4)
(defn atom-swap-small [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + (bit-and i 1)) (recur (inc i))) @a))))
(defn atom-swap-zero [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + 0) (recur (inc i))) @a))))
(defn atom-reset [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (reset! a i) (recur (inc i))) @a))))
(defn atom-reset-small [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (reset! a (bit-and i 1023)) (recur (inc i))) @a))))
(defn atom-deref [n] (let [a (atom 7)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc @a)) acc))))
(defn volatile-swap [n] (let [a (volatile! 0)] (loop [i 0] (if (< i n) (do (vswap! a + i) (recur (inc i))) @a))))

(defn -main [op ns secs]
  (let [n (parse-long ns)
        budget (* 1000000000 (parse-long secs))
        v (vec (range 1000))
        m (zipmap (range 1000) (range 1000))
        l (apply list (range 1000))
        s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
        a (long-array 1000)
        m3 (zipmap [:a :b :c] (map inc (range 3)))
        ka (keyword (str "a"))
        rr (R. (+ 5 (rem n 7)) 2)
        c (.charAt ^String s 0)
        k ka
        g (case op
            "long-add" #(long-add n)
            "double-add" #(double-add n)
            "double-mul-add" #(double-mul-add n)
            "double-cmp" #(double-cmp n)
            "defn-call-long" #(defn-call-long n)
            "defn-call-double" #(defn-call-double n)
            "closure-call" #(closure-call n 7)
            "hof-call" #(hof-call n)
            "protocol-mono" #(protocol-mono n)
            "protocol-bi" #(protocol-bi n)
            "multimethod-call" #(multimethod-call n)
            "kw-lookup" #(kw-lookup n m3)
            "map-get-int" #(map-get-int n m)
            "map-assoc" #(map-assoc n)
            "vec-nth" #(vec-nth n v)
            "vec-conj" #(vec-conj n)
            "vec-assoc" #(vec-assoc n v)
            "record-field" #(record-field n rr)
            "record-new" #(record-new n)
            "str-concat" #(str-concat n)
            "char-scan" #(char-scan n s)
            "aget-long" #(aget-long n a)
            "aset-long" #(aset-long n a)
            "list-walk" #(list-walk n l)
            "vec-seq-walk" #(vec-seq-walk n v)
            "vec-reduce" #(vec-reduce n v)
            "lazy-map-reduce" #(lazy-map-reduce n)
            "atom-swap" #(atom-swap n)
            "alloc-vec2" #(alloc-vec2 n)
            "alloc-map2" #(alloc-map2 n)
            "kw-eq" #(kw-eq n ka)
            "char-at-0" #(char-at-0 n s)
            "char-at-999" #(char-at-999 n s)
            "char-nth" #(char-nth n s)
            "char-at-only" #(char-at-only n s)
            "char-eq-only" #(char-eq-only n c)
            "kw-ident" #(kw-ident n)
            "kw-eq-arg" #(kw-eq-arg n k)
            "bool-branch" #(bool-branch n)
            "list-next-only" #(list-next-only n l)
            "list-first-only" #(list-first-only n l)
            "list-rest-walk" #(list-rest-walk n l)
            "vec-next-only" #(vec-next-only n v)
            "vec-seq-only" #(vec-seq-only n v)
            "atom-swap-small" #(atom-swap-small n)
            "atom-swap-zero" #(atom-swap-zero n)
            "atom-reset" #(atom-reset n)
            "atom-reset-small" #(atom-reset-small n)
            "atom-deref" #(atom-deref n)
            "volatile-swap" #(volatile-swap n)
            (throw (ex-info (str "prof_rows: unknown op " op) {})))
        _ (g)
        t0 (System/nanoTime)
        [r calls] (loop [i 0 r nil]
                    (if (< (- (System/nanoTime) t0) budget) (recur (inc i) (g)) [r i]))
        t1 (System/nanoTime)]
    (println "PROF" op (pr-str r) "ns/op" (/ (double (- t1 t0)) (* (double n) (max 1 calls))) "calls" calls)))

(when (seq *command-line-args*) (apply -main *command-line-args*))
