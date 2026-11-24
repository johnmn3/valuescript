(ns attr
  (:require [clojure.string :as str] [vs.memstat :as ms]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))

(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))

(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn lap [label n t0]
  (let [l (ms/lap!) ab (ms/lap-bytes l) a (nth ab 0) f (nth ab 1) us (quot (- (System/nanoTime) t0) 1000)]
    (println label "n" n "alloc-B" a "freed-B" f "B/row" (if (pos? n) (quot a n) 0) "us" us "ns/row" (if (pos? n) (quot (* 1000 us) n) 0))))

(ms/lap!)
(def text (slurp file))
(ms/lap!)
(def t (System/nanoTime))
(def lines (str/split-lines text))
(def n (count lines))
(lap "split-lines" n t)
(def t (System/nanoTime))
(def chunks (doall (partition-all 20000 lines)))
(def c0 (vec (first chunks)))
(def m (count c0))
(lap "partition-all-doall+vec" n t)
(def t (System/nanoTime))
(def r0 (reduce (fn [a l] (+ a 1)) 0 c0))
(lap "empty-reduce" m t)
(def t (System/nanoTime))
(def r1 (reduce (fn [a l] (+ a (str/index-of l ";"))) 0 c0))
(lap "index-of" m t)
(def t (System/nanoTime))
(def r2 (reduce (fn [a l] (+ a (count (subs l 0 (str/index-of l ";"))))) 0 c0))
(lap "index-of+subs-name+count" m t)
(def t (System/nanoTime))
(def r3 (reduce (fn [a l] (+ a (parse-tenths (subs l (inc (str/index-of l ";")))))) 0 c0))
(lap "index-of+subs-tail+parse-tenths" m t)
(def t (System/nanoTime))
(def r4 (reduce (fn [a l] (+ a (parse-long "123"))) 0 c0))
(lap "parse-long-const" m t)
(def t (System/nanoTime))
(def r4b (reduce (fn [a l] (+ a (count (subs "Hamburg;12.3" 8)))) 0 c0))
(lap "subs-const" m t)
(def t (System/nanoTime))
(def r5 (reduce (fn [a l] (+ a (count (parse-line l)))) 0 c0))
(lap "parse-line" m t)
(def t (System/nanoTime))
(def rows (doall (map parse-line c0)))
(lap "map-parse-line-doall" m t)
(def t (System/nanoTime))
(def acc (persistent! (reduce add-row (transient {}) rows)))
(lap "reduce-add-row-over-rows" m t)
(def t (System/nanoTime))
(def acc2 (persistent! (reduce (fn [a [nm t]] (if (get a nm) a (assoc! a nm t))) (transient {}) rows)))
(lap "transient-get-only" m t)
(def t (System/nanoTime))
(def r6 (reduce (fn [a [nm t]] (+ a (nth [t t t 1] 3))) 0 rows))
(lap "destructure+4-vector" m t)
(def t (System/nanoTime))
(def acc3 (persistent! (reduce add-row (transient {}) (map parse-line c0))))
(lap "fold-chunk(whole)" m t)
(println "check" r0 r1 r2 r3 r4 r4b r5 (count acc) (count acc2) r6 (count acc3))
