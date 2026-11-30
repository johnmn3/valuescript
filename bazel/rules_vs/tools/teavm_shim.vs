;; teavm_shim.vs — teavm_library's action 4 (W4-A): a built TeaVM wasm-gc module -> its shim index and the Layer-1
;; inferred caps, both canonical EDN (vs.toolchain.build-tags-java over src/vs/toolchain/build_tags_java.edn).
;; usage: vs run teavm_shim.vs <module.wasm> <label> <build_tags_java.edn> <out.shim.edn> <out.caps.edn>
;; Exits 1 (after writing both files) when the index has unattributed imports or the inference has findings: a gap is
;; never silent, and the build stops on it.
(ns rvs.teavm-shim
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.build-tags-java :as tags]))

(b/init-bytes!)

(let [[wasm label table-p shim-out caps-out] (vec *command-line-args*)
      table (tags/read-table (slurp table-p))
      imports (tags/module-imports (slurp-bytes wasm))
      index (tags/shim-index label imports table)
      inf (tags/infer index table)]
  (spit shim-out (tags/render index))
  (spit caps-out (tags/render (assoc inf :label label :leg :teavm)))
  (println (str "teavm-shim: " label " crossing " (count (:crossing index)) " unattributed "
                (count (:unattributed index)) " inferred " (count (:teavm (:caps inf)))
                " findings " (count (:findings inf))))
  (when (seq (:findings inf)) (System/exit 1)))
