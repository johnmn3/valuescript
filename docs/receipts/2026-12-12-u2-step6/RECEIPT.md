# U2 step 6 · the ^:unboxed claim, the emitter's half (2026-12-12, ET)

Ruling: out/u2.md 12:15 AM ET (PLAN §7 Q3): the emitter throws an ex-info naming the definition at a box site of a
^:unboxed def; no new compile-error path in jit_wasm.vs; unit 2 pins the positive half, the refusal is unit 7's.

Written (unbuilt, not linked):
- analyzer.vs: ty-unboxed-names, ty-meta-unboxed? (the :unboxed key in a meta form, as f1-meta-rebind? reads
  :dynamic/:redef), ty-unboxed-note! (vs-def-core, beside mx-def-loads-now!), ty-unboxed?, ty-unboxed-hook
  (installs the read into vs.jit-wasm). A declare before vs-def.
- jit_wasm.vs: w5-unboxed-fn / w5-unboxed-install! / w5-unboxed-def / w5-unboxed-set! / w5-unboxed-refuse!. Box
  sites: w5-emit-box-local (entry), w5-emit-as-boxed (when the produced type is a rung type), w5-emit-loop-at2 (the T1
  bail entry, bx >= 0). Message: "^:unboxed <ns/name>: a scalar is boxed at <site>", data {:def :at}.
- jit/runtime_abi.vs def-module-for: (w5-unboxed-set! (def-name-id node)) beside w5-ty-def-set!.
- Not touched: backend.vs's DSL twins (d-emit-box-local etc.). The claim is the byte emitter's; name it if C wants the twin.
- Scope note: w5-unboxed-def stays set until the next def-module-for, so a closure lifted out of an ^:unboxed def and
  framed before the next def is under the claim too.

Pin: test/xfail/type-system/u2/u2_unboxed_claim_test.vs (TS-U2.10), positive only. Dev image (pair 95a011ef, which
carries none of this): PASS 6/6, so the meta itself changes no answer. The throw is visible only after a pair build.

Checks: paren balance 0 on all three files. corpus-emit: see docs/receipts/2026-12-12-u2-ce/ (run under flock).
