# Handoff: the maintenance lane, to merge on main

Branch `claude/admiring-bohr-x0n6ql`, on main `26794c09eef` (the top-level cleanup), 2026-12-04 ET. Read `CLAUDE.md`,
`docs/maintenance.md` and `docs/procedure.md` first. This file is the lane's state. Delete it in the commit that merges
the lane.

## What the branch carries
- The tier-3 suite's fixes (`docs/maintenance.md`, "The tier-3 suite's reds"):
  - the language fixes, in `core.vs`, `analyzer.vs`, `jit_wasm.vs`, `program_runtime.vs` and `boot.vs`;
  - the test runner's compile bound (`src/vs/main/test.vs`, `scripts/vs-wasm-leg`);
  - test files corrected;
  - the up1 receipt's excluded rows;
  - gate 17's bound (`scripts/check-crypto-smoke`).
- A landing of those fixes: pair `fedb195d8906a697`, core `2c4ebb3c4e05e0f9`, dev image key
  `fedb195d8906a697-9d10bc7cd2e99a5b`.
- One fix ahead of that pair. The def-index counts a nested unsplit fn def in pass 1 (`program_runtime.vs`
  `dfs_walk`), with its records. A probe pair with it (`c912e9b881515bc4`) read `jit_nested_redef` 4/0 and 8 of 9
  nested-redef tests. The landed pair reads 3/1.
- Tier 2 on `fedb195d8906a697`:
  - the battery is RED on gates 10 and 17 only;
  - host smoke passes 9; its 3 reds are Open rows.

## To merge it
1. **Decide one landing or three.** The cohost lane (`claude/beautiful-euler-4a2vht`) and the CF lane
   (`claude/amazing-dijkstra-uj6ahi`) each carry their own landed pair. A trial merge with each conflicts on no
   source file. Only built files conflict:
   - the pair, dev image and front seed;
   - the records of `vs.analyzer`, `vs.core` and `vs.kernel.wasm.boot`, up to 2,964;
   - four build-census files against cohost.

   Main's pin check needs fresh engine packs for every pinned host on each push. So one merged landing pays once.
   The alignment page (the operator has the link) has the measured table.
2. **Write the one fix still owed before the landing.** `vs.core/eve-vector-raw` and `eve-hash-set-raw` are HOST
   rows of `.unresolved-callees`: declared, defined nowhere, and they throw by name.
   - This branch's `toolchain/core-set.tsv` now keeps `-c2-vector0` and `-c2-hash-set0`, which seed through them.
     So `up1_ns_reflection` walls `form 969 vs.core/eve-vector-raw`.
   - The CF lane fixed the sibling `eve-hamt-empty` by seeding with the literal `{}` (`fc590dbe1fe`). Do the same
     with `[]` / `#{}` in `core.vs` (`vs-vector`, `-c2-vector0`, `-c2-vector2`, the hash-set seeds).
   - First check that the literal lowers to the vector `conj-slab-arm` expects.
3. **Land over the merged tree** (`docs/procedure.md`):
   - `vs build --land`, then `--dev-image`;
   - re-mint the front seed: this branch changed `src/vs/main/test.vs` and `compose.vs` without re-minting it;
   - regenerate the build census and lock;
   - run each lane's named tests, then tier 2 (`scripts/gate-battery`, `scripts/host-smoke`).
   - In the same commit, move the CF lane's two closed Open rows (eve's codec, the refused eve re-mint) to Fixed.
4. **Build the packs** (darwin-aarch64 by the CI mirror, linux-x86_64 by `toolchain/engine-prebuilt/build-and-pack.sh`).
   Pin both, then push main once.
   - The darwin-aarch64 pack is built by the mirror `SeniorCareMarket/valuescript` (`toolchain/engine-prebuilt/PIN.md`).
     The session that merges needs access to it.
   - `bash toolchain/engine-prebuilt/check-pin.sh <rev>` must pass before the push.
   - On 2026-12-05 it fails for the branch tip: both hosts are pinned to packs of main's sources (`c5c062b58504468f`),
     and the branch's key is `914c670dd6330d75`. Any landing changes the key again, so build the packs last.

**The operator's go-ahead (2026-12-05, verbatim):** "You can merge those to main after rebasing on atom broker and then
print the handoff for the next agent to pick up your work." This lane holds no work on atom.broker; its two commits
are already on atom.broker's main. Main had not moved since this branch was rebased onto it, so the merge is a
fast-forward once the packs are pinned.

