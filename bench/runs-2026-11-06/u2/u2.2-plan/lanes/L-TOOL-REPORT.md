# L-TOOL REPORT — U2.2 tooling / drivers / ledgers lane

Branch `claude/vs-1brc-o4c-ltool`, worktree `~/workspace/wt/vs-1brc-ltool`.
Base: `origin/claude/vs-1brc-o4c` @ **5869fd311e49** (ls-remote-verified
2026-11-07). The brief named tip `665829386`; that object does not exist
on origin — the lane based on the fetched remote ref, per the
verify-on-remote rule.

Commits: `956df8c8599d` (SW + B7 + STATUS), `1fba86242151` (DRV),
`a9c1441016aa` (coordinator STATUS correction), `4f4d7d971d41`
(ledgers), plus this report's commit (fixture real-case + closing
STATUS + this report). Every push verified on the fetched remote ref.

## Row 1 — SW switches: DONE

- `vs/scripts/vs-wasm-leg`: exactly `VS_F2 VS_F4 VS_F5 VS_F5_TRACE
  VS_TUPLE VS_STAB_VEC VS_LINEVIEW VS_F6 VS_F6_FWD` appended after
  VS_RUNG in `GUEST_SWITCHES` (now: `… VS_RUNG VS_F2 VS_F4 VS_F5
  VS_F5_TRACE VS_TUPLE VS_STAB_VEC VS_LINEVIEW VS_F6 VS_F6_FWD`);
  header doc enumeration extended to match.
- SW-CACHEKEY: verified statically — `compile_cache_key`'s switches
  line iterates the same `GUEST_SWITCHES` array; no second list exists
  and none was added.
- SW-SELFTEST (TOOL-4): new self-test case 17 — with VS_F5=1, asserts
  `--env VS_F5=1` appears in `--print-argv compile` output and that
  `compile_cache_key` differs from unset.
- Check outputs:
  - `--print-argv compile` run once per new switch, switch set:
    **9/9 show their `--env` pair**.
  - Case 17 verified standalone at probe scale: print-argv arm from
    the 9/9 proof; cache-key arm by executing the key function's own
    switches line — key material `58556d9d…` unset vs `f92fb214…`
    with VS_F5=1 (differ).
  - Full `--self-test`: run 1 (cold cache) passed case 5 and died
    with a daemon restart at 18 ok. Run 2 (setsid-detached, log
    `lanes/logs/self-test-sw2.log`) reached 60 ok; its only FAILs are
    named load artifacts — case 5 on the warm cache run 1 left behind
    (a cache serve prints no receipts; the case passed cold) and four
    `vs test` cases WALLED at their 20 s compile timeout under box
    load 13–42. A definitive clean full run is a build-box (J) slot
    leg per the coordinator's heavy-leg queue; it is not claimed here.

## Row 2 — B7 transform.py: DONE

- `vs/wasm-threads/transform.py`: `image_globals` now excludes every
  `ThreadUnsafe_`-named global from adoption. Indices are resolved
  from the module's name section (new `global_names_from_wasm`,
  global-names subsection) merged under caller/WAT-carried names
  (`global_names_from_wat`); the mesh report prints the exclusion
  (`B7: excluded N ThreadUnsafe_ global(s) from the image: …`) and
  asserts no excluded index is in the image.
- Fixture first (red: AttributeError, no name channel), now
  `vs/wasm-threads/tests/b7_image_globals.py`:
  - Synthetic: **7/7 PASS** — ThreadUnsafe_ _start-only global
    excluded (img=[1], excluded=[0]); ordinary global adopted; mixed
    global in mixed; both name channels.
  - Real case (`--real`, added after the coordinator's correction):
    compiles a real program with the production builder and runs
    transform.py's CLI as cli_mesh does — **PASS**: report names 732
    image globals, an independent read of the emitted module agrees
    (732), no ThreadUnsafe_ global in the image (excluded=[] — today's
    real modules carry no ThreadUnsafe_-named global in the name
    section, so exclusion is vacuous there until one is linked in;
    the synthetic case proves the exclusion itself).
  - Tooling finding banked in the fixture: the linked module's
    try_table opcodes need wabt ≥ 1.0.39 to read (1.0.36 fails
    "unexpected opcode: 0x1f"); on this box 1.0.39 lives in the main
    checkout's `node_modules`.

## Row 3 — DRV drivers: DONE

- New `vs/bench/runs-2026-11-06/u2/u2.2/drivers/` with all nine U2.1
  drivers copied and repointed: dead scratchpad path →
  `${VS_U22_SCRATCH:-$HOME/workspace/vs-1brc-u2.2-scratch}`; `R=`
  resolves to the repo from the script's own location (with
  `VS_REPO` override); PATH puts the repo wabt first; u2.1 → u2.2
  internal paths. Grep over the dir for the dead session id,
  `/home/user`, `claude-0`: **0 hits**.
