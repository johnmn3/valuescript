;; sched2_probe — where the fold site's time goes at many chunks: the units alone, the merges alone, the written form
;; (lazy pmap consumed by reduce, bound to a local so the fold walk does not match it), and the engine called directly.
;;   vs-mesh sched2_probe.threads.wasm --workers N -- <file> [<chunk-lines>]
(ns sched2-probe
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


(defn site2 [rf slice-fn slices init win]
  (reduce rf init (vs.core/prog-h-lzpmap slice-fn (map vector slices) [] win)))

(defn run [label thunk]
  (js/kr.par_reset)
  (let [t (System/nanoTime)
        m (thunk)]
    (println "SCHED2" label "ms" (ms t) "stations" (count m) "spawned" (js/kr.par_spawned) "serial" (js/kr.par_serial))
    m))

(def ref (run "written schedule (lazy pmap under reduce):" (fn [] (let [rs (pmap fold-chunk (partition-all chunk-lines lines))] (reduce merge-stats {} rs)))))
(def a6 (run "one future a slice, window 6, merge as each joins:" (fn [] (site2 merge-stats fold-chunk (partition-all chunk-lines lines) {} 6))))
(println "SCHED2 equal" (= ref a6))
(def a8 (run "one future a slice, window 8:" (fn [] (site2 merge-stats fold-chunk (partition-all chunk-lines lines) {} 8))))
(println "SCHED2 equal" (= ref a8))
(def a32 (run "one future a slice, window 32:" (fn [] (site2 merge-stats fold-chunk (partition-all chunk-lines lines) {} 32))))
(println "SCHED2 equal" (= ref a32))
(def e (run "engine as landed (join all, then merge):" (fn [] (vs.core/prog-h-fold-site merge-stats fold-chunk (partition-all chunk-lines lines) {} (fn [] nil)))))
(println "SCHED2 equal" (= ref e))
(def ref2 (run "written schedule again:" (fn [] (let [rs (pmap fold-chunk (partition-all chunk-lines lines))] (reduce merge-stats {} rs)))))
(def b6 (run "window 6 again:" (fn [] (site2 merge-stats fold-chunk (partition-all chunk-lines lines) {} 6))))
(def b32 (run "window 32 again:" (fn [] (site2 merge-stats fold-chunk (partition-all chunk-lines lines) {} 32))))
