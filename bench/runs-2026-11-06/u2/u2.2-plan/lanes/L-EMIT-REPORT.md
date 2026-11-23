# L-EMIT REPORT — U2.2 pair-1 scope (WHY + EMIT-6 + F3e emitter-half verification)

Lane L-EMIT, branch claude/vs-1brc-o4c-lemit, worktree ~/workspace/wt/vs-1brc-lemit.
Base: fetched origin tip of claude/vs-1brc-o4c = **9bae89c2ef79** (on top of the PLAN
bank 5869fd311e49); PLAN.md §8 verified present in the base (## 8 at PLAN.md:865).
Pair-1 scope only: WHY (+ EMIT-6 experiment) and F3e's emitter-half verification.
OP68 (pair 2) and F3r′ (pair 3) were not touched. No other lane's worktree was edited;
no foreign commits appeared on this branch (duplicate-instance check: clean).

## What landed on this branch

- `u2.2-plan/lanes/L-EMIT-STATUS.md` — the lane STATUS (base, study, experiment,
  baselines, queue position; NEXT lines at every stage).
- **EMIT-6 experiment, banked with its route decision** (below; logs in
  `u2.2-plan/lanes/lemit-logs/`: run-emit6.sh, emit6.log, why-bench_mmap.err,
  why-vanilla_1brc.err).
- **`vs/test/vs/rung_demote_split_test.vs`** (new, shared with L-PORTPASS) — classes
  A (control, the Unit 1 undemote shape), B (long/double sibling arms), C (long/string),
  D (sequential shadowing); every shared-slot frame value-pinned against its hand-split
  twin; header states the measured baseline + the pair-1 EMIT-2 decision procedure.
- **WHY implementation draft** (`lemit-logs/draft-why.txt`) — the three edits for the
  J residency (below). The .vs source edits themselves are NOT yet applied: under the
  fleet heavy-queue protocol they are inserted via `vs src!` and minted on j.slaa.us
  under slot.u22-lemit (see "What remains").
- F3e baseline + ablation logs (lemit-logs/: baseline.log, ablate.log, ablate2.log,
  why-*.err, probe-split*.vs).

## The EMIT-6 experiment's reading (installed pair 61a516ab, firsthand)

`VS_RUNG=why` compiles (scripts/vs-wasm-leg, no edits): bench_mmap rc=0, wall 96.2 s —
28 SCOPE-OPEN, 0 RUNG-OFF, **every frame `fn/<arity>`**; vanilla_1brc rc=0, wall 32.5 s —
5 SCOPE-OPEN (seq ×2, num-lt ×2, rt-field ×1 — U1's tables exactly), 0 RUNG-OFF, every
frame `fn/<arity>`. Across both programs: 33/33 why lines nameless, plain defs
(scan-rows) included. The names exist in the artifacts (strings: `fold-chunk__line-fold1`,
`#vanilla-1brc/fold-chunk__line-fold1`, `brc-mmap/scan-rows`; one line-fold helper exists
in vanilla_1brc today — line-fold2 is L-WALK's pair-1 arm-table end state) and in the IR
on the IRDef node (`def-name-id`, jit_wasm.vs:240). Slot 49 is stamped only in boot.vs
arm (1b) (link posture; the U2.1 K8 fix) and in runtime_abi `def-module-for`'s prologue
under a `(.-_wbSlab mb)` gate — neither fires on the vs-wasm-leg program compiles the
pair-1 gate reads. The map's ordering suspicion does not bite at HEAD (in
`wuni-param-env`, the set at :12717 precedes every print site in that flow).

**Route decision: (b)** — WHY's name source is the def's nameId taken at module framing
(the def-module-for stamping family). (a) is out within U2.2 (completing it needs
boot.vs stamps — a kernel source, and PLAN bars a kernel rebuild in U2.2); (c) is not
selected (the name already exists on the def node; irfnmeta would move every frame's
meta shape and collide with L-PORTPASS/L-SEQPORT's pair-1 file — **no re-sequencing
needed on that account**). File-set consequence, flagged: L-EMIT grows by
**vs/src/vs/jit/runtime_abi.vs** (records vs.jit.runtime-abi); wasm/backend.vs takes no
WHY edit (it has no VS_RUNG=why consumer; its channel is UNI-GAP).

Drafted edits: (1) jit_wasm.vs — new `w5-why-def-set-id!` after `w5-why-def-set!`
(:2203): nameId → `-u5-strget` → the `w5-why-def` atom (the slot-49 read stays as the
arm-(1b) fallback); (2) the name joins the chain-extension declare list (:70 segment —
preflight FORWARD-NEW arbitrates at insertion); (3) jit/runtime_abi.vs —
`def-module-for`'s prologue sets the atom from its nameId under `VS_RUNG=why` (the
slot-49 stamp keeps its gates; the routed frame's `wuni-param-env` prints after the
prologue, so every print site and `w5-why-cur` see the def being framed).

## F3e emitter-half verification — baselines as printed (installed pair)

Why-compiles (compiles, honestly labelled — not `vs test` runs): split test 59.1 s rc=0,
21 SCOPE-OPEN, 0 RUNG-OFF; undemote test 44.9 s rc=0, 11 SCOPE-OPEN, 0 RUNG-OFF; six
arity-tagged probe shapes (verbatim Unit 1 shape; long/double, long/string under
loop-state pressure; the F3e comment's long/i32-offset triplet ±pressure) 0 RUNG-OFF;
ablation VS_F3e=0: split 80.4 s, undemote 83.0 s, bench_mmap 195.3 s — all rc=0,
0 RUNG-OFF, SCOPE-OPEN sets identical to F3e-on. **Diagnosis: the demote-collision
branch of `w5-guard-install` is unreachable across the measured corpus on this pair,
with or without the emitter half** — the historical scan-rows split (U0, pre-F3e pair)
is closed by the demote fixpoint + undemote key between them. EMIT-2 therefore cannot
be decided by hunting a natural split; the test header states the pair-1 procedure
that decides it: value pins green under uq_root's rewritten IR + the why corpus
(this file, rung_undemote_test, bench_mmap, vanilla — F3e on and off) still
0 RUNG-OFF on pair 1 ⇒ retire `w5-rung-undemote?` by construction; any residue
keeps it as fallback, named.

## What remains, and its owner

1. **J residency (owner: this lane, queued)** — J firsthand 2026-11-07 14:08 UTC:
   CAP 5, slots 5/5 held (cohostinstall, flagship4, u22-lseqport, u22-ltool,
   wakesleep); WAITING ahead of u22-lemit: u22-lwalk, u22-lportpass, u22-lcore
   (lemit is 4th). When slot.u22-lemit claims: check out this branch on J, apply
   draft-why.txt via `vs src!` (file-scoped), run u2/tools/preflight-mint.py, mint
   jit_wasm.vs + jit/runtime_abi.vs serially (lineage builder), bank records here.
   Until then no local mint/compile legs run (fleet protocol; local load measured
   39.55/54.45/49.80 at lane start, 10-25 during the small compiles).
2. **Pair-1 assembly + the gate reads (owner: coordinator)** — with L-PORTPASS's
   uq_root and L-WALK's arm (a) landed: `VS_RUNG=why` on vanilla prints
   `fold-chunk__line-fold1/2` (WHY done-when); the EMIT-2 corpus read per the test
   header decides the `w5-rung-undemote?` retirement (the retirement edit itself is
   this lane's pair-1 follow-on once the read is banked).
3. **Deftest execution of rung_demote_split_test** (owner: coordinator's pair-1
   assembly; the file's values were compile-verified only — `vs test` is a heavy
   leg and does not run locally under the protocol).
4. Any frame still printing `fn/<arity>` on the pair-1 why-read after the WHY edits
   is residue from a boot.vs framing arm — owner: coordinator/landing (boot.vs is
   kernel work, outside U2.2 scope), to be named from that read.
