(ns vs.tool.print-jar-digests
  "Print sha256 and byte size for two packs of the miniature vs_wasm_jar
   fixtures (W7 jar-caps). Run from the tree root:
     VS_ENGINE=wasmtime bin/vs run toolchain/print-jar-digests.vs"
  (:require [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]))

(defn- slurp-try [a b]
  (try (slurp a) (catch Exception e (slurp b))))

(def mini-lock
  (model/read-lock
   (slurp-try "test-fixtures/build/mini/bazel.lock.edn"
              "/test-fixtures/build/mini/bazel.lock.edn")))

(defn- report [label ns-name legs]
  (let [a (jar/pack-jar mini-lock label ns-name legs)
        b (jar/pack-jar mini-lock label ns-name legs)]
    (println (str label " bytes=" (count a) " sha=" (jar/jar-digest a)
                  " sha2=" (jar/jar-digest b) " equal=" (= a b)))))

(report "//src/mini:mini.core" "mini.core" {:vs "mini.core.vs-leg"})
(report "//src/mini:mini.app" "mini.app" {:vs "mini.app.vs-leg"})
(report "//:mini_paths" "mini_paths" {:lpy "mini_paths.lpy-leg"})
(println "OK")
