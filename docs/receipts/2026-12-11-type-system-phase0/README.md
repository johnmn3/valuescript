# Type system, unit 0 — the baselines (2026-12-11)

Unit 0 of `docs/type-system/PLAN.md` §8: the scoreboard and pipeline rows on the current pair, the census of
which shape passes fire, and the language subset the model (unit 6) must cover. Everything here was measured at main
73cc31ba0f2 on a linux-x86_64 box (the dev branch at 0333240395f carries only this receipt and the restored benches).

## 1. Static census over the records tree

The call graph comes from `records/` (19,432 records, 142,761 caller → callee edges), with each record's callee list
read with `awk -F'\t'`.

| file | what it counts |
|---|---|
| `census-core-public-callees.txt` | the 270 public `vs.core` entries the corpus calls, by the number of calling records (2,222 distinct `vs.core` callees in all). Top: `seq` 160, `first` 110, `string?` 109, `next` 106 |
| `census-bare-leaves-top400.txt` | the 400 most-called runtime leaves (`values-equal` 3,299, `lookup-value` 2,408, `str` 1,359, `throw-error` 1,296, `deref` 1,259, …) |
| `census-host-names.txt` | the 104 host-bound names a record calls directly (`System/getenv` 81, `System/currentTimeMillis` 57, `Thread/sleep` 18, the `wasi/*` names, …), named directly by 322 records |
| `census-source-shapes.txt` | the shapes the shape passes and unit 5 target, counted in the sources (opportunities, not firings) |

**The subset unit 6 has to model** (the special forms by records that use them): `let` 221, `.` 210, `fn` 187,
`if` 173, `do` 119, `loop` 92, `quote` 86, `recur` 78, `def` 65, plus the core entries above. That is the "VsM subset
the corpus needs" that §8 row 0 asks for. The model's cost is now the size of these two lists, no longer unknown.

**How far each capability reaches** (transitive callers over the edges, the input to unit 4):

| capability | records that reach it | namespaces |
|---|---|---|
| `System/getenv` | 939 | 12 |
| clocks | 2,977 | 98 |
| sleep | 2,950 | 98 |
| wasi filesystem | 2,946 | 96 |

So a capability ceiling checked only at a direct host call would miss most of the code that can reach one. The
summaries have to be transitive (unit 4's per-SCC rows).

## 2. Shape-pass firings in the shipped records

Counted from the names the passes leave in the records: 9 `__zhcap` records, 4 `__zhsp-*` records over 2 definitions
(both in `eve.net.ed25519`), 11 `__line-fold` records, and the `lzxf` lowering in core. Sources hold far more
opportunities (`census-source-shapes.txt`: `reduce` 725 in src/vs, `loop` 4,139, `let-atom` 25, `->>` 13), so the
passes fire on a small fraction of what they could reach. That gap is what units 2 and 5 are for.

**Not measured: firings on the test suite.** Only four passes have a trace switch (ESC, F5, PAR, ROW). A uniform
firing trace for every pass is the first item of unit 1 (`docs/type-system/U1-types-as-facts.md`), and the
test-suite firing census runs once that trace exists.

## 3. The scoreboard

SCOREBOARD_SECTION

## 4. The pipeline rows

PIPELINE_SECTION

## 5. Defects found while measuring

- **`vs bench --help` runs the bench instead of printing help.** Two attempts piped to `head` had to be stopped.
- **A box that pulled across a front change kept its old front.** The installed front here was stamped 1552372a (the
  branch before its fast-forward to main), and `vs bench` failed with "unknown verb 'bench'". That is the explicit-upgrade
  rule working as written (`aot/vs.c` "UPGRADES ARE EXPLICIT"). But the pack carries a current front, and
  `pack_front_install` only runs when no front is cached. So a user who pulls runs the old front until `vs upgrade`,
  even though the pack's front would serve with no compile. Moving the old front aside installed the pack's front at
  once ("the front is this engine pack's own"). The fix belongs to the launcher: adopt the pack's front over a stale
  cached one when the pack's front matches the tree.
