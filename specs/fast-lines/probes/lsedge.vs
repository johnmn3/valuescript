;; edge probe: every line of a file via line-seq, then via readLine; one per output line
(ns lsedge (:require [clojure.java.io :as io]))
(def file (first (filter #(not= "--" %) *command-line-args*)))
(def mode (second (filter #(not= "--" %) *command-line-args*)))
(def lines (if (= mode "rl")
             (with-open [r (io/reader file)] (loop [acc []] (let [l (.readLine r)] (if (nil? l) acc (recur (conj acc l))))))
             (with-open [r (io/reader file)] (doall (line-seq r)))))
(doseq [l lines] (println l))
