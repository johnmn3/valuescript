(ns threading.plain-threading-test
  "Plain-threading correctness — the traditional, non-fusing runtime.

   RE-HOMED CORPUS. This suite is what survived the D1 de-scope of the
   auto-par-fuse rewriter (2026-08-06: \"We can also ease
   up on the par/fuse requirements. Those are big. We can ship a
   traditional, non-auto-parallel-fusing-runtime for now.\"). The eight
   `test/vs/auto-par-fuse/*.vs` suites asserted two different things at
   once — that a pipeline produced the RIGHT VALUE, and that the compiler
   had rewritten it into a fused/parallel shape. The second claim is gone
   with the fusor; the first is not, and every value assertion below is
   carried over from those files verbatim in meaning.

   What changed underneath: `->` and `->>` are now expanded by the plain
   `.vs` twins `expand-thread-first` / `expand-thread-last`
   (src/vs/macros.vs:149,159) — nested threading exactly as written, no
   sequence fusion, no transducer fusion, no chunked parallel dispatch.
   These tests pin that the values are the same ones the fused path was
   supposed to produce.

   Retired with the fusor, and deliberately NOT re-homed: every assertion
   about par-vs-sequential SHAPE (cost-gate downgrades, tree-reduce
   emission, split-merge chunking, cross-binding inlining, ^:fuse
   inter-procedural harvest). Those tested a rewriter that no longer
   exists.

   Bands:
     §1 ->> thread-last          (from phase-1, phase-2, phase-7)
     §2 nested call chains       (from phase-1, phase-7)
     §3 -> thread-first          (the _pathFirst breakage's replacement)
     §4 side-effect order        (from phase-2, phase-7)
     §5 let-bound pipelines      (from phase-3)
     §6 escape valves + metadata (from phase-0, phase-2, phase-3)
     §7 stateful transducibles   (from phase-5)
     §8 for / loop               (from phase-1, phase-2, phase-3)
     §9 helper-defn composition  (from phase-6)
     §10 reducers over ranges    (from phase-4)

   HARNESS STATUS AT THE COMMIT THAT ADDED THIS FILE — measured, not
   assumed. the `.vs` test harness cannot run ANY `.vs` suite green at this
   tip, with or without VS_BOOT_ARTIFACTS=1. Witness: the unrelated
   `test/vs/bug1_exact_test.vs` fails `RuntimeError: memory access out of
   bounds` identically before and after the D1 change; with the boot-artifact
   flag the same wall reads `TypeError: $.$ns.vs.ir/map-array is not a
   function`. That blocker is the IR boot artifact / vs1.wasm trap, not this
   suite and not the de-scope, and it is integrator-owned (KEY-2, p23 bake).
   So this file is carried UN-RUN: it reads cleanly (62 top-level forms
   through readStringAll on a booted runtime) and every assertion in it is
   a value carried over from a suite that asserted the same value, but it
   has not been executed green here. What IS executed green for D1 is
   test/plain_threading_expansion_test.js (25/25) — the expansion-level
   contract. Run this one the moment the `.vs` harness recovers.

   Run: VS_BOOT_ARTIFACTS=1 vs/bin/vs test \\
          test/vs/threading/plain-threading-test.vs"
  (:require [clojure.test :refer [deftest is testing]]))

;; ============================================================================
;; §1 ->> thread-last — (->> x (f a) g) is (g (f a x)), nothing more
;; ============================================================================

(deftest tl-small-literal-vector
  (testing "(->> [1 2 3 4 5] (map inc) (filter odd?))"
    (is (= [3 5] (vec (->> [1 2 3 4 5] (map inc) (filter odd?))))
        "(map inc) on [1..5] → [2..6], then (filter odd?) → (3 5)")))

(deftest tl-range-100-reduce
  (testing "(->> (range 100) (map inc) (reduce +))"
    (is (= 5050 (->> (range 100) (map inc) (reduce +))))))

(deftest tl-range-100k-reduce
  (testing "(->> (range 100000) (map inc) (reduce +)) — sum 1..100000"
    (is (= 5000050000 (->> (range 100000) (map inc) (reduce +))))))

(deftest tl-range-100k-filter-reduce
  (testing "(->> (range 100000) (map inc) (filter odd?) (reduce +))"
    ;; 50000 odd numbers 1,3,…,99999 → sum = 50000^2
    (is (= 2500000000 (->> (range 100000) (map inc) (filter odd?) (reduce +))))))

(deftest tl-repeat-literal
  (testing "(->> (repeat 50 7) (map inc) (reduce +)) — 50 copies of 8"
    (is (= 400 (->> (repeat 50 7) (map inc) (reduce +))))))

(deftest tl-vec-of-literal
  (testing "(->> (vec [1 2 3]) (map inc))"
    (is (= [2 3 4] (vec (->> (vec [1 2 3]) (map inc)))))))

(deftest tl-take-with-literal
  (testing "(->> (take 10 (range 1000)) (map inc) (reduce +)) — sum 1..10"
    (is (= 55 (->> (take 10 (range 1000)) (map inc) (reduce +))))))

(deftest tl-let-bound-seed
  (testing "let-bound seed threads the same way as a literal one"
    (let [coll (range 50)]
      (is (= 1275 (->> coll (map inc) (reduce +)))))))

(deftest tl-empty-literal-vector
  (testing "(->> [] (map inc) (filter odd?)) does not crash"
    (is (= [] (vec (->> [] (map inc) (filter odd?)))))))

(deftest tl-mixed-transducible-and-take
  (testing "(->> (range 10) (map inc) (take 3))"
    (is (= [1 2 3] (vec (->> (range 10) (map inc) (take 3)))))))

(deftest tl-into-vec
  (testing "(->> (range 1024) (map inc) (into [])) equals the transducer arity"
    (let [threaded (->> (range 1024) (map inc) (into []))
          reference (into [] (map inc) (range 1024))]
      (is (= reference threaded)))))

(deftest tl-anonymous-fn-body
  (testing "(->> (range 10000) (map (fn [x] (inc x))) (reduce +))"
    (is (= 50005000 (->> (range 10000) (map (fn [x] (inc x))) (reduce +))))))

;; ============================================================================
;; §2 Nested call chains — evaluated as written, NOT unwound into a pipeline
;; ============================================================================

(deftest nested-reduce-over-map
  (testing "(reduce + (map inc (range 100000)))"
    (is (= 5000050000 (reduce + (map inc (range 100000)))))))

(deftest nested-count-filter-map
  (testing "(count (filter odd? (map inc (range 100000))))"
    (is (= 50000 (count (filter odd? (map inc (range 100000))))))))

(deftest nested-deeply-nested-reduce
  (testing "(reduce + (filter even? (map inc (range 100000))))"
    ;; 2,4,…,100000 → 50000*50001
    (is (= 2500050000 (reduce + (filter even? (map inc (range 100000))))))))

(deftest nested-small-chain
  (testing "(filter odd? (map inc (range 5)))"
    (is (= [1 3 5] (vec (filter odd? (map inc (range 5))))))
    (is (= 9 (reduce + (filter odd? (map inc (range 5))))))))

(deftest nested-distinct-over-map
  (testing "(distinct (map inc (range 1024)))"
    (let [r (distinct (map inc (range 1024)))]
      (is (= 1024 (count r))))))

;; ============================================================================
;; §3 -> thread-first — (-> x (f a) g) is (g (f x a)), nested as written
;;
;; This band is the replacement for the retired `_pathFirst` leg: under the
;; fusor every non-transducible thread-first step went through a JS path
;; helper that the L6 F5 flip deleted, so `->` threw ReferenceError on the
;; auto-walked path. Plain threading has no such leg to lose.
;; ============================================================================

(deftest tf-arithmetic-chain
  (testing "(-> 5 (- 2) (* 3)) → (* (- 5 2) 3)"
    (is (= 9 (-> 5 (- 2) (* 3))))))

(deftest tf-bare-symbol-step
  (testing "a bare symbol step wraps as (f x)"
    (is (= 4 (-> [1 2 3] (conj 4) count)))))

(deftest tf-map-assoc-get
  (testing "(-> {:a 1} (assoc :b 2) (get :b))"
    (is (= 2 (-> {:a 1} (assoc :b 2) (get :b))))
    (is (= 1 (-> {:a 1} (assoc :b 2) (get :a))))))

(deftest tf-nested-inside-thread-last
  (testing "-> and ->> nest as written"
    (is (= [2 3 4] (-> (->> [1 2 3] (map inc)) vec)))
    (is (= 9 (->> [1 2 3] (map inc) (reduce +))))))

(deftest tf-string-steps
  (testing "thread-first over string ops"
    (is (= "llo" (-> "hello" (subs 1) (subs 1))))))

;; ============================================================================
;; §4 Side-effect order — nothing runs out of order, because nothing runs
;;    in parallel
;; ============================================================================

(deftest effects-source-order-preserved
  (testing "(->> coll (map (fn [n] (swap! a conj n) n))) keeps source order"
    (let [a (atom [])
          coll (range 100)]
      (doall (->> coll (map (fn [n] (swap! a conj n) n))))
      (is (= 100 (count @a)) "every element's effect fired")
      (is (= (vec coll) @a) "and fired in source order"))))

(deftest effects-last-write-wins
  (testing "(->> (range 100) (map #(reset! a %))) — last write is 99"
    (let [a (atom 0)]
      (doall (->> (range 100) (map (fn [n] (reset! a n)))))
      (is (= 99 @a)))))

(deftest effects-count-over-large-pipeline
  (testing "1000 swaps fire exactly 1000 times"
    (let [a (atom [])]
      (doall (->> (range 1000) (map (fn [n] (swap! a conj n) n))))
      (is (= 1000 (count @a))))))

;; ============================================================================
;; §5 let-bound pipelines — each binding evaluates on its own; the split and
;;    the joined form agree on the VALUE (the inliner that used to merge
;;    them is retired, the equality is not)
;; ============================================================================

(deftest let-two-binding-split-matches-joined
  (testing "split across a let equals the joined pipeline"
    (let [coll [1 2 3 4]
          split (let [a (->> coll (map inc))]
                  (->> a (filter odd?) (reduce +)))
          joined (->> coll (map inc) (filter odd?) (reduce +))]
      (is (= joined split))
      (is (= 8 split)))))

(deftest let-three-binding-cascade
  (testing "a three-stage let cascade equals the joined pipeline"
    (let [coll [1 2 3 4 5]
          split (let [a (->> coll (map inc))
                      b (->> a (filter odd?))]
                  (->> b (map (fn [x] (* 2 x))) (reduce +)))
          joined (->> coll (map inc) (filter odd?)
                      (map (fn [x] (* 2 x))) (reduce +))]
      (is (= joined split))
      ;; 16, not 18: [1 2 3 4 5] -> inc [2 3 4 5 6] -> odd? [3 5] -> *2 [6 10] -> 16 (Clojure, babashka
      ;; 1.13.223, 2026-09-24). 18 is the sum WITHOUT the inc stage — the dropped-stage bug this section
      ;; guards against.
      (is (= 16 split)))))

(deftest let-multi-use-binding
  (testing "(let [a (->> coll (map inc))] (concat a a)) — `a` used twice"
    (let [coll [1 2 3]
          r (let [a (vec (->> coll (map inc)))]
              (vec (concat a a)))]
      (is (= [2 3 4 2 3 4] r)))))

(deftest let-impure-rhs-fires-once
  (testing "an impure let RHS fires exactly as many times as it has elements"
    (let [counter (atom 0)
          r (let [a (vec (->> [1 2 3] (map (fn [x] (swap! counter inc) x))))]
              a)]
      (is (= [1 2 3] r))
      (is (= 3 @counter) "side effect fired exactly 3 times"))))

(deftest let-non-pipeline-rhs
  (testing "a let whose RHS is not a pipeline is untouched"
    (let [n (+ 1 2)]
      (is (= 3 n)))))

;; ============================================================================
;; §6 Escape valves and fusion metadata — still parse, still evaluate, and
;;    now mean nothing to the compiler beyond what is noted
;; ============================================================================

(deftest no-fuse-identity
  (testing "(no-fuse expr) evaluates to expr"
    (is (= 42 (no-fuse 42)) "scalar passes through")
    (is (= [1 2 3] (no-fuse [1 2 3])) "vector passes through")
    (is (= 6 (no-fuse (+ 1 2 3))) "form is evaluated")))

(deftest no-fuse-over-a-pipeline
  (testing "(no-fuse (->> …)) still produces the pipeline's value"
    (is (= 21 (no-fuse (->> (range 6) (map inc) (reduce +))))
        "sum 1..6")
    (is (= [2 3 4] (vec (no-fuse (->> [1 2 3] (map inc))))))))

(deftest auto-explain-returns-data
  (testing "(auto-explain expr) returns a form, not the value"
    (let [r (auto-explain (->> [1 2 3] (map inc)))]
      (is (some? r) "non-nil return")
      (is (sequential? r) "result is sequential data, not a scalar"))))

(deftest auto-explain-does-not-evaluate
  (testing "(auto-explain expr) does not run the expression"
    (let [a (atom 0)]
      (auto-explain (do (swap! a inc) 1))
      (is (= 0 @a) "side effect did not fire — the body is data"))))

(defn ^:pure marked-pure [xs] (->> xs (map inc) (reduce +)))
(defn ^:sequential marked-sequential [xs] (reduce + 0.0 xs))
(defn ^:no-fuse marked-no-fuse [xs] (vec (->> xs (map inc) (filter odd?))))

(deftest fusion-metadata-does-not-change-values
  (testing "^:pure / ^:sequential / ^:no-fuse are inert, not breaking"
    (is (= 9 (marked-pure [1 2 3])))
    (is (= 249.75 (marked-sequential [99.9 99.9 49.95])))
    (is (= [3 5] (marked-no-fuse [1 2 3 4 5])))))

(deftest step-level-metadata-does-not-change-values
  (testing "^:impure on a step's fn does not change the result"
    (is (= 9 (->> [1 2 3] (map ^:impure inc) (reduce +))))))

;; ============================================================================
;; §7 Stateful transducibles — sequential by construction now
;; ============================================================================

(deftest stateful-distinct
  (testing "(->> coll (map inc) (distinct)) over duplicates"
    (let [coll (vec (concat (range 512) (range 512)))
          r (->> coll (map inc) (distinct))]
      (is (= 512 (count r)))
      (is (= (set (map inc coll)) (set r))))))

(deftest stateful-distinct-small
  (testing "tiny input + distinct"
    (is (= #{1 2 3} (set (->> [1 2 3 1 2 3] (distinct)))))))

(deftest stateful-dedupe
  (testing "dedupe collapses only CONSECUTIVE duplicates"
    (is (= [1 2 1] (vec (->> [1 1 2 2 1] (dedupe)))))))

(deftest stateful-take
  (testing "(take N) with N under and over the available count"
    (is (= [1 2 3] (vec (->> [1 2 3 4 5] (take 3)))))
    (is (= [1 2 3] (vec (->> [1 2 3] (take 10)))))))

(deftest stateful-drop
  (testing "(drop N)"
    (is (= [3 4 5] (vec (->> (range 6) (drop 3)))))))

(deftest stateful-take-with-followup
  (testing "(map inc) (take 3) (map str) — the followup applies post-take"
    (is (= ["1" "2" "3"] (vec (->> (range 10) (map inc) (take 3) (map str)))))))

;; ============================================================================
;; §8 for / loop — served by the `.vs` expanders now that the walker's
;;    for→mapv rewrite is gone; both are still eager and still correct
;; ============================================================================

(deftest for-squares
  (testing "(for [x (range 5)] (* x x))"
    (is (= [0 1 4 9 16] (vec (for [x (range 5)] (* x x)))))))

(deftest for-doubles
  (testing "(for [x (range 5)] (* 2 x))"
    (is (= [0 2 4 6 8] (vec (for [x (range 5)] (* 2 x)))))))

(deftest loop-recur-preserved
  (testing "loop bindings survive the walk untouched"
    (is (= 10 (loop [i 0 acc 0]
                (if (< i 5) (recur (inc i) (+ acc i)) (+ acc 0)))))))

;; ============================================================================
;; §9 Helper-defn composition — plain calls, no inter-procedural inlining
;; ============================================================================

(defn step-a [coll] (->> coll (map inc)))
(defn step-b [coll] (->> coll (filter odd?)))

(deftest helper-composition-matches-joined
  (testing "(step-b (step-a coll)) equals the unwrapped pipeline"
    (let [coll [1 2 3 4 5 6]
          composed (step-b (step-a coll))
          unwrapped (->> coll (map inc) (filter odd?))]
      (is (= (vec unwrapped) (vec composed))))))

(deftest helper-composition-with-reduce
  (testing "(reduce + (step-b (step-a coll)))"
    (let [coll [1 2 3 4 5 6 7]]
      ;; 15, not 16: [1..7] -> inc [2..8] -> odd? [3 5 7] -> 15 (Clojure, babashka 1.13.223, 2026-09-24).
      ;; 16 is (reduce + (filter odd? coll)) WITHOUT step-a's inc — the same dropped-stage bug.
      (is (= 15 (reduce + (step-b (step-a coll))))))))

(deftest helper-opaque-defn-still-runs
  (testing "a ^:no-fuse helper still produces the right value"
    (is (= [3 5] (marked-no-fuse [1 2 3 4 5])))))

;; ============================================================================
;; §10 Reducers over ranges — the values phase-4 asserted, minus every
;;     claim about HOW they were reduced
;; ============================================================================

(deftest reduce-sum-large-range
  (testing "(->> (range 100000) (map inc) (reduce +))"
    (is (= 5000050000 (->> (range 100000) (map inc) (reduce +))))))

(deftest reduce-sum-with-init
  (testing "(reduce + 7 …) carries the init through"
    (is (= 2500000007 (->> (range 100000) (map inc) (filter odd?) (reduce + 7))))))

(deftest reduce-product
  (testing "(->> (range 1 11) (reduce *)) — 10!"
    (is (= 3628800 (->> (range 1 11) (reduce *))))))

(deftest reduce-min-max
  (testing "min / max over a large range"
    (is (= 1 (->> (range 100000) (map inc) (reduce min))))
    (is (= 100000 (->> (range 100000) (map inc) (reduce max))))))

(deftest reduce-bitwise
  (testing "bit-or / bit-and / bit-xor agree with the direct reduce"
    (let [coll (vec (range 2048))]
      (is (= (reduce bit-or 0 coll) (->> coll (reduce bit-or 0))))
      (is (= (reduce bit-and 4095 coll) (->> coll (reduce bit-and 4095))))
      (is (= (reduce bit-xor 0 coll) (->> coll (reduce bit-xor 0)))))))

(deftest reduce-into-collections
  (testing "(into []) and (into #{}) over a range with duplicates"
    (let [coll (vec (concat (range 1024) (range 512)))]
      (is (= (vec coll) (->> coll (into []))))
      (is (= 1024 (count (->> coll (into #{}))))))))

(deftest reduce-tiny-seeds
  (testing "tiny seeds reduce correctly"
    (is (= 45 (->> (range 10) (reduce +))))
    (is (= 55 (->> (range 10) (map inc) (reduce +))))))

;; ============================================================================
;; Report
;; ============================================================================

(let [r (deref *test-results*)]
  (println (str "\nplain-threading-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed"))
  (when (pos? (aget r ":fail"))
    (js/process.exit 1)))
