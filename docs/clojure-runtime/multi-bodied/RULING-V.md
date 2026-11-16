# Ruling (v) — the JVM body: BOTH routes are deliverables

Operator ruling, 2026-11-09 ~18:34 ET, on the JVM-body question
left open by JVM-BODY-SURVEY.md (bank 5, NO-GO as filed) and
re-scored by the three JavaBox probe records
(JAVABOX-NODE-PROBE.md, JAVABOX-SAB-REGION-PROBE.md,
JAVABOX-SAB-EXCHANGE-PROBE.md). Recorded by the Route 1
implementation seat; the plan of record (MULTI-BODY-PLAN.md)
points here from its dated delta section.

## The ruling, in substance verbatim

> We want both options implemented. Single shared host and
> multiple hosts sharing common memory between them.

**Both JVM-body routes are deliverables.** Neither is a
fallback for the other; the (v) question is closed as
"both", not resolved to one.

## Route 1 — single shared host (this lane's seat)

One Node host process; bodies co-resident in it. The JVM
body runs on JavaBox (OpenJDK 21 Zero → Emscripten wasm,
the deployed artifact unmodified) inside the host. The Eve
region lives in the host's shared memory (the WebAssembly
linear memory the host presets, `shared: true`): a real Eve
region for the JVM seat backed by windows in that memory,
an Eve domain opened over it, the domain file demoted to a
snapshot artifact (loaded at open, written at force/close
through the host snapshot handshake). The other bodies are
clients of the same buffer in the same process.

Evidence base (all measured, banked on this branch):
JavaBox runs under Node unmodified and boots stock Clojure
1.12.0; a shared-memory region implements Eve's region
contract across the boundary op by op; the Phase-0 exchange
shape through that region ran EXCHANGE-COHERENT (100/100
rounds both directions, three digest chains identical,
force verified both sides, ≈300–350k region ops/s).

Costs that ride with the route (measured, named in the
probe records): user threads never execute — the JVM body
is a main-thread body; waits across the boundary are
spin-polls (no JVM→host wake); persistence is
snapshot-mediated (the force point is the durability
point; host death loses unsnapshotted state); all parties
co-reside in one Node process and share one 256→512 MB
memory budget with the JVM; a second JVM can never
co-tenant the same memory — parties join as buffer
clients, not as co-tenant JVMs.

## Route 2 — multiple hosts sharing common memory (a separate seat)

Multiple host processes sharing common memory between
them: the native OpenLDK/jolt body as its own host process
over the shared Eve domain (Eve's `:clj` seat carries over
unmodified; a normal process maps the shared domain file
MAP_SHARED, the arrangement Eve is already cross-process
with today). A separate seat owns Route 2; this lane's
Route 1 seat does no Route 2 work.

## What the ruling does not change

The plan's other decisions stand: the embedder stays
minimal (a fixed table of region operations, deciding
nothing a program means); keys stay `:lg`/`:lpy` (with
`:gljr`/`:py` as aliases); v0 is one `.cljc` program over
shared atoms with the `cohost.bodies/call` mailbox library,
v1 resolver lowering is Phase 3. The Phase-0 gate stays the
digest discipline: values and seals/digests agree across
participants after writes from each side, and the mailbox
round-trip completes.

---

## CORRECTION — 2026-11-09 ~20:30 ET (operator, to the buildout lane)

The "Route 2" section above misrecorded the ruling. The operator's
words, verbatim:

> IDK why OpenLDK was brought in. I never suggested that.
>
> And now we don't know what javabox in the multi-host scenario
> looks like. That's what we cared about comparing and contrasting.
> It needs to be in wasm.
>
> And we can provide the threading. That's what cohost and eve do.

So, as ruled:

- **Both routes are JavaBox, both are wasm.** Route 1: one host
  holding the JavaBox body. Route 2: **several hosts, each holding a
  JavaBox body, sharing common memory between them.** The comparison
  the operator wants is between those two.
- **OpenLDK is not a route.** No one asked for a native JVM body. The
  OpenLDK stand-up and three-body run (STATUS banks 15–16) are
  measurements of something that was not requested; they stay in the
  record as that and are not a deliverable.
- **Threads are supplied from outside the JVM.** JavaBox's own
  `Thread.start()` not running is not a wall on the body: cohost and
  Eve provide threading (Eve's executor service over the host's
  threads; hosts are the threads).

The misreading entered at this file's first writing ("the native
OpenLDK/jolt body as its own host process") and was carried by every
seat since, the buildout lane included.
