(ns museum.str-join-build
  (:require [clojure.string :as str]))
;; c12 strings: build CSV-ish lines with str and str/join, a big string with apply str, then StringBuilder-free
;; reverse and upper-case.
;; args: <n>

(defn run [n]
  (let [lines (map (fn [i] (str/join "," [i (* i i) (str "id-" (mod i 97)) (if (even? i) "even" "odd")])) (range n))
        text (apply str (interpose "\n" lines))
        up (str/upper-case text)]
    [(count text) (subs up 0 40) (count (str/reverse (subs text 0 1000)))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
