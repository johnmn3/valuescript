;; vs-test-timeout: 300
;; THE VOCABULARY IS NOT BEHIND THE COMPILER (B-25, 2026-12-25). The lowerings (analyzer.vs, macros.vs) write a runtime row into a
;; program's code by its bare name — (vs.reader-host/sym "rt-get-door" "vs.core"), (zh-sp-vsq "rt-seqat") — and the evaluator behind
;; `vs -e` resolves that name in src/vs/repl/vocab.vs, a generated file. The rows of 2026-12-09 … 12-23 were not added there: 33 of
;; 69 everyday lines, `(get {:a 1} :a)` among them, compiled a whole program for minutes on a fresh install. A new row is served
;; (src/repl/gen-vocab.py ANALYZER_EMITTED, then the generator) or a line of .vocab-unserved with its reason.
;; scripts/check-lowering-surface holds the same rule over every live vs.core name on each commit; this reads the rt- and prog-
;; names, live or not, with no Python.
(ns repl-vocab-behind-compiler-test
  "The evaluator's vocabulary holds the runtime rows the compiler's lowerings write."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.main.fs :as fs]))

(def unserved
  (into {} (for [l (str/split-lines (fs/read-text ".vocab-unserved")) :when (re-find #"^[^;#\s]" l)] (str/split l #"\t" 2))))

(defn- code [p] (str/join "\n" (remove (fn [l] (str/starts-with? (str/triml l) ";")) (str/split-lines (fs/read-text p)))))
(defn- quoted [re p] (map second (re-seq re (code p))))
(defn- written [re] (into (sorted-set) (mapcat (partial quoted re) ["src/vs/analyzer.vs" "src/vs/macros.vs"])))
(defn- served []
  (set (concat (map second (re-seq #"\n\s+\{?\"(?:vs\.core/)?([^\"\s]+)\" " (fs/read-text "src/vs/repl/vocab.vs")))
               ;; the evaluator's own rows (eval.vs lookup, the var rows, the last-use drop)
               (mapcat (partial quoted #"\"(?:vs\.core/)?((?:rt-|prog-)[^\"\s]+)\"") ["src/vs/repl/eval.vs" "src/vs/repl/session.vs"]))))

(deftest the-vocabulary-is-not-behind-the-compiler
  (let [rows (written #"\"((?:rt-|prog-)[^\"\s]+)\"") served (served)]
    (is (< 100 (count rows)) "the compiler's rows were read")
    (is (< 100 (count served)) "the vocabulary was read")
    (is (= [] (vec (remove (fn [n] (or (served n) (unserved n))) rows)))
        "a lowering writes these and the evaluator cannot resolve them: src/repl/gen-vocab.py ANALYZER_EMITTED, then run it")))

(deftest the-list-of-unserved-names-is-current
  (let [served (served) all (written #"\"([^\"\s]+)\"")]
    (is (< 20 (count unserved)) "the list was read")
    (is (= [] (vec (filter served (sort (keys unserved))))) "served now: drop the line")
    (is (= [] (vec (remove all (sort (keys unserved))))) "no lowering writes these any more: drop the line")
    (is (= [] (vec (filter (fn [n] (str/blank? (unserved n))) (sort (keys unserved))))) "a line without its reason")))
