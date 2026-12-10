(ns vs.tool.lpy-grant
  "lpy-grant --check [--map <edn>] | --map-wasm <wasm> --digest HEX --out <edn>
   | --prepare --wasm PATH --out-dir DIR
   The :lpy spawn-grant tool (W4-B). Exit 0 when the world checks. Does not widen the grant."
  {:vs/lang true}
  (:require [System :as System] [vs.toolchain.lpy-grant :as g]))

(def grant-path "docs/bazel-lanes/w4-basilisp/spawn-grant.edn")
(def map-path "docs/bazel-lanes/w4-basilisp/evidence/python.wasm-ceiling.edn")

(defn- fail [msg]
  (println (str "lpy-grant: FAIL " msg))
  1)

(defn- load-grant []
  (let [m (vs.core/read-string (slurp grant-path))]
    {:grant (:grant m) :budget (:budget m)}))

(defn run
  [args]
  (try
    (let [a (vec args)]
      (cond
        (or (empty? a) (= (first a) "--help"))
        (do (println "usage: lpy-grant --check [--map <edn>] | --map-wasm <wasm> --digest HEX --out <edn> | --prepare --wasm PATH --out-dir DIR") 0)

        (= (first a) "--check")
        (let [mp (if (and (>= (count a) 3) (= (nth a 1) "--map")) (nth a 2) map-path)
              cmap (vs.core/read-string (slurp mp))
              gf (load-grant)
              roots (g/check-world! {:map cmap :grant (:grant gf) :budget (:budget gf)})]
          (println (str "lpy-grant: check-world! ok; ceiling " (count (:proven cmap))
                        " grant " (count (:grant gf))
                        " effective " (count (g/effective-reach (:proven cmap) (:grant gf)))
                        " roots preopens=" (:preopens roots)
                        " env=" (pr-str (:env roots))
                        " random=" (pr-str (:secure-random roots))))
          0)

        (= (first a) "--map-wasm")
        (let [wasm (nth a 1)
              digest (if (and (>= (count a) 4) (= (nth a 2) "--digest")) (nth a 3) "")
              out (if (and (>= (count a) 6) (= (nth a 4) "--out")) (nth a 5) map-path)
              b (slurp-bytes wasm)
              cmap (g/capability-map b digest)]
          (spit out (pr-str cmap))
          (println (str "lpy-grant: wrote ceiling imports " (:import-count cmap)
                        " proven " (count (:proven cmap))))
          0)

        (= (first a) "--prepare")
        (let [idx (.indexOf a "--wasm")
              j (.indexOf a "--out-dir")]
          (if (or (neg? idx) (neg? j))
            (fail "prepare needs --wasm and --out-dir")
            (let [wasm (nth a (inc idx))
                  outd (nth a (inc j))
                  b (slurp-bytes wasm)
                  deny (g/denied-names g/spawn-grant)
                  funcs (g/stub-funcs-from-module b deny)
                  stubs (g/stub-wasm funcs)
                  spans (g/import-spans b)
                  patches (g/patch-offsets spans deny)]
              (spit (str outd "/stubs.wasm") stubs)
              (spit (str outd "/patch.edn") (pr-str {:denied-module g/denied-module :patches patches}))
              (spit (str outd "/denied-names.edn") (pr-str (vec (sort deny))))
              (println (str "lpy-grant: prepare stubs " (count funcs)
                            " patches " (count patches)
                            " out " outd))
              0)))

        :else
        (fail "usage: lpy-grant --check [--map <edn>] | --map-wasm <wasm> --digest HEX --out <edn> | --prepare --wasm PATH --out-dir DIR")))
    (catch Exception e
      (fail (or (.getMessage e) (str e))))))

(System/exit (run (vec *command-line-args*)))
