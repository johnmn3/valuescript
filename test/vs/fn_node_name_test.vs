(ns fn-node-name-test
  "An analyzed fn keeps the name and the zone it was given, whatever becomes of the form it was read from.

   The kernel finishes a one-arity fn's node after making it: it writes the name into slot 7 and the zone, the value of
   the name's metadata, into slot 8 (program_runtime.vs $afnfin). Both were written without a hold, so the node named
   blocks that belonged to the form alone. MEASURED on the pair 0b0cd587efd67929 through the REPL's session: a closure
   that took such a name as its own gave back a count nobody had taken, `(for [x [1 2] y [3 4]] [x y])` five of them, and
   a deftype line answered \"Cannot destructure: (2 0)\" because a live block had been freed under its owner."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.jit-wasm :as jw]
            [vs.memstat :as mem]
            [vs.reader :as rd]))

(defn- node-of
  "the analyzed node of the one form in text; the form itself is let go"
  [text]
  (an/vs-analyze (jw/ir-nth (an/form-vec (rd/read-string-all text nil)) 0) (sc/sc-new) (sc/nsc-new nil) nil))

(defn- wrong-counts [] (nth (:counters (mem/tally)) 6))

(def ^:private kept (atom []))
(defn- churn
  "many short texts, each a block of the sizes a name and a zone take"
  [i]
  (let [v (mapv (fn [k] (str "other-text-" i "-" k)) (range 400))] (reset! kept v) (count v)))

(deftest a-fn-node-names-its-fn-after-the-form-is-gone
  (doseq [i (range 6)]
    (let [nm (str "chosen-name-" i)
          n (node-of (str "(fn* " nm " [x] x)"))]
      (dotimes [k 5] (churn (+ (* 100 i) k)))
      (is (= "fn" (.-op n)))
      (is (= nm (.-name n))))))

(deftest reading-the-name-takes-no-count-that-was-not-given
  (let [before (wrong-counts)
        ns (mapv (fn [i] (node-of (str "(fn* reader-of-names-" i " [x] x)"))) (range 6))]
    (dotimes [k 5] (churn k))
    (is (= (mapv (fn [i] (str "reader-of-names-" i)) (range 6)) (mapv (fn [n] (let [s (.-name n)] (fn [] s) s)) ns)))
    (reset! kept [])
    (churn 1000)
    (is (= before (wrong-counts)))))
