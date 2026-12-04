(ns museum.regex-fields
  (:require [clojure.string :as str]))
;; c18 regex splits: whitespace-separated records with mixed delimiters, split on #"\s+" then #"[,;]", numbers
;; pulled with re-seq #"-?\d+".
;; args: <n>

(defn line [i] (str "  rec" i "  a,b;" (mod i 13) "   x" (- (mod (* i 7) 50) 25) ";y" (mod i 3) " "))

(defn run [n]
  (reduce (fn [[fields nums] i]
            (let [parts (str/split (str/trim (line i)) #"\s+")
                  pieces (mapcat #(str/split % #"[,;]") parts)]
              [(+ fields (count pieces)) (+ nums (reduce + (map parse-long (re-seq #"-?\d+" (line i)))))]))
          [0 0]
          (range n)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
