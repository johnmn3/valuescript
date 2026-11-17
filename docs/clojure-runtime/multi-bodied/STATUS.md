# Multi-bodied cohost — STATUS

Lane `lane-m/multi-bodied-cohost` (atom.broker), implementing the audited
simpler plan. Plan of record: `docs/clojure-runtime/MULTI-BODY-PLAN.md` on
`claude/clojure-runtime-coordinator-gbm9ow` (blob 69aab0af, read firsthand
2026-11-09). Where this STATUS and the plan differ, the plan wins.

## Bank 1 — 2026-11-09 ~12:20 ET — setup, pins, Phase-0 decomposition

**Branch.** `lane-m/multi-bodied-cohost` from coordinator tip `0c365c8f`
(`claude/clojure-runtime-coordinator-gbm9ow`), fresh sparse clone under
`~/workspace/multi-bodied-cohost` (eve/, vs/, docs/clojure-runtime/, test/).

**Decisions adopted from the plan** (re-scope only on an operator ruling):
Go body = **let-go** (its cohost adapter exists; Eve memory is its gap).
Keys = cohost's existing **`:lg` / `:lpy`**, with `:gljr` / `:py` as aliases.
v0 shape first (no language change); v1 remote branches in Phase 3.

**Embedder ruling (operator's, binding).** The embedder is minimal and
decides nothing a program means: per process, one fixed table of region ops
— the fixed `eve.region` import group (open/map, i32/i64 load-store-CAS-add,
byte copy in/out, wait/notify, force) over a host-mapped file. No control
channel, no cancel registry, no reaper, no snapshot service, no multi-guest
shared memory. Each body is its own process; all bodies open the same Eve
domain file; Eve's cross-process model (identity, durability, disk-tier STM
seating, crash handling) applies unchanged.

**Pins (all verified firsthand this session).**

| thing | pin | evidence |
|---|---|---|
| plan of record | MULTI-BODY-PLAN.md blob `69aab0af` @ coordinator branch | API read, full text |
| cohost | johnmn3/cohost.cljc `main` @ `a956f21` | clone; `hosts/lg.lg` 1,148 lines, `hosts/basilisp.lpy` 379, `atom_eve.clj` 160 (read in full), `atom.cljc` 919 |
| eve | atom.broker coordinator tree @ `0c365c8f` | `hosts.edn`: `:glj` region 108 / types 198 / completion 578 lines; `:lg` network-only (no region/slab/coll/types root); `:lpy` region/ctypes + journal-file/python; `:vs` region/vs + journal-file/unsupported; `:jvm` region/jvm-varhandle + journal-file/java |
| let-go natives | `eve/impls/let-go/evenative/` | `region.go` 238 (read in full: load/store/CAS/add32, open-fd, mmap MAP_SHARED, fcntl locks, pid), `host.go` 619, `types.go` 516 |
| VS embedder | `vs/hosts/eve-mmap/` (`vs-eve-host.c`, `build`, `NOTES.md` read) | wasmtime 45.0.1 C API; doorbell page at `0x7FFF0000`; MAP_SHARED\|MAP_FIXED windows; `--eve-root` confinement |
| basilisp | 0.5.1 (spike pin) | to install on this box — a step, not a stop |
| hatch toolchain | wasmtime 45.0.1, wabt 1.0.36 (+ repo wabt 1.0.39), Clojure CLI 1.12.6.1673, JDK 21, bb 1.3.190, node 24, python 3.12, Go 1.24.7 (`~/.local/go/bin`) | `--version` sweep this session |

**Phase 0 decomposition (cheapest falsification first).**

- **UNVERIFIED 1 (VS-Eve + native Eve, same domain file, concurrently) —
  SETTLED at the Eve level by existing evidence.** `test/coop-atom/
  COOP-ATOM-REPORT.md` (2026-10-07, branch `claude/coop-atom-wasm`): a
  wasmtime-hosted VS program joins Eve's mmap disk atom as a full
  participant — round trip Node → JVM → bb → wasm ×2 PASS with the value
  asserted at every handoff; JVM + wasm contention PASS (3 of 3 at 5×
  scale). Caveat: proven against Eve `10760f1` + patches D1–D5 on that
  branch. Phase 0b re-verifies at the pins above with the in-tree rig
  (`eve/test/coop/`, `test/coop-atom/`) before the claim is carried.
- **UNVERIFIED 2 (cohost hosting on a file domain, not a heap domain) —
  OPEN, this is Phase 0a.** `cohost/atom_eve.clj` (JVM seat) puts program
  atoms in heap domains (`eve-atom/atom-domain {}`) and the registry in
  its own heap domain; the `:disk` tier already joins a file domain per
  atom (`persistent-atom-domain` caches by path, exclusive create of
  `<path>.root` picks the creating process; `lookup-or-create-mmap-atom!`
  joins by name). Phase 0a builds the file-domain hosting variant: the
  registry domain and the sharded program domains as files under one
  domain directory, installed through the same `install-factory!`
  contract (`:make-atom`, `:make-tier-atom`, `:frame-atom`,
  `:registry-atom`, `:eve-value?`), for the JVM seat first and the
  basilisp seat second.
- **Phase 0c — the mailbox library.** `cohost.bodies/call`: requests and
  results as Eve values in shared atoms over the Phase-0a domain (form
  text + ns in, Eve value back). No marshaling: an Eve value one body
  writes is already readable by the others.
- **Phase 0 gate** (plan): VS (wasm) + basilisp (native) + JVM (native),
  one `.cljc` program, each body computing the shared atoms' digest
  independently — digest = SHA-256 over canonical codec value bytes at a
  quiesced, epoch-checked root (`eve.digest/compute-digest`;
  `cohost.atom-eve/root-digests` already exposes `:seal` + `:sha256` per
  atom) — plus one `cohost.bodies/call` round-trip. The VS *cohost* seat
  is the Cohost-in-VS lane's line (read-only here; its Gate-0 artifact
  was inert at its last bank, probes in flight). If the seat is not
  runnable when 0a–0c land, the gate is banked as decomposed proofs with
  the three-body cohost run named as the remaining step — not smoothed
  over.

**Next.** 0a JVM file-domain hosting variant + two-process digest probe;
basilisp install + `:lpy` persistent-domain probe in parallel; 0b rig
re-verification at current pins.

## Bank 2 — 2026-11-09 ~12:40 ET — JVM substrate PASS; hosting variant + mailbox library written

