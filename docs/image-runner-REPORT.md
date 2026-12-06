# Image & runner — the spike report

*Branch `claude/amazing-dijkstra-uj6ahi` @ a9e516f2f8e3f7714ecba57107febf95a73c0313. Brief:
`docs/image-runner-SPIKE.md`. Method: every heavy job serialized under
`flock ~/workspace/image-runner-spike/heavy.lock` (this session's scratchpad lock; the brief's named
path was the writing session's), backgrounded with a log under `~/workspace/image-runner-spike/logs/`,
judged by its own result lines. Every measurement names the load average at its start. Every claim is
tagged VERIFIED (run here, result line quoted) or NOT VERIFIED; estimates carry their basis. Times ET.*

*Status: IN PROGRESS — sections fill in as S1–S6 land. Heavy legs are HELD since 2026-12-05
16:24 ET by the operator's priority order (the maintenance landing has this box's heavy capacity
until its push to main); desk drafting continues under the hold, and the queued legs resume
census-first when it lifts.*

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

The release legs, from `toolchain/prices.tsv` (each row carries its own receipt; cited):

| leg | prices row | what it is |
| --- | --- | --- |
| linkstream | 4 s (a records.py-era receipt) | lay the records out for a link: 7,463 definitions · 8,019 modules · all.rec 2,272,200 B on this tree |
| link | 1,500 s (receipt wall 532.758 s) | the by-form link over the records, template built per link |
| land | 435 s | install the pair + the dev image + sidecars, run the speed gate |
| **t-ship** | **968 s** | link 533 + land 435, re-summed |
| **landing-records** | **972 s** | linkstream + link + land: a records-only release |
| kernel-rebuild | 1,236 s | re-encode the kernel after a port change |
| **landing-kernel** | **2,208 s** | kernel-rebuild + linkstream + link + land: a kernel-change release |
| kernel census | *no row* (BUILD-CUTOVER:162 receipts: 33 and 35 min) | one defn a process over the kernel port's records; S1 adds the row |
| probe-pair | 360 s | linkstream + drophc + dropdel + pairlink over an existing cut — a proof, not a landing |

Re-timed on this branch's tree (VERIFIED; loads named — this box was shared throughout S1, so
these walls are upper readings, and each is re-read against its prices row with that caveat):

- The records tool itself compiles once, content-keyed: wall 577 s at load 3.4–4.9
  (logs/s1-tool-records.log) — a one-time cost per toolchain change, not a per-release leg.
- The records check: wall 442 s at load 3.6–6.0 (logs/s1-records-check.log) — against the
  binary-native seat's ~109 s quiet-box reading of the same check at the main tip on J; the check
  is a real release leg under any model, and its price here is load-inflated.
- linkstream as the .vs tool runs it: wall 315 s at load ~4–6 (logs/s1-linkstream.log) — against
  its 4 s row, a records.py-era receipt; the .vs leg is a different cost shape and the row must
  not be cited against it until a quiet-box re-run (owed).
- The kernel-encode (ke.wasm) compile on the wasmtime leg: wall 182 s (logs/s1-ke-compile2.log) —
  the census's own front door.
