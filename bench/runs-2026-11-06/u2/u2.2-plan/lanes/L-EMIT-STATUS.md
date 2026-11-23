# L-EMIT STATUS — U2.2 pair-1 scope (WHY + EMIT-6 experiment + F3e emitter-half verification)

Lane: L-EMIT (jit_wasm.vs + wasm/backend.vs twins). Pair-1 scope ONLY per dispatch:
WHY (+ the EMIT-6 pre-wave experiment) and F3e's emitter-half verification.
OP68 is pair 2, F3r′ is pair 3 — NOT this dispatch.

## Base (verified firsthand, 2026-11-07 08:57 ET)

- Worktree: ~/workspace/wt/vs-1brc-lemit (fresh, this lane alone), branch
  claude/vs-1brc-o4c-lemit, based on the FETCHED origin tip of claude/vs-1brc-o4c:
  **9bae89c2ef79** ("STATUS 08:3x — L-WALK duplicate-instance stand-down; …"),
  directly on top of the PLAN bank **5869fd311e49**. Tree clean at base.
- PLAN.md §8 verified present in base: `## 8. Coordinator review` at PLAN.md:865;
  §8.7 keeps EMIT-6 as a remaining (b) probe; §8.2 settles EMIT-4/EMIT-5 (pair 2/3, not mine).
- Installed pair in tree verified by sha256 prefix: builder
  vs/src/vs/kernel/wasm/valuescript.wasm = **61a516abcfb768a3**, core
  valuescript-core.wasm = **18129d6590733da6** — the DEC EMIT-6 pair, over kernel 1a625b5a.

## Charter paths — two corrections to the dispatch text (record, not drift)

- No `lanes/` directory exists on the base branch; sibling lane STATUS files live at
  `u2/STATUS-<LANE>.md`. This lane's STATUS/REPORT use the dispatch-named
  `u2.2-plan/lanes/` paths (created here); L-PORTPASS's STATUS was read at
  `u2/STATUS-LPORTPASS.md` on its branch (tip 2751cc25f07a), its F3e/F2/F4 drafts at
  `logs/draft-{f3e,f2,f4}.txt` on branch claude/vs-1brc-o4c-lportpass.
- WHY's done-when target `fold-chunk` lives in `vs/bench/1brc/vanilla_1brc.vs` (:34);
  DEC EMIT-6's experiment target is `vs/bench/1brc/bench_mmap.vs`. Both compiles run.

## Heavy-queue position (from L-PORTPASS STATUS, latest entries)

- Operator order banked there (~13:38, after local load spiked): NO local compiles for
  that lane; compile legs move to j.slaa.us under its slot. Fleet WAITING order:
  u22-ltool (closed out since), u22-lwalk, u22-lportpass, u22-lseqport, u22-lcore,
  **u22-lemit (me, 6th)**, u22-lagg, u22-lpscr, u22-lhint, u22-lengine, u22-lhookfwd.
  Amended protocol: up to 5 concurrent on J; claim when all ahead have claimed/finished,
  <5 slots, J 1-min load <10; no new claims while load >14.
- This box measured by me at 08:51 ET: load 39.55 / 54.45 / 49.80. Mint/link/probe-pair
  legs for this lane therefore go to J under slot.u22-lemit when it claims. The DEC
  EMIT-6 experiment is a single-program compile on the already-installed pair (no mint,
  no link, no pair assembly — the pre-wave static probe PLAN §2 names); it runs locally
  ONCE, bounded (timeout, logged, load noted), and any repeat/validation leg goes to J.

## Static study at HEAD (jit_wasm.vs, re-grepped 2026-11-07; lines are HEAD lines)

- Why fns: comment :2192-2195, `w5-why-def` :2196, `w5-why-frame` :2197-2199,
  `w5-why-def-set!` :2201-2203 (reads `uni-self-name-off` = 'WBUF' slot 49, defn :14835;
  answers -1 when frame-count ≤ 49 or slot nil/0), `w5-why-line` :2204-2211.
- The ONLY call site of `w5-why-def-set!` is `wuni-param-env` :12717 — per MEMBER (mb),
  executed on every call before the memo check; `w5-why-cur` is reset there from
  `(w5-why-frame fn)`. Print sites: `w5-why-frame-check` :3795-3799 (called :12719,
  memo-miss only, AFTER the set), `w5-guard-install` :3951 (fn-recur) and :3957
  (demote-collision) — reached via `-wuni-param-env-build` :12713 ← :12720, also after
  the set; SCOPE-OPEN reads `w5-why-cur` at :9926.
