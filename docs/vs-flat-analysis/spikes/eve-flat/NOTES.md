# eve-flat — Eve's flat implementation at the release tip: notes

Agent id `eve-flat`, lane M phase 2. All times US Eastern. Every claim carries its provenance:
**measured here** (command + log), **read** (file:line at the pin), or **cited** (another document's number, not re-run).

Logs and probe sources named below live beside this file under `logs/` and `probes/` (trimmed copies of the scratch
files); the scratch originals are under
`/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-flat/`.

## Provenance

- Eve work tree: `/home/user/eve-0932`, branch `claude/vibrant-brown-nkj1q4`.
- Release tip fetched Nov 16 2026, 1:13 AM ET: `release/eve-0.9.3.2` = `e3f43054bc6ce05aa36dc2105d72e7aeecd8006c`
  (committed Nov 16 2026 12:37 AM ET). The branch had moved 13 commits since the phase-2 pin `67fbb79bf`; fast-forwarded
  (`git merge --ff-only FETCH_HEAD`). All work below starts from `e3f43054b`.
- Tools on the PATH (printed by each run's log header): OpenJDK 21.0.12.1, Clojure CLI 1.12.0.1530, Clojure 1.12.0,
  babashka 1.13.229, jolt v0.8.23 (Clojure on Chez Scheme, reads the `:clj` text), jank, basilisp.
- Baseline runs read a frozen export of the tip (`git archive e3f43054b`), never the work tree, so a baseline cannot
  pick up an edit in progress.
- How this tree runs its JVM tests (read, `deps.edn`): alias `:jvm-test` = `:paths` (src + the `hosts.edn` `:jvm` roots)
  + `test/` + test.check + cognitect test-runner. The runs here use that classpath (`clojure -A:jvm-test -Spath`) under
  `java … clojure.main`, one JVM per test namespace.

## Log

- Nov 16, 1:13 AM — fetched, fast-forwarded to `e3f43054b`, notes file created.
- 1:16 AM — defect A re-derived at the tip (below). A second defect found beside it: the checked door refuses every
  chunk the writer writes.
- 1:19–1:29 AM — flat suites baseline at the tip, twice (the first run's 16 out-of-memory errors were the kit's).
- 1:29 AM onward — baseline benchmark; fix A written; type-hint pass written in a separate work copy.

## A. `eve.flat/pack` — re-derivation, decision, fix

### A.1 Re-derivation at the tip (measured here)

Probe `probes/rederive.clj`, log `logs/a1-rederive.log` (tree `e3f43054b`, clean; Java 21.0.12.1; Clojure 1.12.0):

| call | answer at `e3f43054b` |
|---|---|
| `(flat/pack recs)` | a `eve.flat.chunk.FlatBatch` handle (the docstring says "as one byte array") |
| `(flat/open (flat/pack recs))` | **`ClassCastException`: FlatBatch cannot be cast to `[B`**, at `eve.flat.chunk/header-ctx` (chunk.cljc:1363) |
| `(flat/bytes (flat/pack recs))` | `byte[1080]` |
| `(flat/open (flat/bytes (flat/pack recs)))` | a FlatBatch |
| `(flat/open-checked (flat/bytes (flat/pack recs)))` | **refused: `:digest-mismatch`** "the chunk's SHA-256 does not match its content" |
| `(flat/open 42)`, `(flat/open "str")` | `ClassCastException` (Long / String cannot be cast to `[B`) |
| `(flat/open nil)` | typed: `{:type :eve.flat.chunk/short}` |
| `(flat/bytes 42)`, `(flat/bytes {:a 1})` | typed: `{:type :eve.flat.chunk/not-a-handle}` |

The phase-1 claim holds at the tip (the line moved from 1240 to 1363). The fifth row is a second defect.

### A.2 The second defect: the checked door refuses the writer's own chunks (measured here, cause read)

- **Measured.** `eve.flat.io-test` at the tip: 3 tests, 2 passing assertions, **3 errors**, all
  `flat/open-checked refused (digest-mismatch)` (log `logs/suites-baseline-each.log`). `eve.flat.io`'s reader has one
  door, `eve.flat.check/open-checked` (io.cljc:219), so the stream reader refuses every frame its own writer writes.
  The manifest marks H8.1–H8.3 `:built` (`test/eve/flat/requirements.edn:115-117`).
- **Cause, read.** One flag bit has two meanings in the tree:
  - FORMAT-V1.md §2: flags bit 1 is DIGEST — "a 32-byte SHA-256 of the chunk, its own field zeroed, ends the chunk".
    `eve.flat.contract/flag-digest` = 2 (contract.cljc:33); `eve.flat.check` verifies it (check.cljc:758, 711-719);
    `eve.flat.place` reads it for an image's end (place.cljc:106).
  - `eve.flat.chunk/build-chunk` sets the same bit on EVERY packed chunk for the root recipe ("R12", Nov 14): "flag bit
    1 and a 40-byte slot after the header — [hasheq i32][digest 32 bytes][pad]" (chunk.cljc:1183-1195, 1219-1221), and
    `header-ctx` reads it back as the recipe (chunk.cljc:1394).
  So the checker reads each packed chunk as digest-bearing, hashes it, compares with the chunk's last 32 bytes (which
  are nodes) and refuses.
- The three golden rows of `test/eve/fixtures/flat-bytes.edn` carry flags `0200`: they were regenerated with the recipe
  on bit 1.

### A.3 The contract, decided from evidence

**`eve.flat/pack` answers the chunk bytes.** The evidence, all read at the tip:

| evidence | says |
|---|---|
| `eve.flat/pack` docstring (the surface "frozen in Wave 0", flat.cljc:9, 70-74) | "one or more 64 KiB chunks … as one byte array" |
| `doc/flat/FLAT.md` §How it works, the verbs line | "`pack` (value → chunk bytes), `open` (bytes → a flat value, read in place)" |
| `doc/flat/FORMAT-V1.md` §1 | "`pack` (image or slab → packed)" |
| the sibling verb `detach` | its lane function conformed to the frozen docstring: `image_test.cljc:190-202` pins "the frozen public verb: eve.flat/detach answers the image bytes" |
| `eve.flat/open` and `eve.flat/bytes` docstrings | `open` takes bytes; `bytes` gives "the byte array a flat value stands on" — a three-verb byte surface |
| callers of the public `eve.flat/pack` | none: in this tree, in atom.broker main, in cohost (grep; only phase 1's probe) |
| callers of the lane's `eve.flat.chunk/pack` | all of them hold the handle (freeze.cljc:525, 592, 597, 642, 651; io.cljc:54; every test) |
| git history of the docstring | not available on this branch: `src/eve/flat.cljc` arrived in one squashed commit (`4ab96a94`, Nov 12) |

So the public verb and the lane function are two different things with one name, and only the delegate was wrong. The
fix keeps both: `eve.flat/pack` answers bytes; `eve.flat.chunk/pack` keeps answering the flat value in one step (it is
what a deref's delivery calls). If the operator prefers the other reading — the public verb answers the flat value —
it is a two-line change in `src/eve/flat.cljc` and the docstring; `open` already answers a flat value as itself.

### A.4 The fix (in `/home/user/eve-0932`, banked as its own commit once the suites are green)

| file | change |
|---|---|
| `src/eve/flat.cljc` | `pack` answers chunk bytes (a scalar answers itself, FORMAT-V1 §2); `open` also accepts a checked handle and a value already flat; `bytes` also accepts a checked handle; docstrings say what each verb answers |
| `src/eve/flat/chunk.cljc` | `header-ctx` refuses non-bytes by name (`{:type ::not-bytes}`) instead of a class-cast error; `open` answers a flat value as itself; new `handle?`; the recipe moves to its own optional flag, **bit 3 (value 8)**; the checked door (`open-checked`) no longer latches the recipe |
| `src/eve/flat/check.cljc` | knows RECIPE: with the bit set on a packed chunk the body starts at 72 — tables, root and child offsets are held above the slot; new refusal `:recipe-out-of-range`; DIGEST unchanged |
| `src/eve/flat/contract.cljc` | `flag-recipe`, `recipe-offset`, `recipe-size`, `recipe?` |
| `src/eve/flat/io.cljc` | a frame is opened through `chunk/open-checked` (stream bytes are untrusted: the recipe is not believed) |
| `test/eve/fixtures/flat-bytes.edn` | the three golden rows' flags word `0200` → `0800`; no other byte moves |
| `test/eve/flat/pack_open_test.clj` | new: 9 tests pinning both defects and the typed refusals |
| `doc/flat/FORMAT-V1.md`, `doc/flat/FLAT.md` | flags row, the root recipe paragraph, §8 and §10 notes; the verbs paragraph; a dated status section |

Why the recipe moved and DIGEST stayed: FORMAT-V1 is "the format of record", four namespaces and a malformed-fixture row
implement its bit 1, and FORMAT-V1 §11 says an addition an old reader may skip rides an optional flag bit. No stored
chunk is orphaned in a way that reads wrong: a chunk written with the old bit opens through `open` with the recipe
unlatched (hash and digest computed by the walk — slower, still right).

Why the checked door stopped believing the recipe: it is the writer's claim about a value's hash and content digest,
and `eve.flat.io` reads untrusted streams. Believed, a forged slot makes a vouched value hash and compare as another
value. Computed on demand, the answers are the same for an honest chunk and true for a forged one.

### A.5 Findings on the way, not fixed

- **The recipe's hasheq is host-specific and travels untagged** (read). FORMAT-V1 §8 rules `hash` out of the bytes
  because it is host-specific; the recipe stores the writer's. The golden row for `[1]` carries `9dc2a9ad` =
  the JVM's `(hash [1])`; ClojureScript hashes the integer 1 as 1, so its fold differs. A reader of another host family
  — VS included — must not answer the stored hasheq. It also breaks "one value packs to the same bytes on the JVM and
  on Node" (X1.2) for any value whose element hashes differ by host. Not measured on Node in this lane.
- **`bytes` / `open` do not know the multi-chunk delivery** (read): a vector root derefs as
  `eve.flat.freeze.ConcatBatch` (freeze.cljc:292), which does not implement `IFlatHandle`.
- **`eve.flat/open-checked`'s docstring said "a flat value"; it answers a checked handle** (measured: `CheckedBytes`).
  Corrected in the docstring; `open` now reads the handle, so the two-step composes.

## Flat suites at the tip — the baseline (measured here)

One JVM per namespace, 4 GB heap, on the frozen export. Log `logs/suites-baseline-each.log`.

| namespace | tests | pass | fail | error | reading |
|---|---:|---:|---:|---:|---|
| chunk-test | 8 | 153 | 0 | 0 | |
| check-test | 5 | 73 | 0 | 0 | |
| **io-test** | 3 | 2 | 0 | **3** | the flag collision (A.2) |
| column-test | 5 | 9,459 | 0 | 0 | |
| container-test | 5 | 38 | 0 | 0 | |
| contract-test | 3 | 33 | 0 | 0 | |
| requirements-test | 2 | 593 | 0 | 1 | a `.cljs`-only test marked `:built` (FLAT.md's "manifest host-blindness") |
| sister-test | 6 | 45 | 0 | 0 | |
| proto-types-test | 10 | 86 | 0 | 0 | |
| own-type-delivery-test | 5 | 24 | 0 | 0 | |
| list-test | 2 | 12 | 0 | 0 | |
| dataset-batch-test | 3 | 29 | 0 | 0 | |
| tally-count-test | 5 | 80 | 3 | 0 | written-counts (the F5 spike, not adopted) |
| stream-test | 7 | 30 | 0 | 0 | |
| build-test | 4 | 354 | 0 | 0 | |
| image-test | 7 | 204 | 2 | 0 | image-read-speed gate (FLAT.md's Z1.7 miss: ratios 142.9 and 26.5 against ≤ 1.2) |
| place-test | 7 | 95 | 1 | 0 | place-exact-on-loss-and-throw: 421 against 422 |
| alloc-run-test | 6 | 32 | 0 | 0 | |
| host-suite-test | 1 | 330 | 1 | 0 | the hosts list lacks `:squint` |
| flat-smoke-test | 3 | 7 | 0 | 0 | |
| journal-test | 1 | 10 | 0 | 0 | |
| disk-test | 2 | 7,462 | 0 | 0 | |
| transfer-test | 6 | 149 | 1 | 0 | transfer-in-process residual census `[2 1 0 0 0 0]` |
| **total** | **106** | **19,300** | **8** | **4** | |

**Correction banked (a kit artifact, not a product defect).** The first baseline ran all 23 namespaces in ONE JVM at
the default heap (3.8 GB) and read 5 failures and 20 errors (log `logs/suites-baseline-onejvm.log`). Sixteen of the
errors were `OutOfMemoryError: Java heap space` from stream-test onward: heap domains accumulate across namespaces.
One JVM per namespace: 8 failures, 4 errors, none of them out of memory. The discriminator is the process boundary.

The 8 failures and the requirements error are at the tip before any change of this lane; none is in a namespace this
lane edits except io-test.