**Phase 0a, Eve level: PASS (probe agent, firsthand).** Three sequential
JVM processes over one `persistent-atom-domain` at the bank-1 pins
(Clojure CLI, `CLJ_CONFIG=~/workspace/eve-env/cljconfig`): P1 creates
atom `mb/probe` (nested map: string/long/double/keyword-set/vector/
list/nested maps), prints seal `{:ptr 13 :blocks 19 …}` and digest;
P2 joins — seal and digest **byte-identical** to P1's — swaps
(`:count` 41→42, `:touched-by :jvm2`); P3 joins and reads P2's write,
seal/digest identical to P2's after-state. Digest = `eve.digest/
compute-digest` (private; reached via `requiring-resolve`, cohost's
own pattern) cross-checked against the public `root-digest [sio hdr
v]` — they agreed exactly. Sequential only: simultaneous-process
concurrency is the coop rig's evidence (bank 1), re-verified in 0b.
Digest rule for all bodies: the value digest over codec bytes,
never raw slab bytes — as the plan rules.

**Design note + lane decisions (from the probe's contract audit).**
The factory contract is five keys (`:make-atom :make-tier-atom
:frame-atom :registry-atom :eve-value?`); the file variant keeps the
shape exactly. Decisions taken here: (1) the root directory enters
through the variant's own `(install! {:dir …})` — the factory has no
config channel and the portable layer stays untouched; (2) shard
occupancy is shared state — a per-shard Eve counter atom
(`cohost.hosting/count`) whose swap!-increment both counts and names
the next atom, replacing the heap hosting's process-local counter;
(3) the mint-order term is accepted and named (bank 1's mismatch 2):
bodies running the same program in the same order mint the same
shared atoms; a restarted body rejoins existing values.

**Written (this bank):**
- `multi-bodied/src/cohost/atom_eve_file.clj` — `cohost.atom-eve-file`,
  the JVM seat's file-domain hosting: `<dir>/registry` domain +
  `cohost.registry/table`; sharded `prog-%04d` program domains;
  `:disk`/`:net` tier handles carried from the heap template;
  `close-hosting!`; `root-digests`; `hosting-state`.
- `multi-bodied/src/cohost/bodies.cljc` — `cohost.bodies`, the
  mailbox library: `:disk`-tier inbox/reply atoms over
  `<dir>/bodies`; `call` (form text + ns in, Eve value back, errors
  as one ex-info at the caller), `serve-once!` / `serve-loop!`;
  errors caught through `cohost.adapter/try-all`; unrepresentable
  results refused loudly. Poll-count timeouts (no wall clock is
  shared between bodies).

**Environment finding (priced into how probes run).** Hatch's
filesystem write guard flaps in windows: in a closed window, writes
from spawned child processes (JVM, node, python) fail `EPERM`
while shell redirections and the file tools still land; in an open
window everything works (the JVM probe ran in one). Probe runs
therefore retry into open windows or go to the venue boxes through
the job-agent door; nothing in the lane's design depends on the
local box's writes.

**Pending.** Basilisp-seat probe (install 0.5.1, two-process `:lpy`
domain probe, seat-hosting gap note) and the 0b coop-rig
assessment (patch audit D1–D5 at current pins + priced re-run) —
both in flight. Next: run the hosting probe (two JVM processes
through `cohost.atom-eve-file`: shared program atom + digests +
mailbox round-trip JVM→JVM) in the first open window, then the
same pair with a basilisp body.

## Bank 3 — 2026-11-09 ~13:00 ET — coordinator steer: Phase 1a is now CONSUME, not build

**Steer (operator-directed, relayed by the coordinator).** A
dedicated lane, `lane-m/eve-letgo`, now owns the DIRECT Eve port
to let-go — the region/letgo adapter, types/letgo, and the rest of
the let-go adapter set, built in Eve's tree. This lane's Phase 1a
changes from BUILD to CONSUME:

- This lane builds **no** parallel let-go adapters.
- When lane-m/eve-letgo's STATUS declares its 1a-consumable adapter
  set banked, this lane pulls those adapters, joins the Phase-0
  program with the let-go body, and proceeds.
- Phase 1b stays this lane's: let-go as a wasip1 command, its region
  natives forwarded to the embedder's fixed `eve.region` import
  group, proof = same program/digests with the let-go body swapped
  native → wasm.
- Phase 0 is unaffected and remains the current work.

**Checked at this bank:** branch `lane-m/eve-letgo` does not exist
yet on the remote (API ref read, 2026-11-09 ~13:00 ET) — nothing
consumable banked; the consume trigger is that lane's STATUS
declaration, watched at each of this lane's banks.

**Probe execution state.** The two-process hosting+mailbox probe
(bank 2's trio, @ 8fe49716) was filed through the job-agent door;
the router held it ("submission to vm failed") and it sits in the
sweep's queue. Local execution still waits on an open write-guard
window (bank 2's finding). Basilisp and 0b sub-agents still in
flight at this bank.

## Bank 4 — 2026-11-09 ~13:20 ET — Phase 0b assessment: patches all landed in-tree; rig moved; priced re-run

**The rig moved (assessment agent, read-only, firsthand).** The
Oct-07 harness (`test/coop-atom/run.sh`, `clj/`, `wasm/`,
`eve-patches/`) no longer exists: the Eve unification absorbed it.
The current rig is `eve/test/coop/run.sh` + `orchestrator.clj`
(17 deftests, 15 non-soak) + `tally.sh` (one JVM per scenario per
run — a corrupted atom can crash the orchestrating JVM). The two
verdict scenarios survive in shape: `round-trip-node-jvm-bb-wasm`
and `contention-jvm-wasm` (2 JVM threads + 2 wasm processes on one
atom), plus corroboration scenarios (`contention-wasm-only`,
`contention-jvm-node-wasm`, `a-shared-value-outlives-a-wasm-write`).

**Patch audit D1–D5 at current pins: every fix is PRESENT, in
re-implemented form — nothing to re-apply, and nothing applicable.**
D1 (allocator FOREIGN runs) evolved in `vs/src/vs/kernel/wasm/
alloc.vs`; D2 (Long-as-Double) in `eve_disk.vs:613`; D3 (list-next
at +8) re-implemented — `eve/src/eve/retire.cljc` reads next at
offset 0 (`NODE_NEXT_OFFSET 0`); D4 (root load without refresh)
generalized in `eve.atom/swap-attempt!` with the patch numbers
cited in-source ("behind the load (0004/0007)"), mirrored in
`eve_disk.vs` `root-ptr`; D5 (bb could not load eve.atom)
superseded — bb has a dedicated adapter set AND is now a true CAS
participant via the exclusive-hold protocol (ROOT_HOLD/
ROOT_INFLIGHT), so a pass at current pins proves **more** than the
Oct-07 pass. N1 (tally retirement), N3 (heartbeat high word), and
the `0006`/`0008` fixes are likewise in-tree; the Node diag patch
is correctly absent (it was a leak, not a fix). **The open
question is purely behavioral: do the re-implementations still
pass?**

**Toolchain gaps on hatch (priced in the assessment).** `nbb` and
`cljr` are MISSING and `run.sh` dies on both unconditionally
(~2–5 min npm install; ~5–15 min ClojureCLR install); local bb is
1.3.190 vs the validated 1.13.226 (~2–5 min to fix; skipping it
makes any bb-leg failure ambiguous); bare `vs` points at the
land38 tree (irrelevant to the coop rig — it calls `vs/bin/vs`
in-tree); `vs-eve-host` unbuilt (build's wasmtime-C-API URL
verified reachable through the proxy, ~1–3 min); everything else
cold (npm/node-gyp/shadow/lpycache prep ~5–15 min, with a Maven-429
risk on shadow's deps, remedy = round-2's Google-mirror line in
`~/.m2/settings.xml` if hit).

**The run plan (filed as a venue job at this bank).** Installs
(nbb, cljr, bb 1.13.226), then per-scenario through `tally.sh`:
3× `round-trip-node-jvm-bb-wasm` + 3× `contention-jvm-wasm` at
scale 40, then 3× both at scale 200 (the round-1 5× repeat;
`contention-jvm-wasm` is the right 5× vehicle — wasm-only sat at
its op-budget edge at 200 in round 2). Success = `TALLY …
3/3` lines, logs free of FAIL/ERROR. Corroboration if time:
`eve-baseline.sh` (Eve's own oracle, ~3.2 min measured). Total
cold ~25–50 min. No VS landing is implied by any of this — the
worker compile is a library compile against the shipped pair; a
corpus-level divergence, if one surfaces, stops and reports (it
would be integrator work, not this lane's).

## Bank 5 — 2026-11-09 ~13:40 ET — JVM body spike: NO-GO (survey banked)

Full census: `docs/clojure-runtime/multi-bodied/JVM-BODY-SURVEY.md`
(survey agent, every claim from the projects' own repos/docs;
fleet prior verdicts reconciled firsthand).

**The two names in the operator's question are not wasm
projects.** jolt-openldk = native jolt + SBCL/OpenLDK in-process
bridge to Java libraries (alpha, created 2026-10-09, 0 releases;
reads an installed JDK 25's class library; dynamic Maven jar
resolution; EPL-2.0 + GPL-3.0-CE). OpenLDK = a bytecode→Lisp JIT
runtime on SBCL — stock **Clojure 1.12.4 REPL claimed by its own
docs** — with **no wasm target of any kind**. **"hickory"**: no
JVM-to-wasm project by that name exists; Hickory is a Clojure
HTML library, Hickory DNS is Rust; the plausible referent is
**Chicory**, a wasm runtime *in* Java — the reverse direction.

**Verdict: NO-GO for a JVM-in-wasm body under the embedder
ruling; the fleet report's verdict stands, strengthened.**
CheerpJ 5 (2026-11-02: Java 21/25, full JDK in-browser, WasmGC
engine preview) remains the only productised dynamic JVM in
wasm — proprietary, browser/JS-only by architecture (its JIT
compiles bytecode to JavaScript), and its browser virtual FS
makes cross-body CAS over a shared file impossible in
principle. GraalVM Web Image: the vendor's own current docs say
`wasmtime` will not run its output; AOT/no-eval stands. TeaVM's
WASI target moved upstream (a wasmtime WASI command now exists
for Java-subset programs) but TeaVM stays blocked for Clojure
by design. No OpenJDK upstream wasm port exists. The structural
split stands: WASI has no dlopen and no shared file mapping;
every dynamic JVM needs dynamic code loading — dynamic routes
are browser-shaped, WASI-shaped routes are AOT.

**New entrant: JavaBox (2026)** — OpenJDK 21 Zero interpreter
compiled to wasm via Emscripten, browser-only, hobby-scale
(11 commits, 0 releases, 512 MB cap), Clojure never run on it.
It is the only route whose shape could change (forkable OpenJDK
OS layer). **Priced proof: ~1 engineer-week to a defensible
verdict** — baseline ~1 day; stock-Clojure boot + dynamic jar
load 1–3 days (the real falsification; expected kill points:
defineClass paths, JVM internal threads under Emscripten
pthreads, the 512 MB ceiling); out-of-browser attempt 3–10 days
(expected to fail at instantiation — the import list is the
deliverable); region-retarget sketch 1 day on paper. Not run:
the survey says no route is real for the body shape, so the
proof is priced, not executed — running it is an operator call.

**The reframe, for the operator's ruling:** if the requirement
is the *semantics* (official core.clj, dynamic eval, jar
processing) rather than the wasm shape, OpenLDK delivers it
natively today, and it is the only route where Eve's `:clj` seat
carries over unmodified (a normal OS process can MAP_SHARED the
shared domain file) — at the price of the body being a native
SBCL/jolt process (GPL-3.0+Classpath), not a wasm instance.

**Tag:** no wasm-JVM tag exists in any surveyed source; the
house JVM-seat tag is `:clj`. None invented.

**Execution state at this bank:** both venue jobs (hosting
probe, 0b re-verification) sit HELD in the job-agent store
("submission to vm failed" — the router/sweep owns held filings;
the held backlog is fleet-wide today). Basilisp-seat probe still
in flight. Phase 0 work continues on the first execution window,
local or venue.

## Bank 6 — 2026-11-09 ~13:55 ET — topology study: the one-thread model is the reference model

Full study: `docs/clojure-runtime/multi-bodied/TOPOLOGY.md`
(operator inquiry 2026-11-09 12:39 ET).

**The model.** A body is a self-contained isolate (own runtime,
heap, cohost state) sharing nothing but Eve-shared atoms over one
shared region and the mailbox. The multi-process deployment and
the one-thread co-resident deployment are **bindings of this one
model**, differing only in: region binding (domain file/mmap vs
shared memory), scheduler (OS vs the embedding program's pump),
wait (sleep/futex vs yield), crash domain. The embedder ruling
holds **per isolate exactly as per process** — each guest gets
the same fixed region-op table; the pump is not a control
channel (it decides nothing a program means; it only gives CPU,
and belongs to the embedding program, not the embedder).

**Named deltas (the study names eight; none assumed away):**
- **D-T1 (the big one): a blocking wait deadlocks the only
  thread.** Forced discipline: cross-body call = post + ticket;
  await = pump until it lands, never block. The mailbox **data
  plane is unchanged** (`serve-once!` already is the one-thread
  server primitive); the control plane gains `call-async` +
  pump-`await` bindings beside `call`'s sleep-poll. **v1 resolver
  lowering is topology-parameterized in wait discipline, not
  addressing.**
- **D-T2:** every wait (spin, STM retry, region wait) must be a
  yielding wait in one thread — a seat discipline at the region
  adapter. Interleavings shrink to yield points; values
  unobservable, liveness assumptions are the delta.
- **D-T3:** crash granularity is a deployment property — guest
  traps stay contained per isolate; host-level faults take all
  bodies. Value semantics unchanged (programs already can't
  depend on a peer surviving); liveness is weaker in one thread.
- **D-T4:** reentrancy discipline is a mailbox discipline in
  *both* bindings (await must pump own inbox, or callback graphs
  deadlock in processes too); D-T1's discipline fixes both.
- **D-T5:** value isolation holds by construction; resource
  isolation weakens (coupled memory pressure, host OOM = all
  bodies). Boot order *strengthens*: a fixed pump order makes
  bank 2's mint-order term easier to keep.
- **D-T6:** cohost's factory registry is a process-global
  singleton — same-runtime co-residency needs classloader-style
  isolation; the planned bodies are different runtimes, so the
  planned co-residency never meets it.
- **D-T7/T8:** clocks already poll-counted in v0 (no delta);
  memory ordering is free in one thread (no delta).
- **Provably not a delta: the Phase-0 acceptance.** Digests are
  value-level — value-correctness gates are topology-portable;
  contention/stress gates are not (yield-point interleavings
  only). Correctness may be proven in whichever topology a venue
  allows; the coop contention proof still needs the concurrent
  binding.

**Forcing case confirmed:** in single-threaded environments
(browser main thread, minimal WASI hosts) the isolate model is
the only deployment; the per-process plan is a deployment of
this model, not a different design.

**Perf exploration (priced, cheapest first).** Predicted wins:
mailbox RTT (real but masked at v0's 50 ms poll — measurement
must use tight pump/wait-notify to see it), atom-op cache
locality (~parity per op expected), startup (isolates < process
creation; runtime boot dominates both). Predicted losses: zero
cross-body CPU parallelism (contention work stays
process-binding), head-of-line blocking on long evals,
duplicated heaps, serialized GC. **M1** (~½ day): process-
binding baselines ride the already-filed probes (tight-poll RTT
variant + op rates + startup). **M2** (~1–2 days, rides Phase
1b/2): the first true one-thread measurement — the same wasip1
bodies run as separate processes vs both guests in one embedder
process under a pump; same digest program + RTT both ways;
nearly free once 1b exists. M3 (browser arm) not priced — no
browser body is ruled in.

## Bank 7 — 2026-11-09 ~14:05 ET — basilisp seat: Eve loads, sandbox wall named, seat hosting written

**Basilisp probe (agent, firsthand).** basilisp 0.5.1 installed
clean (venv; immutables 0.21 wheel, pyrsistent 0.20.0). Two
sandbox facts: the `.lpyc` bytecode cache cannot be written from
that seat (`PermissionError` in the importer) — the working
configuration is `PYTHONDONTWRITEBYTECODE=1`, now baked into the
lane's runner. Eve then **loads fully on basilisp and reaches
domain-open** (~2 min compile/load) — the `:lpy` Eve adapter set
(region/ctypes, coll/basilisp, types/basilisp,
journal-file/python) is loadable as it stands.

**The wall, verbatim and isolated:** `persistent-atom-domain`
dies at `region/ctypes`' `mmap.mmap(..., MAP_SHARED,
PROT_READ|PROT_WRITE)` with `PermissionError: [Errno 1]
Operation not permitted`. Isolated in ~50 ms probes: pure-Python
mmap, ctypes libc.mmap, and a compiled C tester **all** fail
identically on /tmp, ~/workspace and /dev/shm from that subagent
sandbox; `MAP_PRIVATE` succeeds; the `.root` file was created
and truncated (8320 zero bytes) before the mmap failed. This is
a **sandbox property, not an Eve or basilisp defect** — the JVM
probe's domain files on the same box carry real slab content.
The basilisp half of UNVERIFIED 2 therefore stands **unrun, not
failed**: the probe (create / join-swap / verify, value+seal+
digest printed per process) is ready and is filed as a venue job
at this bank; the venue's own result will either carry the
digests or record the same EPERM as a venue property.

**Seat hosting gap — confirmed and now filled for Phase 0.**
`cohost/hosts/basilisp.lpy` is the seat *adapter* only; no Eve
hosting existed for `:lpy` (factory implementations lived only
in the JVM and CLJS seat files) — without one, cohost program
atoms on basilisp are native atoms and Phase 0 cannot run there.
Written at this bank: `multi-bodied/src/cohost/atom_eve_file.lpy`
— the same ns as the JVM file, the same file-domain design
(registry domain, sharded prog domains, counter-atom occupancy,
close-hosting!, root-digests). One named seat difference: the
`:net` tier is not seated on `:lpy` yet (Eve's remote-atom is a
plain map handle; its IDeref/IAtom wrap is a follow-up with the
JVM reify as template) — it throws a named ex-info rather than
guessing, and Phase 0 does not use it.

**Banked with this bank:** the probe agent's probe as lane files
(`multi-bodied/probe/lpy_main.lpy`, `run-lpy-probe.sh` — venv +
basilisp 0.5.1 + the three modes, self-contained for a venue).

**Execution state:** three venue jobs now filed (JVM hosting
probe, 0b coop re-verification, basilisp probe); the first two
sit HELD in the job-agent store (router submission failures,
sweep-owned). Next gate-shaped step once any execution window
lands: the two-body program run (JVM + basilisp through both
seats' file hosting over one domain, digests + mailbox
round-trip) — drivers already banked on the JVM side; the
basilisp side joins via the same trio pattern.

## Bank 8 — 2026-11-09 ~13:10 ET — successor seat: collections swept (all three jobs still HELD, credentials still dead); 1a watch: eve-letgo exists, consumable set not yet declared

**Seat.** Successor seat; inheritance verified firsthand — branch tip
`b72e6836` (API read-back at open), STATUS banks 1–7,
JVM-BODY-SURVEY.md and TOPOLOGY.md read in full, ops card read.
Banked work not redone.

**Collections — nothing landed; all three venue jobs still HELD.**
Job-agent store read directly: `held-multi-bodied-phase0-jvm-hosting-probe`
(routed 12:28 ET), `held-multi-bodied-phase0b-coop-reverify` (12:31),
`held-multi-bodied-phase0a-lpy-probe` (12:44) — each state
"submission to vm failed", job_id null, records kept for the sweep.
All five venue mailboxes (Grok, cc-vm, vm, vm-b, Mac) read at their
current tips and grepped for this lane: **no DISPATCH, ACK, or
RESULT for any of the three jobs in any mailbox** — they never
reached a venue. Root cause verified still live firsthand at this
seat: `git ls-remote` from hatch fails with "could not read
Username for 'https://github.com'" — git's credential path is still
dead, so the router's submissions still fail and the held jobs
cannot resubmit. The operator's GitHub re-sign-in remains the
unblocking act (his, already reported). No re-filing from this
seat: the held records resubmit unattended on recovery, and a
duplicate filing would double-run.

**Phase-0 gate run — not fired; its trigger is named.** The
two-body run (JVM + basilisp through both seats' file-domain
hosting over ONE shared domain file, independent digests + one
mailbox round-trip; drivers banked, bank 7) fires on the first of
the JVM-hosting / lpy probe RESULTs landing. Local execution is
not an open window for this seat: file writes from this seat's
processes fail `EPERM` in both ~/workspace and /tmp (verified
repeatedly at seat open — the write guard in its refusing form;
bank 2's finding), and the basilisp half is venue-only regardless
(bank 7's MAP_SHARED finding). No gate verdict is claimed from
anything short of the run itself.

**Phase 1a watch — lane-m/eve-letgo now EXISTS; consumable set
NOT yet declared.** At bank 3 the branch did not exist; it now
stands @ `5c50f03c` — exactly one lane commit over its base (the
release pin `4eb6de009951`): `STATUS-EVE-LETGO.md` (charter, pins,
recon, build list), read in full at this seat. Its 1a-consumable
set is its build items 2–4 (region/letgo + evenative i64 /
exchange / wait-notify extensions; hosts.edn `:lg` root set;
types/letgo), which its STATUS flags "when ready" — not banked,
not declared. Its own next step is a baseline venue job (assemble
+ build + net-atom smoke), not yet run at this read. Consumption
not started; the trigger remains that lane's STATUS declaration,
watched at each of this lane's banks.

**VS seat (the gate's third body) — checked, unchanged.** 600
remote branches scanned: no cohost-in-VS artifact branch under
that naming; `claude/cohost-coord-2` unchanged at its known tip.
The VS body remains the separately-coordinated seat's piece —
checked here, not built, per charter. The gate's decomposed
proofs stand as banked (bank 1).

**Carried verdicts untouched:** JVM-body leg NO-GO (bank 5; the
OpenLDK reframe awaits the operator's ruling); topology reference
model = one-thread isolates with the eight named deltas (bank 6);
perf M1 baselines still ride the filed probes — which are the
held ones, so M1 remains queued behind them.

**Next.** (1) Any of the three RESULTs lands → collect it in
full, then fire the two-body Phase-0 gate run. (2) eve-letgo
declares its consumable set → begin 1a consumption. (3) Credential
recovery → the sweep resubmits the held jobs unattended; collect
on their RESULTs.

## Bank 9 — 2026-11-09 ~17:10 ET — successor seat: step 0 verified, 1a consumption staged, basilisp wall under re-derivation

**Seat.** Successor seat; the lane sat unstaffed from bank 8
(~13:10 ET) until this seat opened — the gap was the coordinator's
staffing failure, named as such in this seat's charter; this seat
is the fix. Inheritance verified firsthand at open: branch tip
`71ccb93e` (API read), plan of record and STATUS banks 1–8 read in
full, JVM-BODY-SURVEY.md and TOPOLOGY.md byte-identical between
the local worktree and the remote tip (blob hashes match).

**Step 0 — the three held venue jobs: records INTACT and
correctly specified; collection ownership taken.** All three
records read directly from `~/workspace/job-agent/jobs/` at this
seat: `held-multi-bodied-phase0-jvm-hosting-probe` (routed
12:28 ET), `held-multi-bodied-phase0b-coop-reverify` (12:31),
`held-multi-bodied-phase0a-lpy-probe` (12:44) — each still
`held — submission to vm failed`, job_id null, exactly as bank 8
left them; no RESULT has landed for any of them (bank 8's mailbox
sweep stands; nothing in the store has moved). Specification
checks, all passing:

- **Pins are ancestors.** The branch history is linear through
  the three filing pins — `8fe49716` (probe trio, the JVM-hosting
  job's pin) → `d59b129b` (bank 4, the coop job's pin) →
  `b72e6836` (bank 7, the lpy job's pin) → tip `71ccb93e` —
  verified from the API commit list.
- **The instruments at the tip are the instruments filed.** The
  jobs clone the branch at fire time, so what matters is the
  tip's probe sources: all seven files under
  `multi-bodied/probe/` are byte-identical to the pinned-era
  copies (blob hashes matched file by file), and
  `multi-bodied/src/cohost/` (atom_eve_file.clj, bodies.cljc,
  atom_eve_file.lpy) is in place. A fire today measures exactly
  what the filings specify.
- **Deliverables match the branch layout.** Each record's
  deliverable is a PROBE-*.md under
  `docs/clojure-runtime/multi-bodied/` — the directory exists
  at the tip.
- **Local staging is faithful.** The local worktree's `eve/`
  tree hash equals the tip's `eve/` tree hash (`ef88fe8f`), so
  local runs measure the tip's Eve, not a stale tree.

On the first RESULT landing, this seat collects it in full and
fires the Phase-0 gate run (bank 8's arming: two-body JVM +
basilisp run over one shared domain file, independent digests +
one mailbox round-trip; drivers banked). The resubmission trigger
is unchanged and the operator's: the held records resubmit
unattended when git credentials recover (his GitHub re-sign-in);
no duplicate filing from this seat.

**Phase 1a consumption — STAGED.** `docs/clojure-runtime/
multi-bodied/PHASE-1A-CONSUMPTION.md` is banked with this bank:
the consumable-set inventory (from eve-letgo's STATUS 1–5, read
firsthand at its tip `45249a78`), the declaration signal
(eve-letgo flags the set READY in STATUS-EVE-LETGO.md on its
hosts.edn step-B landing), a six-step consumption procedure
(pin/fetch → base-divergence diff → overlay → suite gate →
`:lg` seat hosting variant → Phase-0 program join), and the
named risks. State at staging: the set is NOT declared —
types/letgo is unwritten there (gated on its job4 part-3 dialect
answers) and job4 stands awaiting a Grok slot at the door.
Consumption has not started; the review is the preparation.

**Basilisp wall — re-derivation in flight.** Bank 7's wall was a
property of that seat's sandbox (`MAP_SHARED` + `PROT_WRITE`
mmap → EPERM, three methods). Re-derived at this seat before any
fix work: raw mmap probes from THIS sandbox succeed on
~/workspace, /dev/shm and /tmp — create, `MAP_SHARED` +
`PROT_READ|PROT_WRITE` map, write, readback all verified
(2026-11-09 ~17:05 ET). The syscall-level wall does not stand
here. The full Eve-level probe (the banked
`run-lpy-probe.sh`: three basilisp processes, create / join-swap
/ verify over one domain) is running locally at this bank; its
verdict lands in bank 10 — a pass banks the wall's fall as a
correction naming the discriminator (seat sandbox, not Eve, not
basilisp); a failure banks its fresh provenance line.

**Carried, untouched:** decision (v) stays the operator's (no
spend); Phase 0 gate decomposition (bank 1) stands; M1 perf
baselines still ride the held probes.

**Next.** (1) Bank 10: the lpy probe verdict. (2) Any held-job
RESULT → collect + Phase-0 gate run. (3) eve-letgo READY flag →
execute PHASE-1A-CONSUMPTION.md as written.

## Bank 10 — 2026-11-09 ~17:50 ET — successor seat: BASILISK WALL DOWN (correction); probe digest leg blocked by a new :lpy finding; collection + 1a watch re-verified

**Seat.** Successor seat; predecessor banked STATUS 9 + the
JavaBox probe record and ended without a declaration (named in
this seat's charter). Inheritance verified firsthand: branch
tip `bdd8f3dc`, STATUS banks 1–9 and JAVABOX-NODE-PROBE.md read
in full; the seven probe files at the tip byte-identical to the
local worktree copies (blob hashes matched again at this seat).

**CORRECTION — bank 7's basilisk sandbox wall does NOT stand.**
Bank 9's syscall-level re-derivation (raw `MAP_SHARED` +
`PROT_WRITE` mmap succeeds from a successor sandbox) is now
carried to the Eve level. Two fresh local runs at this seat,
three sequential basilisp processes each over one fresh file
domain (create / join-swap / verify):

- Run 1 — the banked instrument (`run-lpy-probe.sh`, fresh venv
  + fresh domain `/tmp/mb-dom-lpy`): P1 created the atom and
  printed VALUE + SEAL `{:ptr 11, :blocks 16, :name-hash
  1488094359, …}`; P2-BEFORE and P3 read the identical VALUE
  with seals **byte-identical to P1's**. Every mode then died
  at the report's DIGEST line (the new finding below), before
  the swap leg could execute.
- Run 2 — a digest-guarded seat variant (identical except the
  DIGEST line prints `DIGEST-ERROR` instead of throwing, and a
  fresh domain `/tmp/mb-dom-lpy2`): all three modes exit 0.
  P1 SEAL == P2-BEFORE SEAL (`:ptr 11`); the swap **executed**
  (P2-AFTER VALUE carries `:touched-by "p2"`, `:count 42`;
  seal advanced to `:ptr 20`); **P3 VALUE and SEAL ==
  P2-AFTER exactly** — P2's write is visible to a third
  process. (Seal `:digest` is compared within a run, as in
  bank 2's usage; `:ptr` / `:blocks` / `:name-hash` agreed
  across both runs.)

The discriminator is named: bank 7's EPERM was a property of
that seat's subagent sandbox, not of Eve, not of basilisp, not
of this box. **The `:lpy` half of UNVERIFIED 2 is SETTLED at
the Eve level locally** (sequential processes; simultaneous-
process contention remains the coop rig's evidence, Phase 0b).
Provenance: tree `lane-m/multi-bodied-cohost` @ `bdd8f3dc`
(eve tree as banked; probe blobs verified above); tools on the
actual PATH — python 3.12, basilisp **0.5.1** (fresh venv:
immutables 0.21, pyrsistent 0.20.0); fresh staging throughout
(`~/workspace/mb-lpy-seat-run`, `~/workspace/mb-lpy-seat-run2`,
fresh domains), 2026-11-09 17:26–17:48 ET.

**New finding — F-MB-LPY-ROOTDIGEST: the probe's digest leg
cannot run on `:lpy`.** In every mode of run 1 (and as
`DIGEST-ERROR` in every mode of run 2), `(d/-root-header-off v)`
on the deref'd atom value throws `No implementation of method
-root-header-off found for type basilisp.lang.map.
PersistentMap` (`eve.deftype-proto.data` IEveRoot) — including
on values freshly decoded from the slab. So on `:lpy` a
persistent atom's deref materializes host PersistentMaps with
no IEveRoot, while the JVM seat serves the same report shape
(bank 2: digests printed, cross-checked). Consequences, at
exactly this strength: (a) the Phase-0 gate's digest comparison
cannot yet be served from the `:lpy` seat through this call
shape — the header offset must come from the atom/root
machinery rather than the value, or `:lpy` materialization must
yield Eve roots; **the layer is not adjudicated by this seat**
(the discriminator is the JVM seat passing the same shape);
(b) the held venue lpy probe carries the unguarded instrument,
so its RESULT — when it lands — is expected to print VALUE +
SEAL and then die at P1's DIGEST line with this signature; the
wall question it was filed to answer is answered locally
regardless (above).

**Collection — re-verified, unchanged.** All three held
records read again at this seat: still `held — submission to
vm failed`, job_id null, no RESULT in the store. The trigger
is unchanged and the operator's (GitHub re-sign-in restores
the router's sight; the records resubmit unattended). No
duplicate filing. On the first RESULT this lane collects it in
full and fires the Phase-0 gate run per bank 8's arming — now
with F-MB-LPY-ROOTDIGEST named as the gate's known `:lpy`
digest blocker.

**Phase 1a watch — eve-letgo advanced; set NOT declared.**
eve-letgo tip is now `974fbe38` (its STATUS 7): its proof job's
RESULT #152 died at the venue clone step (that filing asked
the job shell to clone; its scripts now take source from their
own checkout) and was re-filed as Grok DISPATCH #154,
collection armed on that seat. Hosts.edn step B has not landed;
no READY flag. Consumption remains staged
(PHASE-1A-CONSUMPTION.md); the trigger is unchanged.

**JavaBox — untouched, per charter.** The probe record stands
as evidence for the operator's (v) ruling; no body built, no
probe extension.

**Declaration — this seat parks on named triggers.** The only
remainders are genuinely event-gated: (1) any of the three
held jobs' RESULTs landing (trigger: the operator's GitHub
re-sign-in) → collect + Phase-0 gate run; (2) eve-letgo's
READY flag on its step-B landing → execute
PHASE-1A-CONSUMPTION.md as written. Both triggers are named,
armed, and owned by the next seat's step 0. Nothing else is
open on this lane: the wall remainder is closed by this bank,
and (v) is the operator's.

## Bank 11 — 2026-11-09 ~18:40 ET — Route 1 seat: ruling (v) banked, implementation opened

**Ruling (v) is IN and banked.** The operator ruled
(2026-11-09 ~18:34 ET): both JVM-body routes are implemented
— Route 1, a single shared host (the JavaBox body in one
Node host, the Eve region in the host's shared memory), and
Route 2, multiple hosts sharing common memory between them
(the native OpenLDK/jolt body as its own host process over
the shared Eve domain). Recorded in
`docs/clojure-runtime/multi-bodied/RULING-V.md`; the plan of
record carries a dated delta pointing to it. Route 2 is a
separate seat's work; this seat does Route 1 only.

**Route 1 seat staffed; step 0 done.** Queue, in order:
(1) a real Eve region for the JVM seat over windows in the
JavaBox instance's shared linear memory — a new region
adapter, `eve/adapters/region/javabox-sab`, productizing
the exchange probe's SabRegion shape (the probe records are
its spec: host presets the memory, `(null, offset)` Unsafe
forms only, handshakes on monotone words, host views built
on fresh buffer fetches after boot); (2) an Eve domain open
over that region — `persistent-atom-domain` unchanged, the
domain file demoted to a snapshot artifact (host loads it
into the windows at open; force = the host snapshot
handshake, REQ → snapshot + fsync → ACK); (3) the JVM body
as a Phase-0 participant inside the host — the 0a program
shape (deterministic mint order, writes from each side,
`cohost.bodies/call` round-trip) against the SAB-backed
domain, with the JS-side participant (Eve's CLJS seat in a
worker, over the same buffer) as the second body; gate =
the Phase-0 digest discipline, seals + digests equal across
participants at quiescence; (4) the topology's limits named
in the record as the implementation itself confirms them.

**Design notes banked with this seat's charter (to be
verified in the build, not assumed):** create/join is Eve's
`proc/create-exclusive!` on `<base>.root`; inside JavaBox
that token lives in the in-memory wasm FS, so the SAB
hosting variant pre-places the token for any domain the
host loaded from a snapshot (join, never re-init) and the
JS participant's tokens are pre-placed host-side (the JVM
body is the one creator per domain; the participant joins).
Region growth re-windows (allocate + copy + republish the
directory entry); the directory of named windows lives in
the shared memory itself, published by the JVM body at a
control offset the host learns from the body's own output —
the exchange probe's publication step, productized.

## Bank 11 — 2026-11-09 ~18:45 ET — Route 2 seat opens: operator (v) ruling IN — BOTH routes; this seat takes Route 2 (multiple hosts, common memory)

**Seat.** Route 2 implementation seat, staffed on the operator's
(v) ruling (2026-11-09 ~18:34 ET): "We want both options
implemented. single shared host and multiple hosts sharing common
memory between them." Route 1 (single shared host — the JavaBox
body inside one Node host, its Eve region in the shared memory)
is a separate seat; this seat does not do its work. **This seat
is Route 2: multiple hosts sharing common memory** — each body
its own host process over the shared Eve domain file
(MAP_SHARED), the JVM body running **natively** on the
OpenLDK/jolt route (bank 5's reframe, now ruled in): a real
dynamic JVM as an ordinary process, Eve's `:clj` seat carried
over unmodified.

**Inheritance verified firsthand at open:** branch tip
`8a773482` (the SAB exchange probe banked on bank 10's
`1bd450ee`); plan of record, JVM-BODY-SURVEY.md (incl. the Node
delta) and STATUS banks 1–10 read in full; the Phase-0
instruments read (`multi-bodied/probe/{call,serve,read}.clj`,
`run-jvm-hosting.sh`, `lpy_main.lpy`; `multi-bodied/src/cohost/
{bodies.cljc, atom_eve_file.clj, atom_eve_file.lpy}`).

**Route decision, reconciled first (per charter).** The fleet's
jolt on this box is v0.8.23, a standalone Clojure binary — it
carries no OpenLDK bridge and is not a JVM, so it cannot carry
Eve's `:clj` seat (the seat's arms are JVM interop:
FileChannel.map MAP_SHARED, VarHandle). **OpenLDK is the
route**: stock Clojure (its own claim: Clojure 1.12.4 boots and
runs its REPL; `make clojure` builds a warm image) on a runtime
whose processes are ordinary OS processes — bank 5's Q3: the
only route where the `:clj` seat carries over unmodified.
Licensing as surveyed: GPL-3.0 + Classpath (OpenLDK).

**Work, in order (this seat):**
1. Stand up the native body: OpenLDK built on this box (SBCL +
   ocicl + JDK 25 classlib — the box carries JDK 21 only, so
   JDK 25 is an install, per charter), stock Clojure running,
   Eve's `:clj` seat loaded, as its own ordinary process.
2. Three-body Phase-0 run over ONE domain file,
   concurrently-as-processes: the native JVM body (OpenLDK),
   the reference JVM body (stock JDK — the bank-2 shape), and
   the basilisk body (bank-10-corrected seat). Gate: per-body
   reads agree (values + seals; digests where the seat supports
   them), a write from each body visible to the others, and a
   `cohost.bodies` mailbox round-trip across bodies.
3. The topology record: what the native body costs and buys
   against Route 1.

**Named block, not fixed here:** the `:lpy` leg's DIGEST
comparison is blocked on **F-MB-LPY-ROOTDIGEST** (bank 10;
`:lpy` deref'd values carry no IEveRoot; the lpy lane owns the
re-derivation and fix). This seat compares the `:lpy` leg by
**seals**, and banks the digest leg as blocked on that finding.

**Installs at this bank:** SBCL 2.2.9 (apt), libffi-dev +
pkg-config (apt), ocicl 2.15.0 (upstream binary), OpenLDK
cloned (atgreen/openldk, depth-1), Temurin JDK 25 tarball
downloaded (Adoptium) — build follows in bank 12.

**Untouched by this seat:** the three HELD venue jobs and the
Phase 1a consumption (their triggers stand, bank 10); Route 1's
work; F-MB-LPY-ROOTDIGEST's fix (the lpy lane's).

## Bank 12 — 2026-11-09 ~19:25 ET — Route 1 seat: region adapter + hosting landed; domain create and snapshot-join PROVEN on stock JVM; the shared-host gate run is in flight

**The region adapter is banked** — `eve/adapters/region/javabox-sab/src/eve/region.clj` (commits 365abd871d, 17dbf0ae16): Eve's `eve.region` over windows in the host's shared linear memory. A window is an `Unsafe.allocateMemory` allocation (an allocation IS a linear-memory offset here, per the SAB probe); windows are named in a directory the body writes into the memory (control block + 128-byte entries: STATE/OFFSET/LENGTH/ALLOCLEN/EPOCH/NAME); the host learns the control offset from the body's printed `EVE-SAB-CTRL <offset>`. All atomics go through the `(null, offset)` Unsafe forms; `-wait-i32!` is a spin-poll; `-sync!` is the force handshake (bump monotone FORCE-REQ, spin for FORCE-ACK — the host snapshots every LIVE window). Snapshot load is a directory handshake: manifest entries start SNAPSHOT-AVAILABLE; an open allocates, marks FILLING, and waits for the host to fill and mark LIVE.

**Proven on a stock JVM (the protocol with a thread playing the host), fresh staging both runs:** run A created a real `persistent-atom-domain` over the adapter, minted an atom, two durable swaps → VALUE `{:n 42, :trail [:a :b]}`, SEAL `{:ptr 10, :name-hash -1666392541, :blocks 6, :digest -378929895}`, forces ACKed per commit and at close, 33 windows snapshotted. Run B (fresh process, fresh memory, manifest from run A's snapshot) joined and read back the identical VALUE, SEAL, and DIGEST `[2022064804 2008039127 -1695595650 1365929649 -1001428583 276616591 1697809382 347212492]`. Steps 1–2 of the Route 1 brief are therefore proven at the protocol level; what remains is the same shape inside JavaBox, which is the gate run below.

**Reconciliation (phantom discipline):** the dev tree's Eve is the local clone's vendored copy; the region-relevant branch files — eve/src/eve/mem.cljc, atom.cljc, deftype_proto/alloc.cljc, map.cljc — were fetched from the branch tip and are BYTE-IDENTICAL to the dev copies (md5), so the stock-JVM proof exercises the branch's own region contract. Provenance: tree = lane tip + this seat's commits above; tools = OpenJDK 21.0.13 (stock, this box), node v24.22.1, Clojure CLI 1.12.6.1673, shadow-cljs 3.3.6.

**The create/join hazard, found by reading `persistent-atom-domain` and discharged in the hosting:** Eve decides create-vs-join by an exclusive create of `<base>.root` in the BODY's filesystem — inside JavaBox that filesystem starts empty every boot, so a snapshot-loaded root would be re-initialised (wiped) without a countermeasure. `multi-bodied/src/cohost/atom_eve_sab.clj` (banked) pre-places the empty token file for every root whose window already exists in the directory (at install!, from the manifest; and lazily at every domain open, in case a peer created the domain mid-run). The choreography names one creator per domain: the JVM body creates and prints JVM READY; the host starts joiners only after it.

**Roles, one design decision recorded:** the JVM body SERVES the mailbox and the JS participant CALLS. `cohost.bodies` evaluates request forms with the seat's own eval; compiled ClojureScript has no runtime eval to serve with, and the caller path never evaluates — so the seats take the roles their runtimes can honestly fill. The gate's substance is unchanged (the 0a program's two calls, both tags, digest agreement at quiescence).

**Also banked:** `multi-bodied/src/cohost/atom_eve_sab.cljs` (join-side hosting; its `:net` tier is named unseated, as the basilisp hosting names it), `eve/adapters/region/javabox-sab-js/src/eve/region.cljs` (participant regions: join-only windows, entry offset re-read per op so a grown window is followed; i64 via BigInt64Array Atomics surfaced as Numbers; `-wait-i32!` a real futex wait in 50 ms slices — the JVM body cannot notify, so slices re-check the word; heap regions in a private SAB), the participant program + worker entry, the two JVM body programs (serve/read), and `multi-bodied/route1/host.mjs` — the host itself: preset shared memory, JavaBox instantiation, manifest/fill/force service on a 5 ms tick, participant start on JVM READY, gate and reader verdicts; body.jar is written with python zipfile (this box's JDK is a JRE — no jar binary).

**Participant smoke (standalone, fake control block):** the compiled participant (shadow release, 425 KB) loads the full Eve CLJS graph in a worker, passes install!, and performs Eve's create-token step on the real filesystem (`mb/prog-0001.root`) before waiting on the root window — the join-side spin, as designed.

**Gate run 1 died on a dev-tree composition bug, named plainly:** the first host run's body.jar had no `eve/region.clj` — in this seat's dev layout the new adapter sat OUTSIDE the copied eve tree (in the repo it is inside, at eve/adapters/region/javabox-sab, which is where it is banked). Dev tree aligned to the repo layout; host hardened (a body's stderr "Execution error" or a nonzero JBOX_EXIT now fails the run immediately instead of hanging a waiter); gate run 2 is in flight as this bank lands. Its verdict banks in bank 13 with the reader leg.

## Bank 13 — 2026-11-09 ~20:20 ET — participant defect isolated to the HAMT leaf decode

Gate run 5's participant death (RangeError in a slab read during a map
lookup) is RE-DERIVED and narrowed, provenance: branch Eve files
byte-identical to dev tree (md5-checked); Temurin 21.0.13+9; node
v24.22.1; fresh staging per probe (planted directory built from gate
5's own snapshot, 66 windows).

What is PROVEN sound (each read compared against ground truth computed
from the snapshot files): the directory protocol (names, counts,
states), root-region words, slab block words through the sio and raw,
and both registry key strings' bytes in slab2 block 3 — all
byte-identical between the CLJS participant and the files. The JVM
reading the same snapshot bytes returns REGISTRY
{"cohost.atom/1-0" 2, "cohost.hosting/count" 1} and the prog value
{:step 1, :trail [:jvm], :by {:jvm 7}}.

The defect: through the SAB hosting, the participant's read of that
registry map yields count=2 and one exact entry
["cohost.atom/1-0" 2], but the second entry seqs as [nil nil] and
(get reg "cohost.hosting/count") misses. So one HAMT leaf entry
decodes and the other does not — the failure lives in the CLJS HAMT
leaf/value decode of a JVM-written trie, not in the region layer.
In the live gate the same bad decode walked a garbage child pointer
(RangeError); against static planted bytes it returns nils.

Correction banked: probes 3–7 of this session bypassed the hosting's
create/join token placement and so created a fresh domain inside the
SAB instead of joining the planted one; their "stall/nil" results are
methodology artifacts and are withdrawn. Probe 2 and probe 8 (through
the hosting) are the valid repro line.

Next: a minimal cross-writer repro (JVM writes a fresh 2-key registry
through the SAB hosting + emulator; the participant reads it) to bisect
the trigger shape, then the leaf decode itself.

## Restoration note 2 — 2026-11-09 ~20:12 ET — buildout lane

Commit `36c5b47a7` (the Route 1 seat's bank 13) again replaced this file from an older base. The sections below are restored byte for byte from commit `758387b7e`. **To the Route 1 and Route 2 seats: append to this file; do not write it whole** — two whole-file writes have now dropped ten banks between them (restored both times).

## Bank 12 — 2026-11-09 ~19:20 ET — Route 2 seat: native-body toolchain built by hand around three sandbox facts; OpenLDK build in flight

**Program banked first (commit-as-you-go):** the three-body
Phase-0 program is on the branch —
`multi-bodied/probe/route2/body.clj` (both JVM bodies; body key
from env), `multi-bodied/probe/route2/lpy_main.lpy` (the
basilisk body), `multi-bodied/probe/route2/run-route2.sh`
(runner + gate checker). Choreography: every body installs its
seat's file-domain hosting over one MB_DIR, mints the program
atom first, tags it (`:ldk 100`, `:jvm 42`, `:lpy 7`), waits for
all three tags, then the mailbox ring `:ldk → :jvm → :lpy →
:ldk` runs in a deadlock-free sequence (serve/call order fixed
per body). Gate as chartered: values equal across bodies, seals
equal across all three, digests equal between the two JVM
bodies; the `:lpy` digest leg prints BLOCKED
F-MB-LPY-ROOTDIGEST if it throws (seals carry that leg).

**Toolchain facts measured on this box (each cost a step, none
a stop):**
- **ocicl cannot run under the fleet's authenticated proxy
  env**: its startup parses the proxy URI with puri, which
  rejects the credentialed URI ("illegal URI … [12]") and drops
  to an SBCL debugger prompt — from the outside this looks like
  a silent hang. Workaround: the no-auth proxy
  (198.19.0.1:3128) parses clean and CONNECTs fine.
- **ocicl's own downloads then stall anyway** (Drakma through
  the proxy: ~15 OCI blobs in ~40 min, one blob pending 15+
  min). The same blobs fetch via curl in <1 s each (ghcr token
  → manifest → layer). All **118 systems from ocicl.csv were
  vendored by a curl driver** into `openldk/ocicl/` (118/118,
  zero failures), in ocicl's own layout.
- **The root filesystem is ephemeral**: the apt-installed SBCL
  2.2.9 vanished with a VM replacement mid-seat. Everything now
  lives under `~/workspace`: SBCL 2.5.10 (official binary,
  `tools/sbcl-home`), Temurin JDK 25.0.5 (`tools/`), ocicl
  2.15.0 (`~/.local/bin`). The Makefile's `uiop` assumption is
  met by a one-line `~/.sbclrc` (`(require :asdf)`).
- OpenLDK cloned (atgreen/openldk, depth-1); its JNI bridge
  compiled clean against JDK 25; the Lisp build
  (`make DYNAMIC_SPACE_SIZE=4096`) is compiling the dependency
  systems at this bank.

**Reference-side staging done:** cohost.cljc fetched at the
lane's bank-1 pin `a956f21` by API (atom/adapter/scan/atom_eve —
the layer's require chain); the bank-10 basilisk venv is reused
for the `:lpy` body.

**Next:** OpenLDK build completes → stock-Clojure smoke on it
(its own `make clojure` warm image) → Eve `:clj` seat load
smoke in the native process → the three-body run.

## Restoration note — 2026-11-09 ~19:45 ET — buildout lane

Commit `d511a52fa` (the Route 2 seat's bank 12) replaced this file from a base that predated four sections; they are restored below, byte for byte, from commit `f5bad3256`: the Route 1 seat's banks 11 and 12 and the buildout lane's banks 13 and 14. Nothing in them was re-written. Banks in this file are appended, never the file rewritten.

## Bank 13 — 2026-11-09 ~19:27 ET — buildout lane opens: the hosting never shared a program atom (fixed, JVM hosting probe PASS); two instrument/producer defects re-derived; default-flow intent banked

**Seat.** The standing buildout lane (IMPL-PLAN.md is its handoff). Opened ~19:14 ET at branch tip `7165e1f0d` (the charter's `307cdd2b` is an ancestor; the Route 1 seat's eight commits since are absorbed). Read in order: IMPL-PLAN.md, MULTI-BODY-PLAN.md, RULING-V.md, STATUS banks 10–12. IMPL-PLAN §2.7's housekeeping is already done — Route 2's opening bank is in this file (the second "Bank 11").

**This box is not the box the charter describes (measured, not inferred).** A fresh cloud container: 4 CPUs, 15 GB, Ubuntu 24.04. `git push` over HTTPS works here (every push below is verified by `git ls-remote`). There is no `~/workspace/ops-board/` (`ls: cannot access`), no job-agent store, no router: the three held venue jobs and the ops card cannot be read or written from this seat. Nothing of the earlier seats' dev trees exists here; everything below ran on fresh staging built from the branch tip. Installed: Clojure CLI 1.12.6.1673, basilisp 0.5.1 on Python 3.12 (uv), shadow-cljs 3.3.6, the JavaBox artifact (three files, sizes equal to the probe record's). Already present: OpenJDK 21.0.12, node v22.23.4.

**DEFECT 1 (fixed) — the hosting gave every body its own program atom.** IMPL-PLAN §4a step 2 says of the hosting gate "this run has never executed". Its first execution here: the mailbox round-trip passed (`CALL1= 42`, `CALL2= {:doubled 42, :from-peer 6}`) but the server, the caller and the reader printed three different seal `:name-hash` values (`-923584863`, `-940362482`, `-957140101`), neither body ever saw the other's tag, and the reader read `{:step 0 …}`. Cause, read in the source: `make-eve-atom` named each atom from a **shared** per-shard counter atom (`cohost.hosting/count`), so each body's first mint took the next number — the opposite of the docstring's "bodies running the same program in the same order mint the same shared atoms". All four hosting variants carried it (`atom_eve_file.clj`, `atom_eve_file.lpy`, `atom_eve_sab.clj`, `atom_eve_sab.cljs`) — so Route 1's gate would have failed its "final values agree" check the same way. Fix: the name is the minting body's own mint ordinal (the nth atom a body mints is `cohost.atom/<shard>-<slot>` on every body; `lookup-or-create` decides who creates); the shared counter atom is gone. Provenance: tree `7165e1f0d`; OpenJDK 21.0.12, Clojure CLI 1.12.6.1673; fresh staging, reproduced, then fixed and re-run once.

**JVM hosting probe — PASS** (commit `6f1279f46`, evidence `multi-bodied/evidence/jvm-hosting-2026-11-09.txt`): serve + call concurrent over one fresh domain, then a reader. `CALL1= 42`; `CALL2= {:doubled 42, :from-peer 6}`; all three bodies read `{:step 2, :trail [:peer :jvm], :by {:jvm 42, :peer 7}}`; three seals equal (`:ptr 15 :name-hash -923584863 :blocks 8 :digest -1936556600`); three SHA-256 digests equal (`[-747481696 906423108 …]`). load1 1.3. This is the question the held "JVM hosting probe" venue job was filed to answer.

**DEFECT 2 (fixed) — the held JVM hosting job's runner cannot pass as filed.** `run-jvm-hosting.sh` wrote `deps.edn` with `json.dumps`; the Clojure CLI rejects it (`Error reading edn. Invalid token: :`) before any body starts. Bank 9 verified the held filing byte-identical to this script, so the held job, when it resubmits, will print that error three times and exit — that RESULT is this defect arriving, not a new failure. Fixed at the tip (the runner now writes EDN).

**F-MB-LPY-ROOTDIGEST — re-derived here, reproduces.** The banked basilisp probe on fresh staging: all three modes print VALUE + SEAL and die at the DIGEST line. Seals byte-identical across the three processes and equal to bank 10's (`:ptr 11 :blocks 16 :name-hash 1488094359`, `:digest -391678737`). Tools: python 3.12, basilisp 0.5.1.

**DEFECT 3 (cohost, patched locally, not yet banked upstream) — `cohost.thread` does not load on basilisp at cohost main `a956f21`.** `(require 'cohost.thread)` on basilisp 0.5.1: `unable to resolve symbol 'list*'` at `thread.cljc:738` (basilisp has no `list*`; the two uses date from the 2026-11-05 unit-7/8 landings). `cohost.atom` requires `cohost.thread`, so the `:lpy` hosting (`atom_eve_file.lpy`, written in bank 7, never loaded) could not load at all. With the two uses rewritten as `(cons 'fn (cons [] body))`, `(require 'cohost.atom)` loads on basilisp. The two-body gate below runs against a cohost checkout carrying that one change.

**In flight as this bank lands:** the two-body gate (JVM caller + basilisp server over one domain; new `probe/lpy_body.lpy`, `probe/run-two-body.sh`); the Route 1 participant build (`route1/build-participant.sh` — the build recipe was not on the branch) ahead of the in-host run; OpenLDK stand-up for Route 2 (SBCL is not in this box's apt index; being installed from upstream).

**Operator intent banked — `RULING-DEFAULT-FLOW.md`.** Given with this lane's charter: through JavaBox the JVM body is the *default* flow through cohost; `#?(:vs …)` reaches the VS host that hosts the JavaBox; `#?(:lpy …)` reaches the basilisp runtime. The file records the words verbatim, what they change (Phase 3's resolver runs on the JVM body; Route 1's host is the VS host; IMPL-PLAN §6's seat-key question is answered — `:jvm`), and three things the words do not settle and the lane will report with measurements: what "the raw vs host" is concretely given JavaBox's 98 Emscripten imports, the thread wall now sitting under the default flow, and the 512 MB ceiling.

## Bank 14 — 2026-11-09 ~19:29 ET — buildout lane: the Phase-0 two-body gate PASSES — JVM + basilisp, one domain, values, seals AND SHA-256 digests equal

**IMPL-PLAN §4a step 2 — PASS, first execution** (evidence `multi-bodied/evidence/two-body-jvm-lpy-2026-11-09.txt`; runner `probe/run-two-body.sh`, basilisp body `probe/lpy_body.lpy`). Two bodies as concurrent OS processes over ONE fresh domain directory, each through its own seat's file-domain hosting: the basilisp body mints the program atom, tags it, and serves the mailbox; the JVM body joins the same atom, tags it, and calls. Then, after both close, a JVM reader and a basilisp reader. All exits 0.

- Mailbox round-trip, **basilisp evaluating the JVM's forms**: `JVM CALL1= 42`, `JVM CALL2= {:doubled 42, :from-peer 6}`, `LPY SERVED= 2`.
- A write from each side visible to the other: all four prints read step 2, trail `[:peer :jvm]`, `:by {:jvm 42, :peer 7}` (the JVM saw the basilisp body's tag before its own write: `VALUE-BEFORE= {:step 1, :trail [:peer] …}`).
- **Seals equal across all four** (`:ptr 15 :name-hash -923584863 :blocks 8 :digest -1936556600`).
- **SHA-256 digests equal across all four, the basilisp ones computed independently on that seat**: `[-747481696 906423108 -1218778365 1332424588 -31752876 -842438964 -529237753 202129355]`.

Tools: OpenJDK 21.0.12, Clojure CLI 1.12.6.1673, python 3.12, basilisp 0.5.1; cohost `a956f21` + the one-line `cohost.thread` change (below); load1 2.3–3.8 during the run (other installs running — a correctness run, no timing claimed).

**CORRECTION to IMPL-PLAN §2.6 / §4a step 5 — the gate's `:lpy` digest leg is NOT blocked by F-MB-LPY-ROOTDIGEST.** That finding is real (re-derived in bank 13) but it lives in the Eve-level probe's call shape, `(dg/root-digest sio (d/-root-header-off v) v)`, which needs an Eve root header on the deref'd value. The hosting's gate digest is `(eve.digest/compute-digest @h)` — SHA-256 over the value's canonical codec bytes — and that runs on `:lpy` today and equals the JVM's. Discriminator: which digest function is called. The plan's "`:lpy` legs prove on seals until the fix lands" is therefore lifted for the hosting gate (here and in Route 2's three-body gate); it stands only for the Eve-level probe instrument.

**The cohost change is banked at its producer:** `johnmn3/cohost.cljc` branch `claude/lucid-noether-hbkqtl` @ `6d88ba2335f0` (one commit on `a956f21`: `(list* 'fn [] body)` → `(cons 'fn (cons [] body))`, two uses in `thread.cljc`); the same diff is carried here as `multi-bodied/patches/cohost-thread-lpy-liststar.patch`. Merging it to cohost main is not this lane's call. Until it is on main, any `:lpy` body must run against a cohost carrying it.

**What Phase 0 still owes after this bank:** step 3 (the 0b coop re-verification, four-runtime rig — not yet attempted here), step 4 (M1 baselines — needs a calm box), and the three-body form with the VS body (waits on the Cohost-in-VS seat, IMPL-PLAN §6). Step 1 (collecting the held venue RESULTs) cannot be done from this box (bank 13).

## Bank 15 — 2026-11-09 ~19:54 ET — buildout lane: Route 1 in-host run — 6 of 7 checks pass, snapshot-join PASS, limits measured; Route 2 native body stood up, one wall found and reduced

**Route 1, the in-host Phase-0 run (IMPL-PLAN §4b step 1) — executed; NOT a full pass.** One Node host (node v22.23.4), the deployed JavaBox artifact unmodified (three files, sizes equal to the probe record's), the JVM body through `route1/body-serve.clj`, the JS participant in a worker on the same memory. Evidence: `multi-bodied/evidence/route1-gate-2026-11-09.txt`.

- The JVM body boots, loads Eve from source, creates the domain and prints `JVM READY` at 121–129 s (four runs).
- `CLJS CALL1= 42`, `CLJS CALL2= {:doubled 42, :from-peer 6}`, `JVM SERVED= 2` — the JVM inside JavaBox evaluated the JS body's forms.
- Both bodies end on `{:step 2, :trail [:jvm :cljs], :by {:jvm 7, :cljs 42}}`; the participant saw the JVM's write before its own (`VALUE-BEFORE= {:step 1, :trail [:jvm] …}`).
- **Seals equal across the two bodies** (`:ptr 21 :name-hash -923584863 :blocks 8 :digest 422229342`).
- 46 force handshakes answered by the host during the run (302 force requests; the host snapshots on its 5 ms tick).
- **FAIL: independent SHA-256 on the JS body.** The JVM body prints its digest (`[-279218447 -815236392 …]`); the JS body prints `:sha256 nil` with cause `eve.codec: no flat form on this codec (value->eve-bytes)`. That is Eve's ClojureScript codec as written (`eve/adapters/codec/js`: "this codec has none, so a caller that asks — eve.digest's root digest — gets no digest and walks"). The gate asks for digests equal across both bodies; on a ClojureScript participant that cannot be met at this Eve pin. Not smoothed: the host's verdict stays FAIL on that one line.

**Snapshot-join — PASS in the host** (`evidence/route1-snapshot-join-2026-11-09.txt`): a second host process with a fresh memory and a fresh JavaBox loaded the first run's snapshot (33 windows filled), the reader body joined (no re-init), and read the identical value, seal and SHA-256 as the first run's JVM body. `HOST VERDICT: PASS`.

**Four defects between "substrate built" and that result, each fixed at its source** (commits `6791b6879` and before): (1) the shared-counter mint, bank 13; (2) the participant's region object had no byte view — Eve's module slab registers a mapped slab through `.-buf` and got `undefined`; `SabRegion` now carries one; (3) `requiring-resolve` does not exist in ClojureScript — the cljs hosting now calls the digest fn directly, and reports a nil digest's cause; (4) Eve's ClojureScript seat maps ONE disk domain at a time per process (its slabs are module state — `process_slab.cljs`: "One mmap domain at a time per CLJS process"); the mailbox's second domain replaced the program domain's slabs under the participant, and its program atom then read the mailbox's blocks (`VALUE-FINAL= {"cljs-1-86511188" {:value 42}}`). On both SAB seats `:disk` atoms now live in the program shard's domain. Also: the host's verdict parser never matched `CALL1`/`CALL2` (digits in the key); and the participant's build recipe was not on the branch (`route1/build-participant.sh` now is). Named limit that follows from (4): a ClojureScript body in this topology is bounded to one shard (255 atoms).

**Route 1 limits, measured in body shape** (`route1/body-limits.clj`, host mode `limits`; `evidence/route1-limits-2026-11-09.txt`; load1 ~1–2):

- Threads: a raw `Thread` started and never ran (`raw-thread-ran= 0 alive= false` after 2 s); `(deref (future 42) 2000 …)` → `:stalled-2000ms`. Eve's own heartbeat thread dies at start (`Exception in thread "eve-heartbeat" java.lang.NullPointerException`, every run) — the body runs without Eve's heartbeat.
- A durable swap costs **~130 ms** (50 swaps 6,558 ms; 200 swaps 26,068 ms): each one is a chain of force handshakes answered on the host's 5 ms tick. The same swap on the file-domain JVM seat was not timed here, so no ratio is claimed; the host's tick is the first thing to look at.
- JVM heap: max 123 MB; 38 MB committed after install.
- Domain size: 4 MB strings under distinct keys — **28 MB carried, the 32 MB step refused**. Shared memory at the end: 442.5 MB of the 512 MB ceiling; snapshot dir 66 MB. The refusal's own exception was masked by cohost's error path (`no host adapter installed`), so its true cause is not yet measured — the number stands, the reason is "don't know".

**Route 2, native body stand-up (IMPL-PLAN §4c step 1) — done on this box; one wall, reduced.** Full log: `evidence/route2-openldk-standup-notes-2026-11-09.md`.

- Installed: SBCL 2.6.10 (upstream binary; apt has 2.2.9), ocicl 2.21.0 (built from source), Temurin JDK 25.0.5+8. OpenLDK `380e542` builds in 3 m 20 s (`make DYNAMIC_SPACE_SIZE=8192`).
- Stock Clojure 1.12.0 runs as an ordinary process: `./openldk -cp <3 jars> clojure.main -e …` → `42 1.12.0`, **2 m 29 s** on an idle box.
- A Java probe mirroring Eve's region code (`FileChannel.map` read-write, byte-buffer VarHandles, CAS, get-and-add, a two-thread counter, CRC32) prints the same on OpenLDK as on HotSpot 25, and the bytes land in the file.
- **Wall: Eve's seat does not load from source on OpenLDK.** `Syntax error (ClassNotFoundException) compiling at (eve/mem.cljc:124:1). eve.mem.ISyncableRegion`. Reduced (`probe/route2/reductions/`): OpenLDK clears every SoftReference at each GC (`SoftProbe.java`: HotSpot `soft=true`, OpenLDK `soft=false`; its own COMPATIBILITY.md says "eager-clearing policy"), and Clojure finds a class defined by an earlier top-level form through a SoftReference cache — three lines reproduce it (`repro2.clj`: `gen-interface`, `System/gc`, `Class/forName` → ClassNotFoundException on OpenLDK, found on JDK 21). Not mmap, not VarHandle, not Eve.
- **Past the wall with the seat unmodified: load it AOT-compiled.** The same sources compiled to classes (3,155 of them) and put first on the classpath: `read.clj` on OpenLDK prints the same three READER lines and the same seal and SHA-256 as HotSpot, exit 0, **8 m 10 s** (HotSpot: 1.8 s). The domain files it wrote are byte-identical to HotSpot's except `.root`, which also differs between two HotSpot runs.
- Not yet measured: whether CAS on a mapped file is atomic across OS processes on OpenLDK (its docs describe a "conservative shared synchronization protocol" for volatile access). The three-body run is the first test of it.

**In flight:** the Route 2 three-body run (`probe/route2/run-route2.sh`, the Route 2 seat's program, adapted here: AOT-compiled seat for the native body, waits lengthened for an 8-minute body, the basilisp body's SHA-256 now compared, value and seal comparisons made order-independent — the script compared maps as text and basilisp prints keys in its own order).

## Bank 16 — 2026-11-09 ~20:12 ET — buildout lane: Route 2 three-body gate PASSES twice; Route 1's size limit has its cause; 1a trigger re-read (unmet)

**Route 2 three-body gate (IMPL-PLAN §4c step 2) — PASS, two runs.** Three bodies as concurrent OS processes over ONE fresh domain directory: the native JVM body (stock Clojure 1.12.0 on OpenLDK `380e542`, Eve's `:clj` seat unmodified, loaded AOT-compiled), the reference JVM body (Temurin 25.0.5 through the Clojure CLI), the basilisp body (0.5.1). Program: the Route 2 seat's `probe/route2/body.clj` + `lpy_main.lpy`; runner: `probe/route2/run-route2-aot.sh`.

- Run 2 (from scratch, unattended; `evidence/route2-three-body-run2-2026-11-09.txt`): exits 0/0/0, wall 267 s. All three bodies read `{:step 3, :trail [:jvm :lpy :ldk], :by {:jvm 42, :ldk 100, :lpy 7}}` — a write from each body, visible to the other two. Seals equal on all three (`:ptr 21 :name-hash -923584863 :blocks 9 :digest 1752347629`). **SHA-256 equal on all three, each computed by its own body** (`[1909131368 -1000117101 369137174 383249401 -385899826 720120223 1223869570 -1799176443]`). Mailbox ring exact: `ldk CALL=42` (served by the reference JVM), `jvm CALL={:from-lpy 42}` (served by basilisp), `lpy CALL= 42` (served by the OpenLDK body).
- Run 1 (`evidence/route2-three-body-run1-2026-11-09.txt`): the same agreement, with one intervention — the basilisp body's first launch died at compile (an odd `let` binding in `lpy_main.lpy`, fixed) and was relaunched into the running domain while the two JVM bodies waited. Run 2 is the clean one.
- This is the first test of cross-process CAS on OpenLDK over a mapped file (bank 15's open item): three concurrent taggers, no lost update, in both runs. Two runs, three writers each — not a contention proof.

**Two runner files, on purpose.** The Route 2 seat's commit `8f50c6fd8` replaced `run-route2.sh` whole (its variant: OpenLDK's warm Clojure image), dropping this lane's edits to that file. This lane's variant now lives beside it as `run-route2-aot.sh`. As it stands at the tip, `run-route2.sh` again writes `deps.edn` as JSON (the Clojure CLI rejects it — bank 13, defect 2) and compares values as text (basilisp prints map keys in its own order) — both will bite that variant when it runs.

**Route 2's topology record (§4c step 3), measured here.** Buys: real OS threads (the Java probe's two-thread counter runs on OpenLDK), a real shared file mapping (bytes land in the file; the domain files are byte-identical to HotSpot's apart from `.root`), process isolation, and full three-way digest agreement with no named block. Costs: start-up — stock Clojure to first eval 2 m 29 s, the Phase-0 reader 8 m 10 s cold against HotSpot's 1.8 s (4–5 min whole three-body run once OpenLDK's code cache is warm); the seat must be loaded AOT-compiled (the SoftReference wall, bank 15); it is not a wasm instance; licensing as surveyed (GPL-3.0 + Classpath), the operator's call.

**Route 1 size limit — cause measured** (`evidence/route1-limits-2026-11-09.txt`, second run): the 32 MB step dies with `java.lang.OutOfMemoryError: Unable to allocate 134676544 bytes`. Growing a window is allocate-new + copy, the old allocation is never returned to the shared memory, and at 442.5 MB of 512 MB there is no room for the next 128 MB window. So this shape carries **28 MB of large values** as built; the ceiling is the re-window policy meeting the 512 MB maximum, not the JVM heap (2 MB free of 123 MB at that point, but the refusal is the native allocation). Durable swap cost confirmed at ~126 ms on the second run.

**Phase 1a trigger — re-read at eve-letgo `37303d659` (19:46 ET): unmet.** Its STATUS 13 banks the mechanisms as proven (R2 cross-process count exactly 2000, J1 journal); `hosts.edn` `:lg` still has no `types/letgo` or `journal-file/letgo` root (step B not landed) and no READY flag is set. Consumption has not started.

## Bank 17 — 2026-11-09 ~20:13 ET — buildout lane: reconciliation for the Route 1 seat's "HAMT leaf decode" finding; declaration filed

**For the Route 1 seat's bank 13 (20:20 ET) — the same shape passes on this seat; look at the tree difference before the decoder.** That bank reads a JVM-written registry map from the ClojureScript participant and gets one good entry and one `[nil nil]`, then a RangeError in the live gate, and places the fault in the CLJS HAMT leaf decode. Its registry still shows `"cohost.hosting/count"`, so it ran a tree from before commit `6f1279f46`. On this box, at the branch tip, the ClojureScript participant reads JVM-written maps correctly through the SAB hosting in every run since the fixes (`CLJS VALUE-BEFORE= {:step 1, :trail [:jvm], :by {:jvm 7}}`, final value equal to the JVM's, seals equal — bank 15). Two of the defects fixed here produce exactly that bank's symptoms and neither is in the decoder: (a) Eve's ClojureScript seat maps one disk domain at a time per process — a second domain open (registry, mailbox) replaces the first's slabs, after which reads of the first domain's maps land in the other domain's blocks (here: the program atom read the mailbox's map); (b) the participant's region had no `.buf` view for the slab registration. Discriminator to run first: the tip's participant (`route1/build-participant.sh`) against the same snapshot. Not adjudicated from here — this seat has not run that seat's probe.

**Declaration:** `docs/clojure-runtime/multi-bodied/BUILDOUT-REPORT.md`.

## Bank 18 — 2026-11-09 ~20:31 ET — buildout lane: ruling corrected (both routes are JavaBox in wasm; OpenLDK was never asked for); JavaBox multi-host probed — two hosts, one common memory, works unmodified

**Correction, the operator's (RULING-V.md, appended verbatim):** Route 2 is several JavaBox hosts sharing common memory, in wasm. OpenLDK is not a route; banks 15–16's OpenLDK work measured something nobody asked for and is not a deliverable. Threads come from cohost and Eve, not from the JVM. BUILDOUT-REPORT.md's Route 2 rows describe the wrong thing and are superseded by this bank.

**What stood in the way, and the way through.** A second JVM cannot live in the first one's memory (measured, the SAB region probe), and Java's Unsafe addresses only its own instance's memory — so each JavaBox host needs its own wasm memory, and the common memory must be reached some other way. The unmodified artifact has one: its file calls go out to the host. A host-registered device (Emscripten `FS.registerDevice`, present in the shipped glue) turns a Java file read or write into a host call on a buffer outside the JVM.

**Probe 1 — `multi-bodied/route2-javabox/probe-device.mjs` — PASS.** One unmodified JavaBox; a separate 1 MB SharedArrayBuffer behind `/dev/everegion`. Java read the host's word (`5eedf00d`), the host read Java's (`badcafe`); 20,000 positional reads at 77.8 µs each, 20,000 writes at 81.5 µs; a 64 KB block each way byte-exact (write 364 µs, read 110 µs). node v22.23.4, load1 < 2.

**Probe 2 — `probe-two-hosts.mjs` — PASS.** Two worker threads, each its own unmodified JavaBox instance and its own wasm memory, one common SharedArrayBuffer, a device carrying load / store / CAS / add / wait / notify:

- 5,000 atomic adds from each JVM, concurrently: the word reads **10000, exact**.
- 2,000 CAS increments from each JVM: **4000, exact**, with 1,503 and 1,510 retries — the two JVMs really ran at the same time and really collided.
- **One JVM woke the other:** JVM 0 blocked in a real wait for 1,033 ms and returned "woken" when JVM 1 stored and notified (`woke=1`). No polling on either side.
- Cost: ~210 µs per atomic operation (a request write plus a reply read), ~725 µs per CAS-increment loop under contention.

**What this settles and what it does not.** Settled at probe scale: several JavaBox hosts can share one common memory in wasm with nothing forked; the hosts are the threads (two JVMs in parallel); and a JVM can block and be woken by another — which the single-host route could not do at all (its waits are spins). Not yet built: an Eve region adapter over the device, a real domain opened by two JavaBox bodies, and the Phase-0 gate between them (both bodies are JVMs, so both can compute the SHA-256 — the check the single-host run could not pass). Named now: the common memory is a SharedArrayBuffer, so the hosts are threads of one process, not separate OS processes; and an operation costs ~80–210 µs here against ~3 µs for the single-host route's in-memory access.

## Bank 19 — 2026-11-09 ~21:34 ET — buildout lane: Route 2 as ruled (several JavaBox hosts, common memory) is BUILT — gate 8/8, snapshot-join, contention exact, limits measured

**What was built.** `eve/adapters/region/javabox-dev` (Eve's region contract for a JavaBox JVM, over two host devices), `multi-bodied/route2-javabox/region-table.mjs` (the common memory's directory, the devices, force-to-snapshot), `host.mjs` (the multi-host program: each host a worker thread with its own unmodified JavaBox and its own wasm memory; the main thread owns no JVM), `body.clj`. The Eve seat is `:clj`, unmodified; the SAB hosting (`cohost.atom-eve-sab`) runs over the new adapter unchanged apart from the create-or-join rule below.

**Gate — PASS 8 of 8** (`evidence/route2-javabox-gate-2026-11-09.txt`; three passing runs, the last on the fixed build with both hosts started together, 136 s wall): two JavaBox JVMs open ONE Eve domain in the common memory within 0.1 s of each other (opens 4.8 s and 4.2 s); `b CALL1= 42`, `b CALL2= {:doubled 42, :from-peer 6}`, `a SERVED= 2`; both end on `{:step 2, :trail [...], :by {:a 7, :b 42}}`; seals equal; **SHA-256 equal, each computed by its own JVM** — the check the single-host route's ClojureScript body cannot make. A mailbox round-trip between the two JVMs: 219–233 ms.

**Snapshot-join — PASS** (`route2-javabox-snapshot-join-2026-11-09.txt`): a new process, fresh common memory loaded from the gate's snapshot (34 windows), one JavaBox reader: value, seal and SHA-256 equal to the gate's.

**Contention — PASS, exact** (`route2-javabox-contention-2026-11-09.txt`; two runs): both JVMs increment one counter at the same time, 300 durable swaps each: **600 of 600** on both bodies, digests equal. ~104–140 ms per swap under contention. The single-host route cannot run this test at all — it has one JVM.

**Limits** (`route2-javabox-limits-2026-11-09.txt`): a durable swap **~107–112 ms** uncontended (about 25 forces a swap; each force that has something to write is a file write and fsync); large values: **160 MB carried — everything the test offered, no refusal** (the single-host route stopped at 28 MB); JVM heap 81 of 123 MB at that point, because the domain is outside the JVM. Ceilings as built: the common memory is 8 GiB (the largest SharedArrayBuffer this Node allowed; 16 GiB was refused); windows reserve by name (overflow slab 2 GiB, data slabs 256 MiB, others 16 MiB), so about two domains fit; the hosts are threads of one process.

**Adversarial review (14 agents) — eleven findings, seven confirmed, fixed before this bank:** a force could read a window's length and clear its dirty word around a concurrent grow (now one step under the directory lock); a force that failed or died part-way left dirty words cleared and files newer than the manifest (now: new generation files, then ONE manifest rename as the commit, directory fsynced, dirty words put back on failure, a failed force reported to the JVM instead of unwinding it); two bodies opening one new domain at the same moment would both have initialised it (now decided once in the common memory by a claim word, creator publishes ready, joiners block on it and are woken — exercised: `waits 5, notifies 1` in the contention run); a run over a non-empty snapshot dir silently joined the old domain (now refused). Refuted and left: unaligned RMW (no caller), the 63-byte name limit (loud), cross-window point-in-time (Eve orders its own forces).

**Two things not explained.** (1) An unmodified JavaBox instance sometimes never finishes its own start-up — no output and no region call for minutes; seen in two runs of about ten, once with two instances booting together and once with one. The host now replaces a host that has not come up in 60 s (it has not touched the common memory). Cause: don't know. (2) One earlier run stalled after the body had opened its devices and before it opened the domain; it has not recurred in eight runs since, and the per-host operation trace now in the host would show where.

**Also measured, for the next unit — the cohost harness inside each JavaBox.** Today each body runs stock Clojure + Eve's seat + cohost's atom layer called directly; it does not boot cohost. On a stock JVM at cohost `a956f21`, `(cohost.boot/boot! {:eve-atoms true})` boots in 6.3–8.2 s and then: `(clojure.lang.Atom. x)` IS an Eve-backed layer atom, but `(atom x)` is the JVM's own `clojure.lang.Atom` and the booted `swap!` throws ClassCastException on a layer atom (it is the host's `swap!`). So on the JVM seat the atom seam is half-engaged at this pin; the thread seam (`:realm-submit`, a future handed to another realm as a form) exists only on the ClojureScript seat. Wiring both for a JavaBox body is cohost work and has not started.

## Bank 20 — 2026-11-09 ~22:01 ET — buildout lane: pre-compile step (112.7 s → 23.2 s to an open domain); cohost's reference JVM target runs inside a JavaBox host (battery 220/221); what was tried for more speed

**Operator intent banked** (RULING-DEFAULT-FLOW.md, appended verbatim): the JavaBox example uses cohost's reference JVM target; every runtime wears cohost, the same version and code everywhere, isomorphic across threads, processes and nodes; runtimes that share a thread should share one cohost program; and start-up needs a pre-compile / pre-cache step.

**Pre-compile step — `multi-bodied/route2-javabox/precompile.sh`.** Builds the body jar on the build machine with every namespace the body loads compiled to classes (10 s for 5,838 classes). One JavaBox host, launch to an open Eve domain (`evidence/route2-javabox-startup-precompile-2026-11-09.txt`, load1 < 2):

| | from source | pre-compiled | + body compiled, skip-macros |
|---|---|---|---|
| JavaBox itself up | 4.5 s | 4.2 s | 4.3 s |
| launcher compiled, Clojure + all libraries loaded | 103.6 s | 15.9 s | 14.3 s |
| Eve domain opened | 4.6 s | 4.9 s | 4.6 s |
| **ready** | **112.7 s** | **25.0 s** | **23.2 s** |

The JVM in JavaBox is an interpreter; compiling Clojure source inside it was 88 of the 112 seconds.

**cohost inside the JavaBox — runs** (`evidence/route2-javabox-cohost-in-javabox-2026-11-09.txt`). cohost's `:clj` adapter, unmodified, boots stock `clojure/core.clj` on the Clojure the JavaBox JVM runs — Clojure on cohost on Clojure on JavaBox on wasm — in **22.8 s**; a program evaluates through it (`(reduce + (map inc (range 1000)))` → 500500; `fib`; an atom); cohost's own battery: **220 of 221 in 41.8 s**. The one failure (`reduce over an eduction`: `clojure.core.Eduction cannot be cast to clojure.lang.IReduce`) is not JavaBox's: the same jar on a stock JVM fails the same case, and cohost from source on a stock JVM passes 221 of 221 — so it comes from cohost being AOT-compiled. Cause not found yet. Same battery on a stock JVM from the same jar: 2.8 s including the boot, so the JavaBox interpreter is roughly 20x slower here.

**Tried for more speed, with results:**

- *cohost's cached boot on the JVM seat — fast and WRONG, not used.* cohost records a boot and replays it (how its basilisp and jank seats start fast); the JVM seat has no such path, so one was assembled from cohost's own tools (`dev/perf/snapshot_record.cljc`, the emitter with its `cljw` dialect, then the pre-compile step). Start from it: 0.37 s on a stock JVM (6.3–8.2 s booting), **4.7 s in JavaBox (22.8 s booting)**. But the battery then scores **153 of 221** on both — `defn` itself fails (`Unable to resolve symbol: x`). The emitter's Clojure dialects are other hosts'; a correct JVM row is cohost work. The number shows what the lever is worth; the result is not a pass.
- *Starting from a memory snapshot — not possible on the unmodified artifact* (research, `JAVABOX-STARTUP-RESEARCH.md`, read from the JavaBox source and glue, not executed): the JVM runs on a pool of 16 worker threads whose call stacks live in the engine, not in memory, and the build has no mechanism to move them there.
- *Not yet tried, from the same research:* passing JVM flags through a patched copy of the glue (Clojure and the body jar on the boot class path — loaded by the JVM's native zip code and not verified; class-data sharing); keeping Clojure loaded across units in one JVM; a pool of pre-booted hosts.

**Against the one-cohost intent, as built today:** each host loads its own copy of cohost from its own jar into its own JVM; nothing is shared between runtimes on one thread, and the atom seam on cohost's JVM seat is half-engaged (bank 19). Points 2 and 3 of the intent are not started.

## Bank 21 — 2026-11-10 ~09:15 ET — buildout lane: TeaVM Stage 1 — full clojure.core runs as compiled Wasm GC; 15–300× faster than JavaBox; reproducible pre-compile pipeline

**Branch move.** This lane now works on `lane-m/cohost-on-eve-0931` (the operator: the multi-bodied line sits on Eve 0.9.3.1 there). That branch is a tree-level port of `lane-m/multi-bodied-cohost` @ `09d8f878`; the old branch's two later commits (the TeaVM plan and its reports) are carried here as files.

**Stage 1 of TEAVM-PLAN.md — done for plain Clojure; write-up `TEAVM-STAGE1.md`.** Stock Clojure 1.12.0 jars, AOT with direct linking, built by TeaVM 0.14.1 with seven shadowed fixes and a plugin, run as Wasm GC under node v22.23.4:

- Full `clojure.core` plus the 17 namespaces it loads initialise in ~230 ms after a ~350 ms module load; 13.0 MB of wasm (3.8 MB after `wasm-opt -O2`).
- Benchmark (`multi-bodied/teavm/bench/src/bench.clj`, best of 3, load1 < 2; evidence `multi-bodied/evidence/teavm-stage1-bench-2026-11-10.txt`): TeaVM is **15–300× faster than JavaBox** and **1.3–5.6× slower than a warm stock JVM** across eight workloads (reduce over 1e6: JVM 30.8 ms, TeaVM 176.6 ms, JavaBox 5,364.5 ms).
- `multi-bodied/teavm/build.sh` reproduces the build from nothing — fetch, compile the fixes, AOT, record the loaded namespaces on a stock JVM, generate the class-name table and resources, TeaVM: **34 s wall** on a fresh work dir; the output runs with the same results (evidence `teavm-stage1-fresh-build-2026-11-10.txt`).

**TeaVM defects found and fixed in the fork** (each a one-line change in TeaVM's own source, shadowed on the class path; table in TEAVM-STAGE1.md): four NullPointerExceptions on classes known only by name (reflection listener, `getEnumConstants`, vtable builder, annotation metadata — the last a `return null` meant as `continue`); invalid wasm after an infinite loop in a non-void method (Clojure's `tap>` loop); console `flush` clearing its action before running it. TeaVM's precise analysis ran out of 11–12 GB on `clojure.core`; its fast class-hierarchy analysis takes 7 s and is what the pipeline uses.

**Design decision taken in the fork, named:** TeaVM's async primitives are made synchronous. With them, any caller of a possibly-blocking method went through a coroutine transform — 11,500 of 92,000 functions, 18.2 → 13.0 MB, and one invalid function. A TeaVM body is one thread, so a contended monitor, `wait` or blocking-queue take can never be satisfied inside it; those throw "would block forever", `sleep` is a timed wait. Threads across bodies are cohost's and Eve's.

**Stage 2 experiments (TEAVM-E1-E2.md):** late-linking a run-time class into the running program works (dispatch, class `instanceof`; interface `instanceof` with a borrowed tag, enough for plain `fn` classes; ~2–5 KB of shared type material per module). TeaVM's in-wasm compiler as shipped is whole-program only — 0.67 s median per class regardless of size — so run-time `defineClass` needs a fork mode that compiles one class against a frozen base.

**Open, named:** Clojure's `println` output is garbled on TeaVM (the `*out*` → `OutputStreamWriter` → console-encoder path; `System.out.println` is clean) — not yet root-caused. Next units: Eve's JVM seat and the Route 2 body on TeaVM against Eve 0.9.3.1 (gate: the Route 2 Phase-0 exchange with TeaVM bodies); then the one-class compile mode.

## Bank 22 — 2026-11-10 ~09:55 ET — buildout lane: TeaVM vs jolt (native, cohost-on-jolt, jolt-in-wasm) and champaca — TeaVM chosen for the `:clj` leg

Same benchmark (`multi-bodied/teavm/bench/src/bench.clj`, byte-identical copies) on every runtime; ms, best of 3 inside the program; all eight values correct everywhere. Evidence: `multi-bodied/evidence/jolt-comparison-2026-11-10.txt`. The jolt and champaca rows ran while other jobs shared the box (load 1–2.5), so they are provisional; the JVM / TeaVM / JavaBox columns are bank 21's quiet-box runs.

| workload | stock JVM (warm) | TeaVM Wasm GC + wasm-opt | native jolt 0.8.25 | cohost on jolt | jolt in wasm (Chez bytecode interpreter, Node 24) | champaca (JVM AOT bytecode in native jolt) | JavaBox |
|---|---|---|---|---|---|---|---|
| reduce+map+range 1e6 | 30.8 | 192.7 | 26.8 | 20.3 | 963.3 | 1160.0 | 5364.5 |
| vector conj 1e6 | 49.1 | 131.5 | 99.2 | 304.7 | 1664.9 | 320.1 | 3187.1 |
| hash-map assoc 1e5 | 67.3 | 246.2 | 141.1 | 303.7 | 1605.3 | 861.9 | 5264.0 |
| fib 25 | 7.6 | 16.4 | 0.9 | 6.1 | 16.6 | 236.1 | 1413.0 |
| str+interpose 1e5 | 11.6 | 65.5 | 46.9 | 56.8 | 544.5 | 1611.1 | 1304.7 |
| sort 1e5 | 20.1 | 69.6 | 28.3 | 75.1 | 771.4 | 678.5 | 4817.1 |
| lazy filter 1e6 | 15.9 | 27.2 | 23.5 | 177.8 | 616.6 | 227.2 | 1416.0 |
| atom swap! 1e5 | 1.4 | 1.8 | 3.0 | 5.2 | 55.2 | 24.9 | 620.1 |

- **jolt in wasm is an interpreter.** jolt compiles to Chez portable bytecode (`tpb32l`), run by Chez's bytecode interpreter compiled to wasm32 with Emscripten pthreads (EXP-014 path). It is 5–13x slower than TeaVM on the collection workloads, level on fib. One upstream jolt defect found and patched to get there: `format` with a numeric directive (`%.1f`) overflows the 32-bit target's fixnums (`host/chez/natives-format.ss`; patch `/home/user/w/jolt-wasm/patches/jolt-format-narrow-fixnum.patch`; also present at jolt 0.8.25).
- **champaca boots stock Clojure 1.12** from AOT bytecode on native jolt (2 min 17 s wall, mostly start-up) and is 6.5–139x slower than the warm JVM. **champaca inside jolt-in-wasm: not reached.** Run-time compile works in the wasm build and the JDK image is readable through a NODEFS mount, but the wasm Chez has no libc FFI (~120 `deflibc` functions champaca's file I/O uses), and champaca needs jolt ≥ 0.8.24 (the wasm lineage pins 0.8.21). Compiling champaca for `tpb32l` was not attempted (the step was refused by the session's permission classifier).
- **cohost on jolt** boots stock core.clj in ~3.0–3.4 s (791 forms: 466 stock, 200 from host, 63 natives, 62 skipped, 0 errors).
- **Decision (operator, 2026-11-10: "Looks like TeaVM is the winner")**: TeaVM is the route for the `:clj` leg. The operator then asked for a research team to scope owning TeaVM as a HotSpot-class optimizing compiler for that leg; that scope lands as `TEAVM-COMPILER-PLAN.md` with its research under `teavm-compiler/`.

## Bank 23 — 2026-11-10 ~12:45 ET — buildout lane: the TeaVM optimizing-compiler scope — research, critiques, plan

Operator's ask (verbatim): "Long term, we're going to own this and turn it into an optimizing compiler on par with hot spot. I want that scoped out. We're not going to go half ass here. I want modern auto type optimizations turbo fan style and all the new JVM goodies in our version. And we want it to be built to take advantage of our cohost architecture, with eve data backend and clojure core.clj frontend. … This teavm setup will be the core of our :clj leg in our multi-body cohost setup."

- **Plan:** `TEAVM-COMPILER-PLAN.md`. A hard fork of TeaVM; tiers T0 (interpreter for run-time classes, also the deopt target), 3a (one-class compile against a frozen base), T1 (training-profile AOT boot image, Leyden-style), T2 (background speculative optimizer, late-linked modules); stages C0–C11, each with command-and-condition gates; a scoreboard published at each stage end (today 2.947× HotSpot geomean on the 8 bench rows, 4.56× on 32 hot-path rows).
- **Research (8 reports) and critiques (3):** `teavm-compiler/` (index `teavm-compiler/README.md`; raw measurements `research/07-measure-raw.txt`). The revision applied all 36 required changes from the critics (Appendix A).
- **Measured findings that moved the plan:** dispatch is at most 11% of any workload; GC is 42–72% in three rows, partly a lazy-seq leak (TeaVM drops Clojure's locals-clearing stores); V8 already inlines 99% of observed `call_ref` sites; Node 24 (V8 13.6, `/opt/node24`) has JSPI on by default but wasm deopt and `call_indirect` inlining off, so the design relies on engine deopt nowhere.
- **Memory law, reported not bolted on:** the plan's shared "epoch words" (a bare word in Eve memory that writers bump to signal registry changes) is state outside an atom. The lead marked it open and raised it as operator decision D4 (recommendation: a version field inside the registry atom's value, read under a pin). The EVJ1 durability journal the plan engages is the one IMPL-PLAN §5 excludes from the law.
- **Operator decisions:** D1 Eve key/value side block (rec.: write-once side block); D2 GraalVM Web Image licence, asked only if test M17 beats TeaVM; D3 `future`/`agent`/`pmap` concurrent on the submitting worker, parallel only over Eve data (rec.: accept); D4 above.
- **Sizes:** every stage's effort is "unknown until" its named sizing prototype; nothing is estimated without a basis.

## Bank 24 — 2026-11-10 ~12:28 ET — muse coordinator: TeaVM compiler campaign opened; Wave 1 (C0) fanned out to seven sub-lanes

- Campaign coordination taken up by the muse coordinator seat under the operator's handoff prompt (TEAVM-COMPILER-HANDOFF.md). Base: this branch @ ffd5baf1 (API-verified). Read-first pass complete for dispatch (plan §6, the C0 section, §10–§12, TEAVM-STAGE1, the teavm-compiler index, IMPL-PLAN §5, RULING-V, RULING-DEFAULT-FLOW, banks 21–23, the REBASE-REPORT addendum); coordinator state lives in .work/status.md on this branch.
- Wave 1 = C0 in seven parallel sub-lanes — instrument, installs, leak, classlib, defects, conformance, measure — on lane-m/teavm-c0-* branches, each with its own tree, gates per the plan's C0 table. Judging order: G0.1 (instrument) passes on the merged tree before any other lane's gate is judged; until then numbers are provisional. Scoreboard at open: bench2 geomean 2.947× (worst 6.26×), hp geomean 4.56× (worst 20.2×).
- Infrastructure, banked so it is not re-derived: git-over-HTTPS is dead on this box (platform-wiped credential) — all banking goes through the GitHub API with read-back verification. Lane trees are built from the API tarball of the tip after `git worktree add` against the local clone (6.6 GB .git) stalled past 35 minutes on this contended box; the stall, not the read, accounts for the quiet first hour.

## Bank 25 — 2026-11-10 ~13:55 ET — muse coordinator: C0-installs CLOSED; banking route corrected; session churn absorbed

- **C0-installs is DONE** — the first C0 sub-lane to close. Deliverables banked on lane-m/teavm-c0-installs (tip da74218f, read-back verified by lane and coordinator): the toolchain manifest, `multi-bodied/teavm/campaign-env.sh`, and clean-shell (`env -i`) receipts for every tool, re-run firsthand by the closing successor: bb 1.13.226 wins in every variant (the stale ~/.local/bin bb 1.3.190 never resolves), Node v24.22.1 default / v26.13.0 via TEAVM_NODE=26, wasmtime 50.0.1 side-by-side with the fleet 45.0.1 untouched and selectable, Clojure CLI 1.12.6.1673, Maven 3.9.16, Temurin JDK 21.0.13; both `--v8-options` captures banked as M18's inputs. No G0.x gate belongs to this lane; no blockers.
- **Banking route corrected (a lane-found defect in the coordinator's own tooling):** bank.py's full-tree banks fail on this repo (measured 6× HTTP 502 at POST /git/trees) and its whole-tree diff computed deletions of tracked *.wasm fixtures under vs/ — it is retired for this campaign. Lanes bank with bank_files.py (small-diff, base_tree mechanics) or bank_one.py; the correction has been sent to all six running lanes, and coordinator merges will use the same mechanics. No fixture stripping is intended anywhere; the installs branch holds base + exactly its lane's files.
- **Platform session churn, banked so it is not re-derived:** twelve lane sessions were lost between 12:40 and 13:50 ET (sqlx connection-pool timeouts; one runtime daemon restart). Every seat was re-staffed within minutes; successors inherit the dead lane's tree + report file, so the losses are in-flight minutes, not work — installs itself closed under its second successor on the original lane's banked work. All seven C0 seats are staffed. Remaining gates: G0.1 (instrument, critical) through G0.10 per the plan's C0 table; judging order unchanged.

## Bank 26 — 2026-11-10 ~14:17 ET — muse coordinator: operator load discipline in force for all C0 lanes

- Hatch load1 hit 19.6 with four campaign legs running at once (defects' TeaVM build, instrument's maven run, conformance's JVM chunk run, a node wasm run) on 1.5 shared CPUs. The operator's discipline, banked in .work/status.md and sent to all six running lanes: legs already running finish — nothing killed mid-flight; no new heavy local run (build, suite, bench, maven) starts while load1 > 8, /proc/loadavg checked first; at most TWO heavy local legs across the campaign at any time and ONE per lane, coordinated via the claim file ~/workspace/teavm-coord/heavy-legs.txt (START/END lines); heavy legs that can run on J go through the job agent's inbox (one-door rule; J's channel proven flowing today). Successors inherit the discipline from .work/status.md.

## Bank 27 — 2026-11-10 ~15:04 ET — muse coordinator: M1 landed (fork base = TeaVM 0.14.1); measure successor staffed for the G0.10 remainder

- **M1 is DONE** (c0-measure, banked on lane-m/teavm-c0-measure @ 1538ec72, coordinator-verified tip): the fork base stays **TeaVM 0.14.1**. Measured at the pin: 0.16.0 is the latest release but teavm-cli was dropped after 0.14.1, and the campaign's fix shadows do not port (219 javac errors — `org.teavm.backend.wasm.model.expression.*` is gone in 0.16.0; a rewrite-level port of two shadows). Stock 0.16.0 builds and runs all 8 bench rows value-correct (correctness only, load-labelled, no ratio banked). The 07 §6 precise-analysis blowup signature reproduces at 0.16.0 (propagation structures explode while the dependency graph flattens); the run was box-killed at ~8 min under sibling memory pressure — growth signature measured, clean time-to-OOM still owed on a quiet box. The E2 vtable defect is confirmed present at 0.14.1 (@Export-only shape traps on callF/callG/castA at -O1 and -O2) and stays on C1's list. HEAD (0.17.0-SNAPSHOT) build is blocked on curl-seeding the Gradle distribution (JVM TLS interception) — named blocker; C1 is not blocked on it.
- **G0.10 is NOT complete.** M7's source finding is banked (every mailbox request in this tree is {:form} → read-string+eval — the AOT share of served traffic is 0% by construction; the compile-vs-execute timing split remains to measure, probe ready); M16 is prepped; M3, M5, M8, M15, M17, M19, M20, M21 are not started — the session was load-window-bound under the discipline. A successor is staffed with the banked queue. Campaign reporting also moved this hour: this seat now reports as teavm-coord in seats/teavm-coord.md on lane-m/coord-mailbox (fleet coordinator's channel), heartbeats every 15 minutes.

## Bank 28 — 2026-11-10 ~15:36 ET — muse coordinator: G0.2 returned RED with the mechanism named; leak fix unit staffed (placement pass)

- **c0-leak closed its session with a partial declaration** (banked on lane-m/teavm-c0-leak @ c07184d8, coordinator-verified; 11 files, no fixture damage — the lane also corrected its own earlier bank.py mirage in the record). The leak was re-derived and confirmed at pin d510e96d. The O1 fix works through the compiler: with the two banked shadows (GlobalValueNumbering, UnusedVariableElimination), clearing stores are kept through GVN → UVE → decompilation → WAT and all 8 bench rows are value-equal.
- **G0.2 is NOT PASSED:** the fixed build still aborts under --max-old-space-size=64 (exit 134). Measured root cause: the kept stores land on fresh SSA-version locals, never on $coll — the cleared and clearing versions interfere in SSA, so the collection stays reachable. M2 is banked as a negative result with provenance (tree, tool versions, fresh-staging repro).
- **Fix unit staffed** (third holder): reproduce the abort on the banked shadows first, then design (banked before building) and implement the clearing-store placement pass so kept stores write the version decompilation maps to $coll; if measurement puts the interference in decompilation's variable assignment instead, a decompiler-side shadow is in scope with the evidence stated first. Gate unchanged. All other C0 lanes continue; G0.1 still judges first.

## Bank 29 — 2026-11-10 ~15:46 ET — muse coordinator: C0-classlib verdicts banked (G0.5 partial, G0.6 open, G0.7 partial with premise corrected); fix unit staffed

- **c0-classlib closed with full verdicts** (banked on lane-m/teavm-c0-classlib @ f8e61b24, coordinator-verified; shadows TLong, TConcurrentHashMap, TArrays, WasmGCClassGenerator, BaseClassesTransformation, WasmGCCustomGenerators, Intrinsified + bench2.clj; deletes=0). **G0.5 is PARTIAL:** O17a (Long cache) and O17b (CHM hash spreading/streamlining + the WeakRef trio) landed, and the CHM getEntry + JS WeakRef terms pass on re-derived profiles; the Long.valueOf frame term and the Arrays.sort boxed-compare term are not met. **G0.6 is NOT PASSED** — a scoped implementation design is banked (inline supertype test in the Wasm GC backend shadow; getClass lowered to class-id compare), the implementation is owed. **G0.7 is PARTIAL with its premise corrected:** at this jar lineage Array::clone already lowers to array.copy — the research's clone share does not reproduce as framed, banked as a correction with the lineage evidence (incl. the report's 0.14.0-tag vs 0.14.1-jars source-lineage finding).
- **Fix unit staffed** (fourth holder): the three named remainders — G0.5 Long-frame term, G0.5 sort term, G0.6 implementation — each reproduce-first with before/after profiles as receipts; the passing CHM+WeakRef terms are regression-checked in its final profiles. All numbers remain provisional until G0.1 passes on the merged tree.

## Bank 30 — 2026-11-10 ~16:17 ET — muse coordinator: measure holder 2's banks harvested (M8/M18 bench verdict, M16, M17 prep); holder 3 staffed

- **M8 + M18 (bench half) are banked with a verdict** (lane-m/teavm-c0-measure @ f3f9bb28): at this bench's current noise floor no engine-config effect is measurable — within-config rep variance of 2–5× (GC and tier-up timing) exceeds every between-config delta, and the table contradicts itself across loads. This is precisely the floor G0.1 exists to fix; the bench-delta question is deferred to a re-run under the instrument harness at the C0 checkpoint. Established for the §11.2 engine-floor decision: Node 26 flips both features on by default (banked flag facts), and M16 shows Node 26 defaults do not worsen the topology. The lane's recommendation input — adopt Node 26 as the floor on those two legs — is recorded here; the decision itself is taken at the C0 checkpoint per §11.2, not pre-decided. M18's hp half is owed on the instrument lane's out-hp image (killed by the 15:34 ET platform restart).
- **M16's substance is banked:** Node 26 defaults do not worsen the topology; contention is core-sharing bound; the swap penalty is a codegen-form problem, not an engine-default problem. **M17 is prepped, not run:** GraalVM 25.0.4+7.1 downloaded via curl, native-image + svm-wasm verified present; the spike's 5-step change list is banked; its build waits for load1 ≤ 8 AND free RAM ≥ ~4 GB. Holder 2 died at 16:14 ET (platform transport); holder 3 is staffed with the remaining queue (M7 timing split, M16 close-out, M3, M5, M21/M20/M19/M15, M17 build, M18-hp).

## Bank 31 — 2026-11-10 ~17:28 ET — muse coordinator: classlib fix unit ALL ITEMS PASS; shadows merged (first C0 merge); G0.5 + G0.6 pass as lane verdicts

- **c0-classlib holder 4 declared all three fix items PASS** (banked on lane-m/teavm-c0-classlib @ 11c35c05) and the coordinator has **merged the lane's 14 files onto this branch @ 4b49aa64** (all additions, read-back verified — the first C0 merge). Verdicts, each with the predecessor's claim re-derived before fixing: **G0.5 Long term PASS** — the surviving Long.valueOf cost was not the cache's coverage but TeaVM's ADVANCED inliner (`DefaultInliningStrategy(100, 7, 300, onceUsedOnly=true)` refuses any multiply-used method with complexity > 1; code-verified at the jar lineage); fixed at both producers — TLong eager `<clinit>` cache (call-free in-cache path) + a shadowed DefaultInliningStrategy with a named exception for Long/Integer.valueOf; fib Long::valueOf self 0.00%. **G0.5 sort term PASS** — call-tree analysis pinned the boxed compare to Clojure's comparator route (`clojure.core$compare` → AFunction.compare → Numbers.compare, 20.62% inclusive under Arrays::sort), not the array internals; fixed by `TArrays.trySortBoxedLongs` (only for the verified comparator + all-Long shape: unbox once, stable paired mergesort on (key, original index), permute once; any doubt takes the generic path); Numbers::compare absent from the sort profile, values correct. **G0.6 PASS** — the banked design implemented (getSupertypeRanges; branchless inline tag-range test emitted at the single instanceof/cast funnel in WasmGCGenerationVisitor) plus its second half after build C exposed the earlier classObject "absence" as V8-attribution luck (classObject fast path: canonical Class = one struct get, cold materializer fallback, inlined at ClassInfoIntrinsic + the visitor's classLiteral; the monitor-only third site left as a call, named); lazy-filter shows both frames absent, call-restfn classObject at 1 sample (0.01%, startup NsTable::forName only). The inherited CHM+WeakRef term still passes on all four builds; all 10 workloads value-correct on the final build.
- **Status of the verdicts:** G0.5 (all terms) and G0.6 stand as lane verdicts with profile receipts, PROVISIONAL per the campaign rule until G0.1 passes and the coordinator re-runs the profile gates on the merged tree at the C0 checkpoint. G0.7 is carried to the checkpoint as a premise-corrected partial (clone already lowers to array.copy at this lineage; the residual is real copy work). Two §10 flags from the lane are recorded for C1's briefs: the inlining-strategy boxing exception is a compiler-policy delta, and the O17b strong-WeakRef semantics delta stands — both to be folded deliberately in the fork, not discovered there.

