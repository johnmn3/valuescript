(ns vs.kernel.wasm.slab-io
  "slab-io — Z4: slab-resident handle-io replacements (P23 WP-E / Z4), authored in the wasm DSL.

   The DSL source of `slab-io.wat` (VS-DSL phase 2 pilot). `module-form` handed to
   `vs.wasm.transpile/vs-to-wat` and assembled by wabt (`wat2wasm --enable-threads --enable-exceptions`,
   bake-cut's flags) is byte-identical to the assembled `slab-io.wat`; `scripts/dsl-port-gate slab-io`
   proves it. The filename takes an underscore (`slab_io.vs`): the ns→path resolver maps `-` to `_`
   (vs-wasm-leg `lib_chain`, the same constraint set_module.vs records).

   Linked into the hostless artifact by the bake; the exported bodies RESOLVE vs1's residual
   handle-io imports in-module:

     u.tr  -> tr   truthiness over a SLAB value. The JS wiring (jit_host.js:2332) decodes via fv()
                   to cover JS handles; hostless there is no JS process to mint a handle, so the slab
                   legs are total: 0 (P44 nil sentinel) -> 0, NIL block (kernel eve_is_nil) -> 0,
                   BOOL_FALSE typekey (0x88888888, kernel_native_coll.js:122) -> 0, everything else
                   -> 1. A negative i32 (a handle) reaching this body hostless is a bug by
                   construction -> trap loudly.

     k.vj  -> resolved straight to kernel vec_conj_off by the bake (no body here). The AOT-RED
                   refutation (P23 lane ledger, 2026-07-24) was the NODE leg: tagFloat float forms
                   ride negative-i32 JS handles there, and bare vec_conj_off's eager-seal read traps
                   OOB on them. Hostless, handles cannot exist (they are minted only by the JS import
                   wiring), so the bare kernel body is the correct and total resolution — exactly the
                   \"re-bakes when Z4 kills operand handles\" disposition the ledger records.

     k.amc         NOT transcribed — anodeMetaCreate is a JS-heap decoder (kernel_native_coll.js:1437:
                   JS object / '._type map' array -> slab MAP-form). Its death is EMIT-side at the flip
                   regen: the analyzer path produces meta as a slab MAP-form directly
                   (formMapCreate/kw are already baked in-module), and the import vanishes with its
                   call sites.

   Constraints: no globals, no call_indirect, no data/start (linker-checked)." {:vs/lang true})

(def module-form
  '(wasm/module
     (wasm/import env/memory :memory 1 32768 :shared)
     (wasm/import kernel/eve_is_nil [:i32] :- :i32)

     (wasm/defn tr {:export true :return :i32} [off]
       (wasm/when (wasm/zero? off) (wasm/return 0))
       ;; a JS handle (negative) cannot exist hostless — trap, never guess
       (wasm/when (wasm/< off 0) (wasm/unreachable))
       (wasm/when (wasm/not= 0 (kernel/eve_is_nil off))
         (wasm/return 0))
       (wasm/when (wasm/= (wasm/i32-load off) -2004318072)   ;; BOOL_FALSE
         (wasm/return 0))
       1)))
