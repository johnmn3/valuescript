(ns p4-slurp-init
  "P4: 1BRC-shaped top level -- slurp the input file and run a merge-ish
   reduction at top level. Every worker replays this whole init (transform.py
   extract_try_table_body replays the try_table body verbatim): the input is
   re-slurped per worker. Each _start execution prints SLURP-DONE-MARKER, so
   the marker count is the slurp count: must be 1, actually 1+N."
  (:require [vs.thread :refer [thread-future thread-join]]
            [clojure.string :as str]))
(def data-path (first *command-line-args*))
;; 1BRC-shaped: slurp input, parse lines, fold into a map, reduce.
(def data (slurp data-path))
(def lines (str/split-lines data))
(def merged
  (reduce (fn [acc line]
            (let [parts (str/split line #";")]
              (assoc acc (first parts) (second parts))))
          {} lines))
(println "SLURP-DONE-MARKER")
(println "merged=" (count merged) "lines=" (count lines))
;; One trivial future so transform.py finds its invoke dispatcher.
(println "future-probe=" (thread-join (thread-future (fn [] 1))))
(println "init-done")
