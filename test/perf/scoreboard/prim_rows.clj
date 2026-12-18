;; prim_rows — Perf-C, wave-8 scoping: what one of each ordinary operation costs, on VS and on JVM Clojure from ONE
;; portable file, so every ratio is same-box and same-source. Each row is a tight loop of n operations; it prints the
;; median and the minimum of 5 timed runs (after 5 warm-ups) as ns an operation, and its answer (both sides must agree).
;; 31 `ROW` lines (the scoreboard's headline), then 3 `SROW` lines (the stored table, beside it).
;;   VS:   VS_ENGINE=wasmtime VS_MAX_THREADS=1 bin/vs run test/perf/scoreboard/prim_rows.clj 100000
;;   JVM:  clojure -M -i test/perf/scoreboard/prim_rows.clj -e "(scoreboard.prim-rows/-main \"100000\")"
(ns scoreboard.prim-rows (:refer-clojure :exclude [aset-long]))   ;; the row aset-long names its op (clj-kondo: shadowed var)

(defn ^:balanced f1 [x] (+ x 3))
(defn ^:balanced fd [x y] (+ (* x y) 0.5))
;; z = (bit-and n (quot n (inc n))) is 0 for every n >= 0, but no compiler can prove it. The six rows that add a
;; function of i XOR it into i, so their loop cannot be summed in closed form and skipped: after landing #19 VS did
;; (long-add took the same time at every n and the board read 0 ns). Built from bit-and, quot and inc, ops the cost
;; checker bounds, and on the JVM it is a primitive long computed once per call.
(defn apply-f [g n] (let [z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g (bit-xor i z)))) acc))))
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(deftype T2 [k] P (pm [_ x] (- x k)))
(defrecord R [a b])
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [_] 1)
(defmethod mm :b [_] 2)

