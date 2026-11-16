;; fold_fusion_test.vs — c-speed Unit 1, F1: THE FUSED FOLD (vs/bench/runs-2026-11-05/cspeed/PLAN.md §2.C F1, §3 Unit 1 tests).
;; analyzer.vs THE FUSED FOLD rewrites (reduce F INIT CHAIN) — CHAIN nested map / filter / remove / keep over one collection —
;; and (transduce XF F INIT X) into one loop of three arms (macros.vs auto-walk-fold): ARM 1 a LineRange (the generated
;; top-level defn <name>__line-fold<k>), ARM 2 a vector (count hoisted, nth by index), ARM 3 the seq walk. Every answer and
;; every printed line here is Clojure's, rewritten or not: the rewrite may change speed, never a result or an order.
;; THE SITES SIT IN TOP-LEVEL DEFNS, not inside `is`: the walk does not enter is / are / assert, so a site written in an
;; assertion would be left as written and test nothing.
;; MEASURED (2026-11-06, on the pair before Unit 1, i.e. Clojure's semantics with no fusion): the chunked order of a printing
;; step over a vector ("g 1 g 2 g 3 F 1 F 2 F 3"), the unchunked order over a list, transduce's one-element-at-a-time order,
;; the seeds, `reduced`, keep's false, and the local `map` / `inc` answers below; this file up to the ARM 1 section ran 65 passed,
;; 0 failed there. The LineRange deftests need Unit 1's core
;; (vs.core/line-range-of), so they run only on a pair that carries it.
(ns fold-fusion-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; ── every chain shape, reduce ───────────────────────────────────────────────────────────────────────────────────────────
(defn sq [x] (* x x))                                     ;; a pure defn of the unit: its verdict lets the site fuse
(defn r-map [v] (reduce + 0 (map inc v)))
(defn r-filter [v] (reduce + 0 (filter odd? v)))
(defn r-remove [v] (reduce + 0 (remove odd? v)))
(defn r-keep [v] (reduce conj [] (keep #(when (pos? %) (* % 10)) v)))
(defn r-keep-false [v] (reduce conj [] (keep #(if (odd? %) false nil) v)))   ;; keep drops nil only: false is kept
(defn r-nested [v] (reduce + 0 (map inc (filter even? (map #(* 3 %) v)))))
(defn r-nested4 [v] (reduce conj [] (keep #(when (pos? %) (sq %)) (remove zero? (filter odd? (map dec v))))))
(defn r-defn-step [v] (reduce + 0 (map sq v)))
(defn r-kw-step [v] (reduce + 0 (map :a v)))
(defn r-builder-step [v] (reduce + 0 (map (comp inc sq) (filter (complement neg?) v))))
(defn r-partial-step [v] (reduce + 0 (map (partial * 2) v)))
(defn r-closure-step [v k] (reduce + 0 (map #(+ k %) v)))
(defn r-fn-step [v] (reduce + 0 (map (fn [x] (- x)) v)))
(defn r-transient [v] (persistent! (reduce (fn [m x] (assoc! m x (sq x))) (transient {}) (map inc v))))
(defn r-two-arity [v] (reduce + (map inc v)))                   ;; left alone: 2-arity reduce
(defn r-multi-coll [a b] (reduce + 0 (map + a b)))              ;; left alone: a multi-collection map

(deftest reduce-chain-shapes
  (is (= 9 (r-map [1 2 3])))
  (is (= 4 (r-filter [1 2 3])))
  (is (= 2 (r-remove [1 2 3])))
  (is (= [10 30] (r-keep [1 -2 3])))
  (is (= [false false] (r-keep-false [1 2 3])))
  (is (= 20 (r-nested [1 2 3 4])) "(* 3 x): 3 6 9 12, even 6 12, inc 7 13")
  (is (= [1 9 25] (r-nested4 [1 2 3 4 5 6])) "dec 0..5, odd 1 3 5, nonzero, pos, sq")
  (is (= 14 (r-defn-step [1 2 3])))
  (is (= 3 (r-kw-step [{:a 1} {:a 2} {:a 0 :b 9}])))
  (is (= 12 (r-builder-step [1 -5 3])) "not neg: 1 3; (comp inc sq): 2 10")
  (is (= 12 (r-partial-step [1 2 3])))
  (is (= 36 (r-closure-step [1 2 3] 10)))
  (is (= -6 (r-fn-step [1 2 3])))
  (is (= {2 4, 3 9} (r-transient [1 2])))
  (is (= 9 (r-two-arity [1 2 3])))
  (is (= 33 (r-multi-coll [1 2] [10 20]))))

;; ── transduce ────────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn t-map [v] (transduce (map inc) + 0 v))
(defn t-comp [v] (transduce (comp (map inc) (filter even?) (keep #(when (> % 2) (* % 100)))) conj [] v))
(defn t-remove [v] (transduce (remove odd?) + 0 v))
(defn t-completion [v] (transduce (map inc) (fn ([a] (* 10 a)) ([a x] (+ a x))) 0 v))   ;; F's 1-arity runs at the end

(deftest transduce-shapes
  (is (= 9 (t-map [1 2 3])))
  (is (= [400 600] (t-comp [1 2 3 4 5])) "inc 2..6, even 2 4 6, > 2: 4 6")
  (is (= 6 (t-remove [1 2 3 4])))
  (is (= 90 (t-completion [1 2 3])) "(2+3+4) x 10")
  (is (= 0 (t-completion [])) "an empty X still applies the completion: (* 10 0)"))

;; ── reduced ──────────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn r-reduced [s] (reduce (fn [a x] (if (> a 5) (reduced (* a 100)) (+ a x))) 0 (map inc s)))
(defn r-reduced-first [s] (reduce (fn [a x] (reduced [:first x])) :none (map inc s)))
(defn t-reduced [s] (transduce (map inc) (fn ([a] (- a)) ([a x] (if (> a 5) (reduced a) (+ a x)))) 0 s))

(deftest reduced-ends-the-loop
  (testing "a vector seed (arm 2) and a list seed (arm 3)"
    (is (= 900 (r-reduced [1 2 3 4 5])))
    (is (= 900 (r-reduced '(1 2 3 4 5))))
    (is (= 900 (r-reduced (range 1 6)))))
  (is (= [:first 2] (r-reduced-first [1 2 3])))
  (is (= :none (r-reduced-first [])))
  (testing "transduce: the completion still runs on the unwrapped value"
    (is (= -9 (t-reduced [1 2 3 4 5])))
    (is (= -9 (t-reduced '(1 2 3 4 5))))))

;; ── seeds ────────────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn s-sum-inc [s] (reduce + 0 (map inc s)))
(defn s-conj-id [s] (reduce conj [] (map identity s)))
(defn s-str [s] (reduce str "" (map identity s)))
(defn s-chars-b [s] (reduce conj [] (filter #(= % \b) s)))
(defn s-vals [m] (reduce + 0 (map val m)))
(defn s-never [s] (reduce (fn [a x] (throw (ex-info "F called on an empty seed" {:x x}))) :init (map inc s)))

(deftest every-seed
  (testing "nil and empty: INIT, F never called"
    (is (= 0 (s-sum-inc nil)))
    (is (= :init (s-never nil)))
    (is (= :init (s-never [])))
    (is (= :init (s-never '())))
    (is (= :init (s-never {}))))
  (testing "a map"
    (is (= [[:a 1]] (s-conj-id {:a 1})))
    (is (= 3 (s-vals {:a 1 :b 2}))))
  (testing "a set"
    (is (= 5 (s-sum-inc #{1 2}))))
  (testing "a string"
    (is (= "abc" (s-str "abc")))
    (is (= [\b] (s-chars-b "abc"))))
  (testing "a vector, a list, a range, a lazy seq"
    (is (= 9 (s-sum-inc [1 2 3])))
    (is (= 9 (s-sum-inc '(1 2 3))))
    (is (= 15 (s-sum-inc (range 5))))
    (is (= 6 (s-sum-inc (take 3 (iterate inc 0)))))
    (is (= 6 (s-sum-inc (map dec [1 2 3]))))))

;; ── evaluation order ─────────────────────────────────────────────────────────────────────────────────────────────────────
;; a printing g is impure: the purity gate leaves the reduce site as written, so Clojure's chunked order holds over a vector
(defn o-printing-g [s]
  (with-out-str (reduce (fn [a x] (print "F" x "") (+ a x)) 0 (map (fn [x] (print "g" x "") x) s))))
;; a pure g with a printing F: fused; F's prints are in element order either way
(defn o-printing-f [s]
  (with-out-str (reduce (fn [a x] (print "F" x "") (+ a x)) 0 (map inc s))))
;; transduce: one element at a time, then the completion
(defn o-transduce [s]
  (with-out-str (transduce (comp (map (fn [x] (print "g" x "") x)) (filter odd?))
                           (fn ([a] (print "C") a) ([a x] (print "F" x "") (+ a x))) 0 s)))
;; F, INIT, then (map g X): g's expression, then X — each once
(defn o-args-pure [] (with-out-str (reduce (do (print "F ") +) (do (print "I ") 0) (map inc (do (print "X ") [1 2])))))
(defn o-args-step [] (with-out-str (reduce (do (print "F ") +) (do (print "I ") 0) (map (do (print "g ") inc) (do (print "X ") [1 2])))))
(defn o-args-transduce [] (with-out-str (transduce (map (do (print "g ") inc)) (do (print "F ") +) (do (print "I ") 0) (do (print "X ") [1 2]))))

(deftest evaluation-order
  (is (= "g 1 g 2 g 3 F 1 F 2 F 3 " (o-printing-g [1 2 3])) "a vector is chunked: g runs ahead of F")
  (is (= "g 1 F 1 g 2 F 2 g 3 F 3 " (o-printing-g '(1 2 3))) "a list is not")
  (is (= "F 2 F 3 F 4 " (o-printing-f [1 2 3])))
  (is (= "F 2 F 3 F 4 " (o-printing-f '(1 2 3))))
  (is (= "g 1 F 1 g 2 g 3 F 3 C" (o-transduce [1 2 3])))
  (is (= "g 1 F 1 g 2 g 3 F 3 C" (o-transduce '(1 2 3))))
  (is (= "F I X " (o-args-pure)))
  (is (= "F I g X " (o-args-step)))
  (is (= "g F I X " (o-args-transduce))))

;; ── redefined steps: a dynamic or redefined name is never fused (PLAN §4) ───────────────────────────────────────────────
;; Each step is CALLED inside a fn literal (#(dstep %)) or is a ^:dynamic def's value: MEASURED (2026-11-06, the pair before Unit 1)
;; a defn passed bare as a value — (map dstep s) under binding, (map rstep s) under with-redefs — reads its root, not the binding,
;; on this runtime (Clojure reads the binding); that divergence is not F1's and is left out of this file.
(def ^:dynamic *step* inc)
(defn o-dynamic-var [s]
  (binding [*step* (fn [x] (print "d" x "") x)]
    (with-out-str (reduce (fn [a x] (print "F" x "") (+ a x)) 0 (map *step* s)))))
(defn ^:dynamic dstep [x] (inc x))
(defn o-dynamic-fn [s]
  (binding [dstep (fn [x] (print "d" x "") x)]
    (with-out-str (reduce (fn [a x] (print "F" x "") (+ a x)) 0 (map #(dstep %) s)))))
(defn rstep [x] (* 2 x))
(defn o-redefs [s]
  (with-redefs [rstep (fn [x] (print "r" x "") x)]
    (with-out-str (reduce (fn [a x] (print "F" x "") (+ a x)) 0 (map #(rstep %) s)))))

(deftest redefined-steps-keep-clojure-order
  (is (= "d 1 d 2 d 3 F 1 F 2 F 3 " (o-dynamic-var [1 2 3])))
  (is (= "d 1 d 2 d 3 F 1 F 2 F 3 " (o-dynamic-fn [1 2 3])))
  (is (= "r 1 r 2 r 3 F 1 F 2 F 3 " (o-redefs [1 2 3])))
  (is (= "F 2 F 4 F 6 " (with-out-str (reduce (fn [a x] (print "F" x "") (+ a x)) 0 (map #(rstep %) [1 2 3])))) "the root again"))

;; ── THE SYMBOL CHECK: a local of a core name is the local ────────────────────────────────────────────────────────────────
(defn l-let-map [] (let [map (fn [f xs] [:mine])] (reduce conj [] (map inc [1 2]))))
(defn l-param-map [map xs] (reduce conj [] (map inc xs)))
(defn l-letfn-map [] (letfn [(map [f xs] [:mine])] (reduce conj [] (map inc [1 2]))))
(defn l-destructured-filter [] (let [{:keys [filter]} {:filter (fn [p xs] [:mine])}] (reduce conj [] (filter odd? [1 2]))))
(defn l-let-reduce [] (let [reduce (fn [f i c] :mine)] (reduce + 0 (map inc [1]))))
(defn l-let-inc [] (let [inc 5] (reduce + inc (map dec [1 2 3]))))          ;; a bare name the emitter writes, captured
(defn l-let-plus [] (let [+ (fn [& xs] :mine)] (transduce (map identity) conj [] [1 2])))
(defmulti mm (fn [k & _] k))
(defmethod mm :x [_ map xs] (reduce conj [] (map inc xs)))                    ;; a defmethod param
(defmethod mm :y [_ f xs] (transduce (map f) conj [] xs))                     ;; a defmethod param as the step

(deftest a-local-named-like-core-is-not-rewritten
  (is (= [:mine] (l-let-map)))
  (is (= [:mine] (l-param-map (fn [f xs] [:mine]) [1 2])))
  (is (= [:mine] (l-letfn-map)))
  (is (= [:mine] (l-destructured-filter)))
  (is (= :mine (l-let-reduce)))
  (is (= 8 (l-let-inc)) "5 + 0 + 1 + 2")
  (is (= [1 2] (l-let-plus)) "the local + is not transduce's F")
  (is (= [:mine] (mm :x (fn [f xs] [:mine]) [1 2])))
  (is (= [11 12] (mm :y #(+ 10 %) [1 2]))))

;; ── ARM 1: a LineRange seed (needs Unit 1's core: vs.core/line-range-of) ─────────────────────────────────────────────────
(defn lr-lines [lr] (reduce conj [] (map identity lr)))
(defn lr-lens [lr] (reduce conj [] (map count lr)))
(defn lr-tagged [lr] (reduce conj [] (map #(str "<" % ">") lr)))
(defn lr-closure [lr k] (reduce conj [] (map #(str k %) lr)))
(defn lr-nonblank [lr] (reduce conj [] (remove str/blank? (filter string? lr))))
(defn lr-keep [lr] (reduce conj [] (keep #(when (str/starts-with? % "a") (str/upper-case %)) lr)))
(defn lr-until-stop [lr] (reduce (fn [a x] (if (= x "stop") (reduced a) (conj a x))) [] (map identity lr)))
(defn lr-transduce [lr] (transduce (comp (map count) (filter pos?)) + 0 lr))

(def lr-texts ["a\nb\nc" "a\r\nb\r\n" "x\r\r\n\n" "a\r" "\n\na" "ab\ncd\n\n" "a\n\n\nb\n\n" "é;1.0\nü;2.0\r\nz;3.0\n" "abc"
               "\n\n" "\r\n"])

(deftest arm-1-line-range-seed
  (doseq [s lr-texts]
    (let [lr (vs.core/line-range-of s)
          v (str/split-lines s)]
      (testing (pr-str s)
        (is (vs.core/line-range? lr) "the seed is a LineRange, so arm 1 runs")
        (is (= v (lr-lines lr)))
        (is (= (mapv count v) (lr-lens lr)))
        (is (= (mapv #(str "<" % ">") v) (lr-tagged lr)))
        (is (= (mapv #(str "k" %) v) (lr-closure lr "k")))
        (is (= (vec (remove str/blank? v)) (lr-nonblank lr)))
        (is (= (vec (keep #(when (str/starts-with? % "a") (str/upper-case %)) v)) (lr-keep lr)))
        (is (= (reduce + 0 (filter pos? (map count v))) (lr-transduce lr)))))))

(deftest arm-1-reduced-and-the-cr-rule
  (is (= ["a" "b"] (lr-until-stop (vs.core/line-range-of "a\nb\nstop\nc\n"))))
  (is (= ["a\r"] (lr-lines (vs.core/line-range-of "a\r"))) "a \\r with no \\n after it stays in the line")
  (is (= ["x\r"] (lr-lines (vs.core/line-range-of "x\r\r\n\n"))) "one \\r before the \\n is dropped, not two")
  (is (= ["" "" "a"] (lr-lines (vs.core/line-range-of "\n\na"))))
  (is (= [] (lr-lines (vs.core/line-range-of "\n\n"))) "only trailing empty lines: none")
  (is (= [""] (lr-lines (vs.core/line-range-of ""))) "\"\" is one empty line (line-range-of answers the vector: arm 2)"))

;; ── C2 (2026-11-09, STATUS-CLOJURE-RUNTIME entry 5 C): THE SYMBOL CHECK names every bare symbol the emitters write. The
;; two -f1-armc writes, * (the range end, (+ lo (* n st))) and > (the negative-step continuation test, (> i en)), were
;; missing from analyzer.vs f1-emit-names-culprit. MEASURED on bfbf1d2b221250a6: (l-let-star) 0 and (l-let-gt) 0;
;; Clojure 55 and 65; VS_F1=0 55 and 65.
(defn l-let-star [] (let [* (fn [& _] 0)] (reduce + 0 (map inc (range 10)))))         ;; arm C's range end
(defn l-let-gt [] (let [> (fn [& _] false)] (reduce + 0 (map inc (range 10 0 -1)))))   ;; arm C's negative-step test

(deftest a-local-star-or-gt-is-not-rewritten
  (is (= 55 (l-let-star)) "the local * is not arm C's multiplication")
  (is (= 65 (l-let-gt)) "the local > is not arm C's continuation test"))

;; ── C2 (2026-11-09, STATUS-CLOJURE-RUNTIME entry 5 C): a with-redefs'd name is refused when CALLED from a fn literal
;; (#(rstep2 %)) — f1-call-purity consults the --vs-redef/ mark, as f1-arg-purity did for a bare step — and the binders
;; of a with-redefs / with-redefs-fn are marked BEFORE the walk of their root form (f1-premark-redefs!), not only as
;; the form is analyzed. MEASURED on bfbf1d2b221250a6: both rows answered "r 1 F 1 r 2 F 2 r 3 F 3 " — the site fused
;; and the fused loop ran the redefined printing fn per element; Clojure's chunked order, and VS_F1=0's,
;; "r 1 r 2 r 3 F 1 F 2 F 3 ". o-redefs above was protected only by its binding vector's symbols reading as locals of
;; the walk (f1-form-locals' :else arm), not by the redef mark; a with-redefs-fn's map binder has no such accident.
(declare sum-rsteps)
(defn rstep2 [x] (* 2 x))
(defn o-redefs-earlier-form [s] (with-redefs [rstep2 (fn [x] (print "r" x "") x)] (with-out-str (sum-rsteps s))))
(defn sum-rsteps [s] (reduce (fn [a x] (print "F" x "") (+ a x)) 0 (map #(rstep2 %) s)))
(defn rstep3 [x] (* 3 x))
(defn o-redefs-fn-same-form [s]
  (with-redefs-fn {#'rstep3 (fn [x] (print "r" x "") x)}
    (fn [] (with-out-str (reduce (fn [a x] (print "F" x "") (+ a x)) 0 (map #(rstep3 %) s))))))

(deftest redefined-steps-called-from-a-fn-literal-keep-clojure-order
  (is (= "r 1 r 2 r 3 F 1 F 2 F 3 " (o-redefs-earlier-form [1 2 3]))
      "the with-redefs is an EARLIER root form; the step calls rstep2 from a fn literal")
  (is (= "r 1 r 2 r 3 F 1 F 2 F 3 " (o-redefs-fn-same-form [1 2 3]))
      "the with-redefs-fn is in the site's own root form, with a map binder (no locals accident)"))
