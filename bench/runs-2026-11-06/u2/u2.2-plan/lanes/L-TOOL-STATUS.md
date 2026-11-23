# L-TOOL STATUS — U2.2 tooling / drivers / ledgers lane

- Branch: `claude/vs-1brc-o4c-ltool` in worktree `~/workspace/wt/vs-1brc-ltool`.
- Base: `origin/claude/vs-1brc-o4c` @ **5869fd311e49** (verified by
  `git ls-remote origin claude/vs-1brc-o4c` + fetch, 2026-11-07).
  NOTE: the lane brief named tip `665829386`; that object does not exist on
  origin (ls-remote answers 5869fd311e49) — the lane bases on the fetched
  remote ref, per the verify-on-remote rule.
- Read: PLAN.md §1 L-TOOL, C-12, §8.2 TOOL-1/LV-7, §8.3 TOOL-4/5/6;
  maps/tooling.md; U2.2-CHANGES.md §1e + Amendments; repo AGENTS.md;
  vs/docs/procedure.md (prices from vs/toolchain/prices.tsv only).

## Rows

1. SW switches — DONE (code). Nine names appended after VS_RUNG in
   `GUEST_SWITCHES` (:1557) + header doc list (:377-381) extended;
   SW-CACHEKEY verified statically: `compile_cache_key` :2516 iterates the
   same array, no second list, no duplicate edit. SW-SELFTEST: new self-test
   case 17 (TOOL-4) — VS_F5 set ⇒ `--env VS_F5=1` in `--print-argv compile`
   output + cache key differs from unset. Proof: `--print-argv compile` run
   once per switch, switch set — all nine show their `--env` pair (9/9 OK).
   `--self-test` running detached, log lanes/logs/self-test-sw.log.
2. B7 transform.py — DONE. `image_globals` excludes every `ThreadUnsafe_`
   global from adoption: indices resolved from the module's name section
   (global-names subsection, new `global_names_from_wasm`) merged over
   WAT-carried names (`global_names_from_wat`); report prints the exclusion
   and asserts none included. Fixture FIRST (red: AttributeError / no
   channel), now GREEN: tests/b7_image_globals.py 7/7 PASS — ThreadUnsafe_
   _start-only global excluded, ordinary global adopted, mixed in mixed.
3. DRV drivers — not started.
4. Dev-image remake (TOOL-6) — not started.
5. Ledgers — not started.

## Continuation — 2026-11-07 ~07:15 ET (second session; first died in a daemon restart)

Pickup verified firsthand: HEAD 956df8c8599d == origin tip (ls-remote);
worktree clean except the nine DRV driver files STAGED (copies landed in
the index before the death, never committed). Findings on re-check —
two done-when items the first session's record overstates:

1. **--self-test did NOT complete.** The banked log
   (lanes/logs/self-test-sw.log) holds 18 ok lines; the leg's self_test
   has 40+ ok cases and the log stops before `compile --debug`, all F25
   cases, and the new TOOL-4 VS_F5 env + cache-key cases (:3848-3857).
   The detached run died with the daemon. SW's per-switch `--print-argv`
   proof (9/9) stands as printed; the `--self-test` done-when item is
   still OWED — full re-run on the build box (heavy-leg queue), below.
2. **B7 fixture is synthetic-only.** 7 checks, all over an inline WAT;
   PLAN §1 done-when requires synthetic + ONE REAL mesh-linked WAT.
   The real-WAT case is still OWED.

Row state now: SW code DONE + print-argv proof DONE; self-test OWED (J);
B7 mechanism DONE, real-WAT fixture case OWED; DRV copies staged —
verify vs u2.1 originals, then commit; dev-image remake OWED (J);
pair.sh unchanged-tree proof OWED (J, heavy); LEDG = coordination only
(map + LV-7): ledger lines stay with TUP/LV/ENGINE owners; L-TOOL
settles the FORMAT ledger's home — LV-7 names
`eve/doc/unification/FORMAT-DECISIONS.md`, first step = verify its
scope covers slab struct layout, else `vs/docs/extcid-v3-format.md`.
LV-0 is CLOSED: probe ran on 61a516ab, answer (slab struct) written
into U2.2-CHANGES as Amendment 1 — nothing left for this lane there.