- ⇒ The map's ordering suspicion (memoised check walk :2089 vs per-member set :12717)
  does NOT bite at HEAD for a member's own env computation: set precedes every print
  site in that flow. If frames still print `fn/<arity>` on 61a516ab, the cause is
  `uni-self-name-off` answering ≤ 0 at set time (slot 49 unstamped / short record),
  not ordering. Prior evidence: u1/RESULT.md "The traces" — on U1's probe pair EVERY
  frame printed `fn/<arity>`; "the def name w5-why-def-set! reads from 'WBUF' slot 49
  resolves to nil on this pair". That reading was on a probe link, not on 61a516ab;
  DEC EMIT-6's experiment re-reads it on the installed pair (next step).
- Route stakes: (a) slot-49 repair keeps WHY in jit_wasm.vs (+ runtime_abi.vs stamping
  if the stamp itself is missing — a file outside this lane's owns, to be named if so);
  (b) cid naming via runtime_abi def-module-for stamps; (c) defName in irfnmeta moves
  WHY into program_runtime.vs (L-PORTPASS/L-SEQPORT's file) — STATUS will say so
  immediately if the experiment selects (c), per dispatch.

## EMIT-6 EXPERIMENT — READ (2026-11-07 ~09:05 ET, installed pair 61a516ab, no edits)

Ran `VS_RUNG=why bash scripts/vs-wasm-leg --cli compile` on the installed pair
(logs: lemit-logs/emit6.log, why-bench_mmap.err, why-vanilla_1brc.err; script
lemit-logs/run-emit6.sh). bench_mmap rc=0 wall 96.2 s (box load 15.75→11.45),
vanilla_1brc rc=0 wall 32.5 s; outputs 1,416,855 B / 1,346,692 B.

- bench_mmap: **28 SCOPE-OPEN, 0 RUNG-OFF — every frame `fn/<arity>`**
  (fn/0 ×11, fn/1 ×4, fn/2 ×5, fn/3 ×10, fn/4 ×2, fn/5 ×1 across both programs;
  reasons match U1's bench_mmap table exactly: cas-i32! ×7, load-i32 ×7, num-ge ×3,
  node-key ×3, …).
- vanilla_1brc: **5 SCOPE-OPEN, 0 RUNG-OFF — every frame `fn/<arity>`**, reasons
  seq ×2, num-lt ×2, rt-field ×1 — U1's vanilla table exactly. The rt-field fn/2 line
  is the fold frame the gate must name `fold-chunk__line-fold1/2`.
- The names EXIST in the artifacts: strings of vanilla_1brc.why.wasm contain
  `fold-chunk__line-fold1`, `#vanilla-1brc/fold-chunk__line-fold1`,
  `vanilla-1brc/fold-chunk` (one line-fold helper exists in vanilla_1brc today;
  line-fold2 is L-WALK's pair-1 arm-table end state); bench_mmap's contains
  `brc-mmap/scan-rows`.
- Static trace of why slot 49 is empty on this leg: the stamp exists at exactly two
  sites — boot.vs arm (1b) (`link` posture only; the U2.1 K8 fix; its comment banks
  the same `fn/<arity>` symptom MEASURED before it) and runtime_abi.vs
  `def-module-for`'s prologue, gated on `(.-_wbSlab mb)` + frame-count > 49 +
  nameId > 0. The vs-wasm-leg program compiles take neither stamp (measured:
  33/33 why lines nameless, plain defs like scan-rows included). The IRFn carries
  no name (irfnmeta, port :6068, builds {variadic paramCount closedOver restParam
  selfSlot zone} only); the name survives into the IR on the IRDef node —
  `def-name-id` (jit_wasm.vs:240) reads its "nameId".

## ROUTE DECISION (EMIT-6): (b) — name from the def's nameId at module framing

- (a) slot-49 repair: OUT within U2.2. The channel is dead on the leg the pair-1
  gate reads, and completing it needs boot.vs stamps in arms (0)/(3) — boot.vs is
  a kernel source and PLAN bars a kernel rebuild in U2.2.
- (c) defName in irfnmeta: NOT selected — unnecessary (the name is already in the
  IR, on the def node) and heaviest (port meta shape moves; collides with
  L-PORTPASS/L-SEQPORT's pair-1 file). **No re-sequencing on that account.**
- (b) SELECTED: WHY's name source is the def-module-for stamping family — the
  def's nameId taken where the def node is in hand. File-set consequence, flagged
  for the coordinator: L-EMIT's set grows by **vs/src/vs/jit/runtime_abi.vs**
  (records vs.jit.runtime-abi) beside jit_wasm.vs; wasm/backend.vs has no WHY
  consumer (its channel is UNI-GAP) and takes no WHY edit. Implementation draft:
  jit_wasm gains `w5-why-def-set-id!` (nameId → `-u5-strget` → the `w5-why-def`
  atom; slot-49 read stays as the arm-(1b) fallback); `def-module-for` sets the
  atom from its nameId under `VS_RUNG=why` in the same prologue that stamps
  slot 49 (framing is sequential per root, and the routed frame's
  `wuni-param-env` prints after the prologue). Pair-1's why-read on the assembled
  pair is the verification; any arm-(0) residue prints `fn/` there and is named
  in the report with boot.vs as its owner (a landing/kernel row, not U2.2 scope).

## F3e emitter-half verification — test written (baseline next)

`vs/test/vs/rung_demote_split_test.vs` (new, shared with L-PORTPASS): class A
control (the Unit 1 undemote shape), class B long/double sibling-arm slot,
class C long/string slot, class D sequential shadowing — each shared-slot frame
pinned against its hand-split twin (pr-str class-sensitive, literal pins).
Header states the EMIT-2 read: pair-1 `VS_RUNG=why` compile of this file —
no RUNG-OFF for any frame in the file + rung_undemote_test green ⇒
`w5-rung-undemote?` retires; any residue keeps it as fallback, named.

## F3e baselines — READ (2026-11-07 ~09:10-09:20 ET, installed pair 61a516ab)

All `VS_RUNG=why` compiles via scripts/vs-wasm-leg (logs in lemit-logs/):

- rung_demote_split_test.vs: rc=0, 59.1 s — 21 SCOPE-OPEN, **0 RUNG-OFF**.
- rung_undemote_test.vs: rc=0, 44.9 s — 11 SCOPE-OPEN, **0 RUNG-OFF** (the rescued class, as expected).
- Probe shapes (lemit-logs/probe-split.vs, probe-split2.vs; arity-tagged): the verbatim
  Unit 1 shape, long/double and long/string sibling arms under loop-state pressure, the
  F3e comment's long/i32-offset triplet with and without pressure — **0 RUNG-OFF** in all
  6 shapes (32.4 s / 41.6 s, rc=0).
- ABLATION (VS_F3e=0, the undemote attempt off): split test rc=0 80.4 s, undemote test
  rc=0 83.0 s, bench_mmap rc=0 195.3 s — **0 RUNG-OFF everywhere, SCOPE-OPEN sets
  identical to F3e-on** (bench_mmap 28 in both modes).
  ⇒ Banked diagnosis (two-attempt rule; no third shape hunt): on pair 61a516ab the
  demote-collision branch of `w5-guard-install` is unreachable across the whole measured
  corpus, with or without the emitter half. The test file's header now states the measured
  baseline and the sound pair-1 EMIT-2 procedure (value pins under the pass's rewritten IR

* the same why corpus on pair 1, F3e on/off, still 0 RUNG-OFF ⇒ retire by construction;
  any residue keeps the key as fallback, named). Deftest execution itself (`vs test`) is a
  session/heavy leg — it runs in the J residency / on pair 1, not locally; the why-compiles
  above are the session/static baselines, honestly labelled as compiles, not test runs.

## WHY implementation — drafted, queued for the J residency

Draft: lemit-logs/draft-why.txt — Edit 1: new `w5-why-def-set-id!` in jit_wasm.vs after
`w5-why-def-set!` (:2203); Edit 2: name added to the chain-extension declare list (:70
segment, preflight FORWARD-NEW arbitrates); Edit 3: `def-module-for` prologue in
vs/src/vs/jit/runtime_abi.vs sets the why atom from the def's nameId under
`VS_RUNG=why` (slot-49 stamp unchanged). Residency steps (vs src! file-scoped →
preflight-mint → serial lineage mint of jit_wasm.vs + jit/runtime_abi.vs ONLY) are
listed in the draft. Records to mint: vs.jit-wasm, vs.jit.runtime-abi.

## J heavy-queue — firsthand (2026-11-07 14:08 UTC, ssh john@j.slaa.us)

CAP 5; slots held 5/5: cohostinstall, flagship4, u22-lseqport, u22-ltool, wakesleep.
WAITING: u22-lwalk, u22-lportpass, u22-lcore, **u22-lemit (4th)**, u22-lagg, u22-lpscr,
u22-lhint, u22-lengine, u22-lhookfwd, stm-capability, stm-ants, shootout. J load 1.71 —
the gate is slot count + WAITING order, not load. My residency claims slot.u22-lemit
when lwalk/lportpass/lcore have claimed and a slot frees.

NEXT: on J under slot.u22-lemit when it claims (4th in WAITING): check out this
branch, run the draft-why.txt residency steps (vs src! insertions, preflight,
serial mint of jit_wasm.vs + jit/runtime_abi.vs), bank the minted records here,
and hand the coordinator the pair-1 why-read + EMIT-2 corpus list from the test
header. Until then this lane's local scope is complete; L-EMIT-REPORT.md banks
the declaration.