## Bank 32 — 2026-11-10 ~18:12 ET — muse coordinator: instrument closed, harness merged; G0.1 OPEN on a venue blocker — J sessions requested through the fleet coordinator

- **c0-instrument is closed** (successor 2's declaration; branch @ a7d85539, coordinator-verified; ten verified banks this session). The harness is complete: predecessor's single-row contract, the `scoreboard` subcommand (G0.8 mechanics — §6.0 row shape, geomean + worst row, app rows listed pending with no fabricated numbers), and a batch mode added on measurement (the single-row process model costs ~45 s wall per TeaVM proc — real 43.6 s vs user 7.1 s). Both TeaVM images were built from its tree (bench2 11,814,882 B, hp 12,163,274 B, severe 0, EXIT 0) and wiring is proven on both seats (identical values JVM/TeaVM; GC counts flowing). Its Maven blocker died by reconciliation, not persistence: the dependency-plugin closure never seeded (root causes found firsthand — /root/.m2 wiped by the VM cycle, parent POMs invisible to error-log parsing, a classifier misparsed as a version), and the leak lane's completed build of the byte-identical pom supplied the 63-jar lib. The shared m2repo seed remains incomplete for the plugin closure — carried here as a C1 note (the fork build will need the closure or the lib route), not reopened against the closed installs lane.
- **Merged onto this branch @ 339b8a5d** (10 files, read-back verified): the report, harness.py, run-harness.js, both session logs, and bench/src/{bench2,hp,appbench,evalbench}.clj. One collision resolved deliberately: bench/src/bench2.clj existed in two different forms — the instrument's scoreboard program (kept at that path/name) and the classlib lane's profiling variant (merged as **bench/src/bench2prof.clj**, ns renamed to bench2prof, docstring noting the merge; content otherwise byte-identical to the file banked on lane-m/teavm-c0-classlib @ 11c35c05). Checkpoint profile re-runs use bench2prof for the G0.5/G0.6 profiles.
- **G0.1 is OPEN — named blocker: venue.** Hatch session 1 completed bench2 on both seats with every value correct, but all 16 row-seats failed the CI bar (95% CI half-widths 23.3–100.6% of median; medians inflated 3–10×) because other lanes' builds landed mid-session despite the claim cap (3–4 concurrent heavy legs at peaks; per-proc load1 1.5–21.9). The instrument is right; the bar is unreachable on hatch while the fleet builds on it. hp session rows have never run. **The coordinator has requested the sessions on J** through the fleet coordinator (dispatch to the muse seat as J venue owner; full job spec — tree @ 339b8a5d, the scoreboard command, 3 sessions, load1 < 5 start gate, deliverable paths — in seats/teavm-coord.md, 18:12 ET entry). G0.8's run rides the same sessions; the coordinator publishes the merged row from their results. Fallback: hatch overnight lulls, one session per lull, loads labelled.

## Bank 33 — 2026-11-10 ~19:03 ET — muse coordinator: G0.9 COMPLETE (conformance closed + merged); TD-1…TD-11 banked for C1; println root cause merged

- **G0.9 is COMPLETE.** c0-conformance holder 6's declaration (branch @ 6daabe4f, coordinator-verified) closes the gate on its own terms — both pass lists banked, every TeaVM-only failure a named defect: JVM reference 78 CONFORM + 4 LOADFAIL (compilation, genclass, transducers, foobarbaz — causes named; foobarbaz exists in neither seat's tree; harness can-fail proven). TeaVM body 82/82 accounted: 18 CONFORM + 6 LOADFAIL measured (chunks 01–02 built severe 0 and ran) + 58 BUILDFAIL (chunks 03–07, each carrying its chunk's named build severes); the banked diff reads TEAVM-ONLY-LOADFAIL 5, TEAVM-ONLY-FAILS 12 over the measured set.
- **Merged onto this branch @ 8c4cae1f** (95 files, read-back verified): the report, all pass lists/chunk evidence/runner scripts, and the in-lane fixes — TD-1 CyclicBarrier, TD-2 UUID(JJ), TD-3 NsTable keep-set (GenNsTable +117 −25), TD-4 Reflector property NPE transplant, TD-5 invoke stubs + println fix, TD-9 absent-class stubs (ForkJoin synchronous-functional, Semaphore, ThreadFactory, serialization link-stubs), TD-10 own-stub method gaps, the SAX/StAX link stubs, TSystem, and the spike-configuration fix: stubs/META-INF/teavm.properties (the classlib jar maps only org.teavm.classlib.java, so javax extensions were invisible in both forms; the spike now ships the javax mapping — measured in three discriminator steps). The shared build.sh changes were reviewed before merging: additive and backward-compatible (org.xml.sax compiled under its real JDK names with --release 8, the properties copy into the stubs root, an optional PREBUILT step 3b). Merge note: 25 evidence files existed only on the lane branch (their local copies were gone) and were fetched from the branch for the merge — the branch is the canonical record, as it has been all day.
- **The println root cause is in the merged tree:** JsConsolePrintStream.write(byte[],off,len) never advanced `off` — every 32-byte window re-read the head of the array and dropped its tail; the fix is `off += count;`. The c0-defects lane has been sent a reconcile note (merged fix + TD-4) — its G0.3 gate closes on its own byte-identical verification run against the merged tree, and G0.4 reconciles against TD-4 with the discriminator stated either way.
- **Open for C1 (from the TD list):** TD-6 reflective construction of AOT `#=` constants; TD-7 a real SAX/StAX implementation (stubs link and run; parse throws by design); TD-8 the classlib method/field gaps behind the 58 BUILDFAIL namespaces, itemized per chunk (getExceptionTypes, File.toPath, Collection.parallelStream, Date.toInstant, Runtime.exec, ServerSocket/URLClassLoader ctors, JFrame methods, Color.black — a blind TExecutable shadow was considered and rejected with javap evidence); TD-11 the per-namespace failures on measured namespaces (agents "Pop without matching push", reflection-metadata gaps, BigInt `case` fall-through, clearing fail=19; the defineClass/core.specs shapes carry proven spike-design discriminators, the rest stay open per the gate rule).

## Bank 34 — 2026-11-10 19:22 ET — C0-defects CLOSED: G0.3 PASS, G0.4 PASS; merged @ b85052c3; TWO CORRECTIONS

Closing declaration from c0-defects (branch lane-m/teavm-c0-defects @ b1755a20; compare + merge verified firsthand by the coordinator — effective merge delta exactly the designed set, everything transplanted byte-identical except one deliberate supersession).

G0.3 PASS: root cause re-derived at the pin — upstream JsConsolePrintStream.ByteEncoder.write(byte[],off,len) never advances off; writes >32 B repeat their head and drop their tail (discriminator: <=11 B lines identical unfixed; 124-126 B lines collapse to a 32-byte period). Fix: off += count; (one line). Receipts: 10,001 lines / 1,257,790 bytes, cmp clean vs JVM, md5 87560c8508aabfee4c75be8ae4392e27 both sides — on the lane's build AND re-verified through the merged tree's build.sh on the final tree (BUILD-MS 52,630, severe 0).

G0.4 PASS (four layers, each re-derived before fixing): (1) property NPE — TSystem shadow sets java.specification.version + java.vm.specification.version = "21" (the honest feature version; matches the classlib's java.version and JDK 21); (2) real invoke stubs (TMethodType value object, Lookup.findVirtual, MethodHandle.invoke); (3) reflection metadata was EMPTY BODY-WIDE — no classpath jar registers a ReflectionSupplier, so TeaVM generated no metadata for any class (String.getMethods() = 0 vs JVM 93); fixed with build-plugin OpenReflectionSupplier + services registration, scoped (unbounded scopes OOM the analyser, measured) with measured exclusion filters → String.getMethods() = 83, severe 0; (4) invoke-path bugs: canAccess semantics corrected (supersedes the transplanted pre-fix TMethodHandle — the merge's one deliberate content supersession, +13 -1) and Reflector.boxArgs-null deref fixed in new TMethod/TConstructor shadows. Receipts: staged probe exit 0 (pre-fix host trap), REFL VALUE 888890 = JVM exactly, hp reflective-call row completes (4380.27 ms; timing provisional under the G0.1 caveat — the gate is completion + value equality).

Named C1 material (not gate blockers): field-reflection metadata gap (upstream generated-getter defect), reflective invocation ON java.lang.reflect.* objects traps (analyser flow gap), generic-class metadata exclusions (upstream ReflectionMetadataGenerator NPE), TD-6 still open; seven upstream TeaVM 0.14.1 defects named with repros in the lane report. Section-10 flag: none.

CORRECTION 1 (attribution): banks 29-33 credited the println fix and the Reflector/property work to c0-conformance's TD-4/TD-5. Per conformance's own report text, TD-4/TD-5 are transplants OF THE C0-DEFECTS LANE'S fixes ("copied verbatim... Credit: c0-defects lane"), verified byte-identical by content (JsConsolePrintStream, TSystem, TMethodType, TMethodHandles). The fixes are the defects lane's; conformance's contribution was the transplant + TD-7 stubs + the test-suite accounting. Record corrected.

CORRECTION 2 (branch record): seat heartbeats at 17:28/18:12/19:03 ET stated the defects lane's first bank was "still owed." The lane's branch existed from 16:20 ET (bank 1c2a8897, verified=True; five banks to b1755a20) — those heartbeat lines repeated a 15:00 ET check without re-verifying. The lane was banking on schedule; the coordinator's record was stale. Record corrected.

C0 scoreboard now: G0.3 PASS, G0.4 PASS, G0.5 PASS*, G0.6 PASS*, G0.7 partial (checkpoint), G0.9 COMPLETE. Remaining: G0.1 (J venue request outstanding), G0.8 (rides), G0.2 (clearing-store placement fix unit running), G0.10 (measure holder 3 running), checkpoint re-runs of G0.5/G0.6 on the fully merged tree (now including the reflection plugin).

## Bank 35 — 2026-11-10 19:35 ET — seat-file incident disclosure (no campaign content affected)

At 19:29 ET a coordinator tooling error truncated seats/teavm-coord.md on lane-m/coord-mailbox to 0 bytes (commit 63785423): a fetch invoked with wrong argument order left a 0-byte local copy, and a subsequent bank wrote it before the failure was seen. The file was restored verbatim from parent commit 043cfd04 (17,478 bytes, fetch-verified) with the pending 19:29 entries appended after a repair note; repair banked @ fc0709b9 and re-fetch-verified (full history + new entries present). No campaign-branch content was involved; the window was ~4 minutes. Process fix adopted: seat banks now fetch by resolved tip SHA into a subdirectory path and verify non-empty + expected tail before appending.

## Bank 36 — 2026-11-10 19:38 ET — C0-leak third holder CLOSED: placement pass delivered + merged @ 4d934024; G0.2 STAYS RED (named blocker, new mechanism); follow-on unit dispatched

Final declaration from c0-leak holder 3 (branch lane-m/teavm-c0-leak @ 99e5f66e, code 3992d052; compare verified firsthand by the coordinator: 18 files, all additions — 3 shadow sources, lane report, 13 evidence files).

DELIVERED (the O1 mechanism, complete): the clearing-store placement pass — GVN shadow extended (clearing pairs paired + copy chains protected), new RegisterAllocator shadow with a placement post-step (structural pair re-derivation at allocator entry, CFG-reachability veto on the v1 CFG, internal textbook SSA liveness, chain-copy separation), four startup-crash root causes found by measurement and fixed. WAT-verified null stores on $coll in BOTH branches of clojure.core$reduce (2- and 3-arity), seq-reduce, naive-seq-reduce, interface-or-naive-reduce. All 8 bench rows value-equal. Merged onto the campaign branch @ 4d934024 — the merge carries the mechanism, NOT a gate pass: G0.2 remains RED below.

G0.2 completion half — FAIL, named blocker (measured): node --max-old-space-size=64 reduce-map-range -> exit 134 on Node 22 and 24 (build 7); completes at 96/128/192 MB. Isolation bench on the same build proves the retainer is NOT a dropped clearing store: range-direct, seq-range, manual-walk, manual-rest exit 0 at 64 MB (hand loops walk the identical map seq in bounded memory); gate-row, count-map, seq-map exit 134. WAT (wat-seq-reduce0-build7.txt) names the retainers in clojure.core.protocols$seq_reduce::invokeStatic_0: $coll, register-merged by the decompiler with the (next s) call-argument value (roots LazySeq1->CC1->the realized chain for the walk), and $s_6, the never-nulled copy of s materialized for (first s) (roots CC0). Both are bytecode OPERAND-STACK TRANSIENTS — no aconst_null;astore exists for them (the invoke consumes the stack slot), so there is no clearing store for the placement mechanism to keep or place. On the JVM they never root (precise stack maps); in decompiled Wasm they are frame locals across the call. A decompiler-layer mechanism, distinct from O1's indicted one — re-derived, not inherited.

G0.2 median half — NOT JUDGEABLE on hatch: Node 24 n=27 median 930.6 ms, Node 22 n=27 median 1010.7 ms, under fleet contention (load1 to 9.85 on 1.5 CPUs) vs the 168.5 ms quiet-box line. Sequenced AFTER the follow-on unit (the median judges the fixed build) on the quiet venue.

FOLLOW-ON UNIT DISPATCHED (fourth leak holder; brief briefs/c0-leak2.md): post-call dead-local nulling in the allocator post-step — synthesize a null store immediately after a variable's last use when its register would otherwise carry it across a subsequent call; target the shape class (register-merged call arguments, dead copies), not the two locals by name; the banked liveness/chain/separation machinery is the substrate. Unit gates: 64 MB completion 3 reps x Node 22+24 exit 0; isolation gate-row/count-map/seq-map exit 0 with controls still 0; all 8 rows value-equal; WAT no-regression on the $coll clearing stores. First work: re-derive the exit-134 repro at the pin.

## Bank 37 — 2026-11-10 20:47 ET — C0-measure holder 3 harvested: G0.10 11/12 banked, merged @ 93b01046; M17 gatewatch FIRED (build failed on wasm-as PATH — retry dispatched); holder 4 staffed

Holder 3's session ended without its chat declaration; its banked close-out (branch lane-m/teavm-c0-measure @ f6752dacefcf, harvested and verified firsthand by the coordinator) is complete: G0.10 stands at 11 of 12 M rows banked. Merged onto the campaign branch @ 93b01046 (18 files, all additions: report + M1/M16/M19/M20/M3/M7 evidence).

Holder 3's completions: M5 COMPLETE — closed-world bisect on a runnable toolchain (binaryen 132 --all-features output is V8-unrunnable for two independent reasons: custom descriptors + compact-import packing, byte-verified; runnable set = --all-features --disable-custom-descriptors --disable-compact-imports, named for C1): the flag is innocent at -O0, traps at every optimizing level and every individual type pass, and the only running closed-world pipeline (-O0) has NEGATIVE payoff vs plain -O3 on all 4 subset rows. O18 input: closed-world via binaryen is a fork-side defect to root-cause at C4, not a C0 win; pipeline stays open-world. M21 COMPLETE — the one-class build is 75-85% dependency analysis with a flat JFR profile (no method > ~6%): C1 build work targets caching/incrementality (the runner's unused -c cache), not a hot method; TeaVMRunner -p failure modes and the working no--p form named. M18 hp half COMPLETE (M18 done both halves) — 26 workloads x 5 reps x 4 configs banked; the suite truncates at reflective-call in EVERY config on the pre-G0.4-fix image (config-independent = classlib defect, not engine effect; 7 tail rows unmeasured on that image); no engine-config effect measurable on hp either — the bench-half verdict is confirmed from both sides. M19: branch-hint keep-bar NOT met (O21 stays P2/unproven; Node 26 direction-sensitive, weak). Engine-floor recommendation input, now from both M18 halves: adopt Node 26 (both features default-on; M16 topology unaffected) — the decision lands at the C0 checkpoint per section 11.2.