## Open: the suite re-run (receipt: `receipts/2026-12-04-maintenance/rerun251.txt`)
The 251 files that did not pass at `35c8fc3e0f6` were re-run on `fedb195d8906a697`. 179 have a valid verdict. Most
used to wall at the old 60-second compile bound, so their reds are new information. No failing assertions were read
yet. Run each red alone (`bin/vs run <file>` with the same environment) before fixing.

**Two "Fixed in the tests" claims that do not hold** (`docs/maintenance.md` says so now):
- `lazy_throw_restore_race` walls on `eve.thread.future/IFuture`'s `-entry` for a `LazySeq`. Lead: the deftest
  passes `realized?` as a value (`(every? realized? seqs)`), and the call reaches `eve.thread.future/realized?`.
  Probe `(every? realized? [(lazy-seq [1])])` against `(realized? (lazy-seq [1]))`.
- `meter_schedule` hits the run bound under `--jobs 3`. Run it alone.

**New reds, each to re-derive:**

| group | files and what they showed |
| --- | --- |
| cljs compiles | `dom`, `js_weakmap`, `reitit_frontend` fail with `the macro eve.host/defcore is not loaded`. The CF lane's `compose.vs` change to eve's resolution may bear on it. |
| cljs runs and walls | `replicant` throws `document is not defined`; `test_check`'s compile fails on an E row, `vs.jit-wasm/emit-gap`. |
| eve blob path | `net_walk` (a block's image hash mismatch), `merkle_sorted` (`vs.net.blobs/walk-all`), `merkle_diff` (run bound), `tl_01b_blob_roundtrip` (rc 72), `shape_int64_t` (a `NetAtom` thrown). Reconcile with the CF lane's codec fix first. |
| session compiles | `protocol_extend_concurrent`, `ptab_concurrent_extend` and `r19_anode_aux_table` give `session compile … produced no p.rec`, with the disk free. |
| one or a few failures each | `binary_abi` 97/2, `fin_u5_records` 67/2, `fold_fusion` 157/6, `pkt_a2_numbers` 244/1, `pkt_a6b_charset_url` 47/1, `pkt_a6b_fs_arms` 20/1, `pkt_a6c_collections_static` 54/1, `promise_atom` 28/1, `shape_list`, `shape_map` and `shape_vector` 3/1 each, `tatwd_d3_bars` 75/1 |
| compile walls at 600 s | `main_test` (was 275/4: probably a cold compile on the new pair), `src_eval`, `eve_disk`, `main_hosts` |
| run bound under load | `term_editor`, `agg_stage_splice`, `d59-pend-probe`, `line_view`, `net_load`, `pins_cb91_scratch`, `reserved_words`, `src_cmd`, `src_registry` |
| other | `vs-e-new/new-expr.vs` exits rc 2 |

**Expected, no action:** `jit_nested_redef` 3/1 (its fix is ahead of the pair), and the Open rows unchanged:
`def_elision_world`, `jit_varcall`, `var_call_arity`, `with_redefs_caller`, `view_door`, `rung_param_arm`,
`splice_real_site`, `retire_parity`.

**Not run validly:** slice B filled the disk after its 20 PASS rows. Its compile walls (`rc 1`, `rc 74`, `rc 89`) are
the full disk, not defects. Its 52 other files were re-run as slice B2 with the disk free, which stopped after 7 rows.
About 45 remain, listed in the receipt (`tl_01c`/`d`, `tl_02c`/`d`, `toolchain_bake`, `u1_facades`, the `wasm/*`
tests, `threading/*`, `pool_*` and others).

**Command.** `VS_CLI_SESSION_IMAGE=<repo>/src/vs/kernel/wasm/valuescript-dev.wasm bin/vs test -v --jobs 3 '<ERE>'`,
in the background with a log.

**Test hygiene.** Two tests write into the checkout's `tmp/` (a program's `/tmp` is the repository root's `tmp/`) and
leave it there. `pkt_a6b_java_io_test` leaves its `createTempFile` files; `session_hook_test` leaves seven
`session-hook-test-*` directories. Make each delete what it creates, as `pkt_a6b_fs_arms` does.

## Box notes
- **Disk.** Each test module's native build writes tens of MB of C and an object into `~/.cache/vs/aot`. The suite
  filled a 70 GB allowance. `.c-text` files with link count 1 are orphans and safe to delete. Check headroom before a
  suite run.
- **Heavy jobs run alone** (`CLAUDE.md`). Write the change list before any long build (atom.broker rule 22).
- **Price rows.** `docs/maintenance.md` and `docs/procedure.md` write durations only as `[price:<leg>]` (`check-prices`).

## Waiting on the operator (atom.broker, not this repository)
Two questions are unanswered: whether to revert this lane's two commits on atom.broker's main, and whether to disable
or delete atom.broker's `deploy-dev.yml`. Neither is done.
