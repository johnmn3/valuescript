# Execution topology — the one-thread reference model

Study banked 2026-11-09 (lane-m/multi-bodied-cohost, STATUS bank
6), on the operator's inquiry: model the multi-body design as all
within one thread, so the whole trick also works in
single-threaded environments; name every semantic delta between
that model and the multi-process deployment rather than assuming
none; price the perf exploration of co-residency.

## The reference model

A **body** is one cohost seat instance: its own runtime, its own
heap, its own cohost state (atom-layer wrappers, watches, host-held
values). Bodies share **nothing** except:

- **Eve-shared atoms** over one shared Eve domain (the region), and
- the **mailbox** (`cohost.bodies`): requests/results as Eve values
  in shared atoms.

A program reaches any body's branch through the same `#?` dispatch
in every topology — reader conditionals are source-level, and
cross-body reach is the mailbox whether the body is remote or
co-resident. The plan's deployments are **bindings of this model**,
not different designs:

| Model element | Multi-process binding | One-thread binding |
|---|---|---|
| body | OS process | isolate (instance) in one host thread |
| shared region | the domain file, mmap'd per process | one shared memory, mapped into each isolate |
| region ops | Eve's host adapters over the file | the fixed `eve.region` import group over the shared memory |
| scheduler | the OS | the embedding program's pump loop |
| wait | sleep / futex on the region | yield to the pump |
| crash domain | one body | one body for guest traps; all bodies for host faults (D-T3) |

The embedder ruling holds **per isolate exactly as per process**:
each guest is instantiated with the same one fixed table of region
ops over the shared region; no control channel. The pump is not a
control channel — it decides nothing a program means; it only
gives CPU, and it belongs to the embedding program (the top-level
body's own main loop, or the host application), not to the
embedder's region table.

## Named semantic deltas

**D-T1 — A blocking wait deadlocks the only thread (the big
one).** In the process binding, `cohost.bodies/call` sleep-polls
the replies atom while the callee progresses independently. In
one thread, any wait that does not yield — a blocking call, a
busy spin, a region wait that deschedules the thread — starves
the callee: the reply can never be produced. *Call discipline
forced:* a cross-body call is **post + ticket**; completion is
delivered by pumping; awaiting a ticket means **pumping until it
lands**, never blocking. Consequences, precisely scoped: the
mailbox **data plane is unchanged** (inbox/reply atoms, request/
reply shapes — `serve-once!` already *is* the one-thread server
primitive: one non-blocking pass). The **control plane gains a
binding**: `call` (sleep-poll await) for process seats,
`call-async` + `await` (pump await) for one-thread seats; the
program-level shape is one if programs use only the async form.
**v1 resolver lowering is topology-parameterized in its wait
discipline, not its addressing:** `#?(:lg form)` lowers to a
bodies call in both topologies; in the one-thread binding the
lowered value is a ticket the program awaits cooperatively, in
the process binding a blocking call is sound.

**D-T2 — Every wait must be a yielding wait.** D-T1 generalizes:
atom spin-waits, STM commit retry, region wait/notify — in the
one-thread binding each must yield to the pump, or the body
holding what is waited for never runs. This is a **seat
discipline**, enforceable at the region adapter: a one-thread
seat's wait registers with the pump instead of blocking.
Interleavings in one thread occur only at yield points, which is
a *subset* of the process binding's interleavings; a program
using only Eve atoms + mailbox cannot observe the difference in
values — only in timing and in contention *rates* (CAS retries
drop toward zero). What it can observe is a liveness assumption:
"a peer progresses while I compute" is true in processes, false
in one thread unless the compute yields.

**D-T3 — Crash granularity is a deployment property.** A guest
trap in one isolate (wasm) unwinds to the host's invoke site;
siblings survive if the pump isolates invokes — containment can
equal the process binding's. A **host-level fault** (native crash
in the host process, host OOM) takes **all** bodies: there are no
survivors, where the process binding loses exactly one body.
Eve's own crash machinery (dead body's atoms stay readable,
in-flight work recovered by epoch/heartbeat) is topology-blind;
what differs is whether anyone is left to read them. Programs
already cannot depend on a peer surviving (the timeout path
exists in both bindings), so value semantics are unchanged;
liveness guarantees are weaker in one thread. Named, not
smoothed.

**D-T4 — Reentrancy discipline is NOT a topology delta — it is
a mailbox discipline in both.** Body A awaits body B; B's form
calls back into A: in *either* binding, A is not serving while it
awaits, so a naive await deadlocks the callback. The fix is the
same fix D-T1 forces: **await = pump own inbox + scheduler until
the reply lands**, in both bindings; then callbacks compose
identically, depth-bounded by the program. One genuine sub-delta:
in one thread the callback executes on the caller's pump turn —
observable through host state (stack depth, scheduling order vs
other queued work), never through Eve values.

**D-T5 — Isolation holds for values, weakens for resources.**
Heap/GC isolation is by construction in both bindings (separate
instances; host-held values never leave their seat — the layer's
`:gate :host` design). Two weakenings in one thread: (a) memory
pressure couples — total footprint is the sum of isolates plus
the region, and host OOM kills all bodies (with D-T3); (b) a
body must never allocate *from* the shared region — Eve domains
are data, not heap (VS's allocator already treats embedder
windows as FOREIGN; the rule is general). One *strengthening*:
boot order. Process bodies boot in parallel and the accepted
mint-order term (bank 2) needs deterministic program order;
co-resident bodies boot in the pump's fixed order, which makes
the mint-order term easier to keep, not harder.

