;; paths_rows — PATHS agent (branch bench/levers-paths), 2026-12-02: the gates of the path levers that prof_rows.clj does
;; not carry — ONE named operation in a loop for a fixed wall time, prof_rows.clj's driver shape, so a lever's own form
;; is timed before and after on the same route. Not a scoreboard row file; the 31 rows and the q6 gates are run from
;; prof_rows.clj. Copies of h_gates.clj / h_gates2.clj gates keep their names.
;;   <vs> run bench/perfc/paths_rows.clj <op> <n> <seconds>      prints  PROF <op> <answer> ns/op <x> calls <k>
(ns perfc.paths-rows)

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defrecord R [a b])
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [x] 1)
(defmethod mm :b [x] 2)

;; ── Stage A: core.vs entries ──
;; the generic reduce (prog--reduce--3: the path the range kernel does not take), a number / a map as the accumulator
(defn reduce-fn [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce (fn [a x] (+ a x)) acc v)) acc)))
(defn reduce-fn-map [n v m] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (+ acc (count (reduce (fn [a x] a) m v)))) acc)))
(defn reduce-fn-kw [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (if (nil? (reduce (fn [a x] a) :k v)) acc (inc acc))) acc)))
;; str of one argument; count of a string that already exists
(defn str-of-int [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str i)))) acc)))
(defn count-str [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count s))) acc)))
;; first / rest / next entries
(defn list-first-rest [n l] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first (rest l)))) acc)))
(defn vec-first [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first v))) acc)))
(defn lazy-first [n z] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first z))) acc)))
(defn lazy-walk [n z] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq z) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
;; nth / get entries
(defn charat-63 [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (.charAt ^String s 63)) acc (inc acc))) acc)))
(defn nth-str-nf [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (nth s (rem i 1000) nil)) acc (inc acc))) acc)))
(defn nth-vec-nf [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000) 0))) acc)))
(defn map-get-int3 [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000) 0))) acc)))
(defn map-get-miss [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (get m (+ 1000 (rem i 1000)))) (inc acc) acc)) acc)))
(defn vec-get-int [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get v (rem i 1000)))) acc)))
(defn kw-get3 [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m :b 0))) acc)))
;; deref with its result only nil?-tested (no boxed sum)
(defn deref-result-unused [n] (let [a (atom 7)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? @a) acc (inc acc))) acc))))
(defn vol-deref [n] (let [a (volatile! 7)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? @a) acc (inc acc))) acc))))

;; ── Stage C: analyzer / emitter ──
(defn char-ident [n c] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? c \b) (inc acc) acc)) acc)))
(defn char-eq [n c] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= c \b) (inc acc) acc)) acc)))
(defn kw-eq-miss [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :zz) (inc acc) acc)) acc)))
(defn vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn vec-assoc-transient [n v] (loop [i 0 t (transient v)] (if (< i n) (recur (inc i) (assoc! t (rem i 1000) i)) (count (persistent! t)))))
;; the atom an ARGUMENT (GEOMEAN-LEVERS §8: a frame-local atom elided would empty atom-swap)
(defn atom-swap-arg [n a] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a)))
(defn atom-swap-inc [n a] (loop [i 0] (if (< i n) (do (swap! a inc) (recur (inc i))) @a)))

;; ── Stage B: kernel ports ──
(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))
(defn mm-by-hand [n] (let [a {:kind :a} b {:kind :b} ms (methods mm)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [x (if (even? i) a b)] (+ acc ((get ms (:kind x)) x)))) acc))))
(defn atom-swap-fn [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a (fn [x] (+ x i))) (recur (inc i))) @a))))
(defn vol-reset [n] (let [a (volatile! 0)] (loop [i 0] (if (< i n) (do (vreset! a (+ @a i)) (recur (inc i))) @a))))

(defn -main [op ns secs]
  (let [n (parse-long ns)
        budget (* 1000000000 (parse-long secs))
        v (vec (range 1000))
        m (zipmap (range 1000) (range 1000))
        l (apply list (range 1000))
        s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
        z (doall (map (fn [x] (+ x 1)) v))
        m3 (zipmap [:a :b :c] (map inc (range 3)))
        c (.charAt ^String s 0)
        ka (keyword (str "a"))
        at (atom 0)
        g (case op
            "reduce-fn" #(reduce-fn n v)
            "reduce-fn-map" #(reduce-fn-map n v m3)
            "reduce-fn-kw" #(reduce-fn-kw n v)
            "str-of-int" #(str-of-int n)
            "count-str" #(count-str n s)
            "list-first-rest" #(list-first-rest n l)
            "vec-first" #(vec-first n v)
            "lazy-first" #(lazy-first n z)
            "lazy-walk" #(lazy-walk n z)
            "charat-63" #(charat-63 n s)
            "nth-str-nf" #(nth-str-nf n s)
            "nth-vec-nf" #(nth-vec-nf n v)
            "map-get-int3" #(map-get-int3 n m)
            "map-get-miss" #(map-get-miss n m)
            "vec-get-int" #(vec-get-int n v)
            "kw-get3" #(kw-get3 n m3)
            "deref-result-unused" #(deref-result-unused n)
            "vol-deref" #(vol-deref n)
            "char-ident" #(char-ident n c)
            "char-eq" #(char-eq n c)
            "kw-eq-miss" #(kw-eq-miss n ka)
            "vec-assoc" #(vec-assoc n v)
            "vec-assoc-transient" #(vec-assoc-transient n v)
            "atom-swap-arg" #(do (reset! at 0) (atom-swap-arg n at))
            "atom-swap-inc" #(do (reset! at 0) (atom-swap-inc n at))
            "multimethod-call" #(multimethod-call n)
            "mm-by-hand" #(mm-by-hand n)
            "atom-swap-fn" #(atom-swap-fn n)
            "vol-reset" #(vol-reset n)
            (throw (ex-info (str "paths_rows: unknown op " op) {})))
        _ (g)
        t0 (System/nanoTime)
        [r calls] (loop [i 0 r nil]
                    (if (< (- (System/nanoTime) t0) budget) (recur (inc i) (g)) [r i]))
        t1 (System/nanoTime)]
    (println "PROF" op (pr-str r) "ns/op" (/ (double (- t1 t0)) (* (double n) (max 1 calls))) "calls" calls)))

(when (seq *command-line-args*) (apply -main *command-line-args*))
