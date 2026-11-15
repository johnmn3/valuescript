;; aes_module.vs — standalone module wrapper for an aes.wasm: alloc.vs (for
;; `claim_region`, the S-box region) + aes.vs, over one env/memory import.
;; Same shape as set_module.vs / enc_probe_module.vs: vs-to-wat.vs requires a
;; ns that defines `module-form` as a quoted (wasm/module …) form.
;;
;; Purpose: a small, fast-to-compile module that carries only the AES
;; keystream code, so the cipher can be checked on its own (FIPS-197 KATs,
;; keystream parity) without rebuilding the full kernel. Nothing here ships:
;; kernel.vs splices aes/body into the kernel module itself. alloc.vs calls
;; sha256 (its ExtCID derivation hashes the seed: `(sha256 seed 41 digest)`),
;; so sha256.vs splices beside it, exactly as kernel.vs carries sha/body.
;;
;; Building: compile this file with vs-to-wat.vs under the kernel-slab
;; environment (the same env the kernel build uses), e.g.
;;   E="VS_AOT_KEEP_ENV=1 VS_WASM_RUNTIME=1 VS_WASM_KERNEL=1 \
;;      VS_AOT_DIR=$PWD/.work/kernel-aot VS_STREAM_COMPILE=1 \
;;      RUNTIME_SKIP_RESTORE=1 VS_KERNEL_MEMORY_MAX=32768"
;;   env $E vs src/vs/kernel/wasm/vs-to-wat.vs \
;;     src/vs/kernel/wasm/aes_module.vs /tmp/aes.wat
;; The AOT floor for aes.vs / aes_module.vs must already be present under
;; $VS_AOT_DIR.
;;
;; NB the ns is `aes_module` (underscore): vs-to-wat derives the ns from the
;; file path, and the AOT floor artifact is keyed by that derived name.

(ns vs.kernel.wasm.aes_module {:vs/lang true}
  (:require [vs.kernel.wasm.alloc  :as a]
            [vs.kernel.wasm.sha256 :as sha]
            [vs.kernel.wasm.aes    :as aes]))

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/import env/memory :memory 1 32768 :shared :as data)
        (concat a/body sha/body aes/body)))))
