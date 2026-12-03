# TAXES — the 30 tax levers: status

Agent TAXES, branch `bench/levers-taxes` (cut from `bench/research` 33ba6f44a5e = main 9f7d6d5672 + the bench files).
John, 2026-12-02: "Have them impl each of the 53 levers." The lever list: `/home/user/w/levers-taxes.json` (the
analysts' entries with the skeptics' verdicts; the skeptic's note overrides the analyst's claim). Shared facts and the
measuring recipe: `/home/user/w/SHARED.md`. Receipts: `bench/perfc/runs-2026-12-02/impl-taxes/`.

A number here is a measurement with its receipt, or it says "unknown until measured". Times are US Eastern.

## Status table

| lever | stage | state | before → after (native ns/op) | tests | commit |
|---|---|---|---|---|---|
| core-pred-raw-test | A | planned (below) | — | — | — |
| typed-eq-raw-tag-tests (core half) | A | planned (below) | — | — | — |
| eq-fast-reject (core half) | A | planned (below) | — | — | — |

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