- The program_runtime census, first invocation: FAILED at wall 3,259 s — an absolute work dir
  outside the tree starves the census script's plan step (`RUN-TRIP form 376 throw …
  work/census-pr/context (No such file or directory)`, logs/s1-census-program-runtime.log). The
  fixed invocation (work dir in-tree, jobs=2) is the run the prices row will be cut from; its wall
  lands with the run.
- The fixed census run was itself killed by a runtime SIGTERM at ~17:18 ET, with no exit line in
  its log: **1,291 of the plan's 3,175 chunks encoded** (`enc0`–`enc1290` on disk in
  `.work-census/pr`, VERIFIED by count; chunks 1291–1292 were in flight; the boot census never
  started). Its resume semantics, read from `toolchain/kernel-census` itself (VERIFIED by
  reading): the script caches `wat-port.wasm` (its compile is skipped when the file is present)
  and keeps `plan`/`context`/`defns` while `plan.src`'s sha256 matches the port's bytes — it
  still matches (`556d9272…`, VERIFIED) — but the encode loop has **no per-chunk skip**: every
  chunk is re-encoded and the final join consumes the `enc` files. The relaunch is therefore a
  RESTART of the encode phase over a cached plan; the 1,291 partial `enc` files are progress
  evidence, not resumable state, and no `kernel-census` prices row is cut until a run completes
  end to end.

**Which legs exist only because a release produces one monolithic module:** the link itself
(532.758 s receipt), the land (435 s — installing a pair, its dev image and sidecars, and gating
on the pair's speed), the per-link template build inside the link, and linkstream-as-link-input.
Together they are the whole of t-ship (968 s) and the tail of every landing row. **Which legs
remain under an image:** the records check (it becomes the pack-time gate, §6 — same work, same
order of price), the harvest that writes changed records (the fast loop's own step, §0), and —
on a kernel change — the census and the kernel re-encode, which price the kernel port's records
themselves, not their packaging; under the split those records belong to the runner (§8), so a
kernel change becomes a runner release and leaves the image path entirely. What an image release
adds is the pack (S5 measures it) and the bind census at freeze (S2 measures its native form);
what it removes is every leg in the first list.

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

The native arm has not run yet: its first attempt died in the 15:04 ET SIGTERM event before
writing its manifest (`work/core-manifest.txt` is 0 bytes, VERIFIED), and its relaunch was
killed in the flock queue by the 16:24 ET hold having done zero work. The manifest +
`vs-boot --measure` leg (core.vs's 2,830 records, jobs 4) is the first S2 leg when the hold
lifts; the whole-set boot time and memory this question asks for are NOT VERIFIED until it runs.

## 3. Q3 — Native code per record (S3)

MEASUREMENTS IN FLIGHT (the cwasm sample and the vs-boot build rows are queued legs; their
numbers replace the estimates below when they land).

What the cited ground already fixes:

- The cache law exists and is per-content, not per-link (vs-aot's header, §0): a module's native
  artifacts are keyed by sha256(toolchain id, module sha256, names sha256 when named), and a named
  build recompiles only the files that changed — receipts: cold 254 s, after a records-only
  landing 81.3 s, after a kernel landing 25.1 s (prices.tsv). Applied per record instead of per
  linked module, the same law makes a release's native cost proportional to its changed records.
- The per-record native compile is the slow step wherever cc is the compiler: 44–205 ms a new
  record (BUILD-CUTOVER C4). An estimate, with its basis: a cold native cache for the full set at
  that range × 19,040 definitions ≈ 14–65 min single-threaded, divided by the build's jobs — the
  vs-boot `--measure` leg (2,830 core records, jobs 4) measures the real per-record rows.
- The wasmtime arm's per-record compile is Cranelift's: 1.0–1.6 ms a record (BUILD-CUTOVER C4).
  Estimate, same basis: the full set compiles in ≈ 19–30 s of one core's time at load, before
  instantiation; S3's sample (`wasmtime compile` over ~122 records + the 10 largest) measures it.
- The interpreter tier is the bridge for a record with no native object yet: 0.34–7.32 ms
  (median 0.87 ms) to first execution (BUILD-CUTOVER C8) — a changed record never waits for cc.
- **The cost of a release that changed 4 forms** is then, by the cache law: 4 records' compiles
  on whichever arm serves them (native: 4 × 44–205 ms of cc, or 4 × 1.0–1.6 ms of Cranelift, or
  the interpreter tier at first execution) plus the pack — against today's 968 s t-ship for the
  same change. VERIFIED as a mechanism (the fast loop loads changed records into the running dev
  image at 2–52 ms a load, §2); the priced form lands with S3's rows.
- Cache size for the full set: NOT VERIFIED until the vs-boot leg's build rows and the cwasm
  sample's bytes land; the sample reports .cwasm bytes per record and the full-set arithmetic
  with its basis.

## 4. Q4 — The run-time cost of not linking (S4)

MEASUREMENTS PENDING.

## 5. Q5 — The image file (S5)

The prototype's measurements are PENDING (S5); the format draft below is fixed by the docs'
constraints, and the prototype (the writer/reader in `docs/image-runner/`) is built to it.

**What an image is.** The record set, frozen: every record's module bytes, the provenance each
record already carries (its `record` line: name, source, span sha256, order, its modules' sha256
and kind), and the sealed sidecars the loaders resolve by (the dev image's `.symtab` and the pair's
`.names`). An image is *not* a snapshot of a running memory (below). Working name `.vsi`:

```
header  64 B   magic "VSI\1" · u32 format version · u32 header bytes · u64 record count
               u64 data bytes · u64 index offset · 32 B records-tree digest (the check's
               builder-of-record sha over the packed set, recomputed at pack time)
