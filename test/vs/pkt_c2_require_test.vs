(ns pkt-c2-require-test
  "UP1 C2 — a top-level (require …) / (use …) / (refer …) / (alias …) / (in-ns …) acts as the ns form's clause would
   (analyzer.vs ns-op-*, the ruling of 2026-10-06: top-level require fully, in every artifact); a static
   artifact carries no compiler, so eval, load-string, macroexpand-1 and macroexpand raise
   UnsupportedOperationException (THE REPL MODE carries them: pkt_c2_eval_repl_test.vs)."
  (:require [clojure.test :refer [deftest is testing]]))

(require '[clojure.set :as s] '[clojure.string :refer [upper-case]])
(use 'clojure.walk)
(alias 'e 'clojure.edn)

(in-ns 'pkt-c2-other)
(def answer 42)
(clojure.core/in-ns 'pkt-c2-require-test)

(deftest top-level-require-aliases-and-refers
  (is (= #{1 2 3} (s/union #{1 2} #{3})))
  (is (= "AB" (upper-case "ab")))
  (testing "use refers every public of the namespace"
    (is (= {:a 1} (keywordize-keys {"a" 1}))))
  (testing "alias names a carried namespace"
    (is (= {:k 1} (e/read-string "{:k 1}")))))

(deftest in-ns-switches-the-namespace-of-the-forms-after-it
  (is (= 42 pkt-c2-other/answer)))

(deftest a-require-answers-nil-or-raises-as-clojure-does
  (is (nil? (require 'clojure.set)))
  (is (= :fnf (try (require 'no.such.lib) (catch java.io.FileNotFoundException _ :fnf))))
  (is (= "Alias s already exists in namespace pkt-c2-require-test, aliasing clojure.set"
         (try (alias 's 'clojure.walk) (catch IllegalStateException x (ex-message x)))))
  (testing "a :refer / :only name the namespace has no public of is refer's IllegalAccessError"
    (is (= ["nope does not exist" "nope2 does not exist" "nope3 does not exist"]
           [(try (refer 'clojure.string :only '[nope]) :ok (catch IllegalAccessError x (ex-message x)))
            (try (require '[clojure.string :refer [nope2]]) :ok (catch IllegalAccessError x (ex-message x)))
            (try (use '[clojure.set :only [nope3]]) :ok (catch IllegalAccessError x (ex-message x)))])))
  (testing "refer of no namespace is find-ns's refusal; refer-clojure answers nil"
    (is (= "No namespace: no.such.ns" (try (refer 'no.such.ns) (catch Exception x (ex-message x)))))
    (is (nil? (refer-clojure)))))

(deftest a-static-artifact-does-not-eval
  ;; the macroexpand forms are built at run time: a QUOTED constant form is expanded at compile time (UP1 D2's fold,
  ;; on main since the compiler + WAT collation) and answers Clojure's expansion in every artifact — the UP1 final
  ;; collation (MEASURED on its bake 2: (macroexpand-1 '(when a b)) is (if a (do b)); (macroexpand-1 (list 'when 'a
  ;; 'b)) raises "macroexpand-1 needs the REPL …")
  (is (= [:static :static :static :static]
         [(try (eval '(+ 1 2)) (catch UnsupportedOperationException _ :static))
          (try (load-string "(+ 1 2)") (catch UnsupportedOperationException _ :static))
          (try (macroexpand-1 (list 'when 'a 'b)) (catch UnsupportedOperationException _ :static))
          (try (macroexpand (list 'when 'a 'b)) (catch UnsupportedOperationException _ :static))]))
  (is (= '(if a (do b)) (macroexpand-1 '(when a b)))))
