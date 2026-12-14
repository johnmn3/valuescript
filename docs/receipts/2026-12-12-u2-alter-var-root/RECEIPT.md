# U2 TS-U2.6 · alter-var-root on a plain defn reaches its callers (2026-12-12, ET)

Unit 7 carrying unit 2's lane, on ts/unit-2 after `8fa84f057`. C's ruling (out/u2.md 7:46 AM ET, on in/u2.md 7:37 AM
ET), verbatim: "(1) Clojure's answer: the caller sees alter-var-root on a plain defn. docs/semantics.md §Redefinition
already takes Clojure's side for a name defined twice: program_runtime.vs $premark marks the name, every call goes through
the var ($rd_mark), nothing binds or inlines it. A name defined once keeps the direct call, so alter-var-root misses an
already-compiled caller. That direct link is the defect. (2) It is yours, now, as a unit. The fix is at the same producer:
$premark (or $rp_count's pass) also marks a name whose var the unit hands to alter-var-root, (alter-var-root #'f …) or
(alter-var-root (var f) …), so its calls go through the var, exactly as a twice-defined name. Name the limit as the
redefinition rule names its own: an alter-var-root in another eval / load-string unit is that unit's (marks are per
process)." The change list was frozen on in/u2.md at 8:03 AM ET, before any edit, and the commit carries exactly it.

## Where the producer is

$premark and its $rp_count are not on the live path. boot.vs:198-199 says: "The whole-file $premark is uncalled since
the per-form compile arm (Branch A): the marks come from the def-index". Boot calls `program/defindex` at boot.vs:16041
(THE SESSION's request), 16128 (a top-level unroll's new forms) and 18328, and imports `program/premark1` only.

$defindex walks the unit's READER forms in two passes, count then mark. Its first pass already holds THE REDEF SCAN
(`$dfs_redefs`, lane D4, 2026-11-23). The scan counts, with `$dfcount`, one more time each name that:
- a `with-redefs` binding vector names, or
- a `with-redefs-fn` map's `(var f)` key names.

The name then reads as defined twice (`rp:`), and the twice-defined path follows from that mark alone:
- `$dfmark` sets `rd:`, not `fn:`;
- `$premark1` / `$rp_dup` → `$rd_mark`;
- `$lf_top` / `$hb_lift` lift each def's body under a private name;
- `$sv_walk`'s IRCall arm turns every by-name call of an `rd:` name into a call on the var's value.

The fix is one more arm of that scan. It is the same producer C named: the pass that counts names for the redefinition
marks, in its live (Branch A) spelling.

## What was written

- **`src/vs/kernel/wasm/program_runtime.vs` `$dfs_redefs`**: a third arm. `(alter-var-root X …)`, where X is a 2-list
  headed `var` with an unqualified name, goes to `$dfs_redef_sym`, then `$dfcount`. The literal is `alter-var-root`, 14
  bytes: `0x61762d7265746c61` (`alter-va`), `0x746f6f722d72` (`r-root`), read with `od`. The `var` test is the
  with-redefs-fn arm's own. `#'f` reads as the same 2-list (`$vq`, program_runtime.vs:5523: `list2 "\x01var" form`), so
  one arm takes both spellings. THE REDEF SCAN's comment gains the ALTER-VAR-ROOT paragraph: the measured red and the
  limits. No other kernel form changes. `$rp_count` (uncalled) is left alone.
- **`docs/semantics.md` §Redefinition**, in the same commit:
  - the producer's spelling is corrected ($defindex; $premark / $rp_count named as the pre-Branch-A pass, uncalled);
  - a new paragraph: a name the unit redefines without a second def (with-redefs, with-redefs-fn, alter-var-root by
    `#'f` or `(var f)`) takes the same path;
  - the three limits;
  - the measured red, and where the pins live.
