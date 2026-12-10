(ns vs.tool.kept
  "kept <stream-dir> — the records of a linked stream whose module is 0 bytes (or missing): the members THE LINK keeps
   from the template (DROP_HC or invalid-zeroed). One line each, `<k> <form> <kind> <name> <owner>`, where <owner> is
   the record's own name or, for a closure record (`clo-<hash>`, a content-hashed cid no template member carries), the
   nearest preceding named record (its enclosing defn). Last line: `KEPT <n> of <records>`. Same output as
   vs/scripts/the-link/kept.py; run compiled, with the stream's parent preopened as `/`. Exit 0 · 1 the stream cannot
   be read · 2 usage." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.stream :as stream])
  (:refer-clojure :exclude [aget]))

(defn- fail [msg] (println msg) (System/exit 1))

(let [args (vec *command-line-args*) d (get args 0)]
  (when (or (nil? d) (> (count args) 1))
    (println "usage: kept <stream-dir>")
    (System/exit 2))
  (let [st (try (stream/read-stream (slurp (str d "/all.rec"))) (catch Exception e (fail (str "KEPT: cannot read " d "/all.rec"))))
        _ (when (:bad-tag st) (fail (str "bad tag " (:bad-tag st) " at " (:at st))))
        n (:records st)
        kept (loop [k 0 owner "None" out []]                    ; a closure before any named record: `None`, as kept.py printed
               (if (< k n)
                 (let [nm (stream/record-name st k) clo (.startsWith nm "clo-") owner (if clo owner nm)]
                   (recur (+ k 1) owner (if (< (stream/file-size (str d "/m" k ".wasm")) 1)
                                          (conj out (str k " " (aget (:form st) k) " " (aget (:kind st) k) " " nm " " owner))
                                          out)))
                 out))]
    (doseq [line kept] (println line))
    (println (str "KEPT " (count kept) " of " n))))
