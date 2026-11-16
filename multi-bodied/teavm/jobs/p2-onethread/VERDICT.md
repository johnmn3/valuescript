# Phase 2 (one-thread binding) — Lane E2 closing verdict

Pin: lane-m/teavm-c1 @ 9972e904 (build + measurement). Venue: J
(sshj scratch), node v24.4.1 --experimental-wasm-exnref.
Provenance: tree johnmn3/atom.broker @ c1 9972e904; fork jars
rebuilt from the banked sources at that pin (FORK_REBUILD runs);
tool versions on the actual PATH: java 21.0.9 (build JVM), gradle
relocateJar fork build, node v24.4.1 (harness).

## What was delivered

1. **bodies.cljc API (S2 §3.2)** — found already landed by the
   other seat (c1 42bb7c0e, "Phase 2 (G5)"); re-derived at both
   current tips: c1 and 0931 carry the IDENTICAL blob 83871093
   (10,269 B) — the two copies have CONVERGED, no reconciliation
   edit was needed or made. P1 JVM miniature at
   jobs/p1-bodies-api/: FULL PASS (call legs byte-identical old vs
   new; error data byte-identical between call and await; callback
   composition — D-T4 — composes on the JVM seat).
2. **G6 port** (c1 bfaa5383): the four M23 fiber-chain fork files
   byte-transplanted from c10; StubPlugin surgical merge (only the
   H2-A keep-set hunk); Build.java merge (ASYNC print + desyncAll,
   c1's obfuscate switch kept); PinCheck transplanted; build.sh
   DESYNC_ALL arm via the spike.desyncAll property.
3. **Body programme** (route2/body.clj): sister/sister-contend
   turn roles (registration in a body-local host atom; first -main
   = boot turn, later entries = one serve turn each; the spin/tag
   loops of the process roles are not in these arms), peer-async /
   peer-contend originators; boot-once (install + mint on first
   entry only); callback leg on :var requests both hops.
4. **Build** (driver: build-sister.sh in this dir): DESYNC_ALL
   image built severe-0 (below). SELECTIVE arm blocked on a named
   fork limitation (below).
5. **One-pump harness + closing measurement** (one-pump.mjs +
   peer-worker.mjs in this dir): ONE-PUMP PASS (table below).

## P4 build-contract lines (desync image, the measurement's subject)

- image: 35,040,853 B, sha256
  9013b9268f711a5b52a2cee0fd9a23fe9f7dc31d0af114dd03a349a887aba4e9
- BUILD-MS 97,421; classes 9,041; **severe 0**; ASYNC-CLOSURE
  roots 0 async 0 reachable 35,744 (desyncAll)
- PinCheck over the AOT dir: scanned methods 13,009,
  pin-open-at-exit 6, **hits 0**, rc 0
- Validation: instantiates and runs under node v24.4.1
  --experimental-wasm-exnref (the control + measurement below);
  WebAssembly.validate = false without proposal flags (named —
  the image family's proposals exceed the bare validator).
- Two-Worker control re-derived at this pin (host.mjs
  --exchange, host-exchange3.log here): EXCHANGE-8 PASS
  (CALL1=42, CALL2={:doubled 42, :from-peer 6}, SERVED=2),
  EVJ1 ENGAGED, CONTENTION PASS 600, SNAPSHOT-JOIN PASS 600,
  control CALL1-MS=67.

## Closing measurement (one-pump.mjs, measure4.log here)

Sister on the Node main thread under one pump (loaded once,
Lane B's L1 respected); peer process-shaped in a Worker; one
shared Memory; sister image = the desync build above.

| row | result |
|---|---|
| EXCHANGE-ASYNC (cid + var via call-async/await) | **PASS** CALL1=42, CALL2={:doubled 42, :from-peer 6} |
| Callback leg (D-T4: sister calls back mid-serve, awaits; peer inside await) | **PASS** CALLBACK={:callback 3} |
| Digests at quiescence | **EQUAL** (seal + sha256 identical strings) |
| EVJ1 | **ENGAGED** files=1 magic=1 |
| CLAIM-WAIT | sister **0**; peer 1 (exchange) / 0 (contention) — a rare region-claim retry on the Worker side; the pump-thread side is 0 as S2 §4.2 requires |
| Call cost | one-pump: first call 54 ms, 27-call median 102 ms; two-Worker control: single call 67 ms. Same order — the cost is the seat's in-body serve/invoke path + poll quanta (peer pause 5 ms spin, pump cadence ~1 ms), not the topology; the pump adds no measurable tax |
| LOOPS | exchange: PUMP-TURNS=68 (boot + 67 serve turns for 30 requests), iterations 435; contention: 424 turns. One scheduler drives the sister: loops = 1 |
| CONTENTION | **PASS** sister-N=600 peer-N=600, digests EQUAL |
| SNAPSHOT-JOIN | **PASS** N=600, digests EQUAL |
| SLEEP-INTERLEAVE | **PARK-WINDOWS=0 — not measurable in the desync form**: Thread/sleep completes in-fiber (OFFERS=1 all run, the held background offer; RESUMES=0). The row's park/resume evidence waits on the selective image (fork limitation below). Lane B's min4 (the pre-rework body's own spin freezing the pump) is the pre-fix repro this design replaced: the sister now exposes turns and the pump was never frozen in any run after the rework |

## Named findings (each measured; provenance = this pin, J, logs here)

1. **SELECTIVE arm — fork limitation.** Selective coroutine
   splitting of a full stock-Clojure programme inflates
   clojure.lang.RT::<clinit> to 122,379 B (OPT=1: 122,418 —
   structural, not inlining) past the fork's deliberate 65,536 B
   body limit (WasmFunctionBodyLimit, test-asserted). The fork's
   WasmFunctionBodySplitter is initializer-only by design
   (locals-free straight-line bodies). En route, the selective
   arm's AsyncMethodFinder DFS overflowed the default thread
   stack over the 35,781-method graph; build.sh now has an XSS
   knob (c1 851bc3f3) and the finder completes at XSS=256m. The
   fork work this names: segment-aware splitting of oversized
   split functions in CoroutineTransformation. Until then, the
   sister's production form is the desync build (the campaign's
   Stage-1 form, as in the M23/VT proofs).
2. **The Eve SAB hosting layer starts a background poll fiber**
   during hosting install (measured: exactly one teavmAsync
   offer, dt=0, before OPENED-MS prints; roles "time" and
   "sister" both). Its loop polls a region word without yielding;
   resumed on a main thread it spins synchronously forever and
   starves the host loop (min-repro.mjs here: main settles, then
   no timer ever fires). In every Worker proof to date it simply
   never ran (the serve/call mains never yield), which is also
   the evidence the exchange does not depend on it. The harness
   HOLDS boot-turn offers for the session (HELD-BACKGROUND-
   OFFERS=1 in both phases) and reports them. **Product fix
   owed in the hosting layer: its poll must park on a real wait
   (or be pump-registered, S2 §4.2 route (a))** — a held fiber
   is a harness accommodation, not a product shape.
3. **In-body :form eval hits the defineClass wall.** The
   sister's serve of a {:form "(route2.body/callback-form)"}
   request replied with an error: "defineClass: no runtime
   class definition (outer: Syntax error compiling fn* at
   (0:0))" — form compilation needs runtime class definition,
   which this seat refuses. :cid and :var requests are the
   in-body working surface (Phase-0-proven); the callback leg
   rides :var on both hops. Any Phase-3 shape that needs
   arbitrary in-body form eval must route through the C2
   interpreter or lift this wall explicitly.
4. **ReflectionMetadataGenerator null-generic-parameters NPE**
   (fixed, dual-banked c1 57c523ed / c10 9a1f4c49, blobs
   verified): getGenericParameters() answers null for classes
   with no generic signature; the class-metadata path passed it
   through and generateTypeParameters NPE'd (5 method bodies
   failed generation on the desync graph). Guard: normalize
   null -> empty array at generateClassMetadata entry.
5. **The route2 build floor** (the widened GenNsTable's
   retention of clojure.* library internals): rounds 1-2 fills
   (StubPlugin arms) collapsed at round 3 into a retention cut —
   clojure.inspector / clojure.java.browse_ui / clojure.java.
   browse / clojure.repl$set_break_handler_BANG_ fn bodies
   refuse by name on this headless seat (c1 70e0f8fb, ff5c1008,
   9bf93588, d5e05c68, 41540d3f). Severe went 4 -> 8 -> 179
   under filling (the AWT construction graph, ending at classes
   the classlib does not have) and 179 -> 7 -> 5 -> 0 under the
   cuts + the generator guard. Fill is the wrong tool for
   retained UI graphs; cut at the retained entry.
6. **Turn-entry is not free in the body programme** (fixed):
   -main re-entry re-ran hosting/install! + the program-atom
   mint per turn and exhausted the region's atom directory
   ("mmap-atom: no free atom slot"); boot is now once per
   image (defonce). Sister-contend's uncapped 50-per-turn
   overshot quiescence (N=650); turns now swap only the
   remaining count.

## The bodies.cljc reconciliation outcome

No divergence to reconcile: at the step-1 check, lane-m/teavm-c1
and lane-m/cohost-on-eve-0931 carried byte-identical
bodies.cljc (blob 83871093, 10,269 B) already containing the
complete S2 §3.2 API (landed by the other seat as c1 42bb7c0e).
Lane E2's step 1 was therefore verification + the P1 miniature,
not an edit. (Fleet note from Lane H's audit: c2's copy lags —
outside this lane's branches.)

NEXT: Phase 3 (VS leg table + Tier-B reader hook + miss-path
escalation + sister invoke service) can be staffed on this
pin; its invoke breadth rides the R1 named-package set (Lane
G), and two findings above are its named inputs — in-body
:form eval (finding 3) and the hosting poll fiber (finding 2),
whose product fix is a Phase-3 prerequisite for a sister that
is not harness-held.
