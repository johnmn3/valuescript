;; >4 GiB probe: a FileInputStream's available, skip past 4 GiB, then line-seq of the lines there
(ns lc4g (:require [clojure.java.io :as io]))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def skip-n (parse-long (second args)))
(with-open [in (io/input-stream file)]
  (println "available" (.available in))
  (println "skipped" (.skip in skip-n))
  (let [lines (doall (line-seq (io/reader in)))]
    (println "tail-lines" (count lines) (pr-str (take 3 lines)))))
