(ns auto-parallel.docstring-transducer-arity-test
  "New finding #3 — the carried docstrings promise the missing transducer arities.

   vs/src/vs/core.vs's doc table is GENERATED from JVM Clojure 1.12.0's own
   vars (vs/scripts/gen-core-doc-table), so dedupe/distinct/keep-indexed carry
   upstream :arglists/:doc promising transducer legs that VSv2 never
   implemented (GAP-AP-09/10/11):
     dedupe:       ([] [coll]) — 'Returns a transducer when no collection is provided'
     distinct:     ([] [coll]) — 'Returns a stateful transducer when no collection is provided'
     keep-indexed: ([f] [f coll]) — 'Returns a stateful transducer when no collection is provided'
   The doc text is itself a bug: it advertises arities that RUN-TRIP (see
   transducer-arities-test.vs). The metadata is installed at runtime from the
   doc table (vs/src/vs/core.vs:8776-8806, prog-h-doc-meta-of/prog-h-var-meta),
   so (meta (var dedupe)) exposes the promise in-language.

   These tests PIN the promise (they PASS today): when the arities land, the
   doc is already right and transducer-arities-test.vs turns green alongside.
   The contradiction — promise pinned here, RUN-TRIP there — is the
   machine-checked shape of the finding."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest dedupe-doc-promises-transducer-arity
  (testing "dedupe's carried doc promises a 0-arity transducer leg"
    (let [m (meta (var dedupe))]
      (is (= "([] [coll])" (pr-str (:arglists m)))
          "the doc claims ([] [coll])")
      (is (re-find #"transducer" (:doc m))
          "the doc text promises a transducer when no collection is provided"))))

(deftest distinct-doc-promises-transducer-arity
  (testing "distinct's carried doc promises a 0-arity stateful transducer leg"
    (let [m (meta (var distinct))]
      (is (= "([] [coll])" (pr-str (:arglists m)))
          "the doc claims ([] [coll])")
      (is (re-find #"transducer" (:doc m))
          "the doc text promises a stateful transducer when no collection is provided"))))

(deftest keep-indexed-doc-promises-transducer-arity
  (testing "keep-indexed's carried doc promises a 1-arity transducer leg"
    (let [m (meta (var keep-indexed))]
      (is (= "([f] [f coll])" (pr-str (:arglists m)))
          "the doc claims ([f] [f coll])")
      (is (re-find #"transducer" (:doc m))
          "the doc text promises a stateful transducer when no collection is provided"))))
