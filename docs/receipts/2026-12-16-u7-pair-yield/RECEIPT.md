# THE PAIR LINK'S YIELD · a bare leaf binds the stream's exact-arity core def (2026-12-16, ET)

Unit 7, fix (A) (C, 11:00 PM ET 12-15: "Take (A), and it's yours"). The fix is `8c483f9783e` on ts/unit-7, a branch off
`6d99523c3bd`; it rides the landing after #17.

## The defect, measured before

A pair-linked corpus record's bare leaf `swap!` at `u.d3`, in value position, bound by tail ($lk_nameeq) to
`vs.core/swap!` `[atm f & args]`. That def's single entry takes 3 params, the last the packed rest. Its record is kind 1
with no rest mark. So a direct call with 3 arguments put its third argument in the rest slot unpacked.
`prog-h-state-swapn` n=3 then spread it (`prog-h-hof-apply`).

`vs.analyzer/ty-put!`'s `(swap! ty-order conj name)` conj'd the name's characters. On #16's pair (beae6c99,
2026-12-15 10:51 PM ET), `test/vs/u1_ty_order_test.vs` read 1 passed, 2 failed:

- `(= ["t/a" "t/bc"] [\t \/ \a \t \/ \b \c \t \/ \a])`
- `(= ["t/a z" "t/bc y"] [])`: the VS_TYPES=1 dump wrote no type row.

The same defect is why #17's VS_TYPES=1 read (mailbox 3a1edc93d38) has E 0 with inference on.

A program link already yields this site: $lk_core_serves yields the by-tail half in $lk_nameeq when L+676 is 0. The
pair link (L+676 != 0) did not.

## The fix (`src/vs/kernel/wasm/boot.vs`, a kernel port)

`$lk_pyield L k n`: in a pair link, for a bare leaf (no `/`, length 1–999), find the def of n params whose name is
`vs.core/prog--<S'>--<n>` or `vs.core/prog--<S'>` (`$lk_pmangle_eq`). It answers -1 when that def is the linking def
itself (`$lk_self_def`). `$lk_pyield_ix L k n i` takes that def unless an override row keeps the leaf
(`$st_override_n`), as step (1) tests its own match.

Step (1) binds a def in three places, and each takes `$lk_pyield_ix`:

- $lk_dres's direct site;
- $lk_trampfill's dispatcher arm;
- $lk_dspread's spread adapter.

A leaf the dispatcher already serves under its canonical twin ($lk_disp_name) skips step (1) and does not yield.

Gates, at 8c483f9783e:

- `scripts/dsl-port-gate` boot: EMITTED 183,221 B, defns 513/513, rc 0 (11:28–11:30 PM ET).
- `scripts/check-tier1`: GREEN twice, alone (11:31–11:36 PM) and in the commit hook.

## The probe pair

`VS_AOT_JOBS=1 bin/vs build --jobs 4 --link …` on a worktree at 8c483f9783e, minter beae6c991ce1ad03 (#16's), alone,
12:47:40–1:41:08 AM ET, rc 0.

- Stale set: 12 records (analyzer.vs 7 and cost/infer.vs 1, unit 7's commits since #16's records; boot.vs 4).
- Kernel boot: 512/512, KERNEL-ENCODE-PARITY 512/512 equal.
- RECORDS-CHECK: 23,440 definitions, stale 0.
- DROPDEL-VERIFY OK.
- byform VALID 23,867,587 B, sha256 fbc3d26672df999c.

The first attempt (11:37 PM) died at 11:55 PM when I SIGSTOPped its process group to give the VS_TYPES=1 read the
box; the harness ended the job. 18 min lost, mine.

### What the link binds differently

The direct calls of 6d99523c3bd's committed pair (#16's, the same minter) were compared, by function name, against
the probe's: `wasm2wat` and the callee indices mapped through each pair's `.names`.

