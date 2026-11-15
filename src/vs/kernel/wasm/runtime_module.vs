;; runtime_module.vs — collator for the standalone runtime.wasm.
;;
;; runtime.vs exposes a `body` var (a vector of DSL forms) holding the
;; R1 `runtime_*` ops PLUS its own `(wasm/import …)` forms (env/memory +
;; alloc/alloc_block). vs-to-wat.vs requires a ns that defines
;; `module-form` (a quoted (wasm/module …) form), so this file wraps
;; runtime.vs's `body` in one — exactly as kernel.vs wraps the kernel
;; child-module bodies.
;;
;; Unlike kernel.vs there is nothing to splice: runtime.vs's body is
;; already self-contained (it carries its imports inline so it compiles
;; as a separate module that legitimately imports kernel exports — see
;; runtime.vs header §39-47). So module-form is just (wasm/module <body…>).
;;
;; Usage (via build.mjs's runtime pass):
;;   ./bin/vs src/vs/kernel/wasm/vs-to-wat.vs \
;;     src/vs/kernel/wasm/runtime_module.vs /tmp/runtime.wat
;;
;; NB the filename uses an underscore (`runtime_module.vs`), not a
;; hyphen: vs-to-wat.vs derives the ns from the path verbatim, and the
;; loader's ns→path resolver munges hyphens to underscores. A hyphenated
;; filename would make `(require 'vs.kernel.wasm.runtime_module)` search
;; for `runtime_module.vs` and miss a `runtime-module.vs` on disk.

(ns vs.kernel.wasm.runtime_module {:vs/lang true}
  (:require [vs.kernel.wasm.runtime :as rt]))

;; THE K1 LEG (Act 5 U5.1 flip-trap lane, 2026-10-30): runtime.wasm is a committed input of every cut (bake.vs
;; `load-inputs` reads it beside kernel.wasm), so a K1 pair needs it lowered like the kernel and the five port
;; modules: scripts/kernel-module-build passes transpile's `{:keystream? true}` for it under KERNEL_KEYSTREAM=1 (its
;; default). The lowering emits `(call $ks_load32 p)` and its siblings; in a module that is not the kernel those
;; names must be imports, so the form declares the fourteen ks.vs shims here, bound to the bare local names the
;; lowering's call text uses — the same fourteen rows, signatures and aliases as wat-port.vs `ks-shim-imports` (the
;; port modules' copy; wat-port.vs runs its main at load, so it cannot be required from here). The bake binds a
;; runtime import by its export name (bake.vs `plan-closures-linked`, `kn-export`), and every kernel exports all
;; fourteen (ks.vs). Before this, runtime.wasm was the plaintext build (no ks import, no `ks_lowered`): 327 raw
;; loads/stores and 36 memory.copy/fill ran raw in the ON posture — `runtime_box_i32`'s raw payload store left
;; plaintext in a class-(d) block, which keyed readers decrypt to garbage (ks_enable_flip_test's run trap and its
;; corrupted pass counter).
(def ks-shim-imports
  '[(wasm/import kernel/ks_load8    [:i32]            :as ks_load8)
    (wasm/import kernel/ks_load16   [:i32]            :as ks_load16)
    (wasm/import kernel/ks_load32   [:i32]            :as ks_load32)
    (wasm/import kernel/ks_load64   [:i32] :- :i64    :as ks_load64)
    (wasm/import kernel/ks_load_f64 [:i32] :- :f64    :as ks_load_f64)
    (wasm/import kernel/ks_load_f32 [:i32] :- :f32    :as ks_load_f32)
    (wasm/import kernel/ks_store8   [:i32 :i32] :- :none :as ks_store8)
    (wasm/import kernel/ks_store16  [:i32 :i32] :- :none :as ks_store16)
    (wasm/import kernel/ks_store32  [:i32 :i32] :- :none :as ks_store32)
    (wasm/import kernel/ks_store64  [:i32 :i64] :- :none :as ks_store64)
    (wasm/import kernel/ks_store_f64 [:i32 :f64] :- :none :as ks_store_f64)
    (wasm/import kernel/ks_store_f32 [:i32 :f32] :- :none :as ks_store_f32)
    (wasm/import kernel/ks_copy     [:i32 :i32 :i32] :- :none :as ks_copy)
    (wasm/import kernel/ks_fill     [:i32 :i32 :i32] :- :none :as ks_fill)])

;; the shim imports go after runtime.vs's own (transpile collects every `wasm/import` of the body, in order), so its
;; 41 imports keep their indices. Nothing outside this file depends on that count or on those indices: the bake reads
;; the import count from the module (bake.vs `plan-closures-linked`, `map-rt-func`: `n-imports`) and binds every
;; runtime import to the kernel export of the same name (`kn-export`); the clofns call-indirect indexes the table
;; slots of runtime.vs's own `wasm/elem`, not function indices.
(def module-form
  (apply list (cons 'wasm/module (concat rt/body ks-shim-imports))))
