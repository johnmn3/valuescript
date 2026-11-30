(ns museum.str-concat-rows)
;; c18 str building: each row is a str of seven pieces (numbers, keywords-as-text, separators); only its length and
;; a running checksum are kept, so every row string is single-use.
;; args: <n>

(defn run [n]
  (reduce (fn [[len chk] i]
            (let [s (str "id=" i ";sq=" (* i i) ";tag=" (name (if (even? i) :even :odd)))]
              [(+ len (count s)) (mod (+ (* chk 31) (count s)) 1000003)]))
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
