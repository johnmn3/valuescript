;; ops_cost.vs — what the plain (unfused) operations of the reworded 1BRC twins cost, ns a call over 200,000 calls,
;; one thread: the pieces of twin_parse.vs's row (the digit-loop parse, the last-index-of cut, the {:station :t} row
;; map, its {:keys …} destructuring, the {:lo :sum :hi :n} bump) and of twin_let.vs's (index-of + subs + parse-long, the
;; [station t] pair and its destructuring, the 4-vector bump), and the transient assoc! / get they end in.
(ns ops-cost
  (:require [clojure.string :as str]))
(def N 200000)
(defn ns-per [t0] (quot (- (System/nanoTime) t0) N))
(defn bench [label f]
  ;; f is called N times with the pass number; a pass's cost includes one call of a fn value (the first row measures it)
  (let [t0 (System/nanoTime)
        r (loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (f i))) acc))]
    (println label (ns-per t0) "ns" r)))

(defn digits->tenths [s]
  (loop [i 0 acc 0 neg false]
    (if (< i (count s))
      (let [c (nth s i)]
        (cond (= c \-) (recur (inc i) acc true)
              (= c \.) (recur (inc i) acc neg)
              :else (recur (inc i) (+ (* 10 acc) (- (int c) 48)) neg)))
      (if neg (- acc) acc))))
(defn tenths [s]
  (let [dot (str/index-of s ".") neg (= \- (first s))
        whole (parse-long (subs s (if neg 1 0) dot)) frac (parse-long (subs s (inc dot)))
        v (+ frac (* whole 10))]
    (if neg (- v) v)))
(defn parse-row [line]
  (let [cut (str/last-index-of line ";")]
    {:station (subs line 0 cut) :t (digits->tenths (subs line (inc cut)))}))
(defn parse-pair [line]
  (let [semi (str/index-of line ";")] [(subs line 0 semi) (tenths (subs line (inc semi)))]))
(defn bump-map [st t] {:lo (min (:lo st) t) :sum (+ (:sum st) t) :hi (max (:hi st) t) :n (inc (:n st))})
(defn bump-vec [[lo sum hi n] t] [(min lo t) (+ sum t) (max hi t) (inc n)])
(defn keys-of [{:keys [station t]}] (+ t (count station)))
(defn pair-of [[station t]] (+ t (count station)))

(def line "Ouagadougou;-12.3")
(def temp "-12.3")
(def rowm {:station "Ouagadougou" :t -123})
(def rowv ["Ouagadougou" -123])
(def stm {:lo -5 :sum 10 :hi 7 :n 3})
(def stv [-5 10 7 3])

(bench "empty loop pass             " (fn [i] i))
(bench "digits->tenths (loop/nth)   " (fn [i] (digits->tenths temp)))
(bench "tenths (index-of/subs/parse)" (fn [i] (tenths temp)))
(bench "count of a 5-char string    " (fn [i] (count temp)))
(bench "nth of a string             " (fn [i] (- (int (nth temp 3)) 48)))
(bench "str/last-index-of           " (fn [i] (str/last-index-of line ";")))
(bench "str/index-of                " (fn [i] (str/index-of line ";")))
(bench "subs                        " (fn [i] (count (subs line 0 11))))
(bench "parse-row -> map            " (fn [i] (:t (parse-row line))))
(bench "parse-pair -> vector        " (fn [i] (nth (parse-pair line) 1)))
(bench "{:keys [..]} destructure    " (fn [i] (keys-of rowm)))
(bench "[a b] destructure           " (fn [i] (pair-of rowv)))
(bench "bump a stats map            " (fn [i] (:n (bump-map stm i))))
(bench "bump a stats vector         " (fn [i] (nth (bump-vec stv i) 3)))
(bench "2-key map literal           " (fn [i] (:t {:station "x" :t i})))
(bench "2-vector literal            " (fn [i] (nth ["x" i] 1)))
(bench "keyword get of a 4-key map  " (fn [i] (:hi stm)))
(bench "nth of a 4-vector           " (fn [i] (nth stv 2)))
;; one transient holding 400 keys, made once (assoc!'s answer threaded); the writes below overwrite keys it holds
(def tv (reduce (fn [t k] (assoc! t k stv)) (transient {}) (range 400)))
(def tm (reduce (fn [t k] (assoc! t k stm)) (transient {}) (range 400)))
(bench "get from a transient        " (fn [i] (nth (get tv (mod i 400)) 0)))
(bench "assoc! a held vector        " (fn [i] (do (assoc! tv (mod i 400) stv) 1)))
(bench "assoc! a held map           " (fn [i] (do (assoc! tm (mod i 400) stm) 1)))
(bench "assoc! a FRESH vector       " (fn [i] (do (assoc! tv (mod i 400) [i i i 1]) 1)))
(bench "assoc! a FRESH map          " (fn [i] (do (assoc! tm (mod i 400) {:lo i :sum i :hi i :n 1}) 1)))
(def pm (persistent! (reduce (fn [t k] (assoc! t k stv)) (transient {}) (range 400))))
(bench "get from a persistent map   " (fn [i] (nth (get pm (mod i 400)) 0)))
(bench "persistent assoc, 400 keys  " (fn [i] (count (assoc pm (mod i 400) stv))))