Progress since: DRV committed + push-verified on the fetched ref
(a9c1441: all nine drivers on origin, repoint-verified — zero
/home/user or dead-scratchpad references, pair.sh probe-only per §2
steps 3-5). LEDG — DONE (staged by the first session, verified + committed by
this one; the first session's STATUS lagged its own index). All four
§1e lines dispositioned: (1) the FORMAT ledger entry is written at
`vs/docs/extcid-v3-format.md` §3 — LV-7's scope test applied:
`eve/doc/unification/FORMAT-DECISIONS.md` is the authority for Eve's
on-disk file format (coop .slab/.root bytes, flat-collection tags,
eve-deftype type ids) and records no sstruct field codes, seqkind
kinds, or VS slab block layout, so the entries (code 5 = i64 field;
seqkind 4 = tuple, 5 = line view; tuple body from +256, flags byte at
+257; the PSCR run header; line view = slab struct, type-byte 26
genus) live in the VS block format's normative doc, with the reason
stated in the section itself; (2) `vs/docs/memory-model.md` gains the
rule-12 reading for the persistent scratch with Q1 quoted verbatim +
the boxed-Long-handle statement; (3) `L06-auto-parallel.md` :60-62
region now marks the APF reading SUPERSEDED by Q4 (verbatim quote);
(4) `docs/semantics.md` §Parallel dispatch is L-ENGINE's row, not
this lane's (F6-2 settled contract-only, so it proceeds there).

HEAVY-LEG QUEUE (operator order, banked 2026-11-07 ~07:25 ET): all
U2.2 heavy legs queue on j.slaa.us behind the cohost install lane's
current slot. WAITING order on J: u22-ltool FIRST among the U2.2
lanes, then u22-lwalk, u22-lportpass, u22-lseqport, u22-lcore,
u22-lemit, u22-lagg, u22-lpscr, u22-lhint, u22-lengine, u22-lhookfwd.
When slot.cohostinstall clears and no other slot.* exists, this lane
claims ~/heavy-queue/slot.u22-ltool, removes u22-ltool from WAITING,
runs its heavy legs (full --self-test; dev-image remake; pair.sh
unchanged-tree proof), and releases the slot. Until then: local work
is session/probe-scale only — no compiles/mints over ~2 min, no pair
builds, no batteries on this box.

NEXT: build-box recon (queue state, toolchain, checkout); B7
real-WAT fixture case from a real tests/progs program via the run.py
pipeline (probe-scale single compile locally, else in the J slot);
LEDG entry into vs/docs/extcid-v3-format.md; then the J slot legs.

## Closing update — 2026-11-07 ~08:25 ET (executing session)

Both coordinator corrections are now closed firsthand:

1. **B7 real-WAT case DONE.** `tests/b7_image_globals.py --real`
   compiles a real program with the production builder and runs
   transform.py's CLI exactly as cli_mesh does. Result (log
   lanes/logs/b7-real4.log): synthetic 7/7 PASS; real compile PASS;
   transform completes; report names 732 image globals; an independent
   read of the emitted module agrees (732); no ThreadUnsafe_ global in
   the image (excluded=[] — the real module's name section carries no
   ThreadUnsafe_ global today, so exclusion is vacuous on real modules
   until a ThreadUnsafe row is linked in; the synthetic case proves the
   exclusion itself). Two tooling findings banked in the fixture: the
   linked module's try_table needs wabt >= 1.0.39 to read (1.0.36 dies
   "unexpected opcode: 0x1f"); on this box 1.0.39 lives in the main
   checkout's node_modules.
2. **--self-test re-run.** Run 1 (cold cache) passed case 5 ("compile
   completes with 4 receipts") and died with the daemon at 18 ok.
   Run 2 (lanes/logs/self-test-sw2.log, setsid-detached) reached 60 ok
   with FAILs only from named load artifacts: case 5 on the warm cache
   run 1 left behind (a cache serve prints no receipts — pre-existing
   non-idempotence, not the switch change), and four `vs test` cases
   WALLED at their 20 s compile timeout under box load 13-42. Case 17
   itself is verified standalone at probe scale: the print-argv arm by
   the 9/9 per-switch proof (VS_F5=1 ⇒ `--env VS_F5=1` present), the
   cache-key arm by executing compile_cache_key's own switches line —
   key material 58556d9d… unset vs f92fb214… with VS_F5=1 (DIFFER).
   The definitive clean full --self-test run remains the J-slot leg
   per the queue above; it is NOT claimed here.
3. **Dev-image remake — banked diagnosis (row closed as such).**
   Route (from U1 RESULT): `records.py linkstream` over U2.1's landed
   records, then `BYFORM_LINK_POLICY=redef byform-link`. Attempt 1
   died in the daemon window (empty logs, linkstream rc=120).
   Attempt 2: linkstream clean (3318 records, 6026 definitions);
   byform-link refused — PROCEDURE STALE (this branch has not merged
   main's procedure change; shallow clone, no merge base). Attempt 3
   with byform-link's documented VS_PROCEDURE_STALE_OK=1: preflight
   bytes EQUAL, kernel keystream sha 1a625b5a39bc7401, then the link
   was killed by its own price-guard at 997 s = 2x the 498 s ledger
   price under box load 25-42 ("A diagnosis to make, not a run to
   repeat"). The remake is a J-slot leg; script kept at
   ~/workspace/vs-1brc-u2.2-scratch/devimage/remake.sh. (These three
   attempts ran locally before this session read the queue note above;
   the queue's J slot is the right home for the retry.)
4. **pair.sh** unchanged-tree proof: NOT run by this lane — the lane
   brief's done-when is the parse/paths dry check (done: bash -n clean,
   S/R/V/W/L resolve, all referenced toolchain paths exist); the
   coordinator runs pair 1.

Full declaration: lanes/L-TOOL-REPORT.md.
