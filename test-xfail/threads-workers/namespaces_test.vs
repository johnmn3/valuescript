;; gaps: T15 · constraints: C13, round 2 M3
;;
;; The namespace functions THE NAMESPACE DATABASE rewrote (core.vs: one atom for every namespace's state) keep Clojure's
;; contracts on one thread: create-ns / remove-ns / all-ns / find-ns, intern then ns-resolve and ns-interns, alias /
;; ns-aliases / ns-unalias, ns-unmap, and the analyzer's load mark ns-load! (the ns form's aliases and excludes). The concurrent half is vs/wasm-threads/tests/progs/ns_race.vs and
;; concurrent_def.vs under run.py. Red-first here: the rewrite reaches a program only through a builder carrying it, and
;; on the committed builder `(alias 'tgt 'nst-target)` after `(create-ns 'nst-target)` throws "No namespace: nst-target
;; found" while find-ns finds it (MEASURED 2026-10-13, a probe: made= nst-target / found= #object[...] / alias= No
;; namespace: nst-target found) -- a gap in the namespace functions before this work's rewrite, handed off.
(ns namespaces-test
  "L05 C13: namespace functions."
  (:refer-clojure :exclude [replace])
  (:require [clojure.test :refer [deftest testing is]]
            [clojure.string :as nst-str]))

;; *ns* while this file loads (Clojure's load binds it to the file's namespace): read here, not in a test body, which a
;; runner may call under another *ns*
(def loaded-ns (ns-name *ns*))
;; a second top-level load mark (the analyzer marks a top-level require too): its alias joins the ns form's
(require '[clojure.set :as nst-set])

;; ns-load! (L05 round 3 MF4): the analyzer marks this file's top-level ns form with (vs.core/prog-h-ns-load!
;; "namespaces-test" "<alias target …>" "<excluded …>"); it makes the namespace the load namespace, adds the form's
;; aliases to it and the :refer-clojure :exclude names to its unmapped set -- each one swap of the namespace database
(deftest ns-load
  (testing "the load namespace is the file's: *ns* read while the file loads"
    (is (= 'namespaces-test loaded-ns)))
  (testing "the ns form's :as alias is one of the namespace's aliases"
    (is (= 'clojure.string (ns-name (get (ns-aliases 'namespaces-test) 'nst-str)))))
  (testing "a later top-level require's alias is added; the ns form's stays"
    (is (= 'clojure.set (ns-name (get (ns-aliases 'namespaces-test) 'nst-set))))
    (is (= 'clojure.string (ns-name (get (ns-aliases 'namespaces-test) 'nst-str)))))
  (testing "a :refer-clojure :exclude name does not resolve in the namespace; an unexcluded core name does"
    (is (nil? (ns-resolve 'namespaces-test 'replace)))
    (is (some? (ns-resolve 'namespaces-test 'reduce)))))

(deftest create-intern-remove
  (testing "create-ns makes a namespace all-ns lists and find-ns finds"
    (let [n (create-ns 'nst-made)]
      (is (= 'nst-made (ns-name n)))
      (is (some #(= 'nst-made (ns-name %)) (all-ns)))
      (is (= 'nst-made (ns-name (find-ns 'nst-made))))))
  (testing "intern makes a var ns-resolve and ns-interns see"
    (intern 'nst-made 'x 42)
    (is (= 42 @(ns-resolve 'nst-made 'x)))
    (is (contains? (ns-interns 'nst-made) 'x)))
  (testing "create-ns of a made namespace keeps its interns"
    (create-ns 'nst-made)
    (is (= 42 @(ns-resolve 'nst-made 'x))))
  (testing "remove-ns removes it from all-ns and find-ns"
    (remove-ns 'nst-made)
    (is (nil? (find-ns 'nst-made)))
    (is (not-any? #(= 'nst-made (ns-name %)) (all-ns)))))

(deftest aliases
  (testing "alias / ns-aliases / ns-unalias"
    (create-ns 'nst-target)
    (alias 'tgt 'nst-target)
    (is (= 'nst-target (ns-name (get (ns-aliases *ns*) 'tgt))))
    (ns-unalias *ns* 'tgt)
    (is (nil? (get (ns-aliases *ns*) 'tgt)))))

(deftest unmap
  (testing "ns-unmap takes an intern out"
    (create-ns 'nst-unmap)
    (intern 'nst-unmap 'y 1)
    (is (some? (ns-resolve 'nst-unmap 'y)))
    (ns-unmap 'nst-unmap 'y)
    (is (nil? (ns-resolve 'nst-unmap 'y)))
    (is (not (contains? (ns-interns 'nst-unmap) 'y)))))
