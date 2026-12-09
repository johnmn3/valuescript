(ns vs.dom-page-array-test
  "A JavaScript array a program sets on the page crosses eve.dom's bridge as an array (vs.dom/page-set! on the headless
   document, read back with page-get). MEASURED 2026-12-09: the Clojurians mirror's (page! \"__MIRROR_CHANNELS__\"
   (j/array-of names)) threw `eve.dom: a value the page cannot receive` — vs.cljs/array-of answers a tagged map
   (540e0a873d8, growable arrays) and eve.dom's VS host refused every map as an array, so the page never read ready."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.dom :as dom]
            [vs.cljs :as j]))

(dom/headless!)

(deftest a-js-array-crosses-to-the-page
  (let [w (j/global "window")]
    (testing "a growable array of strings, as the mirror sends its channel list"
      (dom/page-set! w "__ARR__" (j/array-of ["aleph" "announcements" "aws"]))
      (dom/flush!)
      (let [r (dom/page-get w "__ARR__")]
        (is (j/js-array? r))
        (is (= ["aleph" "announcements" "aws"] (vec (j/arr-items r))))))
    (testing "an empty one, as the mirror sends for an atom with no channels"
      (dom/page-set! w "__EMPTY__" (j/array-of []))
      (dom/flush!)
      (is (= [] (vec (j/arr-items (dom/page-get w "__EMPTY__"))))))))
