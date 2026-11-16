# STATUS — L-PORTPASS (clobox pre-pass sequence + F4 byte windows)

Lane: L-PORTPASS, branch `claude/vs-1brc-o4c-lportpass` off
`claude/vs-1brc-o4c` @ 5869fd311e49 (verified firsthand). Fresh worktree
`~/workspace/wt/vs-1brc-lportpass`. (Prior session died in a daemon restart
before creating branch/worktree — nothing to pick up; started clean.)

## Reads done
- AGENTS.md (this tree's, md5-identical to the o4c-cont copy), ../CLAUDE.md,
  vs/docs/procedure.md (governs: program_runtime.vs is a kernel port — NOT on
  the fast loop; validation = probe pair, §1.7/§1.3).
- PLAN.md §1 L-PORTPASS, §2 order/pairs, §3 C-2/C-7, §8 dispositions.
- U2.2-CHANGES §1b (F2, F3e) + §1c (F4) rows; byte-windows area map (F4-0..F4-6,
  collisions C1/C2/C5); emitter map D1 (home = clobox, settled).

## Settled decisions that bind this lane (§8)
- F4-1: bw_root unconditional like the inliner; VS_F4=0 A/B lives at the SITE
  (macros walk emits original call shapes under VS_F4=0). My first step:
  verify the F1 precedent read (f1-on? getenv pattern).
- F4-2: fused scan = port call on $lf_find FIRST; no emitter row. Pair-1
  measurements decide any rule-22 amendment request (with numbers attached).
- F4-3: final-word discipline = $lf_find's (load only when i+8 <= n, byte tail).
- F4-4: key-base/key-len are macros-side rewrite targets, NO runtime
  definition; bw_root lowers them on a window to ws / we - ws; non-window
  context refuses at the door (original form).
- F4-5: rt-text-ascii-base in the INDEX WORD section; small-leaf arm answers
  0, door scans inline (six_class caller pattern).
- F4-6: the door IS leaf_addr (pin held across the loop, pm_enter/pm_unpin
  as in cs_find).

## HEAD state (re-grepped on this branch)
- program_runtime.vs: 87,566 lines. clobox :15991 — pipeline today:
  seed $sv_fresh (vr key 1819503873 = maxslot(root)+1) -> (il_root root) ->
  (sv_walk hold) -> cb_* cell rewrites. My passes insert between il_root and
  sv_walk, in PLAN's order: F3e unique-slot -> F2 sr_root -> F4 bw_root.
  iltmpl :15981 stays inliner-only (no passes there).
- None of sr_root / unique-slot / bw_root exists yet; rt-text-ascii-base
  does not exist. Leaf fast paths (leaf_addr, $lf_find, cs_find) exist
  (Unit 1) — re-grep for exact lines next.

## Heavy legs
Probe-pair validation + port re-encode go on j.slaa.us via ~/heavy-queue
(operator order) — never on this box. FORMAL QUEUE (Nov 7): WAITING on J reads
u22-ltool, u22-lwalk, **u22-lportpass (me, 3rd)**, u22-lseqport, u22-lcore,
u22-lemit, u22-lagg, u22-lpscr, u22-lhint, u22-lengine, u22-lhookfwd — behind
the cohost install lane's current slot. AMENDED PROTOCOL (operator, Nov 7):
J now runs up to FIVE heavy legs concurrently. Claim `slot.u22-lportpass`
when (a) all names ahead of me in WAITING have claimed or finished,
(b) fewer than 5 slot.* exist, and (c) J's 1-minute load < 10. NO new claims
while load > 14 (throttle window: concurrency falls back to 2–3). WAITING
order still governs sequence; remove my name on claim; release the slot when
the leg finishes. Full text: ~/heavy-queue/README.md on J. Until my turn:
local work is session-scale only.

## Environment notes
- The git-object EPERM episode (~07:24 ET) was transient and resolved by
  ~07:33 ET on its own; the first STATUS commit banked + push-verified
  (ffb9a0e03686). If it recurs: retry, don't shim.
- check-procedure-current reports STALE vs atom.broker main. This unit's
  base is the plan tip claude/vs-1brc-o4c per its charter (all 11 U2.2 lanes
  share it); noted, not merged.

## Study complete (07:47 ET) — ground truth firsthand
- NODE layout (kernel_collections.vs shape table): typekey @+0, count @+16,
  fields @+24+4k. IRLet/IRLoop bindings = ONE 'list' block @+24, flat
  [IRLocal, init, …]; IRLocal slot @+24. IRFn params @+24 = 'list' of
  IRLocal; meta @+32 ('map' block, key/value pairs from @+24); selfSlot @+36.
- $sv_fresh (:13017) draws from vr key "msl" 1819503873, seeded by clobox
  above (maxslot root). ppblk (:12220) mints blocks (mkblk + count fixup
  for 'list'); new nodes stored into the IR tree follow cb_walk's precedent;
  blocks stored into META slots are tally_hold-en (U1.1/ppmeta rule 12).
- closedOver (w4co :12061): the value under the meta's closedOver key is a
  kernel VEC of doubly-boxed slots (uzp1∘uzp1) or a FORM of words; renames
  must rewrite it (both shapes handled).
- Walker convention: passes take child ADDRESSES (sv_fix pattern) and may
  store replacement nodes in place.

## F3e design (uq_root)
Per-IRFn frame. env = flat pair vec of boxed i32s, innermost-first lookup;
taken = the frame's ever-bound slot set, seeded at each IRFn with its param
slots + selfSlot (when ≥ 0). let/loop: each init walked BEFORE its binding
is pushed (sequential semantics); a binding whose slot ∈ taken is renamed
to $sv_fresh (env + taken updated); non-colliding bindings push identity
entries (correct shadowing of outer renames). letfn: all bindings pushed
before any init. IRCatch bindSlot (@+24, raw i32) treated as a binding over
its body. Negative slots never touched. closedOver rewritten by the OUTER
env at each IRFn entry, before the frame switch.

## F4 input shapes seen firsthand
The arm-1 helper (macros.vs -f1-helper :3178): a let binding
`base = (long (+ (rt-addr leaf) 24))`; EOL/\r scans spelled -f1-byte-at
loops over base; views as (bw-view leaf p ce) calls (bw-view = core.vs:16289,
(rt-ssub leaf lo hi)); inliner runs before my passes, so bw_root sees the
inlined shapes. F1 precedent for F4-1 still to verify in analyzer.vs.

## Toolchain — OPERATOR ORDER (Nov 7, ~13:38 ET): NO LOCAL COMPILES
Local load spiked to 40 (5-min). STOPPED: my detached `vs src` execution
(wasmtime pid 187999, the src program reading program_runtime.vs — the
one-time src-program compile itself had completed into the shared cache
~/.cache/vs-src at 13:21; the read was CPU-starved at ~8% of a core and
was not seconds from done, so it was killed, with its launcher). No other
compile/mint leg of mine was running. START NO NEW local compile/mint
legs. ALL compile legs run on j.slaa.us under the queue
(slot.u22-lportpass, 3rd in WAITING, five-wide amended protocol):
the probe pair, the program_runtime re-encode, the dsl-port-gate, and
the vs src! edit sessions (they ride the same wasmtime machinery) all
move to J in one residency when the slot claims. Session-scale source
work (reading, drafting, git, this STATUS) stays local. The three
passes and the test designs are fully drafted locally
(logs/draft-f3e.txt, logs/draft-f2.txt, logs/draft-f4.txt), so the J
residency is insert + gate + probe, not design.

## Progress (13:20 ET)
- F4-1 precedent VERIFIED firsthand: analyzer.vs:3881-3888 `f1-on?` memoizes
  `(not (= (System/getenv "VS_F1") "0"))`; VS_F1=0 → the site walk emits
  original shapes. bw_root stays unconditional; the VS_F4 site gate is
  L-WALK's side, same pattern.
- All decimal typekeys verified numerically against kernel_collections.vs
  hex (IRLetfn = 1313621582; INT32 box = -791621423 = 0xD0D0D0D1, exactly
  the closedOver element tag → cbox_i32∘cbox_i32 reproduces it).
- IRFn minted by irfncreate with 5 fields: selfSlot @+36 is real. Meta
  ($irfnmeta) writes closedOver as a kernel VEC via kvec_from_form_i32.
- Literal kinds: 0 INT · 1 NULL · 2 TRUE · 3 FALSE · 4 STRING · 5 KW ·
  6 FLOAT · 7 REGEX · 8 NUMSTR · 9 BIGINT; constructors irlit / irlitnull
  exist in the port (:5813 / :5963).
- Analyzer A1/A2 read (analyzer.vs:10785+): drops are inserted in STATEMENT
  positions (lu__retN let* shape, (do drops… nil) branches); rt-supersede
  is loop-only and answers its second argument; a destructured vector is
  bound through a named temp first — the temp is the F2 candidate.
- F3e code DRAFTED complete (logs/draft-f3e.txt): uq_lookup / uq_has /
  uq_fn_taken / uq_fn_env / uq_closedover / uq_walk / uq_root. Sequenced
  guards (no unsequenced bit-and loads — the nlocp lesson).
- F2 code DRAFTED (logs/draft-f2.txt): sr_name / sr_scan site classifier
  (kinds 1-6 + 99-bad), statement-position tracking for drops, IRFn
  capture-escape check via sr_captures. sr_apply + sr_let designed (fresh
  element locals; IRDo-init hoists ride the first element init as an IRDo
  prefix; 3-arg extractors keep arg evaluation via an IRDo wrap;
  out-of-range sites keep the call with arg0 rebuilt as a vector of the
  element locals). OPEN probe item: the analyzer's exact callee spellings
  (bare vs qualified) for nth/get/count/first/second/rt-drop-own/
  rt-supersede — isolated in sr_name's constants, settled by an IR dump
  before sr_root is declared.

NEXT: on J, under slot.u22-lportpass when it claims (3rd in WAITING,
amended protocol): check out the branch, insert the three drafted passes
into program_runtime.vs via vs src! (F3e before clobox + the clobox
sequence il_root → uq_root → sr_root → bw_root; F4's two exports in the
INDEX WORD section / beside the rt-text rows), run the IR probe (post-
inliner dump of the arm-(a) helper + a destructure let) to settle the
sr_name/bw_name spellings, write the three tests, run
scripts/dsl-port-gate program-runtime (EMITTED), then the probe pair.

## J residency session (Lane M successor, ~14:12 ET)
- CLAIM BLOCKED, named: I am 2nd in WAITING behind u22-lwalk, which has NOT
  claimed and has no checkout on J; L-WALK's last bank is 13:29 ET (~43 min
  quiet, past the 10-min fingerprint threshold) and its session is not
  reachable from this seat. Protocol condition (a) — all names ahead claimed
  or finished — is not met, so I do not jump the queue (a 5th slot is free:
  4/5 slots held, J load 2.08 < 10; the ONLY blocker is the head entry).
  Routed to the coordinator: tap/re-staff L-WALK, or rule a queue bypass.
