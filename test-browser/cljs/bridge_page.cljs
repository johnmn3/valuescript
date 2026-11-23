(ns bridge-page
    "CLJSJ Phase 3 in a real page (vs/term/hosts/browser/dom.html, the vs.dom bridge; driven by browser_test.cjs): hiccup
   rendered to the page's DOM with listeners that fire on the page's own input, reitit's HTML5 history over the page's
   history (pushState from the program, popstate from the browser's back button), and a cljs-ajax GET through
   ajax.simple over the page's XMLHttpRequest against the local server (serve.py). The page reads the results from the
   DOM; the program prints READY when its first render is on the page."
    (:require [reitit.core :as r]
              [reitit.frontend.history :as rfh]
              [ajax.simple :as ajax]
              [ajax.formats :as f]
              [ajax.xml-http-request]
              [clojure.string]))

(defn el [id] (.getElementById js/document id))
(defn set-text! [id s] (set! (.-textContent (el id)) s))

(defn render
      "hiccup -> a DOM node: [:tag {attrs, :on-<event> fn} children…], strings and numbers as text nodes"
      [h]
      (if (vector? h)
          (let [tag (name (first h))
                attrs (if (map? (second h)) (second h) {})
                kids (if (map? (second h)) (drop 2 h) (rest h))
                node (.createElement js/document tag)]
               (doseq [[k v] attrs]
                      (let [k (name k)]
                           (if (clojure.string/starts-with? k "on-")
                               (.addEventListener node (subs k 3) v)
                               (.setAttribute node k v))))
               (doseq [k kids] (.appendChild node (render k)))
               node)
          (.createTextNode js/document (str h))))

(def clicks (atom 0))
(def away-clicks (atom 0))

(def router (r/router [["/" ::home] ["/dom.html" ::page] ["/users/:id" ::user]]))

(declare history)

(.appendChild (el "app")
              (render [:div
                       [:button {:id "inc" :on-click (fn [_] (swap! clicks inc) (set-text! "count" (str @clicks)))} "+"]
                       [:span {:id "count"} "0"]
                       [:input {:id "in" :on-input (fn [e] (set-text! "echo" (.-value (.-target e))))}]
                       [:span {:id "echo"} ""]
                       [:button {:id "push" :on-click (fn [_] (rfh/push-state history ::user {:id "5"}))} "user 5"]
                       ;; L18 C6: a click listener that calls (.preventDefault e) with NO prevent-default! declaration ahead
                       [:a {:id "away" :href "/elsewhere"
                            :on-click (fn [e] (.preventDefault e) (swap! away-clicks inc) (set-text! "away-count" (str @away-clicks)))}
                        "away"]
                       [:span {:id "away-count"} "0"]
                       [:span {:id "route"} ""]
                       [:pre {:id "ajax"} ""]]))

(def history
     (rfh/start! router
                 (fn [m _] (set-text! "route" (if m (str (name (-> m :data :name)) " " (pr-str (:path-params m))) "none")))
                 {:use-fragment false}))

(ajax/ajax-request {:uri "dom.html" :method :get :response-format (f/text-response-format)
                    :handler (fn [[ok body]]
                                 (set-text! "ajax" (str ok " " (clojure.string/includes? body "<div id=\"app\">"))))
                    :api (js/XMLHttpRequest.)})

(println "READY")

;; clj-kondo/ignore reason: vs.dom is a ValueScript runtime namespace (implemented
;; in .vs, loaded by the VS cljs test harness before this file); it is not a source
;; namespace in this repo and cannot be required from here.
#_{:clj-kondo/ignore [:unresolved-namespace]}
(vs.dom/run!)
