(ns frame-setter-once-test
  "Each frame setter evaluates its block operand exactly once (defect sweep F26, FIXES-sf3-f21.md §F26). jit_wasm.vs
   `w5-emit-uni-call` lowered the block operand of frame-set-slot-int / -offset / -string and of set-init twice — once
   for the address, once more for the setter's answer — so a CALL there ran twice and the setter answered the SECOND
   block, whose slot was never written (measured on the committed builder: `(frame-set-slot-int (blk) 0 9)` ran `blk`
   twice and read back 1). The block is now lowered once and held under the address. Pinned by execution: the block
   operand is a call that counts itself; it runs once, the slot holds what was written, and the setter answers that
   block — through a local, the answer is the local's own block, as it was before the fix."
  (:require [clojure.test :refer [deftest is testing]]))

(def TK 0x46323654)                     ;; 'F26T' — a typekey nothing dispatches on
(def calls (atom 0))
(def order (atom []))

(defn- fresh [n] (swap! calls inc) (frame-create TK n))   ;; a new block, counted
(defn- note [k v] (swap! order conj k) v)                 ;; v, its operand position logged

;; a top-level root: framed as its init (the UNI frame over `(fn [] root)`), run at load
(def at-load (do (reset! calls 0)
                 (let [r (frame-set-slot-int (fresh 2) 0 6)] [@calls (frame-slot-int r 0)])))

(defn- int-at [i n] (frame-set-slot-int (fresh 3) i n))   ;; a dynamic index (a param, not a literal)

(deftest frame-set-slot-int-runs-its-block-once
  (testing "a literal index"
    (reset! calls 0)
    (let [r (frame-set-slot-int (fresh 3) 0 9)]
      (is (= 1 @calls))
      (is (= 9 (frame-slot-int r 0)))))
  (testing "a dynamic index"
    (reset! calls 0)
    (let [r (int-at 1 7)]
      (is (= 1 @calls))
      (is (= 7 (frame-slot-int r 1)))))
  (testing "a top-level root"
    (is (= [1 6] at-load))))

(deftest frame-set-slot-offset-runs-its-block-once
  (testing "a block reference"
    (let [inner (frame-create TK 1)]
      (reset! calls 0)
      (let [r (frame-set-slot-offset (fresh 2) 1 inner)]
        (is (= 1 @calls))
        (is (= 2 (frame-count r)))
        (is (= 1 (frame-count (frame-slot-offset r 1)))))))
  (testing "nil is stored as 0 and reads back nil"
    (reset! calls 0)
    (let [r (frame-set-slot-offset (fresh 2) 0 nil)]
      (is (= 1 @calls))
      (is (nil? (frame-slot-offset r 0))))))

(deftest frame-set-slot-string-runs-its-block-once
  (reset! calls 0)
  (let [r (frame-set-slot-string (fresh 3) 2 "f26")]
    (is (= 1 @calls))
    (is (= "f26" (frame-slot-string r 2)))))

(deftest set-init-runs-its-block-once
  ;; set-init stores at b + 32, which is slot 2
  (reset! calls 0)
  (let [r (set-init (fresh 3) 5)]
    (is (= 1 @calls))
    (is (= 5 (frame-slot-int r 2)))))

(deftest a-setter-answers-its-block
  ;; through a local the answer is the local's block — what it was before the fix
  (let [h (frame-create TK 3)]
    (is (= h (frame-set-slot-int h 0 4)))
    (is (= h (frame-set-slot-offset h 1 nil)))
    (is (= h (frame-set-slot-string h 1 "h")))
    (is (= h (set-init h 6)))
    (is (= [4 "h" 6] [(frame-slot-int h 0) (frame-slot-string h 1) (frame-slot-int h 2)]))))

(deftest nested-setters-and-operand-order
  (testing "a setter in a setter's value position: each block once, the outer answers the outer block"
    (reset! calls 0)
    (let [r (frame-set-slot-offset (fresh 2) 0 (frame-set-slot-int (fresh 1) 0 3))]
      (is (= 2 @calls))
      (is (= 2 (frame-count r)))
      (is (= 1 (frame-count (frame-slot-offset r 0))))
      (is (= 3 (frame-slot-int (frame-slot-offset r 0) 0)))))
  (testing "block, index, value — each once, in order"
    (reset! order [])
    (let [r (frame-set-slot-int (note :block (frame-create TK 2)) (note :index 1) (note :value 8))]
      (is (= [:block :index :value] @order))
      (is (= 8 (frame-slot-int r 1))))))
