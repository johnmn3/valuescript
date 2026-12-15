(ns veil.view-test
  "Phase 5 gate tests for veil.heightmap + veil.view." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.facet :as fac]
            [veil.rangeset :as rs]
            [veil.heightmap :as hm]
            [veil.view :as v]))

;; ── Helpers ────────────────────────────────────────────────────────

(defn gen-lines [n]
  (loop [i 0 result []]
    (if (>= i n)
      result
      (recur (inc i) (conj result (str "line " i))))))

;; ═══════════════════════════════════════════════════════════════════
;; HeightMap (T-5-01 to T-5-10)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-5-01-gap-creation
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 100 oracle)]
    (is (= 100 (hm/total-lines gap)))
    (is (= 2000.0 (hm/total-height gap)))))  ;; 100 * 20

(deftest t-5-02-height-at-line-1
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 100 oracle)]
    (is (= 0.0 (hm/height-at-line gap 1)))))

(deftest t-5-03-height-at-last-line
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 100 oracle)]
    ;; Line 100 starts at 99 * 20 = 1980px
    (is (= 1980.0 (hm/height-at-line gap 100)))))

(deftest t-5-04-line-at-height-0
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 100 oracle)]
    (is (= 1 (hm/line-at-height gap 0)))))

(deftest t-5-05-line-at-height-mid
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 100 oracle)]
    ;; 500px / 20px per line = line 26
    (is (= 26 (hm/line-at-height gap 500)))))

(deftest t-5-06-measured-heights
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 10 oracle)
        ;; Measure line 5 as 40px (wrapped line, double height)
        updated (hm/update-line-heights gap [{:line 5 :height 40}] oracle)]
    ;; Total should be 9*20 + 40 = 220
    (is (> (hm/total-height updated) 200.0))
    (is (= 10 (hm/total-lines updated)))))

(deftest t-5-07-line-at-height-branch
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 10 oracle)
        updated (hm/update-line-heights gap [{:line 3 :height 20} {:line 7 :height 20}] oracle)]
    ;; With measured heights, lookup should still work
    (is (pos? (hm/line-at-height updated 100)))
    (is (<= (hm/line-at-height updated 100) 10))))

;; ═══════════════════════════════════════════════════════════════════
;; Viewport (T-5-08 to T-5-13)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-5-08-small-doc-full-viewport
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 10 oracle)
        vp (hm/compute-viewport gap 0 600)]
    ;; 10 lines * 20px = 200px, viewport is 600px — should show all
    (is (= 1 (:from vp)))
    (is (= 10 (:to vp)))))

(deftest t-5-09-large-doc-partial-viewport
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 10000 oracle)
        vp (hm/compute-viewport gap 0 600)]
    ;; Should not show all 10000 lines
    (is (= 1 (:from vp)))
    ;; With 1000px margin: (600 + 1000) / 20 = 80 lines
    (is (< (:to vp) 200))))

(deftest t-5-10-scrolled-viewport
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 10000 oracle)
        ;; Scroll to 5000px — line 251
        vp (hm/compute-viewport gap 5000 600)]
    (is (> (:from vp) 1))
    (is (< (:to vp) 10000))))

(deftest t-5-11-viewport-at-bottom
  (let [oracle (hm/make-oracle 20 8)
        gap (hm/heightmap-for-doc 1000 oracle)
        total-h (hm/total-height gap)
        ;; Scroll to bottom
        vp (hm/compute-viewport gap (- total-h 600) 600)]
    (is (= 1000 (:to vp)))))

;; ═══════════════════════════════════════════════════════════════════
;; EditorView (T-5-12 to T-5-20)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-5-12-create-view
  (let [state (st/create-state "hello\nworld")
        view (v/create-view state)]
    (is (= :editor-view (:type view)))
    (is (some? (:viewport view)))
    (is (some? (:height-map view)))))

(deftest t-5-13-view-dispatch
  (let [state (st/create-state "hello")
        view (v/create-view state)
        view2 (v/view-dispatch view {:from 5 :insert "\nworld"})]
    (is (= "hello\nworld" (t/text->string (:doc (v/view-state view2)))))
    (is (= 2 (t/text-lines (:doc (v/view-state view2)))))))

(deftest t-5-14-view-scroll
  (let [state (st/create-state (t/text-of (gen-lines 10000)))
        view (v/create-view state)
        view2 (v/view-scroll view 5000)]
    (is (> (:from (:viewport view2)) 1))
    (is (= 5000 (:scroll-top view2)))))

(deftest t-5-15-view-resize
  (let [state (st/create-state "hello")
        view (v/create-view state)
        view2 (v/view-resize view 800)]
    (is (= 800 (:client-height view2)))))

(deftest t-5-16-view-measure
  (let [state (st/create-state (t/text-of (gen-lines 100)))
        view (v/create-view state)
        view2 (v/view-measure view [{:line 10 :height 40}])]
    (is (some? (:height-map view2)))))

(deftest t-5-17-view-hiccup
  (let [state (st/create-state "hello\nworld\nfoo")
        view (v/create-view state)
        hiccup (v/view-hiccup view)]
    ;; Should be a :div.veil-editor
    (is (= :div (first hiccup)))
    ;; Should contain veil-content with lines
    (is (some? hiccup))))

(deftest t-5-18-render-line
  (let [state (st/create-state "hello\nworld")
        view (v/create-view state)
        hiccup (v/view-hiccup view)]
    ;; The hiccup should contain "hello" and "world" somewhere
    (let [s (str hiccup)]
      (is (some? (re-find #"hello" s)))
      (is (some? (re-find #"world" s))))))

(deftest t-5-19-empty-doc-view
  (let [state (st/create-state "")
        view (v/create-view state)]
    (is (some? (v/view-hiccup view)))))

(deftest t-5-20-large-doc-viewport-bounds
  (let [state (st/create-state (t/text-of (gen-lines 100000)))
        view (v/create-view state)
        vp (:viewport view)]
    ;; Should NOT render all 100K lines
    (is (< (- (:to vp) (:from vp)) 500))
    ;; Height map should exist for all lines
    (is (= 100000 (hm/total-lines (:height-map view))))))

(deftest t-5-21-a-cursor-move-is-the-transaction
  ;; view-dispatch answers a spec that only sets the selection without building the transaction (a compiled program
  ;; never frees one, and every cursor key dispatches one); the answer is the transaction's
  (let [view (v/view-scroll (v/create-view (st/create-state (t/text-of (gen-lines 300)))) 2000)
        s (sel/cursor 40)]
    (is (= (v/view-dispatch view {:selection s} {}) (v/view-dispatch view {:selection s}))
        "two specs (the transaction) and one (the shortcut) answer the same view")
    (is (= s (:selection (:state (v/view-dispatch view {:selection s})))))
    (is (identical? (:doc (:state view)) (:doc (:state (v/view-dispatch view {:selection s})))) "the same doc")
    (let [edited (v/view-dispatch view {:from 0 :to 0 :insert "abcd"} {:selection (sel/cursor 4)})]
      (is (= "abcdline 0" (:text (t/text-line (:doc (:state edited)) 1))) "a change with a selection: the transaction")
      (is (= 4 (sel/range-head (sel/selection-main (:selection (:state edited)))))))))
