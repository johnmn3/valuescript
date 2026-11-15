;; vs-test-timeout: 600
;; r19_anode_aux_table_test.vs — the pin for census R19 (model-migration P1; Act 10 lane claude/mm-a10-r19, D10-1):
;; the ANODE aux side table (slab-header cell 504) is a set-once handle to a tally atom whose value is a persistent
;; kernel HAMT keyed by the ANODE offset; every file ($setprop → $aux_put) is a swap that reads the node's map from
;; the atom's current value and builds the new one inside the swap. The surface that drives it: analyzing a def runs
;; the analyzer's vs-with-loc → set-property (analyzer.vs:513-515, 5178-5179) → the program runtime's $setprop.
;;
;; Two drivers: this file's own top-level defns (one analysis per form, on main), and two tasks that each eval their
;; own defns at once behind a gate — on two workers under the mesh, inline on main under `vs test`:
;;   vs test r19_anode_aux_table
;;   vs mesh vs/test/vs/r19_anode_aux_table_test.vs --workers 2
;; A lost file, a crossed entry or a freed table block breaks a def's compile or its answer.
;; LIMIT, stated: in the wasm pipeline the table's only reader is $hgstructp (program_runtime.vs, `structPath` on an
;; ANODE); no corpus form reads it back through the surface, so this pin sees a corrupted table only through a
;; crash or a wrong def, never through a wrong aux value.
(ns ^{:vs/repl true} r19-anode-aux-table-test
  "R19: the ANODE aux table is an atom; files from two workers at once lose nothing."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread :refer [thread-future thread-join]]))

(defn w0 [] 0)  (defn w1 [] 1)  (defn w2 [] 2)  (defn w3 [] 3)  (defn w4 [] 4)
(defn w5 [] 5)  (defn w6 [] 6)  (defn w7 [] 7)  (defn w8 [] 8)  (defn w9 [] 9)

(deftest file-level-defs-filed
  (testing "every top-level defn (each analysis filed its aux map) resolves and answers its own constant"
    (is (= (range 10) [(w0) (w1) (w2) (w3) (w4) (w5) (w6) (w7) (w8) (w9)]))))

(defn spin-until [gate w]
  (loop [s 0] (if (and (< @gate w) (< s 100000000)) (recur (inc s)) s)))

;; read back through the REPL that defined it (a var the REPL's eval made is the REPL's: compiled `resolve` does not see
;; it — MEASURED, the first run of this file read 2 failed on exactly the two read-backs that used it)
(defn answers? [tag i]
  (= i (try (eval (read-string (str "(r19-" tag "-" i ")"))) (catch :default e [:threw (ex-message e)]))))

(defn eval-own! [tag n]
  (mapv (fn [i] (eval (read-string (str "(defn r19-" tag "-" i " [] " i ")")))) (range n))
  (every? (fn [i] (answers? tag i)) (range n)))

;; both tasks are inside the gate before either analyzes, so under the mesh the two analyses file at once.
;; The closures live in eval-own!, not here: a defn that calls spin-until as a statement and then makes a closure over
;; a param walls at compile on pair ee761ffad561d490 (vs.jit-wasm/emit-gap; a pre-existing emitter defect, reported
;; with its 2-form repro on D10-1's GATE)
(defn def-own! [tag n gate w]
  (swap! gate inc)
  (spin-until gate w)
  (eval-own! tag n))

(deftest two-workers-file-at-once
  (testing "two tasks each eval 25 defns at once; every one resolves and answers, none lost or crossed"
    (let [n 25
          w (if (vs.thread/mesh-active?) 2 0)
          gate (atom 0)
          futs (mapv (fn [t] (thread-future (fn [] (def-own! t n gate w)))) ["a" "b"])]
      (is (= [true true] (mapv thread-join futs)))
      (is (every? (fn [t] (every? (fn [i] (answers? t i)) (range n))) ["a" "b"])))))
