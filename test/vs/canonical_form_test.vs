;; canonical_form_test.vs — c-speed U2.2, L-WALK: CF / ARM / ST (U2.2-CHANGES §1a;
;; u2.2-plan/PLAN.md §1 L-WALK done-when; brief §2.1 completion table, §2.5).
;; Every reduce-shaped spelling normalises to the one canonical form
;; (rt-reduce CTX SRC XF RF INIT), CTX in {:transduce :reduce :into :run}
;; (compile-time-only, PLAN §8.2 CF-D1), and lowers into the source-arm table
;; (a) byte window · (b) indexed · (c) range · (d) cursor walk, chosen by one
;; run-time door test on SRC (C-2). The rewrite may change speed and the arm
;; that runs, never an answer, a completion count, or an evaluation order the
;; purity gate protects. THE SITES SIT IN TOP-LEVEL DEFNS, not inside `is`:
;; the walk does not enter is / are / assert.
;; READINGS: the answer rows are Clojure's answers and hold fused or unfused
;; (they are the baseline this file was checked against on pair 61a516ab, where
;; the new spellings run through U2.1's step protocol unfused). The CTX rows
;; (auto-explain's :vs/dispatch) and the fused-order rows pin U2.2's walk and
;; read only on a pair that carries it (probe pair 1).
(ns canonical-form-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; ── CTX in auto-explain: every spelling names its context ─────────────────────────────────────────────
;; auto-explain is a quoting diagnostic: the walk leaves its argument as written
;; (analyzer.vs f1-walk) and vs.macros/expand-auto-explain prints the canonical form.
(deftest ctx-in-auto-explain
  (is (= :reduce    (:vs/dispatch (meta (auto-explain (reduce + 0 (map inc [1 2 3])))))))
  (is (= :reduce    (:vs/dispatch (meta (auto-explain (reduce + (map inc [1 2 3])))))) "the no-init arity is :reduce (acc-unset)")
  (is (= :transduce (:vs/dispatch (meta (auto-explain (transduce (map inc) + 0 [1 2 3]))))))
  (is (= :into      (:vs/dispatch (meta (auto-explain (into [] (map inc) [1 2 3]))))))
  (is (= :into      (:vs/dispatch (meta (auto-explain (mapv inc [1 2 3]))))))
  (is (= :into      (:vs/dispatch (meta (auto-explain (filterv odd? [1 2 3]))))))
  (is (= :run       (:vs/dispatch (meta (auto-explain (run! prn [1 2 3]))))))
  (is (= :run       (:vs/dispatch (meta (auto-explain (doseq [x [1 2 3]] (prn x)))))))
  (is (= '(rt-reduce :reduce [1 2 3] (comp (map inc)) + 0)
         (auto-explain (reduce + 0 (map inc [1 2 3])))) "the canonical form itself, XF the composed descriptor list")
  (is (= '(rt-reduce :transduce [1 2 3] (map inc) + 0)
         (auto-explain (transduce (map inc) + 0 [1 2 3])))))

;; ── CF: every spelling answers its unfused Clojure form ───────────────────────────────────────────────
(defn cf-nested [v] (reduce + 0 (map inc (filter even? v))))
(defn cf-transduce [v] (transduce (comp (map inc) (filter even?)) + 0 v))
(defn cf-into [v] (into [] (map inc) v))
(defn cf-mapv [v] (mapv inc v))
(defn cf-filterv [v] (filterv odd? v))
(defn cf-run [v] (let [a (atom [])] (run! (fn [x] (swap! a conj x)) (map inc v)) @a))
(defn cf-doseq [v] (let [a (atom [])] (doseq [x (map inc v)] (swap! a conj x)) @a))
(defn cf-doseq-plain [v] (let [a (atom [])] (doseq [x v] (swap! a conj x)) @a))

(deftest cf-spellings
;; Clojure 1.12: (reduce + 0 (map inc (filter even? [1 2 3 4]))) is 8 (even 2 4, inc 3 5) and the transduce, inc first, 6
;; (inc 2 3 4 5, even 2 4); this file first read 12 for both (lane D3, 2026-11-23: the same answers on CP17 and the probe pair)
  (is (= 8 (cf-nested [1 2 3 4])) "even 2 4, inc 3 5")
  (is (= 6 (cf-transduce [1 2 3 4])) "inc 2 3 4 5, even 2 4")
  (is (= [2 3 4] (cf-into [1 2 3])))
  (is (= [2 3 4] (cf-mapv [1 2 3])))
  (is (= [1 3] (cf-filterv [1 2 3 4])))
  (is (= [2 3 4] (cf-run [1 2 3])))
  (is (= [2 3 4] (cf-doseq [1 2 3])))
  (is (= [1 2 3] (cf-doseq-plain [1 2 3])))
  (is (nil? (run! (fn [x] x) [1 2 3])) "run! answers nil (:run's INIT)")
  (is (nil? (doseq [x [1 2 3]] x)) "doseq answers nil"))

;; ── §2.1 completion fixtures, with Clojure's answers ──────────────────────────────────────────────────
(deftest completion-fixtures
  (is (= [[1 2] [3]] (transduce (partition-all 2) conj [1 2 3])))
  (is (= 5 (transduce (halt-when odd?) conj [2 4 5 6])) "halt-when is a kind-19 fn stage: not lowered, the runtime answers")
  (is (= [[1 2] [3]] (into [] (partition-all 2) [1 2 3])))
  (is (= [[1 2] [3]] (reduce (fn [a x] (conj a x)) [] (partition-all 2 [1 2 3])))
      "a user fn with no 1-arity does not throw under :reduce; the flush feeds its 2-arity")
  (is (= 0 (reduce + [])))
  (is (= 7 (reduce (fn [a b] (throw (ex-info "called" {}))) [7])) "one item, f never called")
  (is (= 5 (reduce + (filter odd? [2 4 5]))) "+ not called: one item reaches the terminal")
  (is (= {:m 1} (meta (into (with-meta [] {:m 1}) (map inc) [1]))) ":into keeps the target's meta")
  (is (= '(3 2 1) (into '(1) (map inc) [1 2])) "a non-editable target takes conj")
  (is (= #{2 3} (into (sorted-set) (map inc) [2 1]))))

;; completions counted: exactly once on (XF RF) for :transduce / :into, never on RF for :reduce
(defn cc-transduce [v]
  (let [c (atom 0)
        rf (fn ([a] (swap! c inc) a) ([a x] (+ a x)))]
    [(transduce (map inc) rf 0 v) @c]))
(defn cc-transduce-reduced [v]
  (let [c (atom 0)
        rf (fn ([a] (swap! c inc) (- a)) ([a x] (if (> a 5) (reduced a) (+ a x))))]
    [(transduce (map inc) rf 0 v) @c]))
(defn cc-into [v]
  (let [c (atom 0)]
    [(into [] (comp (map inc) (partition-all 2)) v) c]))   ;; the partition flush is the counted completion path

(deftest completions-counted
  (is (= [9 1] (cc-transduce [1 2 3])) "the completion runs exactly once")
  (is (= [0 1] (cc-transduce [])) "and on an empty source")
  (is (= [-9 1] (cc-transduce-reduced [1 2 3 4 5])) "and after an early reduced stop")
  (is (= [[2 3] [4]] (first (cc-into [1 2 3]))) "the stage completion flushes into conj"))

;; the no-init terminal (acc-unset, counted after the stages run)
(deftest no-init-terminal
  (is (= 0 (reduce + [])) "no item reaches the terminal: (f)")
  (is (= 9 (reduce + (map inc [1 2 3]))))
  ;; Clojure 1.12: partition-all yields seqs, so (conj '(1 2) '(3)) is ((3) 1 2) — this file first read [[1 2] [3]]
  (is (= '((3) 1 2) (reduce conj (partition-all 2 [1 2 3])))
      "the flush feeds the same terminal: first chunk is the accumulator, the flushed chunk is (f acc x) — conj here")
  (is (= 5 (reduce + (filter odd? [2 4 5])))))

;; ── held sequence: walked, never re-run (§2.4) ────────────────────────────────────────────────────────
(defn hs-counted []
  (let [calls (atom 0)
        s (sequence (map (fn [x] (swap! calls inc) (inc x))) [1 2 3])
        a (reduce + 0 s)
        after-first @calls
        b (reduce + 0 s)]
    [a b after-first @calls (realized? s) (identical? (first s) (first s))]))

(deftest held-sequence-not-re-run
  (is (= [9 9 3 3 true true] (hs-counted))
      "the stage fn ran once per element on the first walk; the second walk reads the cache"))

;; a sequence / eduction in SRC position is a fused temporary: decomposed, never built
(defn ft-sequence [v] (reduce + 0 (sequence (map inc) v)))
(defn ft-eduction [v] (reduce + 0 (eduction (map inc) v)))
(defn ft-nested-view [v] (reduce + 0 (map inc (sequence (filter odd?) v))))

(deftest fused-temporary-views
  (is (= 9 (ft-sequence [1 2 3])))
  (is (= 9 (ft-eduction [1 2 3])))
  (is (= 6 (ft-nested-view [1 2 3 4]))) "odd 1 3, inc 2 4")

;; ── ARM: one source per arm ───────────────────────────────────────────────────────────────────────────
;; (a) byte window: a LineRange seed; a partition of a line view is arm (a) over the view
(defn arm-a-lines [s] (reduce conj [] (map identity (vs.core/line-range-of s))))
(defn arm-a-partition [s] (reduce conj [] (partition-all 2 (vs.core/line-range-of s))))
;; (b) indexed: a vector; the F-C1a carrier spelling (partition-all over a vector) is arm (b)
;;     over the parent's range — its items are the parent's own
(defn arm-b-vector [v] (reduce + 0 (map inc v)))
(defn arm-b-carrier [v] (reduce conj [] (partition-all 2 v)))
(defn arm-b-carrier-identical [v]
  (let [ps (arm-b-carrier v)] (identical? (first (first ps)) (nth v 0))))
;; (c) range by arithmetic
(defn arm-c-range [n] (reduce + 0 (map inc (range n))))
(defn arm-c-plain [n] (reduce + 0 (range n)))
(defn arm-c-stepped [] (reduce + 0 (filter odd? (range 2 12 3))))
(defn arm-c-held []
  (let [r (range 1000)]
    [(reduce + 0 (map inc r)) (realized? r) (reduce + 0 (map inc r)) (realized? r)]))
(defn arm-c-negstep [] (reduce + 0 (range 10 0 -3)))
(defn arm-c-overshoot [] (reduce + 0 (range 0 10 4)))
(defn arm-c-single [] (reduce + 0 (range 5 6)))
(defn arm-c-big [] (let [r (range 1100000)] [(reduce + 0 r) (realized? r)]))
(defn arm-c-wide [] (let [r (range 0 100000000000 3000000000)] [(reduce + 0 r) (realized? r)]))
(defn arm-c-double [] (reduce + 0 (range 0 1 0.25)))
(defn arm-c-stages []
  (let [calls (atom 0)
        f (fn [x] (swap! calls inc) x)]
    [(reduce + 0 (map f (range 100))) @calls]))
(defn arm-c-red-fn [a x] (if (< 10 a) (reduced a) (+ a x)))
(defn arm-c-reduced [] (let [r (range 100)] [(reduce arm-c-red-fn 0 (map inc r)) (realized? r)]))
;; (d) the cursor walk: a list, a set, a string (by characters)
(defn arm-d-list [v] (reduce + 0 (map inc v)))
(defn arm-d-string [s] (reduce conj [] (filter (fn [ch] (= ch \b)) s)))

(deftest arm-table
  (testing "(a) byte window"
    (is (= ["a" "b" "c"] (arm-a-lines "a\nb\nc")))
    (is (= [["a" "b"] ["c" "d"]] (arm-a-partition "a\nb\nc\nd")) "a partition of a line view is arm (a)"))
  (testing "(b) indexed"
    (is (= 9 (arm-b-vector [1 2 3])))
    (is (= [[1 2] [3 4]] (arm-b-carrier [1 2 3 4])) "the F-C1a carrier reaches (b)")
    (is (true? (arm-b-carrier-identical [1 2 3 4])) "the chunk's items are the parent's own"))
  (testing "(c) range"
    (is (= 15 (arm-c-range 5)))
    (is (= 10 (arm-c-plain 5)))
    (is (= 16 (arm-c-stepped))) "2 5 8 11, odd 5 11"
    (is (= [500500 false 500500 false] (arm-c-held)) "the arithmetic arm never realizes the carrier; a second fold over it answers the same")
    (is (= 22 (arm-c-negstep)) "10 7 4 1")
    (is (= 12 (arm-c-overshoot)) "0 4 8")
    (is (= 5 (arm-c-single)))
    (is (= [604999450000 false] (arm-c-big)) "past the chunking threshold the answer holds; realization stays partial on both arms (arm-c-held is the firing witness)")
    (is (= [1683000000000 true] (arm-c-wide)) "a step past i32 leaves no state slots: the cursor walk answers, and realizes")
    (is (= 1.5 (arm-c-double)) "a non-integer step is the materialized num-range seq: the cursor walk answers")
    (is (= [4950 100] (arm-c-stages)) "each element staged exactly once")
    (is (= [15 false] (arm-c-reduced)) "a reduced answer ends the walk early, and the carrier is never realized"))
  (testing "(d) cursor walk"
    (is (= 9 (arm-d-list '(1 2 3))))
    (is (= [\b] (arm-d-string "abc")))))

;; ── ST: the stage set (brief §2.5 + PLAN §8.2 CF-D2: 13/14 in, 17 out) ────────────────────────────────
(defn st-take [v] (transduce (take 2) conj [] v))
(defn st-drop [v] (transduce (drop 2) conj [] v))
(defn st-take-while [v] (transduce (take-while (fn [x] (< x 3))) conj [] v))
(defn st-drop-while [v] (transduce (drop-while (fn [x] (< x 3))) conj [] v))
(defn st-map-indexed [v] (transduce (map-indexed (fn [i x] (+ i x))) conj [] v))
(defn st-keep-indexed [v] (transduce (keep-indexed (fn [i x] (when (odd? i) (* 10 x)))) conj [] v))
(defn st-take-nth [v] (transduce (take-nth 2) conj [] v))
(defn st-interpose [v] (transduce (interpose 0) conj [] v))
(defn st-dedupe [v] (transduce (dedupe) conj [] v))
(defn st-partition-by [v] (transduce (partition-by odd?) conj [] v))
(defn st-mapcat [v] (transduce (mapcat (fn [x] [x (* 10 x)])) conj [] v))
(defn st-cat [v] (transduce cat conj [] v))
(defn st-chain [v] (reduce conj [] (take 3 (map inc v))))
(defn st-chain-pa [v] (reduce conj [] (partition-all 2 (map inc v))))

(deftest stage-set
  (is (= [1 2] (st-take [1 2 3 4])))
  (is (= [3 4] (st-drop [1 2 3 4])))
  (is (= [1 2] (st-take-while [1 2 3 1])))
  (is (= [3 1] (st-drop-while [1 2 3 1])))
  (is (= [1 3 5] (st-map-indexed [1 2 3])) "0+1 1+2 2+3")
  (is (= [20 40] (st-keep-indexed [1 2 3 4])) "odd indices 1 3")
  (is (= [1 3 5] (st-take-nth [1 2 3 4 5])))
  (is (= [1 0 2 0 3] (st-interpose [1 2 3])))
  (is (= [1 2 1] (st-dedupe [1 1 2 2 1])))
  (is (= [[1 3] [2 4]] (st-partition-by [1 3 2 4])))
  (is (= [1 10 2 20] (st-mapcat [1 2])))
  (is (= [1 2 3] (st-cat [[1 2] [3]])) "cat is kind 7 with the identity fn (brief §2.1)")
  (is (= [2 3 4] (st-chain [1 2 3 4 5])) "chain spellings carry the same stages")
  (is (= [[2 3] [4]] (st-chain-pa [1 2 3]))))

;; kind 17 distinct is OUT of the stage set (C-10 split-merge): the site is not
;; lowered; the runtime answers it, correctly, on arm (d)'s generic step run.
(deftest distinct-not-lowered
  (is (= [1 2 3] (transduce (distinct) conj [] [1 1 2 3 2])))
  (is (= [1 2] (into [] (distinct) [1 1 2]))))

;; a stateful stage's completion fires exactly once, incl. after a later stage's reduced
(defn stc-flush-after-reduced [v]
  (transduce (comp (partition-all 2) (take 1)) conj [] v))

(deftest stateful-completion
  (is (= [[1 2]] (stc-flush-after-reduced [1 2 3 4])) "take stops the run; the open chunk was already emitted")
  (is (= [[2 3] [4]] (transduce (comp (map inc) (partition-all 2)) conj [] [1 2 3]))))   ;; inc first: 2 3 4

;; ── the purity gate extends to :into and :run (PLAN §8.2 CF-D4) ───────────────────────────────────────
;; An impure step fn over a chunked source keeps Clojure's chunked order in
;; every gated CTX: the site is refused, never fused into interleaved order.
(defn gate-printing-run [s]
  (with-out-str (run! (fn [x] (print "p" x " ")) (map (fn [x] (print "g" x " ") x) s))))
(defn gate-printing-into [s]
  (with-out-str (into [] (map (fn [x] (print "g" x " ") x)) s)))
(defn gate-printing-doseq [s]
  (with-out-str (doseq [x (map (fn [y] (print "g" y " ") y) s)] (print "p" x " "))))

(deftest purity-gate-covers-into-and-run
  ;; (print "g" x " ") writes "g 1  " — print puts a space between its three args (Clojure 1.12)
  (is (= "g 1  g 2  g 3  p 1  p 2  p 3  " (gate-printing-run [1 2 3]))
      "a small vector is one chunk: the step fns run ahead of the proc — the unfused order")
  (is (= "g 1  g 2  g 3  " (gate-printing-into [1 2 3])) "the same refusal under :into")
  (is (= "g 1  g 2  g 3  p 1  p 2  p 3  " (gate-printing-doseq [1 2 3])) "and under doseq (:run)"))

;; a local named like a core step is the local: the site is left as written
(defn local-map-shadow [] (let [map (fn [f xs] [:mine])] (reduce conj [] (map inc [1 2]))))

(deftest shadowed-names-not-rewritten
  (is (= [:mine] (local-map-shadow))))
