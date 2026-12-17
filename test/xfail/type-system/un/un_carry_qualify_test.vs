;; vs-test-timeout: 300
(ns un-carry-qualify-test
  "Unit N meets unit 7's carry (docs/type-system/UN-one-number-system.md, the L2 merge with main 7a1a33a5e97): a
   program compiles its own copy of a carried namespace's multi-arity defns (vs.main.compose multi-arity-carry), and the
   copy names the namespace's other members. Unit 7 named them with a `(declare …)`, which in a namespace carrying the
   language marker made no var. Unit N made `declare` Clojure's everywhere and deleted the marker, so the copy spells
   them `<ns>/<name>` (qualify-siblings), as the corpus spells a name the link serves, and the carry takes no declare.
   Red until L2 lands: the helpers are L2's."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.main.compose :as c]))

(deftest a-sibling-is-spelled-qualified-where-it-is-read
  (is (= "(defn h ([x] (a.b/f x)) ([x y] (a.b/g (a.b/f x) y)))"
         (c/qualify-siblings "a.b" #{"f" "g"} "(defn h ([x] (f x)) ([x y] (g (f x) y)))"))))

(deftest every-other-spelling-is-kept
  (testing "a string, a quote, a syntax quote, a var quote, a character literal, a longer word, another namespace's"
    (is (= "(h \"f g\" 'f `g \\f (ff 1) (f? 2) (x/f 3) #'g (a.b/g))"
           (c/qualify-siblings "a.b" #{"f" "g"} "(h \"f g\" 'f `g \\f (ff 1) (f? 2) (x/f 3) #'g (g))"))))
  (testing "an escaped quote inside a string does not end it"
    (is (= "(h \"a \\\" f\" (a.b/f))" (c/qualify-siblings "a.b" #{"f"} "(h \"a \\\" f\" (f))")))))

(deftest the-copy-names-its-siblings-qualified-and-declares-nothing
  (let [src "(ns p.q)\n(declare z)\n(defn one [x] x)\n(defn two ([x] (one x)) ([x y] (two (one x) y)))\n"
        copy (c/multi-arity-carry "p.q" src)]
    (is (= "(defn two ([x] (p.q/one x)) ([x y] (two (p.q/one x) y)))" (str/trim copy))
        "the member's own name stays bare: the copy defines it in the carried namespace")
    (is (not (str/includes? copy "declare"))))
  (is (= "" (c/multi-arity-carry "p.q" "(ns p.q)\n(defn one [x] x)\n")) "no multi-arity defn, no copy"))

(deftest the-value-defs-carry-no-declare
  (let [defs (c/top-level-defs "(ns p.q)\n(declare z)\n(def a 1)\n(defn b [] 2)\n(def ^:private c 3)\n")]
    (is (str/includes? defs "(def a 1)"))
    (is (str/includes? defs "(def ^:private c 3)"))
    (is (not (str/includes? defs "declare")))
    (is (not (str/includes? defs "defn")))))