| | |
| --- | --- |
| function names in both (each twin compared) | 11,846 |
| call sites whose callee is an unnamed function at index +2 (boot.vs's two new functions shift what follows) | 3,278 in 1,031 names |
| `vs.core/atom` → `vs.core/prog--atom--1` | 196 call instructions in 173 names |
| `vs.core/swap!` → `vs.core/prog--swap!--3` | 12 call instructions in 4 names |
| a re-minted closure's new name (`clo-abbe34724dd71a27` → `clo-b5bda63dc3627e20`) | 1 |
| names whose calls differ in count | 15 |

The names whose calls differ in count are:

- `invoke/d0`–`d3` and `pl:init`, which gain their new entries;
- the serving table's `ROW/clo-*` rows, 2 more on the probe for the re-minted closures;
- the 8 re-minted records' functions (`cost-record-note!`, `ty-infer-root!`, `cir-walk`, `clo-1b84f2f2e5b9a992`).

So the yield rebinds 208 call instructions. Every one goes to the exact-arity body the variadic or wrapping def would
have called:

- **`vs.core/atom`** `[init]` is `(prog--atom--1 init)`.
- **`swap!`'s four callers** each exist twice in the pair, so the 12 instructions are 6 source sites: `ty-put!` 1,
  `ty-infer-def!` 3, `clo-644f8ac69a09bcd5` (ty-infer-root-now!'s) 1, `clo-674930b8ffc40ae0` (ty-infer-src's) 1. They are
  the six the records scan found.
- **The `formNNN` names** are top-level form functions named by the source map (`toolchain/attach-sourcemap.vs:802`),
  not records, so the count is in functions, which the pair measures.

The static scan said "at most 82 `atom` 1" in the dev image's defs. It counted only records named in the dev symtab and
missed those form functions. The pair's 196 is the measure. The comment above `$lk_pyield` in boot.vs is corrected to the measured counts in this
commit (a comment between definitions: no definition changes).

Nothing else moved:

- `reset!`, `vreset!`, `volatile!`, `compare-and-set!`, `vswap!`, `array`, `thread-pcalls` and `compare`: no call site
  changed its callee.

### atom at one argument: the same answer, metadata and validator included

C, 1:47 AM: "state from the source that vs.core/atom at 1 argument and prog--atom--1 answer the same, including metadata
and validator handling, since 196 sites move."

From `src/vs/core.vs` at 64d30dc569d:

- `vs.core/atom` (core.vs:1073) has one arity: `[init] (prog--atom--1 init)`. Its docstring: "The program rows' `atom`
  serves the options (`(atom x :validator f :meta m)` …); this one-arity defn is the row's one-arity." Its whole body is
  the call the yield now makes directly, on the same argument.
- `prog--atom--1` (core.vs:11876) is `(rt-atom-new x)`: the kernel's ATOM block with no aux map. Its comment: "the
  kernel's atom, no aux map".
- Watches, the validator and the meta live in the ATOM block's aux slot (+280; core.vs:1064–1066). Only the option
  arities set them: `prog--atom--2`, `--3`, `--5` and `--&`, through `prog-h-atom-opts`.
- So at one argument neither path takes a validator, a meta map or a watch. Both return the block `rt-atom-new` builds
  from the same value. The yield removes one forwarding call and changes no answer.

A Var redefinition of `vs.core/atom` reached none of these sites before the fix either: a by-tail bind in the pair's
direct link is a direct call. An override row still keeps its leaf ($lk_pyield_ix's `$st_override_n` test).

### reset! on a volatile and on a non-atom

C, 11:18 PM: "Pin that a reset! on a volatile and on a non-atom still answers the same after the yield, with a deftest if
a corpus path reaches one; otherwise state the static reason none does."

No `reset!` call site changed its callee on the probe pair (table above). The static scan's 838 `reset!` 2 sites are
served by the dispatcher under the canonical twin, and $lk_disp_name keeps step (1), and so the yield, away from them.
On both pairs `vs.core/reset!` has the same 4 callers (the call-by-name leg ×2, `invoke/d2` and its own adapter) and
`prog--reset!--2` the same callers.

Where it would differ: `vs.core/reset!` calls `prog--reset!--2` only for an atom; `prog--reset!--2` also writes a
volatile, and on a non-atom names `reset` where `reset!` names `reset!` in the message, with the same exception class.
Since no site moved, every `reset!` answers as before, so no corpus path reaches a changed answer and there is no
deftest to write.

### The exposure list, re-read on the probe pair

The 21 single-arity variadic defns of vs.core, each named with its entry's param count (`vs-js-obj` 1, `vs-hash-map` 1, `vs-vector` 1, `vs-hash-set` 1, `vs-list` 1, `vs-disj` 2, `vs-assoc` 4, `vs-dissoc` 2, `vs-update` 4, `vs-merge` 1, `vs-merge-with` 2, `vs-sorted-map` 2, `vs-sorted-set` 2, `swap!` 3, `vswap!` 3, `vs-conj` 2, `vs-str` 1, `vs-comp` 1, `vs-partial` 2, `thread-pcalls` 1, `array` 1), each by its callers on both
pairs:

- **`swap!`** (3): base 23 sites from 10 names, probe 11 from 6. The 6 corpus sites now call `prog--swap!--3` (13 sites
  from 5 names on the probe, its own adapter included). What still calls `vs.core/swap!` is the `invoke/d1`–`d3` legs,
  the two `DIRECT` shapes and its own adapter, the same as on the base.
- **`vswap!`** (3), **`array`** (1), **`thread-pcalls`** (1): no pair-linked direct site on either pair, only the
  `invoke` legs and the adapter.
  - Their exact-arity defs exist: `prog--vswap!--3`, `prog--array--1`, `prog--thread-pcalls--1`.
  - No corpus code calls `vswap!` (C, 11:18 PM: "Don't add corpus code for vswap!").
- **The other 17** (`vs-*`): their callers are identical on both pairs, and none is corpus code.

### Tests on the probe pair

`VALUESCRIPT_PATH=…/pyp/link/byform.wasm bin/vs test -v test/vs/u1_ty_order_test.vs` (1:41–1:44 AM ET): `PASS
 vs/u1_ty_order_test.vs (4 passed, 0 failed)`, `VS-TEST: files=1 pass=1 fail=0 walled=0`.

The file holds four deftests:

- the three of 10:51 PM, which read 1 passed, 2 failed on #16's pair;
- `ty-put-passes-the-third-argument-of-its-swap-whole`, the direct deftest for a value-position 3-argument `swap!` in
  pair-linked corpus code (C, 11:00 PM), whose `ty-put!` puts `[:k [1 2] "t/a"]` whole.

On #17's landed pair (55fcc91c9ae8edbf, at 64d30dc569d; 1:45–1:51 AM ET), which lacks the fix: `FAIL
 vs/u1_ty_order_test.vs (1 passed, 3 failed)`. That is the two old failures and the new deftest, which is red without
the fix.

## What it does not fix

The VS_TYPES=1 time is the solver's own, for u1-fast: on #17, 7.3× the time with types off. `w5-rung-test?` takes
359.6 s against 0.166 s; that is not `ty-in?` over the character-split ty-order, which can account for at most 25 ms
(mailbox 6a511197d13).