- **Pins.**
  - `u2_redef_test.vs` gains the `#'f` spelling: `qstep` / `qcall`, `(alter-var-root #'qstep …)`, and the deftest
    `alter-var-root-by-var-quote-reaches-the-caller` (5050 / 2475.0 / Double, Clojure's).
  - Both pins' docstrings name the producer fix and the landing it waits for.
  - Both stay in `test/xfail/`.
- **`docs/type-system/U2-unboxing.md`**:
  - the §2.2 (d) pin bullet gains the defect and its producer, and the tag-1 consequence (below);
  - the §4 rows for TS-U2.6 and TS-U2.15 name the producer and the landing.

## The limits, as named

- An alter-var-root (or with-redefs) in another `eval` / `load-string` unit is that unit's. Marks are per process,
  under THE UNIT STAMP (`$us_now` / `$unitnext`), so a caller an earlier unit compiled keeps its direct call.
- Only the literal spellings of an unqualified name count. A var held in a local, `#'ns/f`, or a var `resolve` answers
  is not this scan's. This is with-redefs' own rule (`$dfs_redef_sym`).
- The analyzer's own `(def a v)` → `(do (alter-var-root (var a) (fn [_] v)) (var a))` rewrite (analyzer.vs:1819) is
  made after reading. It is no reader form and is not counted.
- `quote`, `syntax-quote` and `comment` are not descended (the scan's existing barriers). So `(eval '(alter-var-root …))`
  is another unit's.

## What changes for the corpus and the suite

- The corpus hands alter-var-root no unqualified var. Grep over `src/vs` for live `(alter-var-root` calls finds
  `host/roots.vs:128` `(var cap/*roots*)`, which is qualified, and the repl vocabulary's pass-throughs. So no corpus
  form compiles differently under the arm. What changes is the kernel module's own code, through the port's re-encode
  at the landing.
- Eight `test/vs` files hand alter-var-root an unqualified var, and the landing's suite must hold them green:
  `agg_stage_splice`, `d61_var_root_rest`, `t8_def_read`, `var_block_atom`, `pkt_d1_vars`, `def_elision_world`,
  `pkt_a5_dynamic`, `var_atom_swap`. Their expected answers are Clojure's. Each such name now goes through the var.
- In `test/xfail`, `u2_redef_f2`, `u4_static`, `u4_redef` and `l04_c10_held_versions` also hand alter-var-root an
  unqualified var.

## The tag-1 consequence (put to C)

Reasoned from source, not measured. A same-unit alter-var-root now makes every call of the name a call on the var's
value (`$sv_walk`), so no typed site forms for it.

- `u2_typed_door_test.vs` redefines `dstep` in its own unit. With the arm, it answers Clojure's on the generic path, and
  it no longer reaches THE TYPED CALL AT A DOOR's tag 1.
- A tag-1 answer needs the redefinition to come from another unit. Then the typed member's Var route (u.t<k>) reads the
  new root, while a generic direct call of an earlier unit does not (the first limit).
- Whether the door pin should take its redefinition from another unit (say `(eval '(alter-var-root …))`) is C's call,
  asked on in/u2.md.

## The fresh bit (A3), noted

analyzer.vs A3 (L21 LAST-USE FREES) says "Calls link directly (a with-redefs or alter-var-root of the var does not
reach a compiled caller — measured, EM7 2026-10-19), so the bit holds at run time". That has been false for with-redefs
since D4, and with this arm it is false for alter-var-root.

The drop it licenses (`rt-drop-own` → `retire_drop_nodes`, mode 2) is tally-gated: retire.vs:263-277, "a block a holder
counts is that holder's, never the diff's". So a value a var holds is not freed. That is reasoned from source, not
measured. A3's comment is not edited in this unit.

## Checks

- **The port gate** ran alone in the background with a log: `timeout 3000 scripts/dsl-port-gate program-runtime`
  (that spelling, per C), 8:02:42-8:04:42 AM ET.
  - Result: `DSL-PORT program-runtime EMITTED 1426930 B sha256=ace4ce2a4e3e7e28b7749800a063c382cb61c10bd80c48c0566f31631e751710
    exports=1360 declared=903 port=6964422B windows=95 defns=3251/3251 ops=0 generated=CURRENT secs=117`, then
    `DSL-PORT: 1/1 emitted`, exit 0.
  - The emitted `.work/dsl-port-gate/program-runtime/dsl.wat` holds each of the arm's two i64 literals once.
- **Paren balance** of `$dfs_redefs`, counted with comments and strings stripped: depth 0.
- **Tier 1** (`scripts/check-tier1`, the pre-commit hook): `TIER1: GREEN`, 21 PASS, on `c4ead930e`.
- **The `#'f` row's red on the shipped pair** (95a011ef, without the arm): `timeout 300 bin/vs run
  test/xfail/type-system/u2/u2_redef_test.vs`, alone, in the background with a log, 8:04:53-8:06:09 AM ET, exit 0.
  The code commit `c4ead930e` was pushed at 8:05:52, before the run finished, at the Stop hook's request. The output:
  ```
  FAIL: (= 2475.0 5050)
  FAIL: (= java.lang.Double java.lang.Long)
  FAIL: (= 2475.0 5050)
  FAIL: (= java.lang.Double java.lang.Long)
  9 passed, 4 failed
  ```
  The first two FAILs are the `(var f)` rows, as at 7:33. The second two are the new `#'f` rows: q-after is 5050, a
  Long, the same direct link. q-before passes. The pin is expected green once a pair carrying the arm lands. The basis:
  the with-redefs row passes on this pair by the same path. That is a prediction, not a measurement.
- **Not run:** a probe pair, a link, the parity driver. A kernel port edit reaches an artifact through the port's
  re-encode at the landing after L1. Until a pair carries it, the pins can only show the red.

## Lost time and errors

- None so far in this unit. The first read put the fix in $premark, as C's message spelled it. Reading boot.vs:198
  showed the live pass is $defindex's before any edit, so nothing was written twice.
