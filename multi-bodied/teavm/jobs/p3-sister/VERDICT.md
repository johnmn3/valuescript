# PHASE 3 — VERDICT (Lane L)

Pin: lane-m/teavm-c1, service + roles banked through 3e7570a1;
closing measurement at 3e7570a1 (narrow arm). Venue: J (job
2026-11-13/14, lanes' own scratch — no job-agent filings), node
v24.4.1, JDK 21 builds. Provenance for every number below: the logs
banked beside this file.

## What landed

1. **Sister invoke service** `cohost.teavm-sister/invoke-member`
   (route2-teavm/src/cohost/teavm_sister.clj; v1 2ab50f03, v2
   fe113fd4). One descriptor in, one Eve value out: plain values for
   representable results, `{:cohost/handle "teavm-<n>-<r>" :class
   fqcn}` otherwise. Census gate = Lane G's tier-1 set, defined once
   in the service: 17 packages + 28 clojure.lang data classes;
   outside refuses BY NAME (`cohost.teavm-sister/out-of-set:`).
   Handles: body-local atom registry, explicit `:release` or body
   death only (SIS-2; no scan/counter/arena — the counter atom is a
   mint ordinal, bodies' new-id precedent). Dead handle refuses by
   name (`stale-handle:`). Fluent receiver-returning methods mint an
   alias handle for the same object (measured; harmless, recorded).
2. **The matcher is the service's own, name-based** (v2). v1's
   Reflector route is UNSOUND in-image at this pin, measured: its
   static arms misresolve ("No matching method invokeStaticMethod
   found taking 3 args") and its instance path TRAPS the body dead
   through `Class.isAssignableFrom` on a null ClassInfo slot — the
   C3 §15 locus; a trap is not catchable, one request killed the
   sister. v2 ranks parameter types by NAME (exact / box /
   numeric-widening with explicit conversion / null→reference /
   narrowing / Object), never dereferences assignability, dedupes
   signature-identical metadata, refuses ambiguity and
   subtype-congruence-beyond-Object BY NAME. JVM miniature 37/37.
3. **body.clj roles** (22645318, 1b4af372, e38cf57d, 3e7570a1):
   `sister-serve` (process service host), `peer-falsify` (process
   falsifier client), `peer-sister` (one-thread escalation client:
   shim-registry stand-in + route/escalate; WAKE-SISTER on first
   escalation). The service is required at body load.
4. **VS-1 leg table** `vs/src/cohost/vs_legs.vs` (08d49fe5): ns
   cohost.vs-legs; `{:clj {:body :teavm :load :lazy}}`, resolution +
   the written fallthrough ruling, peer set [:vs :teavm], D-T6
   single-sister refusal. Home decision: no VS bodies port exists in
   the tree (grep-derived), so the table lands at vs/src/cohost/
   and the port joins it there.
5. **VS client** `vs/src/cohost/bodies_client.vs` (banked with this
   record): escalate! / eval-in-sister / release-handle! over the
   future VS bodies port — descriptor build, arg conversion refusal
   by name, reply mapping per S3 §3.4.
6. **VS-2 / VS-3 compiler patches** banked as exact-anchor source
   (jobs/p3-sister/vs/VS-PATCHES.md): the Tier-B reader hook at
   reader.vs `vs-cond-result`/`vs-cond-select`, the miss-path
   escalation at interop.vs `invoke*`/`construct*`. NOT applied:
   exercising a changed compiler needs a dev image from a
   whole-tree records mint (plain `vs test` uses the shipped pair);
   the mint is the named remaining step, priced in the handoff.
   The protocols are proven on the substrate (item 7).

## Closing measurement (one-pump3, narrow arm, pin 3e7570a1)

ONE-PUMP PASS (rc 0). Log: logs/one-pump3-final.log.

| row | result |
|---|---|
| exchange regression (async + callback composition) | PASS — CALL1=42, CALL2={:doubled 42,:from-peer 6}, CALLBACK={:callback 3} |
| shimmed-only lib (lib A: toUpperCase/length/max via registry) | PASS — values exact, ESCALATIONS=0 |
| sister wake | AT-ESCALATION — TURNS-BEFORE-WAKE=0, SISTER-READY absent before the wake |
| mixed lib (lib B: local call, then CRC32 chain) | wakes at escalation #1 (ESCALATED-AT=2 calls); CRC32 = named no-applicable (narrow ceiling) |
| invoke round-trips in-set (StringBuilder via handles) | {:string "abcd", :handle …} |
| census | {:packages 17, :classes 28, :live 2} |
| named refusal outside the set | Collectors → out-of-set, by name |
| release + stale | {:released …} then stale-handle by name |
| digests | EQUAL (sister phase and contention) |
| EVJ1 | ENGAGED |
| claim-wait | 0 sister / 0 peer (sister phase); contention peer=1 once (the known rare Worker-side claim retry, also in Phase 2's closing) |
| loops | LOOPS=1 (sister phase 12 pump turns; exchange 31 turns / 381 iterations) |
| contention / snapshot-join regression | PASS 600/600, digests EQUAL |

Process falsifier (two Workers, narrow, same pin): FALSIFY-SERVED
PASS 15/15, VALUES EQUAL, DIGESTS EQUAL, EVJ1 ENGAGED
(logs/falsify-narrow5.log) — STATIC-LANG 7, PARSEINT 42 (the name
matcher works in-image), HANDLES/STALE/REFUSAL as above,
ARRAYLIST/CRC32/THROWS = named no-applicable replies with the body
unharmed (Lane C's FAIL re-derived at this pin as a named boundary,
not a death).

## The widened arm — BLOCKED on Lane G, twice

- Lane G's acceptance is red in their own probe at g26
  (java.util.ArrayList methods=9 declared=0 ctors=0, measured in
  their out-g26 image): the widened supplier is not runtime-
  effective for java.util yet. My build's generator-side
  REFLECT-CENSUS (ArrayList 19/3) counts the supplier's OFFERS, not
  runtime-visible metadata.
- The widened image (their g24 inputs) BOOT-DIES for both route2
  bodies. Bisect: gate-only image boots and behaves exactly like
  narrow (the gate is innocent); supplier-only fails GENERATION
  with `java.io.ObjectStreamField was not found` at
  org.xml.sax.SAXException.<clinit> <- Pattern.compile <-
  clojure.lang.Compiler.<clinit> — the widened supplier's retention
  pulls SAXException into the boot closure, and ObjectStreamField
  is the class Lane G's stub completion provides; with the stub
  (full set) generation passes and the bodies die at boot in the
  same class-init complex (LispReader$EvalReader ->
  Constructor.newInstance -> Throwable, message unfetchable).
  SUPPLIER+STUBS (no gate): image builds (45,669,838 B) and
  BOOT-DIES identically. Conclusion: the boot death belongs to the
  widened supplier (+ its stub completions), independent of the
  GenNsTable gate. Root-causing the fork's SAX/class-init
  interaction is Lane G / fork territory. When their acceptance passes AND a widened image
  boots the route2 programme, the widened closing column is a
  re-run of falsify.mjs (EXPECT=22) + one-pump3 (P3_EXPECT=18) on
  the widened image — both harnesses are arm-parameterized.

## Phase-2 named inputs — dispositions

(a) **Selective-splitting wall — PRICE-AND-DEFER** (fork project).
    Evidence: Lane E2's measurements at jobs/p2-onethread/ —
    selective coroutine splitting inflates clojure.lang.RT.<clinit>
    to 122,379 B (OPT=2) against the fork's deliberate 65,536 B
    WasmFunctionBodyLimit; the sanctioned splitter is
    initializer-only by design; caller-closure taint over the
    35,781-method graph makes untainting impractical. DESYNC_ALL
    (the campaign's Stage-1 form, M23/VT-proven) remains the
    production form; every Phase-3 image is DESYNC_ALL. The fix
    shape, when staffed: segment-aware splitting of oversized split
    functions inside CoroutineTransformation. No Phase-3 surface
    depends on the selective form.

(b) **SAB hosting poll fiber — REPRODUCED, locus narrowed,
    price-and-defer with containment.** Reproduced at fe113fd4 on
    the stock glue: one dt=0 offer during hosting install (before
    OPENED-MS), boot turn settles, then ZERO timer lines in 75 s
    with CPU at 101–103% — a true in-fiber busy spin, not a blocking
    wait (the harness i32Wait is a real Atomics.wait and would block
    at 0%). Excluded by grep: atom_eve_sab.clj, the :teavm region
    adapter, the journal adapter, the vendor atom layer. Lead
    candidate: eve.thread's domain machinery on this seat's
    thread/jvm composition — thread_host.clj's own docstring states
    domain-region waits are :wake :poll on these seats; a domain
    watcher polling a region word with no park matches every
    observation (starts inside install! + first make-atom, exactly
    one offer). Fix shape once isolated: a park-backed wait in the
    poll path (sleep quantum or pump-registration per S2 §4.2 route
    (a)) — an Eve-side change under the marriage rule (fixes for Eve
    are made in Eve) with its own proof cycle; estimated S/M after
    isolation. CONTAINMENT (the prerequisite, discharged for the
    product shape): the VS embedding is pump-owned by construction;
    the one-pump harness's HELD-OFFERS discipline (pump owns all
    offers; the background offer is held, never resumed) contains
    the spin — both Phase-2's and this phase's closing measurements
    run green under it. The prerequisite remains open for
    stock-glue embeddings.

(c) **In-body :form-eval wall — DECIDED by measurement: route via
    the sister's booted cohost core.** bodies' eval-request :form
    leg is broken in-body at this pin for every shape tried:
    "(+ 40 2)" -> NullPointerException reply; a defn form -> NPE;
    Lane E2's qualified-call form -> CompilerException
    (defineClass: no runtime class definition). (Two protocol facts
    measured en route: a request with no :ns evals under an unbound
    *ns*; a STRING :ns traps the serving body — find-ns illegal
    cast, body death — where the JVM answers a catchable
    ClassCastException. Recorded for the bodies line.) The working
    surface is :cid/:var (already-loaded vars). Tier-B :form legs
    therefore route to cohost.boot/eval-str in the sister's booted
    seat core — proven in-body by the "cohost" role (COHOST-EVAL:
    defn-shaped fib evaluates; Lane A/F evidence). The C2
    interpreter (not present in this tree; lives on
    lane-m/teavm-c2) is the priced alternative if a form leg must
    run without booting the seat core: a port, not needed for the
    Tier-B shape decided here. bodies_client.vs' eval-in-sister
    encodes the ruling.

## Drivers

build-p3.sh (desync-only sister builds; narrow|widened arms;
WIDEN_PARTS subset bisect; Lane G tree consumed by copy with
sha256 provenance, restored on exit), falsify.mjs (process
falsifier), one-pump3.mjs (the closing harness; P3_EXPECT per arm),
mini_sister.clj (JVM miniature, 37/37). All banked beside this file.
