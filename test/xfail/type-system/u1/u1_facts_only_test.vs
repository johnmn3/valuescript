;; vs-test-timeout: 120
;; gaps: TS-U1.12
(ns u1-facts-only-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.3, §5 byte identity; steps 4, 5): the
   facts are facts only. Inference reads the analyzed tree and writes nothing into it, so the emitter sees the same
   nodes with or without it. The pair-level byte identity is the step 7 / step 8 command in §5 (two mints, VS_TYPES=0
   against the default, compared with cmp). It is not a VS test, because it needs two builds. This file pins the
   in-process half:
   - the analyzed nodes are unchanged by inference;
   - disarmed inference stores nothing;
   - the same source gives the same bytes;
   - the order of independent definitions does not change a summary.
   The pipeline is driven as test/vs/source_loc_test.vs drives it.
   Red today: no ty- function exists in vs.analyzer (grep -c '(defn ty-' src/vs/analyzer.vs is 0)."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]))

(def src
  (str "(ns t)\n"
       "(defn a [x] (if (nil? x) 0 (inc x)))\n"
       "(defn b [m] (:k m))\n"
       "(defn c [] [(a 1) (b {:k 2.5})])\n"
       "(defn d [xs] (loop [s 0 xs xs] (if (seq xs) (recur (+ s (first xs)) (rest xs)) s)))\n"))

(defn- forms [s] (an/form-vec (rd/read-string-all s nil)))

(defn- analyzed [s]                    ;; every root analyzed, the ns context re-threaded at each ns form, as stage 2 does
  (let [fv (forms s)]                  ;; (boot.vs: parse-ns-form at an (ns …) head, the new context for the forms after it)
    (loop [i 0 ns (sc/nsc-new nil) acc []]
      (if (< i (count fv))
        (let [f (jw/ir-nth fv i)
              ns2 (if (an/ty-ns-form? f) (sc/parse-ns-form f) ns)]
          (recur (inc i) ns2 (conj acc [(an/vs-analyze f (sc/sc-new) ns2 nil) ns2])))
        acc))))

(deftest inference-writes-nothing-into-the-tree
  (an/ty-arm! true)
  (doseq [[node ns] (analyzed src)]
    (let [before (an/ty-anode-shape node)]
      (an/ty-infer-root! node ns)
      (is (= before (an/ty-anode-shape node))))))

(deftest disarmed-inference-stores-nothing
  (an/ty-arm! false)
  (let [roots (analyzed (str/replace src "(ns t)" "(ns t-off)"))]
    (doseq [[node ns] roots]
      (is (= 0 (an/ty-infer-root! node ns))))
    (is (nil? (an/ty-summary "t-off/a"))))
  (an/ty-arm! true)
  (let [roots (analyzed (str/replace src "(ns t)" "(ns t-on)"))]
    (doseq [[node ns] roots] (an/ty-infer-root! node ns))
    (is (some? (an/ty-summary "t-on/a")))))

(deftest the-same-source-gives-the-same-bytes
  (is (= (an/ty-infer-src src) (an/ty-infer-src src))))

(deftest order-of-independent-definitions-does-not-matter
  (let [reordered (str "(ns t)\n"
                       "(defn b [m] (:k m))\n"
                       "(defn d [xs] (loop [s 0 xs xs] (if (seq xs) (recur (+ s (first xs)) (rest xs)) s)))\n"
                       "(defn a [x] (if (nil? x) 0 (inc x)))\n"
                       "(defn c [] [(a 1) (b {:k 2.5})])\n")]
    (is (= (into {} (an/ty-infer-src src)) (into {} (an/ty-infer-src reordered))))))
