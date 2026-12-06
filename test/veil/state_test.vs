(ns veil.state-test
  "Phase 2 gate tests for veil.selection + veil.state." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]))

;; ═══════════════════════════════════════════════════════════════════
;; SelectionRange (T-2-01 to T-2-05)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-2-01-cursor
  (let [r (sel/sel-range 5)]
    (is (= 5 (:from r)))
    (is (= 5 (:to r)))
    (is (sel/range-empty? r) "cursor should be empty")))

(deftest t-2-02-forward-range
  (let [r (sel/sel-range 3 7)]
    (is (= 3 (:from r)))
    (is (= 7 (:to r)))
    (is (= 3 (sel/range-anchor r)))
    (is (= 7 (sel/range-head r)))))

(deftest t-2-03-inverted-range
  (let [r (sel/sel-range 7 3)]
    (is (= 3 (:from r)) "from is always the smaller")
    (is (= 7 (:to r)) "to is always the larger")
    (is (= 7 (sel/range-anchor r)) "anchor is where selection started")
    (is (= 3 (sel/range-head r)) "head is where cursor is")))

(deftest t-2-04-map-cursor-through-insertion
  (let [r  (sel/sel-range 5)
        ch (cs/simple-change 10 3 3 "XX")]  ;; insert 2 chars at pos 3
    ;; Cursor at 5 should shift right by 2
    (let [mapped (sel/range-map r ch)]
      (is (= 7 (:from mapped))))))

(deftest t-2-05-map-range-through-deletion
  (let [r  (sel/sel-range 2 8)
        ch (cs/simple-change 10 4 6 "")]  ;; delete 2 chars at pos 4-6
    (let [mapped (sel/range-map r ch)]
      ;; Range [2,8) after deleting [4,6): from stays 2, to shrinks to 6
      (is (= 2 (:from mapped)))
      (is (= 6 (:to mapped))))))

;; ═══════════════════════════════════════════════════════════════════
;; EditorSelection (T-2-06 to T-2-10)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-2-06-single-cursor
  (let [s (sel/cursor 5)]
    (is (= 1 (count (:ranges s))))
    (is (= 0 (:main-index s)))
    (is (= 5 (:from (sel/selection-main s))))))

(deftest t-2-07-multiple-cursors-sorted
  (let [s (sel/editor-selection [(sel/sel-range 10) (sel/sel-range 3) (sel/sel-range 7)])]
    ;; Should be sorted by position
    (is (= 3 (:from (nth (:ranges s) 0))))
    (is (= 7 (:from (nth (:ranges s) 1))))
    (is (= 10 (:from (nth (:ranges s) 2))))))

(deftest t-2-08-overlapping-ranges-merged
  (let [s (sel/editor-selection [(sel/sel-range 2 6) (sel/sel-range 4 8)])]
    ;; Overlapping [2,6) and [4,8) should merge to [2,8)
    (is (= 1 (count (:ranges s))))
    (is (= 2 (:from (nth (:ranges s) 0))))
    (is (= 8 (:to (nth (:ranges s) 0))))))

(deftest t-2-09-main-preserved
  (let [s (sel/editor-selection [(sel/sel-range 10) (sel/sel-range 3)] 1)]
    ;; Main was index 1 (pos 3) — after sort, pos 3 is first
    (is (some? (:main-index s)))))

(deftest t-2-10-selection-map
  (let [s  (sel/editor-selection [(sel/sel-range 2) (sel/sel-range 8)])
        ch (cs/simple-change 10 5 5 "XX")]
    (let [mapped (sel/selection-map s ch)]
      ;; Cursor at 2 unaffected, cursor at 8 shifts to 10
      (is (= 2 (:from (nth (:ranges mapped) 0))))
      (is (= 10 (:from (nth (:ranges mapped) 1)))))))

;; ═══════════════════════════════════════════════════════════════════
;; EditorState (T-2-11 to T-2-16)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-2-11-create-from-string
  (let [s (st/create-state "hello")]
    (is (= "hello" (t/text->string (st/state-doc s))))
    (is (= 0 (:from (sel/selection-main (st/state-selection s)))))))

(deftest t-2-12-create-from-text
  (let [doc (t/text-from-string "hello world")
        s   (st/create-state doc)]
    (is (= "hello world" (t/text->string (st/state-doc s))))))

(deftest t-2-13-state-immutable
  (let [s1 (st/create-state "hello")
        s2 (st/dispatch s1 {:from 5 :insert " world"})]
    ;; s1 unchanged
    (is (= "hello" (t/text->string (st/state-doc s1))))
    ;; s2 has the edit
    (is (= "hello world" (t/text->string (st/state-doc s2))))))

(deftest t-2-14-dispatch-with-insertion
  (let [s1 (st/create-state "hello")
        s2 (st/dispatch s1 {:from 5 :insert " world"})]
    (is (= "hello world" (t/text->string (st/state-doc s2))))
    ;; Selection should map through the change
    (is (some? (st/state-selection s2)))))

(deftest t-2-15-dispatch-with-explicit-selection
  (let [s1 (st/create-state "hello")
        s2 (st/dispatch s1 {:changes {:from 5 :insert " world"}
                            :selection (sel/cursor 11)})]
    (is (= "hello world" (t/text->string (st/state-doc s2))))
    (is (= 11 (:from (sel/selection-main (st/state-selection s2)))))))

(deftest t-2-16-chained-dispatches
  (let [s1 (st/create-state "")
        s2 (st/dispatch s1 {:from 0 :insert "hello"})
        s3 (st/dispatch s2 {:from 5 :insert " world"})]
    (is (= "hello world" (t/text->string (st/state-doc s3))))))

;; ═══════════════════════════════════════════════════════════════════
;; Transaction (T-2-17 to T-2-20)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-2-17-transaction-has-start-state
  (let [s  (st/create-state "hello")
        tr (st/update-state s {:from 5 :insert " world"})]
    (is (= s (:start-state tr)))))

(deftest t-2-18-transaction-has-changes
  (let [s  (st/create-state "hello")
        tr (st/update-state s {:from 5 :insert " world"})]
    (is (some? (:changes tr)))
    (is (= 5 (:old-length (:changes tr))))
    (is (= 11 (:new-length (:changes tr))))))

(deftest t-2-19-transaction-state-derived
  (let [s  (st/create-state "hello")
        tr (st/update-state s {:from 5 :insert " world"})
        s2 (st/transaction-state tr)]
    (is (= "hello world" (t/text->string (st/state-doc s2))))))

(deftest t-2-20-empty-dispatch-preserves
  (let [s1 (st/create-state "hello")
        s2 (st/dispatch s1)]
    (is (= "hello" (t/text->string (st/state-doc s2))))))
