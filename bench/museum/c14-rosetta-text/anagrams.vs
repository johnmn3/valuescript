(ns museum.anagrams
  (:require [clojure.string :as str]))
;; c14 Rosetta anagrams: n generated words grouped by their sorted letters (group-by (comp str/join sort)),
;; the largest anagram classes.
;; args: <n>   units: words

(defn lcg [x] (mod (+ (* x 1103515245) 12345) 2147483648))

(defn gen-word [x]
  (apply str (map #(char (+ 97 (mod (quot x %) 6))) [1 7 49 343 2401])))

(defn run [n]
  (let [words (distinct (map gen-word (take n (iterate lcg 3))))
        classes (vals (group-by #(str/join (sort %)) words))
        biggest (apply max (map count classes))]
    [[(count words) (count classes) biggest (sort (map #(str/join " " (sort %)) (take 3 (filter #(= biggest (count %)) (sort-by first classes)))))] n]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
