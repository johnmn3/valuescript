# TAXES — the 30 tax levers: status

Agent TAXES, branch `bench/levers-taxes` (cut from `bench/research` 33ba6f44a5e = main 9f7d6d5672 + the bench files).
John, 2026-12-02: "Have them impl each of the 53 levers." The lever list: `/home/user/w/levers-taxes.json` (the
analysts' entries with the skeptics' verdicts; the skeptic's note overrides the analyst's claim). Shared facts and the
measuring recipe: `/home/user/w/SHARED.md`. Receipts: `bench/perfc/runs-2026-12-02/impl-taxes/`.

A number here is a measurement with its receipt, or it says "unknown until measured". Times are US Eastern.

## Status table

| lever | stage | state | before → after (native ns/op) | tests | commit |
|---|---|---|---|---|---|
| core-pred-raw-test · typed-eq-raw-tag-tests (core half) · eq-fast-reject (core half) | A | written, harvested (`stale 0 · doubled 0`), pair 2798d9fc | map-get-int 2,143 → 1,573 · list-walk 4,224 → 3,432 · vec-seq-walk 3,283 → 2,798 · vec-conj 829.5 → 697.3 · list-next-only 2,539 → 1,871 · list-first-only 1,425 → 1,150 · atom-swap 4,015 → 3,860 · multimethod-call 12,190 → 11,710 · char-scan 899.7 → 899.1 | `taxes_pred_test` 112 / 0 on the shipped pair; the unit's 15 suite files on the shipped pair `files=16 pass=14 fail=2` (the two reds are the baseline's: `gap_coll_c6_sorted_transients_test`, `transients_test`); on the pair: receipt `a-tests-a-pair.txt` when its run lands | this commit |
| scope-elide-proofs (i) (ii) · typed-loop-no-scope (a) · typed-eq-raw-tag-tests (user half) | C (T2) | sources written, not yet loaded or harvested | — | `taxes_scope_test` (new) | — |
| native-cross-file-inline · aot-inline-kernel-shims · seed-objcache-from-pack | T7 | `VS_AOT_LTO=thin` switch written in the engine copy (default off); copies and seeded objects written, PARKED untimed | thin link cold 259 s on one core (lld.wasm), 0.99 s warm, 3.4 s after one file changed | — | patch `docs/perf-research/impl/t7/engine-t7.patch` |