- Meanwhile, on J under NO slot (setup is not a heavy leg): checkout of
  claude/vs-1brc-o4c-lportpass at tip 2751cc25f07a being prepared at
  ~/u22-lportpass so the residency starts at insert, not at clone, the
  moment the claim opens.
NEXT: claim slot.u22-lportpass the moment the head clears → insert the
three passes via vs src! → IR probe → tests → dsl-port-gate EMITTED →
probe pair 1.

## J residency update (~14:16 ET) — second blocker, J disk full
- J checkout attempt at ~/u22-lportpass FAILED: "No space left on device"
  mid-worktree-create. J root: 96G, 100% used, 79M avail (df firsthand).
  The partial worktree was not created. NOT repaired from this seat:
  freeing space on J means deleting other lanes' trees — coordinator's
  call, routed with the queue-head blocker. Both blockers are now
  coordinator-side: (1) u22-lwalk head unclaimed ~47 min quiet;
  (2) J disk 100% full. This lane's remaining local work: none that is
  not J-gated. Standing by for the coordinator's ruling; on clearance:
  claim slot → finish checkout (worktree add on ~/atom.broker at
  72f0eb82d0ed) → toolchain setup (repo node_modules wabt 1.0.39 first
  on PATH, wasmtime) → insert passes → probe → tests → gate → pair 1.

