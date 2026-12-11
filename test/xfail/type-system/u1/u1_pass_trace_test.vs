;; gaps: TS-U1.1
(ns u1-pass-trace-test
  "Unit 1, item 0 (docs/receipts/2026-12-11-type-system-phase0/README.md §2: 'A uniform firing trace for every pass is the
   first item of unit 1'; docs/type-system/U1-types-as-facts.md §2.8, step 1). Every shape pass records `<pass> <ns/def>`
   when it fires. That gives unit 8 a before / after count for each pass it retires. Today only four passes trace, each
   its own way: VS_ESC_TRACE analyzer.vs:5922, VS_F5_TRACE 9384, VS_PAR_TRACE 8613, VS_ROW_TRACE 10380. This file pins:
   - THE UNSHARED CELL firing on q-vol's shape (test/vs/escape_analysis_test.vs:15);
   - nothing firing on a plain defn;
   - nothing recorded when disarmed;
   - the trace changing no analyzed node.
   The pipeline is driven as test/vs/source_loc_test.vs drives it.
   Red today: vs.analyzer has no pass-trace-arm!, pass-trace-take! or pass-fire!."
  (:require [clojure.test :refer [deftest is]]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]))

(def q-vol "(ns t)\n(defn q-vol [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) @v))\n")
(def plain "(ns t)\n(defn plain [a] a)\n")

(defn- analyze-all [s]
  (let [fv (an/form-vec (rd/read-string-all s nil))
        ns (sc/nsc-new nil)]
    (loop [i 0 acc []]
      (if (< i (count fv))
        (recur (inc i) (conj acc (an/vs-analyze (jw/ir-nth fv i) (sc/sc-new) ns nil)))
        acc))))

(defn- fired [s]
  (an/pass-trace-arm! true)
  (an/pass-trace-take!)                ;; empty anything an earlier test left
  (analyze-all s)
  (let [t (an/pass-trace-take!)]
    (an/pass-trace-arm! false)
    t))

(deftest the-unshared-cell-fires-on-q-vol
  (is (some #(= "esc t/q-vol" %) (fired q-vol))))

;; NEGATIVE: a defn no pass rewrites records nothing
(deftest a-plain-defn-fires-nothing
  (is (= [] (fired plain))))

(deftest disarmed-records-nothing
  (an/pass-trace-arm! false)
  (an/pass-trace-take!)
  (analyze-all q-vol)
  (is (= [] (an/pass-trace-take!))))

(deftest the-trace-changes-no-node
  (an/pass-trace-arm! false)
  (let [off (mapv an/ty-anode-shape (analyze-all q-vol))]
    (an/pass-trace-arm! true)
    (let [on (mapv an/ty-anode-shape (analyze-all q-vol))]
      (an/pass-trace-arm! false)
      (an/pass-trace-take!)
      (is (= off on)))))
