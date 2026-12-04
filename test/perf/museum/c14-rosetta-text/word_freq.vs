(ns museum.word-freq
  (:require [clojure.string :as str]))
;; c14 Rosetta word frequency: slurp, lower-case, split on non-letters, frequencies, top 25 (count desc, word asc).
;; args: <input-file>   units: lines

(defn run [file]
  (let [text (slurp file)
        words (remove str/blank? (str/split (str/lower-case text) #"[^a-z]+"))
        top (take 25 (sort-by (fn [[w n]] [(- n) w]) (frequencies words)))]
    [[(count words) top] (count (str/split-lines text))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[[r units] allocs ns] (measure #(run (first *command-line-args*)))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
