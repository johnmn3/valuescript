(ns vs.tool.check-lpy-determinism
  "check-lpy-determinism --proof <edn> | --tables <a> <b>
   The lpy determinism gate (W4-B). Reads a proof map or two digest tables
   and exits 0 only when the unit digests are equal. Does not spawn wasmtime
   (the wasmtime leg has no proc host); collection of a fresh proof is done
   by running the sister payload (lpy_compile.py inside python.wasm) twice
   and handing the tables to this tool. Exit 0 on DETERMINISM OK, 1 otherwise."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.check-lpy-determinism :as det]))

(defn- fail [msg]
  (println (str "check-lpy-determinism: FAIL " msg))
  1)

(defn- ok [digest]
  (println (str "check-lpy-determinism: DETERMINISM OK " digest))
  0)

(defn run
  [args]
  (cond
    (and (= (first args) "--proof") (= (count args) 2))
    (let [p (vs.core/read-string (slurp (second args)))]
      (if (det/proof-ok? p)
        (ok (:unit-digest-a p))
        (fail (str "proof not equal: " (pr-str (select-keys p [:equal :unit-digest-a :unit-digest-b]))))))
    (and (= (first args) "--tables") (= (count args) 3))
    (let [a (det/parse-digest-table (slurp (nth args 1)))
          b (det/parse-digest-table (slurp (nth args 2)))]
      (if (det/digest-tables-equal? a b)
        (ok (:unit a))
        (fail (str "tables differ: " (:unit a) " vs " (:unit b)))))
    :else
    (fail "usage: check-lpy-determinism --proof <edn> | --tables <a.txt> <b.txt>")))

(System/exit (run (vec *command-line-args*)))