**Stage A, measured (2026-12-02, one boot: `Intel(R) Xeon(R) Processor @ 2.30GHz`, boot 7:10:14 PM ET; route C, native, n 100,000,
3 runs of 3 s, medians; load 1.0–1.3; receipts `impl-taxes/a-before-a2.txt` 8:13–8:16 PM ET over the shipped builder ff7d2555,
`a-after-a.txt` 7:56–7:59 PM ET over the pair 2798d9fc; build receipt `a-build-a.txt`).** The rows above moved as planned
(map-get-int × 0.73, list-next-only × 0.74, list-walk × 0.81, list-first-only × 0.81, vec-conj × 0.84, vec-seq-walk × 0.85,
atom-swap and multimethod-call × 0.96). Unchanged, as the plan said: char-scan (its compares are in `prog--nth--2`, PATHS's),
vec-nth 575.1 → 583.1, kw-eq 16.67 → 16.77, atom-deref 653 → 660.6. The other 22 rows were one 2 s run a side, taken 17 minutes
apart, and read 0–13 % HIGHER after (long-add 0.326 → 0.344, which no core form touches; alloc-map2 6,123 → 6,901; kw-lookup
587 → 641): not separable from drift by these receipts — the bench seat's one timing of the merged pair decides them. Every
"before" in the Unit A plan below is the afternoon's (another CPU, 2.10 GHz) and is void as a comparison. Operator order,
2026-12-02 ~8:30 PM ET: no more timing of the shipped compiler and no more pair builds from this lane; code, session tests,
one commit a lever; the bench seat builds one pair a layer.

## Notes received from the bench seat (folded into the units they name)

**2026-12-02 3:24 PM ET — for Stage C, unit T2 (scope-elide-proofs), and two corrections.**

1. `(rem i K)` / `(quot i K)` in a typed loop makes the iteration open and close a scope. Measured by the bench seat on
   main, native (`bench/perfc/rem_gates.clj`; receipts to appear at `bench/perfc/runs-2026-12-02/rem-gates/` on
   `bench/research`): rem-const 9.03 ns, quot-const 7.92, and-const 0.43, long-add 0.37 (leg 10.30 / 10.35 / 1.06; JVM
   0.87 / 0.63 / 0.73). The rem itself is a multiply-shift; the loop body carries `leg:r.so` at its head and `leg:r.sc`
   at its back-edge, which and-const and long-add do not. Probable cause, to confirm: `rem` / `quot` fail
   `w5-sc-numeric-call?` (jit_wasm.vs:11600) so `w5-sc-pure?` (11621) answers false. `VS_RUNG=why` prints
   `SCOPE-OPEN … first-impure=…` (comment at jit_wasm.vs:11596): use it for every proof added; it names the node that
   blocks the elision. Expected once proven pure: rem-const ≈ 1 ns. Seven scoreboard rows index with `(rem i 1000)`.
2. aget-long and aset-long have THREE separate scope causes — aget (opened marking, `rt-scope-open-mark`), aset
   (`leg:r.so`; `aset-and`, mask instead of rem, still opens one), and the rem. The rows move only when every cause in
   the iteration is proven; proving one alone shows nothing on the row. Isolating gates, native today: aget-and 8.76 ns,
   aset-and 8.59, rem-const 9.03 (JVM 2.45 / 0.32 / 0.87).
3. vec-nth native on main reads 720–840 ns depending on the run and the program it is compiled in (720 in h_gates, 838
   and 777 on two scoreboard runs): the measuring route is validated against the SAME program both ways, not against
   one number. protocol-bi is bimodal on both engines (about 1,490 and 1,915 ns): judge it by more than one process.

**2026-12-02 3:46 PM ET — the order changes: T7 right after Stage A, before Stage C.** The bench seat measured link-time
optimization on main's prof_rows module (563 emitted C files, host clang 18.1.3, the product's flags; receipts on
`bench/research` a697558c576, `bench/perfc/runs-2026-12-02/lto/`): over the 15 runtime rows thin LTO ÷ -O2 = geomean
0.775 (0.67–0.94); full LTO buys nothing over thin; host -O2 ÷ the product's module 0.975 (so the gain is cross-file
optimization, not the compiler). Rows, product / -O2 / thin / full ns: kw-eq 22.1 / 21.7 / 14.6 / 16.7 · vec-nth 841 /
777 / 590 / 606 · map-get-int 2,929 / 2,931 / 2,037 / 2,152 · char-scan 1,291 / 1,225 / 877 / 852 · list-walk 6,749 /
5,470 / 4,391 / 4,799 · atom-swap 5,319 / 4,975 / 3,875 / 4,191 · multimethod-call 16,248 / 16,399 / 12,351 / 12,453.
Build cost there, 4 cores, host tools: -O2 26.5 s compile + 0.3 s link; thin 14.3 s + 52.6 s; full 16.7 s + 93.7 s.
The builds are on disk, read-only: `/home/user/m/lto/{o2,thin,full}/module.so` (C: `/home/user/m/xdg5/vs/aot/859f54b9…/c/`).

What it sets for this lane:
1. T7 (native-cross-file-inline, with aot-inline-kernel-shims and seed-objcache-from-pack beside it) runs right after
   Stage A: it touches no kernel, core or emitter form and needs no pair build.
2. To measure before choosing the product shape: (a) the thin link under clang.wasm + lld.wasm on wasmtime — does the
   pinned module carry LTO at all, and how long is the link there; (b) what the per-file object cache becomes (an LTO
   object is bitcode; the link redoes the cross-file work unless ThinLTO's cache dir is kept — about 450 of the 563 files
   are the same for every program); (c) how much of the 22 % a handful of always-inline kernel leaves takes with no LTO
   (ks_load32, tl_desc, the scope legs) — if most, the emitted-C `static inline` route is the cheaper product change. A
   program's first native build must not get slower by minutes: the build time before → after is stated beside the rows.
