(ns eval-test
  "UP1 C2 — the REPL's runtime compiler (vs.repl.session runtime-compiler, installed by install!): eval, load-string,
   macroexpand-1 and macroexpand inside a REPL session, as a program compiled with the REPL gets them
   (vs/test/vs/pkt_c2_eval_repl_test.vs). Run with VS_TEST_DIR=vs/repl/test vs/bin/vs test -v (vs/repl/README.md)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.repl.session :as rs]))

(rs/install! [])
(def sess (atom (rs/new-session)))

(defn run1
  "evaluates text in the test session -> the printed result of its last form (an error as its message)"
  [text]
  (let [[s2 rs] (rs/eval-input @sess "t" text (fn [s] nil))]
    (reset! sess s2)
    (let [r (last rs)] (or (:error r) (:printed r)))))

(deftest eval-in-the-repl
  (is (= "3" (run1 "(eval '(+ 1 2))")))
  (is (= "42" (run1 "(def ex 41) (eval '(inc ex))")))
  (is (= "5" (run1 "(eval (list (fn [y] (inc y)) 4))")))
  (is (= "[2 3]" (run1 "(mapv eval ['(+ 1 1) '(+ 1 2)])"))))

(deftest load-string-in-the-repl
  (is (= "3" (run1 "(load-string \"(def lsv 1) (+ lsv 2)\")")))
  (testing "a namespace the same input made is loaded: require finds it, :refer :all refers its defs"
    (is (= "5" (run1 "(load-string \"(ns sfa1) (def sfx 5) (ns sfb1 (:require [sfa1])) sfa1/sfx\")")))
    (is (= "7" (run1 "(load-string \"(ns ola1) (defn olf [] 7) (ns olb1 (:require [ola1 :refer :all])) (olf)\")"))))
  (testing "the namespace it began in is current again"
    (is (= "\"user\"" (run1 "(str *ns*)")))))

(deftest macroexpand-in-the-repl
  (is (= "(if a (do b))" (run1 "(macroexpand-1 '(when a b))")))
  (is (= "if" (run1 "(first (macroexpand '(when-not x y)))")))
  (is (= "[1 2]" (run1 "(macroexpand '[1 2])"))))

(deftest failures-raise-as-clojure-raises-them
  (is (str/includes? (run1 "(eval 'nope-xyz)") "Unable to resolve symbol: nope-xyz"))
  (is (= "\"Unable to resolve symbol: nope-xyz in this context\""
         (run1 "(try (eval 'nope-xyz) (catch Exception e (ex-message (ex-cause e))))")))
  (is (= "{:a 1}" (run1 "(try (eval '(throw (ex-info \"boom\" {:a 1}))) (catch Exception e (ex-data e)))"))))

(deftest namespace-functions-in-the-repl
  (testing "refer, use and alias run at run time, as Clojure's"
    (is (= "\"AB\"" (run1 "(refer 'clojure.string :only '[upper-case]) (upper-case \"ab\")")))
    (is (= "(1 2)" (run1 "(use '[clojure.set :only [union]]) (sort (union #{1} #{2}))")))
    (is (= "{:a 1}" (run1 "(alias 'w 'clojure.walk) (w/keywordize-keys {\"a\" 1})"))))
  (testing "and raise as Clojure's do"
    (is (= "\"nope does not exist\"" (run1 "(try (refer 'clojure.string :only '[nope]) (catch Throwable e (ex-message e)))")))
    (is (= "\"No namespace: no.such\"" (run1 "(try (refer 'no.such) (catch Exception e (ex-message e)))")))))
