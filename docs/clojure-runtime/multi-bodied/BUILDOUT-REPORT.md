# Multi-bodied cohost — buildout report

Buildout lane, `lane-m/multi-bodied-cohost`. Declaration of
2026-11-09 20:14 ET: **partial**. Session opened ~19:14 ET at branch
tip `7165e1f0d`. Every number below was measured in this session on
one cloud box (4 CPUs, 15 GB, Ubuntu 24.04) from fresh staging built
off the branch tip; evidence files are under `multi-bodied/evidence/`.
Detail is in STATUS.md banks 13–17.

> **Superseded in part, 2026-11-09 ~21:50 ET.** The operator corrected
> the ruling (RULING-V.md): both routes are JavaBox in wasm, and Route 2
> is several JavaBox hosts sharing common memory. The "Route 2" rows
> and section below describe an OpenLDK body nobody asked for; they are
> kept as a record of what was measured and are not a deliverable.
> Route 2 as ruled is built: gate 8 of 8, snapshot-join, contention
> exact, limits measured — STATUS banks 18 and 19, code under
> `multi-bodied/route2-javabox/` and `eve/adapters/region/javabox-dev/`.
> Not built: the cohost harness inside each JavaBox (bank 19, last
> paragraph).

## What landed

| Package | Gate | Result |
|---|---|---|
| (a) Phase 0, JVM hosting probe | calls exact, three digests equal | **PASS** |
| (a) Phase 0, two-body gate (JVM + basilisp) | values, seals, SHA-256 equal; round-trip exact | **PASS** |
| (b) Route 1, in-host run | 7 checks | **6 pass, 1 fail** |
| (b) Route 1, snapshot-join | reader equals first run | **PASS** |
| (b) Route 1, limits record | measured in place | **done** |
| (c) Route 2, native body stand-up | stock Clojure + unmodified seat on OpenLDK | **done, with one condition** |
| (c) Route 2, three-body gate | values, seals, SHA-256 equal on all three; ring exact | **PASS (two runs)** |
| (d) Phase 1a consumption | eve-letgo READY flag | **not started — trigger unmet** |

### (a) Phase 0

