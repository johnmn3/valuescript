(ns bidi-test
    "CLJSJ: bidi 2.1.6 (vendored unmodified under vs/vendor/cljs/bidi) — route matching and path forming over its
   protocols (Pattern, Matched, PatternSegment …) extended to string, keyword, vector, map, regex and fn, and every
   path read through goog.Uri (vs/src/goog/Uri.vs)."
    (:require [clojure.test :refer [deftest is]]
              [bidi.bidi :as bidi]))

(def routes
     ["/" {"index.html" :index
           "articles/" {"index.html" :article-index
                        [:id "/article.html"] :article}
           ["users/" [#"\d+" :uid]] :user
           ["tags/" :tag] :tag}])

(deftest match-route
         (is (= {:handler :index} (bidi/match-route routes "/index.html")))
         (is (= {:handler :article-index} (bidi/match-route routes "/articles/index.html")))
         (is (= {:handler :article :route-params {:id "123"}} (bidi/match-route routes "/articles/123/article.html")))
         (is (= {:handler :user :route-params {:uid "42"}} (bidi/match-route routes "/users/42")))
         (is (= {:handler :tag :route-params {:tag "a.b-c_d"}} (bidi/match-route routes "/tags/a.b-c_d")))
  ;; goog.Uri's getPath decodes (Closure's rule), and a keyword segment's pattern is [A-Za-z0-9\-\_\.]+: no match
         (is (nil? (bidi/match-route routes "/tags/a%20b")))
         (is (nil? (bidi/match-route routes "/users/abc")))
         (is (nil? (bidi/match-route routes "/nope"))))

(deftest path-for
         (is (= "/index.html" (bidi/path-for routes :index)))
         (is (= "/articles/123/article.html" (bidi/path-for routes :article :id 123)))
         (is (= "/users/7" (bidi/path-for routes :user :uid 7)))
         (is (= "/tags/clj" (bidi/path-for routes :tag :tag "clj"))))