**D-T6 — Same-runtime co-residency has a real obstacle the
process binding gets free.** cohost's factory registry
(`install-factory!`) is a process-global singleton: two seats of
the *same* runtime in one process collide without classloader-
style isolation. The planned bodies are different runtimes, so
the planned co-residency (several wasm guests in one host) never
meets this; a same-runtime multi-body co-residency would.
Bounded and named.

**D-T7 — Clocks.** One thread shares the host's scheduler time;
processes have independent clocks. v0 already never uses a wall
clock across bodies (poll-count timeouts), so no value delta;
region wait deadlines in a one-thread seat are pump deadlines
(D-T2).

**D-T8 — Memory ordering is free in one thread.** Cross-process
coherence over mmap comes from hardware/OS; in one thread there
is one executing agent, so load/store/CAS over the shared region
are trivially coherent. No value delta — Eve's CAS discipline,
designed for the harder binding, is more than sufficient. (Perf
differs; see below.)

**What is provably NOT a delta:** the Phase-0 acceptance itself.
Digests are value-level; the same program over the same atoms
produces the same digests in either topology. Value-correctness
proofs may run in whichever topology a venue allows. The
exception is *contention coverage*: one-thread runs exercise
only yield-point interleavings, so concurrency stress proofs
(the coop rig's contention scenarios) only count in the
concurrent binding. Correctness gates are portable; stress
gates are not.

## The forcing case

Single-threaded environments are why the model matters: a
browser main thread (no workers, or no SharedArrayBuffer without
COOP/COEP), a minimal WASI host (a wasip1 command in a runtime
without the threads proposal), an embedded host. There, processes
do not exist and worker threads may not — the one-thread isolate
model is the *only* deployment. The plan's per-process deployment
is confirmed as a deployment of this model: same bodies, same
region discipline, same mailbox, same `#?` reach; only the
binding table above changes. Nothing in the model requires a
process; nothing in the process binding uses a facility the
model doesn't name.

## Perf exploration — hypotheses and priced measurement

Where co-residency should **win**:
- **W1, mailbox round-trip latency.** Process RTT pays IPC-class
  costs (mmap page coherence across processes, poll granularity).
  One-thread pays a pump quantum. *Caveat:* at v0's 50 ms poll
  discipline, both measure the polling constant, not the
  substrate — the measurement must use tight pump/poll or
  wait/notify to expose the difference. Expected: one-thread
  wins, by an amount that only matters once polling is replaced
  by notification.
- **W2, atom operations.** Once mapped, mmap *is* shared memory;
  per-op cost should be ~parity, with one-thread ahead on cache
  locality (same core touches the hot roots) and process ahead
  on nothing per-op.
- **W3, startup.** N isolates avoid N process creations and N
  runtime process boots; domain join is paid in both. Runtime
  boot dominates both (basilisp native boot measured 8m03s
  unsnapshotted — snapshots help both bindings equally).

Where it should **lose**:
- **L1, CPU parallelism across bodies = zero.** Within-body
  limits (Go/CPython) the plan already notes; one thread extends
  the limit across bodies — JVM/VS bodies lose parallelism they
  would have as processes. Contention-heavy work (the STM/ants
  shape) is process-binding work.
- **L2, head-of-line blocking.** The cooperative quantum is the
  longest non-yielding form; one body's long eval delays every
  body's replies. Latency tails suffer even when throughput is
  fine.
- **L3, duplicated heaps, coupled pressure** (D-T5). **L4, GC
  pauses serialize** instead of overlapping.

**Measurement design, cheapest first:**
- **M0 (done, this study):** the delta list; the prediction that
  value-gates are topology-portable and stress-gates are not.
- **M1 (~½ day, rides the already-filed probes):** process-
  binding baseline numbers — the banked hosting probe extended
  with a tight-poll mailbox RTT variant + atom op rates + per-
  body startup timings. (A JVM "isolates in one process" arm
  needs classloader-isolated cohost copies per D-T6 — ~1 day,
  optional, and it measures the JVM seat only.)
- **M2 (~1–2 days, rides Phase 1b/2):** the first *true*
  one-thread measurement. When the wasip1 bodies exist, the same
  embedder hosts both deployments: bodies as separate processes
  vs both guests in one embedder process under a pump. Same
  digest program + mailbox RTT both ways; numbers banked beside
  this study. Nearly free once 1b lands — and 1b is exactly
  where the one-thread binding stops being hypothetical, since
  the import-group mode already instantiates guests in a host
  process; running two guests in one host process is a scheduler
  choice, not new machinery.
- **M3 (not priced):** a browser-main-thread arm — only if a
  browser body is ever ruled in (the JVM survey banked NO-GO
  there; nothing to measure against today).

**Bottom line.** Model it as one thread: the model's semantics
are the isolate model's; the process deployment is the same
model with an OS scheduler and file binding. The price of the
model is a call discipline (async tickets + pumping awaits,
D-T1/D-T4) and honestly weaker liveness (D-T3/D-T5). The gain
is that the design has exactly one semantics, deployable from a
browser main thread to a process fleet — and the Phase-0 gates
already written prove the value-level half of that claim in
either topology.
