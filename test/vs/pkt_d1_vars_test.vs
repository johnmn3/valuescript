(ns pkt-d1-vars-test
  "UP1 D1 — Var objects (core.vs VAR OBJECTS; analyzer.vs: a def ends in prog-h-def-var!; macros.vs with-local-vars /
   defonce). A var's watches and validator, var-set / set! refusing as Clojure's IllegalStateExceptions,
   with-local-vars' unnamed vars, defonce's first value, and the NullPointerException of a nil deref. Every
   expectation is Clojure 1.12's."
  (:require [clojure.test :refer [deftest is testing]]))

;; root changes notify a watched var: alter-var-root, and a def of it again
(def wx 1)
(def wlog (atom []))
(add-watch #'wx :w (fn [k r o n] (swap! wlog conj [k o n])))
(alter-var-root #'wx inc)
(def wx 5)

(deftest var-watches-see-root-changes
  (is (= [[:w 1 2] [:w 2 5]] @wlog))
  (is (= #'wx (remove-watch #'wx :w)))
  (alter-var-root #'wx inc)
  (is (= 6 wx))
  (is (= [[:w 1 2] [:w 2 5]] @wlog) "a removed watch is not called")
  (is (= #'wx (add-watch #'wx :w2 (fn [k r o n] nil))) "add-watch answers the var"))

(def vy 3)

(deftest var-validators-gate-the-root
  (is (nil? (get-validator #'vy)))
  (is (nil? (set-validator! #'vy pos?)))
  (is (= pos? (get-validator #'vy)))
  (is (= :ise (try (alter-var-root #'vy -) (catch IllegalStateException e :ise))))
  (is (= 3 vy))
  (is (= "Invalid reference state" (try (set-validator! #'vy neg?) (catch IllegalStateException e (ex-message e))))
      "a validator the root fails is refused")
  (set-validator! #'vy nil)
  (is (= -3 (alter-var-root #'vy -))))

(def ^:dynamic *vs* 1)
(def ^:dynamic *ve* 2)
(set-validator! #'*ve* even?)

(deftest var-set-refuses-as-clojure-does
  (is (= "Can't change/establish root binding of: *vs* with set"
         (try (var-set #'*vs* 2) (catch IllegalStateException e (ex-message e)))))
  (is (= "Can't change/establish root binding of: *vs* with set"
         (try (set! *vs* 2) (catch IllegalStateException e (ex-message e))))
      "set! and var-set report alike")
  (is (= 1 *vs*))
  (is (= 3 (binding [*vs* 2] (var-set #'*vs* 3) *vs*)))
  (testing "the validator runs before the binding check, and on what a bound set! writes"
    (is (= "Invalid reference state" (try (var-set #'*ve* 3) (catch IllegalStateException e (ex-message e)))))
    (is (= ["Invalid reference state" 4 6 6]
           (binding [*ve* 4] [(try (set! *ve* 3) (catch IllegalStateException e (ex-message e))) *ve* (set! *ve* 6) *ve*]))))
  (testing "a future reads the bindings it was conveyed, and cannot set! them"
    (is (= 2 (binding [*vs* 2] @(future *vs*))))
    (is (= "Can't set!: *vs* from non-binding thread"
           (binding [*vs* 2] @(future (try (set! *vs* 3) :set (catch IllegalStateException e (ex-message e)))))))
    (is (= 2 (binding [*vs* 2] @(future (try (set! *vs* 3) (catch IllegalStateException e nil))) *vs*))
        "the parent's binding is untouched")))

(deftest with-local-vars-makes-unnamed-dynamic-vars
  (is (= 1 (with-local-vars [x 1] (var-get x))))
  (is (= 2 (with-local-vars [x 1] (var-set x 2) (var-get x))))
  (is (= [3 2] (with-local-vars [x 1 y 2] (var-set x (+ (var-get x) (var-get y))) [(var-get x) (var-get y)])))
  (is (= 5 (with-local-vars [x 0] (let [bump (fn [v] (var-set v (+ 5 (var-get v))))] (bump x) @x))))
  (is (= 3 (let [y 3] (with-local-vars [x y] (var-get x)))))
  (is (= :done (with-local-vars [x 1] :done)))
  (is (= [true true] (with-local-vars [x 1] [(thread-bound? x) (bound? x)])))
  (is (= "#<Var: --unnamed-->" (with-local-vars [x 1] (str x))))
  (testing "carried out of the form, a local var is unbound"
    (let [v (with-local-vars [x 1] (var-set x 2) x)]
      (is (var? v))
      (is (= [false false] [(thread-bound? v) (bound? v)]))
      (is (= :ise (try (var-set v 3) :no-throw (catch IllegalStateException e :ise))))))
  (testing "its root and a binding of it"
    (let [v (with-local-vars [x nil] x)]
      (alter-var-root v (constantly 1))
      (is (= [1 2 1] [(deref v) (with-bindings {v 2} (deref v)) (deref v)])))))

(defonce once-a 1)
(defonce once-a 2)
(def once-ran (atom 0))
(defonce once-b (swap! once-ran inc))
(defonce once-b (swap! once-ran inc))
(declare once-c)
(defonce once-c 7)
(defonce once-c 8)
(def once-d (do (declare once-dd) (defonce once-dd 7) once-dd))

(deftest defonce-keeps-the-first-value
  (is (= 1 once-a))
  (is (= [1 1] [once-b @once-ran]) "the second init never runs")
  (is (= 7 once-c) "a declared name has no root: defonce defines it, once")
  (is (= 7 once-d) "the same inside one form, where defonce's init runs before the declare (UP1 c5433)"))

(deftest a-nil-deref-is-a-null-pointer-exception
  (is (= :npe (try (deref nil) (catch NullPointerException e :npe))))
  (is (= :npe (try (var-get nil) (catch NullPointerException e :npe))))
  (is (= :cce (try (var-get 1) (catch ClassCastException e :cce)))))

(deftest the-repl-vars-are-nil-outside-a-repl
  (is (= [nil nil nil nil] [*1 *2 *3 *e])))
