(ns veil.decoration-test
  "Phase 7 gate tests for veil.decoration — Decorations + Syntax Highlighting." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.facet :as fac]
            [veil.rangeset :as rs]
            [veil.heightmap :as hm]
            [veil.view :as v]
            [veil.decoration :as deco]))

;; ═══════════════════════════════════════════════════════════════════
;; Mark decoration (T-7-01 to T-7-05)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-7-01-single-mark
  (testing "Single mark decoration has correct structure"
    (let [m (deco/mark-deco 0 5 "keyword")]
      (is (= :mark (:type m)))
      (is (= 0 (:from m)))
      (is (= 5 (:to m)))
      (is (= "keyword" (:class m))))))

(deftest t-7-02-overlapping-marks
  (testing "Overlapping marks are stored correctly in RangeSet"
    (let [m1 (deco/mark-deco 0 10 "bold")
          m2 (deco/mark-deco 5 15 "italic")
          rset-data (deco/decos->range-set [m1 m2])]
      ;; Should have 2 ranges (overlapping goes to next layer)
      (let [total (atom 0)]
        (rs/range-set-spans (:rset rset-data) 0 20
          (fn [f t2 v] (swap! total (fn [n] (inc n)))))
        (is (= 2 @total))))))

(deftest t-7-03-mark-across-line-boundary
  (testing "Mark spanning across a line boundary is clipped per line"
    ;; Document: "hello\nworld" — mark from 3 to 8 spans the newline
    (let [m (deco/mark-deco 3 8 "highlight")
          rset (deco/decos->range-set [m])
          ;; Line 1: "hello" at offset 0-5, line 2: "world" at offset 6-11
          result1 (deco/decorate-line "hello" 0 rset)
          result2 (deco/decorate-line "world" 6 rset)]
      ;; Line 1 should have the mark on chars 3-5
      (is (some (fn [el] (and (vector? el) (= :span (first el)))) result1))
      ;; Line 2 should have the mark on chars 6-8 (line-relative 0-2)
      (is (some (fn [el] (and (vector? el) (= :span (first el)))) result2)))))

(deftest t-7-04-empty-mark
  (testing "Zero-width mark produces no visible span"
    (let [m (deco/mark-deco 5 5 "cursor-marker")
          rset (deco/decos->range-set [m])
          result (deco/decorate-line "hello world" 0 rset)]
      ;; Empty mark should not produce a span element
      (is (= 1 (count result)))
      (is (= "hello world" (first result))))))

(deftest t-7-05-class-merging
  (testing "Overlapping marks merge classes on the overlapping region"
    (let [m1 (deco/mark-deco 0 10 "bold")
          m2 (deco/mark-deco 5 15 "italic")
          rset (deco/decos->range-set [m1 m2])
          ;; Line: 15 chars, starting at offset 0
          result (deco/decorate-line "abcdefghijklmno" 0 rset)]
      ;; The region [5,10) should have both classes
      (is (some (fn [el]
                  (and (vector? el)
                       (= :span (first el))
                       (let [cls (:class (nth el 1))]
                         (and (some? cls)
                              (not= -1 (.indexOf cls "bold"))
                              (not= -1 (.indexOf cls "italic"))))))
                result)))))

;; ═══════════════════════════════════════════════════════════════════
;; Widget decoration (T-7-06 to T-7-08)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-7-06-widget-at-position
  (testing "Widget decoration has correct structure"
    (let [wfn (fn [] [:span {:class "widget"} "W"])
          w (deco/widget-deco 5 wfn 1)]
      (is (= :widget (:type w)))
      (is (= 5 (:pos w)))
      (is (= 1 (:side w))))))

(deftest t-7-07-widget-side-handling
  (testing "Widget side -1 (before) and 1 (after) are stored"
    (let [w-before (deco/widget-deco 5 (fn [] [:span "B"]) -1)
          w-after  (deco/widget-deco 5 (fn [] [:span "A"]) 1)]
      (is (= -1 (:side w-before)))
      (is (= 1 (:side w-after))))))

(deftest t-7-08-widget-hiccup
  (testing "Widget function produces hiccup"
    (let [wfn (fn [] [:span {:class "fold-marker"} "..."])
          w (deco/widget-deco 3 wfn 1)]
      (is (= [:span {:class "fold-marker"} "..."] ((:widget w)))))))

