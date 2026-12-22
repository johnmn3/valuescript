;; win_gate_test.vs — THE WINDOW GATE (program_runtime.vs $store_bump; scaling-solutions-design.md §4.4; ruled 2026-12-22):
;; a store advances the write-window clock only while a statement swap! has its window open. The clock is read by the row
;; that opens a window (rt-win-open advances it by one and answers its low 16 bits; rt-win-q1 / rt-win-q2 the next 32).
(ns win-gate-test
  (:require [clojure.test :refer [deftest is]]))

;; the clock's store count (it advances by 65,536 a store) as one number, read through a window opened and closed here
(defn- stores []
  (let [_ (vs.core/rt-win-open) q1 (vs.core/rt-win-q1) q2 (vs.core/rt-win-q2)]
    (vs.core/rt-win-close)
    (+ q1 (* 65536 q2))))

(deftest a-store-outside-any-window-leaves-the-clock-alone
  (let [a (atom 0) v (volatile! 0) c0 (stores)]
    (dotimes [i 100] (reset! a i) (vreset! v i) (swap! a + 1) (swap! a inc))
    (is (= c0 (stores)))
    (is (= 100 @a))))

(deftest a-store-inside-a-window-advances-it
  (let [a (atom 0) c0 (stores)]
    (vs.core/rt-win-open)
    (reset! a 1)
    (vs.core/rt-win-close)
    (is (< c0 (stores)))))

(deftest a-statement-swap-closes-its-window
  (let [a (atom {}) b (atom 0)]
    (dotimes [i 50] (swap! a assoc :k (str "a string long enough to be a big one, " i)))
    (dotimes [i 50] (swap! a assoc-in [:n :m] i))
    (let [f (fn [m k v] (assoc m k v))] (dotimes [i 50] (swap! a f :f i)))
    (let [c0 (stores)]
      (reset! b 1)
      (is (= c0 (stores)) "no window was left open"))
    (is (= {:k "a string long enough to be a big one, 49" :n {:m 49} :f 49} @a))))

;; the hazard the window exists for: a big string the swap was handed, held by the program too, survives the versions
;; that drop it — and one kept by a store made inside the window does
(deftest a-big-string-the-program-holds-survives-the-swaps-that-drop-it
  (let [a (atom {}) big (apply str (repeat 5000 "x")) keep (atom nil)]
    (swap! a assoc :s big)
    (swap! a assoc :s "gone")
    (is (= 5000 (count big)))
    (is (= big (apply str (repeat 5000 "x"))))
    (swap! a assoc :s (reset! keep (apply str (repeat 5000 "y"))))
    (dotimes [i 20] (swap! a assoc :s (apply str (repeat 5000 (str (mod i 10))))))
    (is (= @keep (apply str (repeat 5000 "y"))))))

;; an operand that throws leaves the window open: from there every store advances the clock, and swaps stay right
(deftest an-operand-that-throws-only-costs-the-gate
  (let [a (atom {:n 0})]
    (is (= :caught (try (swap! a assoc :n (/ 1 0)) (catch ArithmeticException e :caught))))
    (dotimes [i 10] (swap! a assoc :n i))
    (is (= {:n 9} @a))))

;; a swap fn bound to a local: the site cannot name it, the entry reads the fn's own name
(deftest a-known-fn-through-a-local
  (let [a (atom []) f conj big (apply str (repeat 5000 "z"))]
    (swap! a f big)
    (swap! a (fn [_] []))
    (is (= 5000 (count big)))
    (is (= [] @a))))
