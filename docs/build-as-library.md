# The build as a library of itself (plan item G)

Operator, 2026-11-22: "VS is a library of itself, and is selfhosted, so should compile like a library of itself."
This file is G's first unit: the build graph as measured, its critical path, and the design of one `vs build`.
Every figure is a receipt (log path) or labelled COMPUTED. Box: 4 cores, 16 GB; the 2026-11-22 runs shared it with
other lanes (load average 8-9), so walls measured that evening are contended and say so.

## 1. The graph as it runs today (the CP17 landing chain, 2026-11-22)

| stage                          | inputs                                      | outputs                        | wall                                                                                                            | cores used                                         | receipt                                          |
| ------------------------------ | ------------------------------------------- | ------------------------------ | --------------------------------------------------------------------------------------------------------------- | -------------------------------------------------- | ------------------------------------------------ |
| universe mint, serial          | builder `valuescript.wasm`, 13 corpus files | universe records (6,880 defs)  | 1,426 s; sessions sum 1,349 s                                                                                   | 1 (jobs 1: one session at a time)                  | LOG.md PLAN ITEM G; `w/um/work/serial-rows.json` |
| one-file re-mint (analyzer.vs) | builder, 1 file, banked dumps               | its records + re-stamp + check | 262.5 s (session 248.4 s)                                                                                       | 1                                                  | `w/um/mint3.log`                                 |
| dev image (`:redef` link)      | records tree                                | `byform.wasm` macro image      | 396-628 s (log: 450-747 s)                                                                                      | 1 (a sequential script; `pairlink` is one process) | `w/um/chain.log`, `eve.log`                      |
| eve mint                       | dev image, 128 eve files in order           | eve records (4,835 units)      | 5,081 s session + write/stamps/check                                                                            | 1 (one resident session)                           | `w/um/eve3.log`                                  |
| linkstream                     | records tree                                | stream (7,392 modules)         | 6 s                                                                                                             | 1                                                  | `resume.log`                                     |
| byform-link                    | stream, kernel.wasm                         | builder pair `byform.wasm`     | 391 s = template 43 · pairlink 263 · VALID 18 · unresolved callees 19 · arm check 47                            | 1                                                  | `w/cp17/link/byform-link.log`                    |
| byform-land                    | byform.wasm, source commit                  | nine landed files              | 322 s = tool cache 85 · manifest 18 · core-modules 89 · core 5 · symtab verifies 22 · speed gate 30 · primes 72 | 1                                                  | `w/cp17/link/byform-land.log`                    |
| named tests                    | landed pair                                 | VS-TEST lines                  | ~380 s (11 tests, serial)                                                                                       | 1                                                  | `resume.log`                                     |

The chain (`w/um/chain.sh`) runs these strictly in turn. Its critical path for this landing, from `chain.log` +
`resume.log`: re-mint 294 s → dev image 396 s → eve mint 5,127 s → linkstream 6 s → link 391 s → land 322 s → tests
~380 s = **~6,900 s, of which the eve mint is 74%**. No stage uses more than one of the four cores.

Shared inputs: every stage after the mint reads the same records tree; the dev image and the link both build a pair
from it (two links per landing, ~400 s each); the eve mint needs the dev image only because eve's macros must load
from an image that holds the universe as just minted.

## 2. Measured this unit

