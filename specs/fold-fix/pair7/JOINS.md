# PAIR7 stage — joined for the Mac delta (2026-11-15)

This directory is the stage `pair7-delta-mac.sh` checks out at
`specs/fold-fix/pair7/`. It is the handoff `PAIR7-stage/` plus the joins
that note named and that are actually in the tree:

- LITERAL is `apply_slurp_fix.py --literal`. The applier was in the handoff;
  `analyzer_java_io_lit.vs` was not. The fragment is the pair-6 `java-io-call?`
  with the one branch the applier checks for (`(= nm "slurp") true`). A second
  apply on the pair-6 pin is byte-identical.
- PSCRFIX, CTIME (`fragments/ctime/apply_fix.py`, the CTIME4 guard) and the
  CTIME8 run-check driver (`run-ctime-v4.sh`) are in the ride.
- SCAN's 11-site applier runs, then that one kernel port is re-encoded.
  Verified on the pair-6 pin: 11 sites, paren balance held, reverse restores
  the pin. The probe0/probe9 wasm string evidence the proof script wants is
  not in the handoff, so that part of `prove_scan_fix.py` was not re-run.
- W12 roster row and `impl_w12_cache_direct_test.vs` are staged. The dev-image
  build is `PAIR7_W12_DEVIMG=1` only. It is not part of the pair-7 link.
- DOOR is not here. JOINS below names hatch `lanes/DOOR`; that directory was
  not in commit 499f9e69 and is not in `w12-devimg`. The driver prints
  DOOR-ABSENT and does not invent `door-finalize!`.

# PAIR7 stage/ — pending joins (coordinator note, 2026-11-14 ~15:06 ET)

stage/ as banked covers: ROW, HINTS, SLURP (required fragment only), LOOPCALL,
DEFECTS rewrites, D2SEMI rewrite — miniature-proven, ride order verified,
SLURP anchor check PASS on the pristine pair-6 analyzer.

Pending joins as their lanes complete (add fragments + extend the delta's
ride order + re-run the miniature before the push):

- LITERAL — COMPLETE 2026-11-14. Fragments: ~/workspace/1brc-pickup/lanes/LITERAL/fragments/
  (analyzer_java_io_deferred_lit.vs + apply_literal_fix.py). Rides AFTER the
  SLURP required fragment. Proof on disk 26/26 (proof.py), census in
  ~/workspace/1brc-pickup/lanes/LITERAL/CENSUS.md. Add battery consumer:
  a spelled (slurp "path") program answering through the deferred arm.
- DOOR — COMPLETE 2026-11-14. Fragments + apply_door.py in
  ~/workspace/1brc-pickup/lanes/DOOR/ (proof 85/85, staged analyzer
  480968ed…, jit ac495f97…, backend 104b471c…). NOT a plain fragment join:
  the producer needs the DESIGN §5 driver steps (door-finalize! at unit end
  - apply at the next compile / second pass) added to the delta, and its
    compiled witnesses (CENSUS-1..4, DESIGN §6) ride the build's battery.
    Elision stays gated VS_DOOR_CLS=1 default OFF. Landing debt: core_vars
    roster regen for the new analyzer→jw refs.
- CTIME — round 1 receipts (heron #6, commit 613068c5) confirm: a3 83 s /
  429 vrows, hand_vanilla3 86 s / 433, a6 13 s / 79, hv1 ≈ vanilla_main —
  the ex-info blowup (b) does NOT reproduce on pair 6 (dead claim). The
  per-probe logs were never pushed (SUMMARY + wasm + names only), so the
  V-row evidence is re-captured in round 2: DISPATCH #9 on heron (filed
  by CTIME3, read-back verified) with corrected probe labels and three
  new probes (a8 skip+aggl, a9 skip+cuts, a11 aggl-only) closing the
  lattice in one round; RESULT must push .log.txt + .vrows.txt or it is
  a NO MEASUREMENT. RESULT #9 landed 2026-11-14 16:48 ET (push
  43612c2c, all receipts present): POISON NAMED — every probe containing
  fold-chunk__aggl lands 428–433 vrows / 83–86 s (a11 aggl-only 428);
  line-skip/cuts add 1–2 rows over the 23-row control; a2/a5 rc=75 are
  probe-source gaps. Next: read the vrows (restarts vs halving vs
  slab-bound), name the multiplication, implement the fix.
- D21 — CLOSED as PHANTOM (kind-hypatia DISPATCH #10 RESULT, 2026-11-14
  16:19 ET; results commit 9d64112c): compiled route 16/16 cases correct
  on vector and range sources at pair 6; the 900 s hatch hang did NOT
  reproduce (control clean). The claim's only observation was a
  toolchain/session-harness failure (the embed session vehicle fails its
  own sanity case and cannot resolve prog-h-* symbols — a harness fact,
  not par-xf evidence). No fragments; nothing joins the batch for D21.
- W12FIX — hypothesis banked (direct-binding law: the session install arms
  a new atom, the image's fold calls the image's engine by direct binding —
  cache never consulted, exactly the 2 hit-rows fail; TEST-VEHICLE-WRONG if
  the discriminator holds). Successor W12FIX2 runs the discriminator;
  roster-row fragment + pair-level witness are the landing shape.
- PSCRFIX — COMPLETE (2026-11-14 ~16:40 ET, PSCRFIX2). 3b closed: the
  old-surface trip is the 4-arg open! call itself (arity triggers). The
  new-surface trap is STEP 4 — close! of the outer tab while t2 is live —
  and it is the SPECIFIED answer, not a defect: pscr_frameof traps on a
  non-live handle by design (test header, frameof comment, memory-model
  rule 12). HAZARD CAUGHT: DEFECTS' staged NEW_TRAPS asserts
  (thrown? Exception (close! t1)), which hard-traps the test process on
  pair 6. SUPERSEDED by PSCRFIX2's rewrite, now in
  stage/fragments/pscrfix/ — it MUST ride AFTER apply_defects.py in the
  batch (both ride orders proven to converge; proof 16/16). Probe E
  rehearsal green on pair 6: every pscr_agg form accounted for.
- SCAN2 — still out at note time.
- Platform event 2026-11-14 ~16:20 ET: a transport error (sqlx pool
  timeout) killed W12FIX, CTIME2 and PSCRFIX in the same minute; all three
  re-staffed from their banked records (W12FIX2, CTIME3, PSCRFIX2).

Push once, when the batch is final: stage/ → specs/fold-fix/pair7/ on
claude/upbeat-fermi-4xc6x4 (git blobs/trees API; read-back verify).
The build dispatches only on the operator's word.

## SCAN join (2026-11-14 ~19:35 ET, lane SCAN6 COMPLETE)

- fragments/scan/: apply_scan_fix.py + prove_scan_fix.py (42/42 PASS) + program_runtime-staged.vs.
- Fix: program_runtime.vs, 11 sites — bw_scan clauses 5/8/11/14, bw_intro ×2, shared predicates bw_is_eq/bw_is_plus/bw_is_minus/bw_is_first/bw_is_parselong ×5: add the `clojure.core/…` spelling as a third admitted alternative (the analyzer interns clojure.core/…; the clauses admitted only bare or vs.core/… names, so the pass refused every loop at the loop test). Anchor-checked, idempotent, --reverse restores the pin byte-for-byte. program_runtime.vs is a KERNEL-side source: the join rides the kernel mint/re-encode path, not the analyzer mint set.
- Battery consumer (named by SCAN6): compile probes/probe0.vs + probe9.vs against the pair-7 kernel — PASS = each gains >=1 rt-scan16 caller, answers unchanged, bytewin_d_test 34/34.
