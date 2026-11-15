(ns hello-page
  "The smallest vs.dom page program (a browser probe, also served beside a Worker): it renders one paragraph into #app (node 6) and stamps the page's own clock at
   that render (performance.now(), read through the DOM proxy executor), so a driver reads first paint from the DOM —
   under jspi.js on the main thread and under worker.js (?worker=1) alike. Staged by scripts/stage-front-end; driven
   by test/front_end/probe_test.py."
  (:require [vs.dom :as dom]))

(let [app (dom/handle 6)
      p (dom/create-element! "p" nil)
      t (dom/px-call (dom/px-global "performance") "now")]
  (dom/set-attr! p "id" "hello")
  (dom/set-attr! p "data-paint-ms" (str t))
  (dom/append-child! p (dom/create-text! "hello from VSv2"))
  (dom/append-child! app p)
  (dom/flush!))

(dom/run!)
