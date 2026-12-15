(ns veil.commands-test
  "Phase 8 gate tests for veil.commands — editing + history." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.facet :as fac]
            [veil.rangeset :as rs]
            [veil.heightmap :as hm]
            [veil.view :as v]
            [veil.commands :as cmd]))

;; ── Helpers ────────────────────────────────────────────────────────

(defn make-view [text]
  (v/create-view (st/create-state text)))

(defn view-text [view]
  (t/text->string (:doc (v/view-state view))))

(defn view-cursor-pos [view]
  (:from (sel/selection-main (:selection (v/view-state view)))))

;; ═══════════════════════════════════════════════════════════════════
;; Cursor Movement (T-8-01 to T-8-06)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-8-01-char-left
  (let [view (-> (make-view "hello")
                 (v/view-dispatch {:selection (sel/cursor 3)})
                 (cmd/cursor-char-left))]
    (is (= 2 (view-cursor-pos view)))))

(deftest t-8-02-char-right
  (let [view (-> (make-view "hello")
                 (v/view-dispatch {:selection (sel/cursor 2)})
                 (cmd/cursor-char-right))]
    (is (= 3 (view-cursor-pos view)))))

(deftest t-8-03-char-left-at-start
  (let [view (cmd/cursor-char-left (make-view "hello"))]
    (is (= 0 (view-cursor-pos view)) "can't go before 0")))

(deftest t-8-04-char-right-at-end
  (let [view (-> (make-view "hello")
                 (v/view-dispatch {:selection (sel/cursor 5)})
                 (cmd/cursor-char-right))]
    (is (= 5 (view-cursor-pos view)) "can't go past end")))

(deftest t-8-05-line-start
  (let [view (-> (make-view "hello\nworld")
                 (v/view-dispatch {:selection (sel/cursor 9)})
                 (cmd/cursor-line-start))]
    (is (= 6 (view-cursor-pos view)))))

(deftest t-8-06-line-end
  (let [view (-> (make-view "hello\nworld")
                 (v/view-dispatch {:selection (sel/cursor 7)})
                 (cmd/cursor-line-end))]
    (is (= 11 (view-cursor-pos view)))))

;; ═══════════════════════════════════════════════════════════════════
;; Editing Commands (T-8-07 to T-8-12)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-8-07-insert
  (let [view (-> (make-view "hllo")
                 (v/view-dispatch {:selection (sel/cursor 1)})
                 (cmd/insert-text "e"))]
    (is (= "hello" (view-text view)))))

(deftest t-8-08-backspace
  (let [view (-> (make-view "hello")
                 (v/view-dispatch {:selection (sel/cursor 3)})
                 (cmd/delete-char-backward))]
    (is (= "helo" (view-text view)))))

(deftest t-8-09-delete-forward
  (let [view (-> (make-view "hello")
                 (v/view-dispatch {:selection (sel/cursor 2)})
                 (cmd/delete-char-forward))]
    (is (= "helo" (view-text view)))))

(deftest t-8-10-delete-selection
  (let [view (-> (make-view "hello world")
                 (v/view-dispatch {:selection (sel/editor-selection [(sel/sel-range 5 11)])})
                 (cmd/delete-char-backward))]
    (is (= "hello" (view-text view)))))

(deftest t-8-11-insert-newline
  (let [view (-> (make-view "hello")
                 (v/view-dispatch {:selection (sel/cursor 5)})
                 (cmd/insert-newline))]
    (is (= "hello\n" (view-text view)))))

(deftest t-8-12-insert-replaces-selection
  (let [view1 (make-view "hello world")
        view2 (v/view-dispatch view1 {:selection (sel/editor-selection [(sel/sel-range 6 11)])})
        main (sel/selection-main (:selection (v/view-state view2)))
        view3 (v/view-dispatch view2 {:from (:from main) :to (:to main) :insert "earth"})]
    (is (= "hello earth" (view-text view3)))))

