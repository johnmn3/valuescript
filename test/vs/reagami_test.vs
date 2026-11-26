(ns reagami-test
  "reagami.core (upstream reagami, vendor/cljs/reagami) on eve.dom's headless document (vs.dom/headless!: a model DOM
   in-process, no page): reagami v0.0.36's own test/basic_test.cljc, case for case — innerHTML read as the document's,
   a node kept read as the same proxy (one proxy per page node), a property read as the property — and the behaviour
   the reagami-counter demo leans on: a re-render keeps an attribute another library wrote, swaps a listener's handler
   without a second listener, calls :on-render refs, and makes svg children in the svg namespace. Plain interop: the
   nodes are the document's own."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cljs :as j]
            [vs.dom :as dom]
            [reagami.core :as reagami]))

(dom/headless!)

(defn- doc [] (j/global "document"))
(defn- root [] (j/invoke (doc) "createElement" "div"))
(defn- html [el] (dom/flush!) (j/get-prop el "innerHTML"))
(defn- q [el s] (j/invoke el "querySelector" s))
(defn- prop [x k] (j/get-prop x k))
(defn- attr [x k] (j/invoke x "getAttribute" k))

(deftest render-test
  (let [el (root)]
    (reagami/render el [:div "hello"])
    (is (= "<div>hello</div>" (html el)))))

(deftest class-test
  (let [el (root)]
    (reagami/render el [:div#myid.class1.class2 {:class :myclass} "hello"])
    (is (= "<div class=\"myclass class1 class2\" id=\"myid\">hello</div>" (html el)))
    (let [node (q el "#myid")]
      (reagami/render el [:div#myid.class1.class2 "hello"])
      (is (= "<div class=\"class1 class2\" id=\"myid\">hello</div>" (html el)))
      (is (= node (q el "#myid")) "the same node, patched")
      (reagami/render el [:div.class1.class2 "hello"])
      (is (= "<div class=\"class1 class2\">hello</div>" (html el)))
      (is (= node (q el ".class1")) "the id removed from the same node"))))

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
      (is (= "" (prop (q el "input") "value")))
      (swap! state assoc :input "k")
      (reagami/render el [ui])
      (is (= "k" (prop (q el "input") "value")))))
  (testing "default-value is the attribute; a render does not overwrite what was typed"
    (let [el (root)
          ui (fn [] [:input#input {:default-value "Hello"}])]
      (reagami/render el [ui])
      (is (= "<input value=\"Hello\" id=\"input\">" (html el)))
      (let [in (q el "input")]
        (j/set-prop! in "value" "I typed")
        (reagami/render el [ui])
        (is (= "I typed" (prop in "value")))
        (is (= "Hello" (attr in "value")))))))

(deftest input-range-test
  (doseq [k [:value :default-value]]
    (let [el (root)
          ui (fn [value mn mx] [:input {k value :type "range" :min mn :max mx}])
          read (fn [] (let [in (q el "input")]
                        (str (if (= k :value) (prop in "value") (attr in "value")))))]
      (reagami/render el [ui 150 100 200])
      (is (= "150" (read)))
      (reagami/render el [ui 140 101 200])
      (is (= "140" (read))))))

(deftest button-test
  (let [el (root)
        ui (fn [disabled?] [:button {:disabled disabled?}])
        btn (fn [] (q el "button"))]
    (reagami/render el [ui true])
    (is (= true (prop (btn) "disabled")))
    (reagami/render el [ui false])
    (is (= false (prop (btn) "disabled")))))

(deftest table-test
  (let [el (root)
        ui (fn [elts] [:table (for [e elts] [:tr [:td e]])])]
    (reagami/render el [ui [1]])
    (reagami/render el [ui [1 2]])
    (is (= 2 (j/js-alength (j/invoke el "querySelectorAll" "tr"))))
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
      (let [bar (q el "#bar")]
        (j/invoke bar "setAttribute" "width" "50%")
        (reagami/render el [ui 1])
        (is (= "50%" (attr bar "width")))
        (is (= bar (q el "#bar")) "the same rect")
        (is (= "1" (prop (q el "span") "textContent")))))))

(deftest listeners-swap-their-handler
  (let [el (root)
        hits (atom [])
        ui (fn [tag] [:button {:on-click (fn [_] (swap! hits conj tag))} "go"])
        btn (fn [] (q el "button"))]
    (reagami/render el [ui :first])
    (do (j/invoke (btn) "click") (dom/flush!))
    (reagami/render el [ui :second])
    (do (j/invoke (btn) "click") (dom/flush!))
    (is (= [:first :second] @hits) "one listener; the last render's handler")))

;; the root is attached to the document, as the demo's #app is: reagami runs a ref's :mount / :update only on a node
;; whose isConnected is true and calls :unmount otherwise (reagami.core render), as the DOM answers for a node of a
;; detached tree. MEASURED before (pair 7c781f158d7e89af): over a detached (root), [[:unmount nil]].
(deftest on-render-refs
  (let [el (doto (root) (->> (j/invoke (j/get-prop (doc) "body") "appendChild")))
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
