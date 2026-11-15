;; field_bn254_module.vs — standalone module wrapper for field_bn254.wasm.
;;
;; Wraps field_bn254.vs's `body` in a self-contained (wasm/module …) with its
;; own exported linear memory, so it builds small+fast
;; (vs/scripts/kernel-module-build) and the parity test
;; (test/aegis/kw0_field_parity_test.js) can instantiate it with no imports.
;; Same shape as runtime_module.vs.
;;
;; The module provisions its own constants (no host seeding): every fe_*
;; export calls crypto_consts_ensure, whose winner runs crypto_consts_write —
;; defined in poseidon2.vs's consts-body (the round-constant regions + the
;; page's init, generated from poseidon2_consts.vs), spliced here beside the
;; field so the ensure links. Nothing else of poseidon2.vs comes in. The
;; kernel build splices field_bn254/body and poseidon2/body (which carries
;; consts-body) into kernel.vs (imported memory).

(ns vs.kernel.wasm.field_bn254_module {:vs/lang true}
  (:require [vs.kernel.wasm.field_bn254 :as f]
            [vs.kernel.wasm.poseidon2 :as p2]))

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/memory data 2)
        (cons '(wasm/export "memory" :memory data)
          (reduce into [] [f/body p2/consts-body]))))))
