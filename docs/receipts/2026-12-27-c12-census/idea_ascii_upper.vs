(ns census.idea-ascii-upper
  (:require [clojure.string :as str]))
;; THE WORKED IDEA, proved without a compiler change: museum c12 str_join_build as written, but upper-case takes the
;; kernel ASCII row when the text is all ASCII (its char count is its byte count), else the char walk of today.
;; args: <n>

(defn upper [s]
  (if (= (count s) (vs.core/byte-count s)) (vs.core/prog-h-fmt-upper s) (str/upper-case s)))

(defn run [n]
  (let [lines (map (fn [i] (str/join "," [i (* i i) (str "id-" (mod i 97)) (if (even? i) "even" "odd")])) (range n))
        text (apply str (interpose "\n" lines))
        up (upper text)]
    [(count text) (subs up 0 40) (count (str/reverse (subs text 0 1000)))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
