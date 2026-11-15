(ns reagami-test
  "reagami.core on vs.dom's shadow document (no page): reagami v0.0.36's own test/basic_test.cljc, case for case —
   innerHTML read as the shadow's inner-html, a node kept read as the same handle, a property read with prop-get (the
   shadow does not reflect properties into attributes as a browser does) — and the behaviour the reagami-counter demo
   leans on: a re-render keeps an attribute another library wrote, swaps a listener's handler without a second
   listener, calls :on-render refs, and makes svg children in the svg namespace."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.dom :as dom]
            [reagami.core :as reagami]))

(defn- root [] (dom/create-element! "div" nil))
(defn- html [el] (dom/inner-html (dom/id-of el)))

(deftest render-test
  (let [el (root)]
    (reagami/render el [:div "hello"])
    (is (= "<div>hello</div>" (html el)))))

(deftest class-test
  (let [el (root)]
    (reagami/render el [:div#myid.class1.class2 {:class :myclass} "hello"])
    (is (= "<div class=\"myclass class1 class2\" id=\"myid\">hello</div>" (html el)))
    (let [node (dom/query-selector (dom/id-of el) "#myid")]
      (reagami/render el [:div#myid.class1.class2 "hello"])
      (is (= "<div class=\"class1 class2\" id=\"myid\">hello</div>" (html el)))
      (is (= node (dom/query-selector (dom/id-of el) "#myid")) "the same node, patched")
      (reagami/render el [:div.class1.class2 "hello"])
      (is (= "<div class=\"class1 class2\">hello</div>" (html el)))
      (is (= node (dom/query-selector (dom/id-of el) ".class1")) "the id removed from the same node"))))

(deftest style-test
  (let [el (root)]
    (reagami/render el [:div {:style {:color :blue}} "hello"])
    (is (= "<div style=\"color: blue;\">hello</div>" (html el)))
    (reagami/render el [:div {:style {:border "1px solid black"}} "hello"])
    (is (= "<div style=\"border: 1px solid black;\">hello</div>" (html el)))))

(deftest input-test
  (testing "value is a property"
    (let [el (root)
          state (atom {})
          ui (fn [] [:input {:value (:input @state)}])]
      (reagami/render el [ui])
      (is (= "<input>" (html el)))
      (swap! state assoc :input "")
      (reagami/render el [ui])
      (is (= "" (dom/prop-get (dom/handle (dom/query-selector (dom/id-of el) "input")) "value")))
      (swap! state assoc :input "k")
      (reagami/render el [ui])
      (is (= "k" (dom/prop-get (dom/handle (dom/query-selector (dom/id-of el) "input")) "value")))))
  (testing "default-value is the attribute; a render does not overwrite what was typed"
    (let [el (root)
          ui (fn [] [:input#input {:default-value "Hello"}])]
      (reagami/render el [ui])
      (is (= "<input value=\"Hello\" id=\"input\">" (html el)))
      (let [in (dom/handle (dom/query-selector (dom/id-of el) "input"))]
        (dom/prop-set! in "value" "I typed")
        (reagami/render el [ui])
        (is (= "I typed" (dom/prop-get in "value")))
        (is (= "Hello" (dom/get-attr in "value")))))))

(deftest input-range-test
  (doseq [k [:value :default-value]]
    (let [el (root)
          ui (fn [value mn mx] [:input {k value :type "range" :min mn :max mx}])
          read (fn [] (let [in (dom/handle (dom/query-selector (dom/id-of el) "input"))]
                        (str (if (= k :value) (dom/prop-get in "value") (dom/get-attr in "value")))))]
      (reagami/render el [ui 150 100 200])
      (is (= "150" (read)))
      (reagami/render el [ui 140 101 200])
      (is (= "140" (read))))))

(deftest button-test
  (let [el (root)
        ui (fn [disabled?] [:button {:disabled disabled?}])
        btn (fn [] (dom/handle (dom/query-selector (dom/id-of el) "button")))]
    (reagami/render el [ui true])
    (is (= true (dom/prop-get (btn) "disabled")))
    (reagami/render el [ui false])
    (is (= false (dom/prop-get (btn) "disabled")))))

(deftest table-test
  (let [el (root)
        ui (fn [elts] [:table (for [e elts] [:tr [:td e]])])]
    (reagami/render el [ui [1]])
    (reagami/render el [ui [1 2]])
    (is (= 2 (count (dom/query-selector-all (dom/id-of el) "tr"))))
    (is (= "<table><tr><td>1</td></tr><tr><td>2</td></tr></table>" (html el)))))

(deftest hiccup-fn-test
  (let [el (root)
        sub-ui (fn [x] [:div x])
        ui (fn [] [sub-ui "Hello world"])]
    (reagami/render el [ui])
    (is (= "<div>Hello world</div>" (html el)))))

(deftest a-foreign-attribute-survives
  (testing "an attribute another library wrote (d3's transition of #bar's width) stays: the hiccup's own did not change"
    (let [el (root)
          ui (fn [n] [:div [:svg {:width "100%" :height 40} [:rect#bar {:x 0 :height 30 :width 0}]] [:span (str n)]])]
      (reagami/render el [ui 0])
      (let [bar (dom/handle (dom/query-selector (dom/id-of el) "#bar"))]
        (dom/set-attr! bar "width" "50%")
        (reagami/render el [ui 1])
        (is (= "50%" (dom/get-attr bar "width")))
        (is (= bar (dom/handle (dom/query-selector (dom/id-of el) "#bar"))) "the same rect")
        (is (= "1" (dom/text-content (dom/query-selector (dom/id-of el) "span"))))))))

(deftest listeners-swap-their-handler
  (let [el (root)
        hits (atom [])
        ui (fn [tag] [:button {:on-click (fn [_] (swap! hits conj tag))} "go"])
        btn (fn [] (dom/handle (dom/query-selector (dom/id-of el) "button")))]
    (reagami/render el [ui :first])
    (dom/dispatch-event! (btn) "click" {})
    (reagami/render el [ui :second])
    (dom/dispatch-event! (btn) "click" {})
    (is (= [:first :second] @hits) "one listener; the last render's handler")))

(deftest on-render-refs
  (let [el (root)
        calls (atom [])
        ref (fn [_node what data] (swap! calls conj [what data]) (inc (or data 0)))
        ui (fn [show?] [:div (if show? [:p {:on-render ref} "x"] [:span "y"])])]
    (reagami/render el [ui true])
    (reagami/render el [ui true])
    (reagami/render el [ui false])
    (is (= [[:mount nil] [:update 1] [:unmount 2]] @calls))))

(deftest svg-children-are-svg
  (let [el (root)]
    (reagami/render el [:svg {:width 10} [:rect {:x 1}]])
    (is (= "<svg width=\"10\"><rect x=\"1\"></rect></svg>" (html el)))))
