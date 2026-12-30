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

;; The ns context is re-threaded at each ns form, as stage 2 does (boot.vs: parse-ns-form at an (ns …) head, the new
;; context for the forms after it) and as u1_facts_only_test's `analyzed` does since ca8fdae0eac. Rewritten 2026-12-18:
;; the helper analyzed every form in one (sc/nsc-new nil) context, whose name is "user" (analyzer_scope.vs nsc-new);
;; vs-ns answers a node and leaves that context as it is, and vs-analyze names the root <the context's name>/<def>, so
;; q-vol's root read user/q-vol where the claim below names t/q-vol. Read from the source, not run. No claim changes.
(defn- analyze-all [s]
  (let [fv (an/form-vec (rd/read-string-all s nil))]
    (loop [i 0 ns (sc/nsc-new nil) acc []]
      (if (< i (count fv))
        (let [f (jw/ir-nth fv i)
              ns2 (if (an/ty-ns-form? f) (sc/parse-ns-form f) ns)]
          (recur (inc i) ns2 (conj acc (an/vs-analyze f (sc/sc-new) ns2 nil))))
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
