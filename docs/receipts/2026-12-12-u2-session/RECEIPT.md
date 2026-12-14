# U2 step 4 · the "not compiled in THE SESSION" condition (2026-12-12, ET)

Ruling: C, out/u2.md, 1:57 AM ET. "Not compiled in THE SESSION" means the session under `exec`, the compile where boot.vs
`ses_open` sets the `01 "ils"` Var (boot.vs 16814–16820), the same condition THE INLINER refuses on (program_runtime.vs
16567–16572), read in the corpus as `vs.wasm.backend/__vs-session-exec?` (program_runtime.vs `ses_execq`, 29142–29156).
It is not the minting session and not `ses_flavor`.

Written:
- `src/vs/analyzer.vs` `ty-typed-sigs`: `out-of-session (not (vs.wasm.backend/__vs-session-exec?))`, refused beside the
  other four conditions (a summary that is one `:fn` arm, one definition, not rebound, no rest param and at most 8 params),
  so a definition compiled under `exec` gets no typed signatures and no instances.
- `docs/type-system/U2-unboxing.md` §2.2 (c): the condition's line names that call. §3.1's expected RECORDS-CHANGED now
  lists step 3's rest (the Double door, the k-carry) and this form.

Checks: corpus-emit analyzer.vs (see the step 3 / session check receipt, docs/receipts/2026-12-12-u2-ce3/); TIER1 in the
commit hook. Unbuilt: the probe pair checks it. No link, no harvest.
