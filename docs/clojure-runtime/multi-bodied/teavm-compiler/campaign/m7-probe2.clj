;; M7 probe v2 — extends probe.clj: for EVERY shape, pure-execution time is
;; measured by compiling the form once into a fn (eval of "(fn [] <form>)")
;; and timing calls to that fn; eval(form) time = compile+execute.
;; compile share = (eval - exec) / eval. Multiple reps, median reported.
;; Same named substitution as probe.clj (in-memory transport stand-in is not
;; even needed here: the measured path is bodies.cljc's read-string+eval).
(ns m7probe2)
(defn now [] (System/nanoTime))
(defn timed-ms [f] (let [t (now) v (f)] [(/ (- (now) t) 1e6) v]))
(defn median [xs] (let [s (sort xs) n (count s)] (nth s (quot n 2))))
(def shapes
  [[:small-arith   "(+ 1 2)"]
   [:small-data    "(into {} (map (fn [i] [i (* i i)])) (range 20))"]
   [:defn-call     "(do (defn m7f [x] (reduce + (map inc (range x)))) (m7f 1000))"]
   [:defn-call-2   "(do (defn m7g [x] (count (filter even? (range x)))) (m7g 1000))"]
   [:core-workload "(reduce + (map inc (range 100000)))"]
   [:core-workload2 "(count (filter even? (range 100000)))"]
   [:state-form    "(do (def m7state (atom 0)) (swap! m7state + 41) @m7state)"]
   [:string-form   "(clojure.string/join \",\" (map str (range 1000)))"]])
(def REPS 15)
(defn run-pass [label]
  (println "PASS" label)
  (doseq [[nm form] shapes]
    (let [parsed (read-string form)
          read-ms (median (map (fn [_] (first (timed-ms #(read-string form)))) (range REPS)))
          eval-ms (median (map (fn [_] (first (timed-ms #(eval parsed)))) (range REPS)))
          ;; compiled-fn arm: compile once, then time pure execution
          cfn (eval (read-string (str "(fn [] " form ")")))
          exec-ms (median (map (fn [_] (first (timed-ms cfn))) (range REPS)))
          compile-ms (- eval-ms exec-ms)
          share (if (pos? eval-ms) (* 100.0 (/ compile-ms eval-ms)) 0.0)]
      (println (str "ROW " label " " nm
                    " read=" (format "%.4f" read-ms)
                    " eval=" (format "%.4f" eval-ms)
                    " exec=" (format "%.4f" exec-ms)
                    " compile=" (format "%.4f" compile-ms)
                    " compile-share-pct=" (format "%.1f" share))))))
(run-pass "warmup")
(run-pass "measured")
(println "M7PROBE2 DONE")