3. The modified engine is built into its OWN output (`VS_AOT` / `VS_INTERP` name the binaries); the pinned engine stays
   the default in this tree, so Stage C and B before → after numbers are not mixed with T7's gain. T7 is reported with
   both engines' numbers on the same pair.

## Units

(each unit: the levers, the forms, the rows and the expected delta with its basis — written BEFORE its build)

### Unit A — the hot predicates of core.vs, respelled (written 2026-12-02 3:35 PM ET, before the harvest)

**Levers:** core-pred-raw-test · typed-eq-raw-tag-tests (the core half) · eq-fast-reject (d) (the core half).

**The mechanism, read at its lines.** In a core record `=` is a call in EVERY position: the stage-4 pre-pass renames
it `values-equal` (program_runtime.vs `sv_eqname`, called from `sv_fix_test` for an `if` test too), so `(= 1 (js/kr.…))`
is `r.bi 1` · the row · `u.d2 values-equal` (records/vs.core/-atom%3f/fn.wasm) → `eqv_raw` → `eqv_m`, whose first test
is `a == b` and whose next six are the collection ladder. A HIT returns at once (two small ints are one cached box); a
MISS runs the ladder. `<` `>` `<=` `>=` in an `if` TEST keep their inline name (`sv_fix_test`), and the frame unboxes a
boxed operand in place (jit_wasm.vs `w5-emit-num-f64-host`: type-key test, payload load) and compares: no call, no box
(seen in the emitted C of `prog-h-rec-plain`, `(if (< 0 (rt-typed-kind x)) …)`). `(type-byte x)` is a raw i32 computed
inline (jit_wasm.vs `w5-emit-call-w6k`). So each predicate below is respelled with `<` in test position; no row, no
emitter change, no kernel port.

