;; vs-test-timeout: 120
;; gaps: TS-U1.9
(ns u1-any-reasons-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.1 Why, §2.7 calls; step 4): inference never
   refuses a program (PLAN §4.1). Where it cannot type a value it says Any and records why, from a closed list of
   reasons. The reasons are the work list later units shrink. This file pins:
   - eval;
   - apply over an unknown argument list, while apply over a literal vector stays typed;
   - with-redefs (it expands to with-redefs-fn, macros.vs:1332-1341);
   - a declared callee with no definition;
   - a class with no instance (+ of a string);
   - an open protocol, a multimethod, a dynamic var and a macro.
   The [:lang-model ...] reason (a marked (language) namespace's number operation, spec §2.9) is not pinned here, because
   no test may carry the marker. u1_corpus_census_test.vs admits it over the corpus, which is marked.
   Red today: vs.analyzer/ty-infer-src does not exist (grep -c '(defn ty-' src/vs/analyzer.vs is 0)."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]))

(def src
  (str "(ns t)\n"
       "(defn ev [] (eval '(+ 1 2)))\n"
       "(defn ap [f xs] (apply f xs))\n"
       "(defn ap2 [] (apply + [1 2]))\n"
       "(defn base [] 1)\n"
       "(defn wr [] (with-redefs [base (fn [] 2.5)] (base)))\n"
       "(declare later)\n"
       "(defn uc [] (later 1))\n"
       "(defn plus [a b] (+ a b))\n"
       "(defn mm [] (plus \"a\" 1))\n"
       "(defprotocol Shape (area [s]))\n"
       "(defn ar [s] (area s))\n"
       "(defmulti kind :k)\n"
       "(defn kd [] (kind {:k 1}))\n"
       "(def ^:dynamic *d* 1)\n"
       "(defn rd [] *d*)\n"
       "(defmacro twice [x] (list 'do x x))\n"))

(def types (delay (into {} (an/ty-infer-src src))))
(defn- ty [nm] (get @types (str "t/" nm)))

(deftest eval-is-any
  (is (= "[:fn [[] [:any :eval]]]" (ty "ev"))))

(deftest apply-over-an-unknown-list-is-any
  (is (= "[:all [t0 t1] [] [:fn [[t0 t1] [:any :apply-unknown]]]]" (ty "ap"))))

;; NEGATIVE: apply over a literal vector is an ordinary call, and stays typed
(deftest apply-over-a-literal-tuple-is-typed
  (is (= "[:fn [[] :long]]" (ty "ap2"))))

(deftest with-redefs-is-any
  (is (= "[:fn [[] :long]]" (ty "base")))                             ;; the var's own summary is unchanged
  (is (= "[:fn [[] [:any [:with-redefs \"t/base\"]]]]" (ty "wr"))))   ;; but a call under the redef is not its summary

(deftest a-callee-with-no-summary-is-any
  (is (= "[:fn [[] [:any [:no-summary \"t/later\"]]]]" (ty "uc"))))

(deftest a-class-with-no-instance-is-any-not-an-error
  (is (= "[:fn [[] [:any [:no-instance :Num \":string\"]]]]" (ty "mm"))))

(deftest an-open-protocol-is-any
  (is (= "[:all [t0] [] [:fn [[t0] [:any [:open-protocol \"t/Shape\"]]]]]" (ty "ar"))))

(deftest a-multimethod-is-any
  (is (= "[:fn [[] [:any :multimethod]]]" (ty "kd"))))

(deftest a-dynamic-var-is-any
  (is (= "[:fn [[] [:any [:dynamic \"t/*d*\"]]]]" (ty "rd"))))

(deftest a-macro-is-any
  (is (= "[:any :macro]" (ty "twice"))))

;; inference never refuses: every definition of the fixture has a summary, and every summary is canonical
(deftest every-definition-is-summarized
  (doseq [nm ["ev" "ap" "ap2" "base" "wr" "uc" "plus" "mm" "ar" "kd" "rd" "twice"]]
    (is (some? (ty nm)) nm)
    (is (= (ty nm) (an/ty-canon (ty nm))) nm))
  (is (not-any? (fn [[_ s]] (re-find #"\[:Call " s)) @types)))
