;; gaps: L04-R6 · constraints: L04 round 6
;; vs-test-timeout: 300
(ns l04-watch-write-keeps-held-versions-test
  "L04 round 6 -- a WATCHED write retires like an unwatched one, and it must not take cover from a version the program
   holds. The retire frees what the replaced version no longer shares with the new one, keeping what the atom's escape
   MARK reaches: one mark covers every version handed out before it because the line between them evolved by path copy
   (retire.vs, WHAT ESCAPED -- true only while the mark never moves past the version being retired). Round 4 (C10) let a
   watched atom retire and left the two writes that moved the mark to the NEW version before that retire: the watch
   protocol's `new` mark and $aretire's `amark_now`. So the first watched write after a hand-out freed what the held
   version shared with the replaced one -- a use-after-free the oracle (retire_oracle_seeds_watch_test.vs seed 200) read as
   held versions that no longer matched after churn, and trapped on at the next write that walked a freed node
   (`unreachable` in retire.vs rt_node_diff's unknown-tag arm) once `reset!` re-entered such a version.

   MEASURED on the integrated builder (6387fc254's landing; 1 passed 6 failed): every deftest below but the watch's own
   count reads the held version's keys wrong after the churn. Its re-entry twin
   (l04_watch_write_reentry_test.vs) walks such a version with the next write and trips the run.

   Fix: $aretire no longer moves the mark before the diff; the protocol retires BEFORE it notifies and marks only what the
   caller holds (core.vs prog-h-state-aset / commit-loop!), after the retire and before the watches run."
  (:require [clojure.test :refer [deftest is testing]]))

(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [] (tmap 24 (fn [i] i)))
(defn alloc-churn! []
  (dotimes [i 40] (vec (range (inc i))))
  (dotimes [i 32] (assoc (tmap (inc i) (fn [j] (- j))) 0 :y))
  (dotimes [i 50] (str "churn-" i "-" (* i 7919)))
  0)
(defn settle! [a]
  ;; the watches off, then the oracle's finish: 2,000 statement swaps (each one sweeps) and a churn of fresh allocations
  (dotimes [i 2000] (swap! a assoc (mod i 8) 1))
  (js/kr.retire_sweep)
  (alloc-churn!)
  0)
(defn whole? [v n] (every? (fn [k] (= k (get v k :absent))) (range n)))

(deftest a-watched-write-keeps-a-version-the-program-holds
  (testing "a deref'd version is the mark; a watched write over it must not free what it shares with the replaced version"
    (let [a (atom (table))
          h @a]
      (add-watch a :w (fn [_ _ _ _] nil))
      (swap! a assoc 3 :x)
      (swap! a assoc 4 :y)
      (swap! a assoc 20 :z)
      (remove-watch a :w)
      (settle! a)
      (is (whole? h 24) "the held version reads every key it had"))))

(deftest a-watch-that-derefs-keeps-the-held-version
  (testing "a watch that derefs the atom moves the mark to the new version INSIDE the write: the retire it follows must already be done"
    (let [a (atom (table))
          h @a
          seen (volatile! 0)]
      (add-watch a :w (fn [_ r _ _] (vswap! seen + (count @r))))
      (swap! a assoc 3 :x)
      (swap! a assoc 4 :y)
      (swap! a assoc 20 :z)
      (remove-watch a :w)
      (settle! a)
      (is (= 72 @seen) "the watch ran three times")
      (is (whole? h 24) "the held version reads every key it had"))))

(deftest a-watch-that-writes-keeps-the-held-version
  (testing "a watch that writes the atom again (a nested write over the new version) must not displace the mark either"
    (let [a (atom (table))
          h @a]
      (add-watch a :w (fn [_ r _ n] (when (odd? (get n 0)) (swap! r update 0 inc)) nil))
      (swap! a assoc 3 :x)
      (swap! a update 0 inc)
      (swap! a assoc 4 :y)
      (swap! a update 0 inc)
      (swap! a assoc 20 :z)
      (remove-watch a :w)
      (is (= 4 (get @a 0)) "the watch's own writes landed (key 0: 0, +1 +1, +1 +1)")
      (settle! a)
      (is (every? (fn [k] (= k (get h k :absent))) (range 24)) "the held version reads every key it had"))))

(deftest a-value-the-caller-holds-survives-a-nested-write
  (testing "reset! installs the caller's value; a watch's write over it must not free it from under the caller"
    (let [a (atom (table))
          v (tmap 24 (fn [i] i))]
      (add-watch a :w (fn [_ r _ n] (when (= 0 (get n 0)) (swap! r update 0 inc)) nil))
      (reset! a v)
      (swap! a assoc 5 :q)
      (remove-watch a :w)
      (settle! a)
      (is (whole? v 24) "the value the caller handed reset! reads every key it had"))))
