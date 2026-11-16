# Lane B — sister-seat proof lane (P0 first)

## P0 — the one-pump proof (Phase 2 preflight 1): VERDICT **NO**, with two measured loci and priced fixes

Run 2026-11-13, ahead of Phase 2 per IMPL-PLAN Phase 2 / S2 §8 P0.
Harness + logs: `~/workspace/teavm-coord/sister-impl/p0/` (hatch) and
`~/p0-proof/` (J — the full log set lives there; hatch's write fault
zeroed the local copies during fetch, J's are intact).

**Provenance:** tree johnmn3/atom.broker lane-m/teavm-c1 @ 336e4c037c
(host.mjs / worker.mjs / eve-region-imports.mjs / region-table.mjs at
tip, blob-verified sizes). Body image: route2 body, sha256
`bcfd8b5b3565158acecafed12375275eb30e2439651418628b449d91364ab00b`,
27,517,939 B — built by base-ladder11 on J from pin d826b435's tree,
standard (desync) arm: build-body.log carries zero ASYNC-KEEP lines.
Kernel: `vs/src/vs/kernel/wasm/kernel.wasm` from the c1 tree, sha256
`10c5b316d3284e6ce243c64e52544e52169b4be13bed3035ded9976ca3f1d982`,
228,687 B. Node v24.22.1 (hatch) / v24.4.1 (J),
`--experimental-wasm-exnref` throughout. Fresh staging on both boxes.

### What passed (the pump premise survives)

- **Control, re-derived at these pins** (tip host.mjs, ROUTE1=1, two
  Workers, one shared Memory, kernel co-resident): `ROUTE1
  alloc_block 65664`; `EXCHANGE-8 PASS CALL1=42 CALL2={:doubled 42,
  :from-peer 6} SERVED=2`; `EVJ1 ENGAGED`; `CONTENTION PASS N=600 of
  600`; `SNAPSHOT-JOIN PASS N=600`; the two bodies' DIGESTS lines
  byte-identical. The Phase-0 shape is healthy when each body has
  its own thread.
- **The kernel is step-shaped by construction.** kernel.wasm imports
  only `env.memory`; its 697 exports are plain call/return functions
  (alloc_*, eve_*). Called per-turn from the host thread,
  `alloc_block(8)` returned 65664 in four separate runs on two boxes.
  A pump can drive the kernel one call per turn.
- **One TeaVM body steps when its main returns.** Role "time"
  (opens hosting, mints the program atom, prints, exits) loaded and
  completed on the main thread beside the kernel, three runs
  (hatch miniature + J pump Phase 1 + min3). Isolated load time
  856 ms (min3, J, quiet box).
- **Claim-wait = 0, measured, all bodies.** eve.region `i32_wait`
  import calls counted host-side: creator 0 (three runs); in the
  counted control re-run (worker-count.mjs, observation-only)
  serve / call / both contention bodies / snapshot joiner each
  printed `I32WAIT 0`. S2 §4.3's choreography assumption is now a
  measurement, in both bindings' boot orders tried here.

### The two blocking loci (measured, not derived)

- **L1 — the TeaVM JS runtime load path is single-instance per
  process.** A second `TeaVM.wasmGC.load` of the sister image in the
  same Node process never returns: ≥240 s at 100% CPU, zero
  host-import calls (min2, traced imports), and the discriminator
  min3 shows it is **sharing-independent** — private region buffers,
  no kernel, no shared Memory: first load 856 ms + full run, second
  load spins the full 240 s leash. Locus: `wasm-gc-runtime.js`'s
  `TeaVM.wasmGC.load` (the image's bundled JS glue), not the region,
  not the kernel, not the body program. Scope: this binds a
  Node-process embedder — the miniature, and any Node one-thread
  host or harness. The VS embedder does not use this glue; whether
  VS-side instantiation hits an analogous wall is a VS-host question
  Node cannot answer.
- **L2 — the sister body program's waits are thread-blocking
  spins.** One serve body alone on the main thread (min4, kernel
  co-resident): it loads, prints `a READY`, and the pump heartbeat
  then stays frozen (hb=1, phase=inside-main) for the full ~119 s
  observation window until the leash killed the process. The pump
  never regained control; the call body was never loaded.
  Locus: `multi-bodied/route2-teavm/src/route2/body.clj` — `pause`
  (lines 24–29, a `System/currentTimeMillis` busy spin) driving the
  serve loop (103–108), `wait-for-tag` (93–97), and `bodies/call`'s
  injected sleep (line 111). There is no yield point on the exchange
  path (the :cid/:var serve path contains no @Async park). The locus
  is build-arm-independent: `pause` is plain compute, untouched by
  the selective keep-set — the selective substrate is necessary for
  the W2 wait family but does not make this program step.

### Not run, named

- **Callback leg (P0 row 3)** — needs `call-async`/`await` (Phase 2's
  own deliverable) and is doubly blocked by L1/L2. D-T4's pump
  contract stands as a Phase 2 proof obligation, not discharged here.
- **Phase 2 of the harness itself** (serve+call exchange attempt on
  the main thread) never started: it is behind L1 (second load) and
  L2 (serve spin) independently; either alone is sufficient to block
  it. That is the measurement, not a harness gap.

### Stepping contract (what each party must provide — Phase 2 entry conditions)

- **Sister body:** (i) instantiation must not route through the JS
  glue's single-load path — in the VS embedder, instantiation is the
  embedder's own against the fixed import table; any Node one-thread
  harness must first solve or route around L1; (ii) the program
  exposes turns, not a monolithic main: serve = registration +
  serve-turn (one `serve-once!` pass per pump turn), originated
  calls = `call-async`/`await`, waits = parks that hand control back
  to the pump. Priced (S2 §7, confirmed by this proof): program
  rework **S–M**; selective build-route reconnection **M**
  (preflight first); bodies.cljc API **S**.
- **VS-side body:** the kernel already meets the contract at the
  embedder level (call/return, above). The VS program above it must
  expose its main loop as a step and register its serve turn —
  **unverified** (no VS source in this lane's read set); priced
  **M with the L tail-risk intact**. P0 retires only the kernel half
  of the plan's risk (2).
- **Host/embedder:** `eve.region`'s `i32_wait` (region-table.mjs:227)
  and the journal `lock` (eve-region-imports.mjs) are `Atomics.wait`
  shapes — illegal on a main thread if ever called. Measured
  claim-wait = 0 says pump-ordered boot never calls them today; both
  must become pump-registered (S2 §4.2 route (a), deferred, triggers
  T1/T2) before any shape that can call them runs on the pump thread.

### Risk re-priced for Phase 2

- Plan risk (2) "VS's main loop may not be step-shaped": **partially
  retired** — the kernel/embedder half is proven step-shaped; the VS
  program-loop half stands as priced.
- **New named risk:** Phase 2's P3 measurement harness (G10.6) is
  specced as an extension of the Route-1 Node host. If it runs both
  bodies in one Node process it hits L1 before it measures anything.
  Either the P3 pump runs in the embedder under test, or the L1
  investigation (compile-once / instantiate-twice under the glue,
  **S–M**) becomes a Phase 2 preflight.
- L2 kills the cheaper hope that the selective arm alone makes the
  current body program steppable; the program rework is on the
  critical path, as S2 priced it.

Memory law: no structure added by this lane; the harness's ticket/
heartbeat state is host-side bookkeeping in a SharedArrayBuffer,
not Eve state, not a header counter.

NEXT: Phase 2 entry preflight 2 (S2 §4.4 — where route2's build route
sources its plugin/fix classes) — it prices the G6 piece (selective
arm in the sister's build) that L2's fix depends on.
