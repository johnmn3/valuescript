;; ks_module.vs — collator for a STANDALONE ks.wasm: alloc.vs + sha256.vs +
;; aes.vs + ks.vs (sha256 rides because alloc.vs calls it — its ExtCID
;; derivation hashes the seed — exactly as kernel.vs carries sha/body)
;; plus a handful of PROBE fns whose plain loads/stores/copies/fills are the
;; K1 lowering's subjects. Compiled with RUNTIME_KEYSTREAM=1 the probes emit
;; `ks_*` shim calls (they carry no :raw-memory), while alloc/aes/ks stay raw
;; by their own marks — so the gate (test/v_ks_kernel_keystream_test.mjs)
;; can drive the shim through real lowered code without the kernel rebuild.
;; Compiled without the flag the same probes are plain wasm ops (the
;; passthrough control). Nothing here ships; kernel.vs splices ks/body itself.
;;
;; Usage: same recipe as aes_module.vs, plus RUNTIME_KEYSTREAM=1 for the K1 build.
;; NB the ns is underscore-spelled (vs-to-wat derives it from the file path).

(ns vs.kernel.wasm.ks_module {:vs/lang true}
  (:require [vs.kernel.wasm.alloc  :as a]
            [vs.kernel.wasm.sha256 :as sha]
            [vs.kernel.wasm.aes    :as aes]
            [vs.kernel.wasm.ks     :as ks]))

(def probes
  '[
     (wasm/defn ksp_store32 {:export true :return :none} [p v]
       (wasm/i32-store p v :memory data))
     (wasm/defn ksp_load32 {:export true} [p]
       (wasm/i32-load p :memory data))
     (wasm/defn ksp_store8 {:export true :return :none} [p v]
       (wasm/i32-store8 p v :memory data))
     (wasm/defn ksp_load8 {:export true} [p]
       (wasm/i32-load8-u p :memory data))
     (wasm/defn ksp_store64 {:export true :return :none} [p :- :i32 v :- :i64]
       (wasm/i64-store p v :memory data))
     (wasm/defn ksp_load64 {:export true :return :i64} [p]
       (wasm/i64-load p :memory data))
     (wasm/defn ksp_store_off {:export true :return :none} [p v]
       (wasm/i32-store p v :offset 8 :memory data))
     (wasm/defn ksp_load_off {:export true} [p]
       (wasm/i32-load p :offset 8 :memory data))
     (wasm/defn ksp_copy {:export true :return :none} [d s n]
       (wasm/memory-copy d s n :memory data))
     (wasm/defn ksp_fill {:export true :return :none} [d b n]
       (wasm/memory-fill d b n :memory data))
   ])

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/import env/memory :memory 1 32768 :shared :as data)
        (concat a/body sha/body aes/body ks/body probes)))))
