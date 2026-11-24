(ns with-redefs-reaches-callers-test
  "with-redefs sets a var's root and every caller reads the var (Clojure). VS links a call of a defn to its fn, so a
   caller compiled before the with-redefs, and any value reference of the name, kept the linked fn. THE REDEF SCAN
   (program_runtime.vs $dfs_redefs, $defindex's first pass) counts each name a with-redefs / with-redefs-fn of the
   unit binds as defined twice, so its def takes the redefinition path: calls and value references through the var;
   every other name stays linked. Every answer below is JVM Clojure 1.12.0's (lane D4, 2026-11-23 ET); VS before the
   scan (pair 9556c54e) read [1 2], [2], [1 2] and [3] in the four with-redefs rows."
  (:require [clojure.test :refer [deftest is]]))

(defn step [acc x] (conj acc x))
(defn run-reduce [] (reduce step [] [1 2]))
(defn call-step [] (step [] 2))
(defn step-value [] step)

(defn plain [x] (* x 3))
(defn calls-plain [] (plain 2))

(deftest a-caller-compiled-before-the-redef-reads-the-var
  (is (= [10 20] (with-redefs [step (fn [acc x] (conj acc (* 10 x)))] (run-reduce))) "a value reference: (reduce step …)")
  (is (= [:r 2] (with-redefs [step (fn [acc x] [:r x])] (call-step))) "a call from a fn compiled earlier")
  (is (= [:r 1] (with-redefs [step (fn [acc x] [:r x])] (step [] 1))) "a call in the body"))

(deftest a-value-reference-reads-the-var
  (is (= [30] (with-redefs [step (fn [acc x] (conj acc (* 10 x)))] ((step-value) [] 3)))))

(deftest with-redefs-fn-reaches-callers
  (is (= [:f 2] (with-redefs-fn {#'step (fn [acc x] [:f x])} (fn [] (call-step))))))

(deftest the-root-comes-back
  (is (= [1 2] (run-reduce)))
  (is (= [2] (call-step))))

(deftest a-value-captured-before-keeps-its-fn
  (is (= [1] (let [f step] (with-redefs [step (fn [a x] :new)] (f [] 1))))))

(deftest a-name-no-with-redefs-binds-is-untouched
  (is (= 6 (calls-plain))))