;; ═══════════════════════════════════════════════════════════════════
;; History (T-8-13 to T-8-20)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-8-13-empty-history
  (let [h (cmd/empty-history)]
    (is (not (cmd/can-undo? h)))
    (is (not (cmd/can-redo? h)))))

(deftest t-8-14-push-enables-undo
  (let [doc (t/text-from-string "hello")
        ch (cs/simple-change 5 5 5 " world")
        inv (cs/invert ch doc)
        h (cmd/history-push (cmd/empty-history) ch inv 1000)]
    (is (cmd/can-undo? h))
    (is (not (cmd/can-redo? h)))))

(deftest t-8-15-undo-enables-redo
  (let [doc (t/text-from-string "hello")
        ch (cs/simple-change 5 5 5 "!")
        inv (cs/invert ch doc)
        h1 (cmd/history-push (cmd/empty-history) ch inv 1000)
        [h2 inverse] (cmd/history-undo h1)]
    (is (not (cmd/can-undo? h2)))
    (is (cmd/can-redo? h2))))

(deftest t-8-16-undo-returns-inverse
  (let [doc (t/text-from-string "hello")
        ch (cs/simple-change 5 5 5 "!")
        inv (cs/invert ch doc)
        h (cmd/history-push (cmd/empty-history) ch inv 1000)
        [h2 inverse] (cmd/history-undo h)]
    (is (some? inverse))))

(deftest t-8-17-redo-returns-changes
  (let [doc (t/text-from-string "hello")
        ch (cs/simple-change 5 5 5 "!")
        inv (cs/invert ch doc)
        h (cmd/history-push (cmd/empty-history) ch inv 1000)
        [h2 _] (cmd/history-undo h)
        [h3 changes] (cmd/history-redo h2)]
    (is (some? changes))
    (is (cmd/can-undo? h3))
    (is (not (cmd/can-redo? h3)))))

(deftest t-8-18-new-change-clears-redo
  (let [doc (t/text-from-string "hello")
        ch1 (cs/simple-change 5 5 5 "!")
        inv1 (cs/invert ch1 doc)
        h1 (cmd/history-push (cmd/empty-history) ch1 inv1 1000)
        [h2 _] (cmd/history-undo h1)
        ;; Now push a new change — should clear redo
        ch2 (cs/simple-change 5 5 5 "?")
        inv2 (cs/invert ch2 doc)
        h3 (cmd/history-push h2 ch2 inv2 2000)]
    (is (cmd/can-undo? h3))
    (is (not (cmd/can-redo? h3)))))

(deftest t-8-19-grouping
  ;; Changes within GROUP_DELAY_MS should group
  (let [doc (t/text-from-string "abc")
        ch1 (cs/simple-change 3 3 3 "d")
        inv1 (cs/invert ch1 doc)
        h1 (cmd/history-push (cmd/empty-history) ch1 inv1 1000)
        ;; Second change within 500ms
        doc2 (t/text-from-string "abcd")
        ch2 (cs/simple-change 4 4 4 "e")
        inv2 (cs/invert ch2 doc2)
        h2 (cmd/history-push h1 ch2 inv2 1200)]
    ;; Should be grouped into one undo entry
    (is (= 1 (count (:undo-stack h2))))))

(deftest t-8-20-separate-after-delay
  ;; Changes after GROUP_DELAY_MS should be separate
  (let [doc (t/text-from-string "abc")
        ch1 (cs/simple-change 3 3 3 "d")
        inv1 (cs/invert ch1 doc)
        h1 (cmd/history-push (cmd/empty-history) ch1 inv1 1000)
        ;; Second change after 1000ms
        doc2 (t/text-from-string "abcd")
        ch2 (cs/simple-change 4 4 4 "e")
        inv2 (cs/invert ch2 doc2)
        h2 (cmd/history-push h1 ch2 inv2 2000)]
    ;; Should be two separate entries
    (is (= 2 (count (:undo-stack h2))))))
