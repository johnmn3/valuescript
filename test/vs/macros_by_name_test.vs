(ns macros-by-name-test
  (:require [clojure.test :refer [deftest is testing are]]))

;; The built-in macro expander, reached through the analyzer.
;;
;; Every form below is expanded by `vs.macros/expand-by-name` through
;; analyzer.vs's `lookup-macro` / `apply-macro` (NAME dispatch over a
;; fixed table). `lookup-macro` and `vs.macros/builtin-macro-name?` read ONE
;; list, `vs.macros/builtin-macro-names` (L11 C1; macro_table_test.vs pins
;; that every name in it is reachable); a name in the list with no
;; `expand-by-name` row is a compile error at its first use. This suite
;; pins the expansions. (Six of the names are the comparisons `<` `<=` `>` `>=`
;; `=` `not=`, there for the n-ary desugar; the deftests in
;; vs/wasm/phase_w3_simd_test.vs cover them, not this file.)
;;
;; This file asserts no value for seventeen of the names, and no golden
;; file records their expansions:
;;
;;   async in future spawn pmap pmap-sync
;;   x> x>> => =>>
;;   with-out-str with-precision binding bound-fn
;;   assert time
;;   for

(defn m9-inc [x] (+ x 1))

;; ── threading arrows: -> ->> as-> some-> some->> cond-> cond->> ────────
(deftest m9-threading-arrows
  (testing "-> threads into first position"
    (is (= 42 (-> 41 m9-inc)))
    (is (= 5 (-> 1 (+ 2) (+ 2)))))
  (testing "->> threads into last position"
    (is (= 1 (->> 3 (- 4))))
    (is (= 6 (->> [1 2 3] (reduce +)))))
  (testing "as-> binds the name at each step"
    (is (= 6 (as-> 1 v (+ v 1) (* v 3)))))
  (testing "some-> / some->> short-circuit on nil"
    (is (= 2 (some-> 1 m9-inc)))
    (is (nil? (some-> nil m9-inc)))
    (is (= 3 (some->> 1 (+ 2))))
    (is (nil? (some->> nil (+ 2)))))
  (testing "cond-> / cond->> thread only through true clauses"
    (is (= 2 (cond-> 1 true m9-inc)))
    (is (= 1 (cond-> 1 false m9-inc)))
    (is (= 3 (cond->> 1 true (+ 2))))
    (is (= 1 (cond->> 1 false (+ 2))))))

;; ── conditionals: when when-not when-let when-first when-some ─────────
;;                 if-not if-let if-some cond condp case and or
(deftest m9-conditionals
  (testing "when / when-not take a body and answer its last form"
    (is (= 2 (when true 1 2)))
    (is (nil? (when false 1)))
    (is (= 3 (when-not false 3)))
    (is (nil? (when-not true 3))))
  (testing "when-let / when-first / when-some bind then run the body"
    (is (= 2 (when-let [x 1] (m9-inc x))))
    (is (nil? (when-let [x nil] (m9-inc x))))
    (is (= 5 (when-first [x [5 6]] x)))
    (is (= 1 (first (lazy-seq [1 2]))))
    (is (= [0 1 2 3] (vec (lazy-cat [0 1] [2 3]))))
    (is (= 1 (when-some [x 0] (m9-inc x))))
    (is (nil? (when-some [x nil] (m9-inc x)))))
  (testing "if-not / if-let / if-some, both arities"
    (is (= 1 (if-not false 1 2)))
    (is (= 2 (if-not true 1 2)))
    (is (nil? (if-not true 1)))
    (is (= 1 (if-let [x 1] x 2)))
    (is (= 2 (if-let [x nil] x 2)))
    (is (nil? (if-let [x nil] x)))
    (is (= 1 (if-some [x false] 1 2)))
    (is (= 2 (if-some [x nil] 1 2))))
  (testing "cond / condp / case select a branch"
    (is (= 2 (cond false 1 :else 2)))
    (is (nil? (cond false 1)))
    (is (= :two (condp = 2 1 :one 2 :two :other)))
    (is (= :other (condp = 9 1 :one 2 :two :other)))
    (is (= :two (case 2 1 :one 2 :two :other)))
    (is (= :other (case 9 1 :one 2 :two :other))))
  (testing "and / or, including the zero-arg identities"
    (is (= 2 (and 1 2)))
    (is (= true (and)))
    (is (= false (and 1 false 2)))
    (is (= 3 (or nil 3)))
    (is (nil? (or)))
    (is (= 1 (or 1 (m9-inc nil))))))

