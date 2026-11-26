(ns proxy-page
  "P1 proof page (driven by proxy_test.cjs on the page host, dom.html + dom.js): plain interop over vs.dom (eve.dom) —
   the program creates a REAL node on the page (document.createElement, a page-made node), sets a property, calls a
   method with a node argument, constructs a page-side object (a real Map, `new` on the page's constructor), reads
   values back, reads a computed style, passes an options map with keyword keys as data, catches a page-side error as
   a thrown error, and receives a mutation-observer batch and a real rAF timestamp — the page calling the program's
   functions back. Each step prints one PX- line the driver asserts; the driver also reads the page's own DOM, so the
   node must really be there."
  (:require [vs.cljs :as j]
            [vs.dom :as dom]
            [eve.dom.core :as core]))

(let [doc (j/global "document")
      body (j/get-prop doc "body")
      el (j/invoke doc "createElement" "section")]
  (println (str "PX-NODE id=" (:h (core/meta-of el))))
  (j/set-prop! el "id" "px-node")
  (j/invoke el "setAttribute" "data-proof" "yes")
  (j/set-prop! el "textContent" "hello px")
  (j/set-prop! el "style" "color: rgb(1, 2, 3);")
  (j/invoke body "appendChild" el)
  (println (str "PX-READ id=" (j/get-prop el "id")
                " attr=" (j/invoke el "getAttribute" "data-proof")
                " text=" (j/get-prop el "textContent")))
  ;; a page-side object, constructed: a real Map, `new` on the page's own constructor
  (let [m (j/construct (j/global "Map"))]
    (j/invoke m "set" "k" 2)
    (println (str "PX-MAP get=" (j/invoke m "get" "k") " size=" (j/get-prop m "size"))))
  ;; a computed style: window.getComputedStyle(el).getPropertyValue("color")
  (let [cs (j/invoke (j/global "window") "getComputedStyle" el)]
    (println (str "PX-STYLE color=" (j/invoke cs "getPropertyValue" "color"))))
  ;; an options map with keyword keys crosses as data (a keyword by its name)
  (let [u (j/construct (j/global "URLSearchParams") (j/to-js {:seed "px"}))]
    (println (str "PX-DATA seed=" (j/invoke u "get" "seed"))))
  ;; a page-side failure is an answer, thrown here: querySelector of an invalid selector throws on the page (a queued
  ;; call's failure — appendChild of a non-node — is counted on the page, not answered, as eve.dom queues it)
  (println (str "PX-ERR " (try (j/invoke doc "querySelector" "[[") "not-caught"
                               (catch :default e "caught"))))
  ;; the page calling the program back: a mutation observer on body first, then the mutation, then a real rAF
  (let [mo (j/construct (j/global "MutationObserver")
                        (fn [entries _]
                          (let [es (j/to-clj entries)]
                            (println (str "PX-OBS n=" (count es) " type=" (j/get-prop (first es) "type"))))))]
    (j/invoke mo "observe" body (j/to-js {:childList true})))
  (j/invoke body "appendChild" (j/invoke doc "createElement" "i"))
  (dom/request-animation-frame! (fn [ts] (println (str "PX-RAF ts=" ts))))
  (println "PX-DONE")
  (dom/run!))
