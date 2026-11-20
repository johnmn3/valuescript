;; REGRESSION (2026-11-15): a form whose scope close releases more than 65535 values must return.
;; Before the tally.vs tl_zp_drain leftover-loop fix, pair 6 printed "n 65600" and spun forever in the close.
;; PASS = every CLOSE line prints and the run exits 0; each close-ms should be a few ms per 1k lines.
(ns split-scope-close-regress
  (:require [clojure.string :as cs]))
(def t (atom (System/nanoTime)))
(defn lap! [] (let [n (System/nanoTime) d (quot (- n @t) 1000000)] (reset! t n) d))
(let [v (cs/split-lines (apply str (repeat 65600 "ab\n")))] (println "n" (count v) "build-ms" (lap!)))
(println "CLOSE 65600 close-ms" (lap!))
(let [v (cs/split-lines (apply str (repeat 200000 "ab\n")))] (println "n" (count v) "build-ms" (lap!)))
(println "CLOSE 200000 close-ms" (lap!))
(let [v (vec (map str (range 200000)))] (println "n" (count v) "build-ms" (lap!)))
(println "CLOSE vec200000 close-ms" (lap!))
(println "REGRESS DONE")
