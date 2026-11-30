(ns rprobe (:require [vs.toolchain.records :as records]))
(doseq [p ["." "records" "/workspace/perf-native/records" "/workspace/perf-native" "/workspace" "/" "/tmp" (str (System/getenv "PWD") "/records")]]
  (println "probe" (pr-str p) "dir?" (records/dir? p) "list" (count (records/list-dir p))))
(println "PWD" (System/getenv "PWD"))
