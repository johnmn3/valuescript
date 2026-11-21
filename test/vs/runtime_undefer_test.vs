(ns runtime-undefer-test
  "A var whose root VS defers — a top-level (def T (slurp f)) and (def L (clojure.string/split-lines T)), the 1BRC fast
   path's text and lines — answers what Clojure's var holds to a RUN-TIME lookup made by code defined ABOVE it: deref of
   (resolve …), var-get of (ns-resolve …), deref of an (ns-interns …) var. The deferral is no longer refused for an earlier
   form's dynamic lookup (analyzer.vs rd-earlier-reads?); the read forces the stand-in instead (core.vs
   prog-h-var-get-forced; eval / load-string through prog-h-repl force every deferred var — that path needs a --repl
   artifact: specs/fold-fix/cohost-parfuse/undefer_probe.vs). Every expectation is JVM Clojure 1.12.0's answer.

   MEASURED before the force (2026-11-21, the runtime-undefer spike, analyzer change alone): eval of the lines var
   answered vs.core.FileRange where Clojure answers the vector of lines."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(spit "probe_runtime_undefer.txt" "Abha;-12.3\nAccra;4.5\nAbha;7.0\n")

;; above the deferred defs, reading them only by run-time lookup
(defn via-resolve [] @(resolve (symbol "runtime-undefer-test" "undefer-lines")))
(defn via-var-get [] (var-get (ns-resolve (find-ns (symbol "runtime-undefer-test")) (symbol "undefer-text"))))
(defn via-interns [] @(get (ns-interns (symbol "runtime-undefer-test")) (symbol "undefer-lines")))

(def undefer-text (slurp "probe_runtime_undefer.txt"))
(def undefer-lines (str/split-lines undefer-text))

(deftest a-run-time-lookup-answers-the-value-clojure-holds
  (testing "the text var is the string"
    (is (string? (via-var-get)))
    (is (= "Abha;-12.3\nAccra;4.5\nAbha;7.0\n" (via-var-get))))
  (testing "the lines var is the vector of lines"
    (is (vector? (via-resolve)))
    (is (= ["Abha;-12.3" "Accra;4.5" "Abha;7.0"] (via-resolve))))
  (testing "through ns-interns"
    (is (vector? (via-interns)))
    (is (= 3 (count (via-interns))))))
