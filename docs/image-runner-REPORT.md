# Image & runner — the spike report

*Branch `claude/amazing-dijkstra-uj6ahi` @ a9e516f2f8e3f7714ecba57107febf95a73c0313. Brief:
`docs/image-runner-SPIKE.md`. Method: every heavy job serialized under
`flock ~/workspace/image-runner-spike/heavy.lock` (this session's scratchpad lock; the brief's named
path was the writing session's), backgrounded with a log under `~/workspace/image-runner-spike/logs/`,
judged by its own result lines. Every measurement names the load average at its start. Every claim is
tagged VERIFIED (run here, result line quoted) or NOT VERIFIED; estimates carry their basis. Times ET.*

*Status: IN PROGRESS — sections fill in as S1–S6 land.*

## 0. What the docs already establish (cited, not re-derived)

- The dynamic-link ABI exists and is measured (`docs/dynamic-link-abi.md` §8, 2026-10-30, Cranelift via
  the C embedder): a cross-instance call costs 1.27 ns against a direct call's 0.75 ns; on V8,
  1.34 ns against 0.32 ns. A 200-function module compiles in 11.5 ms and instantiates in 18 µs. The
  image's own start is ~650 ms; T-edit is 121–175 ms end to end, of which the load is 3.0–3.5 ms for
  two modules. The loader is per load, never on the call path (ABI §8's last word on it).
- A record load is already the dev flow: THE SESSION in the `:redef` dev image loads each edited
  form's record through the ABI and publishes it through its Var (`docs/procedure.md` §1); the dev
  image ships beside the pair at every landing (`valuescript-dev.wasm`, `.symtab`, `.key`).
- The native side already has the boot-from-records runner: `vs-boot` (BUILD-CUTOVER §5 C2) starts a
  native session from an image plus a manifest of record modules, each compiled to native code once
  and cached by vs-aot's cache law; its phases print `M build` / `M dlopen` / `M bind` rows, and
  `--measure` tallies every import's resolution class without running guest code.
- The native compile of a *new* record is the slow path (cc 44–205 ms, BUILD-CUTOVER C4) and the
  interpreter tier is its answer (a new record runs in 0.34–7.32 ms, median 0.87 ms, before its first
  execution, against wasmtime's 0.55–5.24 ms to compile it). Cranelift compiles a record in 1.0–1.6 ms.
- vs-aot's cache law (its header): a module's native artifacts live under a key =
  sha256(toolchain id, module sha256, names sha256 when named); for named builds every emitted file
  is self-contained and its object is cached by the file's own text — a changed module recompiles
  only the files that changed (receipts: named build cold 254 s, after a records-only landing 81.3 s,
  after a kernel landing 25.1 s, `toolchain/prices.tsv`).
- The shipped artifacts import `wasi_snapshot_preview1` only (CLAUDE.md; ABI §9): no embedder serves
  a load to them. The `vs.load` group is a named import group of the second kind (CLAUDE.md "Host
  capabilities"); a snapshot of a running image is likewise an embedder act, not a wasm one.
- ABI §10's named gaps, still open on this tree: the loaded-record registry (an atom of the runtime
  domain) is unbuilt — embedders cache compiled modules instead; per-thread image instances wait on
  the image's 7 active data segments (two of them mutated at run time — a second instance would
  reset two live words); the browser embedder is not built (the Node one is); a zero-arity defn's fn
  record would be run at load by the read-point kind rule (`vs.load.module`'s `kind` argument closes
  it where the group is wired).

## 1. Q1 — Where does release time go? (S1)

MEASUREMENTS PENDING (legs re-timing under `logs/s1-*.log`).

Already in hand, VERIFIED on this branch's tree:

- The records check over the committed tree reads **stale 4**, all in
  `vs.kernel.wasm.program-runtime` — `program_runtime.vs` changed after its kernel records were
  written (the 2026-12-05 `rt-kstat-free` fix `docs/memory-model.md` names), so this branch is itself
  a kernel-change release waiting on exactly the legs this section prices: the port's census and
  re-encode before any link may run. `RECORDS-CHECK: definitions 19040 · stale 4 · doubled 0`
  (logs/s1-records-check.log; wall 442 s at load 3.6–6.0 — the check's own price is part of Q1's
  answer and is re-read against the binary-native seat's ~109 s reading at the main tip on J).

## 2. Q2 — Can the runner start from records instead of a linked module? (S2)

MEASUREMENTS PENDING.

In hand, VERIFIED: the fast-loop receipt runs green on this tree's dev image
(`FAST-LOOP: 30/30 right · 0 traps/X rows`, logs/s2-baseline.log, load 3.0–5.3): thirty record loads
into the running image, load column 2–52 ms an edit, every answer the new body. Two edits exceeded
the 1 s T-edit bar on total time under that load (1,094 ms and 2,251 ms; their compile rows,
497 ms and 696 ms, are the session's own compile under load, against 110–164 ms in ABI §8's
quiet-box receipts) — the load step was never the excess.

## 3. Q3 — Native code per record (S3)

MEASUREMENTS PENDING.

## 4. Q4 — The run-time cost of not linking (S4)

MEASUREMENTS PENDING.

## 5. Q5 — The image file (S5)

DRAFT PENDING the prototype (S5). The constraints it must satisfy are already fixed by the docs:
the tally's counts, epochs and per-thread `ThreadUnsafe…` scratch are run state, not image content
(`docs/memory-model.md`); a memory snapshot is an embedder act over a named import group of the
second kind (CLAUDE.md); the image must carry what the link's checks seal today — the record set's
provenance (each record's span, stamps, layout family, minter) and the sealed symtab the loaders
read (ABI §3).

## 6. Q6 — What releasing becomes

PENDING S1–S5. The checks a frozen image must carry are the ones the by-form build runs today
(`docs/procedure.md` §3's step list and §4): the provenance rule over the record set, the artifact
freshness check over the thirteen corpus files, and the tier-2 gate battery's contracts (WASI-only
imports, the ABI, the import layers) — which of them bind the *runner*, which the *image*, and
which a program linked from it, is this section's answer.

## 7. Q7 — Cloudflare and the browser (S6)

MEASUREMENTS PENDING.

## 8. Q8 — When must the runner change?

PENDING. The coupling list is already visible in the tree: the kernel ABI (the slab layout and the
tally's rules), the `u.d0`–`u.d8` name-last call-direct convention (the image's, in every pair since
2026-11-09, ABI §3), the import layers (`docs/import-dag.md`), the names file and the sealed symtab
format, and the record format itself (`vs-record 1`). The contract section will state which of
these a versioned runner ↔ image contract must pin so an image release never rebuilds the runner,
and where the Endive build (ModC, `vs-aot --jar`) sits: it is the *runner's* build, run once per
toolchain change, never per release.

## 9. Today's release legs against the proposed ones

PENDING S1–S6 (the table fills from §1's timings).

## 10. Risks

PENDING.

## 11. Recommendation

PENDING.