- **The hosting had never shared a program atom.** Its first run
  here showed three bodies with three different atoms: each body's
  mint took its name from a shared counter. Fixed in all four hosting
  variants (the name is now the body's own mint ordinal). This would
  have failed every gate in the plan, both routes included.
- **JVM hosting probe: PASS.** `CALL1= 42`,
  `CALL2= {:doubled 42, :from-peer 6}`, three equal seals and SHA-256
  digests. Evidence: `jvm-hosting-2026-11-09.txt`.
- **Two-body gate: PASS.** A JVM body and a basilisp body as
  concurrent processes over one domain, then a reader on each seat.
  Four prints agree on value, seal and SHA-256; basilisp evaluated
  the JVM's two calls. Evidence: `two-body-jvm-lpy-2026-11-09.txt`.
- **Correction to the plan:** the basilisp digest leg is not blocked.
  F-MB-LPY-ROOTDIGEST is real (re-derived here) but lives in the
  Eve-level probe's call; the gate's digest runs on basilisp today.
- **The held JVM hosting venue job cannot pass as filed.** Its runner
  wrote `deps.edn` as JSON; the Clojure CLI rejects it before any
  body starts. Fixed at the tip; when the held copy resubmits it
  will print `Invalid token: :` — that is this defect, not a new one.
- **cohost does not load on basilisp at main `a956f21`**
  (`list*` in `cohost.thread`). One-line fix pushed to
  `johnmn3/cohost.cljc` branch `claude/lucid-noether-hbkqtl`
  (`6d88ba2335f0`); the diff is also carried in
  `multi-bodied/patches/`. Every basilisp result here ran with it.

### (b) Route 1 — single shared host

One Node host, the deployed JavaBox artifact unmodified, the JVM
body and a ClojureScript participant on one shared memory.

- The JVM body boots, loads Eve, creates the domain and is ready in
  121–129 s.
- Both bodies end on the same value; seals equal; both calls exact;
  the JVM in JavaBox evaluated the participant's forms; 46 force
  handshakes answered. Evidence: `route1-gate-2026-11-09.txt`.
- **The one failing check: the participant's own SHA-256.** Eve's
  ClojureScript codec has no flat byte form, so that seat computes no
  content digest. The plan's gate ("digests equal across both
  bodies") cannot be met by a ClojureScript participant at this Eve
  pin. The host's verdict line stays FAIL.
- **Snapshot-join: PASS.** A new host and a new JVM loaded the first
  run's snapshot and read the identical value, seal and SHA-256.
  Evidence: `route1-snapshot-join-2026-11-09.txt`.
- Getting there took four fixes after the mint one: the participant's
  region had no byte view; `requiring-resolve` does not exist in
  ClojureScript; Eve's ClojureScript seat maps one disk domain at a
  time, so the mailbox's domain displaced the program's (disk atoms
  now share the program domain on this topology); the host's verdict
  parser missed `CALL1`/`CALL2`. The participant's build recipe was
  not on the branch and now is.

Limits, measured in body shape (`route1-limits-2026-11-09.txt`):

| Limit | Measurement |
|---|---|
| Threads | a started `Thread` never runs; `future` stalls; Eve's heartbeat thread dies at start |
| Durable swap | ~126–130 ms each (force handshakes on the host's 5 ms tick) |
| JVM heap | 123 MB maximum |
| Largest domain carried | 28 MB of large values; the 32 MB step fails |
| Why it fails | `OutOfMemoryError: Unable to allocate 134676544 bytes` — growing a window allocates a new one and never returns the old; shared memory was at 442.5 of 512 MB |
| ClojureScript body | one domain, so one shard: 255 atoms |

### (c) Route 2 — multiple hosts, common memory

- OpenLDK `380e542` built here (SBCL 2.6.10, ocicl 2.21.0, Temurin
  25.0.5). Stock Clojure 1.12.0 runs as an ordinary process: first
  eval in 2 m 29 s.
- **Condition: the seat must be loaded AOT-compiled.** From source it
  dies with `ClassNotFoundException eve.mem.ISyncableRegion`. Cause,
  reduced to three lines (`probe/route2/reductions/repro2.clj`):
  OpenLDK clears every SoftReference at each GC, and Clojure finds a
  class from an earlier top-level form through a SoftReference cache.
  The seat's sources are unchanged.
- **Three-body gate: PASS twice.** OpenLDK JVM + reference JVM +
  basilisp, concurrent, one domain. Run 2 was unattended from
  scratch: exits 0/0/0, 267 s; all three agree on value, seal and
  SHA-256; the mailbox ring returned `42`, `{:from-lpy 42}`, `42`.
  Evidence: `route2-three-body-run2-2026-11-09.txt`.
- Topology record: full threads, a real shared file mapping, process
  isolation, and three-way digest agreement with no block; against a
  cold start of minutes (reader 8 m 10 s vs HotSpot's 1.8 s), the AOT
  condition, and not being a wasm instance.

### Operator intent banked

`RULING-DEFAULT-FLOW.md`: the JVM body on JavaBox is the default
flow; `#?(:vs …)` reaches the VS host that hosts it; `#?(:lpy …)`
reaches basilisp. It answers the plan's open seat-key question
(`:jvm`) and re-points Phase 3.

## What remains, and what it waits on

- **Route 1's digest check.** Waits on a second in-host body that
  can compute a content digest. Under the default-flow intent that
  body is VS, not ClojureScript — the VS seat is the Cohost-in-VS
  lane's. Giving the ClojureScript codec a flat form would be an Eve
  change and was not attempted.
- **The default-flow intent itself (VS host hosting JavaBox, `:vs`
  and `:lpy` branches from the JVM body).** Not started. Two measured
  facts bear on it and are the operator's to weigh: `future`, `agent`
  and `pmap` stall silently on the default body, and the domain
  ceiling is 28 MB as built. A third is unmeasured: JavaBox needs 98
  Emscripten imports, so a VS host under wasmtime cannot instantiate
  it as it stands; a VS host under Node can.
- **Phase 0 step 3 (the four-runtime coop re-verification) and step
  4 (M1 baselines).** Not attempted this session; they wait on
  nothing but the work (the rig's installs: bb, nbb, ClojureCLR, the
  VS wasm host).
- **Phase 0 step 1 (collecting the three held venue RESULTs).** This
  box has no job store, router or ops card
  (`~/workspace/ops-board/` does not exist here), so the held jobs
  could not be read and the card was not updated. Their questions
  are answered locally above. Waits on a seat on the box that holds
  the store.
- **Phase 1a.** Waits on eve-letgo's READY flag. Read at its tip
  `37303d659` (19:46 ET): mechanisms proven, hosts.edn step B not
  landed, no flag.
- **The cohost `list*` fix on cohost main.** Not this lane's merge.
- **Route 1's durable-swap cost and window growth.** Both are
  properties of the host as built (5 ms tick; allocate-and-copy
  growth) and are the first things to change if the default flow
  runs on this route.

## Two things the coordinator should know

1. **Two other seats are still writing this branch from stale
   bases.** Whole-file writes dropped STATUS banks twice (ten
   sections between them; restored both times, appended) and
   reverted this lane's edits to `run-route2.sh` once (this lane's
   variant now lives as `run-route2-aot.sh`). The Route 2 seat's
   `run-route2.sh` at the tip again carries the JSON-deps defect.
2. **The Route 1 seat's latest finding ("CLJS HAMT leaf decode") is
   probably a phantom.** It ran a tree from before the fixes here;
   the same read passes on this seat at the tip, and two defects
   fixed here produce its symptoms. STATUS bank 17 names the
   discriminator. Not adjudicated from this seat.

## Environment, as measured (differs from the charter)

`git push` over HTTPS works on this box; every push was verified
with `git ls-remote`. No GitHub API helper was needed and no rate
limit was met. J, Grok, the Mac runner and the VM boxes were not
used: every leg ran locally.
