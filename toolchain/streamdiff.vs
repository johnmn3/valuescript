(ns vs.tool.streamdiff
  "streamdiff <streamA> <streamB> — two generations' record streams compared record by record, in stream order:
   their names, their leaf CONTENT lists, and their modules' code with each i32.const that names one of the record's
   own leaves read as the leaf's bytes (vs.toolchain.code). Prints the record counts and the first differences:
     records <a> <b>
     name diffs <n> [(<k>, <name a>, <name b>), …]                 (the first 5)
     leaf-list diffs <n> [(<k>, <name>), …]                         (the first 5)
     code diffs (leaf immediates masked) <n> [(<k>, <name>), …]     (the first 10; records of the same name only)
   Run compiled, with a directory holding both streams preopened as
   `/`. Exit 0 · 1 a stream cannot be read · 2 usage." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.stream :as stream]
            [vs.toolchain.code :as code]
            [vs.toolchain.text :as text]))

(defn- read-stream [d]
  (let [st (try (stream/read-stream (slurp (str d "/all.rec")))
                (catch Exception e (println (str "STREAMDIFF: cannot read " d "/all.rec")) (System/exit 1)))]
    (when (:bad-tag st)
      (println (str "STREAMDIFF: bad tag " (:bad-tag st) " at " (:at st) " in " d "/all.rec"))
      (System/exit 1))
    st))

(defn- first-items [xs k] (text/listing (take k xs)))

(let [args (vec *command-line-args*) da (get args 0) db (get args 1)]
  (when (or (nil? da) (nil? db) (> (count args) 2))
    (println "usage: streamdiff <streamA> <streamB>")
    (System/exit 2))
  (let [a (read-stream da) b (read-stream db) n (min (:records a) (:records b))
        diffs (loop [k 0 names [] leaves [] codes []]
                (if (< k n)
                  (let [same (stream/same-name? a k b k)
                        names (if same names
                                  (conj names (text/tuple [(str k) (text/quote-str (stream/record-name a k))
                                                           (text/quote-str (stream/record-name b k))])))
                        leaves (if (stream/same-leaves? a k b k) leaves
                                   (conj leaves (text/tuple [(str k) (text/quote-str (stream/record-name a k))])))
                        codes (if (and same
                                       (not (code/same-code? (code/view (str da "/m" k ".wasm") a k)
                                                             (code/view (str db "/m" k ".wasm") b k))))
                                (conj codes (text/tuple [(str k) (text/quote-str (stream/record-name a k))]))
                                codes)]
                    (recur (+ k 1) names leaves codes))
                  [names leaves codes]))
        [names leaves codes] diffs]
    (println (str "records " (:records a) " " (:records b)))
    (println (str "name diffs " (count names) " " (first-items names 5)))
    (println (str "leaf-list diffs " (count leaves) " " (first-items leaves 5)))
    (println (str "code diffs (leaf immediates masked) " (count codes) " " (first-items codes 10)))))
