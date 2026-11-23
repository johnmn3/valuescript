(ns secretary-test
    "CLJSJ: secretary 1.2.3 (vendored unmodified under vs/vendor/cljs/secretary) — routes compiled from strings, regexes
   and vectors (its IRouteMatches / IRouteValue / IRenderRoute protocols on string, js/RegExp and
   cljs.core/PersistentVector), dispatched and rendered through its function API (defroute is a macro over add-route!)."
    (:require [clojure.test :refer [deftest is]]
              [secretary.core :as secretary]))

(deftest dispatch
         (secretary/reset-routes!)
         (secretary/add-route! "/users/:id" (fn [params] [:user (:id params)]))
         (secretary/add-route! "/files/*path" (fn [params] [:file (:path params)]))
         (secretary/add-route! #"/re/(\d+)" (fn [params] [:re params]))
         (secretary/add-route! ["/n/:x" :x #"\d+"] (fn [params] [:n (:x params)]))
         (is (= [:user "42"] (secretary/dispatch! "/users/42")))
         (is (= [:user "a b"] (secretary/dispatch! "/users/a%20b")))
         (is (= [:file "a/b.txt"] (secretary/dispatch! "/files/a/b.txt")))
         (is (= [:re ["7"]] (secretary/dispatch! "/re/7")))
         (is (= [:n "12"] (secretary/dispatch! "/n/12")))
         (is (nil? (secretary/locate-route "/n/xy")))
         (is (= "/users/:id" (secretary/locate-route-value "/users/9"))))

(deftest render
         (is (= "/users/42" (secretary/render-route "/users/:id" {:id 42})))
         (is (= "/files/a/b%20c" (secretary/render-route "/files/*" {:* "a/b c"})))
         (is (= {:id "7"} (secretary/route-matches "/x/:id" "/x/7")))
         (is (= "/x/:id" (secretary/route-value "/x/:id"))))
