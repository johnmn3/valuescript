;; kcoll.vs — the kernel's collection helpers (cnt dispatches count on the block type tag; vc/vcn/tb),
;; used by vs.kernel-collections (knc).
;; These bodies run INSIDE the kernel module: kernel.vs splices `body`, so
;; the K1 build lowers them like every other kernel fn and their slab reads
;; and writes go through the same path. (Run as a separate module doing RAW
;; loads/stores over the shared memory, they would stage ciphertext for the
;; wrong position under K1.)
;; The bodies were generated from WAT by wat-to-vs.vs (raw pipeline): imports
;; dropped (the kernel defines every callee), `kk/` prefixes stripped,
;; private helpers prefixed `coll-` for the flat splice namespace.
;; vs.kernel-k-twins hands knc these exports.

(ns vs.kernel.wasm.kcoll {:vs/lang true})

(def body
  '[(wasm/defn cnt [root]
    (wasm/let [t (read_block_type_tag root)] (wasm/when (wasm/= t 18) (wasm/return (vec_count root))) (wasm/when (wasm/= t 237) (wasm/return (hm_count root))) (wasm/when (wasm/= t 19) (wasm/return (list_count root))) 0))

     (wasm/defn vc []
    (vec_create))

     (wasm/defn vcn [root]
    (cnt root))

     (wasm/defn tb [abs]
    (wasm/i32-load8-u abs))
   ])