(defn ^:balanced long-add [n] (let [z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (bit-xor i z))) acc))))
(defn ^:balanced double-add [n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x 1.5)) x)))
(defn ^:balanced double-mul-add [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (+ (* x 0.999) 0.5)) x)))
(defn ^:balanced double-cmp [n] (loop [i 0 x 0.25 c 0] (if (< i n) (recur (inc i) (+ (* x 0.5) 0.75) (if (> x 1.0) (inc c) c)) c)))
(defn ^:balanced defn-call-long [n] (let [z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (f1 (bit-xor i z)))) acc))))
(defn ^:balanced defn-call-double [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (fd x 0.999)) x)))
(defn closure-call [n k] (let [g (fn [x] (+ x k)) z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g (bit-xor i z)))) acc))))
(defn hof-call [n] (apply-f f1 n))
(defn ^:balanced protocol-mono [n] (let [t (T1. 3) z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t (bit-xor i z)))) acc))))
(defn ^:balanced protocol-bi [n] (let [a (T1. 3) b (T2. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (if (even? i) a b) i))) acc))))
(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))
;; kw-lookup, alloc-vec2, alloc-map2 — REWRITTEN 2026-12-02 (bench seat, perf research Q3; docs/perf-research/
;; BENCH-VALIDITY.md §3.1). As first written they measured no work on either side: VS folded the literal map's
;; lookup and the literal's count to constants (0.92 ns on the leg = the bare loop; 0.006 ns on native, where the C
;; compiler then closed the loop), and JVM escape analysis erased the allocations (alloc-vec2 0.81 ns, 23.0 with
;; -XX:-DoEscapeAnalysis). Now: the map is an argument built at run time; the built value is carried to the next
;; iteration and read, so it must exist on both sides (JVM 16.1 / 12.2 ns with EA, 13.8 / 19.8 without).
(defn kw-lookup [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))
(defn ^:balanced map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn ^:balanced vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
;; record-field, record-new — REWRITTEN 2026-12-02 after the views landed (main 87094f05d3; BENCH-VALIDITY.md §5; probe
;; valuescript@ebbdac9e7:bench/perfc/v2_rows.clj). As first written they stopped doing work on VS: the field of a let-constant record and the
;; constant field :b of a record that never leaves its expression fold away (0.007 / 0.006 ns on native, the empty-loop
;; signature). Where the record must exist nothing got cheaper (a field read of a record passed in: 909 ns; a record
;; carried to the next iteration: 11,729 ns). Now the read's record is an argument made at run time, and the built
;; record is carried to the next iteration and read there.
(defn record-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn ^:balanced record-new [n] (loop [i 0 r (R. 0 0)] (if (< i n) (recur (inc i) (R. i (:a r))) (+ (:a r) (:b r)))))
(defn ^:balanced str-concat [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str "k" i)))) acc)))
(defn char-scan [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))
(defn aget-long [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn aset-long [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (aget a 999))))
(defn list-walk [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn vec-seq-walk [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq v) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn vec-reduce [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))
(defn lazy-map-reduce [n] (reduce + 0 (map f1 (range n))))
(defn ^:balanced atom-swap [n] (let [a (atom 0) z (bit-and n (quot n (inc n)))] (loop [i 0] (if (< i n) (do (swap! a + (bit-xor i z)) (recur (inc i))) @a))))
(defn ^:balanced alloc-vec2 [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn ^:balanced alloc-map2 [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))
;; kw-eq — REWRITTEN 2026-12-02 (BENCH-VALIDITY.md §3.2): with `k` a constant the JVM folded the compare (0.16 ns = its
;; bare loop; 3.4 ns with -XX:-DoEscapeAnalysis) while VS ran it, so the row compared a call to nothing. Now the keyword
;; is an argument made at run time, and both sides compare (JVM 1.14 ns).
;; REWRITTEN AGAIN 2026-12-18 (BENCH-VALIDITY.md §3.2a): an argument is still the same keyword every iteration, and
;; JDK 26's C2 takes the compare out of the loop and then the loop with it — the board read JVM 0.000 ns (×7023.8) on
;; 26.0.1; 0.0003 ns on 26.0.2 against 0.29–1.2 ns on 21.0.13, same box — while VS compares. Now the keyword compared is
;; carried by the loop and alternates between two keywords made at run time: the compare is needed every iteration on
;; both sides, a hit and a miss in turn (JVM 1.9 ns on 26.0.2). One test an iteration; the answer is the hits.
(defn ^:balanced kw-eq [n ka kb] (loop [i 0 k ka acc 0] (if (< i n) (if (= k :a) (recur (inc i) kb (inc acc)) (recur (inc i) ka acc)) acc)))

;; THE STORED TABLE (coordinator's ruling, 2026-12-02 2:12 PM ET; BENCH-VALIDITY.md §7): a value BUILT AND STORED every
;; iteration — a record, a two-key map, a two-element vector — through an atom, the store whose write frees what it
;; replaces. They print as `SROW` lines: the scoreboard shows them as a second table with its own geomean, beside the 31
;; rows and outside the headline, so the cost of a value that must exist stays on the board whatever a compiler elides
;; in a frame. The atom is an ARGUMENT made in -main, so eliding a frame-local atom cannot empty these rows either.
(defn stored-record [n a] (loop [i 0] (if (< i n) (do (reset! a (R. i 2)) (recur (inc i))) (:a @a))))
(defn stored-map2 [n a] (loop [i 0] (if (< i n) (do (reset! a {:a i :b i}) (recur (inc i))) (:a @a))))
(defn stored-vec2 [n a] (loop [i 0] (if (< i n) (do (reset! a [i i]) (recur (inc i))) (nth @a 0))))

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
(defn srow [nm n g] (row* "SROW" nm n g))

(defn -main [& args]
      (let [n (parse-long (first args))   ;; NOT Long/parseLong: on VS its answer takes every (< i n) off the fast path (loop_floor_rows.vs)
            v (vec (range 1000))
            m (zipmap (range 1000) (range 1000))
            l (apply list (range 1000))
            s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
            a (long-array 1000)
            m3 (zipmap [:a :b :c] (map inc (range 3)))   ;; kw-lookup's map, built at run time: {:a 1 :b 2 :c 3}
            ka (keyword (str "a"))                       ;; kw-eq's keywords, made at run time: :a and :b
            kb (keyword (str "b"))
            rr (R. (+ 5 (rem n 7)) 2)                    ;; record-field's record, made at run time
            sa (atom nil)]                               ;; the stored table's atom
           (row "long-add" n #(long-add n))
           (row "double-add" n #(double-add n))
           (row "double-mul-add" n #(double-mul-add n))
           (row "double-cmp" n #(double-cmp n))
           (row "defn-call-long" n #(defn-call-long n))
           (row "defn-call-double" n #(defn-call-double n))
           (row "closure-call" n #(closure-call n 7))
           (row "hof-call" n #(hof-call n))
           (row "protocol-mono" n #(protocol-mono n))
           (row "protocol-bi" n #(protocol-bi n))
           (row "multimethod-call" n #(multimethod-call n))
           (row "kw-lookup" n #(kw-lookup n m3))
           (row "map-get-int" n #(map-get-int n m))
           (row "map-assoc" n #(map-assoc n))
           (row "vec-nth" n #(vec-nth n v))
           (row "vec-conj" n #(vec-conj n))
           (row "vec-assoc" n #(vec-assoc n v))
           (row "record-field" n #(record-field n rr))
           (row "record-new" n #(record-new n))
           (row "str-concat" n #(str-concat n))
           (row "char-scan" n #(char-scan n s))
           (row "aget-long" n #(aget-long n a))
           (row "aset-long" n #(aset-long n a))
           (row "list-walk" n #(list-walk n l))
           (row "vec-seq-walk" n #(vec-seq-walk n v))
           (row "vec-reduce" n #(vec-reduce n v))
           (row "lazy-map-reduce" n #(lazy-map-reduce n))
           (row "atom-swap" n #(atom-swap n))
           (row "alloc-vec2" n #(alloc-vec2 n))
           (row "alloc-map2" n #(alloc-map2 n))
           (row "kw-eq" n #(kw-eq n ka kb))
           (srow "stored-record" n #(stored-record n sa))
           (srow "stored-map2" n #(stored-map2 n sa))
           (srow "stored-vec2" n #(stored-vec2 n sa))
           (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
