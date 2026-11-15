;; gaps: U2.1-CUT-RED-CARRY U2.1-CUT-RED-CAPTURE · constraints: D2-20 L24/K7
(ns carry-custody-test
  "THE CARRY'S CUSTODY (model-migration U2.1 cut-red, D2-20): kernel tally.vs `tally_keep_set` — a loop's carried value
   that no holder counted (made outside every scope, or noted by an iteration's open log) is kept for the run and its
   carry slot records 0, so neither the next recur nor the carry scope's toss drops it to a free under its raw holders
   (a lazy cell's rest, a thunk's capture, a carrier's cache). Before the guard the carry's hold published such a value
   (count 2 when logged: the holder and the log), the log's close and the next recur's drop took it to 0, and the flush
   freed it while a lazy chain still read it.

   WHAT THIS PINS, honestly: the SHAPE — lazy chains carried through loops, kept heads walked again after allocation
   churn, and a long carrying accumulator loop — with exact values. It does NOT reliably fail on a pair without the
   guard in a run this short: the same shapes read correct on builder 84f500c18547ac32 (2026-10-30, scratch probes
   lz_keep / lz_keep2, 3 / 3 runs each, at larger sizes; the sizes here are cut so the file runs inside the
   runner's 60 s bound). The deterministic red is the emitter's own run:
   docs/port-gap-closure/coordination/data/model-migration/u2.1-cutred/repro.sh / repro-gen2.sh (`lngv` then `xnum_eq` of
   program_runtime.vs, emitted in one process: rc 134 `call stack exhausted` on 84f500c18547ac32, rc 0 in 9 s with the
   carry's hold kept — probe 3). The last deftest's answer is the growth shape the guard's price names (every uncounted
   block a loop carries lives for the run); it asserts the result, not the pages."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- churn
  "allocation churn: n fresh strings, conj'd and counted"
  [n]
  (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc (str "c" i))) (count acc))))

(defn- chain
  "k layers of map over filter on s — each layer a lazy seq whose thunk captures the layer below"
  [s k]
  (loop [s s k k] (if (zero? k) s (recur (map inc (filter some? s)) (dec k)))))

(defn- walk
  "the sum of s, by a loop that carries the remaining seq cell by cell (the carry under test)"
  [s]
  (loop [s s acc 0] (if (seq s) (recur (rest s) (+ acc (first s))) acc)))

;; top level, no unit: the chains below are made outside every test's scope
(def chunked (chain (range 500) 10))
(def unchunked (chain (take 500 (iterate inc 0)) 10))

(deftest top-level-chains-survive-carry-and-churn
  (testing "a kept head walked, churned, walked again"
    (let [a1 (walk chunked) b1 (walk unchunked)]
      (churn 20000)
      (is (= 129750 a1 (walk chunked)))
      (is (= 129750 b1 (walk unchunked)))))
  (testing "a middle cell kept raw, the walk carried through it"
    (let [mid (drop 250 chunked)]
      (churn 20000)
      (is (= 96125 (walk mid)))
      (is (= 96125 (walk (drop 250 unchunked)))))))

(deftest logged-chains-inside-a-let
  ;; made inside the deftest's own let: each layer is minted under an open scope's log, uncounted until a holder takes it
  (let [c (chain (range 300) 10)
        u (chain (take 300 (iterate inc 0)) 10)
        h1 (walk c)
        _ (churn 20000)
        h2 (walk (map identity c))
        _ (churn 20000)
        h3 (walk (filter identity u))]
    (is (= 47850 h1 h2 h3))
    (is (= (first c) 10))
    (is (= (last u) 309))))

(deftest carry-accumulator-loop
  ;; the growth shape the guard's price names: every version of acc is minted inside the iteration's scope, carried
  (let [n 2000
        v (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc i)) acc))]
    (is (= n (count v)))
    (is (= 0 (first v)))
    (is (= (dec n) (peek v)))
    (is (= (quot (* n (dec n)) 2) (reduce + v)))))

(defn- unrealized-chain
  "k layers of (concat (map inc s) (remove nil? [nil i])) over (remove nil? [1 nil 2 …]), returned UNREALIZED: every
   layer is a lazy seq whose thunk closure captures the layer below (closures.vs clo1..clo4 — THE CAPTURES' CUSTODY)"
  [k]
  (loop [i 0 s (remove nil? [1 nil 2 nil 3 4 nil 5])]
    (if (< i k) (recur (inc i) (concat (map inc s) (remove nil? [nil i]))) s)))

(deftest closure-captures-survive-the-producing-frame
  ;; the chain's thunks are minted inside unrealized-chain's frame and its loop's scopes, realized only after that frame
  ;; has returned and churn has run: a capture the closure did not hold would be read freed (repro-gen2.sh K0's shape)
  (let [s (unrealized-chain 40)]
    (churn 20000)
    (is (= 45 (count s)))
    (is (= 1775 (reduce + s)))
    (is (= 41 (first s)))
    (is (= 39 (last s)))
    (churn 20000)
    (is (= 1775 (reduce + (map identity s))))))