Runs in `/home/user/w/gD` (logs `j1.log`, `j2.log`, `j3.log`, `verify-j2.log`, `verify-j3.log`), builder 3535c2e5
(the CP16 builder the banked reference `w/um/work` was minted by), sources byte-equal to that reference. Every run
shared the box with other lanes: the 10 s samples read 4.0 of 4 cores busy throughout, so the walls below are
contended; the CPU seconds (`meter.py`: the run's own process tree) are not.

**The planner defect.** `pmint2.reaches` assumed every kind-1/2 edge points backward in source order; under the CP16
builder `vs.macros/defn-core` (def 136 of 569) lists itself, and `reach[idx[d]]` indexed past the list: IndexError in
plan2, twice (`w/um/mint2.log`, `mint3.log`). Fixed: self edges dropped, forward edges settled by a fixpoint; reach
equals `closure_of` for all 6,880 defs of the 13 files (0 mismatches, 4 ms for core.vs). The same incremental
invocation (`j1.log`) then planned all 13 files and ran all 14 tasks rc 0, E 0 (1,174.7 s wall, 1,385.9 s CPU).
**A second defect behind it:** merge2 refused wasm_builder.vs, the one file the plan split (k=2): its 21 shared
definitions carry `order 4` in the second shard and `order 12` in the first and the serial tree. The `order` line
(36921198bf, 2026-11-19) is a record's place in its session's run, so any split file writes another order; the
partitioned path has been unable to merge a split since then, and plan2 chose whole files (k=1) for the other 12
files anyway. merge2 refused correctly: no wrong tree shipped.

**The mint is one core of four.** The serial mint's session walls sum to 1,349 s and a universe's sessions take
1,365-1,386 s of CPU: a session is one core, and `--jobs 1` runs one session at a time.

| run (builder 3535c2e5)                                 | wall (contended)       | CPU     | identical to the serial tree                      |
| ------------------------------------------------------ | ---------------------- | ------- | ------------------------------------------------- |
| J2 cold universe, file-parallel jobs 4 (new default)   | 1,895 s                | 1,365 s | 59,465 files, 0 differ; check stale 0 · doubled 0 |
| J3 two changed files (core.vs, analyzer.vs), 11 reused | 404 s (sessions 379 s) | 548 s   | 59,465 files, 0 differ                            |

J3's serial cost is 248 + 299 = 547 s of sessions; the 11 unchanged files cost nothing (builder sha + source bytes).
J2's wall is the box's, not the design's: its process tree held 0.72 cores of a saturated box.

## 3. The design: one `vs build`

One graph whose nodes are content-addressed units and whose edges are the records' own dependency stamps:

- **Unit = one form** (a records definition). Its key is (source span bytes, the keys of its kind-1/2 dependencies,
  the minter). `records.py check` already computes exactly this staleness; `vs build` starts from its stale set,
  never from "the universe".
- **Scheduling = the DAG, not the file list.** Ready units go to a pool of `nproc` sessions on the precompiled
  builder (`pmint2.ensure_cwasm`: once per builder sha). Today's unit of scheduling is the file (below, §4) because a
  whole-file session is the verified-identical unit; the per-form unit needs the session's harvest
  (`session-start.py harvest`, 22.3 s against a file mint's 228.1 s for one core.vs form, procedure.md §1) run in
  several images at once.
- **Early cutoff.** A unit recompiled to the same bytes keeps its stamps (`records.carry_provenance`); its dependents
  are not re-run. Today a new builder changes every record's minter, so every landing is a cold re-mint: the design
  keeps the minter in the key but lets byte-equal output carry (already true per def at the merge).
- **The eve family is the same graph — after the compiler numbers per form (§4).** Today a split eve session
  writes other records than the serial one, and eve's require graph is one chain into eve.atom, so a file split
  cannot cut it. The eve mint's lever is its deferred `emit` (56% of its wall), run across cores.
- **The dev image, the link and the land are nodes, not tools.** The dev image is the link's output under
  `:redef`; it is needed only by the eve stage and rebuilt only when a universe record it serves changed. Inside the
  link, `unresolved callees` and `arm check` read only `byform.wasm` and run beside each other; inside the land, the
  speed gate, both symtab verifies, core-modules and the primes read only the pair and run beside each other.
- **Checks are nodes too:** records check, speed gate, unresolved callees, named tests — each a leaf of the graph,
  so a red one names its unit.

### Change list (rule 22: every edit before any long build)

1. `pmint2.reaches` fixpoint (done, §2).
2. `mint-records` file-parallel + incremental default; `--partition`
   opt-in until a split file can carry its serial `order` (done, §2).
3. The compiler (a corpus change, so a landing): auto-gensym numbers and closure cids per form, not per session
   (done, §5: split = serial, 0 files on eve 1-75); then the eve `emit` split across sessions by name (§5, open).
4. `byform-link`: run unresolved-callees and arm-check concurrently (done, abcee0a11d; its cold-`$TOOLS` race —
   both branches compiled `unresolved` onto one file, `Bus error` — fixed 09622c68da; not yet timed alone).
5. `byform-land`: run speed gate, symtab verifies, core-modules and primes concurrently after the manifest (written
   cae6a6460: tools compiled side by side, the core chain beside the builder's sidecar verify, the speed gate alone
   after them, `land-prime`'s three primes side by side; first run at CP19). `kernel-census` chunks on N jobs
   (0b131180f: boot 332 → 70 s, encode.out byte-identical).
6. `vs build`: one driver over 1-5 reading `records.py check`'s stale set; the chain scripts retire into it
   (`toolchain/vs-build`, 08de13021c: kernel ports beside the corpus harvest, then check, `--link`, `--land`,
   `--kernel`; CP19 lands through it — BUILD-CUTOVER.md C1's receipt).
7. Named tests run `--jobs 4`.
8. **The build is VS, not Python** (operator, 2026-11-22: "fold the minting and everything else in"). `vs build` is a
   `.vs` program run by the shipped CLI: the records staleness check, the per-form scheduler, the harvest and the
   merge move out of `records.py` (1,722 lines), `session-start.py` (728), `pmint2.py` (694) and `mint-records` (417)
   into `src/vs/toolchain/`, beside the 7,412 lines of toolchain already in `.vs`. Compiles run inside the resident
   image on its workers, so a landing stops starting the compiler afresh per stage and per file. Each Python file is
   deleted when its `.vs` twin produces byte-identical records.

### Expected wall (COMPUTED from §1-§2)

COMPUTED, uncontended 4-core box, from the rows above; "today" is §1's chain.

| stage                             | today          | after G                               | basis                                                                                    |
| --------------------------------- | -------------- | ------------------------------------- | ---------------------------------------------------------------------------------------- |
| universe mint, cold (new builder) | 1,426 s        | ~575 s                                | LPT of the 13 session walls on 4 = 342 s × 1.68 (probe2's 4-job slowdown, mint-records)  |
| re-mint of changed files          | 262 s (1 file) | ~max file × 1.03                      | J3: two files in one file's wall                                                         |
| dev image                         | 396 s          | 396 s                                 | unchanged; rebuilt only when a record it serves changed                                  |
| eve mint                          | 5,081 s        | 5,081 s (unknown after item 3)        | §4: a require-graph split is not identical, and its best is 0.92 of the serial           |
| link                              | 391 s          | ~372 s                                | unresolved callees (19 s) beside arm check (47 s)                                        |
| land                              | 322 s          | ~197 s                                | tool cache 85 + manifest 18 + max(core-modules 94, primes 72, speed gate 30, symtabs 22) |
| named tests                       | ~380 s         | ~170 s                                | LPT of the 11 test walls on 4 × 1.68                                                     |
| **chain**                         | **~6,900 s**   | **~6,500 s** (cold builder: ~6,800 s) | the sum along the critical path                                                          |

CORRECTION (2026-11-23): this table first put the eve mint at ~1,880 s after G, from a "37%" critical path read by a
regex over each file's first bytes. Measured: eve.atom's closure is 84% of eve's source bytes and 92% of the serial
session's T rows. That estimate overstated the gain. The eve mint remains 78% of the chain until item 3.

## 4. The eve mint split by its require graph (measured 2026-11-23)

`toolchain/eve-mint-par` over the serial mint's inputs (sources 8dfb10c8b3, image w19, minter 3535c2e5), into the
pre-mint tree — checked: the serial rows replayed into it give `/home/user/w/um/root3` less 7 orphans. `/home/user/w/gE`.

- eve.atom's ns-form closure holds 70 of 128 files (92% of the serial T rows): two groups, g0 2,516 requests 5,227 s,
  g1 944 requests 635 s; E 0 · 0; 5,576 s wall, 4,986 s CPU (0.89 cores), load average 5.5-7 beside it.
- **The deferred `emit` is 56% of a session:** g0 answered its last load at 2,280 s and the `emit` at 5,227 s
  (2,944 s); g1 364 of 635 s (`par/g*/rows.t`, each row's arrival).
- **Not identical:** 794 files differed from the serial tree — gensym numbers (`this__134__auto__`), closure cids and
  `order` lines counting the session's whole prefix (§5 fixes them).

## 5. The determinism fix (2026-11-23)

Probe image `/home/user/w/gS/L2/link/byform.wasm` (VALID 8f222b30): 4eb1eceea1's per-form gensyms + boot.vs (every
pending root framed in the loader's flavor; `emit <k> <m>` frames slice k of m). records.py under `write --forms`:
`order` a rank in the form; one closure copy by canonical bytes; every closure its own record, homed at the earliest
request whose definition names it; a definition framed by reach homed in its namespace's file (its root's request);
pos marks by canonical offset and none written (their presence followed the framing request); the merge keeps the
earliest home. Bases without the lists' records (`/home/user/w/gS/proof5/p*.verify7`):

| eve files 1-60 / 1-75, serial against split | files differing | cross-copies | E rows | wall serial / split         |
| ------------------------------------------- | --------------- | ------------ | ------ | --------------------------- |
| before (w19, old records.py)                | 523 / —         | 459 / —      | 0      | 497 / 359 s                 |
| after                                       | **0 / 0**       | **0 / 0**    | 0      | 556 / 294 s · 1,410 / 613 s |

The 75 hold a gensym leaf: eve.core/caching-hash's `h__f1272908738_0__auto__`, byte-identical in both trees
(4eb1eceea1 holds). The sliced emit (60 files, 4 slices: 0 E, longest session 404 s against 528 s) is NOT identical
yet — 370 files: slicing by table index sends one defn's arity roots to different sessions (fn / fn.1 apart) and a
root a session's framing adds is framed by none (309 closures). abcee0a11d slices by name and frames the roots a
session's own framing adds; its probe is the tip's (`/home/user/w/gT/L/link/byform.wasm`, VALID 4f383a04), its proof
the handover's (LOG.md, 2026-11-23 stream 5). Full-eve
serial-vs-sliced wall not measured (the exclusive slot was a landing's); COMPUTED from §4's 56% emit share at 4 slices:
~0.44 + 0.56/4 = 0.58 of the serial, ~2,950 s against 5,081 s.

**PROVEN (2026-11-23, 5:15-6:20 PM ET).** Probe 2 (`/home/user/R/probe2/link/byform.wasm`, VALID 68fdc7689570d17e: the
tree at 818449a892 — the corpus harvested on CP18's builder, boot and program_runtime K1 re-encoded, the kernel rebuilt K1
for program_runtime's new exports), eve files 1-75, position files off (`write --forms` writes none), records written by
records.py at 5cb7bcc3aa (`/home/user/w/proof2`, logs `probe2.log`, `rw/sliced.verify`):

| eve files 1-75, against serial | files differing | XCHECK | E rows | wall (load)                                |
| ------------------------------ | --------------- | ------ | ------ | ------------------------------------------ |
| serial (1 session)             | —               | —      | 0      | 1,186 s, session 1,157 s (~1.0)            |
| sliced emit, 4 slices          | **0**           | 0      | 0      | 788 s, sessions 642-733 s (1.5-3.2) — 0.66 |
| split by require graph, 4      | **0**           | 0      | 0      | 546 s, groups 328-498 s (1.4-3.4) — 0.46   |

The three producers it took, each measured on the first proof (probe 1, 4015a349, `/home/user/w/proof`) and fixed where made:
a late body's `order` was its rank among the late units its session framed (records.py: one value, 1000000 — sliced 157
→ 58); a split defn's fixed arms are in every slice but its rest arm in one, and records.py judged `rest` per session
(eve-mint-par hands every write the rest arms all sessions dumped, RECORDS_VANAMES — sliced 54 → 0); a file's closure
missed a namespace its body calls by full name (eve.slab-io → eve.encoding/bytes=, inlined serially, called by name in the
group that never loaded it: eve-mint-par adds body-qualified references to earlier files — split 8 → 0). Position files
ON keep 4 (sliced) and 75 (split) files apart, so they stay off. CORRECTION (direction: a wrong mechanism, not a wrong
number): a first fix keyed the slice of a rest arm `\x01va<name>` by its defn's name (46f9f221dc); the measurement showed
the fixed arms are in every slice, so it fixed nothing and was reverted. The sliced sessions above ran on probe 2's image
with that edit; with the union in place, which slice frames a rest arm no longer reaches a record — the full-eve run at CP19
(serial and split, the family's loader-flavor re-mint) is the full-scale proof and the measured wall.

## 6. Joint order with the native-module lane (2026-11-23)

`docs/chicory-selfhost/BUILD-CUTOVER.md` §5 is the joint cutover order; this file's change list maps onto it:
items 4-7 are its **C1** (done bar: `toolchain/vs-build --land` makes the same nine files as linkstream + link + land
on one tree, byte-equal), **C2** (the image as a module set on `vs-embed`'s loader — no dev-image link, no landing
link) is owned jointly, and item 8 is its **C9**. main's `src/engine/` is merged into this branch
(e486259671).

**The ruling that widens item 8 (operator, 2026-11-23 ~6:00 PM ET, verbatim, recorded in BUILD-CUTOVER.md §1):** "I don't
want any bash or python in our pipeline". Item 8 is therefore every build tool, not only the four Python ones: the
`.vs` driver replaces `toolchain/vs-build` (bash, written for C1) as well, and where a tool must spawn a process (a
session, the compiler) the capability is the native launcher's (`src/engine/aot/`, C), never a bash or
Python spawner. The split with the native lane (BUILD-CUTOVER.md §3): stream 5 ports the mint, its key (`records.py`),
the scheduler and the driver (`pmint2.py`, `mint-records`, `vs-build`) and the harvest side of `session-start.py`; the
native lane owns the session's boot from records (C2), `vs.cli` and `vs.main` (which retire `scripts/vs-wasm-leg`). The
native lane's branch is merged here at aed77612c0.

## 8. Item 8 in `.vs`: the ports and their identities (2026-11-24)

Each port is held byte-identical to the Python or bash it replaces before that file is deleted; a subsection per tool.

### session-start

`toolchain/session-start.vs` (the tool, 571 lines) over `src/vs/toolchain/session.vs` (the library, 855 lines), and
`toolchain/wasm-image.vs` (31) over `src/vs/toolchain/image.vs` (157): every mode of `toolchain/session-start.py`
(prepare, harvest, exec, serve) and `scripts/wasm-image` whole. Ported: the partition of the startup set by the records
rules, the forms-digest cache, the install bundle's key and its selection (built in-process by
`vs.toolchain.records/bundle` when absent); THE IMAGE (the builder's `.cwasm`: the per-host cache, its key, the stat
memo, `make` by temp file and rename, THE CHECK and a refused image's `.wasm` fallback); the harvest, whole — THE
SESSION spawned through `vs.host/proc-run` with session-start.py's argv, its whole request stream on stdin and its rows
into a file (a harvest knows every request before the first answer), the rows cut per request as `Session.request`
reads them, the E-row refusal, `records/write` · `records/stamps` · `records/check` in-process and the HARVEST line;
and the started session (`start-session!`, start_session through a pipe: `vs.host/proc-open`, inst, every stale file's
forms one at a time, a file whose form answers an E row loaded whole) that `exec` drives one command at a time and
`serve` hands the caller. Run as `vs-aot --host --inherit-env --dir /::/ <tool>.wasm …`: without `--inherit-env` the
program sees no environment (MEASURED: `wasm-image dir` read `/.cache/vs-session/images`). A module's first run builds
it natively once (40-78 s here). Commits 2f61e9168f, 05b12d91e3, cf280118f5, 0b0d3b3fcd, 070d34ddda, 6e8b9a9b65,
38391d2dce.

**serve's pump is protocol-paced.** session-start.py pumps both directions on two threads, blind to the protocol. One
guest reads both the caller's stdin and the bridge's answers on fd 0, and the native host makes fd 0 the bridge's while
an op is outstanding (vs-load.c `w_fd_read`: queued answers, else the bridge's loop, else the real stdin) — so a read
waiting on the session's stdout cannot also watch the caller's stdin. The pump alternates by the protocol the caller
speaks: one whole request in (`<op> <id> <n>` and its n bytes), its answer passed through, byte for byte, up to the row
that ends it (session-start.py's table: inst I/E · stat S, U under `units` · eval load dump quit emit D · an unknown op
its E row); after `quit` or `dump` the session's end ends the serve. A caller that speaks the protocol sees no
difference; a header that does not parse is passed with the rest of the input, then the output to its end. The
bundle's key still hashes `records.py`'s bytes, as Python's does; it moves to `records.vs` with the deletion of
`records.py`. These spawn what session-start.py spawns (`wasmtime run … <image or builder> session … session.vs`), not
the `vs-embed` session §6's ruling names, so the two stay byte-comparable; they move with it.

Identity, Python against `.vs`, 2026-11-24 (a nested root `R/vs` → this tree; fixture `rec2`: a records copy with six
constructed stale cases — a span moved, a source gone, a deleted and a changed dependency, the macro edge through
cond-core, a drop-hc record):

| piece                                                      | compared                                                                                             | result                                                                                                                                                            | wall, Python / `.vs`            |
| ---------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------- |
| prepare, this tree                                         | `session-start.py --no-cwasm prepare` stdout                                                         | identical but `total_s` (fresh 2,761 · stale 0)                                                                                                                   | 0.16 / 3.8 s                    |
| prepare, fixture, cold forms cache                         | the same; the forms cache written                                                                    | identical (stale 93); forms cache identical                                                                                                                       | 0.16 / 6.3 s                    |
| prepare, fixture, cold bundle cache                        | the same; the bundle built                                                                           | identical but the bundle's tmp suffix; bundle 4,404,897 B identical                                                                                               | 1.9 / 58.8 s (`records/bundle`) |
| split-forms, split-forms-text, def names, ns form, doubles | records.py `split_forms`, session-start.py `split_forms_text`, `DEF_HEAD`, `duplicate_defs`          | identical over all 494 `.vs` files (30.3 MB)                                                                                                                      | 5.9 / 127 s                     |
| harvest (text.vs, session.vs; the closure adds core.vs)    | the request stream (the session stubbed), the records steps, HARVEST-CLOSURE, START counts           | identical (2,680 B)                                                                                                                                               | partition 0.47 / 6.5 s          |
| harvest of an eve-closure source                           | stderr, exit code                                                                                    | identical (rc 1)                                                                                                                                                  | —                               |
| harvest-check written                                      | records.py `cmd_stamps` + `cmd_check` + mode_harvest's HARVEST line, on hard-linked copies of `rec2` | stdout identical (stale 2, rc 1); stamped trees identical (42,274 stamps)                                                                                         | 12.4 / 236 s                    |
| harvest, whole (one corpus edit, below)                    | `session-start.py --no-cwasm --work … harvest`, into two real copies of `records/`                   | `diff -r` empty; stdout identical (15 lines, rc 1); rows identical but timings                                                                                    | 18.6 / 220.6 s                  |
| harvest, whole, THE IMAGE on                               | `session-start.py --work … harvest` (no `--no-cwasm`), fresh `cp -a` copies                          | `diff -r` empty; stdout identical (7 lines, stale 0, rc 0); rows identical but timings (70)                                                                       | 17.6 / 223.6 s                  |
| prepare, THE IMAGE on                                      | `session-start.py prepare`                                                                           | identical but `total_s` (builder = the image)                                                                                                                     | —                               |
| exec: eval ×4 · stat · quit (this tree, fresh)             | `session-start.py exec …` stdout and START                                                           | 30 rows identical but timings (13); START keys in order, values but timings, work, cmd identical                                                                  | 1.5 / 4.6 s                     |
| exec on the fixture (stale 93)                             | the request stream, session-start.py's session stubbed                                               | identical (1,054,087 B: inst, 3,099 re-presented forms, eval, stat)                                                                                               | —                               |
| THE IMAGE (wasm-image.vs against scripts/wasm-image)       | dir · host · make · path on the shipped builder; refusals                                            | identical: `.cwasm` 81,899,600 B and `.key`; memo name and contents; `.ok`; memo hit; VS_IMAGE=0; corrupt, another host, truncated re-keyed (rc 2, the same line) | make 17.1 / 22.4 s              |
| serve: eval ×5 (an E row, a non-ASCII form) · stat · quit  | the same 141-byte stream piped through `session-start.py serve`                                      | stdout identical but timings (14 of 31 lines); START keys in order and values identical; rc 0 / 0                                                                 | 1.6 / 4.3 s                     |
| exec through the pipe, this tree (the same commands)       | `session-start.py exec …` stdout and START                                                           | 32 rows identical but timings (15); START identical                                                                                                               | 2.6 / 5.5 s                     |
| exec through the pipe, the stale fixture (stale 97)        | the same, a real session re-presenting the stale forms                                               | stdout identical but timings; START: presented 3,112 · compiled 125 · compile_counts · no fallback · inst row identical (Python, run first, built the bundle)     | ~50 / ~50 s                     |

The whole harvest (2026-11-24, at 95cf5b9b69 + this unit): a scratch tree `T/vs` (hard links of this tree) with one
corpus edit — `vs.compiler-utils/form-repeat`'s docstring in `compiler_utils.vs`, the smallest corpus file — harvested
once by each side from a shared prebuilt bundle into `cp -a` copies of `records/` (`records.py write` and
`records/write` write in place, so hard-linked copies would share the edit). Both: `RECORDS-WRITE: units 32 · records
changed 1 · diverged 0`, `RECORDS-CHANGED vs.compiler-utils/form-repeat`, 42,274 stamps, `HARVEST: src/vs/compiler_utils.vs ·
minter a1e26109de831770 · stale 8 doubled 0` (the 8 stale were stale on the tree before the edit: kernel-port and
analyzer spans), exit 1. `harvest.rows`: 319 rows each, 70 differ only in their timing fields (a V row's and a D row's
elapsed µs, a T row's analyze / ir / emit µs). Not exercised: the work dir's removal (both runs named `--work`). The
`.vs` wall's excess is the in-process records verbs (write, stamps, check; stamps + check alone took 236 s on the
fixture above): the session is the same `wasmtime` process on both sides, and the partition took 4.7 s.

**What is left of session-start.py, and its callers (2026-11-24, `grep` of toolchain/ scripts/ bin/ test/hosts/ docs/
and the parent tree).** No mode is unported. It is run by `toolchain/vs-build` (bash) only — whose `.vs` successor,
`toolchain/vs-build.vs`, already spawns `session-start.vs harvest` (the driver's lane) — and named in text by
`toolchain/mint-records` (Python; retires with it), `toolchain/vs-build.vs`'s decommissioned-mint hint (SWITCHED,
6e8b9a9b65), `docs/procedure.md` §1 step 5 and `CLAUDE.md` (THE FAST LOOP's harvest command), `toolchain/README.md`,
`toolchain/byform-link`'s help, comments in `eve-mint`, `pmint2.py`, `records.py`, and the parent's docs
(`CLAUDE.md`, `AGENTS.md`, `docs/build-system/`). It is deleted when `toolchain/vs-build` is, and the fast loop's
documented command moves to the `.vs` tool. scripts/wasm-image: `scripts/vs-wasm-leg` sources it for every run of the
pair — FROZEN, waits on the native lane's `vs.main`; `toolchain/land-prime` (bash) makes the landed images — waits on its
own port; session-start.py — retires with it. A stray, empty `/.cache/vs-session/images` was left by the first run
without `--inherit-env`; removing it was refused by a safety check, so it stays for the operator.

**Two defects found and fixed:** a stat's mtime read as one number lost its ninth digit (~1.8e18 ns is past 2^53;
the memo name read `.743423488` against stat's `.743423434`): `image/stat-key` divides over 16-bit limbs. And the string scans searched for the next backslash without a bound, so a file of many
strings and few backslashes was quadratic (program_runtime.vs: 112,640 quotes, 160 backslash lines — the split did not
finish in 140 s); bounded to the string's own span, all 494 files split in 127 s. **Open, not this lane's:** the
in-process records verbs run far behind Python (the cold-bundle prepare 58.8 s against 1.9 s, 31x; stamps + check
236 s against 12.4 s, 19x) — measured here, owned by the records port. The harvest partitions once where session-start.py partitioned twice with
nothing written between.

**The late-body harvest defect (2026-11-24, ~6:10 AM ET, at 2f30959e44).** Reported by the B1 lane (a harvest of
core.vs rewrote 16 records carrying an `order 100000x` line: `fn` + `fn.1`, the order line gone, 12 `diverged=`, check 431
STALE). RE-DERIVED here with no edit at all: `session-start.py harvest src/vs/core.vs=src/vs/core.vs` into a `cp -a` copy
of `records/` — `RECORDS-WRITE: units 25 · records changed 16 · diverged 12`, `stale 431 · doubled 0`. The 16 are exactly
the 16 vs.core records with a span and no `deps` file: late bodies (THE DEFERRED EMIT framed them, `order 1000000` to
`1000010`; no Y rows, so no deps and no stamps). ROOT CAUSE, the bundle: `records.py bundle` (and `records.vs`'s twin)
wrote a definition's cache entry (tag 8) only when its `deps` file exists, so these were installed with no entry and THE
SESSION recompiled all 16 forms (25 K rows where 9 recompile otherwise); `units_of` then filed each installed copy (in the
ns-eval request's window, named by the load's V row — the `late` path) into the recompiled unit: two modules, its rank in
its own form (0: no order line), new bytes read as an emitter divergence. FIX at the producer, both ports: every record
with a span is a cache entry, its deps the `deps` file's lines, none when there is none (records.py `cmd_bundle`,
`vs.toolchain.records/bundle`; the bundle key hashes records.py's bytes, so a cached bundle is not reused). RECEIPT, the
same no-edit harvest on fresh copies, each side: entries 2,757 → 2,773, `RECORDS-WRITE: units 9 · records changed 0 ·
diverged 0`, `stale 0 · doubled 0`, rc 0; the bundle byte-identical across the two ports (5,027,109 B); the two written
trees identical and stdout identical; against `records/` one added file —
`vs.core/prog--slurp-bytes--1/built/vs.core%2fprog-h-throwable@4de0e1a22b52`, which `records.py stamps` alone adds to an
untouched copy too (pre-existing tree state: its `deps` names `prog-h-throwable` and the tree has no stamp for it; not
written into the tree here, its provenance unknown). Also fixed: the `.vs` harvest printed its START line twice (a
leftover of the stream-only version); now once, after `inst`, as session-start.py. NOT CHANGED: `units_of` still merges an
installed copy into a unit the session recompiles under the same name; with every installed definition now an entry and
the harvest's closure keeping stamped callers out of the bundle, no harvest at this pin reaches it.

### records.vs (`toolchain/records.py` → `src/vs/toolchain/records.vs`)

The library `vs.toolchain.records` (each verb a function a `.vs` build program calls in-process) and the tool
`toolchain/records.vs` (records.py's arguments and stdout), built with `bin/vs compile toolchain/records.vs -o
records.wasm` and run as `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864
--env PWD=$PWD --dir /::/ records.wasm <verb> …`. Every receipt is records.py and records.wasm on the same input, run
from this tree's root at the same commit; "identical" is `diff -r` of the trees or directories they wrote (empty) and
`cmp` of their stdout (2026-11-23, ~7:35-8:55 PM ET; CORRECTION: first written "2026-11-24, ~12:35-1:55 AM ET", the UTC clock read as ET).

| verb         | input                                                                                                                                                         | result                                                                                                                       | records.wasm wall |
| ------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- | ----------------- |
| `check`      | this tree; a staled scratch copy (ba4bfe2fbf)                                                                                                                 | stdout identical, both exit 1 on the copy                                                                                    | —                 |
| `linkstream` | `records`                                                                                                                                                     | all.rec + 7,511 m<k>.wasm identical, stdout identical (6,973 definitions)                                                    | 130 s             |
| `stamps`     | a hard-linked copy perturbed six ways (a stamp removed, re-dated, a tombstone, a non-dependency, a `built/` dir removed, a vs.macros record edited)           | the two copies identical after each tool, stdout identical (42,275 stamps)                                                   | 97 s              |
| `family`     | `value`, `collection`                                                                                                                                         | stdout identical (8,426 / 478 records)                                                                                       | ~30 s             |
| `evestream`  | the whole closure; a 20-source subset                                                                                                                         | p.rec, m<k>.wasm, names, macros, forms identical (4,715 definitions, 11,235 modules; 421, 647)                               | 202 s / 58 s      |
| `bundle`     | 40 names `--keep-order`; the corpus `--templates`; eve's names `--keep-drophc`                                                                                | the bundles cmp-equal (78,997 B; 16,663,990 B at ba4bfe2fbf's build); the same refusal, exit 1 (4,762 link-flavored modules) | 2 s / 202 s       |
| `verify`     | a seal records.py `seal` wrote; the same seal edited (artifact sha, a record digest, a module sha, a deleted name, a stale record) against the perturbed copy | stdout and exit identical: VALID 55 · INVALID 58 sealed, 5 problems                                                          | 145 s             |
| `write`      | two plain copies of `records`, three session dumps (below)                                                                                                    | the two trees identical and stdout identical in each                                                                         | below             |

`write`'s inputs: (a) a harvest of seven corpus files, whole-file (`3=src/vs/analyzer_scope.vs:…` … `15=…backend.vs`,
5,118 units, 17 re-homed callers, 7 unnamed units skipped); (b) an eve-mint-par group's session `--forms` with
`RECORDS_VANAMES` (973 requests: 1,362 units, 1,014 changed, 430 diverged, 8 refused); (c) the same session
whole-file (50 written, 845 deleted, 6 refused, 2 statement-offset reports). records.wasm walls: (a) 554 s against records.py's 18.5 s, (b) 117 s against 3.4 s,
(c) 394 s against 38.1 s (it was 18 min before the deletion pass kept each record's source instead of re-reading the
whole tree once a source).

Defects found on the way, fixed in the port: `evestream` compared a record without an `order` line as nil (a
NullPointerException; records.py reads 0) and read an empty subset file as a subset (records.py: the whole closure);
`print` drops a string's first byte when it is 0x01, so `family` lost the 0x01 of every rest arm's name (66 lines) —
`say` writes that byte as the char. records.py's own, kept byte for byte so the outputs stay identical: it reads names
Latin-1 and writes `deps`, `pos`, `names` and stdout as UTF-8 text, so a name with a byte >= 0x80 is written
double-encoded (no such name in this tree; `py-text` reproduces it); `verify` reads a sealed record with no modules
(`record <n> <digest> `, a trailing space) as "modules changed"; `census` stops on a tree that holds kernel-port records
(`_record_offsets` reads their `k1.body` and `context` as wasm: `AssertionError: not a wasm module`), so the census of
this tree runs only with them removed — records.wasm refuses the same way, exit 1.

**Every verb ported (2026-11-23, ~9:30 PM ET to 2026-11-24 ~1 AM ET).** The rest of records.py's verbs, the same method:

| verb                 | input                                                                                | result                                                                           | records.wasm / records.py |
| -------------------- | ------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------- | ------------------------- |
| `stream`             | 40 names from a file; 3 names `--session=` an eve group's dump                       | r0/, r1/ (1,514 records), all.rec identical                                      | 0.4 s, 2.9 s / 0.2 s      |
| `closure`, `keepset` | a names file `--out`; a `d<id>.rec`; a session dump                                  | 3,957 / 3,838 / 7,986 definitions, the `--out` file identical                    | 7-11 min / 1.7-3.9 min    |
| `restream`           | a whole census stream; one with 16 earlier installs                                  | identical directory; the same refusal, exit 1                                    | 0.1 s                     |
| `seal`               | no closure; a closure file (42 records outside)                                      | identical `.seal` and stdout, exit 0 / 1                                         | 0.3 s                     |
| `stats`              | the tree; three names                                                                | identical (`per def 2150 B`: the half-to-even tie of 2149.5)                     | 23 s / 1.4 s              |
| `census`             | the tree without its 3,570 kernel-port records (11,690 records); the whole tree      | 501 lines identical; on the whole tree both refuse (`not a wasm module`, exit 1) | 43 s / 4.7 s              |
| `layout`, `minter`   | a plain copy with layout lines dropped, doubled and mis-tagged, minter lines dropped | the trees identical (4 records rewritten; 2 given a minter)                      | 60 s, 9 s / 5.6 s, 0.3 s  |

`toolchain/kernel-records` → `toolchain/kernel-records.vs` (vs.toolchain.records/kernel-records): boot.vs (480 defns)
and program_runtime.vs (3,031 defns; its ground, guard and leg data lines) from `.work/vs-build-k`'s plans and
`encode.out`, and boot's defns under `vs.kernel.wasm.vars` (the core-name roster; 36 defns removed), each into a root
seeded with that namespace and a stale record: the trees and stdout identical (2.6 / 15.0 / 2.3 s against 0.1-0.4 s).

`toolchain/served-stream` → `toolchain/served-stream.vs` over `src/vs/toolchain/served.vs`: `manifest` (a library
stream's dump and its prelude map), `records` (20 closure sources: evestream, files.sha256, namespaces, THE SHAPES,
then eve's bundle refused as records.py refuses it, exit 1), `java-closure` (two preludes; a source outside, exit 1),
`join` (two runs; `--drop-forms=3` renumbering a run's modules in place), `calls-macro` (eve's 67 macros over six test
files, none calling; over five crafted files: alias, refer, refer :all, a comment and a string, a look-alike
namespace), `lib-mint` (a prelude; a crafted library with reader conditionals, splices, discards, metadata, `#vs/dialect`
and a cut at 300 bytes): stdout, exit codes, stream directories and join outputs identical. Its first in-process
caller is the native front (2026-11-24, the native lane): `vs.main.build`'s windowed compile serves and mints THE
LIBRARY STREAM through `served/lib-mint` and `served/join` — no process, no Python — under the bash's key and
directory, so either front serves a stream the other minted (docs/chicory-selfhost/STATUS.md, "THE LIBRARY STREAM in
vs.main").

**SPEED (measured, wasmtime, records.py beside it).** Attributed by phase (`VS_RECORDS_TRACE=1` prints
`RECORDS-PROF` totals; wasmtime's guest profiler writes nothing for a program that ends in `proc_exit`) and fixed at
the producer, each verb re-run identical after: `esc`/`unesc` joined a piece a byte (22 s of stamps); `read-record`
split a record into a vector of lines and assoc'd a map a leaf (14.3 s + 16.5 s over the tree); `mem-offsets` conj'd
a set a load or store (43.5 s); `write` snapshotted the whole tree (12.4 s) and rebuilt the session's cid map a unit
(16.9 s); `canonical` and `session-form` cut a piece an instruction (35.6 s) and the record's offsets and calls took
two more walks; `vs.toolchain.sha256/hex` built a digest from 64 `subs` (3.8 s); `sort-strings` ran a `.vs` merge
sort where the runtime's native `sort` is 40x faster (it refuses a string that begins with 0x01: those keep the merge
sort). Before → after: stamps 97 → 38.7 s (records.py 3.8 s), check ~140 → 72.9 s (9.6 s), an eve group's write
117 → 43.4 s (3.1 s). The final build, every verb re-run identical against records.py on the current tree (2026-11-23 ~11:00 PM-midnight ET):

| verb (input)                             | before | after (wasmtime) | after (native: vs-aot --host) | records.py |
| ---------------------------------------- | ------ | ---------------- | ----------------------------- | ---------- |
| `stamps` (the perturbed copy)            | 97 s   | 37.5 s           | 27.2 s                        | 3.8 s      |
| `check` (the tree)                       | ~140 s | 72.9 s           | 52.7 s                        | 9.5 s      |
| `write` --forms (eve group, 1,362 units) | 117 s  | 45.3 s           | —                             | 3.2 s      |
| `write` whole-file (the same session)    | 394 s  | 112 s            | —                             | 39.0 s     |
| `write` whole-file (7 corpus files)      | 554 s  | 243 s            | —                             | 19.8 s     |
| `linkstream`                             | 130 s  | 71 s             | —                             | ~4 s       |
| `evestream` (the closure)                | 202 s  | 116 s            | —                             | ~5 s       |
| `bundle --templates` (the corpus)        | 202 s  | 90 s             | —                             | ~4 s       |

The native run is vs-aot's object of the same records.wasm (`--build` 28 s, once), its output identical. CORRECTION
(this round): the first comparison of `linkstream`, `family value` and `bundle --keep-order` read DIFFER against
records.py references taken before the branch merge rewrote 1,350 records files (3,571 kernel records, 6,975
definitions where the references had 3,570 and 6,973); re-taken on the current tree they are identical — a stale
reference, not a defect.

**The gap to ~3x is the runtime's per-operation cost**, MEASURED on this box (wasmtime): a persistent map assoc
45 us (CPython's dict ~0.05 us), a transient assoc! 18 us, a vector conj 9 us, a lazy-seq step 28 us (mapcat), a
`join-bytes` part 7.5 us, `subs` 2 us, a loop iteration 0.2 us and a byte read 0.5 us; `str` and `str/join` are 17x
faster than `join-bytes` but drop a leading 0x01 and re-encode bytes >= 0x80, so byte strings cannot use them. A
records.vs verb is a walk of instructions, lines and maps, so it runs 10-15x CPython's C builtins; closing that is the
runtime's (its map and seq costs), not this file's.

**records.py stays.** Its callers import it or run it, and none can switch here: `scripts/vs-wasm-leg` (FROZEN:
`linkstream`, `evestream`, `served-stream`), `toolchain/session-start.vs` (hashes records.py's bytes into its bundle
key), `toolchain/vs-build` (bash: check, linkstream, kernel-records), `scripts/check-artifact-freshness` and
`scripts/check-procedure-current` (bash, records.py named), and the Python tools other item-8 lanes port —
`session-start.py`, `pmint.py`, `pmint2.py`, `mint-records`, `eve-mint`, `eve-mint-par`, `fixed-point`. The
`.vs` tools (`vs-build.vs`, `session-start.vs`, `mintplan.vs`, `kernel-assemble.vs`) name records.py in comments only.
`toolchain/kernel-records` and `toolchain/served-stream` stay for the same reason: their callers are `toolchain/vs-build`
(bash) and `scripts/vs-wasm-leg` (FROZEN). Where a caller spawns a process (a session, the compiler) the gap is the
native launcher's (`src/engine/aot/`, vs.host `proc-run`), not this file's.

**The spawn and the front (operator, 2026-11-23 evening).** `scripts/vs-wasm-leg` is FROZEN: a change to the CLI's front
goes to the native lane's `vs.main`, never the bash. A `.vs` build tool spawns through `vs.host`'s proc family
(`proc-run`, `proc-spawn`, `proc-wait`; src/vs/host.vs at f3b49f39d5, from the native lane's 127152f247), run as
`vs-aot --host --dir /::/ <tool.wasm>` — not by exiting 3 naming the step. C2 was decided incremental static (~7:08 PM
ET): there is no session booted from records; a tool that needs THE SESSION spawns the existing dev-image session
(`vs-embed --exec-load abi … session …`, or natively `vs-embed-native`). The build's sessions need no interleaved
pipes: the harvest and both eve mints write their whole request stream first and read the rows after
(`:in :text`, `:out :file`); the fast loop's interactive session is the dev flow, not a build step.

### pmint2 / mint-records / `vs-build --plan` (2026-11-23, 7:25 PM ET)

Ported: `src/vs/toolchain/mintplan.vs` (884 lines) and `toolchain/vs-build.vs` (376 lines; verbs `plan`, `mint`,
`probes`, `plan2`, `tasks`). Every computation of pmint2.py's planner, pmint.py's `analyze_file` / `blanked_file` /
`load_in_txt`, mint-records' decisions and `toolchain/vs-build --plan`'s classification is `.vs`; where Python or bash
spawns a process, the `.vs` names the spawn and stops (below). Build: `bin/vs compile toolchain/vs-build.vs -o
<x>.wasm`; run: `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/
<x>.wasm <verb> …`.

| piece (Python / bash → `.vs`)                                                                                                                                                                                      | identity check                                                                                                                                                                                                   | result                                                                                                                                                                     |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `plan2` (records.py `units_of` on a whole-file dump, `analyze_file`, `split_forms`, `reaches`, `components`, `cand_costs`, `dp_partition`, `plan_file`, `lpt_makespan`, the beam; Python's `repr`, `.Nf`, `round`) | pmint2.py's own `do_plan2` (unchanged; its parse-probe session answered from the same walls) against `vs-build plan2 <work> <jobs> <out>`, `PMINT2_RATE_FACTOR` 1.68 / 1.0 / 1.38 / 1.03 at jobs 4 / 16 / 8 / 32 | stdout and the plan JSON (2,087,726 B) byte-identical at all four; the beam split analyzer 8, core 3, jit_wasm 3 at jobs 16                                                |
| the parse probes (`blanked_file` with nothing kept, `load_in_txt`)                                                                                                                                                 | `vs-build probes <work>` against do_plan2's `parseprobe/`                                                                                                                                                        | 14 files byte-identical                                                                                                                                                    |
| run2's tasks (`closure_of`, each task's blanked input, the LPT order, the `RUN2:` line)                                                                                                                            | `vs-build tasks <work> <plan> <jobs>` against `do_run2` up to its sessions (each answered rc 1)                                                                                                                  | jobs 16: 36 files byte-identical, `RUN2: 18 tasks over 7 files · jobs 16 · compiled 8466 defs`; jobs 4: 14 files; the submission order equal (Python prints by completion) |
| mint-records' decisions (arguments, the six refusals, the header, reference reuse, the product's copy)                                                                                                             | `toolchain/mint-records` against `vs-build mint <repo> <cwd> …` over one fixture: reuse, out not empty, unknown spec, DECOMMISSIONED, no builder, out = root-serial, no source                                   | exit codes, stdout and stderr identical in 7 of 7 but the measured wall (`0.0s` / `0.2s`); the product trees equal (`diff -r`)                                             |
| `toolchain/vs-build --plan` (the stale set by file, kernel / corpus / eve / other)                                                                                                                                 | against `vs-build plan <check-out> <tree>` over `records.py check`'s lines: this tree, and a hard-linked copy with `vs.macros/doseq-core` and `eve.slab-io/read-u8` removed                                      | identical but the clock (`(hh:mm:ss PM ET)`, masked): `0 records in 0 files`; `3493 records in 71 files` (2 corpus, 69 eve)                                                |

The fixture: no serial dump of the corpus is on this disk (`find / -name serial-rows.json`: none), and making one is a
mint. The corpus harvest at `/home/user/w/hv` loaded 7 of the 13 files whole (analyzer_scope, macros, analyzer, core,
jit_wasm, runtime_abi, backend: 5,101 definitions); each file's dump is `harvest.rows` with request ids re-numbered so
its load is request 1 (order kept), beside the harvest's `p.rec` and source copy. Walls are fixed in
`serial-rows.json` and `parseprobe/<stem>/wall`. The 13-file proof on real dumps, once a mint has banked them
(`<work>/serial/`, `serial-rows.json`): `PMINT2_RATE_FACTOR=1.68 python3 toolchain/pmint2.py plan2 <work> 4 py.json`
(it runs the probes), each `files[i].parse_s` of py.json written to `<work>/parseprobe/<stem>/wall`, then `vs-build
plan2 <work> 4 vs.json` and `cmp py.json vs.json` (stdout likewise).

Speed: `vs-build plan2` 97 s (probes 91 s) against Python's 8 s on the fixture — each of the 7 dumps is the 4.2 MB
harvest; a double `aset` costs ~4 µs and an int `aset` ~2.8 µs here (MEASURED, 3M-iteration loops), so the planner
keeps every table in int arrays and counts unions with a stamped walk, not bitsets.

The spawn gaps (the launcher's process capability, BUILD-CUTOVER.md C9): a whole-file session `wasmtime run <flags>
--dir <d>::/ <builder> session <stem> < in.txt > ses.out` with its wall (the parse probes, the file sessions, run2's
tasks); `wasmtime compile` of the builder (`ensure_cwasm`); `records.py write` / `stamps` / `check` (the records.py
lane's `.vs` — a library call once it lands); and for `vs-build`: the check, kernel-census, dsl-emit + wat2wasm,
kernel-encode-parity, kernel-records, the harvest, eve-mint, linkstream, byform-link, byform-land, kernel-rebuild,
kernel-module-build, check-unresolved-callees and `vs test`. `vs-build mint` exits 3 naming the spawn it reached.

Deleted: none. pmint2.py and mint-records stay until the sessions run from `.vs` (their serial2 / run2 / merge2 /
verify drive sessions and records.py) and their callers move (`toolchain/fixed-point` runs mint-records;
`scripts/check-procedure-current` lists it); `toolchain/vs-build` (bash) stays for its run steps.

Defects found in the Python (each kept in the port for identity, none fixed here):

- mint-records' `REPO` is `toolchain/../..` with no fallback: in the standalone tree its default builder and the
  `core` / `universe` sets resolve to `<parent>/vs/…` (records.py has the fallback; vs-build works around it with
  `.work/layout`). `vs-build mint` takes the repo explicitly.
- `forms_with_offsets` locates each form by searching for its text from the previous form's end: a comment holding a
  form's text ahead of it would misplace it.
- `blanked_file` UTF-8-encodes the declare built from latin-1-read names: a non-ASCII name's bytes change.
- plan2 on a file with no definitions raises KeyError (`ccost[(0, 0)]`); run2 asserts `len(cset) == set_size`, which a
  repeated definition name breaks (set_size counts positions, the closure names).
- plan2's output depends on measured walls (the serial rows and the probes), so it is not reproducible run to run:
  identity holds only with the walls fixed.

**mint-records' runs, spawned (2026-11-23, 9:40 PM ET).** `vs-build mint <tree> <cwd> …` now runs what it named: the
builder's `wasmtime compile` (pmint2.py `ensure_cwasm`), the whole-file sessions through vs.host's proc family —
`proc-spawn` / `proc-wait`, `jobs` at a time, longest first, pmint2.py's argv (`wasmtime run <flags>
--allow-precompiled --dir <d>::/ <cwasm> session <stem>`; `--serial`: pmint.py's, on the `.wasm`), cwd the dump dir,
stdin its in.txt, stdout ses.out, stderr ses.err — and `records write` / `stamps` / `check` in process
(vs.toolchain.records), the cold, refreshed, reused and serial paths with their state files (`files.json`,
`serial-rows.json`: json.dump indent=1). Run under the native host: `vs-aot --host --dir /::/ vs-build.wasm mint …`.
Identity (`m1.sh py|vs` + `m1-cmp.sh` in the scratchpad): `toolchain/mint-records` and `vs-build mint` over
compiler_utils.vs + wasm_numtype.vs, jobs 2, in fresh work dirs: cold, reused, refreshed (one copy edited outside every
form) and `--serial` — stdout and stderr identical with the walls and each side's own path masked (stderr adds
vs-aot's first native build, 4 lines); the four product trees, root-serial (446 files each), files.json,
serial-rows.json and the dumps (but the sessions' own ses.out / ses.err) identical. Still exit 3: `--partition`
(plan2's probes, run2, merge2, verify).

**`vs-build build` and `vs-build eve-mint` (2026-11-23, 10:05 PM ET).** `vs-build build <tree> [--plan] [--jobs N]
[--link <work>] [--land <work> <commit>] [--kernel] [--tests <names>]` is toolchain/vs-build's run: the stale set by the
in-process check, the kernel leg (kernel-encode compiled once, then per stale port kernel-census K1 on N jobs → dsl-emit

- wat2wasm → kernel-encode-parity → kernel-records, spawned with their env) beside the corpus leg (session-start.vs's
  harvest under the native host, `VS_HOST_CMD`, default `vs-aot --host --inherit-env --dir /::/`), the check, then
  linkstream in process, byform-link, byform-land, the nine files, the callees and the named tests. Identity (`b2.sh` in
  the scratchpad): two copies of this tree, `wasm_numtype.vs`'s `root-machine-type` given one more space inside the
  form; `toolchain/vs-build` against `vs-build build`: the records trees identical (`diff -r`, 96,482 files), stdout
  identical with the clock masked (`stale set: 1 records in 1 files`, `HARVEST: src/vs/jit/wasm_numtype.vs · minter
  a1e26109de831770 · stale 0`), the check line identical (`definitions 15261 · stale 0 · doubled 0 …`). Not exercised
  here: the kernel leg's census (no port stale), `--link` / `--land` / `--kernel` / `--tests` (a link and a land). Walls:
  bash 39 s; `.vs` 9 min 46 s, of which compiling session-start.wasm and the native builds of both tools (first run).

`vs-build eve-mint <tree> <list> <out-root> [<work>]` is toolchain/eve-mint: the request stream (records.py
split_forms, one form a request, `e<i>_f<j>_<base>`, `emit`, `dump`), the session spawned as eve-mint spawns it
(`vs-embed --exec-load abi [--cwasm] --dir <r0>::/ <image> session lazy macros library certs e000.vs`; `certs` since
2026-12-15, U7 §3 step 6), the E-row and dump
refusals, the family's records removed from <out-root>, then write `--forms --minter` (RECORDS_VANAMES), stamps and
check in process. Identity (`e1.sh`, both over copies whose vs-embed is a stub that answers nothing): the first 10
eve-closure files — request stream byte-identical (252 requests), 250 form files identical, stderr identical masked;
the whole closure — 128 sources, 3,378 requests, 114,979 B identical, 3,376 form files identical. NOT RUN: the
10-file mint by both into copies (`diff -r`): no dev image is on this box (`~/.cache/vs-hosts/dev-image/` holds none),
and making one is a `:redef` link (~400-750 s). The command, once an image exists: `toolchain/eve-mint <list10>
<copyA>/records` and `vs-aot --host --inherit-env --dir /::/ vs-build.wasm eve-mint <tree> <list10> <copyB>/records`,
then `diff -r <copyA>/records <copyB>/records`. eve-mint-par: not ported yet.

**`vs-build eve-mint-par` (2026-11-23, 10:40 PM ET).** toolchain/eve-mint-par's whole run in `.vs`: the closures (the
ns form's namespaces and `<ns>/` calls, B's word bytes and lookarounds scanned by hand; `--weights`' template edges and
T-row weights), the greedy plan, the EVE-PAR lines, plan.json, the groups' request streams (prefix `eval`s, `emit` / `emit
<k> <m>` / `emit 0 1`, `dump`), the sessions through vs.host proc (`--jobs` at a time), the refusals, the family
replaced, each group's write into its own copy of <out-root> (RECORDS_VANAMES from every session's p.rec), the homes
(closures and owned definitions by the earliest list place and form, the sliced copy with the most modules), the
cross-check (dircmp's entries and bytes), stamps and check in process. Identity (`e2.sh`, two copies with a stub
vs-embed): `--plan-only` byte-identical over the whole closure at groups 4 and 2, the first 10 files at groups 4 and
slices 3; a staged run over 10 files (3 groups, 14,346 B of requests) and the whole closure (2 groups, 130,128 B): every
group's request stream and form files, plan.json and stdout (walls masked, lines by completion) identical. NOT RUN: the
sessions and the write (no dev image on this box), `--weights` (it reads a serial eve-mint's reqs + rows), and rows.t
(the per-row arrival profile: proc returns a child's stdout whole, so no row is timed — named, not written).

**`vs-build mint --partition` (2026-11-23, 11:15 PM ET).** The partitioned path runs: plan2's parse probes (pmint.py
run_session on the `.wasm` builder, 4 at a time, their walls into the plan), run2 (each task's session on the precompiled
builder, `--jobs` at a time, its records written into its scratch root, `par2/results.json`), merge2 (every scratch copy
checked by its files' sha256 but `pos` and by pos_relation, the known cid def excepted; the owner's copy renamed in with
its provenance carried; mark-divergence; the plan's stamps; the check) and pmint.py's verify against root-serial, with
mint-records' classification. records.vs gained `stamp-all` and `carry-provenance!` (records.py stamp_all /
carry_provenance; `stamps` now calls stamp-all) and made `snapshot`, `mark-divergence!`, `record-digest`, `def-rel`,
`esc` and `unesc` public. Identity (`m2.sh`): m1's warm work dirs, `--partition`, jobs 2 — stdout identical with every
decimal and the side's path masked (PLAN2, RUN2, MERGE2, the check, VERIFY lines), the product trees identical (446
files), par2's task inputs identical, results.json identical masked, the parse probes identical. Each file planned k=1
(a split cannot merge yet, §2). Measured: a call with 8 arguments to a `declare`d defn raised ArityException under the
native host (`partition!` takes a map since).

**The eve mints, run (2026-11-23, 10:22-10:39 PM ET).** Probe 3's `:redef` image (`/home/user/R/probe3/link/byform.wasm`
and its `.symtab`, linked under a `<pair16>-probe3/` directory so eve-mint's minter rule reads the shipped pair,
a1e26109de831770), a copy of this tree (with `src/term/hosts/c/vs-embed`), the first 10 eve-closure files, each mint into
its own `cp -a` of `records/` (`e3.sh` in the scratchpad), one at a time:

| mint (10 files)                                  | Python / bash         | `.vs` under `vs-aot --host --inherit-env` | records                                   | stdout                                  |
| ------------------------------------------------ | --------------------- | ----------------------------------------- | ----------------------------------------- | --------------------------------------- |
| eve-mint-par `--groups 3 --jobs 3` (3 groups)    | 114 s (sessions 74 s) | 430 s (sessions 75 s, writes 175 s)       | identical, `diff -r` empty (96,448 files) | identical but the walls (masked)        |
| eve-mint (one session, 252 requests, V 249, E 0) | 103 s (session 83 s)  | 308 s                                     | identical, `diff -r` empty (96,448 files) | identical; stderr identical but timings |

Both pairs exit 1 alike: the check reads `stale 410` — the 410 records written name the shipped builder
(a1e26109de831770) as minter, which no record of their sources shows reproducing the tree's builder of record
(3535c2e5e08b2e71); identical in all four trees. The parallel and the serial mint's trees are also equal to each other
(`diff -r` empty). The `.vs` walls include the native builds' first run; its writes are the gap (175 s against 24 s).
