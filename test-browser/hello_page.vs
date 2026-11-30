(ns hello-page
  "The smallest DOM page program (a browser probe, also served beside a Worker): it renders one paragraph into #app and
   stamps the page's own clock at that render (performance.now(), the page's own object through vs.dom over eve.dom),
   so a driver reads first paint from the DOM — under jspi.js on the main thread and under worker.js (?worker=1)
   alike. Plain interop: the page's document and performance are page objects; their methods are the page's."
  (:require [vs.cljs :as j]
            [vs.dom :as dom]))

(let [doc (j/global "document")
      app (j/invoke doc "getElementById" "app")
      p (j/invoke doc "createElement" "p")
      t (j/invoke (j/global "performance") "now")]
  (j/invoke p "setAttribute" "id" "hello")
  (j/invoke p "setAttribute" "data-paint-ms" (str t))
  (j/invoke p "appendChild" (j/invoke doc "createTextNode" "hello from VSv2"))
  (j/invoke app "appendChild" p)
  (dom/flush!))

(dom/run!)
