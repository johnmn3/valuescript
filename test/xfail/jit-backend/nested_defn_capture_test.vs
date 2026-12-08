;; gaps: JIT-03 · constraints: L12/C1
(ns vs.jit-backend-nested-defn-capture-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 C1 (JIT-03) — a defn compiles AND answers in any position a defn may appear, including a fn def that captures
;; a local of its enclosing let / fn (it cannot be hoisted out of its frame, so its var holds a closure).
;;
;; Clojure: every call of a var-named fn goes through the var. JVM Clojure 1.12.0 (measured 2026-10-14, this file's
;; forms in a .clj, `java -cp clojure-1.12.0.jar:… clojure.main`): [8 14 [7 9] 4 10 10 [8 9]] for the vector in
;; `all-shapes` below.
;;
;; MEASURED on the committed builder (integration 14a2dffdc2 + L12, 2026-10-14), `vs -e` leg: the def compiles and its
;; var holds the closure — `(let [x 7] (defn gk2 [a] x)) (bound? (var gk2))` -> true, `((do gk2) 1)` -> 7,
;; `(map gk2 [1])` -> (7), `(let [x 7] (defn gk7 ([a] x) ([a b] b))) [((do gk7) 1) ((do gk7) 1 2)]` -> [7 2] — but a call
;; BY NAME trips: `(let [x 7] (defn gk2 [a] x)) (gk2 1)` -> `RUN-TRIP form 1 user/gk2`, rc 1 (no program def of the
;; name for THE LINK to resolve). The producer: program_runtime.vs $rd_mark / $rd_has (a by-name call of a fn def that
;; stays in its frame is a call on its value) and $ma_multi_p (a capturing multi-arity def stays whole).

(let [x 7] (defn ncap1 [a] (+ a x)))
(let [x 7] (def ncap2 (fn [a] (* a x))))
(let [x 7] (defn ncap3 ([a] x) ([a b] (+ b x))))
(defn ncap-outer [] (let [y 3] (defn ncap4 [a] (+ a y))) (ncap4 1))
(let [z 10] (defn ncap5 [n] (if (= n 0) z (ncap5 (dec n)))))
(let [x 7] (defn ncap6 [a & more] (+ a x (count more))))

(deftest capturing-defn-by-name
  (testing "a single-arity defn over a let local, called by name"
    (is (= 8 (ncap1 1)))))

(deftest capturing-def-fn-by-name
  (testing "(def g (fn …)) over a let local, called by name"
    (is (= 14 (ncap2 2)))))

(deftest capturing-multi-arity-by-name
  (testing "a multi-arity defn over a let local answers every arity"
    (is (= [7 9] [(ncap3 1) (ncap3 1 2)]))))

(deftest capturing-defn-in-defn-body
  (testing "a defn inside a defn body over the body's let local"
    (is (= 4 (ncap-outer)))))

(deftest capturing-self-recursive
  (testing "a capturing defn that calls itself by name"
    (is (= 10 (ncap5 3)))))

(deftest capturing-variadic
  (testing "a capturing variadic defn"
    (is (= 10 (ncap6 1 :a :b)))))

(deftest capturing-as-value
  (testing "the same fn passed as a value (green on the committed builder: a guard)"
    (is (= [8 9] (mapv ncap1 [1 2])))))
