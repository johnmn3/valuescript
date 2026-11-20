;; Retention probe 11 (p10 plus: partitions in a vector under pmap; one partition walked twice; pmap-count at a second chunk size): the slope INSIDE one top-level form. A step fn snaps every 10,000 elements, so the live and
;; claimed growth per element is read while the form runs (before any toss at the form's end), then after it.
;;   wasmtime run ... --dir DATA::/ p4_slope.wasm /r50000.txt <exp>
(ns p11-hold
  (:require [clojure.string :as str] [vs.memstat :as m]))

(defn snap [tag]
  (let [c (m/classes) bs (m/block-sizes) live (:live c) c15 (m/c15)
        lb (reduce + 0 (map * (take 15 live) (take 15 bs)))]
    (println "SNAP" tag "regions" (vs.core/rt-region-ctr) "live-bytes" (+ lb (nth c15 2))
             "live" (take 15 live) "total" (take 15 (:total c)))))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def exp (second args))

(defn pair [l] [l 1])
;; vanilla_1brc.vs's parse-tenths and parse-line, verbatim
(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))
(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
(defn step [k _] (when (zero? (rem k 10000)) (snap (str "in-" k))) (inc k))
(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
(defn add-row-snap [acc row]
  (let [k (count (persistent! (transient {})))] nil)
  (add-row acc row))

(defn fold-chunk [ls] (persistent! (reduce add-row (transient {}) (map parse-line ls))))
(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))
(defn subchunks [v n] (mapv (fn [j] (subvec v (* j n) (min (count v) (* (inc j) n)))) (range (quot (+ (count v) (dec n)) n))))
(defn fold-eager [ls] (persistent! (reduce (fn [acc l] (add-row acc (parse-line l))) (transient {}) ls)))
(defn parse-int-row [line] [(count line) (parse-tenths (subs line (inc (str/index-of line ";"))))])
(defn fold-introws [ls] (persistent! (reduce add-row (transient {}) (map parse-int-row ls))))
(defn cnt-chunk [ls] (reduce (fn [k _] (inc k)) 0 (map pair ls)))
(def one-vec-a nil)
(def lines (str/split-lines (slurp file)))
(snap "split")
(def result
  (case exp
    "map-pair" (reduce step 0 (map pair lines))
    "map-parse" (reduce step 0 (map parse-line lines))
    "vec-step" (reduce (fn [k l] (pair l) (step k l)) 0 lines)
    "map-one" (reduce step 0 (map (fn [l] 1) lines))
    "seq-vec" (reduce step 0 (seq lines))
    ;; the fold's map store alone, rows made eagerly per element (no lazy seq), with a row counter snapping
    "assoc-vec" (let [n (count lines)]
                  (loop [i 0 acc (transient {})]
                    (if (< i n)
                      (do (when (zero? (rem i 10000)) (snap (str "in-" i)))
                          (recur (inc i) (add-row acc (parse-line (nth lines i)))))
                      (count (persistent! acc)))))
    "loop-pair" (loop [s (map pair lines) k 0] (if (seq s) (do (when (zero? (rem k 10000)) (snap (str "in-" k))) (recur (next s) (inc k))) k))
    "range-pair" (reduce step 0 (map (fn [i] [i 1]) (range 50000)))
    "calls" (loop [j 0] (if (< j 5) (do (reduce (fn [k _] (inc k)) 0 (map pair (subvec lines (* j 10000) (* (inc j) 10000)))) (snap (str "call-" j)) (recur (inc j))) j))
    "eager-pair" (reduce step 0 (mapv pair lines))
    "into-pair" (count (into [] (map pair) lines))
    "map-fold" (count (persistent! (reduce (fn [acc row] (let [k (count acc)] (when (zero? (rem (+ k (rand-int 1)) 1)) nil)) (add-row acc row)) (transient {}) (map parse-line lines))))
    "fold-forms" (count (persistent! (reduce add-row (transient {}) (map parse-line lines))))
    "part-count" (reduce + 0 (map count (partition-all 10000 lines)))
    "part-fold" (count (reduce merge-stats {} (map fold-chunk (partition-all 10000 lines))))
    "pmap-fold" (count (reduce merge-stats {} (pmap fold-chunk (partition-all 10000 lines))))
    "pmap-subv" (count (reduce merge-stats {} (pmap fold-chunk (subchunks lines 10000))))
    "loop-subv" (let [cs (subchunks lines 10000)] (loop [j 0 m {}] (if (< j (count cs)) (let [r (fold-chunk (nth cs j))] (snap (str "chunk-" j)) (recur (inc j) (merge-stats m r))) (count m))))
    "pmap-eager" (count (reduce merge-stats {} (pmap fold-eager (subchunks lines 10000))))
    "pmap-introws" (count (reduce merge-stats {} (pmap fold-introws (subchunks lines 10000))))
    "pmap-cnt" (reduce + 0 (pmap cnt-chunk (subchunks lines 10000)))
    "map-cnt" (reduce + 0 (map cnt-chunk (subchunks lines 10000)))
    "one-vec" (do (snap "vec-before") (def held (pair (nth lines 7))) (snap "vec-after") (def held2 [(nth lines 8) 2 3 4]) (snap "vec4-after") 1)
    "pa-pmap-eager" (count (reduce merge-stats {} (pmap fold-eager (partition-all 10000 lines))))
    "pa-pmap-introws" (count (reduce merge-stats {} (pmap fold-introws (partition-all 10000 lines))))
    "pa-pmap-cnt" (reduce + 0 (pmap cnt-chunk (partition-all 10000 lines)))
    "pa-pmap-count" (reduce + 0 (pmap count (partition-all 10000 lines)))
    "pa-map-eager" (count (reduce merge-stats {} (map fold-eager (partition-all 10000 lines))))
    "pa-vec-outside" (reduce + 0 (pmap count (map vec (partition-all 10000 lines))))
    "subv-seq-inside" (reduce + 0 (pmap (fn [v] (reduce (fn [k _] (inc k)) 0 (seq v))) (subchunks lines 10000)))
    "pa-seq-outside" (reduce + 0 (map count (partition-all 10000 lines)))
    "pa-future" (let [ps (partition-all 10000 lines)] (reduce + 0 (map (fn [p] @(future (count p))) ps)))
    "pa-doall-future" (let [ps (partition-all 10000 lines)] (reduce + 0 (map (fn [p] (let [q (doall p)] @(future (count q)))) ps)))
    "pmap-vecofparts" (reduce + 0 (pmap count (vec (partition-all 10000 lines))))
    "pmap-count-25k" (reduce + 0 (pmap count (partition-all 25000 lines)))
    "held-part-walk" (let [p (first (partition-all 50000 lines))] (snap "part-made") (count p) (snap "walked-once") (count p) (snap "walked-twice") (count p))
    0))
(snap (str "after-" exp))
(def again (count lines))
(snap "next-form")
(def again2 (count lines))
(snap "form-3")
(def again3 (count lines))
(snap "form-4")
(println "RESULT" exp result)
