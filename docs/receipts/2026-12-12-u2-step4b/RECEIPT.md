# U2 step 4, continued · the typed-call dependency stamp; what stays unwritten (2026-12-12, ET)

Written (unbuilt): src/vs/toolchain/records.vs
- typed-call-callees (new): the callees a definition's typed-call lines name.
- The record writer's deps file: the union of the Y-row deps and the typed-call callees. A typed-call callee is then a
  dependency, so the caller's built/<callee>@<digest12> stamp (stamp_all over deps) covers the callee's record. Its
  typed lines and span sit inside record-digest, so the records check marks the caller stale when the callee changes,
  as §2.2 (c) asks. This is the stamp over the callee's record, which carries the summary's source. U2 §2.2 (c)'s
  "a built/ stamp over the callee's summary line" has no separate summary line in a record today, so the record's digest
  is what the stamp reads.

Skipped, ambiguous (named):
- "not compiled in THE SESSION": U2-unboxing.md line 195 (§2.2 (c)) excludes a def compiled in THE SESSION. But
  U1-types-as-facts.md line 262 says (ty-arm! on) is how "THE SESSION arms inference"; it is default-disarmed, so
  summaries exist only in a session compile. Read literally, the two exclude every def. The condition isn't written
  until C names which session is meant (the dev-image loader, ses_flavor, or the minting session).

Not written (large; each needs the probe pair to check):
- The instance functions in jit/runtime_abi.vs def-module-for. Every route (wuni / wext / wxc / wretclo / the def_store
  frame) builds a one-function module with its own type, import, function and code sections. An instance is a second
  function with raw params and a two-value (tag, payload) result in each of those builders, plus its export fn$t<k>.
- THE LINK's u.t<k> member in boot.vs: a raw-wasm byte emitter beside lk_dredef's u.d<n>, with the Var route, the
  instance call and the boxed fallback.
- Without them no typed row is written, and w5-emit-typed-call (step 5) has nothing to call.

Checks: TIER1 on push; corpus-emit doesn't cover records.vs (not in its roster).
