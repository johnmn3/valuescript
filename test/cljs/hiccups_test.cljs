(ns hiccups-test
    "CLJSJ: hiccups 0.3.0 (the ClojureScript hiccup, vendored unmodified under vs/vendor/cljs/hiccups) renders hiccup to
   an HTML string through its function API, hiccups.runtime/render-html (its `html` macro is the Clojure side's)."
    (:require [clojure.test :refer [deftest is]]
              [hiccups.runtime :as hiccups]))

(deftest render-html
         (is (= "<div class=\"a b\" id=\"main\" title=\"x&lt;y\">hi<br /></div>"
                (hiccups/render-html [:div#main.a.b {:title "x<y"} "hi" [:br]])))
         (is (= "<ul><li>1</li><li>2</li></ul>" (hiccups/render-html [:ul (for [i [1 2]] [:li i])])))
         (is (= "<p>&amp;&lt;&gt;&quot;</p>" (hiccups/render-html [:p (hiccups/escape-html "&<>\"")])))
         (is (= "<input checked=\"checked\" />" (hiccups/render-html [:input {:checked true}])))
         (is (= "<input />" (hiccups/render-html [:input {:disabled false}])))
         (is (= "<br>" (hiccups/in-mode :html (fn [] (hiccups/render-html [:br])))))
         (is (= "<span></span>" (hiccups/render-html [:span])))
         (is (= "ab" (hiccups/render-html (list "a" "b")))))