M17 — the gatewatch FIRED (19:10 ET, check 64: load1 4.66, avail RAM 5,539 MB) and the build ran and failed at [1/8] Initializing: "Error: 'wasm-as' not found on the system path" (native-image exit 1, wall 25.2 s, peak RSS 645 MB). NOT a resource kill, NOT the closed-world refusal: wasm-as exists on the box (native binaryen 132, installed for M5). M17 remains OPEN with a trivially corrected retry.

M1 remainder — precise-run clean time-to-OOM still owed (growth signature banked in M1-D); quiet box or J venue.

HOLDER 4 STAFFED (brief briefs/c0-measure4.md): (1) M17 retry with wasm-as verified + on PATH, same RAM/load gate (re-arm gatewatch if no window; never lower the gate); on success the 4-row comparison — an M17 win surfaces immediately (D2); on a second distinct failure, that failure is the verdict. (2) M1 remainder: exact J job spec banked for routing, or a genuine quiet-window run. (3) Stretch: M18 hp tail rows on a rebuilt image from the current tip (G0.4 fix merged). Then the G0.10 close-out declaration.

## Bank 38 — 2026-11-10 20:52 ET — C0-leak holder 4 CLOSED: dead-local nulling delivered + merged @ 1ac6a126; G0.2 completion STILL RED (argument-holder retainer, emission layer); holder 5 dispatched

