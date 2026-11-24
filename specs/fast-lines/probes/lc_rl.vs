;; generic line microbench: .readLine in a loop; count lines, sum the 3rd comma field
(ns lc-rl (:require [clojure.string :as str] [clojure.java.io :as io]))
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn field3 [line] (parse-long (subs line (inc (str/last-index-of line ",")))))
(def t0 (System/nanoTime))
(def r (with-open [rdr (io/reader file)]
         (loop [n 0 s 0] (let [l (.readLine rdr)] (if (nil? l) [n s] (recur (inc n) (+ s (field3 l))))))))
(println "lines" (first r) "sum" (second r))
(println "ms" (quot (- (System/nanoTime) t0) 1000000))
