# Multi-bodied cohost — audit of SPIKE-PLAN.md and the simpler plan

2026-11-09, coordinator seat. Audit of the spike plan "Multi-bodied cohost: glojure and basilisp arms in wasm under
VS/cohost, over one Eve data model" against the operator's principle (2026-11-09):

> cohost already targets 12 runtimes. Including those we're targeting now... We just need to retarget those runtimes on
> top of wasm variants... Then they're all living under the same cohost.

Every fact below was read in this session from the checkouts named; estimates are tagged and carry their basis.

## The facts the audit rests on (measured here)

| fact | source |
|---|---|
| cohost's runtimes: `:jvm :jolt :jank :cljs :lpy :cljw :phel :lg`, `:cljrs` not yet; the VS seat on the lane branch | `cohost.cljc` README "Choosing a runtime"; `src/cohost/hosts/`; `wt/cohost-staged/src/cohost/hosts/vs.vs` |
| cohost's Go host is **let-go** (`hosts/lg.lg`, 1,148 lines); **no glojure adapter exists** | `cohost.cljc@a956f21 src/cohost/hosts/` |
| basilisp adapter exists: `hosts/basilisp.lpy`, 379 lines | same |
| Eve's glojure port has full memory (region/glojure 108, types/glojure 198, completion/glojure 578 lines) | `eve@76fd94c hosts.edn :glj`, `adapters/` |
| Eve's let-go port is network-only: "Not yet eve memory: no region, slab, coll or types root (evenative/region.go's natives wait on a region/letgo adapter)"; the Go natives exist (`evenative/region.go`, 238 lines) | `eve hosts.edn :lg`, `impls/let-go/evenative/` |
| Eve's region adapters for vs, ctypes (basilisp), glojure, jvm map domain files (mmap) — Eve is cross-process today | `eve/adapters/region/*` |
| cohost already keeps program atoms in Eve on the JVM seat, through a per-seat factory (`:make-atom`, `:registry-atom`), with the namespace table in a registry atom | `cohost/atom_eve.clj` (160 lines), `cohost/atom.cljc` |
| cohost already snapshots a booted core (jank's install builds "its core snapshot") | `cohost.cljc` README |

## Audit — what the spike plan adds that the principle does not need

1. **It picked a Go runtime cohost does not target.** glojure has no cohost adapter; the plan prices one at 3–6 weeks
   (its [ESTIMATE], transfer from let-go UNVERIFIED) and so defers it — which is why the plan's backends are not
   cohosts at all. let-go has the cohost adapter; its gap is Eve memory, whose Go natives already exist. The
   glojure-shaped template for the missing Eve side is region 108 + types 198 lines.
2. **It replaced backend cohosts with thin native eval services** (its "shape (b)"), inverting the operator's "one :clj
   top level and multiple backend cohosts". Everything downstream is paid for by that inversion: two per-arm eval
   services, an EDN marshaling path, a naming registry (`:gljr`/`:py` vs Eve's `:glj`/`:lpy`), and a new cross-body
   corpus to bound "silent wrong answers ... this design's characteristic failure". With a cohost on every body, the
   semantics are stock `clojure/core.clj` everywhere, and per-host drift is what cohost's existing battery already
   measures against `:jvm`.
3. **It puts three guests in one process over one SharedMemory, when Eve is already cross-process.** That one choice
   creates, in the plan's own words: re-keyed process identity and slot generation stamping (UNVERIFIED), an embedder
   that must actively reap ("a single point of total loss"), memory-only durability plus a snapshot service to win it
   back, and no cross-arm transactions (the commit clock seats in host atoms; "the disk-tier `seat-clock!` construction
   is the correct seating"). One process per body, all opening the same Eve domain file, is how Eve runs across hosts
   today: identity, durability and the disk-tier STM seating stay as they are, and a crashed body is the OS's problem.
   The per-arm region work is identical either way — Go-wasip1 and CPython-WASI cannot mmap, so their region ops go
   through a host import group in both designs.
4. **Its embedder breaks the 2026-11-09 embedder ruling** (STATUS entry 4: minimal, "simple and non turing complete",
   moves bytes and decides nothing a program means). The plan's embedder instantiates N guests, runs a control channel,
   a cancel registry, epoch leashes, an arm reaper and a snapshot service. Per process, the embedder is one fixed table
   of region ops over a mapped file.
5. **Reactor builds and export protocols exist only because arms are called from a host.** `-buildmode=c-shared`,
   `//go:wasmexport`, `glj_eval`/`glj_call`/`glj_pump`, `recover()` envelopes, CPython's `_initialize` shim — none is
   needed by a body that is an ordinary WASI command running its own loop (boot cohost, load the program, serve). This
   also retires the plan's UNVERIFIED #1 (glj-eve as a wasip1 reactor at all).
6. **The VS retarget is already done.** `vs-eve-host` maps Eve domain files into VS's shared memory today; the plan's
   memory-0/memory-1 retarget (and UNVERIFIED #3) exists only to make VS memory the multi-guest substrate.
7. **The dispatch layer collapses to a library.** With every body a cohost over one Eve domain, a cross-body call is an
   Eve value (form text + ns) in a shared mailbox atom and an Eve value back — one portable `.cljc` implementation that
   runs on every body. No embedder channel, no descriptor codec (an Eve value one body writes is already readable by the
   others: that is the shared-data-model premise), no per-arm services.

What the plan got right and this plan keeps: Go-wasip1 and CPython-WASI have no mmap/futex/fcntl, so their Eve region
layers are rewritten over a host import group; CPython needs a custom WASI build with a small static C builtin (ctypes is
dead) and zlib; immutables runs pure-Python first; the digest method for proofs (codec bytes at a quiesced root epoch,
never raw slab bytes); no CPU parallelism *inside* a Go-wasip1 or CPython-WASI body.

## The simpler plan

**Design.** Every body runs cohost (stock `clojure/core.clj`) on a host cohost already targets: VS (primary), basilisp
(`:lpy`), let-go (`:lg`). Each body is its own process — a WASI command under one minimal C embedder: the VS body as
`vs-eve-host` runs it today (domain file mapped into VS's shared memory); the Go and CPython bodies through the same
embedder's second, fixed mode, an `eve.region` import group (open/map, i32/i64 load-store-CAS-add, byte copy in/out,
wait/notify, force) over the host-mapped file. All bodies open the same Eve domain file; Eve's cross-process model
applies unchanged. Each body's cohost installs its seat's Eve hosting over that shared domain (template:
`cohost/atom_eve.clj`), so cohost atoms are shared Eve atoms on every body.

**Program shape, v0 — no language change.** One `.cljc` program, loaded by every body; reader conditionals pick each
body's branch, exactly as cohost runs one source on many hosts today; bodies coordinate through shared atoms. When the
top level needs a value back, `cohost.bodies/call` (the mailbox library) carries it.

**v1 — `#?(:lg …)` from the VS top level.** cohost's reader-conditional resolver, which today blanks a branch for a
feature its seat lacks, lowers a branch for another *body* to a `cohost.bodies/call` instead. Keys: cohost's and Eve's
existing `:lg`/`:lpy`; `:gljr`/`:py` as aliases if the operator wants those names.

**Phases — cheapest falsification first.**

- **Phase 0 — the design, with no new ports.** VS (wasm) + basilisp (native) + JVM (native) open one Eve domain file
  and run one cohost program; each body computes the shared atoms' digest independently, and one `cohost.bodies/call`
  round-trips. Needs: the VS and basilisp seats' Eve hosting over a shared (file) domain, and the mailbox library. Kills
  the multi-bodied design itself before any Go or CPython wasm build exists. UNVERIFIED and decided here: VS-Eve and
  native Eve opening the same domain file concurrently; cohost's hosting on a file domain instead of a heap domain.
- **Phase 1 — the Go body.** 1a natively: let-go gets Eve memory (a `region/letgo` adapter over its existing natives, a
  `types/letgo` on the glojure template, the slab and coll roots) and joins the Phase-0 program. 1b on wasm: let-go as a
  wasip1 command, its region natives forwarded to the import group, the embedder's import-group mode. Proof: the same
  program and digests with the let-go body swapped native → wasm.
- **Phase 2 — the Python body.** CPython-WASI 3.14 + wasi-sdk 24 with zlib and a static C `_everegion` builtin over the
  import group; a basilisp region adapter on it replacing `region/ctypes`; basilisp's cohost boot snapshotted at build
  time (the 8m03s native boot is the reason; cohost already snapshots jank's core). Proof: basilisp native → wasm, same
  digests; the immutables pure-Python cost measured on Eve's map paths.
- **Phase 3 — remote branches and the demo.** The resolver lowering (v1), the error taxonomy (trap, body exception,
  eval error → one `ex-info`), and the operator's demo: build on `:vs`, transact from `:lg` and `:lpy` over the same
  domain, read back on `:vs`, three independent digests equal.

**Price.** Removed outright from the plan's ≈10–14 engineer-weeks [its ESTIMATE]: the dispatch layer's embedder
channel, arm services and descriptor codec (its 4–6 weeks less the library), the snapshot/durability service (its 1–2
weeks), the reactor builds and export protocols, the STM re-seating research, the process-identity re-keying, the VS
memory retarget, and — choosing let-go — the glojure cohost adapter (its 3–6 weeks). What remains is the two bodies'
wasm builds and region layers, the embedder's import-group mode, two seats' Eve hosting, and a mailbox library. Measured
sizes of the templates are in the table above; week counts for the remainder are re-priced from Phase 0's
measurements rather than guessed here.

## Decisions for the operator

1. **The Go body: let-go (recommended) or glojure.** let-go: cohost adapter exists, Eve memory is the gap (Go natives
   exist). glojure: Eve memory exists, a cohost adapter is the gap. The principle "retarget what cohost already targets"
   picks let-go.
2. **Keys:** cohost's `:lg`/`:lpy` with `:gljr`/`:py` as aliases, or renamed.
3. **v0 shape first** (each body runs its own branches over shared data, no reader change), v1 remote branches after.

---

## Delta — 2026-11-09: ruling (v) closes the JVM-body question as BOTH

The survey's JVM-leg question (JVM-BODY-SURVEY.md) is ruled on:
**both** JVM-body routes are deliverables — Route 1, a single
shared host (the JavaBox body in one Node host, the Eve region in
the host's shared memory), and Route 2, multiple hosts sharing
common memory between them (the native OpenLDK/jolt body as its
own host process over the shared Eve domain). The ruling, its
evidence base, and each route's named costs are recorded in
**RULING-V.md** (this directory). Route 1 is staffed on this lane;
Route 2 is a separate seat's work. Nothing else in this plan
changes.
