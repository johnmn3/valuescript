;; collator.vs — the TEST kernel for the eve.net.xxh3 three-way check (vs/test/eve-kernel/run-xxh3): the shipped kernel's
;; module body (vs.kernel.wasm.kernel), less the shipped eve set's closure dispatch (ec_dispatch0…3: one run of
;; toolchain/eve-kernel numbers its own closures), and the xxh3 test set — eve.net.u64 + eve.net.xxh3 compiled INTO the
;; kernel by toolchain/eve-kernel (`--set xxh3`, GENERATED beside this file), its dispatch with it. Built by
;; scripts/kernel-rebuild with KERNEL_COLLATOR=vs.eve-kernel-test.collator and VS_LIB_ROOTS naming vs/test-kernels/xxh3
;; (a language name: these are kernel DSL modules, marked {:vs/lang true} — docs/semantics.md). Never shipped: the kernel has its own XXH3-128 (xxhash.vs xxh3_128), and the shipped kernel carries one
;; definition of a function.

(ns vs.eve-kernel-test.collator {:vs/lang true}
  (:require [vs.kernel.wasm.kernel :as kernel]
            [vs.eve-kernel-test.eve-net :as en]))

(def shipped-dispatch '#{ec_dispatch0 ec_dispatch1 ec_dispatch2 ec_dispatch3})

;; `reduce into` as kernel.vs splices (its note: the two-vector concat fast path mis-orders)
(def module-body
  (reduce into []
    [(reduce (fn [acc f]
               (if (and (seq? f) (= 'wasm/defn (first f)) (contains? shipped-dispatch (second f))) acc (conj acc f)))
             [] kernel/module-body)
     en/body]))

(def module-form
  (apply list (cons 'wasm/module module-body)))
