;; win_gate_test.vs — THE WINDOW GATE (program_runtime.vs $store_bump; scaling-solutions-design.md §4.4; ruled 2026-12-22):
;; a store advances the write-window clock only while a statement swap! has its window open. The clock's rows answer raw
;; machine words (rt-win-open, rt-win-q1, rt-win-q2: a raw 0 reads as nil, a small one as no value a program may print),
;; so they are only handed on, to the row that reads them and answers a boolean: rt-win-fresh? is true for an owned blob
;; made since the window opened when no store has advanced the clock since. An OWNED blob is a string past one bitmap class
;; (10,216 B) and under the multi-region tier (960 KB; retire.vs rt_owned_blob), so every big string here is 20,000 bytes:
;; at 5,000 the row answers true whatever the clock did. With VS_U1_OFF=wingate (every store advances the clock) the
;; `quiet?` assertions fail, which is how these were checked to see the gate.
(ns win-gate-test
  (:require [clojure.test :refer [deftest is]]))

(defn- big [c] (apply str (repeat 20000 c)))

;; did (f) advance the clock? A window opened and closed at once, a big string made, then f.
(defn- quiet? [f]
  (let [q0 (vs.core/rt-win-open) q1 (vs.core/rt-win-q1) q2 (vs.core/rt-win-q2)]
    (vs.core/rt-win-close)
    (let [s (big "q")]
      (f)
      (let [r (vs.core/rt-win-fresh? s q0 q1 q2)]
        (and (= 20000 (count s)) r)))))

(deftest a-store-outside-any-window-leaves-the-clock-alone
  (let [a (atom 0) v (volatile! 0)]
    (is (quiet? (fn [] nil)))
    (is (quiet? (fn [] (dotimes [i 100] (reset! a i) (vreset! v i) (swap! a + 1) (swap! a inc)))))
    (is (= 101 @a))))

(deftest a-store-inside-a-window-advances-it
  (let [a (atom 0)]
    (is (not (quiet? (fn [] (vs.core/rt-win-open) (reset! a 1) (vs.core/rt-win-close)))))
    (is (quiet? (fn [] (reset! a 2))) "the window closed")))

;; a close with none open must not take the count below 0: the next window would be silent
(deftest a-close-with-no-window-open-is-nothing
  (let [a (atom 0)]
    (vs.core/rt-win-close)
    (vs.core/rt-win-close)
    (is (not (quiet? (fn [] (vs.core/rt-win-open) (reset! a 1) (vs.core/rt-win-close)))))))

(deftest a-statement-swap-closes-its-window
  (let [a (atom {}) b (atom 0)]
    (dotimes [i 50] (swap! a assoc :k (str "a string long enough to be a big one, " i)))
    (dotimes [i 50] (swap! a assoc-in [:n :m] i))
    (let [f (fn [m k v] (assoc m k v))] (dotimes [i 50] (swap! a f :f i)))
    (is (quiet? (fn [] (reset! b 1))) "no window was left open")
    (is (= {:k "a string long enough to be a big one, 49" :n {:m 49} :f 49} @a))))

;; the hazard the window exists for: a big string the swap was handed, held by the program too, survives the versions
;; that drop it — and one kept by a store made inside the window does
(deftest a-big-string-the-program-holds-survives-the-swaps-that-drop-it
  (let [a (atom {}) big (apply str (repeat 20000 "x")) keep (atom nil)]
    (swap! a assoc :s big)
    (swap! a assoc :s "gone")
    (is (= 20000 (count big)))
    (is (= big (apply str (repeat 20000 "x"))))
    (swap! a assoc :s (reset! keep (apply str (repeat 20000 "y"))))
    (dotimes [i 20] (swap! a assoc :s (apply str (repeat 20000 (str (mod i 10))))))
    (is (= @keep (apply str (repeat 20000 "y"))))))

;; an operand that throws leaves the window open: from there every store advances the clock, and swaps stay right
(deftest an-operand-that-throws-only-costs-the-gate
  (let [a (atom {:n 0})]
    (is (= :caught (try (swap! a assoc :n (/ 1 0)) (catch ArithmeticException e :caught))))
    (dotimes [i 10] (swap! a assoc :n i))
    (is (= {:n 9} @a))))

;; a swap fn bound to a local: the site cannot name it, the entry reads the fn's own name
(deftest a-known-fn-through-a-local
  (let [a (atom []) f conj big (apply str (repeat 20000 "z"))]
    (swap! a f big)
    (swap! a (fn [_] []))
    (is (= 20000 (count big)))
    (is (= [] @a))))
