;; Every scenario runs through load-string, which a static artifact refuses (the 2026-10-06 ruling: static artifacts
;; don't eval, REPL artifacts do): the ns name carries ^{:vs/repl true}, as up1_compiler_macro_test.vs does. MEASURED
;; before (CP17 9556c54e, with and without the library stream): 0 passed, 10 failed — every row the refusal.
(ns ^{:vs/repl true} up1-ns-reflection-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 ns-reflection unit: run-time namespace reflection was not modelled, so
;; names interned / loaded at run time were invisible to the reflection readers.
;; The scenarios are the corpus rows' own programs (vendor/jolt-conformance
;; c2327 c2328 c2331 c2364 c3711 c3712 c3728 c5730), each run through
;; load-string because most of them switch namespaces mid-scenario.
;;
;; Family A (c2364 c3711 c5730): prog-h-ns-own read only the reflection db's
;; interns, where a carried library's vars never land; it now falls back to
;; the var registry for a name the doc table knows as a public of the ns.
;; c3711 layer 1: a top-level (refer ...) emits the prog-h-ns-load! mark like
;; require/use/alias, so its mappings reach the run-time db at all.
;; Family B (c2327 c2328): :use expansion was compile-time only, blind to
;; vars created by run-time intern; the analyzer now emits the run-time
;; prog-h-use! for :use clauses and :require :refer :all of unit namespaces.
;; c2331: require/use emit prog-h-ns-load-libs!, registering the loaded
;; namespaces so find-ns / ns-name answer them.
;; c3728: Clojure 1.12.0's private clojure.core vars (roster in
;; analyzer_scope.vs) no longer resolve through the analyzer's core fallback.
;; c3712: an excluded core name read as core's before its def (the M0 arm) is
;; noted; the def landing on a noted name refuses with Clojure's message.
;; M0's protected shapes (the r4/r5 guards below) are unchanged.

(deftest use-of-unit-namespaces-sees-runtime-interns
  (testing "c2327: :use :exclude falls through to the earlier use"
    (is (= [:from-a :b-other]
           (load-string "(do (ns src.xa) (intern 'src.xa 'thing :from-a) (ns src.xb) (intern 'src.xb 'thing :from-b) (intern 'src.xb 'other :b-other) (ns dst.xapp (:use [src.xa] [src.xb :exclude [thing]])) [(deref (ns-resolve 'dst.xapp 'thing)) (deref (ns-resolve 'dst.xapp 'other))])"))))
  (testing "c2328: :use :exclude leaves the name unresolvable"
    (is (= [nil :c-other]
           (load-string "(do (ns src.xc) (intern 'src.xc 'thing2 :c-thing) (intern 'src.xc 'other :c-other) (ns dst.xapp2 (:use [src.xc :exclude [thing2]])) [(ns-resolve 'dst.xapp2 'thing2) (deref (ns-resolve 'dst.xapp2 'other))])")))))

(deftest find-ns-answers-a-required-namespace
  (testing "c2331: ns-name of a find-ns of a required lib"
    (is (= true
           (load-string "(do (require (quote [clojure.string])) (= 'clojure.string (ns-name (find-ns 'clojure.string))))")))))

(deftest ns-resolve-through-alias-finds-the-var
  (testing "c2364: ns-resolve of an alias-qualified name"
    (is (= true
           (load-string "(do (require (quote [clojure.string :as st6])) (var? (ns-resolve (quote user) (quote st6/upper-case))))")))))

(deftest top-level-refer-reaches-ns-refers
  (testing "c3711: ns-refers sees a top-level refer"
    (is (= true
           (load-string "(do (require (quote clojure.string)) (refer (quote clojure.string)) (some? (get (ns-refers (quote user)) (quote join))))")))))

(deftest refer-all-names-appear-in-ns-refers
  (testing "c5730: :refer :all names appear in ns-refers"
    (is (= true
           (load-string "(do (require '[clojure.set :refer :all]) (contains? (ns-refers *ns*) 'union))")))))

(deftest excluded-core-name-used-above-its-def-refuses
  (testing "c3712: the use above the def does not resolve; the def refuses it"
    (is (= true
           (try (load-string "(ns rcx-a (:refer-clojure :exclude [get])) (defn probe [] (get {:a 1} :a :fallback)) (defn get [_a _b _c] :local)")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "Unable to resolve symbol: get in this context"))))))
  (testing "r4 guard (M0 kept): excluded + def before any use is the local def"
    (is (= :mine
           (load-string "(ns prot.b (:refer-clojure :exclude [get])) (defn get [m k] :mine) (get {:a 1} :a)"))))
  (testing "r5 guard (M0 kept): excluded + use + no local def still reads core's"
    (is (= 1
           (load-string "(ns prot.c (:refer-clojure :exclude [get])) (defn probe [] (get {:a 1} :a)) (probe)")))))

(deftest private-core-name-is-not-referred
  (testing "c3728: a bare use of private clojure.core lift-ns does not resolve"
    (is (= true
           (try (load-string "(ns rcp-h) (lift-ns {:a/b 1})")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "Unable to resolve symbol: lift-ns in this context")))))))
