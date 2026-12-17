;; vs-test-timeout: 600
;; gaps: TS-U6.9 TS-U6.10
(ns vsm-differential-test
  "U6 step 6 (docs/type-system/U6-vsm-model.md §2.6): the differential check, ansatz's method (clj_check.clj
   model-verdict) applied to VsM, all in VS and in one process. The VS side observes a compiled call: its value or the
   class it throws, its allocations per size class (vs.memstat/lap!, class-count 16) and THE TALLY's holds and drops
   (vs.memstat/tally). The model side runs the translated term with vs.vsm.run. Each call is :agree :throws :no-claim
   :model-bug :resource, then the cost verdict (:cost-bug when a measured class count exceeds the model's: the model's
   cost is an upper bound, one-directional as its values are). A row carries the compiled fn and its form, so no eval
   is needed. NEGATIVE: a deliberately wrong model (:mutant) must read model-bug > 0 — a check that cannot fail is no
   check — and a long overflow wraps on both sides (PLAN §3a: + is i64.add), :agree, never :throws. The wrap rows and
   the seed rows' wrap edges agree since unit N's L1 made an unmarked definition's long overflow wrap. Moved from
   test/xfail/type-system/u6/ on 2026-12-17, green on main f7957e9f391 (40 passed, 0 failed)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.vsm.check :as chk]
            [vs.vsm.observe :as obs]
            ;; the :def row's compiled side: a program holds only the namespaces it links (no eval here), so the
            ;; definition the row names is observed only when its namespace is required
            [eve.bin]))

