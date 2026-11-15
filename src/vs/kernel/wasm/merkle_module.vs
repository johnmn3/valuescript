;; merkle_module.vs — standalone module wrapper for merkle.wasm (built by vs/scripts/kernel-module-build, never
;; committed): field_bn254.vs + poseidon2.vs + merkle.vs bodies in one self-contained (wasm/module …) — its own
;; exported linear memory, no imports, no table, no start function — the shape W5 `:require-wasm` takes. The kernel
;; build splices the same bodies into kernel.vs.
;;
;; MEMORY. [0, 65536) is the module's own: the constants page, the field / Poseidon2 temporaries and the zero-hash
;; table (poseidon2.vs, field_bn254.vs, merkle.vs). A caller's buffers (leaves, work blocks, frontier states,
;; openings) go at 65536 and above. The memory starts at 2 pages (one free 64 KiB page) and grows to at most 32768
;; pages (2 GiB, every offset a positive i32): a caller that needs more calls mk_grow(delta_pages), which answers
;; the previous size in pages or -1 when refused (memory.grow's own contract).

(ns vs.kernel.wasm.merkle_module {:vs/lang true}
  (:require [vs.kernel.wasm.field_bn254 :as f]
            [vs.kernel.wasm.poseidon2 :as p2]
            [vs.kernel.wasm.merkle :as mk]))

;; The standalone module's own growth door (not spliced into the kernel, whose allocator grows its memory itself).
(def module-glue
  '[(wasm/defn mk_grow [delta_pages]
      (wasm/memory-grow delta_pages))])

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/memory data 2 32768)
        (cons '(wasm/export "memory" :memory data)
          (reduce into [] [f/body p2/body mk/body module-glue]))))))