- `pair.sh` is probe-only per procedure §1 step 7: procedure check,
  mint (MINT_FILES default = the five §2 files: core.vs, analyzer.vs,
  macros.vs, jit_wasm.vs, wasm/backend.vs), records check, linkstream,
  byform-link; land/install/K1-guard/commit stripped.
- Dry check: `bash -n` clean on all nine; preflight.py parses; S/R/V/
  W/L resolve; every referenced toolchain path exists. pair.sh was
  **not run** — the coordinator runs pair 1 (the end-to-end switch
  proof rides that pair).

## Row 4 — Dev-image remake (TOOL-6): BANKED DIAGNOSIS

Route (from U2.1 RESULT): `records.py linkstream` over U2.1's landed
records, then `BYFORM_LINK_POLICY=redef byform-link`; install as
`vs/.work/dev/dev-image.wasm` + `.symtab`.

- Attempt 1: died in a daemon-restart window (empty logs, linkstream
  rc=120).
- Attempt 2: linkstream clean (3318 records left to the bake, 6026
  definitions); byform-link refused — PROCEDURE STALE (this branch
  has not merged main's procedure change; shallow clone, no merge
  base).
- Attempt 3 (documented `VS_PROCEDURE_STALE_OK=1`): preflight bytes
  EQUAL, kernel keystream sha `1a625b5a39bc7401`, then the link was
  killed by its own price-guard at **997 s = 2× the 498 s link ledger
  price** under box load 25–42. Per the build rules that is a
  diagnosis, not a re-run: the route is proven end to end up to the
  link's compile rounds; the remake belongs in the u22-ltool
  build-box heavy slot (or a quiet window). Remake script kept at
  `~/workspace/vs-1brc-u2.2-scratch/devimage/remake.sh`. (Attempts ran
  locally before this session read the coordinator's queue note in
  STATUS; the J slot is the right home for the retry.)

## Row 5 — Ledgers: DONE

- (a) FORMAT: LV-7 scope check done firsthand —
  `eve/doc/unification/FORMAT-DECISIONS.md` is Eve's **on-disk file
  format** authority (coop.slab/.root bytes, flat tags, eve-deftype
  ids); it records no sstruct field codes, seqkind kinds, or VS slab
  block layout. The entry therefore went to the fallback home,
  **`vs/docs/extcid-v3-format.md` §3**, with the reason stated in the
  section: sstruct field code 5 = i64 (size 8, align 7, checked
  `num-long` store; the F5 door refuses codes 1 and 3 in U2.2);
  seqkind 4 = tuple, 5 = line view; tuple body from +256 (tag 26 at
  +256, **flags byte at +257**: 0x80|n uniform n≤127, 0x40 typed, 0
  plain); the persistent-scratch run header ('FRGN' +0 = 1313296966,
  run count +4, 'PSCR' +8 = 1380143952); line-view typekey = slab
  struct, type-byte 26 genus (per LV0-DECISION.md; the frame/type-byte
  −1 framing superseded).
- (b) `vs/docs/memory-model.md`: the rule-12 reading appended beside
  rule 12 (a)–(d) — Q1 quoted **verbatim** from
  `vs/bench/runs-2026-11-05/fastpath/RULINGS-2026-11-05.md` + the
  boxed-Long paragraph: the only word leaving a
  `vs.ThreadUnsafePscr/*` row is a boxed-Long handle; the box is what
  the tally counts; a Long is a scalar to the tally.
- (c) `docs/port-gap-closure/lanes/L06-auto-parallel.md`: the separate
  SUPERSEDED block folded into the :60-62 APF passage — the APF
  reading is marked superseded by Q4 in place, one note, no
  contradictory second note; the historical framing (the APF reading
  stood at the time of that lane's work) preserved.
- `docs/semantics.md` §Parallel dispatch is L-ENGINE's row (PLAN §1)
  and was deliberately not touched.

## Environment notes (for whoever picks this branch up)

- Git loose-object writes EPERM'd for a window on 2026-11-07 in the
  shared store (since recovered enough to commit normally at times);
  the working workaround is banked in STATUS history: commit with
  `GIT_OBJECT_DIRECTORY=~/workspace/objtest` +
  `GIT_ALTERNATE_OBJECT_DIRECTORIES` at the main store, then copy new
  loose objects into the store fanout (chmod 444).
- Detached work on this box must use `setsid nohup … < /dev/null &`;
  plain background children of an exec session die with it (that
  killed self-test run 1 and remake attempt 1).

## What remains

- Probe pair 1 on the u2.2 drivers (coordinator runs it) — carries
  the end-to-end proof that the nine switches change compiled
  behavior, which this lane's static/print-argv proofs do not.
- Dev-image remake in the u22-ltool build-box slot (diagnosis above).
- Definitive clean `--self-test` in the same slot.
- Nothing else: rows 1–3 and 5 are complete and banked; row 4 is
  complete as a banked diagnosis per the brief's terms.
