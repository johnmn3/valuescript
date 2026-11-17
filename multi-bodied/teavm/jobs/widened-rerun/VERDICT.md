# WIDENED-COLUMN RE-RUNS — VERDICT (Lane T)

Pin: lane-m/teavm-c1 @ 44ce3c7cd4702086463991b72c2464443d52773b
(= Lane G's landing ffa5043f + the r1-named artifacts bank;
ancestry verified — the delta is artifacts only, no code).
Venue: J (lanes' own scratch ~/lane-t — no job-agent filings),
JDK 21.0.9, Node v24.4.1, fresh clone + fresh staging.
Provenance for every number: the logs banked beside this file.

## The build (landed inputs, tree as-is)

build-landed.sh (banked): build-p3.sh's composition with the
widened arm's copy machinery REMOVED — Lane G's landing
superseded it (the tree-g24 copies would overwrite Final9 with
the bisect-era supplier). Retained from Lane G's construction:
asm-9.8 on the plugin-javac CP + the Build runtime CP, jzlib
on the runtime CP only (both verified by exact-string guards —
the tree's build.sh already carries asm on its GenNsTable
lines, which defeats loose presence checks; three preflight
catches before the big run, recorded in the lane STATUS).
Lib set pre-seeded from Lane G's acceptance dir.

Result: **severe 0**, classes 9,210, BUILD-MS 190,549. Image
45,671,826 B, sha256
a84d4533b3ff5f649e42ce353344cd25e50b6d9b53eabc987d4331b89ad198e5
(on J at ~/lane-t/build-landed/out-sister/, not banked — the
p3/p4 lanes' precedent). REFLECT-CENSUS-TOTAL (route2
programme closure) 824 classes / 6,555 methods / 973 ctors;
generator offers for ArrayList methods=29 ctors=3, CRC32 6/1.

## BOOT VERDICT — the widened image BOOTS the route2 programme

Lane L's bisect at g24 inputs: the full widened image was
valid, severe 0, and both bodies DIED AT BOOT in the
SAXException / Pattern.compile / Compiler.<clinit> class-init
complex (supplier-only arm failed generation on the missing
java.io.ObjectStreamField; the gate was innocent).

At the landed pin the death does NOT reproduce: both bodies
come up (sister-serve OPENED-MS 568, peer OPENED-MS 43, READY)
and serve the full falsifier. Changed inputs vs the bisect:
the Final9 supplier (several fix generations past g24's,
incl. the refsOf classpath-authority correction), gate v3,
and the three stub completions consumed from the tree's own
tracked stub set (verified in-tree at the pin:
TObjectStreamField, TInvalidObjectException under
stubs/.../java/io,
TProviderMismatchException under stubs/.../java/nio/file).
Attribution between those deltas is NOT isolated by this run
— the contract is the landed set, and the landed set boots.
That is the claim, with its provenance: tree, tools and the
fresh build + run above.

## Contract 1 — falsify.mjs, EXPECT=22: FULL PASS

FALSIFY-SERVED PASS SERVED=22 EXPECT=22; FALSIFY-VALUES
EQUAL; FALSIFY-DIGESTS EQUAL; EVJ1 ENGAGED (log:
falsify-widened.log). Against the narrow control (15/15,
jobs/p3-sister/VERDICT.md):

| shot | narrow | widened |
|---|---|---|
| STATIC-LANG | 7 | 7 |
| PARSEINT | 42 | 42 |
| ARRAYLIST | named no-applicable | {:size 2, :first "alpha", :handle …} |
| CRC32 | named no-applicable | 3904355907 (= CRC32 of byte 97) |
| THROWS | named no-applicable | real java.lang.IndexOutOfBoundsException crosses |
| REFUSAL (Collectors) | out-of-set by name | out-of-set by name (java.util.stream is tier 2 — still correctly out) |
| FORM-PLAIN / FORM-DEFN | NPE body-error | NPE body-error — identical; disposition (c) stands (the :form leg is bodies' own, untouched by the widening) |
| HANDLES | {:string "abcd", release} | identical |
| STALE | stale-handle by name | identical |

## Contract 2 — one-pump3, P3_EXPECT=18: ONE-PUMP PASS

Log: pump3-widened.log. Every narrow row reproduced:
EXCHANGE-ASYNC PASS (CALL1=42, CALL2={:doubled 42,
:from-peer 6}, CALLBACK={:callback 3}); DIGESTS EQUAL;
EVJ1 ENGAGED; WAKE AT-ESCALATION with TURNS-BEFORE-WAKE=0;
LIB-A PASS with ESCALATIONS=0; STRINGBUILDER "abcd";
REFUSAL + RELEASE-STALE by name; CONTENTION 600/600;
SNAPSHOT-JOIN PASS N=600; claim-wait sister 0 (peer=1 once
in the exchange phase — the narrow VERDICT's known rare
Worker-side claim retry, same shape).

The widened rows, flipped from the named ceiling to real
answers: **LIB-B {:upper "ABC", :crc 3904355907}** (narrow:
CRC32 named no-applicable); **ARRAYLIST {:size 2, :first
"alpha"}**; **UUID a real uuid string**. CENSUS {:packages
17, :classes 28, :live 5} — :live 2 -> 5 is the expected
handle delta (ArrayList/CRC32/UUID mint and stay live).
P3-DONE ESCALATIONS=18 — the armed expectation met exactly.

## Contract 3 — one-pump4, P3_EXPECT=18: ONE-PUMP PASS

Log: pump4-widened.log. The lazy proofs stay green on the
widened image, unchanged in shape from Lane P's narrow
closing:

- P4-STATE-TRACE exactly :unloaded->:loading->:resident.
- P4-SHIMMED-ONLY PASS — at lib-A: state :unloaded, sister
  turns 0, instantiated=0, ESCALATIONS=0. A shimmed-only
  programme still never wakes the widened sister.
- P4-WAKE AT-ESCALATION, attempts=1. Timings this run:
  P1 406 ms, BOOT 394 ms, FIRST-CALL 1,026 ms (narrow
  control 565 / 685 / 1,359 — environment-shaped; the
  contract is the trace and the queueing, both exact: the
  triggering request queued in the inbox atom during
  :loading and served on the resident path).
- Resident service rows = contract 2's widened results
  (LIB-B crc REAL, ARRAYLIST REAL, UUID REAL, census
  :live 5, refusal/stale by name), P4-DONE ESCALATIONS=18.
- P4-DIGESTS EQUAL; P4-CLAIM-WAIT 0/0; P4-LOOPS one pump
  (19 turns, HELD-BACKGROUND-OFFERS=1 — the Phase-2
  containment kept); P4-EVJ1 ENGAGED; P4-RESIDENT PASS.
- Failure arm: manifest mismatch at the snapshot field
  refused BY NAME before instantiation (cohost.sister/
  load-failed; :failed with the error retained; zero
  sister lines); retry with the repaired manifest: full
  protocol PASS, widened rows green, digests EQUAL.
- Regression phases: EXCHANGE-ASYNC PASS; CONTENTION
  600/600, digests EQUAL (peer claim-wait 1 once — the
  known retry); SNAPSHOT-JOIN PASS N=600.

## Named boundaries carried, unchanged

- java.lang.Class reflection: EXCLUDED from the widened set
  by Lane G's measurement (answering it makes V8 reject the
  module — fork class-info defect, Lane S's follow-up). No
  contract shot exercises it; any Class-reflection refusal
  belongs under that name.
- Tier 2 stays out: java.util.stream (Collectors) refuses
  by name in every run above — the named set is tier 1.
- The :form-eval wall (disposition (c)) is untouched by
  the widening and reads identically in both arms.

## Bottom line

Phase 3's and Phase 4's widened columns are GREEN at the
landed pin: the image boots, java.util answers for real
through the invoke service in both the process binding and
the one-thread lazy binding, and every narrow-arm proof
(exchange, callback, contention, digests, journal, lazy
state machine, failure arm) reproduces. The R1 gate that
stayed red through Phases 3–4 is discharged.
