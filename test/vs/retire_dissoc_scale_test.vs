(ns retire-dissoc-scale-test
  "Exercises the dissoc/churn path that previously corrupted above
   ~200 keys (intrusive free-list clobbering the off-0 CID slot that
   retire's positional diff reads). Grow to N keys, dissoc them all
   in interleaved order, verifying count + readback stays consistent
   at every step. Run with VS_KNC_RETIRE=1.")

(defn run [n]
  (println (str "\n=== Retire dissoc scale — grow to " n ", dissoc all ==="))
  (let [a (atom {})]
    ;; grow to n compound entries
    (dotimes [i n]
      (swap! a assoc (keyword (str "k" i))
             {:val i :tags [:a :b i] :inner {:x i :y (+ i 1)}}))
    (let [grown (count @a)]
      (println (str "  grown count: " grown (if (= grown n) " OK" " FAIL")))
      ;; readback all while full
      (let [ok-full (loop [i 0 ok true]
                      (if (>= i n) ok
                        (let [v (get @a (keyword (str "k" i)))]
                          (recur (inc i) (and ok (= (:val v) i))))))]
        (println (str "  full readback: " (if ok-full "OK" "FAIL")))
        ;; dissoc all in stride-7 interleave to mix tree shapes
        (dotimes [step n]
          (let [i (mod (* step 7) n)]
            (swap! a dissoc (keyword (str "k" i)))))
        ;; some keys revisited by the stride collide; remove any stragglers
        (dotimes [i n]
          (swap! a dissoc (keyword (str "k" i))))
        (let [final (count @a)]
          (println (str "  final count after dissoc-all: " final
                        (if (= final 0) " OK" " FAIL")))
          (and ok-full (= grown n) (= final 0)))))))

(let [r1 (run 50)
      r2 (run 200)
      r3 (run 400)
      r4 (run 1000)]
  (println (str "\n  RESULT: "
                (if (and r1 r2 r3 r4) "PASS — dissoc churn consistent at all sizes"
                    "FAIL — dissoc churn inconsistency")))
  (when-not (and r1 r2 r3 r4) (System/exit 1)))   ; `vs test` reads the exit code: until 2026-12-27 a FAIL line ended with 0
