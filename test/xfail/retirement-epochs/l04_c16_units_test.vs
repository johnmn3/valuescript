;; gaps: RE-14 · constraints: L04/C16
;; vs-test-timeout: 300
(ns l04-c16-units-test
  "L04 C16 (RE-14) -- FAILS TODAY: no reader units exist inside a linked
   program (a program's _start is one call, so without smaller units nothing
   it retires is ever safe to free -- R8: 352 pages grow, nothing freed).
   First red: js/kr.reader_units -- the js/kr spelling of the plan's
   rt-kstat-reader-units hook (program_runtime.vs) -- does not exist
   (RUN-TRIP), and set-timer!/run-loop! are cljs.vs (L15 moves run-loop!
   into the core).

   The boundaries: the end of each top-level form; the end of each task
   run-loop! runs; the end of each request vs.http.server/serve hands a
   handler (L18 C3). A nested unit suspends the enclosing form's
   registration and restores it at its end. PRODUCER STATUS: the corrected
   plan's section 3 names no producer for the unit subsystem and its homes
   (compiler form brackets, cljs.vs run-loop!, alloc birth stamps) are
   outside this work's owned files. This file is
   the contract, landed red-first."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))

(def c16-a (atom (zipmap (range 100) (range 100))))
(def c16-u0 (js/kr.reader_units))
(def c16-c0 (cnt))
(swap! c16-a assoc 0 :changed)
(def c16-c1 (cnt))
(swap! c16-a assoc 1 :changed)
(swap! c16-a assoc 2 :changed)
(swap! c16-a assoc 3 :changed)
(swap! c16-a assoc 4 :changed)
(swap! c16-a assoc 5 :changed)
(swap! c16-a assoc 6 :changed)
(swap! c16-a assoc 7 :changed)
(swap! c16-a assoc 8 :changed)
(swap! c16-a assoc 9 :changed)
(swap! c16-a assoc 10 :changed)
(swap! c16-a assoc 11 :changed)
(swap! c16-a assoc 12 :changed)
(swap! c16-a assoc 13 :changed)
(swap! c16-a assoc 14 :changed)
(swap! c16-a assoc 15 :changed)
(swap! c16-a assoc 16 :changed)
(swap! c16-a assoc 17 :changed)
(swap! c16-a assoc 18 :changed)
(swap! c16-a assoc 19 :changed)
(swap! c16-a assoc 20 :changed)
(swap! c16-a assoc 21 :changed)
(swap! c16-a assoc 22 :changed)
(swap! c16-a assoc 23 :changed)
(swap! c16-a assoc 24 :changed)
(swap! c16-a assoc 25 :changed)
(swap! c16-a assoc 26 :changed)
(swap! c16-a assoc 27 :changed)
(swap! c16-a assoc 28 :changed)
(swap! c16-a assoc 29 :changed)
(swap! c16-a assoc 30 :changed)
(swap! c16-a assoc 31 :changed)
(swap! c16-a assoc 32 :changed)
(swap! c16-a assoc 33 :changed)
(swap! c16-a assoc 34 :changed)
(swap! c16-a assoc 35 :changed)
(swap! c16-a assoc 36 :changed)
(swap! c16-a assoc 37 :changed)
(swap! c16-a assoc 38 :changed)
(swap! c16-a assoc 39 :changed)
(swap! c16-a assoc 40 :changed)
(swap! c16-a assoc 41 :changed)
(swap! c16-a assoc 42 :changed)
(swap! c16-a assoc 43 :changed)
(swap! c16-a assoc 44 :changed)
(swap! c16-a assoc 45 :changed)
(swap! c16-a assoc 46 :changed)
(swap! c16-a assoc 47 :changed)
(swap! c16-a assoc 48 :changed)
(swap! c16-a assoc 49 :changed)

(deftest each-top-level-form-is-a-unit
  (testing "50 top-level forms advance the unit count by 50; the first form's retired blocks are freed by the third form's flush"
    (is (= 50 (- (js/kr.reader_units) c16-u0)) "one reader unit per top-level form")
    (let [r1 (- (nth c16-c1 1) (nth c16-c0 1))
          cF (cnt)]
      (is (pos? r1) "the first form retired blocks")
      (is (= 0 (- (nth cF 2) (nth c16-c0 2))) "nothing freed at retire time (freed-now 0)")
      (is (>= (- (nth cF 3) (nth c16-c0 3)) r1)
          "by the end of the run the first form's blocks are swept (later forms' flushes, margin 2)"))))

(deftest each-task-is-a-unit
  (testing "50 timer tasks advance the unit count by 50"
    (let [a (atom {:x 0})
          u0 (js/kr.reader_units)]
      (dotimes [_ 50] (set-timer! (fn [] (swap! a update :x inc)) 0 false))
      (run-loop!)
      (is (= 50 (- (js/kr.reader_units) u0)))
      (is (= 50 (:x @a))))))

(deftest an-outer-local-survives-the-loop
  (testing "a value the outer form holds in a local across the loop reads whole after it (escape mark / C17 kept-mark)"
    (let [a (atom {:x 0})
          snap @a]
      (dotimes [_ 50] (set-timer! (fn [] (swap! a update :x inc)) 0 false))
      (run-loop!)
      (is (= 0 (:x snap))))))