**Forms changed (core.vs; none is on PATHS's list):**

| form | was | is | exact? |
|---|---|---|---|
| `-atom?`, `-volatile?` | `(= 1 (js/kr.runtime_…_p x))` | `(if (< 0 (js/kr.runtime_…_p x)) true false)` | the rows answer 0 or 1 (`katomp` / `kvolp`) |
| `prog-h-lzchunked?` | four `(= k N)` over `(rt-seqkind c)` | `(if (< 2 k) true (if (< k 2) (if (< 0 k) true false) false))` | same set {1 3 4 5} for every integer k |
| `prog-h-struct?` | `(and (= (type-byte x) 26) (not (prog-h-tuple? x)))` | `(if (< tb 26) false (if (< 26 tb) false (not …)))` | same for every tb |
| `prog-h-ident-key?` | last arm `(< 0 (rt-arr-kind k))` in value position (a by-name `less-than`) | `(if (< 0 …) true false)` | same |
| `prog-h-tr-spent?` | `(= -1 (rt-arr-kind t))` | `(if (< k 0) (if (< -2 k) true false) false)` | same for every integer k |
| `prog-h-state-guarded-apply` | `(= n 0)` `(= n 1)` `(= n 2)` | `m = (if (< n 0) 3 n)`, then `(< m 1)` `(< m 2)` `(< m 3)` | same arm for every integer n |

**Rows and the expected delta.** Basis: the share of each row's samples under `prog:values-equal` called from these
forms (main 9f7d6d5672, native, `python3 /home/user/m/prof2/q.py <op> callers 'prog:values-(not-)?equal|prog:less-than'`
and a caller-restricted query of the same stacks). The replacement is an inline unbox and compare, so "removes most":
expected after ≈ before × (1 − share), a little less.

| row | before (baseline-main, native ns) | share under these forms | expected after |
|---|---|---|---|
| map-get-int | 2,801 | 26 % (`-volatile?` 6.7 · `prog-h-ident-key?` 6.6 · `line-view?` 6.3, through `prog-h-struct?` · `-atom?` 5.8) | ≈ 2,100–2,200 |
| list-walk | 5,767 | 18.5 % (`prog-h-lzchunked?` 9.8 · `prog-h-struct?` 6.2 · `-atom?` 2.5) | ≈ 4,700–4,800 |
| vec-conj | 1,172 | 17.2 % (`prog-h-tr-spent?`, inlined into `prog--conj!--2`) | ≈ 980 |
| vec-seq-walk | 4,027 | 12.5 % (`prog-h-struct?`) | ≈ 3,550 |
| multimethod-call | 16,686 | 5.2 % (`-atom?` · `prog-h-ident-key?` · `line-view?` · `-volatile?`) | ≈ 15,900 |
| atom-swap | 5,184 | 4.0 % (`prog-h-state-guarded-apply`) + 0.2 (`-atom?`) | ≈ 4,950 |
| char-scan | 1,168 | **0** from these forms | unchanged |

**Not in this unit, and why (so nothing is hidden):**

- **char-scan.** Its 30.3 % under `values-equal` is the two tag tests inside `prog--nth--2` (`(= (type-byte c) 18)`,
  `(= (type-byte c) 26)`), a form PATHS owns. The emitter half of T5 (Stage C) reaches it without a source edit.
- **atom-swap's other 11.7 %** (`values-equal` called directly from `prog-h-state-commit-loop-w!`) is not an integer
  compare: it is `prog-h-state-own?` inlined — `(= nm "conj")`, `(= nm "assoc")`, `(= nm "assoc-in")`, three string
  misses through the ladder for `+` — in the swap protocol PATHS owns. Reported in SHARED.md; the kernel front door
  (Stage B) is where a string miss gets cheap.
- **list-walk's `coll-node?` / `coll-lazy?`** (5.3 %): `(= (aget x "_isCons") true)` brand probes whose body the link
  keeps "on the template's body" (core.vs:4114 note); a miss of nil against `true`. Left to the front door (Stage B).
- **`vs-first` 6.2 %, `prog--next` 2.9 %, `prog-h-lzixc` 5.5 %** of the walks: PATHS's forms.
- **The other ~800 `(= x <int>)` sites of core.vs** (the cas answers are hits, which return at eqv_m's first test; the
  rest are cold on these rows): the emitter half of T5 covers every site at once; hand edits would be 800 chances of a
  wrong answer for no measured share.

**Tests the change names:** a pin for each respelled predicate through the public surface (`test/taxes_pred_test.vs`,
new) and the suite files that exercise atoms, volatiles, transients, records / deftypes as map keys, seqs over
vectors, lists and builders — named with their `VS-TEST:` lines in the receipt.

### Unit T7 — the native module's cross-file calls (written 2026-12-02 7:40 PM ET, before any T7 build)

Levers: `native-cross-file-inline`, `aot-inline-kernel-shims`, `seed-objcache-from-pack`. No kernel, core or emitter
form; no pair build. Read from the emitted C of prof_rows (`$XDG_CACHE_HOME/vs/aot/577b981c…/c/`, 1,015 files on a
builder-linked module, 20,767 functions): every function is a `VS_HIDDEN` external in a bucket file of about 16, so
`leg:runtime.ks-load32` is two real calls from every one of its callers (the `program/leg:` wrapper in
`module.n.program.8.c`, then `U_912` in `module.n.(unnamed).118.c`: a load, a test of global 461, and a cold keyed path).

**Where the engine can be changed without changing this tree's default** (read, `aot/engine-sources.h` and `bin/vs`
128–146): an edit of `vs-aot.c` or `vsmod.h` makes `out/vs` exit 78 and `bin/vs` then refuses ("the pinned engine is
also stale for this tree"); an edit of `ModC.java` moves the toolchain id, so every module (the front included) is
re-emitted and rebuilt by the tree's own engine. So the modified engine is a COPY of `spike/chicory-selfhost/{aot,emit-c}`
at `/home/user/w/engine-t7`, built there by its own `build.c`, run through `VS_AOT=` with its own cache dir; the change
is committed as a patch under `docs/perf-research/impl/t7/` and applied in place only when a new engine pack is cut
(a landing step this lane cannot do: the pack is fetched by digest).

Measurements, in this order, each with its receipt (`impl-taxes/t7-*.txt`):
- (a) the pinned `cc-wasm-boot` (clang.wasm + lld.wasm 22 on wasmtime): a two-file thin-LTO probe (does it link, is the
  leaf inlined), then the thin link of the bench seat's 563 thin objects, cold and again over a kept
  `--thinlto-cache-dir`. Expected: unknown until measured (the host's lld took 52.6 s on 4 cores; lld.wasm has one).
- (b) on the host's lld (the hit rate is the key law's, not the host's): the same link cold, warm, and after one program
  file changed — how many backends rerun. Only if (a) leaves LTO standing.
- (c) the `static inline` route with no LTO: ModC writes, into each bucket file, a `static inline` copy of every small
  function its bodies call (and of the small functions those call), ahead of the bodies, and the bodies call the copy;
  the one external definition stays (tables, large callers). A file's text still depends only on what it defines and
  the small bodies it reaches, so the per-file object-cache law holds. The size cap is the knob: measured at two caps.

Rows: the bench seat's 15 runtime rows (thin ÷ -O2 geomean 0.775 on the host is the ceiling for cross-file work).
Expected from (c): unknown until measured; the basis for trying is `aot-inline-kernel-shims`'s shares (time inside the
shims: char-scan 35.7 %, map-get-int 18.9, list-walk 16.4, str-concat 16.8, kw-eq 13.1). Build time is reported beside
the rows: the module's first native build from an empty object cache, pinned engine → modified engine, same pair.
`seed-objcache-from-pack` moves no scoreboard row (first-process latency only); it is measured as a hit rate — how many
of a second program's files are byte-identical to the first's — and built only if (c)'s text change leaves it meaningful.

**T7 measured so far (2026-12-02 7:28–7:39 PM ET; receipts `impl-taxes/t7-a-thin-link-wasm.txt`, `t7-b-thin-cache-wasm.txt`):**

| question | result (lld.wasm 22.1.6 on wasmtime, one core, shared lock, load 2–3) |
| --- | --- |
| (a) does the pinned toolchain carry LTO | yes: a two-file `-flto=thin` probe links and its leaf is inlined |
| (a) the thin link of the bench seat's 563 thin objects, cold | 259 s wall (254 s user: lld.wasm has no threads; the host's lld: 52.6 s on 4 cores) |
| (b) the same link again over the kept ThinLTO cache | 0.99 s |
| (b) after one program file changed | 3.4 s; 2 of 563 backends rerun |
| trap | with a cache dir the link aborts in the cache's size pruning (WASI has no disk_space) unless the policy turns the size limits off |

