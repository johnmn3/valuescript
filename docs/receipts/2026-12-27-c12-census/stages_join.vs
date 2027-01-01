(ns census.stages-join
  (:require [clojure.string :as str]))
;; The rest of str_join_build: the same lines lazily mapped, and the join's two spellings over them. args: <n>
(defn row [label n f]
  (vs.core/start-alloc-tracking)
  (let [r (f) a (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]
    (println (format "%-44s %8.2f  %s" label (/ (double a) n) (pr-str r)))))
(defn line [i] (str/join "," [i (* i i) (str "id-" (mod i 97)) (if (even? i) "even" "odd")]))
(let [n (long (parse-long (first *command-line-args*)))
      v (vec (range n))]
  (row "count (mapv line)" n #(count (mapv line (range n))))
  (row "count (doall (map line))" n #(count (doall (map line (range n)))))
  (row "count (doall (map inc))" n #(count (doall (map inc (range n)))))
  (row "apply str (interpose nl (map line))" n #(count (apply str (interpose "\n" (map line (range n))))))
  (row "str/join nl (map line)" n #(count (str/join "\n" (map line (range n)))))
  (row "str/join nl (mapv line)" n #(count (str/join "\n" (mapv line (range n))))))
