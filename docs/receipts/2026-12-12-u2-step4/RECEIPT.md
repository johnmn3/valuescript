# U2 step 4 · THE TYPED ENTRY, the records and the signatures (2026-12-12, ET)

Ruling: out/u2.md 12:15 AM ET: the typed / typed-call record lines (src/vs/toolchain/records.vs, as unit 5 did its Q
rows) and the boot.vs change are unit 2's. Written, unbuilt, not linked. D10-19 F2 is not fixed (see
docs/receipts/2026-12-12-u2-f2/); PLAN §9 item 5's order is C's at landing.

Written:
- analyzer.vs: ty-typed-sigs over ty-summary / ty-read (one fixed arm of at most 8 params; :long / :double kept, a Num
  class variable under :Num or :Arith instantiated long then double, else "any"; an instance with no scalar dropped; []
  for a def defined twice or ^:dynamic / ^:redef: ty-def-counts / ty-rebind-names, noted by vs-def-core through
  ty-unboxed-note!), installed into vs.jit-wasm (ty-typed-hook); ty-typed-rows-arm! / ty-typed-rows-take for THE LINK.
- jit_wasm.vs: w5-typed-sigs (§2.2 (c)'s name), w5-typed-sig-text ("long,long>long"), the typed rows
  (w5-typed-rows-arm! / -take, w5-typed-note! for an instance, w5-typed-call-note! for a call).
- boot.vs: imports vs.analyzer/ty-typed-rows-arm! / -take; arms before stage 2 (beside macedges); after the J rows
  writes `X <first record> 0 0 0 0 0 <ns/name> <line>` (tag 88; U, W, Q are taken by the session, unit 5's branch).
- records.vs: X rows by name into :typed (a later form of the name replaces them); record-text writes the typed and
  typed-call lines after inline, sorted and deduplicated, inside the digest; typed-row-entry, typed-lines.

Not written in this commit (named):
- The instance frames in jit/runtime_abi.vs def-module-for (one wasm function per signature, the (i32 tag, payload)
  union result) and so no caller of w5-typed-note! yet; no row is written until they exist. Today ty-summary answers nil,
  so w5-typed-sigs answers [] for every def either way.
- THE LINK's u.t<k> member in boot.vs (the Var-routed typed member beside u.d<n>, lk_dredef's shape): a raw-wasm byte
  emitter whose only check is the probe build's kernel leg; not written.
- The built/ stamp over the callee's summary line on a typed-call (the records check's staleness edge).
- §2.2 (c)'s "not compiled in THE SESSION" condition: no session predicate is reachable from vs.analyzer here.
- Merge note: unit 5 (d1ee45c45d, not on this branch) also changes records.vs record-text's signature and row-tags;
  the two meet at record-text when both land.

Checks: paren balance 0 on all four files; TIER1 on push; corpus-emit / dsl-port-gate in docs/receipts/2026-12-12-u2-ce/.
