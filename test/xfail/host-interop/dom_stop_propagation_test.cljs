;; gaps: DOM-STOP-1
(ns dom-stop-propagation-test
    "A listener's stopPropagation keeps the event from the elements above. On the headless document (vs.dom/headless!) it does
   not: a program's listener is the page's later call (vs.dom's docstring; eve.dom.headless, CALLBACKS), so the click has
   reached every ancestor's listener, and filed its call, before the first listener runs and says stop.
   MEASURED 2026-12-29 on the pair dd42ecf8ac897359, in test/cljs/dom_test.cljs, where this check stood: the log read
   [[:button \"click\"] [:box \"b\"]]. The released version did not compile that file."
    (:require [clojure.test :refer [deftest is]]
              [vs.dom :as dom]))

(dom/headless!)

(def log (atom []))

(deftest stop-propagation-keeps-the-event-at-its-element
         (let [app (.getElementById js/document "app")
               box (.createElement js/document "div")
               btn (.createElement js/document "button")]
              (.appendChild box btn)
              (.appendChild app box)
              (.addEventListener box "click" (fn [_] (swap! log conj :box)))
              (.addEventListener btn "click" (fn [e] (.stopPropagation e) (swap! log conj :button)))
              (.click btn)
              (dom/flush!)
              (is (= [:button] @log))))
