(ns ^:vs/repl tl-04a-transducible-classification-test
  "tl-04a transducible-classification-matches — the `=>>`/`=>`/`x>`/`x>>`
   classifier's verdict, read via expansion inspection (`macroexpand-1`):
   pure transducer-family pipelines fuse into `(sequence <xf> coll)`, and
   every non-transducible step stays outside the fused groups — no silent
   misfusion.

   Note: `vs.macros/is-transducible?` is a macroexpansion-time function over
   kernel form values; called at runtime on compiled constants it answers
   false for every list shape (measured). The classifier's real verdict is
   the expansion, which is what this test pins. The `^:vs/repl` on the ns
   carries the runtime compiler so `macroexpand-1` works under `vs test`."
  (:require [clojure.test :refer [deftest testing is]]))

(def ^:private roster-cases
  "One [pipeline expansion] pair per transducible head: a single step must
   fuse to (sequence <step> coll) with the collection untouched."
  [[(quote (x>> coll (map inc)))             (quote (sequence (map inc) coll))]
   [(quote (x>> coll (filter odd?)))         (quote (sequence (filter odd?) coll))]
   [(quote (x>> coll (remove nil?)))         (quote (sequence (remove nil?) coll))]
   [(quote (x>> coll (keep identity)))       (quote (sequence (keep identity) coll))]
   [(quote (x>> coll (mapcat seq)))          (quote (sequence (mapcat seq) coll))]
   [(quote (x>> coll (take 3)))              (quote (sequence (take 3) coll))]
   [(quote (x>> coll (drop 2)))              (quote (sequence (drop 2) coll))]
   [(quote (x>> coll (take-while odd?)))     (quote (sequence (take-while odd?) coll))]
   [(quote (x>> coll (drop-while odd?)))     (quote (sequence (drop-while odd?) coll))]
   [(quote (x>> coll (take-nth 2)))          (quote (sequence (take-nth 2) coll))]
   [(quote (x>> coll (partition-all 3)))     (quote (sequence (partition-all 3) coll))]
   [(quote (x>> coll (partition-by odd?)))   (quote (sequence (partition-by odd?) coll))]
   [(quote (x>> coll (dedupe)))              (quote (sequence (dedupe) coll))]
   [(quote (x>> coll (distinct)))            (quote (sequence (distinct) coll))]
   [(quote (x>> coll (replace {1 2})))       (quote (sequence (replace {1 2}) coll))]
   [(quote (x>> coll (map-indexed vector)))  (quote (sequence (map-indexed vector) coll))]
   [(quote (x>> coll (keep-indexed vector))) (quote (sequence (keep-indexed vector) coll))]
   [(quote (x>> coll (random-sample 0.5)))    (quote (sequence (random-sample 0.5) coll))]
   [(quote (x>> coll (halt-when odd?)))      (quote (sequence (halt-when odd?) coll))]
   [(quote (x>> coll (cat)))                 (quote (sequence (cat) coll))]])

(deftest tl-04a-transducible-classification-matches
  (testing "every roster head fuses as a single transducer step"
    (doseq [[input expected] roster-cases]
      (is (= expected (macroexpand-1 input))
          (str "pipeline " (pr-str input) " should fuse"))))
  (testing "a pure multi-step pipeline fuses into one comp"
    (is (= (quote (sequence (comp (map inc) (filter odd?) (take 3)) coll))
           (macroexpand-1 (quote (x>> coll (map inc) (filter odd?) (take 3)))))))
  (testing "a non-transducible step is never fused: it stays outside"
    (is (= (quote (apply + (sequence (map inc) coll)))
           (macroexpand-1 (quote (x>> coll (map inc) (apply +))))))
    (is (= (quote (sequence (map inc) (println :x coll)))
           (macroexpand-1 (quote (x>> coll (println :x) (map inc))))))
    (is (= (quote (sequence (filter odd?) (println :x (sequence (map inc) coll))))
           (macroexpand-1 (quote (x>> coll (map inc) (println :x) (filter odd?)))))))
  (testing "interpose is deliberately not fused (roster exclusion)"
    ;; macros.vs: the fused interpose xform drops separators on seq sources.
    (is (= (quote (sequence (map inc) (interpose :s coll)))
           (macroexpand-1 (quote (x>> coll (interpose :s) (map inc)))))))
  (testing "=>> fuses inside the parallel dispatch"
    ;; structural: (apply concat (pmap-sync (fn [chunk] (vec (sequence
    ;; <fused> chunk))) (partition-all <n> coll))) — the chunk size is the
    ;; m-auto-par-chunk-size atom, not pinned here.
    (let [e (macroexpand-1 (quote (=>> coll (map inc) (filter odd?))))
          forms (filter seq? (tree-seq seq? seq e))]
      (is (= (quote apply) (first e)))
      (is (some (fn [f] (= (quote pmap-sync) (first f))) forms)
          "the parallel dispatch is present")
      (is (some (fn [f] (= (quote (comp (map inc) (filter odd?))) f)) forms)
          "the steps fuse into one comp inside the pmap fn"))))
