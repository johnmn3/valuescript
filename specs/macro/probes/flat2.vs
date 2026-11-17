;; eve.flat.chunk/pack's stages one at a time, each in a try: which one throws (the macro lane, after flat1's NPE)
(ns flatprobe2
  (:require [eve.flat.chunk :as fc]))
(defn step [label f]
  (try (let [r (f)] (println "OK" label (if (bytes? r) (str (count r) "B") (str (type r)))) r)
       (catch Throwable e (println "FAIL" label (class e) (ex-message e)) nil)))
(def inputs [[:k {:a 1}] [:vec [1 2 3]] [:str-map {"a" [1 2 3]}] [:station {"Station-1" [-1 1000 51 8]}]
             [:m407 (into {} (for [i (range 407)] [(str "Station-" i) [(- i) (* 1000 i) (+ i 50) (+ i 7)]]))]])
(doseq [[nm v] inputs]
  (let [rep (step (str nm " to-rep") #(@#'fc/to-rep v))
        sc  (step (str nm " scan") #(@#'fc/scan rep))
        bs  (step (str nm " build-chunk") #(@#'fc/build-chunk sc rep nil))]
    (step (str nm " open") #(fc/open bs))
    (step (str nm " pack") #(fc/pack v))))