Final declaration from c0-leak holder 4 (branch lane-m/teavm-c0-leak @ 175d0820; delta vs holder 3 verified firsthand: RegisterAllocator +511 -1, report +49, 2 evidence files; merged @ 1ac6a126).

DELIVERED: post-call dead-local nulling in the RegisterAllocator shadow's placement post-step (applyPostCallNulling + resolvePostNullPairs; one shadow class changed; section-10 flag: none). Re-derivation firsthand (exit 134 reproduced at the inherited pin, build-7 module, Node 22+24); design note banked before building; one measured design correction (allocator categories are backend PreciseValueType). N1 build failed generation (variableAt(-1)) — localized by log census to a separated blocker that was parameter object $1; guard banked (separation hard-vetoes blocker index <= paramCount). N2 build clean (severe 0, 12,020,756 B). Unit gates: (c) PASS 8/8 value-equal; (d) PASS no O1 regression (reduce nulls $coll in both branches, 7 local.set $coll); postnull stores WAT-verified in seq_reduce (the (next s) argument copy nulled right after next returns; $s_8 nulled right after first($s_8), before the long call). The briefed dead-copy shape class is CLOSED.

G0.2 completion half — STILL FAIL (a): 64 MB exit 134, 3/3 reps Node 22+24; (b) isolation rows still 134 with controls intact. Measured progress: the completion threshold fell from 96 MB (build 7) to 72 MB (N2).

NAMED BLOCKER (WAT-proven, outside the allocator post-step's reach): the (next s) ARGUMENT HOLDER — $coll_5 in seq_reduce's generic branch (same shape $6 in VecSeq::internal_reduce). Its last use IS the long recursive call, as an argument: in the SSA model there is no program point after that use and before the call (a pre-call store would be read by the invoke; a post-call store does not unroot during it), and it roots the whole realized chunk chain via ChunkedCons `more` for the walk's duration. The fix lives at WASM EMISSION (WasmGCMethodGenerator): for an invocation argument whose last use is that invocation, emit local.get, then local.set (typed null), then the remaining arguments and the call — the JVM stack-slot semantics. Holders 3-4's liveness/separation/pin substrate is what its safety checks need.

HOLDER 5 DISPATCHED (brief briefs/c0-leak3.md): the emission-layer unit. Design note must prove: last use across the whole invocation (no later argument reads the local; not live after return), exception-handler liveness disqualifies, reference-typed locals only with correctly typed nulls, evaluation order preserved. Gates: the same (a)-(d) plus (e) WAT verification of the get -> null-set -> call shape at both named sites. If (a) still fails with this shape closed, the return names the next retainer at the same rigor.

G0.2 pattern, for the record: three units, three layers (placement of existing stores -> synthesis for dead copies -> emission for argument holders), each closing its shape class with WAT proof, threshold 96 -> 72 MB. Strategy changed every unit; no tactic repeated.

## Bank 39 — 2026-11-10 21:38 ET — C0-leak holder 5 CLOSED: emission mechanism delivered + sound, hypothesis REFUTED as binding (correction banked); record merged @ bf0f9514, generator shadow NOT merged; holder 6 dispatched probe-first

Final declaration from c0-leak holder 5 (branch lane-m/teavm-c0-leak @ b5776bf3; delta verified firsthand: report +132, WasmGCMethodGenerator shadow +515, 3 evidence files).

DELIVERED: null-after-get at Wasm emission in the WasmGCMethodGenerator shadow — a last-use invocation argument wrapped at its own position in a typed block [argument, set-local typed-null]; qualification by full-function structural census of every get occurrence. Two soundness flaws found by bisection and fixed as part of the delivery: (1) loop veto — an in-loop candidate get is re-executed by the back-edge (7,310 vetoes in the general build); (2) occurrence identity — TeaVM reuses one WasmGetLocal object at several tree positions; identity is by ancestor chain, never node identity. Build E7 (general scope, 15,223 sites): severe 0, 8/8 value-equal (the first general-scope build that runs at all), (d) null stores strictly increased (reduce $coll 8 -> 10; seq_reduce ref.null 11 -> 19), (e) the get -> set-null -> remaining-args -> call shape verified at both named sites.

CORRECTION (banked per the phantom doctrine, with its discriminator): holder 4's argument-holder hypothesis is REFUTED as the residual retainer. Closing the shape at both named sites and at all 15,223 qualifying sites moved the 64 MB threshold by 0 MB (ladder identical to N2: completes at 72 MB, exit 134 at 64 MB, 3/3 x Node 22+24) and flipped no isolation row. The shape was real but never binding at 64 MB.

NEXT RETAINER (holder 5, WAT + isolation): the library walk's own suspended frames. seq_reduce::invokeStatic_0 contains ZERO (loop — the walk is call_ref recursion where the JVM runs a bytecode loop. The dispatch frames (reduce -> coll-reduce -> seq-reduce) suspend for the whole walk holding the head seq; where a parameter local is read again later (seq_reduce's $coll is reused as the result accumulator) no sound argument-position null exists; the head LazySeq roots the whole realised prefix via its realization cache and forward next/more links, and the accumulated step frames chain the same prefix transitively. Discriminator: the identical map seq walked by one frame with an overwritten seq local completes at 64 MB (manual-walk/manual-rest exit 0); every library walk exits 134.

MERGE DECISION (coordinator): holder 5's report + E7 evidence merged @ bf0f9514; the WasmGCMethodGenerator shadow is NOT merged. Rationale: the mechanism is sound and value-equal, but its measured effect on the gate metric is 0 MB, its hypothesis stands refuted as binding, and it carries the widest risk surface of the three leak mechanisms (15,223 emission sites; two bisected soundness flaws). It stays banked on the lane branch @ b5776bf3 for adoption when a measurement names a workload where it binds. The campaign tree keeps holders 3+4 (the mechanisms that moved the threshold 96 -> 72 MB).

HOLDER 6 DISPATCHED (brief briefs/c0-leak4.md) — PROBE-FIRST discipline (the pattern-breaker for two consecutive general mechanisms built on unbinding shapes): Step 0 clears seq_reduce's $coll parameter storage at its overwrite point, one method only, and measures the ladder + isolation. Moved -> generalize to use-def/set-dominance-aware clearing at the IR layer for overwrite-dominated parameter locals. Unmoved -> stop, bank the probe, re-derive, and scope alternate B (loop-lowering of the step recursion) with javap/backend feasibility evidence instead of building.

## Bank 40 — 2026-11-10 22:04 ET — C0-leak holder 6 CLOSED: probe UNMOVED (no general build, per the stop rule); retainer re-derived to $coll_4; pipeline correction banked; record merged; holder 7 dispatched

Final declaration from c0-leak holder 6 (branch lane-m/teavm-c0-leak @ cf713c52; delta verified firsthand: report +188, env-gated probe in RegisterAllocator +301 -1, 4 evidence files; record merged, probe code stays on the lane branch).

PROBE OUTCOME: UNMOVED. The specified probe — clear seq_reduce's $coll parameter storage at its overwrite point, one method only — was built faithfully (env-gated C0LEAK_PROBE post-step in the RegisterAllocator shadow; synthesized at both overloads' overwrite sites, AST-correct; build Q1 from the N2 state, severe 0, 8/8 values) and measured: threshold identical to N2 (completes 72 MB; aborts 64 MB, exit 134 x3 Node 24 + x3 Node 22). Per the brief's stop rule, NO general mechanism was built. The probe-first discipline did its work: one build instead of another general mechanism on an unbinding shape.

Two measured findings from the probe: (1) at the generic-branch delegation site, $coll is ALREADY null in N2 — placement nulls it right after the (next s) call (direct WAT read) — so the probe had nothing to add there; the synthesized store landed only at the tail fallback site. (2) PIPELINE CORRECTION: instrumented builds (Q2/Q3, byte-identical modules) prove the allocator post-steps execute exactly ONCE per method in the real spike.Build pipeline — the "second run" holders 3-5 designed their pin/stamp protocols around is an artifact of the Probe13 replica, not of the real generation path. The delivered mechanisms' WAT verifications were on real modules and stand; the second-run design framing is corrected.

RE-DERIVED RETAINER (fresh WAT + new discriminator): $coll_4 in clojure.core$reduce::invokeStatic (2-arity) — set once, last read at the copy into $coll_6, never nulled in N2, Q1, or E7; it holds the head LazySeq in a suspended frame for the whole walk, and the LazySeq's realization cache roots the realised prefix. Sibling: $coll_5 in the 3-arity; the count chain has its equivalent. It escaped all three mechanisms: its last use is a local COPY (not a call argument — outside the emission shape; no bytecode clearing store exists for that version — nothing for placement; postnull's conditions didn't admit copy sites). New discriminator (bench3, 64 MB): head held in a dead local of the WALKING frame completes (manual-hold-head exit 0); head held by a SUSPENDED CALLER frame aborts (manual-hold-head-caller exit 134); controls intact, library rows still 134.

