# The build as a library of itself (plan item G)

Operator, 2026-11-22: "VS is a library of itself, and is selfhosted, so should compile like a library of itself."
This file is G's first unit: the build graph as measured, its critical path, and the design of one `vs build`.
Every figure is a receipt (log path) or labelled COMPUTED. Box: 4 cores, 16 GB; the 2026-11-22 runs shared it with
other lanes (load average 8-9), so walls measured that evening are contended and say so.

## 1. The graph as it runs today (the CP17 landing chain, 2026-11-22)

| stage | inputs | outputs | wall | cores used | receipt |
|---|---|---|---|---|---|
| universe mint, serial | builder `valuescript.wasm`, 13 corpus files | universe records (6,880 defs) | 1,426 s; sessions sum 1,349 s | 1 (jobs 1: one session at a time) | LOG.md PLAN ITEM G; `w/um/work/serial-rows.json` |
| one-file re-mint (analyzer.vs) | builder, 1 file, banked dumps | its records + re-stamp + check | 262.5 s (session 248.4 s) | 1 | `w/um/mint3.log` |
| dev image (`:redef` link) | records tree | `byform.wasm` macro image | 396-628 s (log: 450-747 s) | 1 (a sequential script; `pairlink` is one process) | `w/um/chain.log`, `eve.log` |
| eve mint | dev image, 128 eve files in order | eve records (4,835 units) | 5,081 s session + write/stamps/check | 1 (one resident session) | `w/um/eve3.log` |
| linkstream | records tree | stream (7,392 modules) | 6 s | 1 | `resume.log` |
| byform-link | stream, kernel.wasm | builder pair `byform.wasm` | 391 s = template 43 · pairlink 263 · VALID 18 · unresolved callees 19 · arm check 47 | 1 | `w/cp17/link/byform-link.log` |
| byform-land | byform.wasm, source commit | nine landed files | 322 s = tool cache 85 · manifest 18 · core-modules 89 · core 5 · symtab verifies 22 · speed gate 30 · primes 72 | 1 | `w/cp17/link/byform-land.log` |
| named tests | landed pair | VS-TEST lines | ~380 s (11 tests, serial) | 1 | `resume.log` |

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

| run (builder 3535c2e5) | wall (contended) | CPU | identical to the serial tree |
|---|---|---|---|
| J2 cold universe, file-parallel jobs 4 (new default) | 1,895 s | 1,365 s | 59,465 files, 0 differ; check stale 0 · doubled 0 |
| J3 two changed files (core.vs, analyzer.vs), 11 reused | 404 s (sessions 379 s) | 548 s | 59,465 files, 0 differ |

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
- **The eve family is the same graph.** eve's files form a require DAG; independent subtrees go to separate
  sessions, each loading only its required namespaces' macros. The serial eve mint stays the reference until a
  parallel one is verified record-for-record against it (the round-1 mint's discipline).
- **The dev image, the link and the land are nodes, not tools.** The dev image is the link's output under
  `:redef`; it is needed only by the eve stage and rebuilt only when a universe record it serves changed. Inside the
  link, `unresolved callees` and `arm check` read only `byform.wasm` and run beside each other; inside the land, the
  speed gate, both symtab verifies, core-modules and the primes read only the pair and run beside each other.
- **Checks are nodes too:** records check, speed gate, unresolved callees, named tests — each a leaf of the graph,
  so a red one names its unit.

### Change list (rule 22: every edit before any long build)

1. `pmint2.reaches` fixpoint (done, §2). 2. `mint-records` file-parallel + incremental default; `--partition`
   opt-in until a split file can carry its serial `order` (done, §2).
3. `eve-mint`: split `eve-closure.txt` by its require DAG into independent chains; one session per chain; verify the
   merged records against the serial eve tree. 4. `byform-link`: run unresolved-callees and arm-check concurrently.
5. `byform-land`: run speed gate, symtab verifies, core-modules and primes concurrently after the manifest.
6. `vs build`: one driver over 1-5 reading `records.py check`'s stale set; the chain scripts retire into it.
7. Named tests run `--jobs 4`.
8. **The build is VS, not Python** (operator, 2026-11-22: "fold the minting and everything else in"). `vs build` is a
   `.vs` program run by the shipped CLI: the records staleness check, the per-form scheduler, the harvest and the
   merge move out of `records.py` (1,722 lines), `session-start.py` (728), `pmint2.py` (694) and `mint-records` (417)
   into `src/vs/toolchain/`, beside the 7,412 lines of toolchain already in `.vs`. Compiles run inside the resident
   image on its workers, so a landing stops starting the compiler afresh per stage and per file. Each Python file is
   deleted when its `.vs` twin produces byte-identical records.

### Expected wall (COMPUTED from §1-§2)

COMPUTED, uncontended 4-core box, from the rows above; "today" is §1's chain.

| stage | today | after G | basis |
|---|---|---|---|
| universe mint, cold (new builder) | 1,426 s | ~575 s | LPT of the 13 session walls on 4 = 342 s × 1.68 (probe2's 4-job slowdown, mint-records) |
| re-mint of changed files | 262 s (1 file) | ~max file × 1.03 | J3: two files in one file's wall |
| dev image | 396 s | 396 s | unchanged; rebuilt only when a record it serves changed |
| eve mint | 5,081 s | ~1,880 s | the require DAG's critical path is 37% of eve's 1.71 MB of source (a regex read of the ns forms; time taken ∝ bytes) |
| link | 391 s | ~372 s | unresolved callees (19 s) beside arm check (47 s) |
| land | 322 s | ~197 s | tool cache 85 + manifest 18 + max(core-modules 94, primes 72, speed gate 30, symtabs 22) |
| named tests | ~380 s | ~170 s | LPT of the 11 test walls on 4 × 1.68 |
| **chain** | **~6,900 s** | **~3,300 s** (cold builder: ~3,600 s) | the sum along the critical path |

The eve mint stays the critical path after G (57%). Its parallel form is the next unit, and it needs the per-file
verification first.
