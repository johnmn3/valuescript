(ns fn-literal-arity-test
  (:require [clojure.test :refer [deftest is testing]]))

;; F17 (sim-fixes-3). A `#(…)` literal takes the args its body names, as Clojure's reader makes it: none -> `(fn []
;; …)`; the highest `%N` -> `[%1 … %N]`; `%&` -> `& %&` after them. reader.vs vs-read-anon-fn gave a body that names
;; no arg the param vector `[%1]` and never bound `%&`, so `(#(+ 1 2))` — directly, through a param, from a collection,
;; under `try` — found no arity-0 row for the closure and trapped `ROW/miss-0` (rc 134; no `try` catches a trap), and
;; `%&` read as an unbound name. MEASURED on the committed builder (2026-10-04, 1:19 AM ET): every zero-arg call below
;; trapped; `(fn [] …)`, `(fn* [] …)` and `#(+ % 1)` worked.

(defn call0 [f] (f))
(defn call3 [f] (f 1 2 3))
(defn mk [] #(+ 1 2))
(defn- refusal [f] (try (f) :returned (catch :default e e)))
(def g0 #(+ 1 2))

(deftest the-read-form
  (is (= '(fn [] (+ 1 2)) '#(+ 1 2)))
  (is (= '(fn [] (do 1)) '#(do 1)))
  (is (= '(fn [& %&] (identity %&)) '#(identity %&)))
  (is (= '(fn [%1 %2 & %&] (vector %1 %2 %&)) '#(vector %1 %2 %&)))
  (is (= '(fn [%1 & %&] (let [% %1] (list % %&))) '#(list % %&)))
  (is (= '(fn [%1] (let [% %1] (+ % 1))) '#(+ % 1)))
  (is (= '(fn [%1 %2] (vector %2)) '#(vector %2))))

(deftest zero-arg-literal
  (testing "called directly, through a param, through apply"
    (is (= 3 (#(+ 1 2))))
    (is (= 3 (call0 #(+ 1 2))))
    (is (= 3 (apply #(+ 1 2) [])))
    (is (= 3 (apply #(+ 1 2) nil))))
  (testing "held in a vector, a map, a let local, a var; returned from a fn"
    (is (= 3 ((first [#(+ 1 2)]))))
    (is (= 3 ((:f {:f #(+ 1 2)}))))
    (is (= 3 ((get {:f #(+ 1 2)} :f))))
    (is (= 3 (let [f #(+ 1 2)] (f))))
    (is (= 3 (g0)))
    (is (= 3 (call0 g0)))
    (is (= 3 ((mk)))))
  (testing "other bodies, and a HOF's call"
    (is (= 1 (call0 #(do 1))))
    (is (= "a" (call0 #(str "a"))))
    (is (= [3] (mapv (fn [g] (g)) [#(+ 1 2)]))))
  (testing "capturing a local"
    (let [x 5] (is (= 6 (call0 #(+ x 1))))))
  (testing "under try: the refusal helper replace_regex_test.vs first used"
    (is (= :returned (refusal #(+ 1 2))))
    (is (= "boom" (refusal #(throw "boom"))))
    (is (= "boom" (ex-message (refusal #(throw (ex-info "boom" {})))))))
  (testing "fn and fn* with no params, as before"
    (is (= 3 (call0 (fn [] 3))))
    (is (= 3 (call0 (fn* [] 3))))))

(deftest rest-arg-literal
  (testing "%& alone: the rest args, nil when there are none"
    (is (= nil (#(identity %&))))
    (is (= nil (call0 #(identity %&))))
    (is (= [1 2 3] (vec (#(identity %&) 1 2 3))))
    (is (= [1 2 3] (call3 #(vec %&))))
    (is (= 5 (#(count %&) 1 2 3 4 5)))
    (is (= 10 (apply #(count %&) (range 10)))))
  (testing "%& after numbered args, and with bare %"
    (is (= [1 [2 3]] (#(vector %1 (vec %&)) 1 2 3)))
    (is (= [1 2 nil] (#(vector %1 %2 %&) 1 2)))
    (is (= [1 [2 3]] (#(vector % (vec %&)) 1 2 3)))
    (is (= 12 (let [y 10] (#(+ y (count %&)) 1 2))))))

(deftest numbered-args-keep-their-arity
  (is (= 42 (#(+ % 1) 41)))
  (is (= 42 (#(+ %1 1) 41)))
  (is (= 4 (#(+ % %1) 2)))
  (is (= 3 (#(+ %1 %2) 1 2)))
  (is (= [2] (#(vector %2) 1 2)))
  (is (= [2 3 4] (mapv #(+ % 1) [1 2 3]))))
