(ns reitit-test
    "CLJSJ: reitit-core 0.11.0 (vendored unmodified under vs/vendor/cljs/reitit-core, with its dependency meta-merge
   1.0.0) — a router built from route data, matched by path through its ClojureScript trie compiler, reversed by name."
    (:require [clojure.test :refer [deftest is]]
              [reitit.core :as r]))

(def router
     (r/router [["/ping" ::ping]
                ["/api/:id" ::user]
                ["/api/:id/posts/:post" ::post]
                ["/files/*path" ::files]]))

(deftest match-by-path
         (is (= ::ping (-> (r/match-by-path router "/ping") :data :name)))
         (let [m (r/match-by-path router "/api/42")]
              (is (= ::user (-> m :data :name)))
              (is (= {:id "42"} (:path-params m)))
              (is (= "/api/42" (:path m))))
         (is (= {:id "1" :post "2"} (:path-params (r/match-by-path router "/api/1/posts/2"))))
         (is (= {:path "a/b.txt"} (:path-params (r/match-by-path router "/files/a/b.txt"))))
         (is (nil? (r/match-by-path router "/nope"))))

(deftest match-by-name
         (is (= "/api/7" (:path (r/match-by-name router ::user {:id 7}))))
         (is (= "/api/1/posts/2" (r/match->path (r/match-by-name router ::post {:id 1 :post 2}))))
         (is (= [::ping ::user ::post ::files] (r/route-names router))))
