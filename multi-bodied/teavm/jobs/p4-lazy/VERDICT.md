# Lane P — Phase 4 (lazy sister): VERDICT

Frame (John, 2026-11-14): cohost main — one portable .cljc
program — runs on the PRIMARY sister backend, and the primary
brings up the clojure head (stock clojure.main in the :clj
sister) and the rest of the sisters. The lazy state machine
below is that bring-up mechanism: the :unloaded -> :loading ->
:resident atom is THE PRIMARY'S BRING-UP STATE for the clj
sister, held by the primary, driven by the primary's pump. In
the VS embedding the primary is fixed (VS, at all times) and
the TeaVM sister is the one instantiated on first need — the
instance measured here. The shape generalizes to the other
sisters unchanged: one bring-up atom per sister, held by the
primary. The state atom never lives in the sister.

Pins: lane-m/teavm-c1 6d0b65fb (Lane L closing) -> patches
banked at 92a591c6; this lane's artifacts banked at 3475cbb6
under multi-bodied/teavm/jobs/p4-lazy/. Sister substrate: repo
3e7570a1 (Lane L's closing pin), narrow image sha256
cc1c1f79ff78ebf7d6bc40efca4997a367ef45d80cfe00f49a8c0cbba98c65ad
(35,358,675 B). Venue: J (Node v24.4.1, wasmtime/wabt 1.0.39 in
~/.local/bin). Widened column: Lane-G-gated throughout, per the
armed re-run contract (falsify EXPECT=22 / P3_EXPECT=18).

## Step 1 — VS-2/VS-3 applied + minted

APPLIED, banked c1 @ 92a591c6 (read-back verified): reader.vs
carries the Tier-B hook (tier-b-nss / tier-b-current-ns /
set-tier-b! / tier-b-marked? / tier-b-marker; a selected :clj
arm in a marked ns rewrites to
(cohost.bodies-client/eval-in-sister "<pr-str of the form>");
splicing a Tier-B arm is a named reader error); interop.vs
carries the escalation arms (handle-receiver miss in invoke*
escalates {:op :invoke}; construct* escalates {:op :construct}
when the :clj leg resolves to :teavm). Anchors re-verified at
the tip blobs; diff = the patch hunks only; parse proof by the
stock reader (reader.vs 124 -> 129 forms = exactly the five new
top-level forms; interop.vs 70 -> 70).

Named at apply time, still true: interop.vs has NO runtime
static lowering point at this pin (statics are class-namespace
vars, analysis-time); {:op :static} remains in
bodies_client/escalate!'s contract for the analyzer-side hook.
The loader wiring of set-tier-b! is a named follow-on (no
in-tree loader tracks a per-file ns name for the reader; the
shell leg's file_dialect is where per-file dialect lives).

MINT: the whole-tree bake (vs/toolchain/chain) from a clean
worktree at 92a591c6 on J, CHAIN rc=0. GATE 8 (dsl-port-gate)
rc=0 — the corpus, reader.vs included, ports byte-identical
with the patched reader (inertness at corpus scale). GEN1:
VALID (8,409,534 B, sha dc634e85…), smoke "42 hi! 55 1".
GEN2: VALID (6,205,162 B, sha abddf9e9…), smoke "42 hi! 55 1",
minis 6 pair. GEN3/LAND: the landed builder is 6,205,162 B,
sha abddf9e9023947ab — byte-identical to gen2, fixedPoint=True;
core 3,065,656 B (sha 3364be0d…); SYMTAB-VERIFY OK on both.
The patched compiler compiles itself to a fixed point.

FIRING PROOF on the landed dev builder (fixtures banked as
f1/f2/f3.vs beside this VERDICT's artifacts; `vs run` through
the dev pair, J): f1 unmarked read of "#?(:clj (+ 40 2)
:default 0)" -> (+ 40 2), the plain selection, hook inert.
f2 with (vs.reader/set-tier-b! #{"firing.demo"} "firing.demo")
-> (cohost.bodies-client/eval-in-sister "(+ 40 2)") — the
Tier-B marker in the minted compiler, payload = the parsed
form's pr-str exactly as VS-2 prescribes. f3 splicing read
"#?@(:clj [(+ 1 1)] :default [])" in the marked ns -> the
named reader error verbatim: "Tier-B :clj arm cannot be
spliced (#?@): a spliced sister form has no meaning".
VS-3's arms ride the same minted pair (interop.vs is a
prelude library, compiled in front of programs by it); their
protocol behavior is the substrate-proven Phase-3/4 service
surface — an in-program escalation round-trip awaits the VS
bodies port (bodies_client.vs' own named boundary).

## Step 2+3 — lazy state model + instantiate-on-first-call

PROVEN, closing measurement ONE-PUMP PASS (one-pump4.mjs,
banked; logs lazy-narrow.log + regression.log beside it). The
model was miniature-proven first (lazy-mini.mjs, MINI-LAZY
14/14, 1.7 s local): transitions only on pump turns; the router
posts to the inbox Eve atom FIRST, then CASes :unloaded ->
:loading (a single loader; losers just hold tickets); calls
during :loading queue as inbox entries, never block; failure
discards the half-instance whole, replies to every queued
sister-targeted id with the synthesised load-failed shape, and
retains the error at :failed; shimmed calls never touch the
state atom. Memory law: the state lives in one atom (plus the
ordinary Eve mailbox atoms); no counters-as-mechanism (the
attempt count is a value inside the atom), no liveness scans,
no journals.

On the real sister (narrow image), lazily + lazyfail phases:
  P4-STATE-TRACE  :unloaded->:loading->:resident, one turn
  P4-SHIMMED-ONLY PASS — at lib-A the state is :unloaded,
    sister turns 0, not instantiated; ESCALATIONS=0 (Phase 3's
    shimmed-only proof stays green under the lazy model — it
    is now also the lazy proof)
  P4-WAKE AT-ESCALATION, attempts=1
  P4-P1-MS 565 (TeaVM.wasmGC.load, deferred behind :loading)
  P4-BOOT-MS 685 (P1-done -> SISTER-READY: entry turn +
    hosting + join — the scratch cold boot of the sister body)
  P4-FIRST-CALL-MS 1,359 (wake -> the peer's first post-wake
    reply; the triggering request was queued in the inbox atom
    during :loading and served on the resident path — the
    cold first call, whole)
  Service rows = Phase 3's resident results, reproduced
    exactly: LIB-A PASS ESCALATIONS=0; LIB-B / ARRAYLIST /
    UUID named no-applicable (the narrow ceiling — Lane C/G
    territory, unchanged); STRINGBUILDER handle round-trip;
    CENSUS {:packages 17 :classes 28 :live 2}; REFUSAL
    out-of-set by name; RELEASE-STALE by name; DONE
    ESCALATIONS=11
  P4-DIGESTS EQUAL; P4-CLAIM-WAIT 0 (sister 0, peer 0);
  P4-LOOPS 12 pump turns, HELD-BACKGROUND-OFFERS=1 (the
  Phase-2 containment, kept verbatim); P4-EVJ1 ENGAGED;
  P4-RESIDENT PASS

Failure arm (manifest mismatch injected at the snapshot
field): refused BY NAME before any instantiation —
cohost.sister/load-failed naming the field and both hashes;
state :failed with the error retained; instantiated=false;
zero sister lines. Retry with the repaired manifest: full
protocol PASS, digests EQUAL (P4-RETRY-*).

Regression (exchange + contention phases, same harness, eager
load): ONE-PUMP PASS — EXCHANGE-ASYNC PASS (CALL1=42,
CALL2={:doubled 42 :from-peer 6}, CALLBACK={:callback 3});
CONTENTION 600/600, digests EQUAL, claim-wait 0;
SNAPSHOT-JOIN PASS N=600.

Harness lessons banked in one-pump4.mjs's header: the narrow
peer-sister :expect is 11 (counted in body.clj; Lane L's 18 is
the widened contract, kept via P3_EXPECT); the sister prints
DIGESTS only at :expect.

## Step 4 — snapshot boot (L-3)

PRODUCTION STEPS 1-2 DONE; STEP 3 WALLED at the sister-image
build (fork body limit, below); the cold-start pair therefore
has its scratch side (P4-BOOT-MS 685 above, same body family)
and its snapshot side UNMEASURED.

1. RECORD — DONE through the REAL adapter: boot! {:record?
   true} on the JVM seat with cohost.hosts.teavm installed and
   asserted in force (871 events: 473 forms / 202 host / 67 is
   / 66 native / 61 scan; events.edn 305,590 B, sha256
   b77384f3…, banked). Two measured facts: requiring
   cohost.boot after hosts.teavm re-installs :clj on the JVM
   seat (Lane A's mini2 log shows ADAPTER= :clj for the same
   reason — their boot miniature ran under the JVM host); the
   adapter's JVM-seat byte-streams read the boot root as a
   filesystem path (the resource route exists only in-body);
   boot-from-snapshot! re-associates :root at replay by
   design.
2. EMIT — DONE with the stock emitter (dev/perf/
   jank_snapshot_emit.clj under bb 1.13.226): cohost.core
   module, 473 forms, plain Clojure (banked raw +
   dialect-stripped). The emitter's unconditional run/cli
   header requires are its own host's compile-order need; on
   this seat they drag cohost.hosts.jvm into the image (its
   load path calls java.io.File.toPath — no java.nio.file in
   the fork classlib), so the staged module strips exactly
   those two lines, asserted present first (build-p4snap.sh).
   The register module (cohost/snapshot.jank) is not carried:
   boot-from-snapshot! requires cohost.core only; project
   snapshots are future work.
3. BUILD — WALLED. build-p4snap.sh (banked) composes Lane F's
   cohost-role build at repo 3e7570a1 + the snapshot module
   and stock tree as resources (22 resources; stock tree
   hash-verified identical to the record's tree) + the L-3a
   manifest. Five composition defects were found and fixed in
   the driver (route2 PRE javac missing; MAIN_CLASS unbound
   with preset INITS; foreign-host inits rooted; foreign-host
   classes carried; direct-linking baking JVM-host fn classes
   into shim — severe 110; AsyncMethodFinder stack -> XSS=256m;
   selective-splitting RT.<clinit> 122,339 B -> DESYNC_ALL=1).
   The remaining wall, reached with all five cleared:
   cohost.rewrite$checked_native_STAR_::invokeStatic =
   156,060 B > the fork's 65,536 B function-body limit. It is
   a single synchronous generated dispatch fn — the desync
   splitter does not segment it, and the fork's body splitter
   is initializer-only by design (Lane L's Phase-3
   disposition (a): priced, deferred; fix shape = segment-
   aware splitting inside CoroutineTransformation, fork
   territory). Its size is seat-independent (156,060 B under
   both JVM-host and teavm-host prebuild seatings — measured).
   Corroboration: Lane F's own cohost-role build at this pin
   also produced no image (their out-body/ is empty; their
   STATUS never advanced) — the cohost-role body build has
   never completed at this pin, for either lane.
   Unblock paths, named: (i) the fork gains segment-aware
   splitting (Lane L's priced deferral); (ii) cohost's
   rewrite dispatch is sharded upstream (C3 §16.5's sharded
   emission is the precedent shape) and re-vendored under the
   marriage rule. Neither is this lane's work.
4. MANIFEST + LOAD CHECK — the manifest (stock tree hash,
   adapter :teavm + adapter-source hash — vendor and upstream
   hosts/teavm.clj are byte-identical, b93e19ad… — snapshot
   module hash, image hash) is written beside the image by
   the build driver, and the loader-side check is PROVEN in
   its harness form: snaprun.mjs (banked) refuses by name
   before instantiation on any field mismatch, and the
   one-pump4 fail arm exercised exactly that surface end to
   end (refusal naming the field, :failed, no instance,
   retry-on-next-call). When the stock tree completes (John's
   2026-11-14 order, Lane R), the stock hash changes and any
   snapshot recorded against the old tree refuses by name
   until re-recorded — the manifest working as designed.

## Dispositions carried

- The widened re-run contract stays armed (Lane L's): when
  Lane G's acceptance passes AND a widened image boots the
  route2 programme — falsify.mjs (EXPECT=22) + one-pump4
  (P3_EXPECT=18) on the widened image.
- The SAB poll-fiber spin remains contained by the pump-owned
  HELD-OFFERS discipline (HELD-BACKGROUND-OFFERS=1 in every
  closing row); not fixed here (Eve-side, marriage rule).
- The Tier-B loader wiring (set-tier-b! per file) rides the
  VS bodies port, as bodies_client.vs' own docstring records.
