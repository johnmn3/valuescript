;; prof_one — bench seat, perf research Q6/Q1 (a profiling driver, not a scoreboard row file): ONE operation in a loop,
;; repeated for a fixed number of reps, so `perf record -g` (native) or `wasmtime --profile=perfmap` (leg) samples
;; that operation alone. The ops are q6_gates' variants, smallest first.
;;   bin/vs run bench/perfc/prof_one.clj <op> <n> <reps>
(ns perfc.prof-one)

(defn atom-deref [n] (let [a (atom 7)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc @a)) acc))))
(defn char-eq [n c] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= c \a) (inc acc) acc)) acc)))
(defn kw-ident [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? k :a) (inc acc) acc)) acc)))
(defn char-at [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (.charAt ^String s (rem i 1000))) acc (inc acc))) acc)))
(defn list-first [n l] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first l))) acc)))
(defn list-next [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (inc a)) a))) acc)))
(defn vec-seq [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (seq v) (inc acc) acc)) acc)))
(defn atom-reset [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (reset! a (bit-and i 1023)) (recur (inc i))) @a))))
(defn atom-swap [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))

(defn -main [op ns reps]
  (let [n (parse-long ns)
        reps (parse-long reps)
        v (vec (range 1000))
        l (apply list (range 1000))
        s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
        c (.charAt ^String s 0)
        k (keyword (str "a"))
        g (case op
            "atom-deref" #(atom-deref n)
            "char-eq" #(char-eq n c)
            "kw-ident" #(kw-ident n k)
            "char-at" #(char-at n s)
            "list-first" #(list-first n l)
            "list-next" #(list-next n l)
            "vec-seq" #(vec-seq n v)
            "atom-reset" #(atom-reset n)
            "atom-swap" #(atom-swap n)
            "vec-nth" #(vec-nth n v)
            (throw (ex-info (str "unknown op " op) {})))
        t0 (System/nanoTime)
        r (loop [i 0 r nil] (if (< i reps) (recur (inc i) (g)) r))
        t1 (System/nanoTime)]
    (println "PROF" op (pr-str r) "ns/op" (/ (double (- t1 t0)) (* n reps)))))

(when (seq *command-line-args*) (apply -main *command-line-args*))
