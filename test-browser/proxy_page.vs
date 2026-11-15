(ns proxy-page
  "P1 proof page (driven by proxy_test.cjs on the vs.dom page host, dom.html + dom.js): through the NEW proxy
   ops alone — vs.dom's px-global / px-get / px-set! / px-call / px-new — the program creates a REAL node on
   the page (document.createElement called through the executor: a page-made node, not a shadow node), sets a
   property, calls a method with a node argument, constructs a page-side object (a real Map), reads values
   back through blocking queries, reads a computed style through raw ops, passes an options map with keyword
   keys as data, catches a page-side error as a thrown js.Error, and receives a real rAF timestamp and a
   mutation-observer batch through the forwarding channels. Each step prints one PX- line the driver asserts;
   the driver also reads the page's own DOM, so the node must really be there."
  (:require [vs.dom :as dom]))

(let [doc (dom/px-global "document")
      body (dom/px-get doc "body")
      el (dom/px-call doc "createElement" "section")]
  (println (str "PX-NODE id=" (dom/id-of el)))
  (dom/px-set! el "id" "px-node")
  (dom/px-call el "setAttribute" "data-proof" "yes")
  (dom/px-set! el "textContent" "hello px")
  (dom/px-set! el "style" "color: rgb(1, 2, 3);")
  (dom/px-call body "appendChild" el)
  (println (str "PX-READ id=" (dom/px-get el "id")
                " attr=" (dom/px-call el "getAttribute" "data-proof")
                " text=" (dom/px-get el "textContent")))
  ;; a page-side object, constructed: a real Map, through px-new on the global constructor
  (let [m (dom/px-new (dom/px-global "Map"))]
    (dom/px-call m "set" "k" 2)
    (println (str "PX-MAP get=" (dom/px-call m "get" "k") " size=" (dom/px-get m "size"))))
  ;; a computed style through raw ops: window.getComputedStyle(el).getPropertyValue("color")
  (let [win (dom/px-global "window")
        cs (dom/px-call win "getComputedStyle" el)]
    (println (str "PX-STYLE color=" (dom/px-call cs "getPropertyValue" "color"))))
  ;; an options map with keyword keys crosses as data (px-encode: a keyword by its name)
  (let [u (dom/px-new (dom/px-global "URLSearchParams") {:seed "px"})]
    (println (str "PX-DATA seed=" (dom/px-call u "get" "seed"))))
  ;; a page-side failure is an answer, thrown here: appendChild of a non-node throws on the page
  (println (str "PX-ERR " (try (dom/px-call body "appendChild" 42) "not-caught"
                               (catch :default e "caught"))))
  ;; the forwarding channels: a mutation observer on body first, then the mutation, then a real rAF
  (dom/px-observe! body "mutation"
                   (fn [entries]
                     (println (str "PX-OBS n=" (count entries) " type=" (get (first entries) "type"))))
                   {:childList true})
  (dom/px-call body "appendChild" (dom/px-call doc "createElement" "i"))
  (dom/px-raf! (fn [ts] (println (str "PX-RAF ts=" ts))))
  (println "PX-DONE")
  (dom/run!))
