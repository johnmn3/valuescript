;; gaps: RE-14 · constraints: L04/C17
;; vs-test-timeout: 300
(ns l04-c17-unit-reclaim-test
  "L04 C17 (RE-14) -- FAILS TODAY: nothing but an atom's replaced nodes is
   ever freed (architecture.md:73); the Veil page traps at keystroke 26/1.
   First red: js/kr.unit_reclaimed -- the js/kr spelling of the plan's
   rt-kstat-unit-reclaimed hook -- does not exist (RUN-TRIP).

   The rule: at a unit's end, blocks born in the unit that no root reaches
   (the atoms it swapped, the vars it defined, its result, the callbacks
   and futures it scheduled, the mutable cells it wrote) go on C1's retired
   list stamped with the unit's epoch; blocks born before the unit that a
   newly written root reaches are marked kept. Values are immutable, so a
   pre-unit block can never point at a unit-born block: the scan starts at
   the unit's writes and stops at any pre-unit block.

   The plan names get-slab-census for the in-use bytes; that row is
   platform-only (core.vs:1095 -- a host js/V export, absent hostless), so
   this file measures js/kr.memory_pages, the same quantity R8 measured.
   PRODUCER STATUS: no producer section in the corrected plan's section 3;
   birth stamps exist only for class 15 today (alloc.vs DESC_BIRTH_LO/HI)
   and the all-class stamp cell is L02-registry business -- blocked,
   documented at the time. Contract landed red-first."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest render-garbage-is-reclaimed
  (testing "10,000 tasks each dropping a 1,000-element render: in-use pages after task 10,000 are at most twice after task 100"
    (let [state (atom {:n 0})
          task (fn [] (let [render (vec (map (fn [i] {:i i :s (str i)}) (range 1000)))]
                        (count render)
                        (swap! state update :n inc)))
          p100 (volatile! 0)]
      (dotimes [i 100] (set-timer! task 0 false))
      (run-loop!)
      (vreset! p100 (js/kr.memory_pages))
      (dotimes [_ 9900] (set-timer! task 0 false))
      (run-loop!)
      (is (= 10000 (:n @state)) "every task ran")
      (is (pos? (js/kr.unit_reclaimed)) "the unit scan reclaimed blocks")
      (is (<= (js/kr.memory_pages) (* 2 @p100))
          "dropped renders do not accumulate: in-use pages stay within 2x"))))

(deftest what-a-task-stores-survives
  (testing "a task stores a fresh vector in an atom and another in a volatile; after 100 more tasks both read whole"
    (let [a (atom nil)
          v (volatile! nil)
          keep-v (vec (range 500))]
      (set-timer! (fn [] (reset! a keep-v) (vreset! v (vec (range 500 1000)))) 0 false)
      (dotimes [_ 100] (set-timer! (fn [] (vec (range 100))) 0 false))
      (run-loop!)
      (is (= keep-v @a))
      (is (= (vec (range 500 1000)) @v)))))

(deftest a-closure-keeps-its-captures
  (testing "a timer callback captures a fresh map; it runs 10 tasks later and reads it whole"
    (let [seen (volatile! nil)
          m {:deep {:vec (vec (range 200))}}]
      (set-timer! (fn [] (vreset! seen (get-in m [:deep :vec 199]))) 0 false)
      (dotimes [_ 10] (set-timer! (fn [] (vec (range 50))) 0 false))
      (run-loop!)
      (is (= 199 @seen)))))
