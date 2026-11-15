;; gaps: APF-10 APF-2 · constraints: C11 C6
;;
;; C11: the cost gate is live and honest — m-auto-par-min-size-set validates (a negative, non-numeric or non-finite n
;; throws; VSv1 a8f515179^:src/vs/macros.js:147-157 _setAutoParMinSize) and -get reads back; an auto-par>> whose
;; seed's compile-time size estimate (vector / set / map literal, (range n) / (range a b) literals, (repeat n), (take n
;; …), (vector …), (list …), (vec …): VSv1's _estimateSeedSize, :432-478, "null is contagious — conservative by
;; design") is below the threshold expands to the sequential shape and auto-explain names it; above it, or unknown, to
;; the parallel shape (:1993-2002: "User-typed =>> is unaffected"). The first round's gate fired for vector literals
;; only (its test comment claiming (range 10) fires was false — audit APF-1 test_evidence).
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): auto-par>> is echoed unchanged
;; (R3), and the setter's throw path trips the program (R9c: `RUN-TRIP form 0 ex-info` — macros.vs -throw-err threw
;; js/Error., which a linked program cannot catch; the producer fix is -throw-err throwing a catchable
;; IllegalArgumentException). On chain14's gen1 (L11's rows) the (range 10) case expands parallel (isVector only).
;; Green on a builder carrying L06's macros.vs; then moves to vs/test/vs/auto-parallel/ and
;; dead-cost-gate-atoms-test.vs (the chunk-size pin with the false premise) is deleted with the move. Runtime
;; macroexpand-1 needs the REPL engine, hence ^:vs/repl. The threshold atom the runtime setter writes is the one the
;; REPL engine's macroexpand-1 reads (one holder per name, macros.vs "late-bound through $.$ns"); the premise is the
;; second deftest's own observation.
(ns ^:vs/repl l06-c11-cost-gate-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- tree-contains-sym?
  "true when the symbol s occurs anywhere in the form (exact symbol match)"
  [form s]
  (cond
    (= form s) true
    (coll? form) (boolean (some #(tree-contains-sym? % s) form))
    :else false))

(deftest l06-c11-min-size-setter-contract
  (is (= 1024 (vs.macros/m-auto-par-min-size-get)))
  (vs.macros/m-auto-par-min-size-set 7)
  (is (= 7 (vs.macros/m-auto-par-min-size-get)))
  (is (thrown? Exception (vs.macros/m-auto-par-min-size-set -1)))
  (is (thrown? Exception (vs.macros/m-auto-par-min-size-set "nope")))
  (is (thrown? Exception (vs.macros/m-auto-par-min-size-set (/ 0.0 0.0))))
  (is (= 7 (vs.macros/m-auto-par-min-size-get)) "a refused value leaves the threshold alone")
  (vs.macros/m-auto-par-min-size-set 1024)
  (is (= 1024 (vs.macros/m-auto-par-min-size-get))))

(deftest l06-c11-gate-reads-the-threshold
  (vs.macros/m-auto-par-min-size-set 1024)
  (testing "a (range n) literal below the threshold fuses sequentially — not vector literals only"
    (is (= 'reduce (first (macroexpand-1 '(auto-par>> (range 10) (map inc) (reduce +))))))
    (is (not (tree-contains-sym? (macroexpand-1 '(auto-par>> (range 10) (map inc))) 'pmap-sync)))
    (is (not (tree-contains-sym? (macroexpand-1 '(auto-par>> (range 1000 1500) (map inc))) 'pmap-sync)))
    (is (not (tree-contains-sym? (macroexpand-1 '(auto-par>> (take 10 (range)) (map inc))) 'pmap-sync)))
    (is (not (tree-contains-sym? (macroexpand-1 '(auto-par>> (vec [1 2 3]) (map inc))) 'pmap-sync))))
  (testing "at or above the threshold, and an unknown size, keep the parallel shape"
    (is (tree-contains-sym? (macroexpand-1 '(auto-par>> (range 2048) (map inc))) 'pmap-sync))
    (is (tree-contains-sym? (macroexpand-1 '(auto-par>> (range 1024) (map inc))) 'pmap-sync))
    (is (tree-contains-sym? (macroexpand-1 '(auto-par>> coll (map inc))) 'pmap-sync))
    (is (tree-contains-sym? (macroexpand-1 '(auto-par>> (vec coll) (map inc))) 'pmap-sync)))
  (testing "the gate reads the live threshold"
    (vs.macros/m-auto-par-min-size-set 0)
    (is (tree-contains-sym? (macroexpand-1 '(auto-par>> [1 2 3] (map inc))) 'pmap-sync))
    (vs.macros/m-auto-par-min-size-set 100000)
    (is (not (tree-contains-sym? (macroexpand-1 '(auto-par>> (range 2048) (map inc))) 'pmap-sync)))
    (vs.macros/m-auto-par-min-size-set 1024)))

(deftest l06-c11-explain-names-the-gate
  (is (re-find #"auto-par-min-size" (:vs/warning (meta (auto-explain (auto-par>> [1 2 3] (map inc)))))))
  (is (nil? (:vs/warning (meta (auto-explain (auto-par>> (range 2048) (map inc))))))))