data           every record's module bytes, concatenated in linkstream order, 8 B aligned;
               then three named blobs: __symtab__, __names__, __key__ (the dev image's key text)
index          one entry a record: name · source · span sha256 · order · kind (fn|form, from the
               record's module lines) · module role · offset · length · module sha256
trailer 32 B   sha256 of header ‖ data ‖ index
```

The packer verifies each module's bytes against the sha256 its own `record` line names before
writing them — a pack of a tree the records check reads stale is refused by name, so an image can
only be cut from a clean tree (that is Q6's provenance gate, enforced at pack time instead of at
link time). Updating an image after a fast-loop edit re-packs: the writer's cost is a read+write of
the set (S5 measures it), and a v2 note is already visible — offsets shift when one record changes
size, so the cheap update is append-and-reindex (the changed record's bytes appended, its index
entry rewritten, the trailer re-sealed), which the format's offset table permits without moving
any other record's bytes.

**Can a running image's memory be frozen and restored? No — not as this format, and the docs say
why.** A live slab holds the tally's holder counts and the retire queue under the current epoch
(`docs/memory-model.md` §THE TALLY), reader pins on the epoch ring, per-thread `ThreadUnsafe…`
scratch that rule 12 forbids treating as content (it "holds no value and is never reachable from
one"), and host state no wasm bytes name (the embedder's fd table, the bridge's child processes,
thread stores). A snapshot is therefore an embedder act — a named import group of the second kind,
done by the embedder (CLAUDE.md "Host capabilities"; the brief's §2.5) — and its first blocker is
already measured: the image carries 7 active data segments, two of them mutated by the running
session, so a second instance instantiated over a live memory resets two live words (ABI §5, §10a).
The `.vsi` freezes *code and provenance*; a warm-start snapshot is a separate unit with its own
contract, priced in §11 if the recommendation is a go.

## 6. Q6 — What releasing becomes

A release = freezing the dev image: run the records check over the tree, pack the `.vsi`, seal it,
run the image's own tests in a runner booted from it. The by-form build's checks do not disappear;
they move to the artifact they actually bind:

| today's check (owner) | binds | under an image release |
| --- | --- | --- |
| the provenance rule — each record valid while its span, stamps, layout family and minter are unchanged (`docs/procedure.md` §1.3, run by the records check) | the record set | **unchanged, at pack time**: the packer refuses a tree the check reads stale (this branch's own tree reads stale 4 today, §1 — under the image model that is a refused freeze, cured by the same harvest, never by a link) |
| the artifact freshness check — the thirteen corpus files read by definition against the records the pair was linked from (CLAUDE.md) | the pair | becomes a check of the image against its records: the frozen image's index names every record's span sha, so freshness is the pack-time verification itself; the corpus-files list survives as the definition of what a *compiler* change is (it forces a runner-class release, §8) |
| the link's own checks — dropdel --verify (no dropped member reachable), the arm check (every name sent to a `u.f<n>` dispatcher has exactly one arm), the core's walk with no coarse fallback, both seals verified (`docs/procedure.md` §3) | the linked module | the seals and the symtab move **into the image** (they are its sidecars); dropdel and the arm check bind the *link*, so they run when a module is linked from the image (Q7's deploy leg), not at freeze; what replaces them at freeze is the bind census (S2: every record's imports tallied by resolution class against the runner — a record nothing can bind is a refused freeze, the image form of an unresolved callee) |
| the speed gate (byform-land's, over the shipped pair) | the pair | runs on the runner at runner releases; at an image release the equivalent is S4's suite: the image booted from records against the frozen image's own previous release, ratios named per benchmark |
| the gate battery (tier 2: WASI-only imports, the ABI, the import layers) | the shipped artifacts | WASI-only binds the *runner and the base module* (an image's records import legs, never WASI — ABI §2 — so the contract flips: the battery checks the runner's imports and that every record's imports are in the ABI's classes); the import layers bind the base module the runner ships |

What a freeze does **not** need: the linkstream laid out for a link, the template built from the
records, the link, the land, the nine installed files, or a dev image linked beside the pair — the
image *is* the dev image's content, unpacked. S1's table (§9) prices each.

## 7. Q7 — Cloudflare and the browser (S6)

MEASUREMENTS PENDING. **Correction (2026-12-05): workerd IS available on this box.** An earlier
draft of this section closed Q7's end-to-end leg NOT VERIFIED on the ground that workerd was
"not found" — that ground is dead. The check behind it was a PATH lookup; not-on-PATH is not
not-installable. workerd was installed via npm into the lane's scratchpad
(`~/workspace/image-runner-spike/tools`, install RC=0) and runs:
`./node_modules/.bin/workerd --version` prints `workerd 2026-12-03` (VERSION RC=0, VERIFIED
firsthand 2026-12-05 ~17:45 ET). Q7's end-to-end Cloudflare leg is therefore MEASURABLE: it
stands queued with the rest of S6 behind the heavy hold and does not close NOT VERIFIED. The
link-from-image leg (the probe-pair route over the frozen image's records, no re-harvest) is
measurable as well and is queued behind the same hold. The browser arm rests on cited ground (§0): V8 instantiates modules cheaply (ABI §8 — a
200-function module compiles in 11.5 ms and instantiates in 18 µs; a cross-instance call costs
1.34 ns against a direct call's 0.32 ns) — whether a per-record load loop over ~19k records
stays cheap under the Node loader is S2's Node arm, not yet run.

## 8. Q8 — When must the runner change?

**What couples the runner to a VS release today** (each item read in the tree):

- **The kernel ABI.** The slab layout, the tally's counts, the row word (slab header cell 664),
  `vr-row-alloc` and the var registry are the kernel's; a kernel change (a port edit — this branch
  carries one, §1) changes what every record runs on. Kernel records are 3,805 of the set
  (the linkstream's count, §1) and are *left to the bake* today: they are not linked from records
  at all, they are baked into the template. Under the split they belong to the runner.
- **The `u.d0`–`u.d8` call-direct convention** — the name-last members THE LINK writes into every
  pair (ABI §3). A record compiled today calls `u.d<n>` name-last; a runner whose image lacks the
  nine members misbinds every direct call (the 2026-11-09 wall). The convention is therefore part
  of the contract, versioned with it — it already cost nine functions in every pair to keep stable.
- **The import layers and the leg set.** A record's imports are the legs `r.* h.* u.* k.*`, `c.*`
  by-index members, `l.*` leaf globals and `env.memory` (ABI §2–§3). A new leg, a changed leg
  signature or a new import class is a runner change; a new *definition* is not.
- **The names file and the sealed symtab format** (`VSYMSEAL`/`VSYM`, ABI §3): the loaders read
  leg rows from it; its format is contract.
- **The record format itself** (`vs-record 1`, the module lines' sha256+kind): the packer and the
  loaders read it; a format change is a contract change.
- **The base module's data segments and memory limits** (shared memory, 266…32,768 pages): the
  runner creates the one `SharedMemory` every instance shares (ABI §5).

**The contract** (draft; §5's header carries its version): a runner publishes
`runner-abi = <n>` and the set of leg names+signatures it serves, its symtab format version and
its record-format version. An image names the `runner-abi` it was packed against, its records'
tree digest and its base module's sha256. A runner refuses an image whose `runner-abi` it does
not serve, by name, before any record loads. An image release changes only records whose spans
changed (plus callers the harvest recompiles) — none of the list above — so it never rebuilds the
runner. A runner release is forced by: a kernel port change, a leg set/signature change, a
symtab or record format change, a base-module change, or an engine change (wasmtime/Endive pins).

**Where the Endive build sits.** ModC (`vs-aot --jar`: the pinned Endive jar, fetched and checked
once) is how the *runner's* native objects are made — it belongs to the runner's build, run when
the toolchain id changes (the cache law's key already hashes it in), never on an image release.
An image release on the native arm spends only the changed records' native compiles (S3), and on
the wasmtime arm only their Cranelift compiles at load (S2) — the two numbers the recommendation
rests on.

## 9. Today's release legs against the proposed ones

A records-only change (the common release; a kernel change is a runner release under the split,
§8, and keeps its own legs there):

| step | today | under the image model |
| --- | --- | --- |
| write the changed records | the harvest (fast loop, per form) | unchanged — it *is* the image update's write |
| check the record set | the records check, before the link (442 s under load here; ~109 s quiet on J) | the same check, at pack time — the packer refuses a stale tree (§5, §6) |
| lay out for the link | linkstream (4 s row; 315 s as the .vs leg ran here, load-named) | gone — the packer walks the tree itself |
| build the template + link | link (1,500 s row; 532.758 s receipt) | gone |
| install + gate | land (435 s: the pair, the dev image, sidecars, the speed gate) | the pack + seal (S5 measures) and the freeze's bind census (S2 measures its native form); the speed gate moves to runner releases, its image form is S4's suite |
| native code for the change | inside the link/land (the whole module, every time) | the changed records only, by the cache law (§3): 4 forms ≈ 4 compiles |
| **total for a records-only release** | **t-ship 968 s + landing-records' linkstream ≈ 972 s of legs** | **the check + the pack + the changed records' compiles** — the pack and census numbers land with S5/S2 |

## 10. Risks

- **The bind census is the freeze's only whole-set gate, and it is unproven at the full set.**
  dropdel and the arm check bind the link; at a freeze their replacement is the census of every
  record's imports against the runner (§6). S2 measures it over core.vs's 2,830 records; the full
  19,040-definition census at freeze time is NOT VERIFIED, and a record class the census tallies
  as resolvable but a runner cannot in fact bind would freeze a broken image.
- **Kernel records change sides.** 3,805 of the set are kernel records, baked into the template
  today, never linked from records. Under the split they belong to the runner — so the runner's
  release cadence inherits the kernel's change rate, and a "runner is stable" claim is exactly as
  strong as the kernel port's stability. This branch is itself the counterexample in flight: one
  `program_runtime.vs` fix makes the tree read stale 4 and, under the image model, is a runner
  release, not an image release.
- **Per-thread instances are blocked by the image's own data segments** (ABI §10a): 7 active
  segments, two mutated at run time. An image-of-records runner inherits the limit — one instance
  per shared memory until the segment work lands; the linked pair has the same limit today, so
  this is not a regression, but the image model must not be sold as removing it.
- **A warm-start snapshot is not in this format** (§5): host handles, the tally's epochs and
  thread-local scratch are embedder state. Any future snapshot unit starts from the embedder's
  side, and its first measured blocker is the same two mutated segments.
- **The cold native cache is a real cost, paid once per machine** (§3's estimate: 14–65 min of cc
  for the full set, or the Cranelift/interpreter arms' much smaller prices). A release process
  that assumes the cache is warm will, on a cold machine, pay it inside what was sold as a
  seconds-fast update; the contract (§8) must say which arm a cold runner starts on.
- **The workerd on this box is a scratchpad install, not a provisioned tool** — it was npm-
  installed into the lane's scratchpad (version 2026-12-03, VERIFIED above, §7), so S6's deploy
  leg is measurable; but its version floats with the npm registry unless the install is pinned,
  and the leg's number is still unmeasured — it stands queued behind the heavy hold like the
  rest of S6.
- **The dev image is the thing being frozen, and it is a `:redef` image**: its records resolve
  through Vars by design (procedure §1). A frozen image inherits that semantics — the run-time
  cost question (Q4/S4) is precisely whether `:redef` indirection is the image's steady state or
  only its editing state, and S4's rows decide how the recommendation is worded.

## 11. Recommendation

PENDING.