;; ═══════════════════════════════════════════════════════════════════
;; Replace decoration (T-7-09 to T-7-11)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-7-09-replace-hide-range
  (testing "Replace decoration hides text in the range"
    (let [r (deco/replace-deco 5 10 nil)
          rset (deco/decos->range-set [r])
          ;; "hello world!!" — replace chars 5-10 (hides " worl")
          result (deco/decorate-line "hello world!!" 0 rset)]
      ;; The hidden part should not appear in the output text
      (let [all-text (loop [i 0 s ""]
                       (if (>= i (count result))
                         s
                         (let [el (nth result i)]
                           (if (string? el)
                             (recur (inc i) (str s el))
                             (if (and (vector? el) (>= (count el) 3))
                               (recur (inc i) (str s (nth el 2)))
                               (recur (inc i) s))))))]
        ;; Should have "hello" and "d!!" but not " worl"
        (is (not= -1 (.indexOf all-text "hello")))
        (is (not= -1 (.indexOf all-text "d!!")))))))

(deftest t-7-10-replace-with-widget
  (testing "Replace decoration shows widget instead of hidden text"
    (let [wfn (fn [] [:span {:class "fold"} "..."])
          r (deco/replace-deco 5 10 wfn)
          rset (deco/decos->range-set [r])
          result (deco/decorate-line "hello world!!" 0 rset)]
      ;; Should contain the fold widget
      (is (some (fn [el]
                  (and (vector? el) (= :span (first el))
                       (= "fold" (:class (nth el 1)))))
                result)))))

(deftest t-7-11-folded-display
  (testing "Replace decoration produces correct folded output"
    (let [wfn (fn [] [:span {:class "fold"} "..."])
          r (deco/replace-deco 5 10 wfn)
          rset-data (deco/decos->range-set [r])]
      ;; The replace decoration should be in the range set
      (let [count-val (atom 0)]
        (rs/range-set-spans (:rset rset-data) 0 15
          (fn [f t2 v] (swap! count-val (fn [n] (inc n)))))
        (is (= 1 @count-val))))))

;; ═══════════════════════════════════════════════════════════════════
;; Line decoration (T-7-12 to T-7-13)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-7-12-line-class
  (testing "Line decoration adds class to a line"
    (let [ld (deco/line-deco 3 "active-line")]
      (is (= :line-deco (:type ld)))
      (is (= 3 (:line ld)))
      (is (= "active-line" (:class ld))))))

(deftest t-7-13-multiple-line-decos
  (testing "Multiple line decos for same line are collected"
    (let [ld1 (deco/line-deco 3 "active-line")
          ld2 (deco/line-deco 3 "error-line")
          ld3 (deco/line-deco 5 "bookmark")
          result (deco/line-decos [ld1 ld2 ld3])]
      (is (= 2 (count (get result 3))))
      (is (= 1 (count (get result 5))))
      (is (= "active-line" (first (get result 3))))
      (is (= "error-line" (nth (get result 3) 1))))))

;; ═══════════════════════════════════════════════════════════════════
;; decorate-line pipeline (T-7-14 to T-7-20)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-7-14-plain-text
  (testing "Line with no decorations returns plain text"
    (let [rset (rs/empty-range-set)
          result (deco/decorate-line "hello world" 0 rset)]
      (is (= 1 (count result)))
      (is (= "hello world" (first result))))))

(deftest t-7-15-single-mark-pipeline
  (testing "Single mark produces correct spans"
    (let [m (deco/mark-deco 6 11 "keyword")
          rset (deco/decos->range-set [m])
          result (deco/decorate-line "hello world" 0 rset)]
      ;; Should have: "hello " + [:span {:class "keyword"} "world"]
      (is (= 2 (count result)))
      (is (= "hello " (first result)))
      (let [span (nth result 1)]
        (is (vector? span))
        (is (= :span (first span)))
        (is (= "keyword" (:class (nth span 1))))
        (is (= "world" (nth span 2)))))))

