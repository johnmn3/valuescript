(ns reitit-frontend-test
    "CLJSJ: reitit-frontend 0.11.0 (vendored unmodified under vs/vendor/cljs/reitit-frontend) — match-by-path with query
   parameters and fragment read through goog.Uri and goog.Uri.QueryData (vs/src/goog/Uri.vs, Uri/QueryData.vs), and
   its HTML5 history: start! (on-navigate for the current location), push-state (pushState, then on-navigate), and the
   back button — history.back(), whose popstate reaches reitit's goog.events listener on js/window as a task of the
   event loop — on eve.dom's headless document (vs.dom/headless!: no page)."
    (:require [clojure.test :refer [deftest is]]
              [vs.dom :as dom]
              [reitit.core :as r]
              [reitit.frontend :as rf]
              [reitit.frontend.history :as rfh]))

(dom/headless!)

(def router
     (r/router [["/" ::home]
                ["/users/:id" ::user]
                ["/files/*path" ::files]]))

(deftest match-with-query
         (let [m (rf/match-by-path router "/users/42?tab=posts&q=a%20b&q=c#top")]
              (is (= ::user (-> m :data :name)))
              (is (= {:id "42"} (:path-params m)))
              (is (= {:tab "posts" :q ["a b" "c"]} (:query-params m)))
              (is (= "top" (:fragment m))))
         (is (nil? (rf/match-by-path router "/nope")))
         (is (= "/users/1?b=2" (rf/set-query-params "/users/1?a=1" {:b 2})))
         (is (= "/users/7?x=1#f" (rf/match->path (rf/match-by-name router ::user {:id 7}) {:x 1} "f"))))

(def seen (atom []))

(def history
     (rfh/start! router
                 (fn [m _] (swap! seen conj (if m [(-> m :data :name) (:path-params m) (:query-params m)] :no-match)))
                 {:use-fragment false}))

(deftest push-and-back
         (is (= [[::home {} {}]] @seen))                    ; start!: the current location, http://localhost/
         (rfh/push-state history ::user {:id "1"})
         (rfh/push-state history ::files {:path "a/b.txt"} {:v "2"})
         (is (= "/files/a%2Fb.txt" (.-pathname js/location)))   ; reitit encodes a path param (encodeURIComponent)
         (is (= "?v=2" (.-search js/location)))
         (is (= [::files {:path "a/b.txt"} {:v "2"}] (last @seen)))
         (is (= "/users/9" (rfh/href history ::user {:id 9})))
         (.back js/history))                                 ; the popstate is a task: it runs after this code, in the loop

(dom/run!)

(deftest after-back
         (is (= 4 (count @seen)))
         (is (= [::user {:id "1"} {}] (last @seen)))
         (is (= "/users/1" (.-pathname js/location)))
         (rfh/stop! history))
