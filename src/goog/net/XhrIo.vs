(ns goog.net.XhrIo
  "goog.net.XhrIo — the class cljs-ajax's ajax.simple names as its default transport ((new goog.net.XhrIo) when a
   request carries no :api; CLJSJ, docs/cljs-compat/design.md §2.2). CLJSJ serves cljs-ajax's other transport,
   ajax.xml-http-request over XMLHttpRequest (vs.dom, the page's own XHR through the bridge); this class exists so the
   namespace naming it loads, and its instances carry none of Closure's XhrIo methods: a request through one fails the
   way cljs-ajax's protocol dispatch reports a missing impl. A request names its transport with :api
   (js/XMLHttpRequest.)." {:vs/lang true}
  (:require [vs.cljs :as j]))

(j/register-class! "goog.net.XhrIo" {:super "js.Object" :methods {}})

(def ctor
  (j/register-global! "goog.net.XhrIo"
    (j/make-ctor "goog.net.XhrIo" (fn [& _] (j/make-box "goog.net.XhrIo" [])) nil [])))