;; seed rows: the compiled fn and its form side by side (§2.6); a :def row names a recorded definition in a namespace
;; without the marker (eve.bin/varint-len, vendor/eve/src/eve/bin.cljc:172)
(def rows
  [{:fn (fn [x y] (+ x y)) :form '(fn [x y] (+ x y)) :params '[[x :long] [y :long]] :runs 40 :max-no-claim 0.0}
   {:fn (fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
    :form '(fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
    :params '[[n :small-nat]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [x] (let [v [x x]] (count v))) :form '(fn [x] (let [v [x x]] (count v)))
    :params '[[x :long]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [m k] (get (assoc m k 1) k)) :form '(fn [m k] (get (assoc m k 1) k))
    :params '[[m :small-map] [k :keyword]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [n] (let [a (atom 0)] (dotimes [i n] (swap! a + i)) @a))
    :form '(fn [n] (let [a (atom 0)] (dotimes [i n] (swap! a + i)) @a))
    :params '[[n :small-nat]] :runs 20 :max-no-claim 0.0}
   {:fn (fn [x y] (/ x y)) :form '(fn [x y] (/ x y)) :params '[[x :long] [y :nonzero-long]] :runs 20
    :max-no-claim 0.0}
   {:def "eve.bin/varint-len" :params '[[n :nat]] :runs 20 :max-no-claim 0.0}])

;; ── the observer (TS-U6.10)
(deftest the-observer-reports-value-and-allocations
  (let [r (obs/observe (fn [x] [x x]) [100000])]
    (is (= {:ok [100000 100000]} (:result r)))
    (is (= 16 (count (:allocs r))) "one count per vs.memstat class")
    (is (pos? (reduce + (:allocs r))) "the vector is built")
    (is (= 2 (count (:c15 r))) "class 15's grown and shrunk bytes")
    (is (every? #(contains? (:tally r) %) [:holds :drops :freed]))))

(deftest the-observer-reports-a-throw-by-class
  ;; quot is i64.div_s; its divide-by-zero trap surfaces as ArithmeticException (PLAN §3a)
  (let [r (obs/observe (fn [x] (quot x 0)) [7])]
    (is (string? (get-in r [:result :thrown])))
    (is (nil? (get-in r [:result :ok])))))

(deftest the-scope-allowance-is-measured
  ;; what one materialized scope allocates, measured, never assumed (U6 §5): a 16-vector of counts
  (let [a (chk/scope-allowance)]
    (println "VSM-SCOPE-ALLOWANCE:" (str/join " " a))
    (is (= 16 (count a)))
    (is (every? #(and (integer? %) (<= 0 %)) a))))

;; ── the check (TS-U6.9)
(deftest the-check-agrees-on-the-seed-rows
  (let [c (chk/check-rows rows)]
    (println (chk/verdict-line c))
    (is (= (count rows) (:rows c)))
    (is (pos? (:agree c)))
    (is (= 0 (:model-bug c)) (pr-str (:model-bugs c)))
    (is (= 0 (:cost-bug c)) (pr-str (:cost-bugs c)))
    (is (empty? (:over-no-claim c)) (str "every row within its :max-no-claim; the no-claims by reason: "
                                         (pr-str (:no-claims c))))))

(deftest a-mutant-model-is-caught
  (let [c (chk/check-rows (mapv #(assoc % :mutant :add-off-by-one) (take 1 rows)))]
    (is (pos? (:model-bug c)))))

(deftest overflow-wraps-on-both-sides
  ;; green since unit N's L1. quot of -2^63 by -1 answers -2^63 on both sides: the JVM's answer and the wrapping (- a)'s,
  ;; decided (UN-one-number-system.md §2.1, the "quot at the edge" row; U6 §7 Q11)
  (let [row {:fn (fn [x] (+ x 1)) :form '(fn [x] (+ x 1)) :params '[[x :long]] :runs 1
             :inputs [[9223372036854775807]] :max-no-claim 0.0}
        c (chk/check-rows [row])]
    (is (= 1 (:agree c)) "both sides answer -9223372036854775808")
    (is (= 0 (:throws c)) "nothing throws: checked arithmetic is asked for by name")
    (is (= 0 (:model-bug c))))
  (let [row {:fn (fn [x y] (quot x y)) :form '(fn [x y] (quot x y)) :params '[[x :long] [y :long]] :runs 1
             :inputs [[-9223372036854775808 -1]] :max-no-claim 0.0}
        c (chk/check-rows [row])]
    (is (= 1 (:agree c)) "both sides answer -9223372036854775808")
    (is (= 0 (:model-bug c)))))

(deftest the-verdict-line-is-printed
  (let [l (chk/verdict-line {:rows 3 :agree 50 :throws 2 :no-claim 0 :model-bug 0 :cost-bug 0 :resource 0})]
    (is (str/starts-with? l "VSM-DIFF: rows 3 agree 50 throws 2 no-claim 0 model-bug 0 cost-bug 0 resource 0"))))

;; ── the corpus's rows (U6 §2.6, `vs prove --diff-corpus`): a recorded definition's row from unit 1's type of it
(deftest a-corpus-row-is-read-from-the-type
  (is (= [:long :string] (chk/param-kinds '[:fn [[:long :string] :long]])))
  (is (= [] (chk/param-kinds '[:fn [[] :long]])) "a fn of no parameters is a row of one run")
  (is (= [:long] (chk/param-kinds '[:all [t0] [[:Arith :add t0 :long :long]] [:fn [[t0] :long]]]))
      "a type variable under an arithmetic constraint is a long")
  (is (= [:small-map] (chk/param-kinds '[:all [t0 t1] [[:Get [:or :nil t0] :k t1]] [:fn [[t0] t1]]])))
  (is (= [:small-vec] (chk/param-kinds '[:all [t0] [[:Counted [:or :nil t0]]] [:fn [[[:or :nil t0]] :long]]])))
  (is (= [:any] (chk/param-kinds '[:all [t0] [] [:fn [[[:or :nil t0]] :boolean]]])) "an unconstrained variable is :any")
  (is (= [:any] (chk/param-kinds '[:fn [[[:any :call-any]] :nil]])))
  (is (nil? (chk/param-kinds '[:fn [[& t0] :nil]])) "a rest parameter is no row")
  (is (nil? (chk/param-kinds '[:fn [[[:fn [[] :nil]]] :nil]])) "a fn parameter is no row")
  (is (nil? (chk/param-kinds '[:fn [[:long] :long] [[:long :long] :long]])) "two arities are no row")
  (is (nil? (chk/param-kinds '[:atom :nil])) "a value is no row")
  (is (= {:def "a.b/c" :params '[[p0 :long]] :runs 20 :max-no-claim 1.0 :fuel 500 :marked true}
         (chk/def-row "a.b/c" '[:fn [[:long] :long]] true)))
  (is (= {:def "a.b/c" :params [] :runs 1 :max-no-claim 1.0 :fuel 500} (chk/def-row "a.b/c" '[:fn [[] :long]] false))))

(deftest a-marked-rows-number-disagreement-waits-on-unit-n
  (is (true? (chk/unit-n? {:marked true} {:args [9007199254740993] :vs {:ok "x"} :model {:value "y"}})))
  (is (true? (chk/unit-n? {:marked true} {:args [1] :vs {:ok 0.5} :model {:value 1}})))
  (is (true? (chk/unit-n? {:marked true} {:args [1 0] :vs {:thrown "ArithmeticException"} :model {:value 0}})))
  (is (false? (chk/unit-n? {:marked true} {:args ["a"] :vs {:ok "a"} :model {:value "b"}}))
      "a marked row's disagreement about strings is the model's or the translator's")
  (is (false? (chk/unit-n? {} {:args [9007199254740993] :vs {:ok 1} :model {:value 2}}))
      "an unmarked row answers PLAN §3a's numbers already")
  (is (= "VSM-DIFF-UNIT-N: model-bug 1 of 2 cost-bug 0 of 0"
         (chk/unit-n-line {:model-bug 2 :cost-bug 0 :model-bugs [{:unit-n true} {:unit-n false}] :cost-bugs []}))))

;; a compiled program does not intern a definition the core carries as a var (resolve answers nil for it), so a :def
;; row's program calls the definition directly, from a lambda
(deftest a-def-rows-program-calls-the-definition
  (let [rows [{:def "a.b/c" :params '[[p0 :long] [p1 :any]] :runs 20 :max-no-claim 1.0}
              {:def "vs.core/d" :params [] :runs 1 :max-no-claim 1.0}]
        src (chk/corpus-driver-source rows)]
    (is (str/includes? src "(fn [p0 p1] (a.b/c p0 p1))"))
    (is (str/includes? src "(fn [] (vs.core/d))"))
    (is (str/includes? src "\n            [a.b]"))
    (is (not (str/includes? src "[vs.core]")) "vs.core is always linked")
    (is (str/includes? src "(def rows-0\n"))
    (is (str/includes? (chk/driver-source rows) "(fn [p0 p1] (a.b/c p0 p1))") "vs prove --diff calls it the same way"))
  (is (= "refused :unmodelled-fn vs.form-runtime/formCount"
         (chk/refusal-detail {:reason :unmodelled-fn :form '(vs.form-runtime/formCount x)})))
  (is (= "refused :unmodelled-fn a/b" (chk/refusal-detail {:reason :unmodelled-fn :form 'a/b})))
  (is (= "refused :interop" (chk/refusal-detail {:reason :interop :form '(.length s)})))
  (is (= {:rows 1 :calls 2 :agree 1 :throws 0 :no-claim 1 :model-bug 0 :resource 0 :cost-bug 0
          :model-bugs [] :cost-bugs [] :no-claims {"refused x" 1}}
         (chk/part-summary {:rows 1 :calls 2 :agree 1 :throws 0 :no-claim 1 :model-bug 0 :resource 0 :cost-bug 0
                            :model-bugs [] :cost-bugs [] :no-claims {"refused x" 1} :tally {} :over-no-claim []}))))