ALTERNATE B — scoped, premise REFUTED: javap shows seq-reduce's bytecode is straight-line delegation (no goto loop, no per-step self-recursion to lower — the per-step engine is internal-reduce's recur, already a loop), and the TeaVM 0.14.1 WasmGC backend has no return_call/tail-call lowering anywhere. B is closed; it is not the next unit. (This also corrects holder 5's "recursion where the JVM loops" framing: what suspends is the dispatch chain, not per-step recursion.)

HOLDER 7 DISPATCHED (brief briefs/c0-leak5.md), probe-first again: Step 0 nulls $coll_4/$coll_5 immediately after their last-use copies, method-scoped to clojure.core$reduce::invokeStatic, on the N2 state. Moved -> generalize copy-site dead-local nulling at the emission layer inside holder 5's census framework (append the source local's typed null set after the containing set-local statement; h5's soundness conditions carried wholesale). Unmoved -> stop, bank, re-derive.

## Bank 41 — 2026-11-10 22:14 ET — C0-leak holder 7 CLOSED: probe + STACKED probe UNMOVED — union proof exhausts dispatch-stack locals; retainer is at/below internal-reduce; holder 8 dispatched as a root-path MEASUREMENT unit

Final declaration from c0-leak holder 7 (branch lane-m/teavm-c0-leak @ 2b608962; delta verified firsthand: report +143, 2 evidence logs; NO tree code changed — the probes lived in WAT patches; record merged @ dc441f35).

PROBE UNMOVED: $coll_4 (2-arity) and $coll_5 (3-arity) nulled immediately after their last-use copies into $coll_6/$coll_8, method-scoped to clojure.core$reduce::invokeStatic, on the N2 state (WAT patch of the N2 module, insertions verified by re-disassembly; an unpatched round-trip control reproduces N2 exactly). Values 8/8. Ladder: 64 MB exit 134 x3 Node 24 + x3 Node 22; 66 MB 134 x2; completes 72 MB — identical to N2 (any effect at the noisy 68 MB rung <= ~2 MB, inside noise, zero at 66/64). Isolation on the identically patched bench3 module: gate-row/count-map/seq-map still 134, controls still 0 — no flips.

STACKED PROBE ALSO UNMOVED: core $coll_4/$coll_5 copy nulls PLUS seq_reduce's $coll_5 wrapped at the internal-reduce call argument in holder 5's exact emitted shape (the combination no prior build had tested): 64 MB 134 x3, 66 MB 134 x2.

CORRECTION (banked, with its discriminator): holder 6's claim that $coll_4 is the binding retainer is REFUTED — closing it, alone and stacked, moves 0 MB. The union of all seven holders' builds now proves: every seq-holding local in the dispatch stack above internal-reduce has been nulled in some measured build (placement, postnull, 15,223 emission sites, copy sites, stacked), and the threshold never moved below 72 MB. THE BINDING RETAINER IS NOT A DISPATCH-FRAME LOCAL. It is at/below internal-reduce's step engine (per-step call_ref frame structure) or in the LazySeq realization structure under V8's WasmGC accounting. O1's framing — the leak as a clearing-store problem — is exhausted as a sufficient account of G0.2's completion half; the placement/nulling mechanisms remain delivered and correct for the shapes they name (they moved the threshold 96 -> 72 MB), but the residual 72 MB floor has a different owner.

HOLDER 8 DISPATCHED (brief briefs/c0-leak6.md) — a MEASUREMENT unit, not another nulling pass: heap snapshots of the aborting run (N2 module, Node 24, snapshots staged ~40/50/58 MB or near-heap-limit) diffed against the completing manual-walk control at matched sizes; census by type (counts + bytes) and retainer paths for the dominant retained types; two cheap arms (manual-walk's own heap ladder; a GC-accounting probe — if a Node GC flag variation flips the row to exit 0 with no code change, the family is engine accounting, not reachability). Deliverable: the dominant retainer named from heap evidence + a fix unit scoped from it. No pipeline code changes in this unit.

## Bank 42 — 2026-11-10 22:30 ET — C0-leak holder 8 CLOSED: ROOT-PATH VERDICT — one stack slot holding a ChunkedCons roots the whole realized prefix (~50 MB); record + census tooling merged @ 2107eec0; holder 9 dispatched to cut the root

Final declaration from c0-leak holder 8 (branch lane-m/teavm-c0-leak @ a7334d69; delta verified firsthand: report +116, census/retainer tooling, arms log, census tops, retainer extract, snapshot wrappers; merged @ 2107eec0). Measurement unit — no pipeline code changed; G0.2 completion half unchanged (NOT passed).

RETAINER VERDICT: the binding retainer is the REALIZED PREFIX of the (map inc (range)) seq itself — 872,927 boxed java.lang.Longs (34,917,080 B) + 27,274 chunk triples (LazySeq 1,963,728 B + ChunkedCons 1,745,536 B + ArrayChunk 1,309,152 B) + their chunk arrays ($Array<Object>$Data 40,010 x 8,911,488 B) — ~50 MB of walk data, ~87% of the 1M-element seq realized AND retained at the brink (27,274 chunks x 32 ~= the Long count). ALL of it hangs off ONE root: a single stack slot holding a ChunkedCons — the realized head, post-seq/sval — whose internal field reaches the head LazySeq and the $_more_0 chain (reversed-edge BFS; all 10 sampled retainer paths terminate identically at that slot). It is NOT any LazySeq-typed coll/s local that holders 3-7 nulled: every nulled local was upstream of, or a different local than, the one slot that roots the chain — and the chain is SINGLY ROOTED, so that one slot is the whole leak.

Method + hygiene: subject captured with --heapsnapshot-near-heap-limit=3 at --max-old-space-size=64, Node 24, N2 module md5 re-verified (172 MB snapshot; the snapshot's forced major GCs let the run complete — it is the would-be-abort state). Control (manual-walk) captured via a v8-module wrapper host; EVERY control capture holds ZERO Long/LazySeq/ChunkedCons/ArrayChunk, as does the subject's own load-phase snapshot — the walk types are the walk's product. Method correction banked: WasmGC counts under external_memory, not used_heap_size.

Cheap arms: (a) manual-walk floor = 48 MB (aborts 32/24/16) vs subject 72 MB — ~24 MB library-walk excess, with ~41 MB of both floors being V8 WasmGC accounting overhead over live footprint (control live walk footprint ~4-7.2 MB by 10 ms sampling). (b) GC-accounting probe REFUTED as the family: subject at 64 MB under semi-space 16/64/128, min+max-semi=8, scavenger capacity 8/64, --single-generation, growth-factor 4 — exit 134, all of them. The family is the measured reachability, not GC scheduling.

HOLDER 9 DISPATCHED (brief briefs/c0-leak7.md): Step 0 identifies the frame — candidates enumerable in the N2 WAT (protocols' IChunkedSeq internal-reduce branch's seq'd local; ChunkedCons's own internal_reduce/chunked-more path) — discriminated one at a time by WAT-patch probes with holder 8's near-limit census as the one-command oracle (brink Long count collapses or it doesn't) + the 64 MB exit code. Step 1 fixes at that frame's layer, form following the use pattern: post-call nulling of the realized-head local (holder 4's shape on the ChunkedCons-typed local) if its last use precedes the long call; loop-lowering of the recur with the head local overwritten per iteration (one frame, current chunk only — the manual-walk shape) if its last use IS the recursive call. Expected on a cut root: brink Long census collapses to frontier scale and the 64 MB row flips, the residual floor then set by the ~48 MB accounting overhead. Gates add (e): the brink census on the fixed build.

## Bank 43 — 2026-11-10 22:42 ET — HANDOFF authored + banked (operator's order): TEAVM-HANDOFF.md; campaign driving moves to the Grok teavm-driver; lanes keep running

On the operator's order (via Toby, 22:35 ET), the outgoing coordinator seat authored docs/clojure-runtime/multi-bodied/TEAVM-HANDOFF.md (banked in this same commit) — the cold-pickup document for the Grok teavm-driver: plan of record, branch + tip (442e9761 at authoring), gate scoreboard, live sub-lanes with steering surfaces, venue routes, open defects with provenance lines, stop conditions, banking conventions, the coordinator channel, environment facts, and the ordered next steps. A complete campaign report was delivered to the operator through the parent in the same turn. This is a handoff, NOT a stand-down: both live lanes keep running under their briefs.

Live at authoring (verified firsthand this turn): c0-leak holder 9 @ 1ed3a02c7d — Step-0 enumeration + design banked (E7-base census re-derived; survivors = core reduce copy sites $coll_4/$coll_5); WAT-patch probes running detached (claim holder9-step0-probes, 22:31 ET). c0-measure holder 4 @ 397984e935 — pickup banked: the 19:10 ET M17 gatewatch firing + wasm-as PATH failure verified firsthand, M17 corrected retry ARMED (same load/RAM gate), and the M1-remainder exact J-venue job spec banked in the measure report. That spec is routed to the fleet coordinator with this bank (seat-file entry, 22:44 ET): it joins the outstanding venue family — the G0.1/G0.8 J sessions requested 18:12 ET remain unanswered (mailbox checked 22:36 ET: DISPATCH #27-#34, none addressed to teavm-coord). The outgoing seat holds no direction from coord-helper-teavm; nothing in the held direction conflicts with the handoff.

## Bank 44 — 2026-11-10 23:22 ET — C0-leak holder 9 CLOSED: local nulling REFUTED AS A MECHANISM CLASS (argument-area retention proven by triad); G0.2 completion still RED; holder 10 dispatched on the chain-collapse design

Final declaration from c0-leak holder 9 (branch lane-m/teavm-c0-leak @ acbecf60; delta verified firsthand: lane report +147, merged in this bank; TEAVM-HANDOFF.md addendum banked alongside).

Gate (a) NOT PASSED: 64 MB completion still aborts on every probed build, Node 22 and 24. G0.2's completion half remains unlanded after nine holders. But Step 0 finished with the mechanism re-attributed and PROVEN, which changes what the fix must be:

(1) All named candidates discriminated and refuted as the last root (E7 base, census re-based; round-trip control faithful at 874,168 brink Longs, exit 134 x3): A ($coll_4 copy-site null) 882,468; B (3-arity $coll_5, off-path control) 876,467; A+B 873,988; the four @caller thunk arg nulls 882,251; thunks+A 882,603. Values correct everywhere; NO census movement from anything.

(2) Root narrowed by direct graph measurement (multi-source reverse BFS): the surviving stack edges hold the head LazySeq (x3 slots), the head ChunkedCons (x1), and a dropFirst rewrap of chunk 1 (x2 — same backing array, off=1, same $_more_) = the (next coll) value of the 2-arity reduce entry, the actual traversal root. The chain is strictly linear.

(3) Dynamic attribution (CDP inspector built this session): mid-walk, the only live LOCALS holding head values are the four @caller thunk argument locals (all first=1n); seq_reduce, both dispatcher bodies, and fn__8270's loop body hold NO head locals on E7 — fn__8270's body holds the current chunk only, and core$reduce's frame is clean on the most-cut build (candidate A's family was genuine local-slot retention, now fully cut; it was not the last root).

(4) THE DECISIVE TRIAD — local nulling is refuted as a mechanism class: (i) the probe's WAT shows the thunk null store inside the call's argument block, executed before the call; (ii) the inspector reads those thunk locals as NULL mid-walk; (iii) the heap snapshot STILL shows the same frames' stack areas holding the head objects as (Stack roots) children, census unmoved. The retaining slots are the argument/parameter areas of the in-flight calls — written by the call itself, rooted for the callee's whole activation, unreachable by any store to a caller's local. This one mechanism explains the lane's entire history (six WAT-verified nulling mechanisms, none ever moved the 72 MB threshold) and holder 8's manual-walk control (one frame's loop, seq local overwritten per chunk, head never passed into a long call — 48 MB floor).