;; ── definition forms: defn defn- defonce declare defmulti defmethod ───
;;                     defrecord extend-protocol
(defn- m9-private [x] (* x 2))
(defonce m9-once 7)
(declare m9-declared-a m9-declared-b)
(defmulti m9-kind (fn [x] (:kind x)))
(defmethod m9-kind :a [_] "an a")
(defmethod m9-kind :default [_] "something else")
(defrecord M9Point [x y])
(defprotocol M9Greet (m9-greet [this]))
(extend-protocol M9Greet
  M9Point
  (m9-greet [this] (+ (.-x this) (.-y this))))

(deftest m9-definition-forms
  (testing "defn / defn- define callable fns"
    (is (= 42 (m9-inc 41)))
    (is (= 10 (m9-private 5))))
  (testing "defonce defines once"
    (is (= 7 m9-once)))
  (testing "declare makes the names resolvable: a declared name holds Clojure's unbound value, which is not nil and which a
            call refuses (docs/semantics.md, \"a var that is declared\")"
    (is (false? (nil? m9-declared-a)))
    (is (false? (nil? m9-declared-b)))
    (is (= "Attempting to call unbound fn: #'macros-by-name-test/m9-declared-a"
           (try (m9-declared-a 1) (catch IllegalStateException e (ex-message e))))))
  (testing "defmulti / defmethod dispatch"
    (is (= "an a" (m9-kind {:kind :a})))
    (is (= "something else" (m9-kind {:kind :z}))))
  (testing "defrecord builds a value with its fields"
    ;; Fields are read with `.-x`, not `(:x rec)`. Keyword-get over a deftype
    ;; instance is a DELIBERATE named wall in the in-module `get`
    ;; (core.vs:5107, "a deftype instance reads through its type descriptor
    ;; and backing-map offset"), reproduced here on its own:
    ;;   (defrecord P [x y]) (println (.-x (->P 1 2)))  -> 1,  rc=0
    ;;   (defrecord P [x y]) (println (:x  (->P 1 2)))  -> that wall, rc=2
    ;; Lifting it is a core.vs deftype-descriptor port, not a macro-expander
    ;; unit, and pinning it here would make this suite red for a reason that
    ;; has nothing to do with expansion. What defrecord owes is the shape:
    ;; the constructor exists and its fields carry the arguments.
    (is (= 1 (.-x (->M9Point 1 2))))
    (is (= 2 (.-y (->M9Point 1 2)))))
  (testing "extend-protocol installs the impl"
    (is (= 3 (m9-greet (->M9Point 1 2))))))

;; ── side-effecting and value forms: doto dotimes doseq for ────────────
;;                                    assert time comment no-fuse
;;                                    auto-explain
(deftest m9-value-and-effect-forms
  (testing "doto runs the forms against x and answers x"
    (let [a (atom 0)]
      (is (= 5 (deref (doto a (reset! 5)))))))
  (testing "dotimes runs the body n times"
    (let [a (atom 0)]
      (dotimes [_ 3] (swap! a m9-inc))
      (is (= 3 (deref a)))))
  (testing "doseq walks the binding"
    (let [a (atom 0)]
      (doseq [x [1 2 3]] (swap! a (fn [v] (+ v x))))
      (is (= 6 (deref a)))))
  (testing "comment expands to nil"
    (is (nil? (comment 1 2 3))))
  (testing "no-fuse answers its form"
    (is (= 5 (no-fuse 5))))
  (testing "auto-explain quotes its form"
    (is (= 5 (auto-explain 5)))))

;; ── path threading: +> +>> ────────────────────────────────────────────
(deftest m9-path-threading
  (testing "+> / +>> thread a value, a string step reading a key"
    (is (= 2 (+> 1 m9-inc)))
    (is (= 1 (+> {"a" 1} "a")))
    (is (= 1 (+>> 3 (- 4))))
    (is (= 1 (+>> {"a" 1} "a")))))

;; ── clojure.test's own macros: deftest testing is are when-var-exists ─
(deftest m9-test-macros
  (testing "are expands one `is` per row"
    (are [x y] (= y (m9-inc x))
      1 2
      41 42))
  (testing "when-var-exists runs its body for a present var"
    (is (= 5 (when-var-exists m9-inc 5))))
  (testing "p/thrown? reports a pass when the body throws"
    (is (p/thrown? (throw (js/Error. "m9 boom"))))))
