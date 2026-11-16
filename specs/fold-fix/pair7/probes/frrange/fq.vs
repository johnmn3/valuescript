(ns fq (:require [clojure.string :as str]))
(def file (first (filter #(not= "--" %) *command-line-args*)))
(def text (slurp file))
(def r (vs.core/deferred-text-range text))
(println "size" (vs.core/file-range-size r))
(println "win" (vs.core/fr-win))
(println "tail" (vs.core/fr-tail-end r))
(def fd (vs.core/fr-open-stamped r))
(println "fd" fd)
(println "pread" (vs.core/fr-pread! r fd (vs.core/fr-win) 0 100))
(println "bytes" (pr-str (mmap/bytes (vs.core/fr-win) 20)))
(println "split" (pr-str (vs.core/rt-cs-split "a\nb\nx" "\n" 1)))
(println "pop" (pr-str (vs.core/prog--pop--1 (vs.core/rt-cs-split "a\nb\nx" "\n" 1))))
(println "walkb" (pr-str (vs.core/fr-walk-blocks r fd (fn [a ls] (+ a (count ls))) 0 0 1000)))
(println "restamp" (pr-str (vs.core/fr-restamp! r fd)))
(println "max" (vs.core/prog--max--2 0 (vs.core/fr-tail-end r)))
(println "wb-1M" (pr-str (vs.core/fr-walk-blocks r fd (fn [a ls] (+ a (count ls))) 0 0 1048576)))
(println "wb-1M+" (pr-str (vs.core/fr-walk-blocks r fd (fn [a ls] (+ a (count ls))) 0 0 1048700)))
(println "wb-3M" (pr-str (vs.core/fr-walk-blocks r fd (fn [a ls] (+ a (count ls))) 0 0 3000000)))
(println "wb-6M" (pr-str (vs.core/fr-walk-blocks r fd (fn [a ls] (+ a (count ls))) 0 0 6000000)))
(println "wb-tail" (pr-str (vs.core/fr-walk-blocks r fd (fn [a ls] (+ a (count ls))) 0 0 6855672)))
(defn my-walk [range g init]
  (let [size (vs.core/file-range-size range) a 0 b size]
    (let [e (vs.core/fr-tail-end range)]
      (let [fd (vs.core/fr-open-stamped range)]
        (try
          (let [r (vs.core/fr-walk-blocks range fd g init a e)]
            (vs.core/fr-restamp! range fd)
            r)
          (finally (wasi/close fd)))))))
(println "my-walk" (pr-str (my-walk r (fn [a ls] (+ a (count ls))) 0)))
(println "walk-all" (pr-str (vs.core/fr-walk r (fn [a ls] (+ a (count ls))) 0)))
(println "count" (vs.core/fr-range-count r))
(println "first" (vs.core/fr-range-first r))
