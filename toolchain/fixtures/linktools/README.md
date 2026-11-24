# linktools fixtures — the parity oracle for the `.vs` port of THE LINK's file tools (lane P6-4)

Inputs (every file's sha256 + bytes: `FIXTURES.sha256`):

- `src/fx.vs`, `src/fx2.vs` — the synthetic sources (fx2 = fx with one integer and one string changed).
- `windows/w0 w3 w6` — `valuescript.wasm compile pair w<S>:3 fx.vs` windows (the committed artifact at f63cad2c8),
  with three injected cases: `w3/m1.wasm` truncated to 20 B (wasm-validate rejects it), `w6/m2.wasm` emptied,
  `w6/m1.wasm` removed. `windows/dead` has modules and no `p.rec`. `windows/w9` is hand-built: a record whose
  module carries leaf-like constants outside its leaf table and a leaf at a corpus integer literal (65536), a
  closure entry, and a record with an empty module.
- `windows2/w0 w3 w6` — the same windows of `fx2.vs`, unmodified.
- `modules/` — validator cases (`.wat` sources beside those built with `wat2wasm [--no-check]`; the rest are
  hand-written bytes).
- `repo-tree/` — the ten corpus files at f63cad2c8, the corpus the oracle was banked against (dropdel's WORKTREE for
  `dropdel.stdout.txt`, and the integer literals scan-leaflike reads). Pinned so the oracle does not move with the tree.
- `repo-deleted/` — a WORKTREE for dropdel: `analyzer.vs` / `analyzer_scope.vs` with six single-line defns
  removed, the other eight corpus files symlinked to `repo-tree/`'s.
- `template/cut3.{wasm,symtab,names}` — dropdel's template: the committed `vs/src/vs/kernel/wasm/valuescript.wasm` at
  f63cad2c8 with its `valuescript.symtab` / `.names` (sha256 f14cb5b395a8f557…, 2,228,432 B; the same blobs).
- `modules/probes/` — the validator's rule probes: one small module per rule wabt applies under `--enable-all` that
  the hand-built cases do not reach (alignment, atomics, `ref.func` declaration and typing, global-init reads, limits,
  exports, start, elem types, br_table / select / unreachable typing, legacy and try_table exceptions, bulk memory,
  tables, multi-memory, memory64), each `<rule>.wat` assembled by `wat2wasm --enable-all --no-check`.
- `modules/names/` — `name` section probes (hand-built bytes): subsection order, function / local ordering and
  bounds, UTF-8, unknown subsections, a known section after `name`, two `name` sections, object-file custom sections.

Oracle (`oracle/`, the Python tools at f63cad2c8, run from this directory):

- `merge2.stdout.txt` + `merged/` (w0 w3 w6), `merge2-b.stdout.txt` + `merged-b/` (windows2),
  `merge2-dead.stdout.txt` (w0 dead w6: REFUSED, rc 1), `merge2-leaf.stdout.txt` + `merged-leaf/` (w0 w9).
- `kept*.txt`, `streamdiff*.txt` (wasm-tools absent: the objdump path), `leaflike*.txt`.
- `validate.txt` — `wasm-validate --enable-all` exit status per fixture module and per committed artifact;
  `validate-probes.txt` the same over `modules/probes/` and `modules/names/` (wabt 1.0.39, 2026-10-02).
- dropdel: `dropdel.stdout.txt` (repo = `repo-tree/`; 0 dropped), `dropdel-deleted.stdout.txt` (repo-deleted: 5 dropped,
  1 kept by a corpus token), `dropdel-keep.stdout.txt` (+ a prior-round `dropdel-keep.txt`: 4 dropped, 2 kept),
  `dropdel-forced.stdout.txt` (`DROPDEL_FORCE_DROP=vs.analyzer-scope/nsmod-wit`: 6 dropped); each stream dir holds
  its `dropdel.txt`. `verify-*.stdout.txt` — `dropdel.py --verify` after `pairlink cut3.wasm drop dropdel.txt all.rec`
  and `symtab.py seal` (rc 0, 0, 0, 3; the forced stream's `dropdel-keep.txt` is --verify's append). The linked
  outputs are not committed (2.2 MB each); `linked-outputs.sha256` records them — the link is deterministic.
- `dropdel-retyped` (added 2026-10-15, unit L17-link — NOT a Python-tool oracle: dropdel.py has no such rule; the expected
  files were written by hand before the rule existed, from the case's measured old-tool reading `KEEP vs.macros/-finite-num?:
  called by func 7000 "vs.macros/m-auto-par-min-size-set", which the link does not supersede`, 0 dropped): the template member
  `vs.macros/m-auto-par-min-size-set` (func 7000, plain, 1 param, no caller) calls the orphan `vs.macros/-finite-num?` (func 6992,
  its only caller); `src/retyped.vs` — `compile pair` window, merged by merge2 into `oracle/dropdel-retyped-stream/` — defines the
  member at 2 params, and `repo-retyped/` is `repo-tree/` with that defn changed the same way and `-finite-num?` removed.
  Expected: 2 dropped (the retyped member, `# retyped`, and its callee), `verify-retyped.stdout.txt` OK with 0 rows naming dropped
  functions (the link writes the generation's def a member row of the name: pairlink `Y … 1`, `D 2`). The old `--verify`, run over
  the same link, FAILED on that row by name — the reason `--verify` reads the `# retyped` line.

Re-verified on 9e71c7445 (2026-10-02): every Python tool re-run over these inputs reproduces every oracle file byte for
byte (and every linked output's sha256 in `linked-outputs.sha256`) once the corpus is `repo-tree/`. Before the pin, the
dropdel rows read the live tree and drifted: 9e71c7445's core.vs no longer defines 23 of the template's members, so the
tree stream dropped 22 (oracle 0) and the deleted / keep / forced streams 27 / 26 / 28 (oracle 5 / 4 / 6). That drift was
the corpus moving, not a tool; the pin removes it.

- `dropdel-declared` (added 2026-10-15, unit L17-link, second amendment; hand-written expectation like `dropdel-retyped`): the same
  template, a stream from `src/declared.vs` (the retyped member's def carries the string constant "-finite-num?" as a leaf), `repo-declared/` = `repo-retyped/` plus a corpus defn that binds a PARAMETER named `-finite-num?` (m-auto-par-size-label), so the corpus-token AND
  stream-leaf guards keep the orphan `vs.macros/-finite-num?` (RED readings, the tool before each step: `dropped 0 · kept by the guard 1`, `KEEP vs.macros/-finite-num?: a corpus token names it (-finite-num?)`, and with the token waived only, `the stream carries a name the link resolves to it (-finite-num?)`), and
  `repo-declared/vs/.dropdel-declared` declares it (`# LOCAL-TOKEN …`: both name guards waived). Expected: the same 2 drops, the same link and verify as
  `dropdel-retyped`, plus ` · declared 1` and `DECLARED vs.macros/-finite-num?: LOCAL-TOKEN …`.
