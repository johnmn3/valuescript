;; q6_gates — bench seat, perf research Q6 (not a scoreboard row file): each prim_rows row nothing in PLAN.md explains,
;; beside variants that each isolate one candidate mechanism. Same harness and n as prim_rows.clj.
;;   VS:   bin/vs run bench/perfc/q6_gates.clj 100000
;;   JVM:  clojure -M -i bench/perfc/q6_gates.clj -e '(perfc.q6-gates/-main "1000000")'
(ns perfc.q6-gates)

(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))

;; char-scan: is the cost per character, or does it grow with the index? (rt-str-char-at: O(1) on an ASCII leaf, says
;; its comment) · `nth` on the string without the `.charAt` arm's receiver test · the compare alone
(defn char-scan [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))
(defn char-at-0 [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s 0) \a) (inc acc) acc)) acc)))
(defn char-at-999 [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s 999) \a) (inc acc) acc)) acc)))
(defn char-nth [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth s (rem i 1000)) \a) (inc acc) acc)) acc)))
(defn char-at-only [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (.charAt ^String s (rem i 1000))) acc (inc acc))) acc)))
(defn char-eq-only [n c] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= c \a) (inc acc) acc)) acc)))

;; kw-eq: `=` of a keyword literal lowers to identical? (analyzer.vs kw-eq-form) — the call, or the count?
(defn kw-eq [n] (let [k :a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc))))
(defn kw-ident [n] (let [k :a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? k :a) (inc acc) acc)) acc))))
(defn kw-eq-arg [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc)))
(defn bool-branch [n] (let [b true] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if b (inc acc) acc)) acc))))

;; list-walk / vec-seq-walk: per element, first vs next vs seq; a walk with no sum
(defn list-walk [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn list-next-only [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (inc a)) a))) acc)))
(defn list-first-only [n l] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first l))) acc)))
(defn list-rest-walk [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s l a acc] (if (seq s) (recur (rest s) (inc a)) a))) acc)))
(defn vec-seq-walk [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq v) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn vec-next-only [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq v) a acc] (if s (recur (next s) (inc a)) a))) acc)))
(defn vec-seq-only [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (seq v) (inc acc) acc)) acc)))

;; atom-swap: the swap protocol, or the number it stores? (the row's value passes 65,535 at its 363rd swap: M4)
(defn atom-swap [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))
(defn atom-swap-small [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + (bit-and i 1)) (recur (inc i))) @a))))
(defn atom-swap-zero [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + 0) (recur (inc i))) @a))))
(defn atom-reset [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (reset! a i) (recur (inc i))) @a))))
(defn atom-reset-small [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (reset! a (bit-and i 1023)) (recur (inc i))) @a))))
(defn atom-deref [n] (let [a (atom 7)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc @a)) acc))))
(defn volatile-swap [n] (let [a (volatile! 0)] (loop [i 0] (if (< i n) (do (vswap! a + i) (recur (inc i))) @a))))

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
        c (.charAt ^String s 0)
        k (keyword (str "a"))]
    (row "long-add" n #(long-add n))
    (row "char-scan" n #(char-scan n s))
    (row "char-at-0" n #(char-at-0 n s))
    (row "char-at-999" n #(char-at-999 n s))
    (row "char-nth" n #(char-nth n s))
    (row "char-at-only" n #(char-at-only n s))
    (row "char-eq-only" n #(char-eq-only n c))
    (row "kw-eq" n #(kw-eq n))
    (row "kw-ident" n #(kw-ident n))
    (row "kw-eq-arg" n #(kw-eq-arg n k))
    (row "bool-branch" n #(bool-branch n))
    (row "list-walk" n #(list-walk n l))
    (row "list-next-only" n #(list-next-only n l))
    (row "list-first-only" n #(list-first-only n l))
    (row "list-rest-walk" n #(list-rest-walk n l))
    (row "vec-seq-walk" n #(vec-seq-walk n v))
    (row "vec-next-only" n #(vec-next-only n v))
    (row "vec-seq-only" n #(vec-seq-only n v))
    (row "atom-swap" n #(atom-swap n))
    (row "atom-swap-small" n #(atom-swap-small n))
    (row "atom-swap-zero" n #(atom-swap-zero n))
    (row "atom-reset" n #(atom-reset n))
    (row "atom-reset-small" n #(atom-reset-small n))
    (row "atom-deref" n #(atom-deref n))
    (row "volatile-swap" n #(volatile-swap n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
