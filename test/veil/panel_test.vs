(ns veil.panel-test
  "Phase 12 gate tests for panels, tooltips, and gutters." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.panel :as panel]
            [veil.tooltip :as tooltip]
            [veil.gutter :as gutter]))

(deftest panels-and-gutters
  ;; Panel creation
  (testing "make-panel creates a panel descriptor"
    (let [p (panel/make-panel "search" identity true)]
      (is (= :panel (:type p)))
      (is (= "search" (:key p)))
      (is (= true (:top p)))))

  ;; Panel rendering — top panel
  (testing "panels-hiccup groups top panels"
    (let [p (panel/make-panel "search" (fn [v] [:div "Search"]) true)
          result (panel/panels-hiccup [p] nil)]
      (is (= 1 (count (:top result))))
      (is (= 0 (count (:bottom result))))))

  ;; Panel rendering — bottom panel
  (testing "panels-hiccup groups bottom panels"
    (let [p (panel/make-panel "lint" (fn [v] [:div "Lint"]) false)
          result (panel/panels-hiccup [p] nil)]
      (is (= 0 (count (:top result))))
      (is (= 1 (count (:bottom result))))))

  ;; Panel rendering — mixed panels
  (testing "panels-hiccup handles mixed top and bottom"
    (let [p1 (panel/make-panel "search" (fn [v] [:div "Search"]) true)
          p2 (panel/make-panel "lint" (fn [v] [:div "Lint"]) false)
          p3 (panel/make-panel "breadcrumb" (fn [v] [:div "Path"]) true)
          result (panel/panels-hiccup [p1 p2 p3] nil)]
      (is (= 2 (count (:top result))))
      (is (= 1 (count (:bottom result))))))

  ;; Panel rendering — empty panels
  (testing "panels-hiccup with no panels"
    (let [result (panel/panels-hiccup [] nil)]
      (is (= 0 (count (:top result))))
      (is (= 0 (count (:bottom result))))))

  ;; Panel dom-fn receives view
  (testing "panel dom-fn is called with view arg"
    (let [called (atom false)
          p (panel/make-panel "test" (fn [v]
                                       (reset! called true)
                                       [:div "ok"]) true)
          _ (panel/panels-hiccup [p] {:some "view"})]
      (is (= true @called))))

  ;; Gutter line numbers
  (testing "line-numbers produces correct count"
    (let [g (gutter/line-numbers {:from 5 :to 10})]
      ;; First element is :div with attrs, rest are line divs
      (is (= :div (first g)))
      ;; [:div {:class ...} d5 d6 d7 d8 d9 d10] = 8 elements
      (is (= 8 (count g)))))

  ;; Gutter line numbers — single line
  (testing "line-numbers for single line"
    (let [g (gutter/line-numbers {:from 1 :to 1})]
      (is (= 3 (count g)))))  ;; [:div attrs line1]

  ;; Gutter line numbers content
  (testing "line-numbers contain correct line strings"
    (let [g (gutter/line-numbers {:from 3 :to 5})
          line3 (nth g 2)
          line5 (nth g 4)]
      (is (= "3" (nth line3 2)))
      (is (= "5" (nth line5 2)))))

  ;; Gutter markers
  (testing "gutter markers render in viewport"
    (let [m1 (gutter/make-marker 2 "breakpoint" "B")
          m2 (gutter/make-marker 4 "error" "E")
          result (gutter/gutter-markers [m1 m2] {:from 1 :to 5})]
      ;; [:div attrs slot1 slot2 slot3 slot4 slot5] = 7 elements
      (is (= 7 (count result)))))

  ;; Gutter marker structure
  (testing "gutter-marker has correct type"
    (let [m (gutter/make-marker 10 "breakpoint" "B")]
      (is (= :gutter-marker (:type m)))
      (is (= 10 (:line m)))
      (is (= "breakpoint" (:class m)))
      (is (= "B" (:content m)))))

  ;; Combined gutters
  (testing "render-gutters combines line numbers and markers"
    (let [m (gutter/make-marker 2 "bp" "B")
          result (gutter/render-gutters {:from 1 :to 3} [m])]
      (is (= :div (first result)))
      ;; [:div attrs line-numbers markers] = 4 elements
      (is (= 4 (count result)))))

  ;; Combined gutters without markers
  (testing "render-gutters without markers"
    (let [result (gutter/render-gutters {:from 1 :to 3} [])]
      (is (= :div (first result)))
      ;; [:div attrs line-numbers] = 3 elements
      (is (= 3 (count result)))))

  ;; Tooltip creation
  (testing "make-tooltip creates correct structure"
    (let [tt (tooltip/make-tooltip 42 identity true)]
      (is (= :tooltip (:type tt)))
      (is (= 42 (:pos tt)))
      (is (= true (:above tt)))))

  ;; Tooltip rendering
  (testing "tooltip-hiccup produces div with class"
    (let [tt (tooltip/make-tooltip 10 (fn [v] [:span "info"]) true)
          result (tooltip/tooltip-hiccup tt nil)]
      (is (= :div (first result)))
      (is (not= -1 (.indexOf (:class (nth result 1)) "veil-tooltip")))))

  ;; Tooltip below
  (testing "tooltip-hiccup below has correct class"
    (let [tt (tooltip/make-tooltip 10 (fn [v] [:span "info"]) false)
          result (tooltip/tooltip-hiccup tt nil)]
      (is (not= -1 (.indexOf (:class (nth result 1)) "below")))))

  ;; Tooltip above
  (testing "tooltip-hiccup above has correct class"
    (let [tt (tooltip/make-tooltip 10 (fn [v] [:span "info"]) true)
          result (tooltip/tooltip-hiccup tt nil)]
      (is (not= -1 (.indexOf (:class (nth result 1)) "above")))))

  ;; Tooltips batch rendering
  (testing "tooltips-hiccup renders multiple tooltips"
    (let [tt1 (tooltip/make-tooltip 5 (fn [v] [:span "a"]) true)
          tt2 (tooltip/make-tooltip 15 (fn [v] [:span "b"]) false)
          result (tooltip/tooltips-hiccup [tt1 tt2] nil)]
      (is (= 2 (count result))))))