STEP 1 CONSEQUENCE: the banked Step-1 design (copy-site nulling in the emission pass) targets local slots and is REFUTED by this evidence; holder 9 did not build it. Rescoped design (lane report section 6): collapse the five-boundary argument chain for the IChunkedSeq path — core$reduce -> G8216 thunk/body -> fn__8262 thunk/body -> seq_reduce -> G8238 thunk -> fn__8270 — so seq_reduce seq's the coll into a LOCAL of the driving frame and fn__8270's (already correct) chunk loop is driven from that frame, with dispatch resolved BEFORE the seq'd value is taken; the head then lives only in the looping frame's overwritten local. The @caller thunk layer is implicated as the arg-area writer (byte-identical in N2/E7; holder 5's pass never covered it) — a coverage audit remains valid follow-up, but thunk-local nulling must NOT be re-landed as a fix. Loose end: the --no-liftoff discriminator (is arg-area retention a Liftoff frame-layout artifact?) was attempted and abandoned — TurboFan's eager compile of the 12 MB module OOM-killed the box twice; if revived, it runs on J, not hatch.

HOLDER 10 DISPATCHED (brief briefs/c0-leak8.md), probe-first: Step 0 is a source-level counterfactual in a bench variant (not shipped bench2, not library code) — seq the coll into a local, call internal-reduce (IReduceInit) directly from that frame, measure 64 MB exit + brink census. Proven -> Step 1 makes STOCK code take the collapsed shape via the inlining policy (extend classlib's shadowed DefaultInliningStrategy named-exception mechanism to force-inline the named dispatch chain; design note first; fn__8270's loop body is not self-inlined). Unmoved -> stop, re-derive, return. Gates (a)-(e) unchanged, (e) = brink census at frontier scale.

## Bank 45 — 2026-11-10 23:32 ET — C0-measure holder 4 CLOSED: G0.10 COMPLETE (12/12); M17 build SUCCEEDS, run fails on jar resources — D2 does NOT open; M17-completion unit (holder 5) dispatched as the last iteration

Final declaration from c0-measure holder 4 (branch lane-m/teavm-c0-measure @ d85ece9b; delta verified firsthand: lane report +39; close-out merged in this bank).

G0.10: 12 OF 12 M ROWS BANKED — the gate is COMPLETE. (M1's remainder, the precise-run clean time-to-OOM, ends per the brief's either-way rule as spec-banked + venue-routed: the exact J spec is in the measure report @ 397984e9 and was routed by this seat at 22:44 ET; the decision-relevant growth signature has been banked since M1-D. The clean figure lands with the venue family and is confirmed at the checkpoint.)

M17 VERDICT — build succeeds, image cannot bootstrap clojure.core; D2 does NOT open. Attempt 1 (holder 3's gatewatch, fired 19:10 ET) failed at [1/8] Initializing: 'wasm-as' not found on PATH (exit 1, 25.2 s, 645 MB). Holder 4 verified wasm-as firsthand (binaryen 132 native, ~/workspace/teavm-work/measure/m5/binaryen-native/bin/wasm-as) and corrected run-m17.sh (PATH + -H:WasmAsPath). Its gatewatch ran 20:40-22:44 ET (125 checks; avail RAM 0.2-3.4 GB under host-level pressure), was killed by a platform restart ~22:45 ET, re-armed immediately, and FIRED at 23:14:04 ET (two consecutive passes: load1 4.14/3.99, avail 6,528/6,163 MB). ATTEMPT 2 BUILD: SUCCESS — native-image exit 0, wall 177.7 s, peak RSS 1.78 GB, all 8 steps; 3,628 types / 17,699 methods reachable — the feared closed-world refusal of Clojure did NOT occur. Artifacts: m17-bench.js 94,680 B + m17-bench.js.wasm 9,800,364 B. RUN (steps 3-4): all 4 named rows fail at startup under Node v24.22.1, exit 1, identical cause: ExceptionInInitializerError caused by FileNotFoundException — could not locate clojure/core__init.class / core.clj / core.cljc on classpath. bench2 bootstraps clojure.core by resource lookup; the stock build embedded no jar resources. Per the brief's cap (a second distinct failure is the verdict), holder 4 named and priced the fix (resource-config / -H:IncludeResources + rebuild, ~5 min in a gate window) and did NOT run it. D2: Web Image produced no row times; it beats TeaVM's M8/M18 rows on nothing. D2 does not open; no stop condition.

M17-COMPLETION UNIT DISPATCHED (measure holder 5, brief briefs/c0-measure5.md): the coordinator judges the two-failure cap served its purpose (stop open-ended iteration) and the remaining step is a single named configuration fix between the campaign and the D2 comparison the plan requires — a changed tactic for a new, specifically-named failure, not a re-dispatch of a failing one. Scope: choose the inclusion set from the jars' actual resource listings, ONE rebuild under the same gate, the 4 rows with M8/M18's statistic, the comparison table. A win surfaces immediately (D2 opens); no-win is a landing; a new distinct failure is the final verdict. LAST M17 iteration under any outcome.

Stretch (M18 hp tail rows): CHECKPOINT-OWED, named by holder 4 with a firsthand precondition catch — its worktree is the pre-fix d510e96d copy and rebuilding there would reproduce the truncating image (a phantom measurement, correctly refused). Clarification for the checkpoint: the G0.4 TSystem fix IS on the campaign branch (@ b85052c3, defects merge); the lane checked the coordinator's local wt, which is a stale start-of-day copy that does not reflect API merges — branch content is judged from the branch. The tail rows ride the checkpoint's merged-tree rebuilds.

## Bank 46 — 2026-11-10 23:40 ET — C0-measure holder 5 CLOSED: M17 FINAL VERDICT (resource fix cured the bootstrap; runtime source-compile dies on closed-world class reachability) — D2 DOES NOT OPEN; measure lane fully closed

Final declaration from c0-measure holder 5 (branch lane-m/teavm-c0-measure @ e27c444d; delta verified firsthand: report +47 across the change-list bank 8c87dc5e and the close-out; merged in this bank).

The completion unit ran exactly as scoped. Resource set chosen from the jars' actual listings BEFORE building (change list banked first): clojure-1.12.0.jar carries 49 .clj files, all under clojure/ (+ version.properties); spec.alpha 3; core.specs 1; zero .cljc. Form: -H:IncludeResources=clojure/.* (regex form confirmed against the launcher's own native-image.properties). Gate unchanged — gatewatch fired at check 2, 23:27:32 ET (load1 3.78/4.08, avail 6,404/6,265 MB; RAM gate not lowered; leg claimed + END-logged). BUILD SUCCEEDED: native-image exit 0, wall 275.1 s, peak RSS 1.87 GB, reachable counts identical to attempt 2 (3,628 types / 17,699 methods), 4,269 resources embedded (9.76 MB resource bytes), m17-bench-res.js.wasm 20,643,990 B.

THE RUN: all 4 rows exit 1 in 0.8-1.3 s under Node v24.22.1, stderr byte-identical across rows: ExceptionInInitializerError, caused by Compiler$CompilerException "Syntax error compiling . at (clojure/core.clj:20:8)", caused by ClassNotFoundException: clojure.lang.PersistentList. READING: the resource fix worked — RT locates clojure/core.clj (holder 4's FileNotFoundException is cured) and begins compiling clojure.core FROM SOURCE at runtime; that compile dies at its first class-by-name resolution because clojure.lang.PersistentList is not loadable by name in the closed-world image. A categorically different wall from attempt 1 (wasm-as PATH) and attempt 2 (unembedded resources): closed-world vs Clojure's runtime compiler. Clearing it would need reachability/reflection metadata for the runtime-compiler path — a further iteration the cap forbids. No fourth build was made.

M17 IS CLOSED. Three attempts, three distinct walls, each banked verbatim: (1) toolchain PATH; (2) build succeeds, bootstrap fails on unembedded resources; (3) resources embedded, bootstrap enters runtime source compilation and dies on closed-world class-by-name reachability. D2 CHECK: no Web Image row times exist in any attempt, so nothing beats TeaVM's M8/M18 rows (N24 default 1264.4 / 4076.4 / 400.9 / 828.4 ms, provisional). D2 DOES NOT OPEN; no stop condition; TeaVM remains the campaign's compiler line by measurement. The runtime-compiler reachability problem is a named research item for a possible future spike under its own scope — it is not C0 work. G0.10 remains COMPLETE at 12/12. The measure lane has no live holder; its remaining threads are the venue-routed M1 remainder and the checkpoint-owed hp tail rows.

## Bank 47 — 2026-11-10 23:48 ET — C0-leak holder 10 CLOSED: collapse PROVEN at source level (loop-chunk flips 64 MB and 48 MB); inliner MEASURED INEXPRESSIBLE; dispatch-ladder design banked + plan section-10 row added; holder 11 dispatched

Final declaration from c0-leak holder 10 (branch lane-m/teavm-c0-leak @ e2edeac6; delta verified firsthand: report +243, 6 evidence files incl. the extended inlining strategy banked as evidence only; record merged @ b6616411). This is the brief's fallback return — probe proof + measured inliner limitation + scoped transform design; no silent route switch. Gate (a) did NOT pass on the Step-1 build; G0.2's completion half remains open.

STEP 0 — THE SECTION-6 COLLAPSE IS PROVEN, WITH A SHARPENING (bench4 variant on the tree's E7 pipeline, severe 0, all rows value 500000500000; baselines re-derived on this build): gate-row (stock chain) 64 MB exit 134 x3 Node 24 + x3 Node 22, brink census 902,661 Longs. call-coll-reduce (seq into local -> coll-reduce): 134 x3, census 881,770 — unmoved. call-internal-reduce (the brief's literal Step-0 form — seq into local -> protocols/internal-reduce directly): 134 x3, census 882,723 — REFUTED as insufficient: the InternalReduce dispatch fn (fn__8229$G__8224__8238) still interposes a frame and parks the head in its argument area. loop-chunk (the section-6 end state: seq into the driving frame's loop local, fn__8270's chunk loop driven from that frame): 64 MB EXIT 0 x3 Node 24 AND x3 Node 22; also exit 0 x3 at 48 MB; the census runs at both limits produced NO heapsnapshot — the walk never approached either limit. Frontier scale by absence. Source facts re-derived: ChunkedCons implements only IChunkedSeq (no IReduceInit); fn__8270 is the InternalReduce IChunkedSeq branch of protocols.clj. BANKED CONCLUSION: a fix must eliminate EVERY interposed frame on the seq->loop path, including protocol-dispatch thunks — merely shortening the entry chain moves nothing.

STEP 1 — INLINING ROUTE ATTEMPTED, MEASURED INEXPRESSIBLE. Design note banked before the build; the classlib lane's shadowed DefaultInliningStrategy (it lives only in the c0-classlib tree) imported and extended with a named-chain force-inline predicate (six classes), checked before the depth/once-used/complexity refusals. Bench2 build EXIT 0, severe 0, module 12,153,458 B (E7 +132,694 B / +1.1%). Gates: (a) 134 x3 both Nodes — unchanged; (c) 8/8 value-equal (the inlining that occurred is correctness-clean); (e) census 874,244 Longs = the unmoved baseline. WAT discriminator: the predicate fired exactly where targets are statically resolved — core$reduce::invokeStatic call sites fell 18 -> 1 — and below that entry the chain is structurally intact (fn__8270 still reached via its invoke@caller thunk; all chain shapes identical to E7). THE EXACT LIMITATION (measured, read in the strategy source): tryInline is consulted only with an already-resolved MethodReference; the chain's links are IFn.invoke interface calls whose impl is chosen at runtime by MethodImplCache from the argument's class (heap data, not a static type); TeaVM devirtualization can never resolve them to the named impls, so the predicate is never consulted for the links that retain — and the one resolved link changed nothing because retention lives entirely below it. Housekeeping: the extended strategy is banked as evidence (c0-leak-evidence/holder10-DefaultInliningStrategy.java) and REMOVED from fix/ — the lane pipeline is back at the E7 state; no silent inheritance of the invokeStatic/valueOf deltas.

SCOPED FALLBACK DESIGN (holder 10's, banked in the lane report): a bespoke model-optimization pass in fix/, pattern-matched to the one proven shape. Sites: clojure.core$reduce.invokeStatic (2-arity) + invokeStatic_0 (3-arity) at the CollReduce protocol call (statically resolved, proven by the 18->1 count). Rewrite: a dispatch ladder IN STOCK PROTOCOL ORDER, all tests strictly before any traversal effect — (a) coll instanceof IReduceInit -> the stock .reduce call; (b) else seq the coll into a local of THIS frame; seq instanceof IChunkedSeq -> fn__8270.invoke's program spliced INLINE at this site (locals renamed; the recur loop becomes a loop in this frame, the seq local overwritten per chunk — the loop-chunk shape transplanted into core$reduce); (c) else the original protocol call byte-identical (ASeq/LazySeq-naive, Iterable, nil, KeySeq/ValSeq, future impls). Soundness: (b)'s test is exactly InternalReduce's dispatch key (the IChunkedSeq extend-protocol branch — unique impl in protocols.clj) and runs before the loop, so dispatch-before-traversal holds; effects order is stock on every path. Cost named: IR splicing with phi/label handling is the holders 3-5 battle class; code-size ~ one fn__8270 body (~1.6 KB class) per reduce entry.

PLAN SECTION-10 ROW ADDED (coordinator's call, requested by the lane): "Reduce dispatch-ladder splice pass (C0, G0.2)" — compile-time pass in fix/, emits code only, no runtime structure; verdict Compliant (a code-shape transform; no state outside atoms is created). Banked in TEAVM-COMPILER-PLAN.md section 10 in this same bank, BEFORE the pass is built, per the charter's rule that a structure gets its row before it merges.

HOLDER 11 DISPATCHED (brief briefs/c0-leak9.md), probe-first: Step 0 = WAT-level splice of branch (b) into the E7 module's core$reduce::invokeStatic_0 (holder 7/9 method), judged by the gate row at 64 MB + census + all 8 rows value-equal on the spliced module; a splice probe that fails while loop-chunk passed localizes to mechanics vs shape — stop and return that distinction. Step 1 = the pass on both arities, design note first. Gates (a)-(e) plus (f) ladder-branch equivalence probes (IReduceInit vector via (a), list via (c), nil, small chunked seq via (b) — values equal to stock) and (g) code-size delta in bytes.

## Bank 48 — 2026-11-10 23:43 ET — Operator ruling: G0.1 PROVISIONAL-PASS on the ballpark baseline; G0.1 no longer gates C0; G0.8 provisional row recorded

Operator ruling 23:36 ET: stop letting G0.1 hold the campaign. G0.1 is PROVISIONAL-PASS on a ballpark from existing runs and no longer gates C0. The formal three-quiet-session CI close is refinement only and does not re-open G0.1 as a C0 blocker.

Baseline: bench2 geomean 5.06× (5.01–5.17 across #397 s1/s2), hp geomean 3.76× (#397 s1, 32 rows). Worst rows: fib-25 ~27.8×, fib-boxed-30 ~27.1×, reduce-map-range-1e6 ~13.2×. Sources: lane-m/teavm-g01-vm4c @ a27c4f0b and grok-mailbox RESULTs #397/#419/#422/#437. #438 smoke 12/12 PASS, sessions pending (refinement only). The per-row table and take list are banked at docs/clojure-runtime/multi-bodied/teavm-compiler/campaign/g01-ballpark.md (this commit).

Plan updates in this bank: TEAVM-COMPILER-PLAN.md C0 G0.1 gate marked PROVISIONAL-PASS; §6.0 C0 / G0.8 scoreboard row recorded as provisional with the same numbers. C0 checkpoint is now gated by remaining open C0 work: G0.2 (leak, holder 11). G0.10 is already COMPLETE at 12/12 (banks 45–46); the measure lane is closed.

## Bank 49 — 2026-11-11 00:07 ET — C1 started on lane-m/teavm-c1: owned 0.14.1 fork, inlining pin tested

C0 remains open only on G0.2 (`lane-m/teavm-c0-leak`, not touched). This lane's tree is `lane-m/teavm-c1`, branched from `39854a19`.

Re-derived, not assumed: git tag `0.14.1` (`1b7e2445`) is a `0.15.0-SNAPSHOT` tree and is not the jar lineage. Published teavm-core/classlib/tooling/interop 0.14.1 sources match git tag `0.14.0` (`114b2dc3`) except `Renderer.java` and `TThread.java` (core 1176 same / 1 diff, classlib 1052 / 1, tooling 31 / 0, interop 29 / 0). The fork at `multi-bodied/teavm/fork` is that base, version `0.14.1-c1`, with all 25 `fix/` shadows absorbed. One allowed difference: `WasmGCClassGenerator` spells `ObjectIntHashMap` in the fork and `org.teavm.hppc.ObjectIntHashMap` in the shadow (relocated jar vs source classpath). `build.sh` is unchanged.

Tests, this box (JDK 21.0.12.1, Node v22.23.4, Gradle 9.3.1): `fork-absorb.sh` 25/25; `:core:test --tests BoxingValueOfInliningTest` 4/4 plus `:classlib:compileJava` and `:tools:core:compileJava` BUILD SUCCESSFUL; `fork-hello.sh` wasm-gc Hello, no `-p`, 79 classes / 868 methods / 1.093 s / 34948 bytes, Node printed the 92-character line once (the absorbed println fix is on that path). The CLI shadow jar is not the run classpath: its merged TeaVMPlugin service list is only `JCLPlugin` (measured; `MetadataRegistration` unregistered). Lane report: `teavm-compiler/campaign/c1.md`.

G1.1 not run. No §10 row (no new VM structure). Next: point `build.sh` at the fork jars and run G1.1, then G1.5 (`try_table`).

## Bank 50 — 2026-11-11 00:29 ET — C1: build.sh uses fork jars; G1.1 PASS; G1.5 partial

`build.sh` loads TeaVM from the per-module relocated jars (`multi-bodied/teavm/fork-classpath.sh`). `fix/` is not recompiled on top. The CLI shadow jar is not on the classpath. `:relocateJar` is required; `:jar` leaves the relocated jar stale.

try_table is emitted in `WasmBinaryRenderingVisitor` (expression IR). Upstream `dde0efe` does not apply here. A GC-reference `try_table` block type traps in V8 at the instruction; the renderer emits an empty block type in that case. No §10 row.

G1.1 PASS. Two clean gradle rebuilds and two `RECORD_ARGS="0 none" HEAP=3g FORK_REBUILD=1 bash multi-bodied/teavm/build.sh … bench2 …`. Both `classes.wasm` sha256 `8db27f2c140ac2728bf3b73083d4cac5acb8205ffb38320f7c204ba130c66f93` (14,256,314 bytes). `node … 0 none` prints `BENCH2 DONE`. Not a timed scoreboard.

G1.5: `wasm-tools print | grep -cE '^\s*try\b'` → 0, 536 `try_table`. Node 22 runs (`fib-25` value 3001000). Node 24.11.1 default fails (`Invalid opcode 0x1f`, flag `--experimental-wasm-exnref` defaults off); with that flag the same value. wasmtime 50.0.1 with `-W gc -W function-references -W exceptions` fails `unknown import: env::memory`. wasmtime 29 has no exceptions proposal. G1.5 is not passed.

G1.12 measured on that wasm: `runtime.heap.Heap` 178, `teavmMemory` 4. Not passed. Next: Node 24 default / wasmtime host for G1.5, then delete the memory-0 allocator (G1.12).

## Bank 51 — 2026-11-11 00:52 ET — C1: memory-0 allocator deleted; G1.12 PASS; G1.5 Node PASS; bench2 wasmtime compile OOM

Bank numbers on this branch stay as written. They collide with teavm-coord's bank 49 on the campaign tip; renumber at merge time.

The wasm-gc image no longer links `runtime.heap.Heap` or imports `teavmMemory`. `WasmGCDependencies.contributeBuffers` does not link `Heap.init`. `WasmGCTarget.adjustModuleMemory` sizes `env.memory` from the data segments only (at least one page). `TByteBuffer.allocateDirect` on wasm-gc calls `allocate` (a GC byte array). `TByteBufferNative.release` does not call `Heap.release` on wasm-gc. The wasm-gc branches in `jso/impl/JS.java` no longer copy through `WasmBufferUtil`. `Heap.java` stays in the tree for the C backend. No new VM structure. No §10 row.

Host: `multi-bodied/teavm/host/wasmtime_host.c` (wasmtime 50.0.1 C API). It defines `env.memory` and the `teavmJso` / `wasm:js-string` / `teavm` / `teavmConsole` / `teavmDate` / `teavmMath` imports, then calls the `main` externref global. The Python embedder cannot: a GC `anyref` is `wasmtime_valkind_t` 7, and the Python trampoline aborts on it. That file is not in the tree.

Two `build.sh` runs on these jars (not a second pair of gradle cleans), `RECORD_ARGS="0 none" HEAP=3g`, no `FORK_REBUILD`:

`bash multi-bodied/teavm/build.sh /tmp/g15-w bench2 /tmp/g15-out multi-bodied/teavm/bench/src`

`bash multi-bodied/teavm/build.sh /tmp/g15b-w bench2 /tmp/g15b-out multi-bodied/teavm/bench/src`

Both `classes.wasm` 14,249,902 bytes, sha256 `bb3e3e6534df409e49fa21a08225806bb5b281981b03d3be9f645ce366e1be44`, `cmp` identical. TeaVM severe 0, 3896 classes, BUILD-MS 20602 and 20838. The bank 50 hash `8db27f2c…` is the image from before this deletion.

G1.12 PASS. On `/tmp/g15-print.txt` from `wasm-tools print /tmp/g15-out/classes.wasm` (wasm-tools 1.235.0):

- `grep -c 'runtime.heap.Heap'` → 0
- `grep -c teavmMemory` → 0
- `grep -c '^\s*try\b'` → 0
- `try_table` count 536

`grep -c` exits 1 when the count is 0.

G1.5 Node PASS on that wasm. `fib-25` value `3001000` (`75025 × 40`). Times are this shared box, not a scoreboard.

- Node v22.23.4, no flag: `node /tmp/g15-out/run-gc.js /tmp/g15-out/classes.wasm 1 fib-25 0` → `ROW fib-25 492.65 3001000`
- Node v24.11.1, no flag: `CompileError: … Invalid opcode 0x1f (enable with --experimental-wasm-exnref)`. Host note: the flag defaults off.
- Node v24.11.1 `--experimental-wasm-exnref`: `ROW fib-25 433.87 3001000`
- Node v26.13.0, no flag: `ROW fib-25 363.83 3001000`

wasmtime 50.0.1 C host, small module built with these jars: `TryHello` prints `caught-ok` (a thrown `IllegalStateException` caught through `try_table`). `TryOk` prints `n=2`.

bench2 on wasmtime did not run. One compile, not retried:

`LD_LIBRARY_PATH=/tmp/c1-tools/wasmtime-v50.0.1-x86_64-linux-c-api/lib /tmp/c1-tools/wasmtime_host /tmp/g15-out/classes.wasm 1 fib-25 0`

Exit 137. dmesg: `Memory cgroup out of memory: Killed process (wasmtime_host) total-vm:16805028kB, anon-rss:15270716kB`, `oom-kill:constraint=CONSTRAINT_MEMCG`. The cgroup is about 15 GB. The process died inside `wasmtime_module_new`, before `main`. G1.9 is the same blocker.

G1.11 not passed. The image's imports are 50 functions plus `env.memory`. `teavmMemory` is gone. `teavmMath` (`exp`, `log`, `ceil`, `sqrt`, `pow`, `random`) is still computation sitting in an import. That is the next C1 item.

Static gates, this box, GitHub Actions not waited on (account billing). `python3 scripts/check-dangling-imports` → `OK: 0 files with a dangling relative import (390 scanned)`. From `vs/`, after installing wasmtime 45.0.1 and wabt 1.0.39 on `PATH`: `bash scripts/gate-battery`. PASS 1, 2, 3, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15. FAIL 4 `js-census --check` (43 `other` files; 8 of those paths are already on `39854a19`, the rest are upstream JS under `multi-bodied/teavm/fork/`). FAIL 10 `check-core-minimal`: `(println "hi")` linked size 290,404 B over the bound 272,722 B. That link is under `vs/` and this commit does not touch it. RESULT RED.

## Bank 52 — 2026-11-11 01:10 ET — C1: gate reds are on the base; teavmMath is in the module

Both gate-battery failures also fail on `39854a19`, run from a detached worktree with wasmtime 45.0.1 on `PATH`. `vs/` is identical between that commit and `e1ce16f50d` (`git diff --stat 39854a19 e1ce16f50d -- vs/` is empty). Not fixed here: they are not new.

- `bash scripts/js-census --check` on `39854a19` → exit 1, `refusals=8`. Same summary shape as this branch's 43. The 35 extra refusals on this branch are upstream `.js` under `multi-bodied/teavm/fork/`. Category `other` cannot be allowlisted, and removing only the fork files would leave the base's 8, so the gate would stay red.
- `bash scripts/check-core-minimal src/vs/kernel/wasm` on `39854a19` → exit 1, `CORE-MINIMAL LINK FAIL: (println "hi") linked over the core — 290,404 B (bound 272,722 B)`, core 3,064,731 B, 8,576 functions. Same bytes as the run on this branch.

G1.11. Wasm-gc `Math` no longer imports `teavmMath`. The bodies are `TWasmGcMath` (the classlib renamer strips one leading character, so the source name has to start with `T`). `StringInternPool.Entry` holds the string in a field. The weak-ref intrinsic that imported `teavm.createStringWeakRef` and `teavm.stringDeref` is not registered. No new VM structure. No §10 row. The RNG state is the classlib static the host `Math.random` already was.

`MathHello` on these jars, JVM then Node v22.23.4 then the wasmtime C host: `sqrt(2)`, `exp(1)`, `log(10)`, `ceil(1.2)`, `floor(-1.2)`, `pow(2,10)` agree (last printed digit of `sqrt(2)` / `exp(1)` / `log(10)` is 1 ulp). `"ab".intern() == "ab".intern()` is true on all three. Checked on the JVM against `java.lang.Math` before it was copied in: sqrt/ceil/floor within 2 ulps, exp within 3, log within 4, pow within 8, sin/cos/atan within 400 ulps on [-12, 12].

One `build.sh` (not a second identity run):

`RECORD_ARGS="0 none" HEAP=3g bash multi-bodied/teavm/build.sh /tmp/g111-w bench2 /tmp/g111-out multi-bodied/teavm/bench/src`

sha256 `ad84632f125bde3f578d6cf354861c7ef167c01c5aa3b7858fbe52d64284cdf8`, 14,270,215 bytes, severe 0. `wasm-tools print` then `grep -c`: `runtime.heap.Heap` 0, `teavmMemory` 0, `teavmMath` 0, `^\s*try\b` 0. `node …/run-gc.js …/classes.wasm 1 fib-25 0` → `ROW fib-25 506.42 3001000`.

Import census (`wasm-tools dump`, import section): 42 functions + `env` `memory`. No `teavmMath`, no `createStringWeakRef`, no `stringDeref`. What remains is host surface: `env.memory` (data segments), `teavmConsole` putchar (bytes out), `teavmDate` `currentTimeMillis` and `dateToString` (clock and the host's local-zone calendar), `teavm` `decorateException` and `takeStackTrace` (host stack), `teavmAsync` `offer`, `teavmJso` (28, the host object model), `wasm:js-string` (7, the string capability §3.14 keeps for Node). G1.11 PASS on that classification.

bench2 was not compiled with wasmtime again. `multi-bodied/teavm/jobs/g19-wasmtime.sh` builds the image and the C host and runs bench2. It prints `df -h /` and `free -g` and refuses when `MemAvailable` is under 20 GiB or `/` has under 4 GiB free. Run here: MemAvailable 15,522,884 kB, exit 3, the compile did not start. On `MathHello` (64,288 bytes) the host's peak RSS was 50,080 kB default, 38,368 kB with `WASMTIME_PARALLEL=0`, 70,020 kB with `WASMTIME_OPT=none`, 52,032 kB with `WASMTIME_POOLING=1`. The killed bench2 compile was the default. Pooling was already off. Whether parallel-off changes that 15.3 GiB is unmeasured.

Next: G1.9 on a venue that passes the script's memory check, then G1.7.

## Bank 53 — 2026-11-11 01:18 ET — C1: parallel-off bench2 compile hit the 13 GiB cap; teavm@initializer is 1.17 MB

One attempt. Not the uncapped default compile. systemd is not pid 1 here, so the cap is `prlimit --as`, not `systemd-run`.

```
WASMTIME_PARALLEL=0 G19_AS_CAP=13958643712 G19_WORK=/tmp/g19-w G19_OUT=/tmp/g19-out \
  bash multi-bodied/teavm/jobs/g19-wasmtime.sh 1
```

`WASMTIME_OPT` unset, which is Cranelift speed. The script printed `WASMTIME_OPT=speed`. Image sha256 `ad84632f125bde3f578d6cf354861c7ef167c01c5aa3b7858fbe52d64284cdf8`, 14,270,215 bytes, same as the G1.11 build. MemAvailable at start 15,527,260 kB. Disk 243G free.

The host died inside `wasmtime_module_new`. Peak `VmHWM` 12,874,488 kB. Peak `VmPeak` 13,607,140 kB. Then `memory allocation of 139280 bytes failed`, exit 134. No bench row ran. The VM came back: MemAvailable 15,502,680 kB after the process exited. Parallel-off is not the host default. G1.9 is not passed.

Function bodies, from the code section (not a second compile). 97,732 functions, 6,030,778 bytes of bodies. The largest is `teavm@initializer`, func 97771, 1,172,181 bytes. Next: `teavm@initReflection_2` 82,803, then two more `initReflection` copies at 81,347, then `clojure.core__init::load` 52,515. One function is about 20× the next and about a fifth of all code bytes. That function is the start function `WasmGCModuleGenerator` fills from every initializer contributor (`WasmGCClassGenerator.contributeToInitializer` appends the static-field init statements into the one body). Splitting that body at the producer is the compile-memory fix. Not done in this bank.

G1.7 not opened. It is the Route 2 Phase-0 exchange with TeaVM bodies in place of JavaBox (bank 19 was 8/8 on JavaBox; the harness is `multi-bodied/route2-javabox/`). JavaBox stays deleted.

## Bank 54 — 2026-11-11 01:33 ET — C1: initializer split; bodies under 64 KB; capped compile RSS 10.3 GiB; main traps

`WasmFunctionBodySplitter` chunks a function body in statement order into callees. `teavm@initializer` is split after every contributor has appended, so static-init order is the call order. `ReflectionMetadataGenerator` splits each `teavm@initReflection` the same way. `WasmBinaryRenderer` throws if any encoded body exceeds 65,536 bytes. `WasmFunctionBodyLimitTest` is 2/2 (`:core:test --tests org.teavm.backend.wasm.render.WasmFunctionBodyLimitTest`).

`RECORD_ARGS="0 none" HEAP=3g bash multi-bodied/teavm/build.sh /tmp/g19b-w bench2 /tmp/g19b-out multi-bodied/teavm/bench/src`

sha256 `37b1a6664abe656a77301cb2b79a0d5d8cf81d1103c2998b8438177ea4952e7a`, 14,294,445 bytes, severe 0. Code section: 98,320 functions, max body 52,515 bytes, none over 65,536. The render check passed, which is that ceiling.

Node fib-25 value unchanged at `3001000`:

- `node /tmp/g19b-out/run-gc.js /tmp/g19b-out/classes.wasm 1 fib-25 0` (v22.23.4) → `ROW fib-25 515.65 3001000`
- `/tmp/c1-tools/node-v26.13.0-linux-x64/bin/node … 1 fib-25 0` (v26.13.0) → `ROW fib-25 358.89 3001000`

Node full bench, one rep, same wasm: eight rows and `BENCH2 DONE` (reduce 1500001500000, vector 4000000, hash-map 200000, fib 3001000, str 4711112, sort 0, filter 8000000, atom 20000000).

Capped wasmtime, two configurations, not a repeat of the 15.3 GiB default compile.

1. `WASMTIME_PARALLEL=0 prlimit --as=13958643712 -- /tmp/c1-tools/wasmtime_host /tmp/g19b-out/classes.wasm 1` with the default 4 GiB memory reservation. `VmHWM` 10,291,392 kB, `VmPeak` 10,668,332 kB, then `memory: mmap failed to reserve 0x104000000 bytes`. Compile got past the old initializer wall. The 4 GiB reservation does not fit in the remaining address space.

2. Host sets `memory_reservation` to 16 MiB and `memory_may_move`. One run, same cap, `WASMTIME_PARALLEL=0`. `VmHWM` 10,336,828 kB, `VmPeak` 11,789,224 kB. Main was called and trapped: `main trap: thrown Wasm exception` at `clojure.lang.RestFn::applyTo`. No `ROW` line. Not retried. G1.9 not passed. The same wasm's Node run printed every row, so the trap is the host, not the split.

G1.7 not opened. `multi-bodied/route2-javabox/` is not in this tree. What is here is `multi-bodied/probe/route2/` (`run-route2.sh`, `body.clj`). JavaBox stays deleted.

## Bank 55 — 2026-11-11 02:22 ET — C1: JSBody host matches Node; G1.9 values; opt none vs speed

The trap was the host. `createFunctionN` is Node's `new Function(paramNames..., body)`. The host had stored that function, then tried to call the script string, so `callFunction` logged the source `"return str;"` and the parameter name. It now evaluates the `return <expr>;` scripts in this image (`return str;`, `typeof … == 'undefined'`, `.toString()`, `crypto!=null`, `navigator.hardwareConcurrency`). `wrapObject` calls the export `teavm.jso.createWrapper` and caches the wrapper. `isUndefined` matches Node: `typeof === "undefined"`, and a null externref is null.

`/tmp/c1-throw/out/classes.wasm` (`Throw.java`):

- Node v22.23.4: `arg ok`, exit 0. Uncaught: `FAIL JavaError: boom-msg`, exit 1.
- This host: `arg ok`, exit 0. Uncaught: wasm exception, `message "boom-msg"`, last imports `teavm::takeStackTrace` and `teavm::decorateException`, trap at wasm function 190 (`Throw::main`), exit 1.

G1.9, one Cranelift-speed attempt. The image was not rebuilt. sha256 `37b1a6664abe656a77301cb2b79a0d5d8cf81d1103c2998b8438177ea4952e7a`.

```
WASMTIME_PARALLEL=0 prlimit --as=13958643712 -- /tmp/c1-tools/wasmtime_host /tmp/g19b-out/classes.wasm 1
```

`WASMTIME_OPT` unset. Exit 0. `VmHWM` 10,793,116 kB. `VmPeak` 12,642,212 kB. Wall 06:48:45–06:59:09 UTC. Main was entered by 06:53:48 UTC. Eight values, then `BENCH2 DONE`:

`1500001500000`, `4000000`, `200000`, `3001000`, `4711112`, `0`, `8000000`, `20000000`.

Same eight numbers as the Node full rep in bank 54. G1.9 values pass. Every printed time on this run is `0.00`. `System.nanoTime` is `performance.now() * 1e6`, and `teavmJso.global` / `unwrapDouble` were still the generic stub. Not recompiled at speed after the clock fix.

One `WASMTIME_OPT=none` attempt, same wasm, same cap, `WASMTIME_PARALLEL=0`. The host then implements `global("performance")`, `callMethod` `"now"` from `clock_gettime(CLOCK_MONOTONIC)`, and `unwrapDouble`. Exit 0. `VmHWM` 11,829,160 kB. `VmPeak` 13,278,388 kB. Wall 07:06:11–07:18:06 UTC. Timed-rep milliseconds on this box (the two warmups are not in the number):

| row | ms | value |
|---|---:|---:|
| reduce-map-range-1e6 | 5376.64 | 1500001500000 |
| vector-conj-1e6 | 18785.58 | 4000000 |
| hash-map-assoc-1e5 | 75590.77 | 200000 |
| fib-25 | 4429.48 | 3001000 |
| str-join-1e5 | 5521.80 | 4711112 |
| sort-1e5 | 24575.67 | 0 |
| lazy-filter-1e6 | 17893.96 | 8000000 |
| atom-swap-2e7 | 7355.54 | 20000000 |

Opt none peaked higher than speed (11,829,160 kB vs 10,793,116 kB). Both fit under the 13 GiB address cap. Neither is a retry of the uncapped compile.

Code section of this wasm, no extra compile. 98,320 functions, 42 function imports, 0 bodies over 65,536, max 52,515. Largest: `clojure.core__init::load` 52,515, `teavm@initializer$part413` 35,128, `teavm@initializer$part414` 19,780, `java.util.regex.AbstractCharClass$PredefinedCharacterClasses::<clinit>` 14,040, `spike.NsTable::lookup4` 13,480. No `wasmtime explore` and no per-function Cranelift timer; each would be another compile. No body is the 10 GiB. The compile memory is the compiler across those 98,320 functions.

G1.7 not opened. Plan §6 names the command as "the Route 2 Phase-0 exchange with TeaVM bodies in place of JavaBox", the condition as "8/8 checks, snapshot-join, contention exact, EVJ1 journal engaged", and the reference as "the gate STATUS bank 21 names". Bank 21 names that exchange as the next unit and does not give a harness path. Bank 19 is the 8/8 JavaBox gate: `eve/adapters/region/javabox-dev` and `multi-bodied/route2-javabox/` (`region-table.mjs`, `host.mjs`, `body.clj`), snapshot-join, contention 600/600. The plan's commit note says those files are not on this branch. They are at `9292f0e81^` (`9b5c55746620`). `multi-bodied/probe/route2/run-route2.sh` is the three-body Phase-0 (`:ldk`, `:jvm`, `:lpy`), not that exchange. No harness was added. JavaBox stays deleted.

Both bench runs printed `unhandled import teavmJso::createClass` and `teavmJso::defineStaticMethod` once each. The rows still completed. No new VM structure. No §10 row.

## Bank 56 — 2026-11-11 02:38 ET — C1: createClass and defineStaticMethod; one speed timed rep; G1.7 stops on the JavaBox device

`createClass` returns a class object (sanitized name, parent, optional constructor funcref) and `defineStaticMethod` stores `defineFunction(fn)` on it, which is what Node does (`cls[name] = defineFunction(fn, vararg)`). `getProperty` reads those statics, walking the parent. Throw.java still prints `arg ok`, and the uncaught throw still reports `message "boom-msg"`. The speed log below has no `unhandled import` line.

One Cranelift-speed timed rep, same split image, not a second image build. sha256 `37b1a6664abe656a77301cb2b79a0d5d8cf81d1103c2998b8438177ea4952e7a`.

```
WASMTIME_PARALLEL=0 prlimit --as=13958643712 -- /tmp/c1-tools/wasmtime_host /tmp/g19b-out/classes.wasm 1
```

`WASMTIME_OPT` unset. Exit 0. `VmHWM` 10,791,516 kB. `VmPeak` 12,642,232 kB. Wall 07:26:03–07:36:33 UTC. These are this box's times, one rep, two warmups not included in the number:

| row | ms | value |
|---|---:|---:|
| reduce-map-range-1e6 | 5381.02 | 1500001500000 |
| vector-conj-1e6 | 19135.40 | 4000000 |
| hash-map-assoc-1e5 | 75966.45 | 200000 |
| fib-25 | 4111.20 | 3001000 |
| str-join-1e5 | 5294.51 | 4711112 |
| sort-1e5 | 24431.15 | 0 |
| lazy-filter-1e6 | 17303.70 | 8000000 |
| atom-swap-2e7 | 7213.18 | 20000000 |

Eight values match Node. Not a scoreboard.

G1.7 stopped. The harness at `9b5c55746620` is not a body that can be pointed at the wasm-gc image. Each host imports `javabox-direct.mjs`, writes jars and `/body.edn` into that module's filesystem, feeds `clojure.main` through `jvm_stdin_write_string`, and `registerDevices` installs two character devices on that filesystem: `/dev/evemem` (positional atomic load/store into the SharedArrayBuffer) and `/dev/eve` (one request, one reply: CAS, add, exchange, wait, notify, open, force). `eve.region` in `eve/adapters/region/javabox-dev` opens those with `RandomAccessFile`, because `sun.misc.Unsafe` reaches only that JVM's own linear memory. The TeaVM wasm-gc host has no `FS.registerDevice`, no `jvm_stdin_write_string`, and no import that is that device pair. Its outs are `teavmJso`, `wasm:js-string`, and the teavm console/date/stack/async imports. That device pair is the JavaBox-only facility. The harness was not copied. JavaBox and `javabox-dev` were not restored. The region-table header (COUNT, FORCES, NEXT_SLOT, two lock words) was not touched. No §10 row. C1's gate list is not complete, so no close-out.

## Bank 57 — 2026-11-11 02:51 ET — C1: Stage A eve.region imports; contention 600/600; snapshot handshake; EVJ1 not engaged

The device pair's replacement is the `eve.region` import group (`EveRegion.java`: positional i32/i64 load/store, CAS, add, exchange, wait, notify, open, force). `ThreadUnsafeRegionReq` overwrites a 64-byte scratch and pushes the name before `open`. Both are the rows plan §10 already has. The shared buffer is the Route 2 layout (header, directory, slot table, data) in `multi-bodied/route2-teavm/region-table.mjs`. No journal was added. JavaBox and `javabox-dev` were not restored. `src/route2/body.clj` is the exchange program from `9b5c55746620`. It was not compiled: `(ns cohost.atom)` is not in this tree (the old host took `--cohost-dir`).

`RegionProbe` is the TeaVM body that uses the imports. Node, two workers, one SharedArrayBuffer, first image (95,961 bytes):

```
node multi-bodied/route2-teavm/host.mjs /tmp/region-build/out/classes.wasm /tmp/route2-teavm-snap
```

`DONE=300` twice, then `N=600`, `CONTENTION PASS N=600 of 600`. After `force`, a new buffer loaded from the snapshot: `SNAPSHOT-JOIN PASS N=600`. `EVJ1 not engaged, pending ruling`.

wasmtime, two processes, image sha256 `d4362bbe3591612113af1b82183f3054ada5ae9986098f8794b3d13b4c01e3bd` (96,260 bytes; the extra line is `DIGEST-EMPTY`):

```
WASMTIME_REGION_SNAP=/tmp/teavm-region-c /tmp/c1-tools/wasmtime_host …/classes.wasm contend 600 force
WASMTIME_REGION_LOAD=1 WASMTIME_REGION_SNAP=/tmp/teavm-region-c /tmp/c1-tools/wasmtime_host …/classes.wasm join
```

First process: `DONE=600`, `N=600`, `FORCED=1`. Second: `N=600`.

G1.7 stays open. The 8/8 cohost checks (CALL1, SERVED, digests of the program atom) did not run. EVJ1 is not engaged, pending John's ruling. Contention and snapshot-join of the counter did run.

SHA-256 in the module matches the JVM for the empty message (`e3b0c442…`) and for four zero bytes (`df3f6198…`). The hash of the little-endian bytes of 600 does not: both hosts print `1b274b83…`, the JVM prints `aafcee9c…`. Same class, so the difference is the wasm-gc run of that input, not the host. Not fixed here.

G1.18. A domain file was not mapped as a `WebAssembly.Memory`. Node constructs that memory with `initial`/`maximum`/`shared`, and this image's linear memory is the data-segment memory, not the region buffer. The cross-process path is the snapshot handshake above: the second process loaded `manifest.json` and saw the first process's CAS. That is the arm the gate allows when the map is not available.

G1.15 not passed. Bank 56's speed row `atom-swap-2e7` is 7213.18 ms, which is 36.1 ms for the 1e5-sized unit. The floor named in the plan is 1.8 ms. Not re-run.

G1.16 not closed. `AmberProbe` (sealed `Shape`, record `Box`, pattern `switch`) prints `AMBER=7` on the JVM, on Node, and on wasmtime. sha256 `1da4a767206016cd1f24275f700bd2f07c6105c71e769c3daaf4dc58d2f17fdf`, 43,283 bytes, severe 0. It was not called from `:clj`.

G1.13, G1.8, G1.14 and G1.17 were not started. G1.13 and G1.8 need `cohost.atom`, which is not in this tree. G1.14 is the §3.13 registry, not built. G1.17 is the G1.7 exchange in one process with VS. No close-out.

## Bank 58 — 2026-11-11 03:10 ET — C1: SHA-256 correction; region memory import; Amber from :clj; 8/8 blocked on the journal require

**SHA-256.** CORRECTION. There is no wasm-gc miscompile. Little-endian 600 is the bytes `58 02 00 00`, not `e8 02 00 00`. SHA-256 of `58 02 00 00` is `1b274b83023d332228c5945d9d200a096ff3c73825f520db6fbc45a569538265`, which is what both hosts printed. `Sha256Vectors` checks empty, four zero bytes, those 600 bytes, NIST `abc`, and the 448-bit vector `abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq`. JVM, Node, and wasmtime each print `SHA256-VECTORS OK`. No backend edit.

**8/8.** `cohost.atom` is vendored from `johnmn3/cohost.cljc` `release/cohost-on-eve-0932` at `78ca47fc457870139f3768e78fd4f5cbf3222d25` (`multi-bodied/route2-teavm/vendor/cohost`, pin file beside it). `route2/body.clj` was not compiled. Its hosting is `eve.atom/persistent-atom-domain`, and `eve.atom` requires `eve.journal-file` at the top of the namespace (`eve/src/eve/atom.cljc`). Compiling the body compiles the journal. Stopped. No JavaBox. EVJ1 still not engaged, pending the ruling.

**G1.18.** The renderer emits a second import, `(import "eve.region" "memory" (memory 1024 1024 shared))`, only when `-Dteavm.wasm.regionMemory=1024`. `env.memory` stays the data-segment memory. Node's handshake on that memory: `CONTENTION PASS N=600 of 600`, `SNAPSHOT-JOIN PASS N=600`. wasmtime creates it with `wasmtime_sharedmemory_new` (a plain memory is refused: `shared memories must be created through SharedMemory`). Two processes, sha256 `9431ff63590d32b9d1ecc1cea52bab8e601e41cf86c977b565ee6259537de37c`: `contend 600 force` then `WASMTIME_REGION_LOAD=1 join` prints `N=600`. The domain file is still the snapshot copy. It is not the memory's backing store. Node's `WebAssembly.Memory` is constructed with `initial`/`maximum`/`shared`.

**G1.16.** Called from `:clj` (`amber.call` → `AmberProbe/take` of `(Box. 7)`). Image sha256 `8a084c3fe1421ab760ac635f99f72ea80398063cfb60e449f9a5e05d2e97fced`, 14,247,965 bytes, severe 0. `AMBER=7` on the JVM, on Node, and on wasmtime (`WASMTIME_PARALLEL=0`, `prlimit --as=13958643712`, exit 0, `VmHWM` 10,347,292 kB).

**G1.15.** Not within the floor. Bank 56's speed row `atom-swap-2e7` is 7213.18 ms, 36.1 ms for the 1e5-sized unit, against 1.8 ms. The speed log had no unhandled host import. No hot spot was isolated without another profile of that image. Not re-run. Not fixed.

**G1.13, G1.8, G1.14, G1.17.** Not started. Each one reaches `eve.atom`, which requires `eve.journal-file`, or (G1.17) the exchange that does. The mailbox forms are `eval` of source text (`cohost.bodies` `eval-request`), which this image cannot do. Same stop as the 8/8.

`js-census --check` exit 1, `other=47` (was 43). The four new files are `route2-teavm/{region-table,eve-region-imports,host,worker}.mjs`. `check-dangling-imports` OK, 390 scanned. No close-out.

## Bank 59 — 2026-11-11 03:22 ET — C1: atom-swap profiled; mailbox forms are {:cid}/{:var}, not an interpreter

Same image as bank 56, sha256 `37b1a6664abe656a77301cb2b79a0d5d8cf81d1103c2998b8438177ea4952e7a`. Command args `1 atom-swap-2e7 0` (one timed rep, no warmup). Value `20000000` on both.

Node v22.23.4, `--cpu-prof`: `ROW atom-swap-2e7 449.46 20000000`. That is 2.25 ms per 1e5, against the 1.8 ms floor (1.25×). Of the samples in `swap!` / `inc` / `Atom` / `Numbers` / `ARef` / the bench fn (400 self-hits): `swap!` 28.8%, `ARef.notifyWatches` 20.2%, `AtomicReference.compareAndSet` 16.5%, `inc` 8.0%, `Numbers.num` 7.8%, the bench fn 7.5%, `Numbers.ops` 4.0%, `validate` 1.5%. `notifyWatches` calls `watches.count()` on every swap; the empty map takes the early return. The time is that call plus boxing in `inc`.

wasmtime, current host, `WASMTIME_PARALLEL=0`, `prlimit --as=13958643712`, guest profiler sampling every 2 ms via epoch interruption (`WASMTIME_GUEST_PROF`): `ROW atom-swap-2e7 8261.54 20000000`. That is 41.3 ms per 1e5. `VmHWM` 10,506,812 kB. The uninstrumented number on this same wasm remains bank 56's 7213.18 ms (36.1 ms per 1e5). The sampler adds the difference. `perf` is not installed and the package manager is not writable here. The guest profile's leaves are mostly `String.equals` / `String.length` under `RT.classForName` (init and any loop the epoch check lands in). That attribution is the epoch check at loop headers, not a PC sample of the swap, so it is not used as the hot-spot list. No host import sits in the Node loop. No producer change: the cost is stock `swap!` / boxed `inc` / `notifyWatches`, which V8 inlines and Cranelift does not. The plan's inline `swap!` is E6, not this row.

**Mailbox forms.** Plan §3.11: "`#?(:clj)` branches are compiled at build time and addressed by content ID. The mailbox gains `{:cid … :args}`/`{:var sym :args}` requests beside `{:form …}`. Form-text `eval` goes through T0 (C2)." C1 deliverable 8 is those `{:var}`/`{:cid}` requests, with the branches compiled at build time. G1.8 requires zero run-time `eval` calls. Research 06 §1.2(g) says the same thing as item 3 ("That needs no run-time eval") and leaves form-text `eval` to Stage 3 (item 4). `cohost.bodies` `eval-request` is the form-text path. The plan does not have a separate precompiled request table beyond `{:cid}`/`{:var}`, and it does not ask C1 to build the T0 interpreter. No interpreter was built.

## Bank 60 — 2026-11-11 09:41 ET — C1: EVJ1 engaged; Node exchange via {:cid}/{:var}; form eval is defineClass

John's ruling 2026-11-11 08:10 ET: Eve's own journal is allowed. The `:teavm` row uses `eve.journal-file` records with magic `EVJ1` (`0x45564A31`), the same `[magic i32][len i32][epoch i32][table-len i32][table][crc32 i32]` bytes as the Java adapter. The file is a host fd (`eve.journal`). No other journal format. `atom-eve-sab` no longer passes `:journal? false`.

Image sha256 `4caab8d684c6d0a19f6572036e18339dfe8ef2036c28159f190b96a4e936e9a1`, 27,447,042 bytes. `REGION_PAGES=24576` (the imported `eve.region` memory). Node v22.23.4, two workers, one shared memory.

Form-text `8/8` was run once. The serve body answered `defineClass: no runtime class definition (outer: Syntax error compiling fn* at (0:0).)`. That is `clojure.core/eval` of `(+ 40 2)` asking TeaVM to define a class at run time. Not retried. T0 is still the form path. No interpreter was built.

The exchange that passed uses `{:cid clojure.core/+ :args [40 2]}` and `{:var route2.body/call2 :args []}`. Zero run-time eval. Node:

- `EXCHANGE-8 PASS CALL1=42 CALL2={:doubled 42, :from-peer 6} SERVED=2`
- both bodies' `DIGESTS` equal: seal `{:ptr 21, :name-hash -923584863, :blocks 8, :digest 681259463}`, sha256 `[-821668389 1176385856 49801629 -289672598 -1766048422 -1554115696 2052699684 -198399388]`
- `EVJ1 ENGAGED files=1 magic=1`. `mb/prog-0001.journal` begins `45 56 4a 31`
- `CONTENTION PASS N=600 of 600`. Both bodies' sha256 `[854932403 -1182075323 -49599124 -20845644 128932258 -1158105530 934233287 876289956]`, seal digest `670966516`
- `SNAPSHOT-JOIN PASS N=600`. The joiner's sha256 is that same vector and the seal digest is `670966516`

wasmtime did not run this image. It is 27 MB. The 14 MB bench2 `wasmtime_module_new` was OOM-killed at about 15.3 GB and is not retried.

G1.13's battery evaluates source, which is the same `defineClass` failure. Not started. G1.14 and G1.17 not started. G1.15 stays banked (E6). No close-out.

## Bank 61 — 2026-11-11 10:20 ET — C1: G1.13 is T0; image size; wasmtime compile under the cap

**G1.13.** The gate text is "cohost battery from the AOT jar on the stock JVM and on the TeaVM body", 221/221. `cohost.battery` is 220 source strings evaluated in `cohost.user` (`defn`, `defmacro`, `fn`). Plan §3.11: "Form-text `eval` goes through T0 (C2)." Those forms define classes at run time. `{:cid}`/`{:var}` address vars that already exist; they do not run that battery. G1.13 depends on C2's T0. No interpreter was built.

**Why 27 MB.** Named body image sha256 `4caab8d6…`, 27,447,042 bytes. bench2 is 14,294,445 bytes. Section sizes: body code 12,517,400 (194,880 funcs) and name custom section 12,357,160; bench2 code 6,427,589 (98,320 funcs) and name section 6,484,727. Code by package, largest: `clojure.lang` 4,293 KiB (of which `AFn` `@caller` wrappers are 3,115 KiB), `teavm@initializer` 2,520 KiB, `clojure.core` 640 KiB, `eve.deftype_proto` 430 KiB, `clojure.spec` 311 KiB, `clojure.lang.Compiler` 134 KiB, `clojure.asm` 81 KiB, `cohost.adapter` 79 KiB, `cohost.atom` 58 KiB, `cohost.thread` 57 KiB, `eve.journal` is inside `eve.atom` / `eve.journal_file` (the journal adapter itself is not a top package). `@caller` stubs: body 154,085, bench2 75,168. They are vtable adapters, not unused copies.

`clojure.spec`, `clojure.main` and `clojure.core.server` are not dead. Dropping them from the init table made startup throw `Could not locate clojure/core/server__init.class`. Core's boot loads them. Precise dependency analysis (`spike.Build … false`) died in the 6g build JVM: `OutOfMemoryError: GC overhead limit exceeded`. Not retried.

Omitting the name section (`-Dteavm.spike.obfuscate=true`) produced 15,092,090 bytes, 177k–195k functions of code, severe 0. Node v22.23.4 on that image: `EXCHANGE-8 PASS`, `EVJ1 ENGAGED`, `CONTENTION PASS N=600`, `SNAPSHOT-JOIN PASS N=600`.

**wasmtime 50.0.1.** Winch does not compile this module: `wasmtime compile -C compiler=winch` on a one-struct wasm-gc module exits 1, `the wasm_function_references feature is not supported on this compiler configuration`.

Cranelift, `-O opt-level=0`, `-C parallel-compilation=n`, default copying collector, 13 GiB address cap, the 15,089,860-byte nameless module: exit 0, `VmHWM` 11,194,536 kB (10.67 GiB). `.cwasm` 800,757,168 bytes.

The same flags with `-C collector=drc` (the collector the C host actually runs; `wasmtime/config.h` has no collector setter): `memory allocation of 144 bytes failed`, `VmHWM` 12,886,676 kB (12.29 GiB), exit -6. Not retried. The copying `.cwasm` will not load in that host: `module was compiled for the copying collector but the host is configured to use the deferred reference-counting collector`. The exchange did not run on wasmtime.

**G1.14.** `defn`, `deftype`, `extend` and `defmethod` each create a class at run time. That is the `defineClass` failure. `alter-var-root` of a fn that was compiled at build time does not. The gate is the five operations together. Not run.

**G1.17.** Route 1 is one process, one memory, the TeaVM body beside VS. VS's `kernel/eve_region_*` imports are its own page allocator, not the TeaVM `eve.region` memory. Nothing in the tree instantiates both modules on one memory. Not run.

**G1.7 on Node:** `CALL1=42`, `CALL2={:doubled 42, :from-peer 6}`, `SERVED=2`, digests equal, `EVJ1 ENGAGED`, contention 600/600, snapshot-join 600. The requests were `{:cid}`/`{:var}`. Form-text `(+ 40 2)` failed once at `defineClass` and was not retried. wasmtime: not run (above).

**G1.8 on Node:** those `{:cid}`/`{:var}` requests, zero run-time `eval`, digests equal across the two bodies. wasmtime: not run.

No close-out.

## Bank 62 — 2026-11-11 11:00 ET — C1: battery classes, shared state, Route 1, copying collector

**G1.13.** The 220/221 gap is still the eduction cast, and it is load-order dependent. `clojure.core.protocols` `CollReduce` on `IReduceInit`, one-arity, is `(.reduce ^clojure.lang.IReduce coll f)`. `Eduction` is `IReduceInit` and not `IReduce`. `pref` keeps the first of two unrelated interfaces, and that order follows `Class` identity hash, which follows which classes loaded first. An AOT cohost on the classpath flips it. Stock `reduce` of `(eduction (filter odd?) [1 2 3 4 5])` returned 9 in 20 fresh JVMs. The AOT boot threw `Eduction cannot be cast to IReduce`. `cohost.boot/install-eduction-reduce!` re-extends that method: if the collection is `IReduce`, call it; otherwise reduce through the seq. After that, the AOT classes plus `(boot/make-user-ns!)` score `battery: 221/221`. The same five failures (`instance? class` and four others) happen on the committed source boot too; they are not this gap. They go away once the battery runs in the namespace `make-user-ns!` builds, which is what `cohost.run` already does.

The battery forms are evaluated at build time with `*compile-files*` true (`gen_battery_aot.clj`). Each case's classes land under `multi-bodied/route2-teavm/battery-aot/`. The case function returns that value. `run_battery_aot.clj` invokes the classes through `BatteryCall` and does not call `eval`. `battery: 221/221 from AOT classes`. None of the `case_*` class files contain `defineClass`.

The same classes, reached from `cohost.battrun`, compiled with the fork (`OPT=1`, 17.7 s, 4111 classes, severe 0) to `/tmp/bat-tv-out/classes.wasm`, 8,767,934 bytes. Node v22.23.4 and Node v26.13.0 both reject it: function 73440, `local.set` expected `(ref null 126)`, found `(ref null 2)`. Not retried. The TeaVM body is not 221/221.

**G1.14.** Two JVM threads, classes compiled with the file. Worker A `alter-var-root`s the prebuilt fn, `extend`s `String` (the protocol map), `defmethod` (the method table), and binds `->Prebuilt` (the deftype compiled with the file). The registry atom's `:epoch` goes to 1. Worker B, at its next call through those vars: `{:fn 42, :proto :from-string, :mm :from-a, :type 42, :epoch 1}`. A class created at run time is C2. Plan §3.11: "Form-text `eval` goes through T0 (C2)." C2's goal is every `fn`, `deftype`, `reify` and `eval` created at run time.

**G1.17.** `ROUTE1=1`. One shared memory, 24576 pages. `vs/src/vs/kernel/wasm/kernel.wasm` is instantiated on it and `alloc_block` returns 65664. That memory is the TeaVM `eve.region` import. The directory page is cleared after the allocation so the block at 65664 stays and the name slots are empty. Node, `/tmp/body-wt/classes.wasm`: `EXCHANGE-8 PASS`, `EVJ1 ENGAGED`, `CONTENTION PASS N=600`, `SNAPSHOT-JOIN PASS N=600`.

**wasmtime collector.** `wasmtime_config_collector_set` is `Config::collector` (`multi-bodied/teavm/host/wasmtime-c-api-collector.patch`, built as `/tmp/wasmtime-50/target/release/libwasmtime.so`, symbol `wasmtime_config_collector_set`). The host reads `WASMTIME_COLLECTOR`. One run of `/tmp/body-wt/classes.wasm` (15,092,090 bytes), Cranelift opt-level 0, parallel off, copying collector, `prlimit --as` 13 GiB: the compile fit. `VmPeak` 13,319,944 kB (12.70 GiB), `VmHWM` 11,296,896 kB. Serve printed `a READY`. The call instance then trapped: `GC heap out of memory: no capacity for allocation of 96 bytes`. Exit 1. Not retried. The address cap was not the failure. C4's O16 `@caller` folding is the plan for the 154k vtable adapters; this run's compile already fit under the cap.

## Bank 63 — 2026-11-11 11:27 ET — C1: local cast, G1.14 on TeaVM, GC heap sized

**G1.13.** Function 73440 stored `ref.null` of type 2 into local 3, typed `(ref null 126)`. `WasmGCGenerationVisitor.visit(AssignmentStatement)` accepts the rhs at the local's type, then `castToExpected` inserts `ref.cast` when the value's struct is a supertype of the local's struct. A null whose local type is i32, i64, f32, or f64 is a numeric zero, because `nullLiteral` sees that type. A cast on every typed `accept` trapped at function 171 (`illegal cast`). The cast stays on the variable assignment.

`NullRefMoveTest` covers a null moved from an Object local into a Box local, and a phi of null and a Box. `./gradlew :core:test --offline` did not run: `org.nodejs:node:18.17.1` is not in the Gradle cache. The battery image is the run.

`cohost.battrun`, OPT=1, the current jar, severe 0, 4111 classes, BUILD-MS 16426. `/tmp/bat-tv-out4/classes.wasm` sha256 `9e33cb3a6fd3654740e1f8f39fc675c62389f6b5d408eac57695863f416c7303`, 16,205,797 bytes, code section 7,237,373, name section 7,437,332. Node v22.23.4 and Node v26.13.0 both print `battery: 221/221 from AOT classes`.

The 16:12 UTC image (code 7,238,812, no name section, 8,769,907 bytes) also printed 221/221. It was built before `accept` received the local's type. Code on the current jar is 1,439 bytes smaller.

**bench2.** Code section 6,427,589 → 6,433,690 (+6,101). `/tmp/g19b-out2/classes.wasm` sha256 `fef69cd50448f5866aabe293dd2f4adf3b517301dd864663b2c7d18edcfe6eae`, 7,816,661 bytes, no name section. `OBFUSCATE=1` was set in the shell. `Build.java` calls `setObfuscated(true)`, and the renderer writes the name section only when that flag is false. The previous bench2 name section is 6,484,727 bytes (sha256 `37b1a6664abe656a77301cb2b79a0d5d8cf81d1103c2998b8438177ea4952e7a`).

**Exchange image.** `/tmp/body-wt/classes.wasm` sha256 `e4ffe42ed73bfa4eef43ddeef9dc3d8a1c815117f8754c45c514252c086f4dce`, 15,092,090 bytes, code 12,519,130. `/tmp/body-fix-out/classes.wasm` sha256 `798a80f0b33462f650f6dfd829749eafe246a04db9b4631cfe27ebb7e49beeaa`, 15,124,482 bytes, code 12,547,098 (+27,968). The added bytes are the casts and the G1.14 roles. Node on the new image: `EXCHANGE-8 PASS CALL1=42 CALL2={:doubled 42, :from-peer 6} SERVED=2`, both digests seal `681259463`, `EVJ1 ENGAGED`, `CONTENTION PASS N=600 of 600`, `SNAPSHOT-JOIN PASS N=600`.

**G1.14.** Two Node workers, `BODY_PAGES=24576`, one shared region. Worker A binds the prebuilt fn, the String protocol extension, the `:live` method, and `->G14Prebuilt`, and publishes the map on the program atom at epoch 1. Worker B reads it through `g14-seen`. Printed: `G14 PASS {:epoch 1, :type 42, :proto :from-string, :mm :from-a, :fn 42} jvm {:fn 42, :proto :from-string, :mm :from-a, :type 42, :epoch 1}`. The five fields match. Key order after the atom round-trip differs from the JVM `pr-str`.

**wasmtime GC heap.** An unset `gc_heap_reservation` copies `memory_reservation` (16 MiB). The host reads `WASMTIME_GC_HEAP` and calls `wasmtime_config_gc_heap_reservation_set` and `wasmtime_config_gc_heap_initial_size_set`. One run: `WASMTIME_GC_HEAP=536870912`, copying, opt-level none, parallel off, `prlimit --as` 13 GiB, the 15,124,482-byte module. Compile fit. `VmPeak` 13,344,192 kB, `VmHWM` 11,291,864 kB. Serve printed `a OPENED-MS= 9` and did not print READY. The call printed `b VALUE-BEFORE= {}`. Both instances trapped: `wasm trap: null reference`. Exit 1. Function 210 is `struct.get` of a null `(ref null 2)`, reached from virtual-dispatch helper 273, from function 56571 (`local.get 1; call 273`). Node runs this module through the exchange. Not retried. G1.7 and G1.8 on wasmtime did not reach `CALL1`, `CALL2`, or a digest compare.

### C1 close-out

Every gate on this list has a result. G1.15 stays the banked E6 gap.

- G1.1 PASS. Two bench2 images, sha256 `8db27f2c140ac2728bf3b73083d4cac5acb8205ffb38320f7c204ba130c66f93`.
- G1.5. `try_table` 536, bare `try` 0. Node 22 fib-25 value `3001000`. Node 24 needs `--experimental-wasm-exnref`. The wasmtime host runs the image.
- G1.7 Node PASS. `CALL1=42`, `CALL2={:doubled 42, :from-peer 6}`, `SERVED=2`, digests equal, `EVJ1 ENGAGED`, contention 600/600, snapshot-join 600. Form-text `(+ 40 2)` failed once at `defineClass` and was not retried.
- G1.7 wasmtime STOP. Null reference before READY. `VmPeak` 13,344,192 kB. One attempt, GC heap reservation and initial size 512 MiB.
- G1.8 Node PASS. The same `{:cid}`/`{:var}` requests, digests equal.
- G1.8 wasmtime STOP. The same trap. No digest compare.
- G1.9 PASS on values (bank 55). Eight numbers match the Node rep.
- G1.11 PASS. Host imports are the JS surface; computation stays in the module.
- G1.12 PASS. The memory-0 `Heap` allocator is not linked.
- G1.13 PASS. JVM `221/221`. Node v22.23.4 and Node v26.13.0 `battery: 221/221 from AOT classes`.
- G1.14 PASS. JVM and two Node workers. Five fields `{:fn 42, :proto :from-string, :mm :from-a, :type 42, :epoch 1}`.
- G1.15 E6. Node 2.25 ms per 1e5 against the 1.8 ms floor. Not reopened.
- G1.16 PASS. `AMBER=7` from `:clj` on the JVM, Node, and wasmtime.
- G1.17 PASS. `alloc_block` returns 65664. Exchange, EVJ1, contention 600/600, snapshot-join 600.
- G1.18 PASS. Snapshot handshake N=600.

## Bank 64 — 2026-11-11 11:49 ET — C1: inc's null, the offer queue, tests out of git

**Function 210.** A named rebuild (`OBFUSCATE` unset, 27,510,367 bytes) names it `java.lang.Object::getClass`. The caller chain is `clojure.lang.Numbers::ops` (340), `clojure.lang.Numbers::inc` (273), `clojure.core$inc::invoke` (56571), its `@caller` (56572), and `clojure.core$update::invokeStatic` (726). The null reference is the argument of `inc`. `update` got it from `RT.get`.

**Host.** `teavmAsync.offer` queued nothing and returned 0. Node's glue schedules the callback with `setTimeout` and runs it after start, before `main`. The host now keeps the callback and drains due callbacks after instantiate. One re-run, same settings (`WASMTIME_GC_HEAP=536870912`, copying, opt-level none, parallel off, 13 GiB, the 15,124,482-byte module): exit 1. `OPENED-MS` 4 and 3, no READY. Both trap in function 210, `wasm trap: null reference`. `VmPeak` 13,344,216 kB, `VmHWM` 11,291,216 kB. Same trap as bank 63. Stopped. G1.7 and G1.8 on wasmtime did not reach `CALL1` or a digest compare.

**NullRefMoveTest.** `teavm.localNodeJS=true` turns the node plugin's download off. Gradle used Node v22.23.4. `:tests:test --tests org.teavm.backend.wasm.gc.NullRefMoveTest`, JS/C/legacy-wasm off: 2 tests, 0 failures, 0 errors. `nullMovedFromObjectLocal` 2.016 s, `nullAndInstanceShareAPhi` 0.451 s.

**Tree.** Upstream `src/test` (514 files, 109,228 lines) and four blobs (gradle-wrapper jars, `cldr-json.zip`, `tzdata2026a.zip`) are out of git. `multi-bodied/teavm/fetch-fork-upstream.sh` restores them from tag `0.14.0`. Three tests written on this branch stay. Against `lane-m/cohost-on-eve-0931` the diff is 3,487 files, +489,181 / −12,106. The rest is the fork sources and the vendored cohost sources. `build/` stays gitignored.

## C1 close-out

G1.1 PASS. G1.5 Node 22 PASS. G1.7 Node PASS; wasmtime STOP on the `inc` null reference (`VmPeak` 13,344,216 kB). G1.8 Node PASS; wasmtime STOP on that trap. G1.9 values PASS. G1.11 PASS. G1.12 PASS. G1.13 PASS (221/221 on the JVM, Node 22, Node 26). G1.14 PASS (five fields, JVM and two Node workers). G1.15 stays E6. G1.16 PASS. G1.17 PASS. G1.18 PASS.
