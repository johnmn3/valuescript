(ns vs.tool.lpy-prove
  "lpy-prove --ceiling <edn> | --gate <inferred-not-used> --baseline <log> --unit <log>
   Report the Layer-2 comparison for an lpy unit. Exit 0 when proven ⊆ inferred
   (the inferred set for mini_paths is the published tagger result if --mini is
   passed). Live prove-module of python.wasm is a separate, slow path (29MB slurp)
   and is not this command."
  {:vs/lang true}
  (:require [System :as System] [vs.toolchain.lpy-prove :as prove]
            [vs.toolchain.build-tags-py :as tags]))

(def mini-path "test/fixtures/build/mini/py/mini_paths.py")
(def mini-caps
  #{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
    "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"})

(defn- fail [msg]
  (println (str "lpy-prove: FAIL " msg))
  1)

(defn run
  [args]
  (cond
    (and (= (first args) "--ceiling") (= (count args) 2))
    (let [c (vs.core/read-string (slurp (second args)))]
      (println (str "lpy-prove: ceiling imports " (:import-count c)
                    " unknown " (count (:unknown c))
                    " proven " (count (:proven c))))
      (if (and (empty? (:unknown c)) (set? (:proven c))) 0 (fail "ceiling missing proven or has unknowns")))
    (and (= (first args) "--mini") (>= (count args) 5))
    ;; --mini --baseline <log> --unit <log>
    (let [m (into {} (map vec (partition 2 (rest args))))
          inferred (get-in (tags/tag-file mini-path) [:caps :lpy])
          baseline (prove/parse-wasi-trace (slurp (get m "--baseline")))
          unit (prove/parse-wasi-trace (slurp (get m "--unit")))
          proven (prove/proven-set unit baseline)
          d (prove/drift inferred proven)]
      (println (str "lpy-prove: inferred " (pr-str inferred)))
      (println (str "lpy-prove: proven   " (pr-str proven)))
      (println (str "lpy-prove: headroom " (pr-str (:headroom d))))
      (println (str "lpy-prove: extra    " (pr-str (:extra d))))
      (if (:ok? d) 0 (fail "proven is not a subset of inferred")))
    :else
    (fail "usage: lpy-prove --ceiling <edn> | --mini --baseline <log> --unit <log>")))

(System/exit (run (vec *command-line-args*)))
