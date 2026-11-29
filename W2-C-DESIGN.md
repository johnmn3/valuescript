# W2-C session integration — design notes (ds-lanes, 2026-11-28, on HOLD until Wave 1 gate)

Plan: toby/bazel-plan @ 5334ddf6b9, docs/bazel-plan/IMPL-PLAN.md §2.3, §3.3, §3.4, §4.2, §5 W2. Base db4f8f98.

1. Where the edit batch passes. At db4f8f98 THE SESSION's eval loop is the builder guest (`<builder> session … session.vs`);
   its host side is toolchain/session-start.vs (exec: one request at a time through ses-request!; serve: a byte pump,
   next-request! / pass-until!) over vs.toolchain.session. src/vs/session.vs is `vs.session` (cookies/HMAC) — not the session.
   So §2.3's "session.vs hook after each eval batch" has no non-compiler home except session-start.vs, which §2.3 limits to
   an env handoff. → QUESTION (UPDATES.md).
2. Proposed shape (pending the answer): a new ns (no records) e.g. vs.session-hook, owning: request → changed forms' ns +
   source digests → vs.build-engine (W2-B) → plan → for each VS-leg action: lookup (W2-A build_cas tiers 1→2) → execute on
   the session's own request path → put result manifest {outputs, log digest, exit} → action-log entry
   {:label :key :tier :hit|:built :ms} (§3.4 step 5). session-start.vs keeps only: VS_ENGINE_B on/off, the cache dir and the
   builder image digest handed to that ns (§2.3 "env handoff"), plus one call site per mode.
3. Tier naming per §3.3: tier 1 session memory (an action whose outputs are already installed in this process), tier 2
   ~/.cache/vs-build/{cas,ac}, tier 3 remote (local dir stand-in until W5). The scaffold on claude/bazel-w2-session
   (vs.toolchain.session-engine) calls local disk "t1" and the remote dir "t2" — to be renamed to 2/3 when W2-A lands.
4. Keys: §3.3 canonical-EDN action key from vs.toolchain.build-keys (W1-B). Scaffold chains sha256(tag, kind, salt, prev
   key, input) — same replay property (identical session ⇒ identical keys; an edit changes its key and every later one).
5. Output determinism (measured): T rows and V field 7 / D field 6 are µs walls; a result digest must exclude them.
6. A cache hit still sends the request today: installing a cached result into a live session without the request is
   §3.4 step 3's "install via the session's own install path" — needs the session's inst of a per-unit bundle
   (vs.toolchain.records bundle over the unit's records). That is W2-B/W2-C joint work after the hold.
7. Gate harness (prep, light): scripted exec session over §4.2's miniature VS-only ns once test-fixtures/build/ exists;
   run 1 all :built, run 2 all tier-1/2 hits, edit run = edited unit + true dependents only (W2-B pruning).
8. Heavy legs (suites, records check of the lane tree, tool builds) go through JOB-QUEUE.md after the hold lifts.
