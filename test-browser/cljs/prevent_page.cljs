(ns prevent-page
    "L18 C6 (HOST-06) in a real page (vs/term/hosts/browser/dom.html + jspi.js, driven by prevent_test.cjs): a click listener
   that calls (.preventDefault e) with NO prevent-default! declaration ahead of time. Needs no library but vs.dom (the
   cljs-ajax / reitit page, bridge_page.cljs, carries the same anchor for browser_test.cjs). The page reads the results
   from the DOM; the program prints READY when its first render is on the page.")

(defn el [id] (.getElementById js/document id))
(defn set-text! [id s] (set! (.-textContent (el id)) s))

(def away-clicks (atom 0))
(def stops (atom 0))

(let [app (el "app")
      mk (fn [tag attrs text]
             (let [n (.createElement js/document tag)]
                  (doseq [[k v] attrs] (.setAttribute n (name k) v))
                  (.appendChild n (.createTextNode js/document text))
                  n))
      a (mk "a" {:id "away" :href "/elsewhere"} "away")
      count-span (mk "span" {:id "away-count"} "0")
      inner (mk "button" {:id "inner"} "inner")
      outer (mk "div" {:id "outer"} "")
      stop-span (mk "span" {:id "stop-count"} "0")]
     (.addEventListener a "click" (fn [e] (.preventDefault e) (swap! away-clicks inc) (set-text! "away-count" (str @away-clicks))))
  ;; stopPropagation likewise: the outer listener must not see a click the inner one stopped
     (.addEventListener inner "click" (fn [e] (.stopPropagation e)))
     (.addEventListener outer "click" (fn [_] (swap! stops inc) (set-text! "stop-count" (str @stops))))
     (.appendChild outer inner)
     (.appendChild app a)
     (.appendChild app count-span)
     (.appendChild app outer)
     (.appendChild app stop-span))

(println "READY")

;; clj-kondo/ignore reason: vs.dom is a ValueScript runtime namespace (implemented
;; in .vs, loaded by the VS cljs test harness before this file); it is not a source
;; namespace in this repo and cannot be required from here.
#_{:clj-kondo/ignore [:unresolved-namespace]}
(vs.dom/run!)
