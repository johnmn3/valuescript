<!-- PROMOTED TO PLAN OF RECORD by the coordinator, 2026-11-09, after firsthand review of draft c1d13a77. Corrections applied at promotion: (1) STATUS bank-11 restore (Route 2's opening bank recovered into STATUS.md append-only); (2) §2.3/4b read at the strength the draft itself states — Route 1's banked proof is on the stock JVM; the in-host run is the 4b gate, not a landed fact; (3) the Route 1 seat-key question stands in §6 as an owed banked choice, with the thread measurement attached. The draft remains at IMPL-PLAN-DRAFT.md. -->

# Multi-bodied cohost — implementation plan

Lane `lane-m/multi-bodied-cohost` (private repo johnmn3/atom.broker).
This document is self-contained: a fresh lane, reading nothing
else, can execute the buildout from it. Where it summarizes a
banked record, the record is named; the record wins on any
conflict. Plan of record: `docs/clojure-runtime/MULTI-BODY-PLAN.md`
(this directory's parent); ruling (v): `RULING-V.md` in this
directory. All times America/New_York.

## 1. The problem

**What multi-bodied cohost is.** One Clojure program, many
bodies. Every body runs cohost (stock `clojure/core.clj`) on a
runtime cohost already targets — ValueScript primary, basilisk,
let-go, and a JVM body. Each body is a full cohost in its own
right: same semantics, measured against the `:jvm` reference by
cohost's existing battery. The bodies share **one Eve database**:
all bodies open the same Eve domain, so program atoms are Eve
atoms on every body, a value one body writes is readable by the
others with no marshaling (that is the shared-data-model
premise), and cross-body transactions stay Eve's own — durability,
the disk-tier STM seating, identity, and crash handling are the
ones Eve already has, not new machinery invented per body.

**Why.** cohost already targets the runtimes (banked census,
MULTI-BODY-PLAN.md: `:jvm :jolt :jank :cljs :lpy :cljw :phel
:lg`). The superseded spike plan inverted this — thin native
eval services instead of backend cohosts, three guests in one
process over one shared memory, an embedder with a control
channel — and paid for the inversion in marshaling, re-keyed
identity, a snapshot service, and no cross-body transactions.
The audited plan removes all of that: retarget what cohost
already targets, one process per body over the shared Eve
domain, dispatch as a library.

**The minimal-embedder ruling (operator's, 2026-11-09,
binding).** The embedder is minimal and decides nothing a
program means: per process, one fixed table of region
operations — the fixed `eve.region` import group (open/map,
i32/i64 load-store-CAS-add, byte copy in/out, wait/notify,
force) over a host-mapped file. No control channel, no cancel
registry, no epoch leashes, no arm reaper, no snapshot service,
no multi-guest shared memory in the embedder. TOPOLOGY.md
extends it exactly: the ruling holds per isolate as per process;
a scheduler pump is not a control channel (it gives CPU, decides
nothing a program means, and belongs to the embedding program,
not the embedder).

**Program shape.** v0 needs **no language change**: one `.cljc`
program loaded by every body, reader conditionals picking each
body's branch, bodies coordinating through shared atoms; a
cross-body call is `cohost.bodies/call` — form text + namespace
in a shared mailbox atom, an Eve value back, errors as one
ex-info at the caller. v1 (Phase 3) lowers a reader-conditional
branch for another *body* to a `cohost.bodies/call` through
cohost's resolver. Keys: `:lg` / `:lpy`, with `:gljr` / `:py`
as aliases (adopted from the plan; the operator's to overrule).

## 2. The situation — where every piece stands today

Every claim below names its bank or record. Provenance for the
lane as a whole: tree `lane-m/multi-bodied-cohost`, Eve from the
coordinator tree @ `0c365c8f`; cohost `johnmn3/cohost.cljc` main
@ `a956f21` (STATUS bank 1).

### 2.1 Proven

**Eve is cross-process today, and the Phase-0 shape passes at
the Eve level on two seats.**

- *UNVERIFIED 1 settled by prior evidence* (bank 1):
  `test/coop-atom/COOP-ATOM-REPORT.md` (2026-10-07) — a
  wasmtime-hosted VS program joins Eve's mmap disk atom as a
  full participant; round trip Node → JVM → bb → wasm ×2 PASS
  with the value asserted at every handoff; JVM + wasm
  contention PASS (3 of 3 at 5× scale). Caveat carried since
  bank 1: proven against Eve `10760f1` + patches D1–D5; the
  patch audit at current pins (bank 4) found every fix present
  in re-implemented form, nothing to re-apply — the open
  question is behavioral re-verification (Phase 0b, §4a), not
  applicability.
- *JVM seat, this lane* (bank 2): three sequential JVM
  processes over one `persistent-atom-domain` — P1 creates the
  probe atom (seal `{:ptr 13 :blocks 19 …}`) and prints its
  digest; P2 joins with seal and digest **byte-identical** to
  P1's, swaps (`:count` 41→42); P3 reads P2's write, seal/digest
  identical to P2's after-state. Digest = SHA-256 over canonical
  codec value bytes at a quiesced, epoch-checked root — the
  digest rule for all bodies, never raw slab bytes.
- *Basilisk seat, this lane* (bank 10, a correction): bank 7's
  sandbox wall (`MAP_SHARED`+`PROT_WRITE` mmap → EPERM) **does
  not stand** — it was a property of that seat's subagent
  sandbox. Two fresh local runs, three sequential basilisp
  processes over one fresh domain each: seals byte-identical
  across processes (`{:ptr 11, :blocks 16, :name-hash
  1488094359}`); the swap executed (`:count 42`,
  `:touched-by "p2"`, seal → `:ptr 20`); the third process's
  value and seal equal the second's after-state exactly. The
  `:lpy` half of UNVERIFIED 2 is settled at the Eve level
  locally (sequential processes; simultaneous contention is the
  coop rig's evidence, §4a). Tools on the PATH for the proof:
  python 3.12, basilisk 0.5.1 (immutables 0.21, pyrsistent
  0.20.0), fresh staging throughout.

**The topology is settled as a model.** TOPOLOGY.md (bank 6)
adopts the one-thread isolate model as the reference: bodies
are isolates sharing nothing but Eve atoms and the mailbox;
the multi-process and one-thread deployments are bindings of
that one model differing only in region binding, scheduler,
wait, and crash domain (§3). The Phase-0 acceptance is
provably topology-portable (digests are value-level);
contention/stress gates are not.

**The JavaBox evidence chain is complete** (the JVM-body
question, §2.4) — three probe records, verdicts in §2.4.

### 2.2 Built (banked, on this branch unless named)

- **File-domain hosting, two seats** (banks 2, 7):
  `multi-bodied/src/cohost/atom_eve_file.clj` (JVM) and
  `atom_eve_file.lpy` (basilisk) — cohost's factory contract
  (`:make-atom :make-tier-atom :frame-atom :registry-atom
  :eve-value?`) over files: a `<dir>/registry` domain plus
  sharded `prog-%04d` program domains, per-shard occupancy by a
  shared Eve counter atom (bank 2's decisions: the root enters
  through the variant's own `install!`; the mint-order term is
  accepted and named — bodies running the same program in the
  same order mint the same shared atoms). Named seat gap:
  `:lpy`'s `:net` tier is unseated (throws a named ex-info;
  Phase 0 does not use it).
- **The mailbox library** (bank 2): `multi-bodied/src/cohost/
  bodies.cljc` — `cohost.bodies/call`, `serve-once!`,
  `serve-loop!` over `:disk`-tier inbox/reply atoms; poll-count
  timeouts (no wall clock is shared between bodies); errors
  through `cohost.adapter/try-all`; unrepresentable results
  refused loudly.
- **The Phase-0 instruments** (banks 2, 7): the probe trio
  (`multi-bodied/probe/call,serve,read.clj`, `lpy_main.lpy`,
  runners) — verified byte-identical at the branch tip to the
  copies the held venue jobs were filed against (bank 9).
- **The Route 1 substrate** (Route 1 seat, since bank 11):
  `eve/adapters/region/javabox-sab/src/eve/region.clj` — a real
  Eve region over windows in a JavaBox instance's shared linear
  memory, with the window directory and the force handshake;
  **domain create and snapshot-join proven on the stock JVM
  (seal/digest identical)**. `multi-bodied/src/cohost/
  atom_eve_sab.clj` — the file-domain hosting re-seated on
  SAB regions (`install!` runs control-init, manifest wait,
  create-token pre-placement). The JVM body's two programs:
  `multi-bodied/route1/body-serve.clj` (the Phase-0 serve
  shape; prints the JVM READY line for the host) and
  `body-read.clj` (the snapshot-join leg).
- **The let-go adapter set** (lane `lane-m/eve-letgo`, read at
  its tip): evenative extensions banked and verified **purely
  additive** against the release original (i64 load/store/
  CAS/add, exchange32, bulk bytes, fd I/O, CRC-32, num-cpu,
  msync `sync!`, create-exclusive!/ensure-parent-dir!);
  wait/notify corrected to a real Linux futex on the mapping
  (+ bounded poll elsewhere) after the first user-space-
  registry design was caught as per-process and replaced
  before any proof ran on it. Region adapter (LgRegion: heap +
  MAP_SHARED), process adapter, thread adapter (goroutines;
  `{:wake :futex …}`; no binding-frame conveyance — a let-go
  host fact), journal-file adapter (EVJ1 over fd natives; the
  journal **engages** on `:lg`). hosts.edn step A landed: the
  `:lg` root set carries slab-io/protocol, coll/protocols,
  slab/heap, region/letgo, int32/portable, thread/letgo.

### 2.3 The JVM-body question and ruling (v)

As filed (bank 5, JVM-BODY-SURVEY.md): **NO-GO** — no route in
the field ran a real dynamic JVM as an ordinary WASI command
under a wasmtime-class minimal embedder. The names in the
original question were not wasm projects: jolt-openldk is a
native bridge (EPL-2.0 + GPL-3.0-CE, alpha, 0 releases);
OpenLDK is a native bytecode→Lisp JIT on SBCL (GPL-3.0 +
Classpath) claiming stock Clojure 1.12.4 from its own docs;
"hickory" does not exist as a JVM-to-wasm project (Chicory is
the reverse direction). CheerpJ 5 is the only productised
dynamic JVM in wasm — proprietary, browser/JS-only by
architecture, its virtual FS making cross-body CAS impossible
in principle. GraalVM Web Image's vendor docs say wasmtime will
not run its output. The survey priced one falsification —
JavaBox (~1 engineer-week) — and the operator's two inquiries
then ran it in hours, in three probe records:

1. **RUNS-ON-NODE** (JAVABOX-NODE-PROBE.md). The deployed
   JavaBox artifact (OpenJDK 21 Zero via Emscripten;
   `javabox-direct.wasm` 3,272,146 B, `.data` 75,595,652 B,
   `.mjs` 155,210 B), unmodified, instantiates under node
   v24.22.1 with **zero browser shims** (the glue self-detects
   Node). 99 wasm imports (98 functions + 1 memory, shared).
   Boot: runtime initialized 2.8 s, CompileServer ready
   ~12–14 s. It compiles and runs Java (`java.version=21.0.10`;
   **`maxMemory=123 MB`** — the deployed heap, not the 512 MB
   the survey recorded) and **boots stock Clojure 1.12.0 to a
   working eval**; defineClass — the survey's expected kill
   point — passes through the full Clojure bootstrap. Two
   walls, measured: **user-created Java threads silently never
   execute** (`Thread.start()` returns; runnables never run —
   flag probe `ran=000`, counter probe total exactly 0), and
   the filesystem is an in-memory image with **no host-file
   mapping**.
2. **VIABLE-WITH-NAMED-COSTS** (JAVABOX-SAB-REGION-PROBE.md).
   The artifact's memory is imported and host-created with
   `shared: true`; preset by the host (256 MB initial /
   512 MB maximum), a window inside it implements Eve's full
   region contract across the boundary: loads/stores byte-exact
   both directions, CAS coherent both directions on one word
   (Java 111→222, host observed 222, set 333, Java read 333),
   50,000 atomic adds exact with a host sampler seeing 115
   distinct intermediates, a synchronous force round-trip
   (REQ → host copies window to file + fsync → ACK) with no
   threads. A second Node worker holding the same buffer
   poll-observed the JVM's counter live (162,827 distinct
   values of a 200,000 stream, final exact). Discipline
   measured: the class library lacks the absolute-address
   volatile Unsafe overloads — all volatile/atomic access uses
   the `(null, offset)` object forms. A **second JVM in the
   same memory is dead** (instances stomp each other's layout;
   parties join as buffer clients, never co-tenant JVMs).
   Growth caveat: pre-distributed handles do not see a grow —
   grow before distribution or re-hand handles. Interpreter
   pricing: ~90–130k atomic ops/s on a pure add loop.
3. **EXCHANGE-COHERENT** (JAVABOX-SAB-EXCHANGE-PROBE.md). The
   Phase-0 exchange shape through the region: a Java region
   class driven from Clojure on the JVM, a JS worker as second
   party, versioned header + 200-byte CRC'd value block, 100
   rounds alternating direction — **100/100 exact, zero
   mismatches; the shared counter ended at exactly 100; three
   digest chains (JVM, worker, host's independent chain)
   identical (`4a0ccad393b4d2fd`) in both of two full runs**;
   the force handshake fired mid-exchange (epoch 49) and
   verified post-force from both sides. Region-op throughput
   ~300–350k ops/s (≈3 µs/op, Zero interpreter); the exchange
   ran 1,856 ms / 1,398 ms wall, bound by spin handshakes, not
   op cost. Design input banked: handshakes over the region
   must key on **monotone words** (a two-word sampled check
   deadlocked the first attempt; Eve's epoch+CRC discipline is
   monotone in exactly this way). Harness facts banked with it:
   memory grows during boot (256 → ~322 MB — host views are
   built on a fresh buffer fetch after boot); CompileServer
   units are programs with per-unit classloaders; stdin writes
   stall between 2,829 and 3,711 bytes (chunk at 2,000).

**Ruling (v) — IN, 2026-11-09 ~18:34 ET** (RULING-V.md; plan
delta in MULTI-BODY-PLAN.md): **both routes are deliverables**,
neither a fallback for the other — Route 1, a single shared
host (the JavaBox body in one Node host, its Eve region in the
shared memory); Route 2, multiple hosts sharing common memory
between them (the native OpenLDK body as its own host process
over the shared Eve domain). The costs that ride with Route 1,
measured and named: the JVM body is a main-thread body;
waits across the boundary are spin-polls (no JVM→host wake);
persistence is snapshot-mediated (the force point is the
durability point; host death loses unsnapshotted state); one
Node process and one 256→512 MB memory budget hold the JVM,
the 75.6 MB data image, and the domain — domains of several
hundred MB cannot use this shape at all.

### 2.4 In flight

- **Route 1 seat** (bank 11 + its commits since): substrate
  built (§2.2); what remains is the in-host Phase-0 run and
  the limits record — §4b.
- **Route 2 seat** (its opening bank): reconciled its route
  firsthand — the fleet's jolt on this box (v0.8.23) is a
  standalone Clojure binary, not a JVM, and cannot carry Eve's
  `:clj` seat (whose arms are JVM interop: FileChannel.map
  MAP_SHARED, VarHandle); **OpenLDK is the route**. Installs
  done at its opening bank: SBCL 2.2.9, ocicl 2.15.0, OpenLDK
  cloned, Temurin JDK 25 downloaded (the box carries JDK 21;
  the classlib OpenLDK reads is JDK 25's). The build follows;
  no further bank at the branch tip — §4c.
- **eve-letgo types line**: the baseline is **proven** (its
  STATUS 9: job4's part 1 all-green — futures/pmap truly
  parallel, deftype/record/atom/promise per contract,
  eve.net.atom loads on the step-A roots; lg-eve built
  22,892,761 B). The mechanism verdicts (part 2: R2
  cross-process CAS count exactly 2000, T1 1000 ticks / 4
  exits, J1 journal scan epoch 7 untorn) have **not run yet** —
  part 2's loads died on a let-go dialect gap in the shared
  coll adapter, now answered and fixed at that lane's tip:
  rounds 3–4 (#173/#175) measured that let-go's
  `extend-protocol` takes only one bare single-arity entry per
  method while `extend-type` takes parenthesized arities on
  nil and Object; the fix converts the multi-arity protocols
  (IIndexed, ILookup, IFn, IReduce) in `eve/adapters/coll/
  protocols` to extend-type (semantics-identical; the earlier
  duplicated-`_` theory was refuted by a fresh-tree run and
  banked there as a correction). Remaining there, in order:
  loads verify → job2 mechanism re-run → the types adapter
  (written against the Q2–Q10 dialect answers, by that lane's
  design) → **hosts.edn step B** (`:lg` += types/letgo +
  journal-file/letgo) → the READY flag → PROVE 1 (`bb test:lg`).
  Open tail items from its probes (Q3/Q7/Q9 second halves) gate
  types details, not its start.
- **lpy lane fix line** (§2.6): the root-digest discriminator
  and the BV6 acceptance ride one Mac dispatch (#71).

### 2.5 Held, and on what trigger

Three venue jobs sit **held** in the job-agent store, each
"submission to vm failed", job_id null, never reached a venue
(banks 8–10, re-verified at each): the JVM hosting probe
(filed 12:28 ET), the Phase 0b coop re-verification (12:31),
the basilisk probe (12:44). Root cause: git-over-HTTPS
credentials are dead box-wide; the router's submissions fail,
and the records **resubmit unattended** when the operator's
GitHub re-sign-in restores them. No duplicate filing — a
re-file would double-run. Bank 9 verified the filings are
still exactly what the tip's instruments specify (pins are
ancestors; the seven probe files byte-identical). On the
first RESULT: collect in full, then fire the Phase-0 gate run
(§4a). The basilisk RESULT, when it lands, is expected to
print VALUE + SEAL and die at P1's DIGEST line with the
F-MB-LPY-ROOTDIGEST signature (the filed instrument is
unguarded) — that is the known finding arriving, not a new
failure; the wall question it was filed to answer is already
answered locally (§2.1).

### 2.6 Named defects, with owners

- **F-MB-LPY-ROOTDIGEST — owner: the lpy standing lane.**
  Named in bank 10: on `:lpy`, `(eve.deftype-proto.data/
  -root-header-off v)` on a deref'd atom value throws (no
  IEveRoot for `basilisp.lang.map.PersistentMap`), including on
  freshly slab-decoded values — so the Phase-0 gate's `:lpy`
  digest comparison cannot yet be served through that call
  shape. That lane's re-derivation at its own pin (its STATUS
  addendum 7m) **confirms it reproduces**, scoped narrower
  than first filed: Eve deftype values are clean (a
  datascript DB value carries a real slab offset and live
  sio — the missing-emission shape fixed elsewhere does not
  reproduce here); the defect is in the **plain-value
  materialization path**: a plain map stored at an atom root
  derefs back as a host PersistentMap with no Eve root
  machinery, where Eve's design expects plain collections to
  be written through registered coll writers into
  EveHashMap-shaped roots. Next discriminator (that lane's):
  which registration is missing at runtime on `:lpy` — a
  registry-introspection arm rides its DISPATCH #71, and the
  fix layer is named from that evidence (host-completion load
  set vs codec registration); if an Eve-core change is
  convicted, that lane stops and reports per its routing
  terms. Until it lands: the `:lpy` digest leg is blocked;
  `:lpy` legs prove on **seals**. The Route 2 three-body gate
  (§4c) carries the same block, same handling.
- **F-LPY-NO-IFACE-EXTRAS — owner: the lpy lane; adjacent,
  not this plan's gate.** Narrowed by that lane to one shape:
  a multi-arity method on a type with no mapped interface.
  Its cause is measured (basilisp's `deftype*` takes one
  arglist vector per method form; Eve's pool emission
  preserved the Clojure multi-arity form whole) and its fix
  landed there (the emission chokepoint splits multi-arity
  pool forms per arity). Acceptance rides the same DISPATCH
  #71 session. Every production shape that lane has measured
  (the DataScript LRU/Conn family, AtomBox) is single-arity
  and already passes.

### 2.7 A note on the record itself

Route 2's opening bank was committed as a STATUS section
(commit `839c86edeb`) and is **not in the tip STATUS.md**: a
later same-file bank replaced the file from a base that
predated it, and the section now lives only in that commit.
Its substance is carried in §2.4/§4c of this plan, cited to
the commit. The executing lane should restore the section to
STATUS.md from the commit as an early housekeeping bank —
appended, not rewritten — so the lane's own record is whole
again.

## 3. The architecture

**Bodies and keys.** Each body is one cohost seat instance:
own runtime, own heap, own cohost state; bodies share nothing
except Eve-shared atoms over one shared region and the
mailbox (TOPOLOGY.md's reference model).

| body | key | runtime | region binding | state |
|---|---|---|---|---|
| VS (primary) | `:vs` | vs-eve-host (wasmtime) | domain file mapped into VS shared memory | seat is the Cohost-in-VS lane's line; the gate's third body (§4a) |
| basilisk | `:lpy` (alias `:py`) | basilisk 0.5.1 native | MAP_SHARED file domain | Eve-level sharing proven (§2.1); hosting written; digest leg blocked (§2.6) |
| let-go | `:lg` (alias `:gljr`) | let-go native (1a), wasip1 (1b) | MAP_SHARED file (1a); import group (1b) | adapter set banked; types + step B + proofs in flight (§2.4) |
| JVM, Route 2 | `:clj` | OpenLDK native process | MAP_SHARED file domain | stand-up in flight (§4c) |
| JVM, Route 1 | `:clj` seat code in a JavaBox JVM | OpenJDK 21 Zero / Emscripten, in one Node host | SAB window, snapshot file | substrate built; in-host run owed (§4b) |
| JVM, reference | `:clj` | stock JDK | MAP_SHARED file domain | Phase-0 proofs (bank 2) |

The house tag for the JVM seat is `:clj`; **no wasm-JVM tag
exists anywhere in the surveyed ecosystem, and none is
invented** (survey). Route 2's body shares `:clj` honestly —
it *is* the seat, unmodified. Route 1's body runs the same
seat code under a JVM whose threaded semantics are measured
absent (§2.3): if the executing lane finds the body's seat
key must be chosen or scoped, the choice and the semantics it
claims are banked explicitly before the gate run — never
assumed silently.

**The region contract and its two backing shapes.** One fixed
table per process/isolate: open/map, i32/i64 load-store-CAS-add,
byte copy in/out, wait/notify, force. Two backings implement
it. (1) **The domain file, MAP_SHARED** — the native seats;
Eve's cross-process model applies unchanged (identity,
durability, STM seating, crash handling); wait/notify is the
seat's futex discipline. (2) **The SAB window** (Route 1): a
window in the host-preset shared linear memory; the directory
of named windows lives in the shared memory itself, published
by the JVM body at a control offset the host learns from the
body's own output; growth re-windows (allocate + copy +
republish); **force is a handshake** — the body raises REQ,
the host copies the windows to the domain file and fsyncs,
the host sets ACK. Create/join is Eve's `create-exclusive!`
on `<base>.root`; in the SAB hosting the JVM body is the one
creator per domain and the create token is pre-placed for any
domain the host loaded from a snapshot (join, never re-init).

**The topology pair.** The process binding (bodies as OS
processes; OS scheduler; sleep/futex waits; one body per
crash) is the plan's default and the Phase-0/1a binding. The
one-thread binding (bodies as isolates in one host; the
embedding program's pump is the scheduler; waits yield) is
what Route 1 implements inside its Node host, with the other
bodies as clients of the JVM body's memory. When each
applies: shared-file durability, real parallelism, and crash
isolation → process binding; single-threaded environments
(browser main thread, minimal WASI hosts) and co-residency →
one-thread binding. The named deltas bind both (TOPOLOGY.md):
**D-T1** a blocking wait deadlocks the only thread — a
cross-body call is post + ticket, await = pump, never block;
**D-T2** every wait must be a yielding wait; **D-T3** crash
granularity is a deployment property (a host fault takes all
co-resident bodies); **D-T4** reentrancy is a mailbox
discipline in both bindings (await pumps its own inbox);
**D-T5** value isolation holds, resource isolation weakens
(one memory budget; a body never allocates from the shared
region); **D-T6** same-runtime co-residency collides on
cohost's process-global factory registry (the planned bodies
are different runtimes; never met by the plan); **D-T7**
clocks are poll-counted, never wall-shared; **D-T8** memory
ordering is free in one thread. Value-correctness gates are
topology-portable; contention gates are not.

**The mailbox discipline.** `cohost.bodies/call`: form text +
ns into the serving body's inbox atom; the server evaluates
with its own seat's semantics and writes the Eve value (or one
ex-info) to the reply atom; the caller polls by count, never
by wall clock. `serve-once!` is the one-thread server
primitive — one non-blocking pass — so the data plane is
identical in both bindings; only the await differs
(sleep-poll vs pump). All handshakes over a region key on
monotone words (§2.3's deadlock is the standing example).

**Durability per topology.** File binding: Eve's disk tier as
it stands — journaled where the seat's journal adapter exists
(EVJ1: `:jvm` java, `:lpy` python, `:lg` let-go fd natives),
root publication and epoch discipline unchanged; a dead body
is the OS's problem and its domains re-open. SAB binding:
**snapshot-mediated** — nothing reaches disk implicitly; the
force handshake is the consistency and durability point (a
snapshot taken outside a force quiesce can catch a torn
multi-word update); host-process death loses the
unsnapshotted rest; Eve's journal/CRC region discipline —
designed for a medium that can die mid-write — is unchanged
underneath.

## 4. The buildout — work packages, in execution order

Packages (a)–(d) are the live frontier and execute in this
order of gates, though (b) and (c) proceed in parallel under
their seats. (e) is the plan of record's remainder. Every
package names its inputs, steps, gate, and stop conditions.

### (a) Finish Phase 0

*Inputs:* the banked hosting variants and mailbox library
(§2.2); the probe instruments; the three held jobs (§2.5);
bank 4's 0b run plan.

*Steps:*
1. On the first held RESULT landing: collect it **in full**,
   judge it against its named checks, bank the verdict. The
   lpy RESULT's expected digest-death (§2.5) is judged against
   F-MB-LPY-ROOTDIGEST, not re-filed as a failure.
2. **The two-body gate run**: JVM + basilisk bodies through
   both seats' file-domain hosting over ONE shared domain
   file — each body computes the shared atoms' digests
   independently (the `:lpy` leg on seals until §2.6 lands),
   writes from each side, one `cohost.bodies/call` round-trip.
   Drivers are banked; this run has never executed.
3. **Phase 0b re-verification** (bank 4's plan, priced
   ~25–50 min cold on a venue): install what's missing (nbb,
   ClojureCLR, bb fleet 1.13.226 — hatch's local bb is a stale
   1.3.190 and must never win resolution), then per-scenario
   through the in-tree rig (`eve/test/coop/`): 3×
   round-trip-node-jvm-bb-wasm + 3× contention-jvm-wasm at
   scale 40, then 3× both at scale 200.
4. **M1 perf baselines** (TOPOLOGY.md, ~½ day): ride the
   hosting probe — a tight-poll mailbox RTT variant, atom op
   rates, per-body startup timings, all load-labeled (§5).
5. The **`:lpy` digest leg**: the moment the lpy lane banks
   the F-MB-LPY-ROOTDIGEST fix, re-run only the digest leg of
   step 2 (the unguarded instrument now completes) and bank
   the digest comparison.

*Gate:* step 2 — independent digests equal (seals equal on
`:lpy` until step 5), every write visible across bodies, the
mailbox round-trip returns the exact value; step 3 — `TALLY
… 3/3` lines, logs free of FAIL/ERROR; step 5 — `:lpy`
digests equal to the JVM body's.
*Stop conditions:* a digest or seal mismatch is a defect —
re-derive at the pin before any fix (§5), never tune the
instrument to pass; a corpus-level divergence in step 3 is
integrator work, not this lane's — stop and report; the
**three-body** cohost gate (with the VS body) additionally
waits on the Cohost-in-VS seat being runnable — until then
Phase 0 stands as these decomposed proofs, named as such,
never smoothed into a "pass".

### (b) Route 1 buildout — single shared host

*Inputs:* RULING-V.md; the three probe records as the region
adapter's spec; the banked substrate (§2.2: region adapter,
SAB hosting, body programs).

*Steps:*
1. **The in-host Phase-0 run.** The Node host presets the
   shared memory (256 MB initial / 512 MB maximum, shared)
   and instantiates the deployed artifact unmodified; the
   JVM body boots through `body-serve.clj` (ring-buffer stdin
   contract per the node probe; Clojure 1.12.0 from jars in
   the wasm FS), installs the SAB hosting, publishes its
   window directory, prints READY. The JS-side participant
   (Eve's CLJS seat in a worker over the same buffer) joins
   through the snapshot-join leg (`body-read.clj`). Then the
   0a program shape: deterministic mint order, writes from
   each side, `cohost.bodies/call` round-trip with the JVM
   body serving. Host views are built on a fresh buffer fetch
   after boot (memory grows during boot, §2.3); all
   synchronization on monotone words.
2. **The limits record, measured in place** (not copied from
   the probes): the thread wall in body shape (a threaded
   form stalls — named, with the body's main-thread discipline
   stated); spin-wait behavior under the exchange load; the
   force cadence's cost at the run's op rate; memory headroom
   — JVM heap (123 MB) + image (75.6 MB) + domain against the
   512 MB ceiling, with the largest domain this shape carried
   stated as a number.

*Gate:* seals **and** digests equal across the JVM body and
the JS participant at quiescence, after writes from each
side; the mailbox round-trip exact; a force mid-run verified
from both sides (snapshot file vs window state, the exchange
probe's discipline); domain create and snapshot-join both
exercised (create on a fresh domain, join from a snapshot).
*Stop conditions:* any step needing the embedder's table
widened, a second JVM in the memory, or threads in the body —
stop and report; those are ruling questions, not lane pivots
(the second is measured dead, §2.3). A digest mismatch runs
the §5 defect protocol.

### (c) Route 2 buildout — multiple hosts, common memory

*Inputs:* the Route 2 opening bank (commit `839c86edeb`,
§2.7); JVM-BODY-SURVEY.md's OpenLDK facts; the Phase-0
instruments and both file-domain hosting variants.

*Steps:*
1. **Native body stand-up.** Build OpenLDK on the box (SBCL +
   ocicl + the JDK 25 classlib — installs per the opening
   bank), stock Clojure running (OpenLDK's own claim: 1.12.4
   boots its REPL; verify firsthand, don't carry the claim),
   Eve's `:clj` seat loaded **unmodified**, the body running
   as its own ordinary process.
2. **Three-body Phase-0 run** over ONE domain file,
   concurrently-as-processes: the native JVM body, the
   reference JVM body (stock JDK — bank 2's shape), and the
   basilisk body (the bank-10-corrected seat). Per-body reads;
   a write from each body; a `cohost.bodies` mailbox
   round-trip across bodies.
3. **The topology record**: what the native body costs and
   buys against Route 1 — full threading and real MAP_SHARED
   durability and process isolation, against not being a wasm
   instance and the licensing noted in §6.

*Gate:* per-body reads agree — values + seals on all three,
digests where the seat supports them (`:lpy` by seals until
F-MB-LPY-ROOTDIGEST lands, then digests); a write from each
body visible to the other two; the mailbox round-trip exact.
*Stop conditions:* the fleet's jolt is not a fallback route
(reconciled in the opening bank — it is not a JVM); if the
`:clj` seat needs modification to load under OpenLDK, stop
and report with the diff — the route's premise is the seat
carrying over unmodified; licensing questions stop at §6,
never decided in the lane.

### (d) Phase 1a consumption — the let-go body joins

*Trigger:* eve-letgo's STATUS-EVE-LETGO.md flags the
Phase-1a consumable set READY on its hosts.edn step-B landing
(step B needs, in order: the coll loads verified, the job2
mechanism verdicts, the types adapter). The full staged
procedure is `PHASE-1A-CONSUMPTION.md` on this branch and is
executed **as written**; its spine:

1. Pin and fetch the declared set at eve-letgo's tip.
2. **Base-divergence control.** This lane's Eve is the
   coordinator tree @ `0c365c8f`; eve-letgo bases on the
   release pin `4eb6de009951`. Diff every file both trees
   carry (evenative's `region.go` first) against this tree's
   copies; eve-letgo verified its diff purely additive
   against the *release* original — the same check re-runs
   here. Any non-additive conflict stops consumption and is
   reported in both lanes' STATUS, never resolved by
   guessing.
3. Overlay the set on a consumption commit; verify hosts.edn
   parses and the `:lg` root set matches the declared set
   exactly.
4. Suite gate: build lg-eve from this tree, run `bb test:lg`.
5. Write the `:lg` seat's file-domain hosting variant
   (`cohost.atom-eve-file` for `hosts/lg.lg`), mirroring the
   JVM/basilisk variants; unseated tiers throw a named
   ex-info.
6. Join the Phase-0 program: the `:lg` body opens the same
   domain directory as the JVM body; independent digest;
   one `cohost.bodies/call` round-trip with `:lg` serving.

*Gate:* `bb test:lg` green on a tree carrying the set (if
PROVE 1 is already green on eve-letgo at the same set, cite
it — the 1a verdict still waits for a green run on a tree
carrying the set); the `:lg` digest equals the other bodies';
the round-trip exact.
*Stop conditions:* a red mechanism set (R2/T1/J1) on
eve-letgo's side is **not consumed** — a consumed red
mechanism poisons every downstream digest; a red suite here
stops consumption (reported, not worked around).

### (e) Phase 1b, 2, 3 — per the plan of record

- **1b — let-go as a wasip1 command.** Its region natives
  forward to the embedder's fixed `eve.region` import group
  (the embedder's second, fixed mode). Proof: the same
  program and digests with the let-go body swapped native →
  wasm. TOPOLOGY.md's **M2** measurement (~1–2 days) rides
  here: the same bodies as separate processes vs both guests
  in one embedder process under a pump; digest program +
  mailbox RTT both ways.
- **Phase 2 — the Python body.** CPython-WASI 3.14 +
  wasi-sdk 24, zlib, and a small static C `_everegion`
  builtin over the import group (ctypes is dead on WASI); a
  basilisk region adapter on it replacing region/ctypes;
  basilisk's cohost boot snapshotted at build time (the
  8m03s native boot is the reason; cohost already snapshots
  jank's core). Proof: basilisk native → wasm, same digests;
  the immutables pure-Python cost measured on Eve's map
  paths. No CPU parallelism inside a CPython-WASI or
  Go-wasip1 body — a plan fact, not a defect.
- **Phase 3 — resolver lowering + the demo.** v1: cohost's
  reader-conditional resolver lowers a branch for another
  body to a `cohost.bodies/call`; the lowering is
  topology-parameterized in **wait discipline, not
  addressing** (D-T1: a ticket awaited by pumping in the
  one-thread binding, a blocking call in the process
  binding). The error taxonomy lands here: trap, body
  exception, eval error → one ex-info shape. The operator's
  demo: build on `:vs`, transact from `:lg` and `:lpy` over
  the same domain, read back on `:vs`, **three independent
  digests equal**.

## 5. Standing law for the executing lane

These bind the work. The clauses marked verbatim are carried
word for word; a lane that cannot work under one stops and
reports instead of routing around it.

**Memory law (verbatim, in every brief):**
"MEMORY: atoms all the way down — state lives in atoms,
temporaries in the scope's local atom; no journals, no
liveness scans, no counters on headers, no arenas. If your
design seems to need one, stop and report instead of bolting
it on." ("Journals" here is the memory model's liveness/birth
journals — not the Eve disk-tier durability journal, on which
see the journal doctrine below.)

**Phantom-defect doctrine (verbatim):**
"DEFECTS: a defect is a measurement, not a rumor — every
defect claim, including the coordinator's list, is UNVERIFIED
until you re-derive it at the current pin (tree ancestry/grep,
tool versions on the actual PATH, a fresh-staging
reproduction, reconcile against any seat where the shape
passes), and re-derivation is your first work before any fix
is designed. A claim that dies is banked as a correction
naming the discriminator — that is a landing. No defect
report leaves your lane without its provenance line: tree,
tool versions, fresh-repro result." This lane's own record is
the worked example twice over: bank 7's basilisk wall (a
sandbox property, corrected in bank 10) and eve-letgo's
duplicated-`_` theory (refuted by a fresh-tree run, banked as
a correction on that lane).

**Install what's missing (verbatim):**
"INSTALL WHAT'S MISSING: if a tool, runtime, or host your
work needs is not installed, install it and proceed — 'not
installed' is a step, never a stop or a reason to shrink the
work. If an install genuinely fails, report the failure with
its output."

**The minimal-embedder ruling** (§1): one fixed table of
region operations per process/isolate; the embedder decides
nothing a program means. Widening the table is a ruling
question, never a lane pivot.

**Journal doctrine, where it touches the region work:** the
journal makes things faster — it is part of the fast path,
and every host must support it; a host or branch where the
journal cannot engage is broken, not an alternate
configuration. Applied here: the journal-file adapter is
part of every body's seat (the `:lg` set carries EVJ1 and its
engagement is part of §4d's consumption); a body demonstrated
without its journal engaged is a probe result, not a product
body. The SAB binding's snapshot force is a region contract
point, not a journal substitute, and is never reported as
one.

**Commit and declaration:** "commit to the branch as you go,
never only at the end." Every lane's final act is the double
declaration — its completion (or stop, or partial) written
BOTH as its final chat message AND as a committed, pushed
report file on its branch. Banking goes through the GitHub
API helper while git-over-HTTPS credentials are dead, and a
push is verified on the fetched remote ref / read-back, never
on push output. STATUS banks at least every 20 minutes while
a seat is live; the ops card
(`~/workspace/ops-board/tasks/multi-bodied-cohost.json`) is
rewritten at every step transition.

**Numbers:** every figure is load-labeled; "calm" requires a
banked load1 < 5. Performance measures the operation, not
compilation; startup is measured as the product ships
(compiled form), cold figures as medians of ≥3. A job's
exit=0 is the wrapper's exit — read the deliverable before
reporting any number. A diagnostic-level verification is
never reported as acceptance: "verified" only when the
acceptance probe that failed before runs clean after.

**Stop rules:** two failures the same way = bank the
diagnosis and move on; a blocked job never blocks the queue
behind it. Development never happens in the public repos —
all of this work lives in the private atom.broker repo.

## 6. Open decisions and owners — not the executing lane's

- **Ship and collate calls** — the operator's. Nothing in
  this plan merges to main or into a release on a lane's own
  word; the lane states the destination and waits.
- **Plan reframes** — the operator's. The audited plan, the
  topology reference model, and ruling (v) are settled;
  evidence against any of them is banked as evidence and
  surfaced, never acted on unilaterally.
- **Licensing exposure on the native route** — noted, not
  decided. OpenLDK is GPL-3.0 + Classpath; the jolt-openldk
  bridge is EPL-2.0 + GPL-3.0-CE; JavaBox's wrapper is MIT
  over OpenJDK's GPL-2.0 + Classpath. What shipping any of
  them means is the operator's call, taken with the survey's
  census in hand (JVM-BODY-SURVEY.md). The lane surfaces
  exposure; it does not rule on it.
- **The Route 1 body's seat key** — an explicit banked choice
  is owed before its gate run (§3): `:clj` claims full JVM
  semantics, and Route 1's JVM is measured without user
  threads. The lane proposes with the measurement attached;
  if the coordinator does not settle it, it goes to the
  operator as a fork, not a default.
- **The VS body** — the Cohost-in-VS lane's line, under
  another coordinator. Phase 0's three-body gate (§4a) waits
  on its seat being runnable; this lane coordinates and
  names the wait, and does not absorb the work.
- **The held jobs' trigger** — the operator's GitHub
  re-sign-in (§2.5). The lane collects; it does not re-file.
- **F-MB-LPY-ROOTDIGEST's fix** — the lpy lane's (§2.6). This
  lane consumes its landing (the §4a step-5 digest leg, the
  §4c digest comparison) and never fixes across the lane
  line.
