;; poseidon2_module.vs — standalone module wrapper for poseidon2.wasm (built by vs/scripts/kernel-module-build, never
;; committed): field_bn254.vs's body and poseidon2.vs's body in one self-contained (wasm/module …) with its own exported
;; linear memory, no imports — the shape test/aegis/kw1 and kw2 instantiate. The kernel build splices the same two
;; bodies into kernel.vs (imported shared memory).

(ns vs.kernel.wasm.poseidon2_module {:vs/lang true}
  (:require [vs.kernel.wasm.field_bn254 :as f]
            [vs.kernel.wasm.poseidon2 :as p2]))

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/memory data 2)
        (cons '(wasm/export "memory" :memory data)
          (reduce into [] [f/body p2/body]))))))