(deftest t-7-16-nested-marks
  (testing "Overlapping marks produce correct split spans"
    (let [m1 (deco/mark-deco 0 10 "bold")
          m2 (deco/mark-deco 5 15 "italic")
          rset (deco/decos->range-set [m1 m2])
          result (deco/decorate-line "abcdefghijklmno" 0 rset)]
      ;; Should have 4 segments: bold[0-5], bold+italic[5-10], italic[10-15]
      ;; (no trailing plain text since marks cover everything)
      (is (>= (count result) 3)))))

(deftest t-7-17-mark-at-boundaries
  (testing "Mark at exact line start and end"
    (let [m (deco/mark-deco 0 5 "highlight")
          rset (deco/decos->range-set [m])
          result (deco/decorate-line "hello" 0 rset)]
      ;; Entire line should be highlighted
      (is (= 1 (count result)))
      (let [span (first result)]
        (is (vector? span))
        (is (= "hello" (nth span 2)))))))

(deftest t-7-18-empty-line
  (testing "Empty line returns empty result"
    (let [m (deco/mark-deco 0 5 "keyword")
          rset (deco/decos->range-set [m])
          result (deco/decorate-line "" 0 rset)]
      (is (= 0 (count result))))))

(deftest t-7-19-multiple-marks
  (testing "Multiple non-overlapping marks produce correct spans"
    (let [m1 (deco/mark-deco 0 3 "keyword")
          m2 (deco/mark-deco 4 7 "string")
          rset (deco/decos->range-set [m1 m2])
          ;; "def val end"
          result (deco/decorate-line "def val end" 0 rset)]
      ;; Should have: [:span keyword "def"], " ", [:span string "val"], " end"
      (is (>= (count result) 3))
      ;; First element should be the keyword span
      (let [first-el (first result)]
        (is (vector? first-el))
        (is (= "keyword" (:class (nth first-el 1))))))))

(deftest t-7-20-mark-splitting-at-line-end
  (testing "Mark that extends beyond line end is clipped"
    (let [m (deco/mark-deco 3 20 "highlight")
          rset (deco/decos->range-set [m])
          ;; Line is only 10 chars, mark goes to 20
          result (deco/decorate-line "0123456789" 0 rset)]
      ;; Should have "012" (plain) + [:span "3456789"] (clipped to line end)
      (is (= 2 (count result)))
      (is (= "012" (first result)))
      (let [span (nth result 1)]
        (is (= "3456789" (nth span 2)))))))

;; ═══════════════════════════════════════════════════════════════════
;; Syntax highlighting (T-7-21 to T-7-25)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-7-21-keyword-detection
  (testing "Keywords like :foo are highlighted"
    (let [marks (deco/highlight-line "(get m :key)" 0)]
      (is (some (fn [m] (and (= "keyword" (:class m))
                              (= 7 (:from m))
                              (= 11 (:to m))))
                marks)))))

(deftest t-7-22-string-detection
  (testing "String literals are highlighted"
    (let [marks (deco/highlight-line "(println \"hello\")" 0)]
      (is (some (fn [m] (= "string" (:class m))) marks)))))

(deftest t-7-23-comment-detection
  (testing "Comment lines are highlighted"
    (let [marks (deco/highlight-line ";; this is a comment" 0)]
      (is (= 1 (count marks)))
      (is (= "comment" (:class (first marks))))
      (is (= 0 (:from (first marks))))
      (is (= 20 (:to (first marks)))))))

(deftest t-7-24-number-detection
  (testing "Number literals are highlighted"
    (let [marks (deco/highlight-line "(+ 42 3.14)" 0)]
      (is (some (fn [m] (= "number" (:class m))) marks))
      ;; Should have at least 2 number marks
      (let [nums (loop [i 0 acc []]
                   (if (>= i (count marks))
                     acc
                     (let [m (nth marks i)]
                       (if (= "number" (:class m))
                         (recur (inc i) (conj acc m))
                         (recur (inc i) acc)))))]
        (is (>= (count nums) 2))))))

(deftest t-7-25-mixed-content
  (testing "Mixed content highlights all types"
    (let [marks (deco/highlight-line "(defn foo [x] (+ x 42 :bar \"baz\"))" 0)]
      ;; Should have keyword, string, and number marks
      (let [types (loop [i 0 acc #{}]
                    (if (>= i (count marks))
                      acc
                      (recur (inc i) (conj acc (:class (nth marks i))))))]
        (is (contains? types "keyword"))
        (is (contains? types "string"))
        (is (contains? types "number"))))))
