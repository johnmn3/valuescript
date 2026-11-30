;; edge probe: every line of a file via line-seq, readLine, or BufferedReader's -readLines batches; over a file
;; reader (io/reader path) or a stream reader (io/reader of an input-stream); one per output line
(ns lsedge (:require [clojure.java.io :as io]))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def mode (second args))
(def src (nth args 2 "file"))
(defn rdr [] (if (= src "stream") (io/reader (io/input-stream file)) (io/reader file)))
(def lines (with-open [r (rdr)]
             (cond (= mode "rl") (loop [acc []] (let [l (.readLine r)] (if (nil? l) acc (recur (conj acc l)))))
                   (= mode "rls") (loop [acc []] (let [v (vs.interop/invoke r "-readLines")] (if (nil? v) acc (recur (into acc v)))))
                   :else (doall (line-seq r)))))
(doseq [l lines] (println l))
