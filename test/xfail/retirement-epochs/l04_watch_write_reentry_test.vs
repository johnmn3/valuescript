;; gaps: L04-R6 · constraints: L04 round 6
;; vs-test-timeout: 300
(ns l04-watch-write-reentry-test
  "L04 round 6 -- the run-trap twin of l04_watch_write_keeps_held_versions_test.vs. A version the program held across
   watched writes lost the nodes it shared with the replaced version (the mark had moved past it before the retire);
   `reset!` puts it back as the atom's value and the NEXT write's retire walks it as the OLD tree: a freed, reused node
   is not a bitmap or collision node. MEASURED on the integrated builder (6387fc254's landing), the same shape the
   oracle's seed 200 reaches at op 73 (`unreachable` in retire.vs rt_node_diff's unknown-tag arm): this file's run
   throws ClassCastException #object[] at the write (WALLED). It reads whole once the retire runs under the mark the
   write found."
  (:require [clojure.test :refer [deftest is testing]]))

(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [] (tmap 24 (fn [i] i)))
(defn alloc-churn! []
  (dotimes [i 300] (vec (range (inc (mod i 70)))))
  (dotimes [i 300] (str "x" i (apply str (repeat (mod i 40) "y"))))
  (dotimes [i 40] (set (range (inc i))))
  (dotimes [i 32] (assoc (tmap (inc i) (fn [j] (- j))) 0 :y))
  0)
(defn whole? [v n] (every? (fn [k] (= k (get v k :absent))) (range n)))

(deftest a-reset-to-a-held-version-under-a-watch-writes-on
  (testing "re-entering a held version and writing again walks its nodes: they must still be there"
    (let [a (atom (table))
          h @a]
      (add-watch a :w (fn [_ _ _ _] nil))
      (swap! a assoc 3 :x)
      (swap! a assoc 4 :y)
      (swap! a assoc 20 :z)
      (remove-watch a :w)
      (dotimes [i 2000] (swap! a assoc (mod i 8) 1))
      (js/kr.retire_sweep)
      (alloc-churn!)
      (reset! a h)
      (swap! a assoc 1 1)
      (swap! a assoc 2 2)
      (is (whole? @a 24) "the re-entered version reads whole and takes writes"))))
