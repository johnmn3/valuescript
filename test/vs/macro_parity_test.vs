(ns macro-parity-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Macro parity with Clojure: a macro body is compiled in its defining
;; namespace's full environment, so any var visible there — a helper defn
;; written BEFORE the defmacro, a referred var, a qualified var from a
;; required namespace, a literal def — is callable at expansion time.
;;
;; Before this suite, the analyzer's macro evaluator resolved only locals,
;; *ns*, and a hand-written catalog of core fns: a body calling a helper
;; from its own file failed with
;;   macroexpand: Unable to resolve symbol: shout in this context
;; while the same body using only core fns (str, list, first) expanded.
;; The kernel path (runtime eval / load-string in a --repl program) always
;; ran the real fns and was never broken; this suite pins the analyzer
;; paths (bin/vs run / eval / compile, and the REPL session front end).

;; ── helpers, defined before the macros that use them ──────────────────
(defn mp-shout [s] (str s "!"))
(defn mp-wrap [x] (list 'vector x x))
(defn mp-fact [n] (if (<= n 1) 1 (* n (mp-fact (- n 1)))))
(defn mp-inner [x] (str "<" x ">"))
(defn mp-outer [x] (mp-inner (mp-inner x)))
(defn mp-multi
  ([a] (str "one:" a))
  ([a b & more] (str "many:" a b (count more))))
(defn mp-emit [x] `(inc ~x))
(def mp-table {:a 1 :b 2})
(def mp-limit 41)
(def mp-shout-alias mp-shout)

(defmacro mp-with-shout [s] (mp-shout s))
(defmacro mp-doubled [x] (mp-wrap x))
(defmacro mp-fact-of-5 [] (mp-fact 5))
(defmacro mp-nested [] (mp-outer "x"))
(defmacro mp-multi-call [] (list 'quote [(mp-multi "a") (mp-multi "a" "b" "c" "d")]))
(defmacro mp-from-table [k] (list 'quote (get mp-table k)))
(defmacro mp-answer [] (+ mp-limit 1))
(defmacro mp-via-alias [s] (mp-shout-alias s))
(defmacro mp-via-apply [] (apply mp-shout ["go"]))
(defmacro mp-via-template [x] (mp-emit x))
(defmacro mp-which-ns [] (str *ns*))

(deftest helpers-resolve-in-macro-bodies
  (testing "a same-file helper defn, defined before the defmacro"
    (is (= "hi!" (mp-with-shout "hi"))))
  (testing "a helper returning a built form"
    (is (= [7 7] (mp-doubled 7))))
  (testing "a recursive helper"
    (is (= 120 (mp-fact-of-5))))
  (testing "a helper that calls a helper"
    (is (= "<<x>>" (mp-nested))))
  (testing "a multi-arity, variadic helper"
    (is (= ["one:a" "many:ab2"] (mp-multi-call))))
  (testing "a literal def read in a body"
    (is (= 2 (mp-from-table :b)))
    (is (= 42 (mp-answer))))
  (testing "a def aliased to a helper"
    (is (= "yo!" (mp-via-alias "yo"))))
  (testing "a helper passed as a value (apply)"
    (is (= "go!" (mp-via-apply))))
  (testing "a helper whose body is a syntax-quote template"
    (is (= 42 (mp-via-template 41))))
  (testing "*ns* in a body names the namespace being compiled"
    (is (= "macro-parity-test" (mp-which-ns)))))

;; ── two macros sharing one helper ─────────────────────────────────────
(defn mp-bracket [x] (str "[" x "]"))
(defmacro mp-b1 [s] (mp-bracket s))
(defmacro mp-b2 [s] (str (mp-bracket s) (mp-bracket s)))

(deftest two-macros-share-a-helper
  (is (= "[a]" (mp-b1 "a")))
  (is (= "[a][a]" (mp-b2 "a"))))

;; ── a user macro invoked from another macro's body ────────────────────
(defmacro mp-inc-m [x] (list 'inc x))
(defmacro mp-uses-user-macro [] (mp-inc-m 41))

(deftest macro-invoked-from-a-body
  (is (= 42 (mp-uses-user-macro))))

;; ── macroexpand-1 inside a body ───────────────────────────────────────
(defmacro mp-base [x] (list 'inc x))
(defmacro mp-expanded [] (list 'quote (macroexpand-1 '(mp-base 9))))

(deftest macroexpand-1-in-a-body
  (is (= '(inc 9) (mp-expanded))))

;; ── redefinition: the newest definition wins (var indirection) ────────
(defn mp-ver [s] (str s "-v1"))
(defmacro mp-ver-call [s] (mp-ver s))
(defn mp-ver [s] (str s "-v2"))

(deftest redefinition-sees-the-newest
  (is (= "x-v2" (mp-ver-call "x"))))

;; ── a small DSL: deffsm builds a step fn from transitions, via helpers ─
(defn fsm-key [s e] (keyword (str (name s) "/" (name e))))
(defn fsm-clauses [tris]
  (apply concat
         (map (fn [t] [(fsm-key (first t) (second t)) (list 'quote (nth t 2))])
              tris)))
(defmacro deffsm [fsm-name & tris]
  `(defn ~fsm-name [state# event#]
     (case (fsm-key state# event#) ~@(fsm-clauses tris) :no-transition)))

(deffsm door
  [:closed :open :opened]
  [:opened :close :closed]
  [:closed :lock :locked]
  [:locked :unlock :closed])

(deftest dsl-with-shared-helpers
  (is (= :opened (door :closed :open)))
  (is (= :closed (door :opened :close)))
  (is (= :locked (door :closed :lock)))
  (is (= :no-transition (door :locked :open))))