So thin LTO as the DEFAULT fails the condition (a first build minutes slower) unless the pack ships a warm ThinLTO
cache; as a switch it is cheap. Built in the engine copy (`/home/user/w/engine-t7`, vs-aot.c): `VS_AOT_LTO=thin`
(default off; in the recipe when on; ELF lld's cache dir beside the object cache, never pruned by the link), and the
seeded-objects tier (`<store>/.objects/<host>.<recipe8>/<key>.o`, read-only, local stores). ModC there carries the
small-callee copies at `COPY_CAP = 600, COPY_DEPTH = 3`: on prof_rows over the builder 559 of 1,012 bucket files get
copies, 23,741 copies, C text 52.8 → 64.9 MB (+23 %).

### Unit T2 — scope proofs for typed loops, and the keyword identity test (written 2026-12-02 8:25 PM ET, before its build)

**Levers:** `scope-elide-proofs` (i) and (ii) · `typed-loop-no-scope` (a) · the user-program half of `typed-eq-raw-tag-tests`
(`(= x :k)` of a keyword literal). Emitter only: no core form, no kernel port.

**What each row needs** (the bench seat's rule: an emitter change reaches a user program at once; core's own records change
only when core is re-minted by the candidate builder). Every row named here is a loop of the USER program, so it needs the
candidate builder and nothing else. No row is claimed from core being re-minted; core is not re-minted in this unit.

**The mechanism, read at its lines (jit_wasm.vs; vs.wasm.backend is the DSL twin, form for form — the parity gate compares the
two emitters' bytes):**

| piece | was | is |
|---|---|---|
| `(rem i K)` `(quot i K)` `(mod i K)` over two longs | not in `w5-sc-numeric-call?` (the set stopped at 37, 65, 66), so `w5-sc-pure?` refused the loop and each iteration opened and closed a scope | in the set (`w5-arr-num-op?`): one i64 instruction, its zero-divisor arm the row that throws |
| `(aget P i)`, P an array-edge parameter (`^longs` / `^doubles`, class word checked under the frame's guard), i a long | pure nowhere; in a boxed position it took the object-array inline read (E15a), which needs a marked scope | `w5-arr-edge-read?`: the rung's own load wherever it stands (boxed once where an offset is wanted), pure when its index is |
| `(aset P i v)` as a statement | impure | pure when its operands are; its slow arm (an int / short array's ordinary path) runs in a scope of its own (`w5-emit-arr-aset-stmt`) |
| `(identical? x :k)` as an `if` test, x a local | `r.so` · the call `prog:identical?` · the decode of its boxed answer (four `ks-load32`) · `r.sc` (read in the emitted C of `kw-eq`) | one compare of two offsets on the hit (exact: `$ident_raw` → `$eq_raw`'s first test, and a keyword is no number); on a miss the call as before, in a scope of its own; the test is pure (`w5-sc-kw-ident-pure?`) |

`w5-ci?` (THE READ FLOOR's region rule) is unchanged on purpose: it decides where an enclosing scope's mark goes, and widening it
would mark enclosing scopes that hold values until the function closes (the matmul n = 500 case its comment measures).

**Not in this unit, and why:** `scope-elide-proofs` (iii), a callee summary, needs the summary retired on redefinition (the
skeptic's note): it is weighed with `typed-call-edges`, which is "measure first". `typed-loop-no-scope` (b) (a close of a raw
result without the descriptor lookup) and `empty-scope-inline` are kernel-side entries (`tl-desc-once`, the kernel half of
`empty-scope-inline`): Stage B's `--kernel` pair. The emitter half of `empty-scope-inline` reads kernel globals from record
code, which a record cannot import today; it is built on the Stage B pair.

**Rows and the expected delta.** Before = the Unit A pair (2798d9fc), native, tonight's boot. Basis: the scope frames' share of
each row's samples (`q.py`, main, in `levers-taxes.json`: aget-long 60.7 %, aset-long 74.5 %, kw-eq 33.7 %), and for kw-eq the
call and the decode read in its emitted C.

| row | before (ns) | expected after |
|---|---|---|
| aget-long | 7.5 | ≈ 3 (× (1 − 0.61)); lower if the rem's scope was counted apart — unknown until measured |
| aset-long | 7.4 | ≈ 1.9 (× (1 − 0.745)) |
| kw-eq | 16.8 | unknown until measured; the scope share alone gives ≈ 11, the hit path has no call left |
| rem gates (`bench/perfc/rem_gates.clj`) | to be retaken tonight | rem-const ≈ and-const + one multiply-shift |

**Tests the change names:** `test/vs/taxes_scope_test.vs` (new: the division ops, the array edge's reads and stores with their
slow arms and their bounds errors, the keyword identity test with its misses), `p2_raw_array_test` (THE ARRAY EDGE's own pin,
allocation counts included), `aget_inline_test`, `int_loop_door_test`; `VS_RUNG=why` must print no `SCOPE-OPEN` for the three
loops; the two emitters' parity (`toolchain/dsl-backend-parity`) on the forms the change touches.

**T7 as committed (2026-12-02 8:40 PM ET; operator order: the switch as it stands, the rest parked).**
`docs/perf-research/impl/t7/engine-t7.patch` (applies to this tree: `git apply --check`) holds three things, none of them in
the tree's engine (an engine edit makes `out/vs` exit 78 until a new engine pack is cut):
1. `VS_AOT_LTO=thin` in `vs-aot.c` — DEFAULT OFF; when on it is part of the recipe (so of the object keys), objects are
   bitcode, the link is lld's thin link with its cache dir beside the object cache, size pruning off (WASI has no disk_space).
   Measured build cost (table above): the thin link of 563 objects 259 s cold on one core under lld.wasm, 0.99 s over a
   kept cache, 3.4 s after one file changed. The bench seat's host figures give the row gain (thin ÷ -O2 geomean 0.775).
   As a default it fails "a first native build must not get slower by minutes" unless the pack ships a warm cache.
2. PARKED, written, untimed: ModC's small-callee `static inline` copies (cap 600, depth 3).
3. PARKED, written, untested: the seeded-objects tier (`<store>/.objects/<host>.<recipe8>/<key>.o`).