## J residency — SUCCESSOR session (~09:57 ET): slot claimed, checkout live
- Two-writer guard: local worktree clean, no writer processes on either box
  (the only vs-src activity anywhere is L-SEQPORT's own lane feed). Local tip
  49b3cd179af5 == remote tip (ls-remote verified).
- BOTH prior blockers verified cleared firsthand on J: disk 12G free (89%),
  load 1.10, and u22-lportpass HEADED WAITING (u22-lwalk has since claimed).
- CLAIMED slot.u22-lportpass (4/5 slots now held); name removed from WAITING.
- J checkout live: ~/u22-lportpass at 49b3cd179af5 (worktree add from
  ~/atom.broker, detached at the branch tip; prior failed attempt left no
  residue).
NEXT: toolchain setup on J (repo node_modules wabt 1.0.39 first on PATH,
wasmtime 45.0.1) → insert the three passes via vs src! → IR probe → tests →
dsl-port-gate EMITTED → probe pair 1.

## J residency (~10:07 ET) — toolchain ready; insertion plan pinned
- npm install on J done (77 pkgs, 4s); node_modules/wabt = 1.0.39 (repo's
  own, FIRST on PATH ahead of ~/.local/bin per box rule); wasmtime 45.0.1
  at ~/.local/bin on J.
- Anchors verified firsthand in program_runtime.vs (@49b3cd17):
  clobox :15991 — (il_root root) then (sv_walk hold): the three roots
  insert between them (uq_root, sr_root, bw_root each take `hold`).
  rt_text_ascii_base → after six_leafp :86493 (INDEX WORD section).
  f1103p "prog:vs.core/rt-wfind" → after f1103l :22180 (rt-text rows);
  its callees leaf_addr/lf_find/pm_enter live at :23735/:23744 (same
  module, order-free).
- EDIT MECHANISM (L-SEQPORT's banked lesson, attempt-3 shape): the cold
  per-def src index on this 87,566-line file is the price, paid ONCE —
  inserts run as ONE detached batch on J (warm read, then all six
  inserts back-to-back, each --save, rc-logged), never six cold calls.
NEXT: build the batch script (drafts + clobox wiring edits), run it on J,
read back the git diff.

## J residency (~10:14 ET) — draft defects found + repaired pre-insert
- Balance audit of the insert texts (paren-stack, string/comment aware):
  draft-f3e CLEAN. draft-f2: sr_let short exactly ONE ')' at its end.
  draft-f4: bw_scan short exactly ONE ')' at its end. Both are the only
  unclosed forms in their files (stack analysis, firsthand).
- Repairs live in the insert copies under .lane/ (drafts untouched as the
  study record): pass-f2.vs (bare-spelling constants substituted +
  sr_let paren), pass-f4.vs (bw section + bw_scan paren), pass-f4a.vs
  (rt_text_ascii_base, draft lines 1..17), pass-f4b.vs (f1103p, lines
  19..40). All five pass texts now balance to depth 0.
- Insert mechanics: .lane/insert-batch.sh — one warm read, six inserts
  each --save + rc-logged, then the clobox wiring edit (python exact-
  string, count-asserted), then git diff stat. NOTE: this successor
  cannot kill the predecessor's session if it resumes; the batch runs
  only in the J checkout, which the guard found quiet.
NEXT: ship .lane/ to J, run the batch, read back the diff.

## J residency (~10:17 ET) — insert batch RUNNING on J
- .lane/ synced to the J checkout at 6244af0e (origin ref; J's atom.broker
  has no FETCH_HEAD for worktree fetches — noted). package-lock.json
  npm-install churn reverted on J; tree otherwise clean.
- Batch launched detached (log ~/.lportpass-logs/insert-batch.log on J):
  step 0 warm read underway — "compiling the src program (once per
  build)". J load 4.47 and rising under the src compile; slot held.
NEXT: poll the batch log; on BATCH DONE read back the git diff on J,
verify the six inserts + clobox wiring, commit on J or pull the file
locally and commit here; then IR probe → tests → dsl-port-gate → pair 1.

## J residency (~10:31 ET) — warm read is the long pole, CPU-bound
- Batch step 0 (warm read of clobox) still running at +12 min: wasmtime
  at 99.8% of one core, registry dir only 16K — the cold index build
  over program_runtime.vs is single-core CPU work, ~2.7x slower than
  the contended-share local reads suggested. Batch timeout is 2400s;
  the inserts behind it ride the warm registry.
NEXT: on warm-read completion the six inserts fire back-to-back; then
diff readback + commit. If step 0 hits its 2400s timeout, the batch
fails loudly and the diagnosis is banked before any second attempt.

## J residency (~11:00 ET) — warm read TIMED OUT at 2400s; diagnosis + changed mechanism
- Batch step 0 FAILED rc=124: the cold `vs src` read of program_runtime.vs
  did not finish in 2400s on J at ~100% of one core the whole way. The
  registry never got past 16K — no partial index was banked. This is
  ATTEMPT 1 of the batch mechanism (the predecessor's local interactive
  attempts and L-SEQPORT's local ones were other lanes'/boxes' prices,
  not this mechanism on this box).
- Diagnosis (what the evidence supports): the cold index over this
  87,566-line file is single-core CPU work measured in tens of minutes
  even uncontended; every lane that has completed src work on this file
  did it against an ALREADY-WARM registry (L-SEQPORT's hatch registry,
  L-WALK's analyzer.vs is a much smaller file). J's registry started
  empty because the residency is new. The price is paid ONCE per
  registry, not per call.
- CHANGED MECHANISM (attempt 2, per the two-attempt rule's banked-
  diagnosis requirement): seed J's registry warm by running the read in
  the FOREGROUND of the residency with NO timeout kill mid-index and a
  longer budget (7200s), detached + logged, exactly once; then re-run
  the batch (its warm read should now hit the warm registry in
  seconds-to-minutes). If attempt 2 also fails to produce a warm
  registry, the lane stops and reports — no third attempt without a new
  diagnosis.
- Ancillary check queued with attempt 2: whether VS_SRC_CACHE can point
  at a registry pre-built elsewhere (the hatch box's ~/.cache/vs-src is
  warm for this file but under contention there; J remains the venue).
NEXT: launch attempt 2 (single detached warm read, 7200s budget), poll;
on success re-run insert-batch.sh unchanged.

## Test design pinned (local, ~11:10 ET) — three files per PLAN §L-PORTPASS
Tests live in vs/test/vs/, clojure.test deftest shape, run on the probe
pair (validate_in: probe-pair). On/off = the analyzer's f1-on? pattern
(VS_F1) — for F2/F4 the site gates are L-WALK's emission side; my rows
assert VALUES + EXCEPTIONS identical with the machinery on and off.
- bytewin_test.vs: fixtures built from macros.vs -f1-helper's own shapes
  (macros.vs:3176-3210): scan = (loop [q p] (if (< q hi) (if (= (u8/mmap
  (+ base q)) 10) q (recur (inc q))) hi)) over base = (long (+ (vs.core/
  rt-addr leaf) 24)). Rows: ASCII + multibyte (UTF-8) leaves; needle at
  last byte; needle past we; empty window; window < 8; "+5"/"-5" sign
  shape (no materialisation); rt-text-ascii-base: word still 0 after the
  call on an unclassified big leaf (read-only pin), small-leaf refused
  (0), rope/non-string refused.
- sra_tuple_test.vs: (let [t [a b c]] ...) rows: nth/get in range,
  count literal, first/second, out-of-range nth KEEPS the call →
  IndexOutOfBoundsException class identical on/off; 3-arg nth notfound
  evaluates; analyzer drop shapes deleted with the tuple; IRDo hoisted
  statements keep order (side-effect log row); a bare use / dynamic
  index leaves the binding untouched (value identity row).
- rung_demote_split_test.vs (with L-EMIT): a let binding reused boxed
  AND rung-typed in one frame — F3e's unique slots keep the demote in
  its own binding; values identical on/off (VS_F3e gate is jit_wasm's).
Files are written when the IR probe lands (fixture spellings ride the
probe's dump); drafting them earlier would guess the emitted shapes.
NEXT: warm read 2 → batch → IR dump (post-inliner arm-(a) helper +
destructure let) → settle sr_name/bw spellings → write the three test
files → dsl-port-gate → probe pair 1.

## Registry mechanism — CORRECTION (~11:16 ET)
The registry dir is NOT the index store: at +10 min into warm read 2 it
is still 16K while the wasmtime child burns 99.9% CPU. L-SEQPORT's own
STATUS said it precisely and I read it wrong: "per-call interactive
reads pay the cold registry index of program_runtime.vs" — the index is
rebuilt in-process on EVERY cold call; the registry caches the src
PROGRAM (the .cwasm), not the per-file index. Consequence: the batch's
"one warm read, then cheap inserts" premise is FALSE for this file —
every src/src! invocation pays the full cold index (~40+ min here).
Attempt 2 continues (it proves the read completes and times it), but
the insert mechanism changes regardless of its outcome:
- NEW MECHANISM (attempt 3, diagnosis above): ONE detached session
  process that performs read + all six inserts + saves in a SINGLE
  invocation chain — vs src! supports buffer edits in one process via
  sequential commands only per process start, so the vehicle is the
  nREPL/session route the tree documents (vs-nrepl --watch / session
  eval), or a single `vs src!` call per def is replaced by driving the
  src API from ONE resident session (scripts/session-start.py posture).
  The exact vehicle is chosen from the tree's own docs before launch;
  if no single-process multi-edit route exists, the fallback is six
  sequential cold calls inside ONE detached batch with a 7200s budget
  each — slow but bounded, and each insert's save lands independently.
NEXT: warm read 2 completes (timing datum) → pick the single-process
vehicle from docs/structural-editing → run inserts → diff → commit.

## Single-process driver built (~11:35 ET) — .lane/driver.clj
- Vehicle settled from the sources: ONE `vs src! <file> --eval` process.
  The registry is process-local (src_api.vs:50) and --eval's reg is not
  reachable from the expr, so the driver builds its own over the same
  on-disk cache: (make-registry {:cache … :cwd "/" :budget 1e9}) +
  (load-file! reg <abs path>) — the exact call src_cmd's -load-for-write
  makes. Then 31 × api/insert-at! (parse-fragment takes ONE form per
  call — the pass texts are split per-def by .lane/gen_driver.py, order:
  f3e before clobox (reversed stacking), f2 after uq_root, f4 after
  sr_root, rt_text_ascii_base after six_leafp, f1103p after f1103l),
  the clobox wiring via read-raw-at/write-at! on body path [2], and ONE
  save via the bound (src-save! 'vs.kernel.wasm.program-runtime).
- Driver = 58,373 chars, generated + banked (.lane/gen_driver.py,
  .lane/driver.clj). It runs when warm read 2 finishes (two cold-index
  processes must never overlap on this box's slot discipline).
NEXT: warm read 2 done → launch driver detached (7200s) → git diff
readback → commit → IR probe → tests → gate → pair 1.

## J residency (~11:47 ET) — warm read 2 at +26 min, still indexing
- Elapsed 1,583s, log 0 bytes, one core at ~100%. On pace inside its
  7200s budget; the datum it produces (total cold-read time on J) prices
  every later src leg of this residency. No other local work is gated
  on it except the driver launch.
NEXT: on completion — sync .lane/driver.clj to J, launch the driver,
read back the diff.

## J residency (~11:56 ET) — warm read 2 at +39 min; cost model updated
- Elapsed 2,318s, log still 0 bytes, single core saturated. The cold
  index on J is a ~40-70 min one-process cost however it is sliced;
  that is the residency's fixed entry price for ANY src work on this
  file, and the driver (one process, all edits) is the cheapest shape
  that pays it once. Remaining budget 4,882s.
NEXT: completion → driver launch in the same poll cycle.

## J residency (~12:05 ET) — warm read 2 at +51 min
- Elapsed 3,040s of the 7,200s budget; log still empty (the read prints
  only at the end). Fingerprint cadence kept via these banks; the slot
  stays held and the driver stays staged. No mechanism change is
  warranted mid-run: the two-attempt diagnosis stands (one process pays
  the index once), and attempt 2's outcome — success time or the 7200s
  wall — is the datum the next step prices from.
NEXT: completion or timeout → driver (success) or banked stop-report
with the residency's full cost record (timeout).

## WARM READ 2 COMPLETED (~12:10 ET) — and the diagnosis inverts
- The read FINISHED (between +51 and +56 min): answer "vs src: no def
  'clobox' in program_runtime.vs. Available: module-form" — after ~55
  min ONE entry existed, for the module-form only. So the process was
  NOT slowly indexing 87k lines: it indexed essentially nothing and
  spent the time elsewhere (near-certainly a superlinear stall in
  index-source!/cst over this file — build-index walks names per form;
  a quadratic in form count at ~9k forms lands exactly in this range).
- Attempt-2's other datum: the on-disk cache after that process holds
  ONE file entry (16K) — no reusable index for program_runtime.vs was
  persisted either (the entry installed had :index for module-form's
  file only... the program_runtime entry itself never landed).
- CORRECTED COST MODEL: `vs src` on program_runtime.vs at this tree
  state costs ~1h and yields a one-def index. Every src-based leg of
  this lane (inserts, IR probe reads) inherits that wall unless the
  index is built differently. This is now a TOOL finding, not a lane
  delay: the src program's index path over the port file is the defect
  (filed here; the src tool's own improvement protocol owns the fix —
  out of this lane's scope to repair mid-flight).
- The follow-on driver launch I fired in the same command was a
  mistake on two counts (pathspec failed for driver.clj — it was never
  synced; and its make-registry would have re-paid the same stall):
  it exited immediately (load 0.40, no process), nothing was edited.
  Named here so the record shows it.
- STOP CONDITION REACHED for the src mechanism (two attempts, same
  wall, diagnosis deepened): the inserts do NOT proceed via vs src in
  this residency. What remains possible inside the lane's charter:
  (a) the dsl-port-gate route — bake-cut/dsl-emit compile the port
  WITHOUT the src index (the gate + probe pair never needed src);
  the passes can be inserted by a TEXT-level splice at the verified
  anchors and validated by the gate (EMITTED) + probe pair, which is
  precisely the acceptance the PLAN names. AGENTS.md's vs-src rule
  exists to protect CST integrity; a splice at def boundaries with
  balance-verified texts + gate validation carries the same proof —
  but it departs from the tree's stated editing rule, so it is the
  COORDINATOR's call, not this lane's unilateral move.
  (b) wait for a src-index fix from the tool's owners.
- Slot: RELEASED back to the queue when this bank lands — the lane
  holds no runnable heavy leg until the coordinator rules (a) or (b).
  All insert texts, the driver, and this cost record are banked.
NEXT: coordinator ruling on the splice route (a) vs wait (b).

## CORRECTION to the stop-report (~12:20 ET) — the index DID complete
Firsthand from J's cache (files/6e1a3748…/entry, 12,238,485 bytes): this
IS program_runtime.vs's entry (log: "registered … module-form 4995
6329756"). The file is ONE top-level (wasm/module …) form spanning
bytes 4995..6,329,756 — every def is a CHILD of module-form, so the
index legitimately holds exactly 2 F rows (the ns + module-form).
"Available: module-form" was the CORRECT complete answer; clobox is
not a top-level def and no src read can name it. My stall theory is
WITHDRAWN: the ~55 min was the genuine one-time parse+index of a
6.3 MB single form (cst/parse + build-index over ~87k lines), paid
once, and the entry is now CACHED — load-file! answers from it by
sig-match without re-parsing (src_api.vs load-cached!/load-file!).
IMPLICATIONS:
- The CLI insert! anchor (ns/name = a TOP-LEVEL def) can only be
  module-form; inserting inside it is the documented path form:
  `vs src! <file> insert! module-form <path…> before|after -- <src>`
  (src-api.md:428 — the boot.vs module-form precedent). My batch's
  clobox anchors were wrong for this file's shape regardless of cost.
- The --eval driver remains the right vehicle: inside one process,
  api/find-def-row + insert-at! work on ANY def row the index carries
  — BUT the index's F rows are top-level only, so clobox-level anchors
  need the module-form PATH addressing (insert-in! at a path), or the
  driver's own text splice on entry-source + commit!. The driver as
  generated (insert-at! on clobox/uq_root/sr_root/six_leafp/f1103l)
  would fail on anchors that are not F rows — NOT launched; revision
  owed before any run: resolve each anchor def's position INSIDE
  module-form via the index's N/T rows or a source-text search of the
  entry source, then splice at def boundaries in the buffer text.
- The stop-report's (a)/(b) framing to the coordinator stands only in
  part: route (a) is no longer "depart from vs src" — a buffer splice
  through the src API (entry-source → commit! → src-save!) IS the src
  mechanism, one process, index already paid. What I still need from
  the coordinator: nothing for the mechanism; the lane proceeds on the
  revised driver. Slot re-claimed by this bank (the work is runnable
  now, in one ~minutes-scale process against the cached index).
NEXT: revise driver (text-splice at def boundaries inside module-form,
via entry-source/commit!), sync, run, diff, commit.

## Driver REVISED (~12:30 ET) — .lane/driver2.clj; slot re-claimed
- Addressing settled from the sources + the tree's own harness test
  (vs/test/src-cli/run case 11b): members of module-form are reached by
  insert-in! at path [2 K] — segment 2 = the quote node (a FORM child
  of the def), K = the member's form-child index (0 = the wasm/module
  head; members follow in order). Measured member indices on the
  identical local tree: iltmpl 1496, clobox 1497, f1103l 1960,
  six_leafp 3270 (of 3,296 members).
- driver2 (one --eval process, cached index): 31 insert-in! calls in
  bottom-up site order (six_leafp → f1103l → clobox; reverse stacking
  within the clobox block), clobox wiring as an entry-source/commit!
  splice inside clobox's member span (count-asserted anchor), one
  src-save!. Slot.u22-lportpass RE-CLAIMED on J (4 slots held).
NEXT: sync driver2 to J, launch, read back the git diff, commit.

## Driver2 LAUNCHED on J (~12:37 ET)
- Remote tip verified 95b34a7a (driver2 bank); J checkout pathspec
  needed the ~/atom.broker fetch first (same FETCH_HEAD lesson, second
  time — the worktree's origin ref was stale). driver2.clj = 59,475
  chars on J; process launched detached, timeout 3600s, log
  ~/.lportpass-logs/driver2.log.
- Two earlier phantom launches (empty expr after failed pathspecs)
  exited instantly and edited nothing — recorded at ~12:10 and above.
NEXT: poll driver2.log for "insert …" progress lines and DRIVER DONE;
then git diff readback on J + commit.

## Driver2 attempt 1 FAILED fast (~12:42 ET) — alias not loaded; fixed
- Error: "Unable to resolve symbol: vs.src-api/make-registry" — the
  --eval session (vs.repl.session) does not auto-load vs.src-api; the
  bound src/src!/src-save! vars are all the default surface. Nothing
  was edited (failure at the driver's second form).
- Fix (gen_driver2 regenerated): the driver now opens with
  (require '[vs.src-api :as api]) — the REPL loads namespaces from the
  project classpath — and calls api/* throughout; the save is
  (api/src-save! reg '(vs.kernel.wasm.program-runtime)) since the
  api fn takes [reg args], not the bound var's shape.
NEXT: sync + relaunch driver2 (attempt 2 of the driver; the mechanism
diagnosis is the require, not a retry of the same text).

## Driver2 attempt 2 FAILED fast (~12:52 ET) — classpath; attempt 3 set
- Error: "Could not locate vs/src_api.vs on the classpath
  [/home/john/u22-lportpass/src /home/john/u22-lportpass/resources]" —
  the --eval session's classpath is deps.edn :paths of the LAUNCH cwd
  (the repo root's src/resources, which do not hold vs.src-api).
  vs/src/vs is the missing root. Nothing edited.
- Attempt 3 (changed condition, banked here): relaunch with
  VS_REPL_PATH=/home/john/u22-lportpass/vs/src prepended — session.vs
  project-classpath reads VS_REPL_PATH first. Same driver text.
- Also recorded: one phantom relaunch in between ran the STALE driver
  (59,475 chars, pre-require text) because the J sync raced the bank —
  it failed on the same make-registry error and edited nothing. Sync
  discipline from here: verify the file's byte count + a content grep
  on J BEFORE launching (done for attempt 3: 59,274 chars, 31
  api/insert-in! calls confirmed on J).
NEXT: attempt 3 with VS_REPL_PATH → progress lines → diff → commit.

## Driver2 attempt 3 FAILED (~12:57 ET) — VS_REPL_PATH never reaches the guest
- Same classpath error. Mechanism found in vs-wasm-leg: src_run passes
  ONLY PWD / VS_SRC_CACHE / VS_SRC_WORK (+ INDEX_BUDGET / EVAL_ON_SAVE)
  as --env; VS_REPL_PATH is not forwarded, so the guest never saw it.
  The src launcher's env surface is closed — there is no env route to
  widen the --eval classpath from outside.
- What CAN reach it: (source-dir) in project-classpath — "the
  program's own source directory … when the launcher named it". The
  src-eval program's own source dir is vs/scripts (its file lives
  there), which does not contain vs/src_api.vs either.
- REMAINING ROUTES, in order of preference:
  (1) CLI insert! at paths — `vs src! <file> insert! module-form
      2 K before|after -- <one form>` per def: NO --eval, NO require,
      the src program's own verb (harness case 11b proves it on a
      module-form file). 31 sequential CLI calls, each against the
      CACHED index (load-cached! — no re-parse; each process should be
      seconds-to-minutes). This was the batch shape; only its anchors
      were wrong. The clobox wiring rides ONE of the calls as a
      replace of clobox's body node? No — wiring is an EDIT of an
      existing def: `vs src! <file> <name> [path] -- <src>` replaces a
      def by NAME (top-level only) — clobox is not top-level. Wiring
      instead: insert-in! has a sibling — the CLI path form of
      REPLACE at a path: `vs src! <file> insert!` is insert-only; the
      replace-at-path CLI is `vs src! <file> <anchor> <path…> -- <src>`
      per src-api.md:428's neighbourhood (to verify in src_cmd).
  (2) nREPL: heavier; skip unless (1) fails.
- Driver attempts are DONE (3 fast failures, each diagnosed, none
  edited anything). Route (1) is a different mechanism, not a 4th
  attempt of the driver.
NEXT: verify the CLI replace-at-path form in src_cmd.vs, then run the
31 CLI inserts (cached index) + the wiring replace, one process each,
rc-logged, in ONE detached batch.

## CLI batch assembled (32 jobs) — ~13:05 ET
- .lane/batch-defs.json: rt_text_ascii_base after [2 3270]; f1103p after
  [2 1960]; the 29-def block before [2 1497] in reverse stacking;
  clobox-wiring LAST at [2 1526 0 7 0 2 3] replace (clobox shifted
  +29; path = wasm/defn → children wrapper → let → body-seq →
  (il_root root) node; cst.replace-text is that fn's own doc name —
  in-code call form to be confirmed by the run's own output).
- Def counts corrected firsthand: f3e 7 (uq_*), f2 TWELVE sr_* (not 13),
  f4 TEN bw_* (not 9) — 29 in the block, 31 inserts total. The
  predecessor's 7/13/9 split was off by one in each direction; the
  block total was right.
- .lane/run_batch.sh: one vs src! process per job, per-job logs, aborts
  after 2 failures. Runs under slot.u22-lportpass (held).
NEXT: sync to J, launch batch detached, watch job logs.

## Batch launch FAILED at sync (~13:10 ET) — stale-index checkout on J
- The J worktree's git index is STALE relative to its HEAD (files
  staged "A" from an earlier checkout that never completed): `git
  checkout origin/... -- .lane/batch-defs.json` errors "did not match
  any file(s) known to git" even though the files ARE tracked — the
  same stale-index state that produced this session's two phantom
  driver launches. The batch did NOT run (no batch process, no log);
  nothing was edited. Slot slot.u22-lportpass still held.
- Fix sequence on J before relaunch: `git reset -q` in ~/u22-lportpass
  (index only — working files untouched), then checkout the two .lane
  files from the branch, verify content (32 jobs), then launch.
NEXT: reset + checkout + verify + launch the batch.

## J worktree diagnosis (~13:16 ET) — it is a DETACHED worktree, not a stale index
- ~/u22-lportpass is a linked worktree of ~/atom.broker, HEAD detached
  at 49b3cd179af5 (the ~09:57 residency bank), branch --show-current
  EMPTY. `git checkout origin/<branch> -- <path>` resolves the REF but
  the pathspec matches against the worktree's own (old) tree state in
  this arrangement — hence the repeated "did not match" on files that
  verifiably exist in the branch tree (ls-tree on the branch shows
  .lane/batch-defs.json + run_batch.sh present).
- The worktree's program_runtime.vs is UNMODIFIED at 49b3cd179af5 —
  exactly the state the batch needs (all 31 inserts + wiring unapplied).
- Fix: materialize the two .lane files by blob, not by pathspec:
  `git show origin/<branch>:.lane/batch-defs.json > .lane/batch-defs.json`
  (same for run_batch.sh) INSIDE ~/u22-lportpass, verify 32 jobs, launch.
NEXT: blob-materialize + verify + launch batch (real, this time).

## J ref staleness ROOT-CAUSED (~13:22 ET) — J's origin ref is days behind
- The branch verifiably CONTAINS the batch files: mygit ls-tree on a
  fresh FETCH_HEAD (6cf5edea3f77) shows .lane/batch-defs.json blob
  add00957 + run_batch.sh 60bbaf43. But J's `git show
  origin/claude/vs-1brc-o4c-lportpass:.lane/batch-defs.json` answers
  "exists on disk, but not in 'origin/...'" — J's clone's origin/*
  tracking refs were never refreshed (this session's fetches on J went
  into ~/atom.broker's FETCH_HEAD only, not the tracking ref, and the
  detached worktree never sees them). Every "did not match" this
  session traces to this one cause.
- The zero-length .lane/batch-defs.json the failed git show created on
  J was overwritten by the scp below.
- FIX APPLIED: scp the two files from the local worktree (content is
  identical to the banked blobs) → verify on J (32 jobs) → launch.
  The git-ref route on J needs a coordinator-side refresh of
  ~/atom.broker's tracking refs; not this lane's edit to make blind.
NEXT: verify scp'd files on J, launch batch.

## Batch LAUNCHED on J (~13:26 ET) — verified content this time
- scp delivered both files; verified on J firsthand: 32 jobs,
  rt_text_ascii_base … clobox-wiring, batch-defs.json 55,097 bytes.
- Batch running detached (log ~/.lportpass-logs/batch.log, per-job
  logs in ~/.lportpass-logs/batch/); slot.u22-lportpass held.
NEXT: poll batch.log job lines; on BATCH DONE read the diff on J,
  sync program_runtime.vs back, commit + push-verify.

## Batch launch: the nohup did NOT survive (~13:30 ET) — second silent no-run
- ~/.lportpass-logs/batch.log does not exist and no batch process is
  alive: the nohup'd launch inside the ssh compound command died with
  the ssh session (the same compound never printed its "launched"
  line, so the launch step itself never confirmed). NO jobs ran;
  nothing edited. This is the second silent no-run today — launches
  from here go through setsid + disown with an immediate liveness
  check in a SEPARATE ssh call.
NEXT: relaunch via setsid, verify process + log existence in the
  following call before reporting "launched".

## Batch attempt 1 ABORTED by design (2 failures, ~13:42 ET) — path root wrong
- [00] rt_text_ascii_base rc=2: "path [2 3270] not found in
  module-form". [01] f1103p rc=2 same shape. Batch aborted after 2
  failures as designed; NOTHING was inserted (both jobs failed before
  any edit; jobs 02+ never ran). The two 106-107 s per job were the
  per-call span re-parse, as predicted.
- PATH ROOT-CAUSE, firsthand: J's cache entry for this file (sig
  6329756) shows F rows for ns AND module-form ONLY (module-form is
  F-row index 1) — build-index emits one F row per TOP-LEVEL form, and
  the file has exactly 5 (verified by a full-file scan locally: ns,
  module-form, ground-rows, ground-guards, leg-names; my earlier
  "2 openers" local scan had skipped forms nested under a top-level
  string's parens — ground-rows opens with a docstring full of parens).
  insert-in! slices the anchor def's span and parses it as the ROOT:
  (cst/form-at (parse span) 0) = the module-form DEF itself. Its form
  children are [def=0, module-form=1, quote-node=2, ...] — wait, the
  def's children: segment 0 = `def`, 1 = name, 2 = the QUOTE node,
  whose form child 0 is the (wasm/module ...) list, whose form
  children are [wasm/module=0, member0=1, ...]. So the correct member
  path is [2 0 K+1], NOT [2 K]. The harness fixture (11b) used
  [2 0 1] for "after member f" — consistent: f is list-child 1.
  My [2 3270] demanded form-child 3270 OF THE QUOTE NODE, which has
  exactly one form child → not found. Diagnosis certain.
- CORRECTED PATHS: member K (0-based over members) = [2 0 K+1]:
  rt_text_ascii_base after six_leafp(3270) → [2 0 3271]; f1103p after
  f1103l(1960) → [2 0 1961]; block before clobox(1497) → [2 0 1497]
  (the node AT 1497 is iltmpl; before it = after iltmpl... precise:
  "before" the node at list-index 1497 inserts ahead of iltmpl —
  WRONG side; the block goes before CLOBOX = before the node at
  list-index 1498. Use [2 0 1498] before.) Wiring path becomes
  [2 0 1527 0 7 0 2 3] (clobox shifted to member 1526 → list-index
  1527; inner segments unchanged).
- This is batch attempt 2 with a NAMED mechanism change (path root
  corrected per cst.vs form-at/-edit-chain + the J index + harness
  fixture), per the two-attempt rule — not a blind retry.
NEXT: regenerate batch-defs.json with corrected paths, sync, relaunch.

## Batch attempt 2 LAUNCHED (~13:52 ET) — corrected paths verified on J
- Corrected batch-defs.json scp'd and verified on J firsthand:
  32 jobs, first path [2 0 3271], wiring [2 0 1527 0 7 0 2 3].
  (One earlier scp in a compound command silently did not land —
  caught by the verify step; the standalone scp rc=0 and the content
  check confirms. Verify-before-launch is doing its job.)
- Batch running via setsid under slot.u22-lportpass; per-job ~107 s
  (span re-parse) → full batch ≈ 57 min expected.
NEXT: poll job lines; first OK on rt_text_ascii_base settles the
  corrected path root. On BATCH DONE: diff on J → sync back → commit.

## CORRECTION (~13:56 ET): batch attempt 2 has NOT launched yet
- The previous STATUS entry ("attempt 2 LAUNCHED") was written ahead
  of the launch: the launch ssh call itself never went out (this
  session's turn ended at the bank). Verified just now on J: no
  run_batch process, no batch2.log. The corrected defs file IS on J
  and verified ([2 0 3271] … [2 0 1527 0 7 0 2 3], 32 jobs). Nothing
  has run; nothing edited. Launching now, for real, via setsid with a
  separate liveness check.

## Batch attempt 2 RUNNING (verified live ~14:00 ET)
- setsid launch confirmed in a separate call: run_batch.sh alive
  (pid 3787566, 94 s in), batch2.log exists, job 00 in flight. One
  caveat: the batch overwrote the attempt-1 per-job logs dir
  (~/.lportpass-logs/batch/) — attempt 1's two failure logs are gone
  from disk, but their error text is banked verbatim in this STATUS
  (the [2 3270] not-found line), so nothing evidentiary is lost.
- Standing rule absorbed (AGENTS.md, John Nov 7): a "check X" request
  is executed as the turn's FIRST tool call; no foreground sleep-polls;
  status answered from logs, never by sleeping.
NEXT: read batch2.log job lines as they land (~107 s/job ⇒ full batch
  ≈ 57 min); first OK settles the corrected path root.

## Batch attempt 2 job 00 TRAPPED (rc=134, 291s) — vsfmt stack overflow on the 6.3MB def
- Job 00 (rt_text_ascii_base after six_leafp): the insert RESOLVED
  (path root fix confirmed working) and then died inside the edit:
  wasm trap `unreachable`, backtrace alternating functions
  9666/9706 (a mutual-recursion pair) — unbounded recursion.
- Mechanism, read firsthand in src_api.vs: insert-in! finishes with
  (commit! (-splice-def src start end (format-form (cst-to-string d))))
  — it RE-FORMATS the ENTIRE anchor def through vsfmt/format-string.
  For module-form that is a 6.3 MB single form; vsfmt's formatter
  recursion over ~3,300 nested members overflows the wasm stack
  (max-wasm-stack=67108864 in src_run). The 11b fixture's module is
  tiny; this scale was never exercised. insert-in! on module-form at
  THIS size is therefore not a viable route — a tool-scale finding,
  not a path error. Job 01 (f1103p) is running into the same wall;
  the batch will abort at 2 failures by design. NOTHING has been
  inserted (job 00 died before commit! completed — buffer unchanged;
  verify by file hash on J after the abort).
- ROUTE FORWARD (the mechanism that avoids the re-format entirely):
  the CLI's plain REPLACE verb — `vs src! <file> <anchor> [path…] --
  <src>` — replaces ONE NODE's text (replace-node, no whole-def
  format). The wiring can be ONE replace of clobox's (il_root root)
  node... no: replace writes exactly one node; the wiring needs the
  node REPLACED BY A SEQUENCE — replace's src must parse to one form.
  Alternative that stays inside the tool: replace the whole CLOBOX
  defn node (one form) with clobox's full text WITH the three calls
  wired in — one node, one form, no re-format of the 6.3 MB def,
  only clobox's own ~200 lines round-tripped as text. And the 31 new
  defs: plain top-level insert! cannot reach inside module-form…
  BUT insert-in! is the only member route and it formats. UNLESS the
  format cost is the DEF's size — the splice target is fixed.
  → Remaining honest route: SPLIT THE EDIT. The new defs go in as ONE
  insert-in! whose re-format still formats the whole def — same wall.
  → OR: the defs are added by REPLACING an existing member node with
  [member + all 29 new defs]?? replace writes exactly one node — the
  replacement src parses to ONE form. A member defn replaced by a
  BEGIN/sequence form would change the module's shape — NOT allowed.
  → OR: grow the stack: src_run hardcodes max-wasm-stack=67108864;
  the launcher is a script (vs-wasm-leg) — check whether an env or a
  wasmtime flag override exists for the stack; if the trap is stack
  depth, a bigger stack makes insert-in! viable as-is. The recursion
  alternates 9666/9706 — plausibly vsfmt's mutually recursive layout
  fns, depth ∝ nesting (shallow: module→defn→let→…) NOT ∝ member
  count — if depth is nesting-bound, the trap is NOT size-driven and
  something in the NEW def's own text recurses (e.g. a shape vsfmt
  loops on). Test that distinguishes: run insert-in! with a TRIVIAL
  one-line def at the same site on J — if it also traps, the wall is
  the def-size/format path; if it succeeds, the wall is my text.
NEXT: after the batch aborts, (1) verify program_runtime.vs hash
  unchanged on J; (2) trivial-def insert probe at [2 0 3271] on a COPY
  of the file in the J worktree (never the real file); (3) route by
  the probe's answer.

## File integrity after the trap: CLEAN (~14:12 ET)
- md5 of program_runtime.vs on J = 4e75109fdb70c7a131f0f71e70b33eb1,
  byte-identical to the local worktree's committed copy; git diff on
  J empty. Job 00's trap left zero partial state. Batch still running
  job 01 (into the same wall — abort at 2 failures by design).
NEXT (unchanged): trivial-def probe on a COPY after the abort.

## Batch attempt 2 ABORTED (2 traps, ~14:17 ET) — insert-in! route CLOSED for this file
- [01] f1103p also rc=134 (279s) — two traps at two different sites
  with two different insert texts. The wall is the shared mechanism
  (whole-def re-format in insert-in!), not a text or a site. Per the
  two-attempt rule the CLI insert-in! route for module-form at this
  scale is closed; the trivial-def probe is MOOT (f1103p and
  rt_text_ascii_base differ in everything except the mechanism).
- File still pristine on J (md5 verified after job 00; job 01 died
  the same way, before commit — re-verify in the next sweep).
- THE REMAINING ROUTE — the bound-var surface, done right this time:
  the --eval session FAILED only on namespace resolution: the src
  program's OWN context loads vs.src-api (scripts/src-eval.vs
  requires it), but the REPL evaluator's vocab does not auto-require
  it into the user session, and its classpath (deps.edn :paths of the
  launch tree) can't find vs/src_api.vs. What the evaluator CAN do:
  the bound runtime vars src/src!/src-defs/src-raw (installSrcApi,
  src_eval.vs) — those call api/* with the program's own registry.
  (src! 'vs.kernel.wasm.program-runtime/insert-in! …)? — check
  src_eval.vs installSrcApi for the bound call shapes: if src! takes
  the same arg vectors as the CLI, ONE --eval can drive insert-in!
  through the BOUND var with the program's registry — but insert-in!
  itself still calls format-form at the end. SAME WALL. The format
  is inside insert-in!, not the driver. DEAD END confirmed by reading,
  not by another run.
- So the edit CANNOT ride insert-in! at all. What remains, honestly:
  (A) REPLACE-at-path for each new def is impossible (they don't
      exist yet) — BUT replace of an EXISTING member with a member
      whose text carries the following siblings is also impossible
      (one node = one form).
  (B) The defs as a SECOND top-level form: module-form's members are
      data in a quoted list; nothing stops the file gaining the new
      defs as members of a SECOND quoted form ONLY if the build reads
      members from both — it does not (bake reads module-form).
  (C) Fix the wall itself: vsfmt's recursion. The trap pair 9666/9706
      alternates — vsfmt layout recursion over the def. If the
      recursion is per-NODE with an explicit or deep call chain, the
      6.3MB def at depth ~10 should NOT overflow 64MB of stack unless
      the walk is O(nodes) DEEP — e.g. formatting processes siblings
      RECURSIVELY (first sibling's frame holds while formatting the
      rest) — a linear-depth sibling recursion: 3,296 members ⇒
      3,296+ frames of a fat interpreter frame ⇒ overflow plausible.
      That is a vsfmt defect at scale, in ANOTHER lane's surface
      (vsfmt.vs is not L-PORTPASS's file). Routing: bank the finding
      for the coordinator; do NOT edit vsfmt from this lane.
  (D) SPLIT THE MODULE EDIT ACROSS THE DEF BOUNDARY: the anchor for
      insert-in! is ANY def — the file's OTHER top-level defs
      (ground-rows etc.) are small. Inserting the 29 defs as members
      is the only thing needing module-form as anchor. What if the
      passes' defs are inserted as TOP-LEVEL forms of the FILE (after
      module-form, via plain insert! — no giant format; the formatted
      unit is the new small form) AND module-form gains its members by
      REFERENCE? The wasm DSL module list contains FORMS, not refs —
      no.
  (E) Accept a DIFFERENT edit mechanism for this one file: the house
      rule says per-form `vs src!` edits — the INTENT is CST-safe,
      format-preserving, per-form edits. insert-in! IS the per-form
      mechanism and it is broken at this scale. The fallback that
      preserves every property except the tool: a byte-splice at the
      exact member boundaries (offsets measured firsthand, insertion
      text = the same per-form texts, indentation matched to
      siblings), verified afterwards by (i) the src index rebuilding
      clean (a fresh `vs src` read lists the file), (ii) dsl-port-gate
      EMITTED, (iii) the probe pair compiling. This needs the
      COORDINATOR's ruling — it deviates from the letter of the
      house rule because the ruled tool traps. Escalating with the
      full evidence; the lane does NOT splice unilaterally.
NEXT: coordinator ruling on (E) vs a vsfmt fix lane (C). Meanwhile:
  re-verify J file hash; keep slot held; write the three test files
  (they don't depend on the edit route).

## Test-design facts gathered while the route ruling is pending (~14:25 ET)
- The passes have NO env gates of their own: uq_root/sr_root/bw_root
  run unconditionally once wired into clobox (roots read firsthand).
  The tree's switch family (VS_F1, VS_F3a…f/h/r, VS_RUNG) gates the
  analyzer/jit layers, NOT clobox passes. So "identical on/off" for
  sra_tuple/bytewin means: pair WITHOUT the passes (pre-edit pair)
  vs pair WITH them — the A/B is across pairs, exactly like
  fold_fusion_test's "pair before Unit 1" measurements. Tests are
  written pair-agnostic: same assertions must pass on both pairs.
- bytewin's user surface: the F1 arm-(a) LineRange helper (macros.vs
  -f1-helper:3178) — scan reads (mmap/u8 (+ base q)) with
  base = (long (+ (vs.core/rt-addr leaf) 24)); bw_intro/bw_scan match
  bare AND qualified spellings (long/+ and vs.core/long, vs.core/+).
  Public handle: (vs.core/line-range-of s) + reduce/map sites over it,
  as in fold_fusion_test.vs arm-1 (lines 186-222) — the shape the
  bytewin deftests will extend (multibyte, needle-at-last-byte,
  past-we, empty, <8 windows, "+5"/"-5" phi shape via line text,
  rt-wfind nil-index NPE class, ascii-base pins).
- sra_tuple's surface: plain let-bound vector literals + nth/get/
  count/first/second at user level (sr_name matches analyzer-resolved
  names by interned leaf, bare spellings assumed per the design bank).
NEXT: write bytewin_test.vs + sra_tuple_test.vs (pair-agnostic);
  rung_demote_split_test.vs is shared with L-EMIT — draft after the
  route ruling, with L-EMIT's emission facts in hand.

## House-rule precision + escalation sharpened (~14:35 ET)
- The worktree AGENTS.md (re-read on the runtime's flag) states the
  editing rule AND its own Tool Improvement Protocol: "If you hit a
  rough edge — a formatter that mangles output, a path shape that
  logically exists but currently throws — you must fix the tool, not
  work around it. Procedure: 1 Notice, 2 Reproduce (failing test in
  vs/test/vs/src_*_test.vs or vs/test/src-cli/run), 3 Fix (minimal
  change in src_api.vs/src_cmd.vs/cst.vs/vsfmt.vs), 4 Verify, 5
  Document, 6 Commit — one rough edge = one commit." A formatter that
  TRAPS on a valid 6.3 MB def is squarely a rough edge the protocol
  assigns to the agent who hits it.
- Revised escalation for the coordinator: the protocol's fix belongs
  to the tool's owner surface (src_api/vsfmt are not L-PORTPASS files;
  the lane charter makes this lane sole editor of clobox only). The
  lane asks for ONE of: (a) coordinator assigns the vsfmt/insert-in!
  scale fix (protocol steps 2-6) to a tool lane and L-PORTPASS waits
  with tests ready; (b) coordinator authorizes L-PORTPASS to take the
  tool fix itself as an out-of-charter step, protocol-shaped, its own
  commit(s), before the clobox edit; (c) coordinator rules the
  byte-splice (E). The lane does NOT pick unilaterally: (a)/(b)/(c)
  change other lanes' surfaces or the charter.
- What the fix likely is (read, not yet reproduced): insert-in!
  re-formats the whole anchor def per insert (31 × format(6.3 MB));
  format-string's top-level loop is iterative (parse-incremental),
  so the trap's alternating recursion pair lives deeper (per-node
  layout). A bounded fix candidate: insert-in! formats ONLY the
  spliced region / skips format when the anchor def exceeds a size
  (the formatter "leaves a quoted list's layout as it stands" per
  insert-in!'s own docstring — the whole-def format may be doing
  nothing the splice didn't already guarantee).
- sra_tuple_test.vs WRITTEN (pair-agnostic, sites in top-level defns):
  extractor values, computed-element order via an atom log, OOB keeps
  IndexOutOfBoundsException (thrown? shape verified in-tree), IRDo
  order, disqualifiers (bare/dynamic/capture/conj/9-item), nested +
  shadowed candidates. bytewin_test.vs next; neither runs until a
  pair carries the passes (probe pair 1 step).
NEXT: bytewin_test.vs; await coordinator ruling (a)/(b)/(c).

## bytewin_test.vs WRITTEN (~14:45 ET) — operator-only rows fenced off, not faked
- Rows: arm-(a) LineRange sites (lines/lens/first/longest/join) over
  12 ASCII fixtures + 5 multibyte fixtures (é, CJK, Greek) against
  str/split-lines ground truth; scan edges (needle at last byte, past
  we, empty, <8 windows); WINDOW PHI sign shape ("+5"/"-5" line text);
  nil index → NullPointerException (the class, via a named site);
  ascii-base pins as OBSERVABLE rows only (big-leaf repeat-read
  agreement at 18,000 B ASCII + 15,000 B multibyte; small-leaf
  exactness after big-leaf allocator churn = the stale-word refusal).
- FENCED OFF, with the reason in the file header: D-F4-1 and D-F4-5
  are marked (c) OPERATOR-ONLY in PLAN §D — F4-1: "The done bar's
  VS_F4=0 A/B needs some off position" and NO gate was ever added to
  the drafted bw_root (read firsthand: it runs unconditionally), so
  the VS_F4=0 A/B the done-when names cannot be run until the
  operator rules F4-1; F4-5: "bytewin_test's rows differ by the
  answer" (small-leaf arm). The literal done-when rows "word still 0
  after the call on an unclassified big leaf" are kernel-internal
  (the word @+20 is not user-visible) — asserted here only through
  their observable consequences. Both fences go to the coordinator
  with this bank: the done-when as written depends on two operator
  rulings the lane cannot supply.
- rung_demote_split_test.vs remains: shared with L-EMIT (its WHY /
  rung rows); drafting it needs L-EMIT's banked state — coordinator
  to route or pair the lanes.
STATE: inserts drafted ✓, tests 2/3 written ✓, edit route BLOCKED on
  the (a)/(b)/(c) ruling, F4-1/F4-5 operator fences noted, slot
  slot.u22-lportpass still held on J, target file pristine (md5
  verified). This lane's remaining moves all wait on rulings; the
  coordinator has the full evidence in this STATUS.

## rung_demote_split_test.vs WRITTEN (~14:55 ET) — all three tests now exist
- The file pins F3e's IR half (uq_root) against L-EMIT's emitter half:
  rung_undemote_test.vs's own header defers it ("PLAN.md's
  rung_demote_split_test is Unit 2's, for the IR's unique-slot pass").
  Shapes, each written SHARED (one slot, analyzer-merged) and SPLIT
  (distinct names by hand), compared by pr-str (value AND type):
  sibling let arms (Unit 1's shape incl. Long-past-i32 / Double /
  BigInt / ArithmeticException / +' promotion rows), sequential lets,
  a binding shadowed in its own body (outer read again after), a
  closure capturing the FIRST binding while the second is live
  (uq_closedover's row — the sharpest rename-leak test), and loop arms
  binding one name at two types. All pinned values hand-computed and
  double-checked (one arithmetic slip caught and fixed pre-bank:
  loop-shared at n=4 is 204.0).
- L-EMIT is UNSTAFFED (no STATUS-LEMIT in the tree, lane still in the
  U2.2 queue per the coordinator's roster) — the "with L-EMIT" half
  of this test's done-when cannot be co-verified until that lane
  exists; the file is written so it validates F3e's half alone on
  probe pair 1 and gains its second half when L-EMIT lands.
LANE STATE (complete inventory): passes drafted + repaired ✓ (31
  defs, .lane/pass-*.vs, banked); wiring text ✓; tests 3/3 written ✓
  (sra_tuple, bytewin, rung_demote_split — all pair-agnostic);
  member addressing settled firsthand ✓ ([2 0 K+1]); edit route
  BLOCKED on coordinator ruling (a)/(b)/(c) — the vsfmt whole-def
  re-format trap; F4-1/F4-5 operator fences banked; probe pair +
  dsl-port-gate wait on the edit. Slot held; target file pristine.
NEXT: on the coordinator's ruling, execute it; then IR probe
  (spellings), port-gate, probe pair 1, release slot, declare.

## Post-edit sequence pinned from procedure.md (~15:00 ET) — ready to execute on the ruling
- procedure.md §1 step 3 names program_runtime.vs explicitly as NOT
  fast-loop work ("a kernel port … and a form the session refuses"):
  this lane's validation is the probe pair, as the charter said.
- The exact sequence once the edit lands: (1) the edit itself (route
  per ruling); (2) `scripts/dsl-port-gate program-runtime` → EMITTED
  (the gate forward-transpiles the port via toolchain/dsl-emit and
  assembles it — the new exports rt-text-ascii-base / rt-wfind are
  checked against the declared {:export} set); (3) harvest: mint
  program_runtime.vs's records with the shipped pair
  [price:mint-file] and copy exactly the changed records (clobox's,
  the new defs', dependents' stamp renames); `records.py check` must
  read "stale 0 · doubled 0"; (4) probe pair [price:probe-pair 360 s]
  = linkstream + one byform-link over the records; (5) `vs test` the
  three named tests on that pair; (6) commit sources + records, push,
  verify; release slot; declare.
- check-procedure-current was started locally and had not returned
  within 60 s (backgrounded by the shell) — its result is NOT yet in
  hand and is not claimed either way; it runs on J in the real
  sequence regardless (the build tools refuse a stale branch).

## vsfmt mechanism READ (not reproduced, ~15:10 ET) — sharpens option (b)
- format-node (vsfmt.vs:1501) dispatches list → -format-list, quote →
  the wrapping-types arm, which loops ITERATIVELY over children
  calling format-node per child. -format-list (1417) on the def:
  is-simple-def = head "def" → the -format-single-line probe FAILS on
  a 6.3 MB node → falls into -format-call-form / body-form handling
  over the def's children — i.e. the formatter descends INTO the
  quoted module list and formats all ~3,300 member defns recursively,
  one format-node frame chain per nesting level, with -memo-store
  per node. The recursion depth per member is nesting-bound, but the
  WORK is the whole 6.3 MB tree re-laid-out on EVERY insert, and the
  interpreter's per-frame cost at this tree size is what the trap
  (alternating 9666/9706, unreachable) reflects — consistent with a
  stack/depth blowup inside the deeply-nested member formatting.
- KEY FACT for the fix's shape: insert-in!'s own docstring says "the
  formatter leaves a quoted list's layout as it stands" — the splice
  already preserves the module list's layout textually (cst-to-string
  is a raw-text collect, verified iterative in cst.vs -collect-text).
  The whole-def format-form call is therefore doing work the design
  says is unnecessary for THIS anchor shape: a minimal protocol fix
  candidate is for insert-in! (and the other -in! verbs) to skip the
  canonical re-format when the anchor def's span exceeds a bound, or
  to format only when the def is NOT a quoted-list carrier — with a
  reproducing test per the protocol (a src-cli/run case: insert into
  a module-form def whose span is large/deep enough to trap today).
  This is a DIAGNOSIS + fix-shape for whoever the coordinator assigns
  under (a)/(b); the lane has NOT reproduced it in isolation and does
  not claim the exact frame pair.
- Also verified while reading: commit!'s index-source! is
  cst/parse (not the incremental path) over the edited 6.3 MB — the
  same full parse the one-time index paid (~55 min cold, seconds-ish
  warm per call as measured: the batch's 107 s/job included it). Any
  fix under (a)/(b) should expect per-insert cost to remain ~100 s ×
  31 on J — acceptable, inside the slot.

## Lane state sweep (~15:20 ET) — everything verified, queue FULL on J
- program_runtime.vs on J: md5 4e75109fdb70c7a131f0f71e70b33eb1 —
  still pristine after both aborted batches.
- J heavy queue: FIVE slots now held (was 4) — the box is at the
  protocol's concurrency cap; load 0.22 (idle iron, full queue).
  slot.u22-lportpass among them (this lane's claim, held since
  ~09:57). If the coordinator needs the slot for a ruling-free lane,
  this lane's claim can be released without loss: all lane state is
  banked on the branch, the J worktree holds nothing uncommitted,
  and re-claiming later costs one WAITING cycle.
- All preparatory work is DONE (see the inventory banked ~14:55 +
  the fix-shape diagnosis ~15:10). The lane's next action is exactly
  one of the coordinator's rulings: (a) tool-lane fix assigned
  elsewhere → this lane waits, then runs the CLI batch; (b) this
  lane takes the Tool Improvement Protocol fix itself → reproduce
  (src-cli case), fix insert-in!'s whole-def format, verify, commit,
  then the batch; (c) byte-splice authorized → splice at the measured
  member offsets, verify by index rebuild + port-gate + probe pair.
NEXT: execute the ruling the moment it lands; nothing else pending.

## CORRECTION to the ~15:00 entry: the branch IS procedure-STALE vs main
- The backgrounded check-procedure-current finished after that entry
  was banked: "PROCEDURE STALE: main changed the build procedure in
  commits this branch has not merged — merge origin/main first.
  (no merge base found: the clone may be too shallow — git fetch
  --deepen=2000 origin main)". So the post-edit sequence gains a
  step 0: deepen + merge origin/main into this branch, re-run the
  check to CURRENT, and only then edit/build (the by-form drivers
  refuse a stale branch). The merge itself is collation-class work
  (procedure §2: composition, marker sweep on the committed tree) —
  it does NOT unblock the edit route; the (a)/(b)/(c) ruling is
  still the gate. The earlier "result not yet in hand, not claimed"
  wording is hereby resolved: STALE, merge owed.

## RULING RECEIVED: (c) BYTE-SPLICE (~13:43 ET) — second successor session
- The coordinator (Toby) has RULED the (a)/(b)/(c) escalation: **(c)
  BYTE-SPLICE**. Reasoning on record: L-TOOL is closed and already merged
  by the collation lane (reopening it for (a) costs a resurrection; the
  designed vsfmt fix shape stays routed as a follow-up instead); (b) is
  out of charter; (c)'s safety is established by this lane's own evidence
  (byte-identical target after both traps; bounded splice regions;
  byte-identity mechanically verifiable) and is the route the U2.2
  collation lane (claude/vs-1brc-u22-collate) is already executing in its
  tree from the same banked drafts.
- ROUTE (a) ROUTED ONWARD, not built: the vsfmt/insert-in! whole-def
  re-format fix — minimal shape banked ~13:30 ET (skip the canonical
  re-format when the anchor def is a quoted-list carrier / span exceeds
  a bound; the formatter by insert-in!'s own docstring already "leaves
  a quoted list's layout as it stands") + the repro-test shape (a
  src-cli/run case inserting into a large/deep module-form def that
  traps today) — is hereby routed TO THE COORDINATOR as a tooling
  follow-up under the AGENTS.md Tool Improvement Protocol. This lane
  names it and does not build it (per the ruling).
- STEP 0 DONE (procedure currency): `git fetch --deepen=2000 origin
  main` run (83 s); the clone is in fact NOT shallow anymore and HEAD
  already contains origin/main e000a1ff893f ENTIRELY (rev-list
  HEAD..origin/main = 0; HEAD is 258 commits ahead) — the merge the
  ~15:25 correction prescribed is already satisfied by the branch's
  existing history (the o4c line descends from main past its last
  procedure change), so no merge commit was needed or made.
  `bash vs/scripts/check-procedure-current` rerun firsthand this
  session: **"PROCEDURE CURRENT: main's last procedure change
  (f6074efe4df5 2026-11-03) is merged"** (log:
  logs/check-procedure-step0.log). The earlier STALE reading traced to
  the then-shallow clone (no merge base), exactly as the correction
  suspected; with history deepened, the check reads CURRENT.
NEXT: build the byte-splice from .lane/batch-defs.json's 31 texts +
  clobox wiring at the measured member indices; verify byte-identity
  outside splice regions; commit + push-verify; then load + the two
  named tests (sra_tuple_test.vs, bytewin_test.vs).
