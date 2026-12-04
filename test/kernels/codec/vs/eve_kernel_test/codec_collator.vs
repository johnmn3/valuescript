;; codec_collator.vs — the TEST kernel for the eve.net.codec/encode check (vs/test/eve-kernel/run-codec): the shipped
;; kernel's module body (vs.kernel.wasm.kernel), less the shipped eve set's closure dispatch (ec_dispatch0…3: one run of
;; toolchain/eve-kernel numbers its own closures), and the codec test set — what eve.net.codec/encode reaches of
;; eve.net.codec + eve.net.bytes, compiled INTO the kernel by toolchain/eve-kernel (`--set codec`, GENERATED beside this
;; file), its dispatch with it. Built by scripts/kernel-rebuild with KERNEL_COLLATOR=vs.eve-kernel-test.codec-collator and
;; VS_LIB_ROOTS naming vs/test-kernels/codec (a language name: these are kernel DSL modules, marked {:vs/lang true} — docs/semantics.md).
;; Never shipped (core down Phase 2: the test of eve-core's maps, text and sequences).

(ns vs.eve-kernel-test.codec-collator {:vs/lang true}
  (:require [vs.kernel.wasm.kernel :as kernel]
            [vs.eve-kernel-test.eve-codec :as ec]))

(def shipped-dispatch '#{ec_dispatch0 ec_dispatch1 ec_dispatch2 ec_dispatch3})

;; `reduce into` as kernel.vs splices (its note: the two-vector concat fast path mis-orders)
(def module-body
  (reduce into []
    [(reduce (fn [acc f]
               (if (and (seq? f) (= 'wasm/defn (first f)) (contains? shipped-dispatch (second f))) acc (conj acc f)))
             [] kernel/module-body)
     ec/body]))

(def module-form
  (apply list (cons 'wasm/module module-body)))
