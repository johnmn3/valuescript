# An `alter-var-root` inside `eval` does not store into a Var the file defined (2026-12-12)

Measured for type-system unit 4 (`ts/unit-4`), whose `test/xfail/type-system/u4/u4_redef_test.vs` stores into Vars
through `eval`. The question came from the coordinator's 7:46 AM ET ruling to unit 7 (`ts/mailbox` out/u2.md): an
already-compiled direct call not seeing `alter-var-root` is a defect, and the limit is that a redefinition across
`eval` units belongs to the second unit (`docs/semantics.md` §Redefinition).

**Provenance.** Tree `ts/unit-4` at 8ac820024 (main 1a649fd6b merged). The shipped pair is
`src/vs/kernel/wasm/valuescript.wasm` sha256 `95a011effe3a3f6b…`. Each probe is a fresh one-file directory in scratch,
run as `VS_TEST_DIR=<dir> bin/vs test -v`. 2026-12-12, 7:56–8:02 AM ET.

**Method.** `vs test` prints counts, not which assertion failed. So each check is asserted 2^k times, and the passed
count, read in binary, names the checks that hold. The probe files are in this folder, with their weights in each
docstring.

## Results

`avr_repl_test.vs` (REPL mode) and `avr_plain_test.vs` (plain mode): `pure-b`, `caller-b`, `pure-e` and `caller-e` are
defined once each in the file.

| weight | check | plain: 144 | REPL: 145 |
|---|---|---|---|
| 1 | `(eval '(alter-var-root #'…/pure-b …))` returns non-nil | no (threw or nil; the probe cannot tell) | yes |
| 2 | then the file's `((deref #'pure-b))` reads 2 | no | no |
| 4 | then the file's `(pure-b)` reads 2 | no | no |
| 8 | then the file's `(caller-b)` reads 2 | no | no |
| 16 | after `(alter-var-root #'pure-e …)` in the file, `((deref #'pure-e))` reads 2 | yes | yes |
| 32 | then the file's `(pure-e)` reads 2 | no | no |
| 64 | then the file's `(caller-e)` reads 2 | no | no |
| 128 | that `alter-var-root` returns | yes | yes |

`avr_eval_test.vs` (REPL mode) reads back through `eval` after an eval'd store. It passed 1 of 63, so only weight 1
holds:

| weight | check | |
|---|---|---|
| 1 | the eval'd store returns | yes |
| 2 | a later `(eval '((deref #'…/pure-b)))` reads 2 | no |
| 4 | a later `(eval '(…/pure-b))` reads 2 | no |
| 8 | a later `(eval '(…/caller-b))` reads 2 | no |
| 16 | the file's `((deref #'pure-b))` reads 2 | no |
| 32 | `(identical? #'pure-b (eval '(var …/pure-b)))` | no |

`avr_one_eval_test.vs` (REPL mode) stores and reads in one `eval` form. It passed 12 of 15, so weights 8 and 4 hold:

| weight | check | |
|---|---|---|
| 1 | `(eval '(do (alter-var-root #'…/pure-b …) ((deref #'…/pure-b))))` reads 2 | no |
| 2 | `(eval '(do (alter-var-root #'…/pure-b …) (…/pure-b)))` reads 2 | no |
| 4 | `(eval '(do (intern '… 'fresh-v 7) (deref #'…/fresh-v)))` reads 7 | yes |
| 8 | a later `(eval '(deref (var …/fresh-v)))` reads 7 | yes |

## What it shows

- **In the file**, `alter-var-root` moves the Var's root, and a call compiled before it keeps the old body (16 and 128
  yes; 32 and 64 no). That is the direct link the coordinator ruled a defect; unit 7 fixes it at `$premark`.
- **In `eval`**, `alter-var-root` of a Var the file defined does not move that Var's root, not even for a deref in the
  same `eval` form (`avr_one_eval_test` weight 1). And `eval`'s `(var …/pure-b)` is not the file's Var
  (`avr_eval_test` weight 32).
- A Var that `eval` interns is shared: the same form and a later `eval` read it (weights 4 and 8). So `eval` units do
  share Vars. The store is what fails, and only on a Var the file defined.
- Clojure stores and reads the same Var in all three places. The documented limit covers a direct call's link, not
  the Var's root. This is a defect, and it is not unit 4's: it lies in how `eval` resolves or stores a Var the file
  defined. It is reported to the coordinator.

## What it means for unit 4

`u4_redef_test.vs` (REPL mode) stores through `eval` by design: it tests the runtime compiler's admission of a store
(U4 §3 steps 6 and 8).
- Its refusals do not depend on this: a refused store throws before anything is stored.
- Its "nothing was stored" checks read `(pure-a)` and `(caller-a)`, calls compiled before the store. They read the
  published body whether or not a store happened, so they guard nothing. They now read the Var's root.
- Its accepted store asserted `(= 2 (pure-b))`, a call compiled before an `eval` unit's store. By the documented limit
  that call keeps the old body even once both defects are fixed. It now reads the Var's root, which waits only on the
  defect above.

## The fix (2026-12-12, unit 4 by the coordinator's 8:07 AM ET assignment)

The producer is in the ledger, `docs/type-system/U4-capabilities.md` §3.1, along with the change list frozen before the
edit (b6fee6413). In eval, `(var x)` of a file def answered the session's mark. `src/vs/repl/eval.vs` `var-row-value`
reached the program's Var only when the session mirrors defs, and it spelled a current-namespace mark bare. The fifth
probe, `avr_mark_test.vs`, confirmed this before the edit: it passed 59 of 63, so eval's `(var avr-mark-test/pure-b)`
was a symbol printing `#'pure-b`.

The fix is 20414fa9d:
- `var-row-value` answers the runtime's own Var (the analyzer's `rt-var-of` / `rt-var-of-fn` row) for a name the
  compiled program holds and the session does not.
- `session.vs` `with-redefs-fn` sends a real Var's key to core's `with-redefs-fn`.
- The pin is `test/vs/eval_store_test.vs`.

**After**: the same pair, eval.vs `60b11d121250`, session.vs `162a856c8e3b`, 8:40:02–8:46:19 AM ET.

| file | before | after | read |
|---|---|---|---|
| `test/vs/eval_store_test.vs` (the pin) | 3 passed, 7 failed | **10 passed, 0 failed** | |
| `avr_repl_test.vs` | 145 | 147 | eval's store now moves the root (weight 2) |
| `avr_plain_test.vs` | 144 | 144 | unchanged: plain mode's eval does not return non-nil |
| `avr_eval_test.vs` | 1 | 55 = 32+16+4+2+1 | eval reads the root, eval calls the name, the file's deref reads it, eval's Var is the file's |
| `avr_one_eval_test.vs` | 12 | 15, all | the store and the deref in one eval form |
| `avr_mark_test.vs` | 59 | 28 = 16+8+4 | eval's `(var …)` is no longer a mark (weight 1 off) and prints `#'avr-mark-test/pure-b` (4); after the store an eval call answers 2, not 1 (32 off) |

What still reads 1 after an eval'd store is a direct call compiled in the file: `(pure-b)` and `(caller-b)`, weights 4
and 8 of `avr_repl`, and weight 8 of `avr_eval`. That is the direct link the coordinator ruled a defect at 7:46 AM ET;
unit 7 owns the fix. A same-unit store shows the same (weights 32 and 64). Neither is this unit's.
