# U2 step 6 · the backend.vs twins of the three box sites (2026-12-12, ET)

Written (unbuilt): src/vs/wasm/backend.vs, the DSL twins call vs.jit-wasm's w5-unboxed-refuse! at the same three sites
as the byte emitter (4be47e7937):
- d-emit-as-boxed: when the produced type is a rung type;
- d-box-local: at entry, naming long / double;
- d-emit-loop-at2: the T1 bail entry (bx >= 0).
Also: jit_wasm.vs w5-emit-box-local names the double through (w6-mt-dbl), not a 0xF3 literal, so the step adds no class-code
line (u2_table_census_test.vs).

Checks: TIER1 on push; corpus-emit wasm/backend.vs and jit_wasm.vs in docs/receipts/2026-12-12-u2-ce2/.
