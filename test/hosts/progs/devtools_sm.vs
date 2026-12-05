(ns devtools-sm
  "The program test/hosts/browser/devtools_sourcemap_test.py debugs in Chromium's DevTools protocol: compiled as a page
   build is (`vs compile --debug --sourcemap` with VS_SOURCEMAP_EMBED=1 and VS_SOURCEMAP_HYDRATE=1), it runs on the page's thread
   (dom.html under jspi.js) and ticks every 100 ms until the test is done with it, so a breakpoint set at any time is
   hit: `tick` (this file), `mapv` (vs.core, core.vs), `crc32-portable` (eve, vendor/eve/src/eve/crc32.cljc, from the
   served eve stream) each run every tick."
  (:require [vs.host :as host]
            [eve.crc32 :as crc]))

(defn tick [n]
  (let [v (mapv inc (range n))
        b (byte-array (map (fn [x] (bit-and x 0xFF)) v))]
    (+ (reduce + v) (crc/crc32-portable b 0 (count b)))))

(def ticks (atom 0))

(js/setInterval (fn [] (let [r (tick 5)] (when (= 1 (swap! ticks inc)) (println (str "tick:" r))))) 100)

(run-loop!)
