(ns big-blocks-flush-test
  "Large blocks a program lets go come back before memory grows by them (docs/memory-model.md, THE TALLY: large blocks ask for
   the flush by their bytes).

   A scope's toss frees what was let go in batches of 1,024 parked blocks. It counted blocks and could not see what they
   held: a long array is parked as its small record, and its 983,040-byte chunk is reached only by the flush. MEASURED on
   the pair 0b0cd587efd67929: 40 calls that each made eighteen arrays of 122,877 longs and let them go grew the memory by
   11,232 pages of 64 KiB, 702 MB; with VS_TALLY_FLUSH_T=1 they grew it by none. A login's key derivation was the finder."
  (:require [clojure.test :refer [deftest is testing]]))

(def ^:private L 122877)                 ;; longs whose data fill the largest block that is given back, 983,040 bytes
(defn- pages [] (vs.core/rt-memory-pages))
(defn- one [i] (let [v (long-array L)] (aset v 0 i) (aget v 0)))
(defn- many [i] (loop [k 0 s 0] (if (< k 18) (recur (+ k 1) (+ s (one i))) s)))
(defn- held [i] (let [v (object-array (mapv (fn [k] (long-array L)) (range 18)))] (count v)))
(defn- text [i] (count (apply str (map (fn [k] (+ i k)) (range 20000)))))      ;; a text of over 100,000 characters: one block of its class

(defn- grown
  "the pages the memory grows by in n calls of f, after the ones before them have taken what they need"
  [f n]
  (dotimes [i 4] (f i))
  (let [a (pages)] (dotimes [i n] (f i)) (- (pages) a)))

(deftest large-blocks-let-go-are-used-again
  ;; each case lets go 40 to 720 MB. What may still grow it is less than one call's worth: 18 MB are 288 pages
  (testing "one array a call" (is (<= (grown one 40) 288)))
  (testing "eighteen arrays a call, one after the other" (is (<= (grown many 40) 288)))
  (testing "eighteen arrays at once, held by one" (is (<= (grown held 40) 288)))
  (testing "a long text a call" (is (<= (grown text 40) 288))))

(deftest a-block-still-held-is-not-given-back
  ;; the flush comes sooner; what a live holder counts keeps its bytes
  (let [keep (mapv (fn [k] (let [v (long-array L)] (aset v 0 k) (aset v (- L 1) (* k 7)) v)) (range 6))]
    (dotimes [i 12] (many i))
    (is (= [0 1 2 3 4 5] (mapv (fn [v] (aget v 0)) keep)))
    (is (= [0 7 14 21 28 35] (mapv (fn [v] (aget v (- L 1))) keep)))))
