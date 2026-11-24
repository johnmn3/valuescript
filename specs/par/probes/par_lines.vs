;; PAR generality probe 2 — text: slurp, split-lines, then folds whose steps are program defns over each line
;; (a per-line checksum and a field parse), a filter, a keep, and a transduce. No 1BRC shapes (no station table).
;;   par_lines <file>
(ns par-lines
  (:require [clojure.string :as str]))

(def file (first (filter #(not= "--" %) *command-line-args*)))

(defn line-sum [line]
  (reduce + 0 (map int line)))

(defn name-len [line]
  (let [i (str/index-of line ";")] (if i i 0)))

(def lines (str/split-lines (slurp file)))
(def t0 (System/nanoTime))
(def checksum (reduce (fn [a s] (mod (+ (* a 31) s) 1000000007)) 7 (map line-sum lines)))
(def longest-name (reduce max 0 (map name-len (filter #(str/includes? % ";") lines))))
(def neg-count (transduce (comp (keep #(when (str/includes? % ";-") (name-len %))) (map (constantly 1))) + 0 lines))
(def t1 (System/nanoTime))
(println "lines" (count lines))
(println "checksum" checksum)
(println "longest-name" longest-name)
(println "neg-count" neg-count)
(println "TIME fold-ms" (quot (- t1 t0) 1000000))
