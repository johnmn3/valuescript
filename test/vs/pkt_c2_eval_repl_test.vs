;; vs-test-timeout: 240
(ns ^{:vs/repl true} pkt-c2-eval-repl-test
  "UP1 C2 — THE REPL MODE (vs/scripts/vs-wasm-leg; this file's ns name carries ^{:vs/repl true}, so `vs test` compiles
   it with the REPL, as `vs compile --repl` would): eval, load-string, macroexpand-1, macroexpand and in-ns run at run
   time through the compiler's reader and analyzer and the REPL's evaluator (vs.repl.session runtime-compiler), in the
   program's namespace, the program's own defs readable by name and the evaluator's defs readable by the program."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.walk :as walk]))

(defn add-ten [x] (+ x 10))
(def base 100)

(deftest eval-takes-data-forms
  (is (= 3 (eval '(+ 1 2))))
  (is (= 6 (eval (list '+ 1 2 3))))
  (is (= 10 (eval (concat (list '+) (list 1 2 3 4)))))
  (is (= 7 (eval (list '+ 3 (cons '+ '(1 3))))))
  (is (= [2 3] (mapv eval ['(+ 1 1) '(+ 1 2)])))
  (is (= [1 2 3] (eval (vec [1 2 3]))))
  (is (= 3 (eval (read-string "(+ 1 2)"))))
  (testing "a value the reader cannot spell is a constant"
    (is (fn? (eval +)))
    (is (= 5 (eval (list (fn [x] (inc x)) 4))))))

(deftest eval-defines-and-reads-vars
  (eval '(def ev-x 41))
  (is (= 42 (eval '(inc ev-x))))
  (testing "the program's own defs, by name"
    (is (= 11 (eval '(add-ten 1))))
    (is (= 101 (eval '(inc base))))))

(deftest load-string-evaluates-every-form
  (is (= 3 (load-string "(def lsv 1) (+ lsv 2)")))
  (is (= 5 (load-string "(ns sfa1) (def sfx 5) (ns sfb1 (:require [sfa1])) sfa1/sfx")))
  (testing "it leaves the namespace it began in current"
    (is (= 42 (do (load-string "(ns elsewhere) (def y 1)") (eval '(add-ten 32))))))
  (testing "`ns` on a namespace that exists keeps its vars (an editor's eval: the file's ns form, then the form)"
    (load-string "(ns again1) (defn sq [x] (* x x))")
    (is (= 16 (load-string "(ns again1) (sq 4)")))
    (is (= 25 (load-string "(ns again1 (:require [clojure.string :as str])) (sq 5)")))))

(deftest failures-raise-as-clojure-raises-them
  (testing "an unresolved name is a CompilerException whose cause names it"
    (is (= "Unable to resolve symbol: undefined-xyz in this context"
           (try (eval 'undefined-xyz) (catch Exception x (ex-message (or (ex-cause x) x))))))
    (is (= :compiler (try (load-string "undefined-abc") (catch clojure.lang.Compiler$CompilerException _ :compiler)))))
  (testing "a program exception passes through as it was thrown"
    (is (= {:a 1} (try (eval '(throw (ex-info "boom" {:a 1}))) (catch clojure.lang.ExceptionInfo x (ex-data x)))))))

(deftest macroexpand-uses-the-compilers-expander
  (is (= '(if a (do b)) (macroexpand-1 '(when a b))))
  (is (= '(if a (do b)) (macroexpand-1 '(clojure.core/when a b))))
  (is (= 'if (first (macroexpand '(when-not false 1)))))
  (is (= [1 2] (macroexpand '[1 2])))
  (is (= '(foo 1) (macroexpand-1 '(foo 1))))
  (is (= "(* (+ 1 2) 3)" (pr-str (macroexpand-1 '(-> 1 (+ 2) (* 3))))))
  (is (seq? (walk/macroexpand-all '(when true 1)))))

(deftest in-ns-switches-the-sessions-namespace
  (is (= 9 (do (in-ns 'pkt-c2-elsewhere) (eval '(def z 9)) (eval 'z))))
  (in-ns 'pkt-c2-eval-repl-test)
  (is (= 9 (eval 'pkt-c2-elsewhere/z))))

;; THE DOORS AT THE CALL, evaluated (vs.repl.eval door-rows): the analyzer gives a program namespace's get, nth, str,
;; conj!, assoc! and reset! a kernel row's first step; the evaluator answers each door's miss and runs the core arm.
;; MEASURED before (2026-12-21, pair d3831ba2b7643aee): each raised "Unable to resolve symbol: vs.core/rt-…-door".
(deftest eval-runs-the-doors
  (is (= 1 (eval '(get {:a 1} :a))))
  (is (= 9 (eval '(get {:a 1} :b 9))))
  (is (= 1 (eval '(:a {:a 1}))))
  (is (= 2 (eval '(nth [1 2] 1))))
  (is (= "a1" (eval '(str "a" 1))))
  (is (= "x1" (eval '(let [a "x" b 1] (str a b)))))
  (is (= [1 2] (eval '(persistent! (conj! (transient [1]) 2)))))
  (is (= {:a 1} (eval '(persistent! (assoc! (transient {}) :a 1)))))
  (is (= 5 (eval '(let [at (atom 0)] (reset! at 5) @at)))))
