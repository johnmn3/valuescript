;; sched_probe — where the fold site's time goes at many chunks: the units alone, the merges alone, the written form
;; (lazy pmap consumed by reduce, bound to a local so the fold walk does not match it), and the engine called directly.
;;   vs-mesh sched_probe.threads.wasm --workers N -- <file> [<chunk-lines>]
(ns sched-probe
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 20000))
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))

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

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(def text (slurp file))
(def lines (str/split-lines text))
(println "SCHED lines" (count lines) "chunk" chunk-lines)

;; 1: the units alone, through pmap, every result forced
(js/kr.par_reset)
(def t1 (System/nanoTime))
(def r1 (doall (pmap fold-chunk (partition-all chunk-lines lines))))
(println "SCHED 1 units alone, (doall (pmap ...)): ms" (ms t1) "units" (count r1) "spawned" (js/kr.par_spawned) "serial" (js/kr.par_serial))

;; 2: the merges alone, over those results
(def t2 (System/nanoTime))
(def m2 (reduce merge-stats {} r1))
(println "SCHED 2 merges alone: ms" (ms t2) "stations" (count m2))

;; 3: the written form's schedule, not rewritten (the lazy pmap bound to a local, consumed by reduce)
(js/kr.par_reset)
(def t3 (System/nanoTime))
(def m3 (let [rs (pmap fold-chunk (partition-all chunk-lines lines))] (reduce merge-stats {} rs)))
(println "SCHED 3 written schedule (lazy pmap under reduce): ms" (ms t3) "equal" (= m2 m3) "spawned" (js/kr.par_spawned) "serial" (js/kr.par_serial))

;; 4: the engine, called directly over the same partitions
(js/kr.par_reset)
(def t4 (System/nanoTime))
(def m4 (vs.core/prog-h-fold-site merge-stats fold-chunk (partition-all chunk-lines lines) {} (fn [] nil)))
(println "SCHED 4 engine (prog-h-fold-site): ms" (ms t4) "equal" (= m2 m4) "spawned" (js/kr.par_spawned) "serial" (js/kr.par_serial))

;; 5: the engine's units alone (one future a partition, joined in order), no merge
(js/kr.par_reset)
(def t5 (System/nanoTime))
(def r5 (vs.core/prog--thread-pmap-chunks--2 fold-chunk (partition-all chunk-lines lines)))
(println "SCHED 5 engine's units alone (thread-pmap-chunks): ms" (ms t5) "units" (count r5) "spawned" (js/kr.par_spawned) "serial" (js/kr.par_serial))

;; 6: the written form itself (the fold walk rewrites this one when it is on)
(js/kr.par_reset)
(def t6 (System/nanoTime))
(def m6 (reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines lines))))
(println "SCHED 6 the site as written (walk on: the engine): ms" (ms t6) "equal" (= m2 m6) "spawned" (js/kr.par_spawned) "serial" (js/kr.par_serial))
