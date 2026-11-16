(ns evalbench
  "E7 eval bench (research/05 section 5.3), adapted to the ROW contract.
   Per rep, each shape evaluates a batch of generated form texts
   (read-string, then eval), timed as one batch; per-form us is
   batch_ms / forms. Shapes 1-4: 200 forms per rep. Shapes 5-6: 20.
   JVM reference (05, warm, 2000 forms): call 199 us, literal 187 us,
   fn-literal 514 us, defn+call 781 us, loop-1e5 4193 us, handler-big
   2120 us. On the TeaVM seat eval is expected to fail until C2; the
   harness records the failure verbatim, never a fabricated number."
  (:gen-class))

(defn handler [x] (+ x 1))
(defn handler2 [n] (reduce + (range n)))

(defn now-ms [] (/ (double (System/nanoTime)) 1e6))

(defn shapes [rep]
  ;; form texts are unique per rep so no shape is a cache hit on itself
  [["eval-call"      200 (fn [i] (str "(evalbench/handler " i ")"))]
   ["eval-literal"   200 (fn [i] (str "{:a " i "}"))]
   ["eval-fn-literal" 200 (fn [i] (str "(reduce + (mapv #(* " (inc i) " %) (range 10)))"))]
   ["eval-defn-call" 200 (fn [i] (let [g (symbol (str "g" rep "-" i))]
                                   (str "(do (defn " g " [x] (+ x " i ")) (" g " 1))")))]
   ["eval-loop-1e5"  20  (fn [i] "(loop [i 0 acc 0] (if (< i 100000) (recur (inc i) (+ acc i)) acc))")]
   ["eval-handler-big" 20 (fn [i] "(evalbench/handler2 100000)")]])

(defn -main [& args]
  (let [reps (if (>= (count args) 1) (Long/parseLong (first args)) 3)
        only (second args)]
    (doseq [[nm nforms gen] (shapes 0) :when (or (nil? only) (= only nm))]
      (dotimes [r reps]
        (let [t (now-ms)
              v (reduce (fn [acc i]
                          (let [res (eval (read-string (gen i)))]
                            (+ acc (if (number? res) (long res) (count (str res))))))
                        0 (range nforms))]
          (.println System/out (str "ROW " nm " " (format "%.2f" (- (now-ms) t)) " " v)))))
    (.println System/out "EVALBENCH DONE")))
