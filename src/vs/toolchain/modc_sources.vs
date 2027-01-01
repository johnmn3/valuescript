(ns vs.toolchain.modc-sources
  "The module translator's sources, in the order they are read (src/engine/emit-c/modc-vs), and their digest: what
   toolchain/modc-seed.vs makes src/engine/aot/vs-modc-seed.c from, and what test/vs/modc_seed_test.vs holds that file to.
   Paths are from the tree's root."
  {:vs/lang true}
  (:require [vs.toolchain.sha256 :as sha256]))

(def files
  (vec (map (fn [n] (str "src/engine/emit-c/modc-vs/" n ".vs"))
            ["ops" "base" "wasm" "check" "emit" "names" "prelude" "ir" "adapters" "main"])))

(defn digest
  "the sha256 over the sources and the spelling they are written in, a `<sha256> <path>` line each"
  []
  (sha256/hex (apply str (map (fn [f] (str (sha256/hex (slurp f)) " " f "\n")) (conj files "src/vs/toolchain/modc_surface.vs")))))
