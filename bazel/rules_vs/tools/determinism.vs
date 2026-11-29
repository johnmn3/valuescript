(ns rvs.determinism-tool
  "determinism.vs run <targets.edn> <src-prefix> <tool-src> <tree_sha.txt> <base> [<emit.edn>]
     every valid order + the worker-protocol pass in THIS process (rvs.determinism/run-all), outputs under <base>/…;
     prints each pass's table digest; with <emit.edn>, writes the agreed table there. Exit 0 iff all passes agree.
   determinism.vs check <a.edn> <b.edn> …
     the cross-process step: tables emitted by separate `run` processes (other bases, other orders) must be
     byte-identical. Prints both digests and any differing entries. Exit 0 iff identical.
   The vs_library determinism proof (IMPL-PLAN §4.1, §4.3). New namespace: no records."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [rvs.determinism :as d]
            [rvs.rule :as rule]
            [rvs.spec-keys :as k]))

(let [[mode & more] (vec *command-line-args*)]
  (case mode
    "run"
    (let [[targets prefix tool pin base emit] more
          ts (rule/vs-targets targets)
          r (d/run-all {:prefix prefix :tool tool :pin pin} base ts)]
      (doseq [p (:passes r)]
        (println (str "determinism: pass " (:name p) " order [" (str/join " " (map :label (:order p))) "] outputs "
                      (count (:outputs (:table p))) " table-sha256 " (:digest p))))
      (doseq [[l key] (:keys (:table (first (:passes r))))] (println (str "  " l " key=" key)))
      (when emit (spit emit (d/table-text (:table (first (:passes r))))))
      (println (str "determinism: " (count (:passes r)) " passes in one process · "
                    (if (:equal? r) "PASS all tables byte-identical" "FAIL tables differ")))
      (when-not (:equal? r)
        (doseq [p (rest (:passes r)) x (d/diff-tables (:table (first (:passes r))) (:table p))]
          (println (str "  " (:name p) " differs: " (pr-str x)))))
      (System/exit (if (:equal? r) 0 1)))
    "check"
    (let [texts (mapv slurp more)
          ds (mapv k/sha texts)]
      (doseq [[p h] (map vector more ds)] (println (str "determinism: " p " table-sha256 " h)))
      (if (apply = texts)
        (do (println (str "determinism: PASS " (count texts) " tables from separate processes byte-identical")) (System/exit 0))
        (do (doseq [t (rest texts) x (d/diff-tables (read-string (first texts)) (read-string t))]
              (println (str "  differs: " (pr-str x))))
            (println "determinism: FAIL tables differ across processes")
            (System/exit 1))))
    (do (println "usage: determinism.vs run <targets.edn> <src-prefix> <tool-src> <tree_sha.txt> <base> [<emit.edn>] | check <a.edn> <b.edn> …")
        (System/exit 2))))
