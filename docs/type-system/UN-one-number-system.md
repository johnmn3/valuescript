# Unit N — one number system, at full speed

Written 2026-12-11, 11:00 AM–12:30 PM ET, from the dev branch head (later than `73cc31ba0f2`; main `0b3ad8fd4e0` plus
docs); revised 12:40–1:30 PM ET at `9353b831bf1` for the layer ruling (wasm, then Clojure, then ClojureScript), and 1:50–2:30 PM ET for the overflow mode as a compile option (§2.4a). Every file:line below was read at that tree. Where a claim was not checked by reading or running, it says NOT
VERIFIED. No time estimate is given (rule 19).

## 0. The unit in one paragraph

Today two number models share the compiler, chosen by the `ns` form: a namespace whose attr-map carries the marker
`{:vs/lang true}` gets JavaScript's numbers (VSv1's base: a division is a double, 32-bit bit operations, `=` across
categories, `count` and `subs` in bytes), and every other namespace gets Clojure's. The compiler itself, the toolchain,
the shims and the apps are written in the first; user programs run in the second. Unit N replaces both with one model,
in every namespace, decided op by op in John's order: **wasm's instruction where the operation is one, then Clojure's
(JVM 1.12), then ClojureScript's**. So `+ - * inc dec` on longs wrap (`i64.add/sub/mul`) and throw nothing; overflow
checking is asked for by name (`clojure.math/add-exact`, `Math/addExact`), or for a whole program by the compile option `--long-overflow throw` (§2.4a); `/` keeps Clojure's Ratio; `=` and
printing are Clojure's, `hash` is eve's (D7); strings count chars. A long is an `i64` and a double an `f64` wherever its type is known, and a
block is built only where a number is stored (B9). After nativization (vs-aot: wasm → C → native) a wrapping add, sub
or mul is one machine instruction with no branch (§2.2a). Then the unit moves all marked files onto that model, file by
file, in dependency order, and deletes the marker and the second model from the compiler.

The plan's row (PLAN.md §8 at `9353b831bf1`), verbatim:

> | N | **One number system, at full speed** (§3a): wasm's number semantics first, then Clojure's, then ClojureScript's, in every namespace; a number a machine word wherever its type is known, `+ - *` the bare instruction, then the marker and the second model removed. Measured first: per-operation rows under both models and the JVM, and the sites whose answer differs between the models, file by file | §3a's done bar | the number rows at or under the JVM; the compiler off the marked model (receipt §6: `quot` ×121, `=` ×1,300 slower there today); untyped `(+ acc x)` from 775–838 ns toward the typed 1.5 ns as units 1–2 type it |

The rulings that bind the design (John, 2026-12-11, verbatim): "Yeah, we need to add a phase to unfuck VS wrt the whole
dual number system. We need one number system that allows us to go at maximum speed. Now is the time to make a number
system that goes a maximum velocity." · "No, we're not going to have a language where `{:vs/lang true}` is in some
place somewhere. We'll never be doing that ever, despite that we're accidentally doing it now. VSv1 was built on JS. We
ported it to wasm. We want Clojure/JVM number semantics though." · and, later the same day, the ruling that orders the
layers: "To be clear, we'll want to default to the maximum speed that wasm allows, for our number system. We compile
wasm to native code, so perhaps we want the number system to be most amenable to whatever happens at that nativization
stage, but in general we'll default to wasm number semantics, then clojure number semantics, then cljs semantics."
Still in force: no tagged word and no NaN-boxing (P3-immediates §3); no persistent layout change (P3 §4); numbers are
typed machine words, read by views; a block only at the store boundary (B9). PLAN §9 point 4 is DECIDED by the order:
`+ - *` keep their operands' type (never a union); integer `/` is the one value-dependent result left. And (John, 2026-12-11): "Let's make this a compile time flag option, so we can test the perf, later down the road, of both options." PLAN §3a: `--long-overflow wrap` (the default, the bare instruction) | `--long-overflow throw` (the inline overflow test, ArithmeticException "long overflow" as the JVM); a compile option, never an environment switch; part of every compiled definition's key.

## 1. What exists today

### 1.1 The marker and what reads it

- `vs.analyzer-scope/nsc-lang?` (`src/vs/analyzer_scope.vs:1225`) is the one reader of the marker: it walks the `ns`
  attr-map form (`nsc-meta`, :1217) for the keyword `:vs/lang` with value `true`. Its callers, all in
  `src/vs/analyzer.vs`:

  | caller | line | what the marker changes |
  | --- | --- | --- |
  | `text-chars-ns?` | 20190 | `(not (nsc-lang? ns))`: the root of the number and the string routing below |
  | `num-ns?` | 20338 | `(and (text-chars-ns? ns) (not (cljs-lowering? ns)))` |
  | `num-core-name` / `num-full-name` | 20339 / 20347 | `+ - * / quot … bit-* = <` route to `vs.core/num-*` only when `num-ns?` |
  | `text-core-name` / `text-full-name` | 20209 / 20192 | `count`, `subs`, `clojure.string/index-of` … route to `vs.core/char-*` only in a text-chars ns |
  | `subs-call-name` | 123 | `(subs s b e)` to the kernel rows `rt-text-subs2/3` only in a text-chars ns |
  | `num-literal-node` | 357 | a float token compiles to `vs.core/rt-dbl-bits`, a long past i32 to `rt-lng-bits`, only in a text-chars ns |
  | `quote-num-kind` | 2913 | the same for a number inside a quoted collection |
  | `num-ret-conv` / `num-param-conv` | 2513 / 2548 | `^long` / `^double` convert only when `num-ns?` |
  | `kw-eq-call?` | 20377 | `(= x :k)` to `identical?` only when `num-ns?` |
  | `user-def-meta?` | 1976 | a def carries `{:ns :name :arglists :doc}` only outside a marked ns |
  | `vs-analyze-expansion` → `vs-declare-lang` | 2055 → 2042 | a marked ns's `declare` registers names and makes no var |
  | `fn-arities-error` | 2715 | a marked ns's multi-arity sets are not checked |
  | `gd-site?` | 4966 | THE DOOR's `get`/`nth` rewrite skips a marked ns |
  | `.indexOf` / `.lastIndexOf` 3-arg arm | 5228 | char indexes only outside a marked ns |
  | `.charAt`, `.substring`, 2-arg `.indexOf` arms | 20495, 20502, 20514 | char view only outside a marked ns |

  So the marker governs four things the plan's §3a does not list: def metadata, `declare`, the arity check and the
  Java string arms. Each needs a rule that does not read the marker (§7 Q2, Q3, Q4).

- Outside the analyzer, the marker is spelled by generators: `src/vs/main/compose.vs:546-568` (`lang-ns-src?` and the
  carried `(ns <ns> {:vs/lang true})`, part of the front), `scripts/vs-wasm-leg:652-663`, `toolchain/chain:387-395`,
  `scripts/check-member-arity:107`, `scripts/check-compiler-lints:1608`, `src/repl/gen-vocab.py:491`, and in test
  strings `test/vs/build_install_test.vs:113,117`, `test/vs/src_registry_test.vs:157,207,228`, `test/src-cli/run:154`.
  The committed front seed `src/vs/main/front.wasm` carries the text (compose.vs's literal).

- MEASURED 2026-12-11 11:16 AM ET, `git grep -l ':vs/lang true'`: **738 files** (708 `.vs`, 17 `.md`, 3 `.py`, 1 `.sh`,
  1 `.clj`, 1 `.prog`, 1 `.wasm`, 6 without extension). By home: src/vs 214, src/java 184, toolchain 81, src/edit 45,
  bazel 28, src/veil 27, src/clojure 24, test/veil 22, test/vs 21, test/xfail 18, src/js 18, docs 14, src/goog 10,
  test/fixtures 7, src/engine 6, test/kernels 5, test/eve-kernel 3, scripts 3, test/hosts 2, and one each in vendor,
  test/vs-e-new, test/src-cli, src/repl, src/javax, src/cljs_thread. (PLAN §9 point 8's 711 omits toolchain, src/goog,
  src/engine and docs; §8 of this file.)

### 1.2 The two number paths in the compiler

- **The marked path.** In a marked ns `+` keeps the core name `+` and is compiled as a language intrinsic. Its typing is
  `src/vs/jit/wasm_numtype.vs` (a corpus file; "In THIS runtime every number is an IEEE-754 f64 (a JS double)", lines
  13–27) and the emitter's REGION numbers rule: `i32` only when every operand is an int literal of |v| ≤ 32768, else
  `f64` (`jit_wasm.vs` `w5-fold-safe-int-lit?` / `w5-arith-rt`, 7815–7827). The bit operations read ToInt32 words
  (docs/semantics.md §"Bit operations", last paragraph).
- **The user path.** In a user ns `+` is a call of `vs.core/num-add` (analyzer.vs `num-arith-name`, 20272). The 2-arg
  rows are the kernel's (`program_runtime.vs` `n_arith` and `l_addsub` / `l_mul`, 3911–3935); `core.vs` folds the other
  arities (`num-op2` / `num-fold`, core.vs 5927–5943). Untyped, each op is a call over boxed operands that answers a
  fresh box: 775–838 ns an add (P3 §3, `p3-dbl-tag-shipped.txt`).
- **THE UNBOXED RUNG** (`jit_wasm.vs:3414-3432`) keeps a provably long (`0xF2`, i64) or double (`0xF3`, f64) value in a
  local, only in a USER NUMERIC FRAME: `w5-body-rung-frame?` (3960) needs a `vs.core/num-*` call (`w5-rung-scan` mode 1)
  and no language-intrinsic numeric call (mode 2, `w5-intrinsic-numeric-call?`, 3913). So no corpus frame is a rung
  frame today ("every corpus root — is byte-identical to before", 3424). Its op table is `w5-rung-opname` (3532) and its
  typing `w5-rung-call-mt` (3645).
- **Checked long arithmetic as emitted today.** `w5-emit-long-checked` (`jit_wasm.vs:5419`): `local.set s1; local.set
  s0; local.get s0; local.get s1; i64.add|sub|mul; local.set s2;` the flag of `w5-emit-ovf-flag` (4939: add
  `((a^r)&(b^r)) < 0`, sub `((a^b)&(a^r)) < 0`, mul E1's window test then the exact division test), then `if (result
  i64)` whose taken arm boxes both operands (`w5-emit-box-local`), calls the node's own row by `u.d2` / `u.d1`, drops and
  `unreachable`, else `local.get s2`. F3r's range proof (`w5-range-safe-env?`, 5407) drops the flag when the operands'
  intervals rule overflow out. The backend twins are `d-ovf-flag` / `d-long-checked` (`src/vs/wasm/backend.vs:828,843`)
  and `d-emit-rung` (1673). `quot rem mod` of two longs: `w5-emit-rung-divmod` (5558; quot by -1 is the wrapping
  negation, rem is `i64.rem_s`). Bit ops: `w5-emit-rung-bit` (5502) and THE BIT DOOR (`w5-rung-bit-mt`, 3600).
- **Ops a typed operand still calls a row for** (no arm in `w5-rung-opname`, 3532–3565): `/` (`num-div`) of two
  doubles or of longs; `double` of a long (`prog--double--1` → `num-double`, core.vs 5896); `==` (`prog--==--2` →
  `num-equiv`, core.vs 9231); `abs`; `+' -' *' inc' dec'`; `bit-set bit-clear bit-flip bit-test`; `unchecked-negate`
  and the `unchecked-*-int` family but `unchecked-multiply-int` (op 34); `int` / `short` / `byte` of a long; `quot rem
  mod` with a double operand; `compare` and `hash` of a long. `num-double` itself is also the emitter's double box
  constructor (jit_wasm.vs 4878, 6638, 6992).
- **The kernel's long modes.** `l_addsub` / `l_mul` (`program_runtime.vs:3911-3935`) take a mode: 0 Clojure's checked
  `+ - *` (raises `nr_ovf`, "integer overflow", 3701, 3919, 3930), 1 promoting (`+'`), 2 wrapping (`unchecked-*`), 3
  java.lang.Math's `*Exact` (raises `nr_lovf`, "long overflow", 3703). Mode 3 is what `vs.core/num-addx` / `num-subx` /
  `num-mulx` / `num-negx` export (`program_runtime.vs:4359-4362`). Under the layer ruling the rows `num-add`, `num-sub`,
  `num-mul`, `num-inc`, `num-dec` and unary `num-sub` take mode 2 (§2.4), so an untyped `+` answers what a typed one
  does.
- **The checked functions already exist, slowly.** `clojure.math/add-exact` … `negate-exact`, `floor-div`, `floor-mod`
  (`src/clojure/math.vs:47-54`) call `java.lang.Math` (`src/java/lang/Math.vs:61-76`), which calls
  `java.lang.StrictMath` (`src/java/lang/StrictMath.vs:1264-1269`: a `-longs!` operand check, then `vs.core/num-addx`
  …). Three frames and a check around one kernel row; no rung arm reads `num-addx` (`w5-rung-opname`, 3532–3565).

### 1.3 What the marked code relies on

Read in the tree: `toolchain/build-census.vs:27-30` cuts strings by byte because "a :vs/lang string counts bytes";
`jit_wasm.vs:4900-4906` (E1) does no 64-bit arithmetic at compile time because "the corpus's own numbers are not exact
past 2^53 and its bit ops are 32-bit"; `w5-guard-bit` (3462) builds powers of two by a loop; `analyzer_scope.vs`
`nsmod-at` (1246) truncates with `(bit-or (+ i 0.0) 0)`, which throws under Clojure (`(bit-or 1.0 0)` is an
IllegalArgumentException, §2.1); `src/vs/kernel/wasm/numtower.vs:21` and the other kernel ports are marked namespaces
whose bodies are quoted DSL data, and the DSL types its literals by `float?` / `integer?` (analyzer.vs 20218-20220).
`src/vs/main/read.vs:10-13` records (MEASURED 2026-11-23) that `.substring`, `.indexOf` and `.lastIndexOf` index
characters in a marked namespace too, which contradicts docs/semantics.md §"Strings: three index units".

Grep line counts over the 708 marked `.vs` files (11:16 AM ET; a superset, not the census): `(count ` 3,888 · `(subs `
1,655 · `(= ` 15,696 · `(/ ` 175 · `(quot ` 400 · `(bit-and ` 550 · `(bit-shift-left ` 141 ·
`unsigned-bit-shift-right` 179 · `(bit-or <x> 0)` 83 · `(hash ` 29 · `(byte ` 79 · `^long` 24 · `^double` 15 ·
`.indexOf`/`.substring`/`.charAt` 216.

## 2. Interfaces

### 2.1 THE SEMANTICS TABLE (the oracle; owner: this unit; pinned by `un_semantics_test.vs`)

The rule (PLAN §3a at `9353b831bf1`; John, 2026-12-11): **where the operation is one wasm instruction, its answer is
that instruction's; where wasm has no answer, JVM Clojure 1.12's; where neither has one, ClojureScript's.** A wasm trap
is not an answer (a trap ends the instance; nothing in wasm catches it), so where the instruction would trap the answer
is Clojure's. The table holds in every namespace and every call shape (direct, fn value, `apply`, `reduce`, a typed loop,
the boxed row). "JVM 1.12" was run this session (12:05 PM and 12:50 PM ET; `java -cp clojure-1.12.0.jar:spec.alpha:
core.specs.alpha clojure.main`, operands through `(defn id [x] x)` so nothing folds); the column is filled only where it
differs, and each difference is named D1–D7 below.

**Layer: wasm.**

| family | form | VS answers | instruction | JVM 1.12 where it differs |
| --- | --- | --- | --- | --- |
| wrapping `+ - *` | `(+ Long/MAX_VALUE 1)` · `(- Long/MIN_VALUE 1)` | -9223372036854775808 · 9223372036854775807 | `i64.add` · `i64.sub` | ArithmeticException "long overflow" (D1) |
| | `(* 4294967296 4294967296)` · `(* 3037000500 3037000500)` | 0 · -9223372036709301616 | `i64.mul` | "long overflow" (D1) |
| | `(inc Long/MAX_VALUE)` · `(dec Long/MIN_VALUE)` · `(- Long/MIN_VALUE)` | MIN · MAX · MIN | `i64.add` · `i64.sub` · `0 - a` | "long overflow" (D1) |
| `unchecked-*` | `(unchecked-add Long/MAX_VALUE 1)` · `(unchecked-multiply 3037000500 3037000500)` | MIN · -9223372036709301616 | the same | — |
| `quot` `rem` | `(quot 7 -2)` · `(rem -7 2)` · `(rem Long/MIN_VALUE -1)` | -3 · -1 · 0 | `i64.div_s` · `i64.rem_s` | — |
| bits | `(bit-shift-left 1 40)` `(bit-shift-left 1 64)` `(bit-shift-left 1 65)` `(unsigned-bit-shift-right -1 1)` `(bit-shift-right -1 70)` `(bit-and 4294967295 4294967295)` `(bit-not 0)` `(bit-test 1 64)` | 1099511627776 · 1 · 2 · 9223372036854775807 · -1 · 4294967295 · -1 · true | `i64.shl` (count mod 64, as Java) `i64.shr_u` `i64.shr_s` `i64.and` `i64.xor` | — |
| compares | `<` `>` `<=` `>=` of longs, of doubles, mixed | as the JVM | `i64.lt_s` … `f64.lt` … (a long converted) | — |
| doubles | `+ - * /` of doubles, a long operand converted | IEEE binary64 | `f64.add` … `f64.div` | — |
| | `(/ x 0)`, x the boxed double 0.0 · `(/ -1.0 0.0)` | ##NaN · ##-Inf | `f64.div` | ArithmeticException "Divide by zero" for the boxed operand; ##-Inf for the primitive one (D2) |
| | `(max 1.0 ##NaN)` · `(max -0.0 0.0)` · `(min -0.0 0.0)` | ##NaN · 0.0 · -0.0 | `f64.max` / `f64.min` | `(min -0.0 0.0)`: 0.0 for the boxed operand, -0.0 for the primitive one (corrected at N.2: the cell read 0.0, the boxed JVM's answer, where `f64.min`'s is -0.0, as `un_semantics_test.vs` pins) |
| conversions | `(double 9007199254740993)` | 9.007199254740992E15 | `f64.convert_i64_s` | — |
| | `(long 1.9)` · `(long -1.9)` · `(long ##NaN)` | 1 · -1 · 0 | `i64.trunc_sat_f64_s` | — |
| | `(long 1e19)` | 9223372036854775807 | `i64.trunc_sat_f64_s` | IllegalArgumentException "Value out of range for long: 1.0E19" (D3) |
| | `(int 2147483648)` · `(int -2147483649)` | -2147483648 · 2147483647 | `i32.wrap_i64` | ArithmeticException "integer overflow" (D4) |
| | `(int 2.5)` · `(int 1e10)` | 2 · 2147483647 | `i32.trunc_sat_f64_s` | `(int 1e10)`: "integer overflow" (D4) |
| | `(short 40000)` · `(byte 200)` | -25536 · -56 | `i64.extend16_s` · `i64.extend8_s` | IllegalArgumentException "Value out of range for short: 40000" / "… for byte: 200" (D5) |
| | `(unchecked-int 2147483648)` · `(unchecked-multiply-int 65536 65536)` · `(unchecked-add-int 2147483647 1)` | -2147483648 · 0 · -2147483648 | `i32.wrap_i64`, the i32 op | — |
| | `(abs Long/MIN_VALUE)` | MIN | `select` over `0 - a` | — |

**Layer: Clojure** (wasm has no instruction, or the instruction traps).

| family | form | VS answers = JVM 1.12 | why not wasm |
| --- | --- | --- | --- |
| `quot` at the edge | `(quot Long/MIN_VALUE -1)` | -9223372036854775808 | `i64.div_s` traps (integer overflow). DECIDED: a `b == -1` arm before the instruction answers `0 - a` wrapped, which is the JVM's answer and the wrapping `(- a)`'s (coordinator, 2026-12-11, from unit 2's review; `w5-emit-rung-divmod` already does it, jit_wasm.vs:5551-5553) |
| division by zero | `(quot 1 0)` · `(rem 1 0)` · `(/ 1 0)` | ArithmeticException "Divide by zero" | `i64.div_s` / `rem_s` trap; the emitter tests `b == 0` first and raises the exception (a trap cannot be caught) |
| `mod` | `(mod -7 2)` · `(mod Long/MIN_VALUE -1)` | 1 · 0 | no instruction: rem then a sign fix |
| `/` of integers | `(/ 1 3)` · `(/ 4 2)` (a Long) · `(/ Long/MIN_VALUE -1)` · `(+ 1/2 1/2)` | 1/3 · 2 · 9223372036854775808N · 1N | no rational division |
| promoting | `(+' Long/MAX_VALUE 1)` · `(*' 4294967296 4294967296)` | 9223372036854775808N · 18446744073709551616N | no BigInt |
| double `quot` `rem` | `(quot 7.5 2)` · `(quot 1e300 3.0)` · `(rem 7.5 2)` · `(rem -7.5 2)` | 3.0 · 3.3333333333333335E299 · 1.5 · -1.5 | two instructions (`f64.div`, `f64.trunc`); the answer is Clojure's definition, which the sequence reproduces |
| mixed max/min | `(max 1 2.0)` · `(max 7 2.0)` | 2.0 · 7 (the winner in its own type) | operands of two categories |
| bits of a double | `(bit-or 1.0 0)` | IllegalArgumentException "bit operation not supported for: class java.lang.Double" | no i64 op over an f64 |
| `=` `==` | `(= 1 1.0)` `(== 1 1.0)` `(= 1 1N)` `(= 1/2 0.5)` `(== 1/2 0.5)` `(= ##NaN ##NaN)` `(= 0.0 -0.0)` | false · true · true · false · true · false · true | categories |
| compare | `(compare 1 1.0)` · `(compare 1 2.5)` | 0 · -1 | |
| hash | `(hash 1)` `(hash 1.0)` `(hash 1N)` `(hash Long/MAX_VALUE)` `(hash -1)` | -1774424801 · 346363421 · -1774424801 · 1205562860 · -1325173453 (eve's scheme, D7); NOT the JVM's: its Murmur3 answers 1392991556 · 1072693248 · 1392991556 · -2106506049 · 1651860712 | no instruction; the language's `hash` is eve's wide hash folded to int32 (Merkle Phase 2 §1b). Restated by the coordinator 2026-12-12 4:28 AM ET (L2) and 2026-12-14 2:38 PM ET (L1): the row read Murmur3, an answer no pair gave |
| classes | `(integer? 1.0)` · `(float? 1.0)` | false · true | |
| printing | `(str 1.0)` `(str 5000000.0)` `(str 1e21)` `(str 1.0E-5)` `(str 0.1)` `(pr-str 1/3)` `(str 9223372036854775807)` | "1.0" · "5000000.0" · "1.0E21" · "1.0E-5" · "0.1" · "1/3" · "9223372036854775807" | |
| strings (chars) | `(count "héllo")` `(subs "héllo" 1 3)` `(count "𝄞")` `(nth "héllo" 1)` | 5 · "él" · 2 · \é | |
| checked, by name (§2.3) | `(clojure.math/add-exact Long/MAX_VALUE 1)` · `(clojure.math/multiply-exact 4294967296 4294967296)` · `(clojure.math/negate-exact Long/MIN_VALUE)` · `(Math/addExact Long/MAX_VALUE 1)` | ArithmeticException "long overflow" | asked for by name |
| | `(Math/toIntExact 2147483648)` · `(clojure.math/floor-div -7 2)` · `(clojure.math/floor-mod -7 2)` | "integer overflow" · -4 · 1 | |

**Layer: ClojureScript.** No row above reaches it. It answers the number names `cljs.core` has and `clojure.core` does
not (`imul`, `int-rotate-left`, `bit-shift-right-zero-fill`, `js-mod`, `bit-count`), with ClojureScript's answers;
NOT VERIFIED which of them VS serves today, and no oracle was run for them here (step N.0 runs ClojureScript's).

**The deliberate differences from the JVM**, each named in the landing (§3 N.6):
- **D1** `+ - * inc dec` and unary `-` on longs wrap; the JVM throws "long overflow". A program that wants the throw
  calls the checked function by name (§2.3), or is compiled with `--long-overflow throw` (§2.4a), under which D1 is no
  difference: the JVM's throw, the JVM's message.
- **D2** a double divided by zero is IEEE's answer in every form; the JVM throws when the operands are boxed.
- **D3** `long` of an out-of-range double saturates; the JVM throws.
- **D4** `int` of an out-of-range long wraps, of an out-of-range double saturates; the JVM throws "integer overflow".
  `Math/toIntExact` throws. The same cast is the operand cast of `unchecked-add-int` … `unchecked-remainder-int`
  (`(unchecked-multiply-int 0x1ffffffff 2)` is -2: the operand's low 32 bits; the JVM throws) and the stored value of
  `aset-int`, which clojure.core defines as `(int val)` (N.2 item 4, §9). A library function's own int PARAMETER
  (`subvec`, `drop` of a vector, `nth`) keeps Clojure's refusal: no cast was written there.
- **D5** `short` and `byte` wrap; the JVM throws "Value out of range". A Double operand truncates saturating first
  (`i32.trunc_sat_f64_s`), then wraps: `(short 15000000.5)` is -7744. `aset-short` and `aset-byte` store the same
  cast.
- **D6** the old checked `+` throw, as VS's kernel raised it, said "integer overflow" (`nr_ovf`); it is gone with D1.
  The named checked functions say "long overflow", as the JVM's `*Exact` do (`nr_lovf`).
- **D7** `hash` is eve's wide hash, not the JVM's Murmur3: xxh3-128 of the value's canonical eve.codec bytes, folded to
  32 bits (`program_runtime.vs` `$hash_raw`, "Merkle Phase 2: eve's hash scheme, plan §1b — Murmur3 retired from
  program values"). It stands by the standing ruling `core.vs` cites ("Yes, eve hashes", stream 8, 2026-11-23), applied
  to this table by the coordinator on L2 (2026-12-12, 4:28 AM ET) and again on L1 (2026-12-14, 2:38 PM ET; L1 asked a
  question the ruling and L2 already answered, §9 "L1's pair #4"). `(hash 1)` is -1774424801 where the JVM's is
  1392991556. The hasheq contract holds: numbers that are `=` hash equal (`(hash 1)` = `(hash 1N)`), and a Long and a
  Double of one value, which are not `=`, hash apart. Content addressing and every HAMT's layout ride on eve's hash. A
  `--vs-java` namespace gets Java's hash for a Java object (vs.interop/java-hash). Before 2026-12-12 the row here read
  Murmur3, an answer no pair gave (§9: N.5's finding, and "L1's pair #4", the correction).

Code that wants bytes calls a byte function by name (§2.3). Nothing else in the language reads bytes from `count`,
`subs`, `nth`, `clojure.string/index-of` or the JDK String methods.

### 2.2 The fast path, op by op (owner: this unit; `jit_wasm.vs`, twins in `backend.vs`)

**AS BUILT (N.2, §9):** the slow arms call the node's own callee over boxed operands, not `$div0` / `$lovf` / `$iovf`;
the exact functions and `==` / `double` are read by their resolved names (ops 70–78), not routed by the analyzer. The
cells below that the first probe pair does not carry are listed in §9 N.2 "Not in this list".

Operands typed long (`i64` locals `a`, `b`) or double (`f64` locals `x`, `y`). "Today" names the function that writes it;
"change" is this unit's edit. `$div0`, `$lovf`, `$iovf` are the kernel exports of §2.4; each raises its exception and
does not return, so a call of one is followed by `unreachable`.

| op | wasm the emitter writes | today | change |
| --- | --- | --- | --- |
| `(+ a b)` `(- a b)` `(* a b)` | `a b i64.add` / `i64.sub` / `i64.mul` — nothing else | `w5-emit-long-checked` 5419 (op, then `w5-emit-ovf-flag`, then an arm that boxes both operands and calls the row); F3r (`w5-range-safe-env?`, 5407) drops the flag when intervals allow | ops 1–3 emit as ops 6–8 (the `unchecked-*` arms) do. Under `--long-overflow wrap` the overflow arm, E1's window test and F3r's consult leave `+ - *` and serve the checked functions; under `throw` they stay (§2.4a, the two sequences) |
| `(inc a)` `(dec a)` `(- a)` | `a i64.const 1 i64.add` · `i64.sub` · `i64.const 0 a i64.sub` | `w5-emit-long-checked` sargc 1; `w5-emit-rung-neg` | bare, as ops 9–10 |
| T1's carry | the same bare op | T1's door adds through `w5-emit-long-checked` (twin `d-long-checked`, backend.vs:843) | drops the overflow arm with it |
| checked by name: `num-addx` `num-subx` `num-mulx` `num-negx` (§2.3) | `a b i64.add local.tee r  a r i64.xor  b r i64.xor  i64.and  i64.const 0 i64.lt_s  if call $lovf unreachable end  local.get r`; sub's flag `((a^b)&(a^r)) < 0`; mul behind E1's window test, then the exact test; F3r drops the flag where it can | no rung arm: three shim frames and a row (§1.2) | new rung ops reading `w5-emit-ovf-flag` / `w5-emit-mul-fits`, the slow arm a call of `$lovf` with no operands |
| `unchecked-*-int` | `i32.wrap_i64`, the i32 op, `i64.extend_i32_s` | op 34 (`umul-int`) only | new arms |
| `(+' a b)` `(*' a b)` `(inc' a)` | the checked sequence; the taken arm boxes the operands and calls the `num-addp` / `num-mulp` / `num-incp` row (its BigInt), out of line | the row always | new arms; the result is `[:or :long :bigint]` (unit 1), boxed in a non-rung context |
| doubles | `f64.add/sub/mul/div`; a long operand `f64.convert_i64_s` first | `w5-emit-fold-step` (fold); `/` none | `/` of doubles: new arm |
| `(/ a b)` longs | `b == 0 → call $div0`; `b == -1` or `a rem b != 0` → the `num-div` row (BigInt, Ratio); else `i64.div_s` | the row always | new arm. The result is `[:or :long :ratio]` (PLAN §9 point 4): boxed in a non-rung context until unit 1's unions |
| `(quot a b)` | `b == 0 → call $div0`; `b == -1 → i64.const 0 a i64.sub`; else `i64.div_s` | `w5-emit-rung-divmod` 5558 (zero divisor boxes both and calls the row) | the zero arm calls `$div0` |
| `(rem a b)` `(mod a b)` | `b == 0 → call $div0`; `i64.rem_s` (MIN rem -1 is 0 in wasm); mod adds `b` when the rem is non-zero and the signs differ | same | same |
| `quot` `rem` doubles | quot `x y f64.div f64.trunc`; rem `x  x y f64.div f64.trunc y f64.mul  f64.sub` | the row | new arms (equal to Clojure's definition, §2.1) |
| `=` | `i64.eq`; `f64.eq`; a long and a double: the constant `0` | ops 15/16 | the mixed arm |
| `==` | `i64.eq`; `f64.eq`; mixed: convert the long, `f64.eq` | the `num-equiv` row | new op; the analyzer routes `==` to a rung-visible `vs.core/num-equiv` |
| bit ops | `i64.and/or/xor`; and-not `b i64.const -1 i64.xor a i64.and`; not `i64.const -1 i64.xor`; `i64.shl` `i64.shr_s` `i64.shr_u` | ops 22–29, THE BIT DOOR | none |
| `bit-set/clear/flip/test` | set `a i64.const 1 n i64.shl i64.or`; clear `… i64.const -1 i64.xor i64.and`; flip `… i64.xor`; test `a n i64.shr_u i64.const 1 i64.and i64.const 0 i64.ne` | the row | new arms |
| `(double a)` | `f64.convert_i64_s` | the row | new arm |
| `(long x)` · `(unchecked-long x)` | `i64.trunc_sat_f64_s` | op 32 of a long; F3f for a boxed operand | the double arm |
| `(int a)` · `(unchecked-int a)` | `i32.wrap_i64 i64.extend_i32_s`; of a double `i32.trunc_sat_f64_s i64.extend_i32_s` | op 33 for `unchecked-int`; `int` the row | `int` joins op 33 |
| `(short a)` `(byte a)` | `i64.extend16_s` · `i64.extend8_s` | the row | new arms |
| `(abs a)` | `a  i64.const 0 a i64.sub  a i64.const 0 i64.ge_s  select` | the row | new arm |
| `max` `min` | longs `select`; doubles `f64.max` / `f64.min` (NaN and ±0 as `Math.max`, §2.1) | ops 65/66 longs only | the double arm |
| `(hash a)` | none: `hash` is eve's wide hash (D7), no instruction sequence to inline | the row | §7 Q6 (moot by D7) |

**Untyped operands.** Where `w5-rung-mt` answers `-1` for an operand of an arithmetic op, the op today calls the row
(B3). The change is the guarded unbox, the same edge T1's door and THE PARAMETER EDGE already write: test the handle
(`$i32p`: a raw scalar 1..65535 or an INT32 box; then the LONG block's type key; then FLOAT64's), read the value into a
typed local, run the typed sequence, and box only if the consumer is not typed. Anything else (BigInt, Ratio,
BigDecimal, nil, a non-number) takes the row, out of line. This is not a tag: it reads the block the value already is
(P3 §3 ruled out the tagged word; this keeps the `i32` handle). P3 §3 priced a tagged hand path at 15–16 ns against
775–838 ns; this edge test is NOT VERIFIED for speed until N.0's `add-boxed` row measures it.

**The store boundary.** A typed value is boxed only by `w5-emit-box-local` (or `d-box-local`) at a store into a
persistent collection, an atom, a record field of `any` type, a closure capture, an `Any` argument or return. Unit 2
removes the call and return boxes (typed entries, U2 §2.2 (c)); unit N removes none of those.

### 2.2a What each op costs after nativization (read from the C emitter)

vs-aot turns a module into C and then native code (`src/engine/aot/vs-aot.c:30-46`: the emitter is
`src/engine/emit-c/spike/modc/ModC.java`, run under a JVM or as its native translation). ModC writes each wasm
instruction as a C expression (ModC.java:1637-1735) and its helpers into the module's prelude (1815-1866):

| wasm | C that ModC writes | machine code (NOT VERIFIED by disassembly here) |
| --- | --- | --- |
| `i64.add` `i64.sub` `i64.mul` | `(int64_t) ((uint64_t) $a + (uint64_t) $b)` (1664-1666; unsigned, so the wrap is defined C) | one `add` / `sub` / `imul` (x86-64), `add` / `sub` / `mul` (arm64); no branch |
| `i64.and/or/xor` | `($a & $b)` … (1671-1673) | one instruction |
| `i64.shl` `shr_s` `shr_u` | `$a << ((uint64_t) $b & 63)` … (1674-1676) | one shift; the `& 63` is what the x86-64 and arm64 shifts do anyway, so a C compiler can drop it |
| compares | `($a < $b)` … | `cmp` + `setcc`, or fused into the branch that reads it |
| `i64.div_s` | `i64_div_s(I, a, b)`: `if (!b) vs_trap(…"integer divide by zero"); if (a == INT64_MIN && b == -1) vs_trap(…"integer overflow"); return a / b;` (1825) | two compare-and-branches and `idiv` / `sdiv`; the emitter's own `b == 0` and `b == -1` arms make both tests false on the path that reaches it, which a C compiler can fold after inlining (NOT VERIFIED) |
| `i64.rem_s` | `if (!b) vs_trap(…); return b == -1 ? 0 : a % b;` (1829) | as div |
| `i64.trunc_sat_f64_s` | `TSAT`: `if (x != x) return 0; if (x <= LO) return INT64_MIN; if (x >= HI) return INT64_MAX; return (int64_t) x;` (1864) | a NaN test, two compares, `cvttsd2si` / `fcvtzs` (arm64's `fcvtzs` saturates natively) |
| `f64.add` … `f64.div` | `($a + $b)` … | one instruction |
| `f64.max` `f64.min` | `f64_max(a, b)`: a NaN test, an equal test with `signbit`, then a compare (1840-1844) | a few instructions, no call |

`vs_trap` (`src/engine/aot/vsmod.h:114`) is `noreturn`: a trap ends the instance. So a division's zero divisor is tested
by the emitter before the instruction and raised as an ArithmeticException; the trap is never what a program sees.
A checked add would cost the wrapped add plus two xors, an and, a compare and a never-taken branch to an out-of-line
call; under D1 only the named checked functions pay it.

### 2.3 New core vocabulary and the checked functions (owner: this unit; `src/vs/core.vs`, `analyzer.vs`)

**AS BUILT (N.2, §9):** no analyzer route for the exact functions and no `vs.core/num-intx`; the rung types the
resolved names over proven longs and every other operand takes the shims as today. **Written 2026-12-17 (C, John's
order to implement every unit, NOT BUILT, NOT TESTED):** analyzer.vs `num-exact-name` routes every spelling of the table
in `num-full-name`, and core.vs `num-intx` is a defn beside `prog-h-int-cast` (not a kernel row: no port change).

**The byte functions** the compiler and the toolchain call by name, once their namespaces read chars:

```
;;@arity vs.core/byte-count 1 vs.core/byte-subs 2,3 vs.core/byte-index-of 2,3 vs.core/byte-last-index-of 2,3
(defn byte-count [s] …)            ;; the UTF-8 byte length: what a marked ns's (count s) answers today
(defn byte-subs …)                 ;; the byte slice: what a marked ns's (subs s b e) answers today, its bounds included
(defn byte-index-of …)             ;; a byte index, or nil: a marked ns's clojure.string/index-of today
(defn byte-last-index-of …)
```

Each body is the row a marked namespace reaches today for the same name (NOT VERIFIED which kernel row each is: step
N.1 reads the call each compiles to in a marked ns with `bin/vs compile --debug` before writing the body). The names
are free (grep, 11:20 AM ET). `vs.core/byte` (the one-byte string, analyzer.vs 20343-20346) already exists and is what
a marked ns's bare `(byte n)` becomes. The host methods `.-length`, `.slice` and `.charCodeAt` keep their byte view in
every namespace (docs/semantics.md §Strings).

**The checked functions, by name.** The spelling is Clojure's own, so a program and a scoreboard row run unchanged on
the JVM, and no new name is added to the language:

| spelling (both exist on JVM Clojure 1.12) | routes to (existing kernel row, mode 3 "long overflow") |
| --- | --- |
| `clojure.math/add-exact` · `Math/addExact` | `vs.core/num-addx` (`program_runtime.vs:4359`) |
| `clojure.math/subtract-exact` · `Math/subtractExact` | `vs.core/num-subx` (4360) |
| `clojure.math/multiply-exact` · `Math/multiplyExact` | `vs.core/num-mulx` (4361) |
| `clojure.math/increment-exact` · `Math/incrementExact` | `(num-addx a 1)` |
| `clojure.math/decrement-exact` · `Math/decrementExact` | `(num-subx a 1)` |
| `clojure.math/negate-exact` · `Math/negateExact` | `vs.core/num-negx` (4362) |
| `Math/toIntExact` | a new `vs.core/num-intx` row, "integer overflow" (today `StrictMath.vs` `toIntExact`, computed over doubles) |
| `clojure.math/floor-div` `floor-mod` · `Math/floorDiv` `floorMod` | the shims as today (no rung arm needed for the done bar) |

The analyzer routes each spelling, when no local, refer or def of the namespace shadows it, straight to the `vs.core`
row (the `num-arith-name` pattern, analyzer.vs 20272), so the shim chain of §1.2 is not on the path; the rung reads the
rows as new ops (§2.2). `+'` `-'` `*'` `inc'` `dec'` keep promoting. `unchecked-*` stay as Clojure names whose answer
is now the same as the plain operator's.

### 2.4 The kernel changes (owner: this unit; `src/vs/kernel/wasm/program_runtime.vs`, a kernel port)

**AS BUILT (N.2, §9):** the rows and mode 0 as below; no `rt-div0` / `rt-lovf` / `rt-iovf` export (no slow arm calls
one); `n_maxmin` answers `f64.max` / `f64.min` on a tie of two Doubles.

- **The rows answer the table**, so an untyped operand answers what a typed one does: `num-add/2`, `num-sub/2`,
  `num-mul/2`, `num-inc/1`, `num-dec/1` (`fa3add` … `fa3dec`, 4299-4310) call `n_arith` with mode 2 (wrap), not 0;
  `num-sub/1` (`fa3neg`, 4315) `n_neg` mode 2. `num-int/1` (`fa3int`, 4334) wraps a long and saturates a double;
  `num-short/1` and `num-byte/1` (4335-4336) wrap; `num-long/1` (4333) saturates a double. Ratio, BigInt and
  BigDecimal operands keep their exact arithmetic (Clojure's layer).
- **Exports** `rt-div0`, `rt-lovf`, `rt-iovf`: no parameters, no result, each raises its ArithmeticException
  ("Divide by zero", "long overflow", "integer overflow": `nr_div0` 3705, `nr_lovf` 3703, `nr_ovf` 3701 made public).
  `$div0` is called by every inline integer division's zero arm; `$lovf` and `$iovf` only by the named checked
  functions' inline arms.
- **Mode 0** (`nr_ovf` "integer overflow" on `+ - *`) then has no caller; it is deleted in the same edit.

### 2.4a The overflow mode, a compile option (owner: this unit; PLAN §3a; John, 2026-12-11)

`--long-overflow wrap` (the default) and `--long-overflow throw` choose what `+ - * inc dec` and unary `-` on longs do
in the program being compiled. Everything else in §2.1 is the same in both modes: `quot` of MIN by -1 is MIN (the
`b == -1` arm; the JVM does not throw there either), a division by zero throws, the casts of D3–D5 wrap and saturate
(§7 Q5), the checked functions throw, `unchecked-*` wrap. D1 is the only row the mode changes: under `throw` it is not a
difference from the JVM.

**Where it is parsed.** The front's verb specs in `src/vs/main.vs` (a front source: [packs]): `compile-specs` (290),
`test-specs` (354), the run and eval arm (`file-verb`, 611; its loop at 245-257 reads `--max-threads` and `--workers`
the same way), `-e`'s parse (280-286, today `quiet-spec` only) and the `bench` verb (629-632, which hands its args to
`vs.main.run` bench-run) each gain `[nil "--long-overflow MODE" "wrap (the default) or throw"]`; any other word is
refused as an unknown value. `help.vs` (`vs compile …` at 26) names it on each verb. The parsed value goes into the
verb's opts as `:long-overflow` (`"wrap"` when absent), and from there into the compile's `flags` map
(`compile-file*`, build.vs:2186: `{:smap … :debug … :validate …}`).

**AS BUILT (N.2, §9; corrected 2026-12-11, "N.2 correction: the flag decides the mode"): the mode reaches the
compiler as the launch word described next, `ovfthrow`: a word of the builder's `compile` and `session` command lines
(`build.vs` `ovf-words`), marked once for the process by boot.vs (`ovf_word_p`, `ovf_mark`: the Var `01 "ovf"`) and
answered to the analyzer by program-runtime's row `prog:__vs-long-overflow-throw?` (`ovf-throw?`). Pair 1 was first
written with a directive form instead, `(--vs-long-overflow "throw")`, obeyed wherever the analyzer met it; that is a
per-file semantics marker and was removed before any pair was built. The form is now a compile error naming the flag.
The throw mode's operators are `vs.core/num-addx` … `num-decx` in both positions, not `checked-+` …;
`long-overflow-mode` is a call.**

**How it reaches the compiler.** Not through `guest-env-args` (build.vs:250-260) or `guest-switches` (262-265): those
are `System/getenv` reads, the path U8 §1 measured not reaching the compiler, and PLAN §3a rules the mode out of it. A
compile runs as THE SESSION (`compile-session`, build.vs:1671: `<embedder> --exec-load abi … <image> session lazy macros
<stem>.vs`), whose launch words are read by boot.vs's word table (boot.vs:14351-14356: `lazy` bit 1, `flushgate` 2,
`handover` 4, `logstage` 8, `derive` 16). The mode is one more launch word, `ovfthrow` (bit 32), absent for `wrap`; the
front adds it to the session's words for a `throw` compile (`compile-session`, `run-incremental`'s session, run.vs:100-
140, and the test verb's). The analyzer reads the bit once into the compile context the emitter already receives
(beside the dialect, `cljs-lowering?`), so every form of one session compiles under one mode; the emitter tests it in
the op arms below. A session never changes mode. READ at N.0 (§9): the table cited above is not the session's.
`boot.vs:14351-14356` stages the tokens of the `VS_U1_OFF` environment mask (`u1_bit`, 14283-14288). The session
verb's own words (`units` `exec` `lazy` `print` `macros` `library` `census`) are compared inline at
`boot.vs:16740-16764`, and a word reaches the corpus as a kernel Var and a row: `exec` sets the Var `01 "ils"`
(16802-16808) and the corpus asks `(__vs-session-exec?)` (`program_runtime.vs:29150`). `ovfthrow` is one more word
there, with its own Var and row; the bit numbers above do not apply.

**The two sequences per op** (operands `i64` locals `a`, `b`; F3r and E1 drop the test wherever they prove the range):

| op | `wrap` (default) | `throw` |
| --- | --- | --- |
| `(+ a b)` | `a b i64.add` | `a b i64.add local.tee r  a r i64.xor  b r i64.xor  i64.and  i64.const 0 i64.lt_s  if call $lovf unreachable end  local.get r` |
| `(- a b)` | `a b i64.sub` | the same with `((a ^ b) & (a ^ r)) < 0` |
| `(* a b)` | `a b i64.mul` | E1's window test (`w5-emit-mul-fits`), else `i64.mul` and the exact test (`r / b == a`, `b != 0`, not `a == -1 && b == MIN`), the slow arm `call $lovf` |
| `(inc a)` `(dec a)` | `a i64.const 1 i64.add` · `i64.sub` | `a i64.const MAX i64.eq if call $lovf unreachable end` then the add (`MIN` for dec) |
| `(- a)` | `i64.const 0 a i64.sub` | `a i64.const MIN i64.eq if call $lovf unreachable end` then the sub |
| an untyped operand (the row arm) | `num-add` / `num-sub` / `num-mul` rows (kernel mode 2) | `num-addx` / `num-subx` / `num-mulx` / `num-negx` rows (kernel mode 3, "long overflow"; program_runtime.vs:4359-4362) |
| `+ - * inc dec` as a value (`reduce +`, `apply`, a fn value) | `clojure.core/+` … as linked | the analyzer resolves the var to a checked twin: new `vs.core/checked-+`, `checked--`, `checked-*`, `checked-inc`, `checked-dec` (variadic as the originals, folding the `x` rows) |
| T1's carry, unit 2's guarded carries | the bare op | the `throw` column |

So the emitter keeps one checked emitter (today's `w5-emit-long-checked` flag arm, rewired to `call $lovf` with no
operands boxed) and serves both the `throw` mode and the named checked functions (§2.2) from it; the `wrap` arm is
ops 6–10's.

**Its reach, named.** The mode governs the program's own forms and the arithmetic functions it passes as values. The
corpus, the shims and the kernel are compiled once, in the default mode, and the packs carry them so (CLAUDE.md "Main
moves only with its packs"): arithmetic inside a library function a program calls (`range`'s step, `count`'s sum) wraps
in both modes. A shim library composed in front of a program (`c/lib-chain`) is the program's and compiles in its mode.

**The keys it joins** (code built under one mode is never served under the other):

| key | function | change |
| --- | --- | --- |
| the compile cache | `compile-cache-key` (build.vs:2066-2095), "flags " (pr-str flags) | `flags` gains `:long-overflow`; nothing else |
| the library stream | `lib-stream-dir` (build.vs:1121-1128), keyed by `lib-v1`, the builder, the guest switches and the library bytes | the mode joins the keyed text (`ovf=throw`) |
| THE INCREMENTAL RUN's records tree | `run-incremental` (run.vs:100-118): `key (.slice (ses/sha (str img "\n" (fs/stat-sig img))) 0 16)` → `<cache>/vs/run-records/<key>/…` | the mode joins the hashed text, so a `throw` program's records live in their own tree |
| a definition's record | the `record` file; `record-digest` (src/vs/toolchain/session.vs:232; its twin src/vs/toolchain/records.vs:216) leaves out only the provenance lines `layout ` `minter ` `order ` (`provenance`, session.vs:220; records.vs:197) | a `throw` record carries the line `overflow throw` (a `wrap` record none, so every record of the corpus stays byte-identical, L2's gate); it is not a provenance line, so it is inside `record-digest`, and every `stamp-digest` (session.vs:257) over it differs: a caller stamped against one mode's record is stale against the other's. The session's partition (`partition-set`) marks a record of the other mode stale |
| THE -e ENTRY and the evaluator snapshot | `eval_slot` (src/engine/aot/vs.c:796-830, `vs-e-v1`) and the snapshot key (vs.c:1437, `vs-e-snap-v2`) | none needed: `eval_slot` answers -1 for any word after the form but `-q` / `--quiet` (vs.c:812-815), and for a line not led by `-e`, so a `--long-overflow` line never reaches either slot and the front compiles it. When the `vs-e-v1` text key is replaced by definition keys (CLAUDE.md "keyed by definition"), those are the records above, which carry the mode |
| the pack source key | `check-pin.sh --key` (toolchain/engine-prebuilt/check-pin.sh:2-12: the tracked files' hash) | none: packs hold only default-mode code, and the default is tracked source (`src/vs/main.vs`'s spec), inside the key |
| the session image | `session-image-id` (build.vs:1529) | none: the image is the compiler, the same in both modes; the mode is the session's launch word |
| THE SESSION's per-definition cache | boot.vs `ses_key` / `ses_hit` (entries `" sd "`, generations `" sg "`; in the session's memory, gone with its process) | none: the launch word is read once, before the first form, and no request moves it, so every entry of one session is of one mode. A second mode is a second process with its own cache |

**Asking the mode in a program.** `(vs.core/long-overflow-mode)` answers `:wrap` or `:throw`, the compile's mode, as a
constant the emitter folds. The semantics test reads it to pin each mode's answer in one file (§4), and a benchmark
prints it beside its rows.

### 2.5 The census (owner: this unit; new `toolchain/num-census.vs`, a `.vs` tool, no bash, no Python)

```
bin/vs run toolchain/num-census.vs <file.vs> …       ;; one file a run for a large file (rule 15: per file, never the corpus at once)
```

It reads each file's text with `vs.cst/parse` (`src/vs/cst.vs:1593`; every node carries its loc, `stamp-loc` 1015, with
the line) and walks the tree. It prints one TSV row per site whose answer may differ between the models:

```
<file>	<line>	<class>	<head>	<the form's first 80 bytes>
```

The classes (each a syntactic test; a superset, so a human or unit 1's types clear the false hits):

| class | test |
| --- | --- |
| `div` | a call of `/` |
| `bits` | a call of any `bit-*`, `unsigned-bit-shift-right` (64-bit vs 32-bit; every one is listed, since the operand width is not known syntactically) |
| `toint32` | `(bit-or <x> 0)`, `(bit-and <x> -1)`, `(bit-xor <x> 0)`: JS ToInt32 idioms (throw on a double under Clojure) |
| `wide` | `* +` whose operand is a literal ≥ 2^21 or a `bit-shift-left` (a product past 2^53 is inexact under the marker; it wraps at 2^63 under the table) |
| `ovf` | a `catch` of `ArithmeticException` / `Exception` / `:default` whose `try` body holds `+ - * inc dec`, and a `thrown?` around them in a test: code that relies on the overflow throw D1 removes, which moves to a checked function by name (§2.3) |
| `eq` | `=` / `not=` / `case` with a float literal operand, or over a `/` result |
| `class` | `float?` `double?` `integer?` `int?` `number?` `rational?`; and every float literal that is integral (`1.0`): its class and printing change |
| `print` | `str` / `pr-str` / `print*` / `format` of an arithmetic result that may be a double |
| `text` | `count` `subs` `nth` `get` `seq` of a value not proven a collection; `clojure.string/index-of` `last-index-of` `upper-case` `lower-case` `trim` `blank?` `starts-with?` `ends-with?` `includes?` `replace`; `.indexOf` `.lastIndexOf` `.substring` `.charAt` |
| `byte` | a bare `(byte n)`, `(int x)`, `(short x)`, `(long x)`, `(double x)`, `(num x)` (under the table they are the wrapping and saturating casts of §2.1) |
| `hint` | a `^long` / `^double` param or return (they convert under Clojure) |
| `declare` | a `declare` whose name has no `def` in the file (§7 Q2) |
| `hash` | `hash` / `mix-collection-hash` / `hash-combine` over numbers |

The receipt goes to `docs/receipts/<date>-unit-n-census/` (one TSV per home, and a count per class per file). The
landing's list of "answers that changed because they depended on the old model" (§3a's done bar) is the census rows
whose rewrite changed an answer (§3, N.4), plus L1's list of tests whose overflow and cast answers changed (§3, N.2).

### 2.6 The model-neutral rewrite (the per-file recipe of N.4–N.6)

A marked file is rewritten so it answers the same under both models, with the marker still on; its tests pass; the
marker is dropped; its tests pass again. Under the layer ruling a 32-bit idiom is simpler than it would have been under
checked Clojure: `int` of a long now wraps (D4), so it is the ToInt32 of a value inside the long range. Each census row
takes one of these spellings:

| old idiom (answer under the marker) | neutral spelling |
| --- | --- |
| `(count s)` of a string, read as bytes | `(vs.core/byte-count s)` |
| `(subs s b e)` in bytes | `(vs.core/byte-subs s b e)` |
| `(clojure.string/index-of s x)` in bytes | `(vs.core/byte-index-of s x)` |
| `.indexOf` `.substring` `.charAt` in bytes | `.slice` / `.charCodeAt` with byte indexes, or the byte functions |
| `(/ a b)` wanting a double | `(/ (double a) b)` |
| `(/ a b)` wanting an integer | `(quot a b)` |
| `(bit-or x 0)` (ToInt32 of a number) | `(int x)` for a long; `(int (long x))` for a double inside the long range (both wrap, D3–D4) |
| a 32-bit word op read as signed i32 | `(int (bit-and a b))`, … |
| `(bit-shift-left x n)` 32-bit | `(int (bit-shift-left x (bit-and n 31)))` |
| `(unsigned-bit-shift-right x n)` 32-bit | `(unsigned-bit-shift-right (bit-and x 0xFFFFFFFF) (bit-and n 31))` |
| an `imul`-style hash step | `(unchecked-multiply-int a b)` (equal to `(int (* a b))` for i32 operands) |
| code that catches the overflow of `+` / `*` (`ovf`) | the checked function by name: `(clojure.math/add-exact a b)`, `multiply-exact`, … |
| `(= n d)`, a long and a double, meaning numeric equality | `(== n d)` |
| `(byte n)` one-byte string | `(vs.core/byte n)` |
| a `^long` / `^double` interop hint | the hint kept only where the conversion is meant; else removed |
| `(float? x)` / `(integer? x)` by value | `(and (number? x) (== x (Math/floor x)))` or the class test the code means |

A site whose neutral spelling would change the file's own answers (a precision fix past 2^53, a printed `"5000000"`
that becomes `"5000000.0"`) is named in the landing.

### 2.7 The row set (owner: this unit; new `test/perf/scoreboard/num_rows.clj`, `ns perfc.num-rows`)

The same shape as `prim_rows.clj` (`ROW` lines, a `-main` of n), run by
`bin/vs bench --prog test/perf/scoreboard/num_rows.clj --ns perfc.num-rows` (`test/perf/scoreboard/scoreboard.vs:211-213`).
Every row is run twice: over typed locals, and over operands read from a vector built at run time (`v`, 1000 longs past
2^32; `dv`, 1000 doubles), so the untyped path has its own number. Each row's answer is printed and must agree with
the JVM's, so no row overflows a long under `+ - *` (where the JVM would throw and VS wrap, D1); the wrapping rows use
`unchecked-*`, whose answers the JVM shares.

```clojure
(defn add-long [n] (loop [i 0 acc 4294967296] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn add-exact [n] (loop [i 0 acc 4294967296] (if (< i n) (recur (inc i) (clojure.math/add-exact acc i)) acc)))
(defn add-unchecked [n] (loop [i 0 acc 4294967296] (if (< i n) (recur (inc i) (unchecked-add acc i)) acc)))
(defn mul-long [n] (loop [i 0 acc 1] (if (< i n) (recur (inc i) (bit-and (* acc 1000003) 4294967295)) acc)))
(defn mul-unchecked [n] (loop [i 0 acc 1] (if (< i n) (recur (inc i) (unchecked-multiply acc 6364136223846793005)) acc)))
(defn quot-long [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (+ acc (quot 9000000000000 i))) acc)))
(defn rem-mod [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (+ acc (rem (- i) 7) (mod (- i) 7))) acc)))
(defn div-ratio [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (if (integer? (/ i 3)) (inc acc) acc)) acc)))
(defn bits-64 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-xor acc (bit-shift-left i 40) (unsigned-bit-shift-right acc 1))) acc)))
(defn eq-long [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (bit-and i 1023) 512) (inc acc) acc)) acc)))
(defn eqeq-mixed [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (== (bit-and i 1023) 512.0) (inc acc) acc)) acc)))
(defn dbl-math [n] (loop [i 0 x 1.0] (if (< i n) (recur (inc i) (+ (/ x 1.0000001) (* 0.5 (- 0.25 x)))) x)))
(defn long->double [n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (double i))) x)))
(defn double->long [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (* i 0.75)))) acc)))
(defn add-boxed [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn dbl-boxed [n dv] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (* 0.5 (nth dv (rem i 1000))))) x)))
(defn eq-boxed [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v (rem i 1000)) 4294967807) (inc acc) acc)) acc)))
```

Two bodies above are not the first draft's (N.0, §9): `bits-64` shifted right by 3, a recurrence of period 32 that
answers 0 at n = 100,000 and 1,000,000, and `dbl-math` subtracted `(- x 0.25)`, which is `##Inf` from about trip 1,750.
Each was run on the JVM before it was changed.

Rows: `add-long add-exact add-unchecked mul-long mul-unchecked quot-long rem-mod div-ratio bits-64 eq-long eqeq-mixed
dbl-math long->double double->long add-boxed dbl-boxed eq-boxed` (17). `add-long` and `add-unchecked` must emit the same
loop body after L1 (one `i64.add`); `add-exact` prices the checked arm against them. The board's existing number rows
(`long-add`, `double-add`, `double-mul-add`, `double-cmp`, `aget-long`, `aset-long`, `defn-call-long`,
`defn-call-double`) stay in `prim_rows.clj`.

## 3. The work, in dependency order

Marks: **[fast]** the fast loop (THE SESSION, `vs build`); **[probe]** needs a probe pair (`docs/procedure.md` §1 step 3:
the analyzer, the emitter, a kernel port); **[landing]** reaches the shipped pair only at a landing; **[packs]** a
front source (`src/vs/main/front.sources`): goes to a branch and the pack builder lands it with its packs (CLAUDE.md,
"Main moves only with its packs").

**N.0 Measure** [fast]. (a) The per-op rows of §2.7 against the JVM, and the two models side by side (done for six
rows: receipt §6, §5 below). (b) The compile price the move puts at risk: the corpus's own arithmetic moves from the
intrinsic path to the user path, whose untyped op is a row call (775–838 ns, P3 §3). Measure `harvest-form` (core.vs,
`toolchain/prices.tsv`, 22.3 s) and `t-edit` (0.556 s) now, as the baseline the move must not exceed. (c) Write
`toolchain/num-census.vs` (§2.5) and run it per file; bank the receipt. (d) Run ClojureScript's answers for the five
names of §2.1's CLJS layer and record which VS serves. Turns no test green; it fixes the baselines.

**N.1 The vocabulary** [fast for `core.vs`; probe for the kernel]. `vs.core/byte-count`, `byte-subs`,
`byte-index-of`, `byte-last-index-of` (§2.3) through THE SESSION. Green: `un_semantics_test.vs`
`byte-functions-read-bytes`.

**N.2 The fast paths and the table's answers** [probe → landing L1]. The change list, frozen before the probe pair
(rule 22):
1. Every "change" cell of §2.2, in `jit_wasm.vs` and its `backend.vs` twins: `+ - * inc dec` and unary `-` emit the
   bare instruction (ops 1–5 as ops 6–10; T1's door with them, `w5-emit-long-checked` 5419 / `d-long-checked`
   backend.vs:843 losing the overflow arm); quot's zero arm calls `$div0`, its `b == -1` arm stays; the casts are
   `trunc_sat`, `wrap`, `extend`; the double, bit and `==` arms; the guarded unbox for untyped operands.
2. The checked functions' rung ops (`num-addx` `num-subx` `num-mulx` `num-negx`, and `num-intx` new), which take the
   flag sequence, E1's window and F3r's consult that `+ - *` leave; the analyzer routes `clojure.math/*-exact` and
   `Math/*Exact` to them (§2.3) and `==` to `vs.core/num-equiv`.
3. The kernel port (§2.4): the `num-add/sub/mul/inc/dec/neg` rows to mode 2, the cast rows to wrap or saturate,
   `rt-div0` `rt-lovf` `rt-iovf` exported, mode 0 deleted.
4. The tests whose answers the table changes, restated in the same commit to pin BOTH modes' answers (each row reads `(vs.core/long-overflow-mode)`: the
   wrapped long under `:wrap`, the "long overflow" throw under `:throw`), each with a line saying
   why (the ruling of 2026-12-11), none weakened or skipped: `test/vs/t1_raw_carry_test.vs` `a-long-overflow-throws-as-plus-does`
   (4 rows, line 68: `vec-sum` / `vec-diff` past MAX answer the wrapped long under `:wrap` and still throw under `:throw`; the T1 door's checked arm moves to the `throw` column),
   and every row of the tests `git grep -il -E 'overflow|ArithmeticException'` names whose form is `+ - * inc dec`, unary
   `-` or a cast of §2.1's D1–D5 (candidates, counted 1:45 PM ET: `jit_long_rung_test` 8 lines, `jit_long_rung_param_test`
   8, `rung_checked_multiply_test` 47, `rung_range_test` 18, `pkt_a2_numbers_test` 10, `pkt_b3_bodies_test` 4,
   `pkt_b3_fixes_test` 5, `numerics_strings_test` 15, `l07_c1_stmt_swap_known_fn_test` 2, `pscr_agg_test` 9,
   `jit_perf_gate_test` 4, `pkt_a6a_math_test` 4, `core_census_renames_test` 3, `numeric_coercion_test`,
   `wide_literal_test`, `door_tuple_test` 1 each; the xfail probes `test/xfail/jit-backend/probe-long-rung*.sh` and
   `test/xfail/eve-migration/calls/cross_ns_inline_test.vs`). A row that pins a division by zero or a checked function
   keeps its throw. The rung tests that pin the checked emitter's shape (`rung_checked_multiply_test`, `rung_range_test`)
   keep their shape under `:throw`, and gain the same rows over the checked functions, which share that emitter. Which rows of each change is NOT VERIFIED
   until the commit reads them; the list is the commit message's "answers that changed".
5. The overflow mode (§2.4a): the `--long-overflow` spec on the verbs of `src/vs/main.vs` and `help.vs` [packs: these
   two front sources go to a branch and land with their packs, after L1's pair]; the `ovfthrow` session word in
   boot.vs; the analyzer's mode field and the emitter's `throw` column; `vs.core/checked-+` `checked--` `checked-*`
   `checked-inc` `checked-dec` and `long-overflow-mode`; the keys of §2.4a's table (`compile-cache-key`,
   `lib-stream-dir`, `run-incremental`, the record's `overflow throw` line and `partition-set`'s test). The test
   runner and `vs bench` pass the option through, and tier 3 (`scripts/tier3`) runs the suite once per mode.
6. docs/semantics.md's number sections restated as §2.1 with D1–D6 named, and the mode documented.

L1 lands before the corpus moves, so the corpus inherits the fast paths and its compile price does not regress
(N.0 b). Green: `un_semantics_test.vs` (the wasm and Clojure layers, under each mode), `un_mode_test.vs`,
`un_alloc_test.vs` (loop, untyped, checked, negative cases, each mode), unit 2's `long-arithmetic-wraps` and unit 6's `overflow-wraps*` rows on the compiler's side; the §2.7
rows at or under the JVM (§5).

**N.3 The census run** [fast]. `toolchain/num-census.vs` over all 708 marked `.vs` files and the 1 `.clj`, per file.
The receipt is the work list of N.4–N.6.

**N.4 The files off the fast loop's path, in dependency order** [fast, one commit per file or per small namespace
group]. The §2.6 recipe. Order: a library before its users.
1. `src/vs` libraries outside the corpus and the front (`src/vs/toolchain`, `src/vs/base`, `src/vs/memstat.vs`,
   `src/vs/cst.vs`, …) — toolchain programs and tests require them.
2. `toolchain/*.vs` (81 files).
3. The shims a program links: `src/java` (184), `src/clojure` (24), `src/js` (18), `src/goog` (10), `src/javax`,
   `src/cljs_thread`. Their own tests (`test/vs`, `test/cljs`) run after each. `src/clojure/math.vs` and
   `src/java/lang/Math.vs` keep their `*-exact` / `*Exact` definitions for a caller that takes them as values; a direct
   call never reaches them (N.2's routing).
4. The apps: `src/edit` (45), `src/veil` (27), and `test/veil` (22).
5. `bazel/rules_vs` (28), `src/engine` `.vs` (6), `src/repl`, `vendor` (1), `docs/image-runner/image_jar.vs`.
6. Tests and fixtures: `test/vs` (21), `test/xfail` (18), `test/fixtures` (7), `test/vs-e-new`, `test/src-cli`,
   `test/hosts`; the test strings that spell the marker (`build_install_test.vs`, `src_registry_test.vs`) drop it.
   `test/vs/ns_marker_*_test.vs` are NOT moved here: they retire at N.6.
7. The front's sources (`src/vs/main/*`, `compose.vs` among them) [packs].

**N.5 The kernel ports** [probe → landing L2]. `src/vs/kernel/wasm/*.vs` (each `(ns … {:vs/lang true})` over a quoted
DSL body), `test/kernels`, `test/eve-kernel`. The gate: each port's emitted WAT byte-identical before and after
(`scripts/dsl-port-gate`, the re-encode `kernel-encode-parity`); a port whose DSL literal typing changes (`class`
rows: an integral float literal, `float?` in `vs.wasm`) is rewritten until its WAT is identical.

**N.6 The corpus and the removal** [probe → landing L2, one build]. The change list, frozen before the link:
1. The thirteen corpus files (docs/build.md:171-175) rewritten by §2.6 and their marker dropped. The places that
   worked around the old model are simplified only where the output stays byte-identical (E1's no-64-bit rule at
   `jit_wasm.vs:4900-4906`, `w5-guard-bit`).
2. The analyzer: delete `nsc-lang?` (analyzer_scope.vs:1220-1240) and `text-chars-ns?` (analyzer.vs:20190); `num-ns?`
   becomes `(not (cljs-lowering? ns))`; every caller of §1.1's table loses its marker test; `vs-declare-lang` and
   `user-def-meta?`'s branch per §7 Q2/Q3; `fn-arities-error` checks every namespace; the Java string arms and
   `gd-site?` keep only `java-lowering?`'s test.
3. The emitter: the intrinsic number path's typing (`w5-arith-rt`, `w5-fold-safe-int-lit?`, mode 2 of `w5-rung-scan`,
   `w5-intrinsic-numeric-call?`'s veto) and `src/vs/jit/wasm_numtype.vs` are deleted if N.3's census and a grep of the
   corpus's analyzed callee names show no user-namespace node reaches them (NOT VERIFIED today); then the corpus is
   twelve files and docs/build.md, `scripts/check-artifact-freshness` and `toolchain/core-set.tsv` change with it.
4. The generators: `compose.vs` `lang-ns-src?` and its carried attr [packs]; the marker lines of
   `scripts/vs-wasm-leg`, `toolchain/chain`, `scripts/check-member-arity`, `scripts/check-compiler-lints`,
   `src/repl/gen-vocab.py` (each a removal, no new bash or Python).
5. docs/semantics.md: §"Which namespaces get the language's model" deleted (its user-model paragraph moves into the
   §"Bit operations" and §"Strings" sections, which lose their marked-namespace paragraphs and table row); the
   `docs/abi.md`, `docs/binary-native.md`, `docs/maintenance.md` mentions reworded.
6. `test/vs/ns_marker_clojure_prefix_test.vs`, `ns_marker_js_prefix_test.vs`, `ns_marker_opt_in_test.vs` retired in
   this commit, whose message says why: they pinned the choice between two models, and the ruling of 2026-12-11
   removes the choice. Their Clojure-model assertions are kept, restated to the table: `un_semantics_test.vs` holds
   each of them.
7. The skeletons that turn green move to `test/vs/` in the same commit (test/xfail/type-system/README.md).

The landing's gates: the user programs of the suite compile to byte-identical records under L1's pair and L2's (the
move changes no user program; a test that carried the marker is listed with its changed answers); the fixed point and
build-twice; the land step's SPEED-GATE (`prices.tsv` `land` row's receipt, ratio 1.03 on 2026-12-05); `harvest-form`
and `t-edit` at or under N.0's baseline; the first `vs -e '(+ 1 2 3)'` on a fresh clone at 50 ms or less with no build
(CLAUDE.md); tier 3's suite.

**N.7 Re-measure** [fast]. `bin/vs bench` and the §2.7 rows on L2's pair, under each mode side by side; the side-by-side of receipt §6 re-run (now
one column). The done bar's "every answer that changed" list is L1's commit's (the table) plus L2's (the marked files).

Why two landings and not one (rule 22 names its reason): L2's gate is "no user program's records change", and L1's
change is exactly a change to user programs' records. One build cannot pass both gates; the two change lists are
written now, in this section.

## 4. The tests (`test/xfail/type-system/un/`)

No file carries the marker; the text is built at run time where a test must name it.

| file | gap | deftests | green at |
| --- | --- | --- | --- |
| `un_semantics_test.vs` | TS-UN.1, TS-UN.6 | wasm layer: `long-arithmetic-by-mode` (D1: the wrapped long under `:wrap`, "long overflow" under `:throw`; direct, through a fn value, `apply`, `reduce`, a typed loop) · `unchecked-wraps` · `quot-rem-truncate` · `bits-are-64-bit` · `double-division-is-ieee` (D2) · `double-max-min-are-f64` · `casts-wrap-and-saturate` (D3–D5) · `abs-of-min`. Clojure layer: `quot-of-min-by-minus-one` · `division-by-zero-throws` · `mod-floors` · `division-answers-ratio` · `promoting-answers-bigint` · `double-quot-rem` · `mixed-max-min` · `bits-refuse-a-double` · `equality-and-numeric-equality` · `compare-across-categories` · `hash-is-eves` (D7, restated 2026-12-12 on L2 and 2026-12-14 on L1) · `classes` · `printing` · `strings-count-chars` · `checked-functions-throw-by-name` (`clojure.math/*-exact`, `Math/*Exact`, `toIntExact`, `floor-div` / `floor-mod`). And `byte-functions-read-bytes` (TS-UN.6) | N.2 (wraps, casts, routing); N.1 (byte functions); the Clojure-layer rows hold today in a user namespace (pins), but for `hash`, which held on no pair (§9: N.5's finding, 2026-12-12; the CORRECTION of 2026-12-14, "L1's pair #4"; restated as D7) |
| `un_no_marker_test.vs` | TS-UN.2 | `the-index-is-readable` (version 2) · `no-source-file-carries-the-marker` (every tracked `.vs .clj .cljc .cljs .edn .py .sh`, and every tracked file without an extension under `scripts/ toolchain/ bin/ test/`, `records/` skipped; the list read from `.git/index`) · `docs-outside-the-plan-do-not-name-it` · `the-front-seed-does-not-carry-it` · `the-ns-marker-tests-are-retired` | N.6 |
| `un_one_path_test.vs` | TS-UN.3 | `a-keyed-ns-routes-numbers-as-a-plain-one` (`num-core-name`, `num-full-name`) · `…-routes-strings-as-a-plain-one` (`text-core-name`, `subs-call-name`) · `a-keyed-ns-reads-literals-as-a-plain-one` (`quote-num-kind`, `num-literal-node`'s kind) · `…-checks-arities-and-keeps-def-meta` · `the-marker-readers-are-gone` (source text of analyzer.vs / analyzer_scope.vs) · `semantics-md-has-one-model` | N.6 |
| `un_alloc_test.vs` | TS-UN.4, TS-UN.5, TS-UN.8 | `typed-arithmetic-in-a-loop-allocates-nothing` (+ * quot rem bits = past 2^32) · `checked-functions-in-a-loop-allocate-nothing` · `double-ops-and-casts-allocate-nothing` · `untyped-operands-allocate-nothing-past-the-read` (TS-UN.4) · `a-typed-call-and-return-allocate-nothing` (TS-UN.5, unit 2's typed entries) · `each-mode-on-the-fast-path` (the wrapped long, or the throw, from a typed loop) · `a-stored-number-answers-clojures-equality` (TS-UN.8) | N.2; TS-UN.5 with unit 2 |
| `un_rows_test.vs` | TS-UN.7 | `the-row-file-names-every-operation` (§2.7's 17 names in `num_rows.clj`) · `the-row-file-prints-its-mode` · `bench-and-test-take-the-mode` (the `--long-overflow` spec on `compile`, `test`, `run`, `-e`, `bench` in `src/vs/main.vs` and `help.vs`) | N.0 |
| `un_mode_test.vs` | TS-UN.9 | `the-mode-is-a-compile-option-not-a-switch` (no `VS_*` overflow name in `guest-env-args` / `guest-switches`; the spec in `src/vs/main.vs`) · `the-compile-key-carries-the-mode` (`compile-cache-key`'s flags) · `the-library-stream-key-carries-it` · `the-incremental-run-key-carries-it` · `a-throw-record-differs-in-its-digest` (two record texts, the same but for `overflow throw`, give two `vs.toolchain.session/record-digest`s; the line is not in `provenance`) · `a-record-of-the-other-mode-is-stale` (`partition-set` source) · `the-e-entry-never-serves-an-option` (vs.c `eval_slot` accepts only `-q` after the form) · `the-session-word-exists` (boot.vs `ovfthrow`) | N.2 |
| `un_lazy_cost_test.vs` | none (L2's lazy def root, its fifth condition: the coordinator, 2026-12-14 11:38 AM ET) | `a-def-without-a-claim-goes-lazy` · `the-same-def-claiming-a-cost-stays-eager` (the claim on the name, in the attribute map, and a pin without it) · `the-rule-says-why` (analyzer.vs's rule carries the condition and its reason) | L2 |
| `un_carry_qualify_test.vs` | none (unit 7's carry under Q2, the L2 merge with main `7a1a33a5e97`) | `a-sibling-is-spelled-qualified-where-it-is-read` · `every-other-spelling-is-kept` (a string, the three quotes, a character literal, a longer word, another namespace's; an escaped quote in a string) · `the-copy-names-its-siblings-qualified-and-declares-nothing` · `the-value-defs-carry-no-declare` | L2 |

**Both modes.** `un_semantics_test.vs` and `un_alloc_test.vs` run twice: `bin/vs test <file>` and `bin/vs test
--long-overflow throw <file>`; each row that the mode changes reads `(vs.core/long-overflow-mode)` and pins that mode's
answer, so neither run skips a row. Today the option does not exist. MEASURED at N.0 (§9, 2:05 PM ET): the rows'
`(try (vs.core/long-overflow-mode) (catch Exception _ :wrap))` does not answer `:wrap` on today's pair; the unresolved
name is `RUN-TRIP form 404 vs.core/long-overflow-mode` and the process exits 1, so these two files cannot run before
L1. `(resolve 'vs.core/long-overflow-mode)` answers nil without a trip, which is how `num_rows.clj` reads the mode.

**Why `.git/index`.** The test runner has no process family (`vs.host`'s `:proc` is served to `vs bench`'s compiled
program, not to `bin/vs test`), so it cannot run `git ls-files`. A committed list would go stale the moment a file is
added. A walk of the tree reads untracked build outputs (`src/` is 1.7 GB on disk, `src/engine/aot/out/` among it,
`git status --ignored`). The index (version 2 here: `DIRC`, version 2, 119,423 entries, `od` 11:25 AM ET) is git's own
tracked list, the list `git grep` reads; the test reads it through `slurp` and `.charCodeAt` (bytes in every namespace,
docs/semantics.md §Strings), and fails by name on another index version rather than guess.

## 5. The measurements

| row | baseline (cited) | target | command |
| --- | --- | --- | --- |
| `long-add` | 0.705 ns, ×1.2 (receipt `docs/receipts/2026-12-11-type-system-phase0/README.md` §3) | ≤ ×1.0 (the bare `i64.add` the JVM's own `+` is not: the JVM tests the flag) | `bin/vs bench` |
| `aset-long` | 1.9 ns, ×1.1 (same) | ≤ ×1.0 | `bin/vs bench` |
| `double-add` · `double-mul-add` · `double-cmp` · `aget-long` | ×0.970 · ×0.998 · ×0.989 · ×0.996 (same) | stay ≤ ×1.0 | `bin/vs bench` |
| `defn-call-long` · `defn-call-double` | ×0.119 · ×0.221 (same) | stay | `bin/vs bench` |
| marked vs Clojure model, 10^7 ops | add-long 54 vs 4 ms · mul-long 58 vs 1 · add-dbl 55 vs 8 · quot 6,154 vs 51 · `=` 3,901 vs 3 · bits 57 vs 2; the marked model printed `5000000.0` as `5000000` (receipt §6, `numbers.log`, `numbers_bench.vs`) | one column; the corpus runs the fast one | `bin/vs run docs/receipts/2026-12-11-type-system-phase0/numbers_bench.vs` (and a marked copy outside the tree, before N.6) |
| untyped `(+ acc x)` | 775–838 ns (P3 §3, `p3-dbl-tag-shipped.txt`) | toward 1.5 ns as units 1–2 type it; the guarded unbox's own number: unmeasured: phase 0 receipt | `add-boxed` row of §2.7 |
| `add-long` vs `add-exact` vs `add-unchecked` | unmeasured: phase 0 receipt | `add-long` = `add-unchecked` (one instruction); `add-exact` ≤ the JVM's `Math/addExact` row | §2.7 rows |
| §2.7's 17 rows | unmeasured: phase 0 receipt | each ≤ ×1.0, answers agree | `bin/vs bench --prog test/perf/scoreboard/num_rows.clj --ns perfc.num-rows` |
| the same 17 rows and `bin/vs bench`'s board, `--long-overflow throw` | unmeasured: phase 0 receipt | side by side with `wrap` (PLAN §3a: "the per-operation rows and the scoreboard run under both"); `throw`'s `add-long` against the JVM's `long-add` | the same commands with `--long-overflow throw` |
| native code of the fast ops | not read (no disassembly this session) | `+ - *` one instruction, no branch, in the vs-aot output of the `add-long` loop | `objdump -d` of the row program's vs-aot module (§2.2a) |
| compile price | `harvest-form` 22.3 s, `t-edit` 0.556 s (`toolchain/prices.tsv`) | not above, after N.6 | the rows' own receipts' commands (`docs/psa-fast-loop.md:34`; the u22 fast-loop receipt) |
| first `vs -e` | ≤ 50 ms, no build (CLAUDE.md) | unchanged | a fresh clone, an empty cache, `bin/vs -e '(+ 1 2 3)'` |
| marked files | 738 files carry the text (11:16 AM ET) | 0 source files | `git grep -l ':vs/lang' -- '*.vs' '*.clj' '*.cljc' '*.cljs' scripts toolchain bin test` |

## 6. Dependencies on other units

- **Unit N needs nothing from unit 1 to start.** The rung's own typing (`w5-rung-mt`, `w5-rung-call-mt`) decides what is
  a long or a double until the table lands (PLAN §3a).
- **Unit 1 consumes from unit N:** (a) the semantics table §2.1 as its `:Arith` instance table (U1 §2.4) — they must
  agree row for row, and §2.1's oracle rows are the instance table's test data. Under the layer ruling, `(+ :long
  :long)` is `:long` with no throw effect under `--long-overflow wrap` and a "long overflow" effect under `throw` (§2.4a: the mode is in the compile context unit 1's checker reads); `quot` / `rem` / `/` / `mod` of longs carry a "Divide by zero" effect; the
  checked functions carry "long overflow"; the casts of D3–D5 carry none. (b) The prelude names this unit adds:
  `vs.core/byte-count` `byte-subs` `byte-index-of` `byte-last-index-of` (`:string … → :long` / `:string`), `num-intx`,
  the stubs `rt-lovf` `rt-iovf` `rt-div0` (`→ :none`, effect throws), and `==` routed to `vs.core/num-equiv`; (c) N.6's
  landing: U1 §2.9's constraints (no `/`, no bit op past 32 bits, bytewise text) lift, and the corpus census of U1
  step 6 runs.
- **Unit 2 consumes:** the §2.2 sequences, which its typed entries and guarded carries emit (bare `+ - *`; one checked
  op emitter for the named functions, with the out-of-line stub); the guarded unbox, which is T1's door generalized
  (U2 §2.2 (b)). Unit 2's `u2_answers_test.vs` `long-arithmetic-wraps` turns green with N.2; its header leaves quot of
  MIN by -1 open, which §2.1 decides (MIN, 0). **Unit N consumes from unit 2:** the typed entries (U2 §2.2 (c)), which
  `a-typed-call-and-return-allocate-nothing` (TS-UN.5) needs.
- **Unit 6** (VsM) takes §2.1 as its number operations' specification and the oracle rows as differential test data;
  its `overflow-wraps*` rows agree with the compiler only after N.2.
- **Unit 7** takes the §2.7 rows' definitions as `^:unboxed` / `^:no-alloc` claim sites.
- **Unit 8**: none.

## 7. Open questions, each with a recommendation

1. **The CLJS dialect** (`--vs-dialect "cljs"`, `cljs-lowering?`, analyzer.vs 20840) keeps ClojureScript's numbers, and
   `num-ns?` keeps its test. It is a dialect a program asks for, not a marker in the language's sources.
   **Recommend:** out of this unit's removal; `num-ns?` becomes `(not (cljs-lowering? ns))`. The layer ruling's third
   layer (ClojureScript's answers where neither wasm nor Clojure has one) is a different thing: names, in the one
   model, not a dialect.
2. **`declare` in the corpus.** A marked ns's `declare` makes no var (`vs-declare-lang`, analyzer.vs 2031-2041: 2,606
   names declared in the corpus; 488 of core.vs's name rows the link serves without a def; with vars, `(println "hi")`
   linked 498,417 B against 291,695 B). **Ruled** (C, 2026-12-12 4:53 AM ET, option (a) of §N.6 item 2): keep
   Clojure's `declare` everywhere. A name the link serves with no def (a ground row, a kernel export, a HOST arm, a
   name-throwing stub) is spelled qualified, `<ns>/<name>`, at each use: the qualified arm makes the var node the
   declare made, with no declare and no kernel change. A `__vs` name stays bare: `unresolved-served?` serves it by its
   tail. The declares go in the same commit as their sites: 595 names (core.vs 555, analyzer.vs 25, jit_wasm.vs 6,
   analyzer_scope.vs 4, backend.vs 3, runtime_abi.vs 2) and 13,350 sites spelled. The first draft resolved them "from
   the link's own registry (the `;;@arity` rows)": measured, 0 of core's 555 are `;;@arity` rows, and analysis cannot
   query the registry. The rewrite's gate: every rewritten form compiles to the same module bytes. The `println` link
   size is L2's gate (no growth).
3. **Def metadata** (`user-def-meta?`, analyzer.vs 1962-1979): a marked ns's defs carry none, because a program that
   linked a shim namespace paid for each (c0343 124 → 248 ms). **Ruled** (C, 2026-12-12 4:53 AM ET): eager in every
   namespace. `user-def-meta?` answers true for every named namespace, as a program's defs get metadata today, and its
   other readers (the literal duplicate-key refusal, metadata on quoted data, `opt-allow-unresolved-ns?`, VS_TUPLE's
   two opt-ins) take the program behaviour with it. c0343 is measured at L2 as the gate; if it grows, the lazy builder
   is part of L2, fixed there. (Measured in core.vs: `prog-h-var-meta` builds only `{:ns :name}` lazily, plus the
   clojure.* doc table; there is no lazy builder of `:arglists` or `:doc` today.)
4. **The Java string arms and THE DOOR** (analyzer.vs 4966, 5228, 20495-20514): after the move they apply in every
   non-`vs.` namespace (`java-lowering?`, 20142, tests the `vs.` prefix, not the marker). The shims under `src/java`,
   `src/js`, `src/goog` spell byte-indexed `.indexOf` / `.substring` today. **Recommend:** those sites move to the byte
   functions or `.slice` / `.charCodeAt` in N.4 (census class `text`), and the arms keep only `java-lowering?`.
5. **The cast family** (D3–D5). wasm has an instruction for each (`trunc_sat`, `wrap`, `extend`), so the ruling makes
   them wrap or saturate; the JVM throws "Value out of range" / "integer overflow". **Recommend:** as §2.1 (the ruling
   read literally), and the JVM's throw spelled by name where wanted (`Math/toIntExact`). If the operator reads a cast
   as "no wasm answer" (a cast is not arithmetic), the rows flip to Clojure's throws and N.2's change list loses the
   saturating arms; ask once, at N.2's freeze.
6. **Hash of a long inline** (§2.2 last row). **Recommend:** only if `map-get-int` (×6.4, receipt §3) shows the row
   call as its cost; otherwise not in L1's change list. MOOT (2026-12-14): `hash` is eve's wide hash (D7), not Murmur3, so
   there is no `hashLong` sequence to inline.

7. **The mode's reach into the shipped library** (§2.4a "Its reach"). Under `throw`, arithmetic inside a core function
   a program calls still wraps, where the JVM's `clojure.core` throws (its own `+` is checked). **Recommend:** keep the
   library compiled once (a second corpus build per mode would double the packs, the records and the landing; CLAUDE.md
   ties main to its packs); name the limit in docs/semantics.md. If the perf comparison John asked for needs the
   library in `throw` too, that is a second pack per host, priced before it is built.

Decided, no longer open: a double divided by zero is IEEE's answer everywhere (D2, by the layer ruling; the old Q5);
quot / rem of MIN by -1 answer MIN and 0 through a `b == -1` arm (§2.1, coordinator 2026-12-11).

## 8. Found while reading (for the coordinator)

- PLAN §9 point 8 counts 711 marked files and lists src/vs, src/java, src/edit, bazel/rules_vs, src/veil, src/clojure,
  src/js and "tests the rest". Measured: 738 files carry the text; toolchain (81), src/goog (10), src/engine (6) and docs
  (14 `.md`) are missing from the list (§1.1).
- §3a's done bar says `git grep ':vs/lang'` finds nothing. PLAN.md, U1, this file and the receipts must name the marker
  to document its removal. The test (`un_no_marker_test.vs`) holds sources, scripts, tests and the front seed to zero,
  and docs outside `docs/type-system/` and `docs/receipts/`.
- §3a lists the number and string routing only; the marker also governs def metadata, `declare`, the arity check and
  the Java string arms (§1.1, §7 Q2–Q4).
- A wasm trap is not catchable after nativization: `vs_trap` is `noreturn` (`src/engine/aot/vsmod.h:114`), and ModC's
  `i64_div_s` / `rem_s` call it (ModC.java:1825-1829). So "division by zero surfaces as ArithmeticException" (u2's
  header) means the emitter's own `b == 0` arm before every integer division, never the trap; §2.2 writes it.
- The checked functions exist today but reach the kernel through three shim frames (`clojure/math.vs:47-54` →
  `java/lang/Math.vs:61-76` → `StrictMath.vs:1264-1269`); `Math/toIntExact` computes over doubles there (NOT VERIFIED
  past the source read). N.2 routes them direct.
- About 20 committed tests pin the old overflow throw or a cast's throw (§3 N.2 item 4); L1 restates them. The
  `rung_checked_multiply_test` / `rung_range_test` pins describe the checked emitter, which moves to the named
  functions rather than disappearing.
- `src/vs/main/read.vs:10-13` (MEASURED 2026-11-23) contradicts docs/semantics.md §Strings on `.substring` / `.indexOf`
  in a marked namespace.
- PLAN §3a's "never an environment switch" is the rule the current switches break: `guest-env-args` and
  `guest-switches` (build.vs:250-265) list 24 and 26 `VS_*` names the guest reads with `System/getenv`; U8 §1 (per
  PLAN §3a) measured `VS_ZH`, `VS_SBV`, `VS_KSR`, `VS_PAR` never reaching the compiler, and build.vs:252-254 records
  `VS_T1` not reaching it before it was listed. The mode rides the session's launch words instead (§2.4a); the switches are not this
  unit's to move.
- Moving the corpus to the user path puts its untyped arithmetic on row calls; L1's fast paths must land first, or the
  compile price regresses (N.0 b).
- `test/vs/main_test.vs` is red at main `118cc688a50`, before this unit: `bin/vs test test/vs/main_test.vs` →
  `WALLED(run: form 1418 vs.main.read/core-publics)` (lines 424 and 426 call a function no source defines), and five
  more rows fail behind the wall (§9, N.2 items 5 and 6, "Found, not this unit's"). Not fixed here: the front's test of
  surfaces other lanes own.

## 9. Ledger

One entry a step, newest last. Times are ET. A probe pair's or a landing's full change list is written here before it
is built (rule 22), and the branch handed to the coordinator with it.

### N.0, measured 2026-12-11 (2:29 PM – 3:07 PM ET)

Tree `118cc688a505` (main), builder `53e611a8919c290b`, this box (4 cores, 15 GB). Receipts:
`docs/receipts/2026-12-11-unit-n-baselines/` and `docs/receipts/2026-12-11-unit-n-census/`. N.0 turns no test green.

**(a) The rows.** `test/perf/scoreboard/num_rows.clj` (`perfc.num-rows`, 17 rows) through `bin/vs bench`: the answers
agree on all 17; the geometric mean of VS ÷ JVM is ×18.9. Under the JVM today (ratio under 1): `add-long` ×0.63,
`add-unchecked` ×0.015, `mul-long` ×0.20, `rem-mod` ×0.27, `eq-long` ×1.0. Over it, largest first: `bits-64` ×2389,
`add-exact` ×1658, `long->double` ×1069, `dbl-math` ×304, `eqeq-mixed` ×287, `dbl-boxed` ×146, `double->long` ×110,
`div-ratio` ×106, `eq-boxed` ×38.5, `add-boxed` ×36.9, `mul-unchecked` ×3.6, `quot-long` ×3.1. Every row over ×30
names an op with no rung arm (§1.2's list), read from the op table and not from a profile; `bits-64` is there because
its `bit-xor` has three operands and the rung types a bit op at two (`w5-rung-call-mt`, ops 22–28), so N.2 nests an
n-ary bit op into binary ones. `mul-unchecked` and `quot-long` have rung arms today (ops 8 and 63), so their ×3.6 and
×3.1 are the emitted sequence's, and the done bar needs that sequence itself to win. The two models side by side (10^7 trips, ms; user ns / marked ns): add-long 3 / 33 · mul-long
1 / 32 · add-dbl 6 / 33 · div-int 34 / 3,949 · eq-num 2 / 2,482 · bits 2 / 34.

**(b) The compile price.** Three measurements, all on this box.
- An edit (`t-edit`): `toolchain/fast-loop` over the dev image `57f9a2af668a8459`, 2:51:23–2:52:04 PM ET, 41.1 s wall:
  `FAST-LOOP: 30/30 right · T-edit max 665 ms · 30 under 1000 ms · 0 traps/X rows -> GREEN` (`fast-loop.txt`). The
  ledger's row is 0.556 s. The compile column alone is 22–112 ms for a defn and 375–381 ms for a `defmacro`.
- The records check on the clean tree: `bin/vs build --plan` → `stale set: 0 records in 0 files`, 52.9 s wall.
- A corpus form's harvest (`harvest-form`, 22.3 s in the ledger): **RED here, not measured.** One form of `core.vs`
  edited (`prog-h-coll-pathlast?`, `(+ i 1)` → `(+ 1 i)`), then `bin/vs build`: 10 min 16 s wall, exit 1
  (`build-harvest.txt`, `build-harvest-summary.txt`). The plan read 1 stale record in 1 file. The harvest then wrote
  all 2,840 of `core.vs`'s records under the tree's pair (`RECORDS-WRITE: units 2840 · records changed 2840 · diverged
  0`, minter `53e611a8919c290b`), and the check read every one stale: `minted by 53e611a8919c290b, unverified: no
  record of src/vs/core.vs shows it reproducing the output of the tree's builder of record fcd4192b7ff4b5b6`. The one
  rewritten record read (`vs.core/-atom?`) differs from the committed one by its minter, a dropped `span` line and
  `pos` rows that went from form-relative to file line numbers; its `fn.wasm` digest is the same. Provenance: tree
  `118cc688a505` plus that one-line edit; the first build on this box (no `.work/vs-build`, no session cache before
  it), so the wall also holds the harvest tool's compile, the records bundle and the pair's precompile. Not run a
  second time (a 10-minute job that fails the same way). The tree is restored (`git checkout`, `git clean` of
  `records/`). **Blocked for this lane:** records for a corpus edit cannot be banked from this box with `vs build`;
  a corpus edit goes on the branch as source, is checked in the dev image's session, and its records are the
  coordinator's landing's.

**(c) The census.** `toolchain/num-census.vs`, compiled once and run under `vs-aot --host` over the 711 marked `.vs`
and `.clj` sources, 2:46–2:50 PM ET (38 runs, all exit 0, 279.1 s summed): **18,303 sites** — `text` 14,139 · `bits`
1,558 · `class` 930 · `declare` 623 · `byte` 284 · `toint32` 202 · `div` 182 · `wide` 172 · `print` 139 · `eq` 28 ·
`hash` 27 · `ovf` 19 · `hint` 0. The thirteen corpus files hold 2,039 of them (`text` 688, `declare` 621, `bits` 443,
`class` 125, `toint32` 99, `wide` 29, `div` 22, `print` 11, `byte` 1); `src/vs` outside the corpus 7,899; `toolchain`
2,849; `src/java` 1,964; `src/edit` 1,150. A site is a place the two models can differ, not a place they do: the
census sizes N.3's reading, and the rows are in `docs/receipts/2026-12-11-unit-n-census/` by home. The kernel ports'
bodies are one quoted form each and are not walked (their sites are the 140 in the forms around them).

**(d) The ClojureScript layer.** ClojureScript 1.11.132 on Node answered the five names (`cljs-oracle.txt`); VS serves
none of them in a user namespace today (`imul`, `int-rotate-left`, `bit-count`: "Unable to resolve symbol"; `js-mod`
and `bit-shift-right-zero-fill` only under the CLJS dialect, analyzer.vs:20910/20914). The oracle's answers are the
rows a later step pins when it serves them; no step of this unit's done bar needs them served.

**Corrections N.0 made to this spec** (each in place, marked "N.0"):
- §2.7 `bits-64` shifts right by 1: the first draft's shift by 3 has period 32 in the row's loop and answers 0 on both
  sides, which measures nothing. `dbl-math` multiplies `(- 0.25 x)`: the first draft's `(- x 0.25)` diverges to ##Inf
  within the first trips.
- §4: `(try (vs.core/long-overflow-mode) (catch Exception _ :wrap))` does not answer `:wrap` before L1. An unresolved
  var is a RUN-TRIP at the form (exit 1), which no `catch` sees (`mode-helper-trip.txt`). So L1 must define
  `vs.core/long-overflow-mode` as a var that resolves, and the red tests that read it stay unrunnable, not red, until
  then. The scoreboard program asks `(resolve 'vs.core/long-overflow-mode)` first.
- §2.4a: the session's launch words are not the table at `boot.vs:14351-14356` (that is the `VS_U1_OFF` mask). They are
  compared inline at `boot.vs:16740-16764`; a word reaches the corpus as a kernel Var and a row
  (`(__vs-session-exec?)`). `ovfthrow` is added there.

**Found, for N.2's change list.**
- §2.1 prints `(min -0.0 0.0)` as 0.0; `f64.min` and `Math.min` answer -0.0, and `un_semantics_test.vs` wants "-0.0".
  The table's cell is the typo; N.2 corrects it with the arm.
- Today's messages, run here (`vs-today-probe.txt`): `(+ Long/MAX_VALUE 1)` "integer overflow"; `add-exact` "long
  overflow"; `(int 2147483648)` "integer overflow"; `(long 1e19)` "Value out of range for long: 1.0E19".
- `(find-ns 'vs.core)` is false on VS, so a program cannot test for the namespace; `resolve` of the var is the test.
- A `vs.`-prefixed namespace gets no Java lowering (`java-lowering?`, analyzer.vs:20142): `Math/floor` in
  `vs.tool.num-census` was "No such namespace: Math". The census tool's namespace is `num-census`.
- `vs run` of a program with requires compiles whole on every run (1 min 13 s for the census tool); a tool that runs
  many times is compiled once (`vs compile -o`) and run under `vs-aot --host`.
- `toolchain/fast-loop:32` and `toolchain/byform-link:17` set `VS="$REPO/vs"`: they assume the clone's directory is
  named `vs`. Run here through a link of that name, the loop is GREEN (above).

### N.1, 2026-12-11 (3:10 PM – 3:16 PM ET)

Receipt: `docs/receipts/2026-12-11-unit-n-vocabulary/`.

**What a marked namespace calls** (§2.3's NOT VERIFIED, read from the compiled module of a marked probe): `(count s)`
is `vs.core/prog--count--1`; `(subs s b)` and `(subs s b e)` are the kernel's `sub1` and `sub2` (`$sub_clamped`:
below 0 reads 0, past the end reads the end, begin past end swaps); `clojure.string/index-of` and `last-index-of` are
`prog--clojure-string--index-of` / `--last-index-of` and their `--3` bodies.

**Written** (`src/vs/core.vs`, after `char-last-index-of`): `byte-count`, `prog--vs-core--byte-subs--2` / `--3`,
`byte-index-of` and its `--3`, `byte-last-index-of` and its `--3`, `prog-h-byte-clamp`, the `;;@arity` row.
`byte-subs` spells the clamp over `rt-strlen` and `rt-ssub` and does not call this file's own `subs`, whose meaning
N.6 changes.

**Checked** in the dev image's session (`57f9a2af668a8459`): the eight definitions load, and their bodies answer the
marked namespace's answers on the probe's 20 cases over `"héllo"` (clamps, the swap, a slice through a character, nil for no
match, a char needle), while a user namespace's `count` and `subs` still answer 5 and "él".

**Not green yet, and why.** `un_semantics_test.vs` `byte-functions-read-bytes` calls `vs.core/byte-subs` by name at
two arities; the session does not serve a by-name call at a per-arity body (`E … vs.core/byte-subs`), the program
link does. The test turns green on the pair that lands these records.

**For the coordinator's landing:** the records of the eight definitions (this box's `vs build` does not bank them,
N.0 b), the release delta, and a `toolchain/core-set.tsv` row for each name once the compiler or the toolchain calls
it (N.4–N.6; until then they sit in the lib module, as `clojure.string/last-index-of` does today).

### N.2, 2026-12-11 (3:16 PM – 4:06 PM ET): L1's probe pair, the change list frozen

Receipt: `docs/receipts/2026-12-11-unit-n-l1/`. Branch `ts/unit-n`. **No pair was built here** (N.0 b: this box's
`vs build` banks no records), so nothing below is measured on the new emitter; what was checked, and how, is named
under "Checked here".

**Read first, from the shipped emitter's own output** (`shipped-emitter-*.txt`: the dev image's `vs.wasm.backend`
driven over each row's body):
- `+ inc *` of proven longs are the checked sequence everywhere, a loop counter under a literal bound included.
- **A defect in the shipped pair:** unary minus's overflow arm boxes the constant 0, not x, into the one-operand row
  (`w5-emit-rung-neg` passed `sargc 1`, which boxes `s0`; the operands are `(0, x)`). `(- x)` of `Long/MIN_VALUE` in a
  typed frame calls `(num-sub 0)`, which answers 0 and does not throw, and runs into the `unreachable` behind it.
  Read from the emitted form, not run. Fixed in both emitters (`sargc 3`: the row takes `s1`).
- `bits-64`: the three-operand `bit-xor` leaves the rung (`u/d3`, a scope an iteration); the same step written as two
  nested calls is typed. `eqeq-mixed`, `dbl-math`, `long->double`, `double->long`: `==`, `/`, `double` and `long` of a
  Double are row calls over boxes. `quot-long`: typed already, with `r/so` / `r/sc` around it every iteration.

**The change list** (everything the pair carries; five files).

`src/vs/kernel/wasm/program_runtime.vs` (a kernel port; `scripts/dsl-port-gate program-runtime` GREEN, 1,426,743 B):
1. Rows `num-add/2` `num-sub/2` `num-mul/2` `num-inc/1` `num-dec/1` call `n_arith` mode 2 (wrap) and `num-sub/1`
   `n_neg` mode 2. Mode 0 ("integer overflow" on `+ - *`) is deleted from `l_addsub`, `l_mul` and `n_neg`; its four
   internal callers (`n_qr`'s ratio arm, `n_mod`, `n_abs`, `rk_swap_add2`) moved to mode 2.
2. `n_icast` (`num-long` `num-int` `num-short` `num-byte`): a Long wraps to the width; a Double saturates
   (`trunc_sat`, NaN 0) and then wraps to the width; BigInt, Ratio and BigDecimal keep Clojure's range throws.
3. `n_maxmin`: two Doubles that tie answer `f64.max`'s / `f64.min`'s operand (`(min -0.0 0.0)` is -0.0). §2.1's table
   said 0.0 there, which is the boxed JVM's answer and not the instruction's; the row is corrected below. MEASURED on
   the shipped pair (`bin/vs -e`, 4:07 PM ET): `[(min -0.0 0.0) (max -0.0 0.0) (min 0.0 -0.0) (max 0.0 -0.0)]` is
   `[0.0 0.0 -0.0 -0.0]` (a tie answers the second operand); this item makes it `[-0.0 0.0 -0.0 0.0]`.

`src/vs/analyzer.vs`:
4. (The atom and the directive of this item are SUPERSEDED: "N.2 correction", below. The routing stands.)
   THE OVERFLOW MODE: `long-overflow-throw` (an atom), `ovf-directive?` / `ovf-directive!` (the form
   `(--vs-long-overflow "throw")`, read beside the dialect directive in `vs-analyze`), `ovf-throw?` (never in a `vs.`
   namespace), `num-ovf-name`. Under the mode `num-core-name` and `num-full-name` route `+ - * inc dec` to
   `vs.core/num-addx` `num-subx` `num-mulx` `num-incx` `num-decx`, in call position and as values, and
   `vs.core/long-overflow-mode` to `vs.core/long-overflow-mode--throw`.

`src/vs/core.vs`:
5. `num-foldx`, the `prog--vs-core--num-addx--0/--1/--3/--&`, `num-subx--1/--3/--&`, `num-mulx--0/--1/--3/--&`
   arities over the kernel's `/2` rows, `num-incx`, `num-decx`, `long-overflow-mode` (`:wrap`),
   `long-overflow-mode--throw` (`:throw`), two `;;@arity` rows.

`src/vs/jit_wasm.vs` and its twins in `src/vs/wasm/backend.vs`:
6. **Wrap by default.** `w5-range-safe-env?` answers true for every node whose callee is not one of the five `num-*x`
   names (`w5-ovf-checked?`), so ops 1–5 and unary minus emit the bare `i64.add` / `sub` / `mul`. T1's door asks the
   same question (`w5-emit-t1-door`, `d-t1-door`). The checked sequence, E1's window and F3r's proof stay, and serve
   the throw mode's names and the exact functions.
7. **The exact functions**, ops 70–75: `clojure.math/add-exact` … `negate-exact` and `java.lang.Math/addExact` …
   `negateExact` by their resolved names, typed for proven longs only (`w5-emit-rung-exact`, `d-rung-exact`).
8. **Unary minus's slow arm** (the defect above): `w5-emit-long-checked` / `d-long-checked` `sargc 3`.
9. **N-ary `bit-and` `bit-or` `bit-xor`**: typed at two or more operands, emitted as the left fold.
10. **THE DOUBLE EDGE**: op 76 `/` with a Double operand (`f64.div`, a long operand converted); op 77 `(double x)`
    (`f64.convert_i64_s`; the names `double` and `vs.core/num-double`); op 78 `(== a b)` as a test (`i64.eq`, or
    `f64.eq` over both as f64), with its two boolean-boxing consults (`w5-nilbool-node?`, `w6nb-call-hit?`).
11. **Casts**: `(long x)` of a rung Double is `i64.trunc_sat_f64_s` (op 32; K8's raw-then-boxed admits it);
    `vs.core/num-ulong` joins op 32 and `vs.core/num-int` op 33 (a long operand: its low 32 bits sign-extended).
12. **Purity** (`w5-sc-numeric-call?`): ops 76–78 are numeric calls; so is `rem` / `quot` / `mod` of two proven longs
    with a variable divisor (`w5-sc-div-call?`), whose one cold arm is a call that never returns. T2 kept that scope
    ("it can throw") six days before P ruled such an arm pure (THE CALL THAT NEVER RETURNS, 2026-12-08); the checked
    `+`'s overflow arm has run under an elided scope the same way since F3. This is the change with the least
    precedent in the list: if a zero divisor in a scope-free loop misbehaves on the pair, it is this line.
13. K8 (`w5-rung-boxed-op?`) admits op 76.
14. **`unchecked-multiply-int`'s typed arm** (op 34; `w5-emit-rung-int-long`, `d-rung-int-long`): `i32.mul` of the two
    operands' low words, sign-extended, and nothing else. The shipped arm tested both operands against the int range
    and, past it, called the row for its cast's throw and then `unreachable`. Item 2 makes that cast wrap, so the row
    would have returned and the frame trapped. Found on the last pass by reading every `drop` + `unreachable` site
    against items 1–2 (five in `jit_wasm.vs`: the checked sequence, this one, the zero divisor, two no-return calls).

`src/vs/core.vs`, the library's own casts:
15. `prog-h-long-cast`, called by `prog-h-int-cast` in place of `(num-long x)`. An int PARAMETER's cast (`subvec`,
    `drop` of a vector, …: `prog-h-int-cast`'s seven callers) keeps Clojure's refusal of a Double past the long range,
    which the `num-long` row gave it until item 2. The test runs only for a Double. Pinned already by
    `test/vs/pkt_b3_bodies_test.vs` `subvec-int-casts` and `test/vs/pkt_b3_fixes_test.vs`
    `drop-a-vector-past-the-int-range`, which therefore do not change answer.

Named, not changed: the kernel's MMAP operand casts (`mm_a`, `mm_v`) go through `n_icast 64`, so a Double address or
value past the long range saturates where it threw. A non-number is refused as before.

**Where this differs from §2, and why** (the sections above are marked AS BUILT where they changed):
- §2.3 / §2.4a named new operators `vs.core/checked-+` … for the throw mode's value position. Built: the kernel's
  existing `num-addx` `num-subx` `num-mulx` rows gain the other arities in core.vs and are the throw mode's operators in
  both positions. One set of names, no new operator, and the rung reads them as ops 1–5 (the same emitter).
- §2.3 routed `clojure.math/*-exact` and `Math/*Exact` in the analyzer and added `vs.core/num-intx`. Built: the rung
  reads the resolved names (as it reads `java.lang.Long/bitCount`), so an untyped operand takes the shims exactly as
  today and no shadowing rule is needed. `Math/toIntExact` is not typed (StrictMath.vs's compare and throw stands).
- §2.2 / §2.4 exported `rt-div0` `rt-lovf` `rt-iovf` for the slow arms. Built: each slow arm calls the node's own
  callee over boxed operands, as every existing slow arm does. No new kernel export, no ABI row.
- §2.2 routed `==` to a rung-visible `vs.core/num-equiv`. Built: the rung reads the bare name `==` (and `double`).
  Ops 76–78 are typed only in a frame something else made a rung frame (they are not `w5-rung-num-op?`): a frame
  whose only numeric call is `==` or `double` stays as it is, so no marked corpus frame changes class before N.6.
- **SUPERSEDED 2026-12-11 by "N.2 correction: the flag decides the mode" (below): the launch word was built, and the
  directive described in this bullet was removed before any pair was built. The bullet stands as the record of why it
  was first written the other way.**
- **§2.4a carried the mode as a session launch word, `ovfthrow`.** Built: the front writes the directive form first in
  the text it composes, the mechanism the CLJS dialect already uses (`(--vs-dialect …)`, analyzer.vs
  `dialect-directive!`). Reasons: no boot.vs change and no second kernel module in the pair; a compile reads its mode
  from the text its key is computed over; a resident session compiles programs of either mode. What it costs: a
  session that compiled a `throw` program keeps the mode until a directive says otherwise, so the guard is `ovf-throw?`
  (no `vs.` namespace is ever routed) and the front writes the directive on every `throw` compile. `un_mode_test.vs`
  `the-session-word-exists` pins `"ovfthrow"` in boot.vs: that row is restated with the front change (it pins the
  directive in analyzer.vs instead), with this paragraph as its reason. **This is the one design point changed
  against a written test; if the coordinator rules for the launch word, the cost is a boot.vs word, a kernel Var and
  a row, and the analyzer's atom read becomes that row.**
- `(vs.core/long-overflow-mode)` is a call of a one-keyword function, not a constant the emitter folds.

**Checked here.** Tier 1 GREEN on the tree. The kernel port emits and assembles. The core.vs and analyzer.vs forms
load in a dev session and answer (`session-mode-check.txt`): the folds, the five throws ("long overflow"), the
routing under and after the mode, session-compiled functions throwing on `+ inc * dec`, a `vs.` namespace never
routed. Every changed emitter form loads in a dev session, and the op table answers the new names
(`emitter-load-check.txt`). Item 15 answers in a dev session as its two tests pin (`library-cast-check.txt`; on the
dev image's old kernel, so it shows the helper's own refusal and message, not the saturating row behind it).

**Not checked, and why.** The emitter edits have not run: a form compiled by the session cannot call an image member
of four or more arguments by name (measured: "Wrong number of args (4) passed to a fn"), and every emitter form does.
The kernel rows were assembled, not executed. So the pair is the first execution of items 1–3 and 6–14.

**What the pair must show** (the commands; the board's numbers are unknown until they run):
- `bin/vs test test/xfail/type-system/un/un_semantics_test.vs`: every deftest but the ones named under "Not in this
  list". The throw mode before the front change: a program whose first form is `(--vs-long-overflow "throw")`.
- `bin/vs bench test/perf/scoreboard/num_rows.clj`: the rows whose emitted form changes are `add-long` `mul-long`
  `rem-mod` (bare ops), `add-exact` (the checked sequence in place of three shim frames), `bits-64` (typed),
  `eqeq-mixed` `dbl-math` `long->double` `double->long` (typed, no box, no scope), `quot-long` (no scope).
  `mul-unchecked` (×3.6) is already the bare `i64.mul`; nothing here changes it and its cause is not known.
- The tests of §3 N.2 item 4 change answers on this pair (the old throw "integer overflow" is gone); they are restated
  on this branch before the landing, not before the probe.
- A record compiled by the old emitter must not link against the new kernel: its checked sequence calls a row that
  now returns, then `unreachable`. Every cache is keyed by the builder, so this needs nothing but is named.

**Not in this list** (§3 N.2's list minus the above; each is unwritten, not staged):
- The guarded unbox for untyped operands: `add-boxed` ×36.9, `dbl-boxed` ×146, `eq-boxed` ×38.5 do not move on this
  pair. T1's door unboxes a Long in i32 and leaves the loop for anything else; the rows' longs are past i32 and their
  doubles are FLOAT64 blocks. It is an extension of T1's two-copy loop, and it is not something to write without a
  pair to run it on.
- `/` of two longs and the kernel's small-Ratio path: `div-ratio` ×106 does not move.
- `=` of a long and a Double as the constant, `short` `byte` `abs` `bit-set/clear/flip/test`, `unchecked-*-int`,
  `+'`, Double `max` / `min`, `quot` / `rem` of Doubles as typed arms: each still answers through its row, correctly.
- The front's `--long-overflow` option, its keys, the record's `overflow throw` line and tier 3's second run
  ([packs]: after this pair, as §3 item 5 sequences it), the restated tests (item 4) and docs/semantics.md (item 6).

So this pair is not the whole of L1: a second pair carries the guarded unbox and the long `/`, written against this
one. That is two builds where §3 planned one; the reason is named above (the first cannot be run here before it is
built), and it is charged to this lane.

### N.2 item 4, 2026-12-11 (4:07 PM – 4:21 PM ET): the tests whose answers the table changes, restated

27 test files, no new file, none skipped or weakened: each restated row pins BOTH modes (the wrapped long under
`:wrap`, "long overflow" under `:throw`, chosen by `(vs.core/long-overflow-mode)`), or the cast's new answer, with a
comment naming this unit, the ruling of 2026-12-11 and what the row pinned before. Where a row existed to hold the
checked sequence's slow arm (`rung_checked_multiply_test.vs`, `rung_range_test.vs`), an exact twin over
`java.lang.Math/multiplyExact` / `addExact` / … is added beside it, so the arm is still exercised in both modes.
**None of them has run**: `vs.core/long-overflow-mode` does not resolve on the shipped pair, so they are red there by
construction and are read on L1's pair. Every file is bracket-balanced (checked); the generated rows' wrapped values
were computed and re-checked against two's-complement arithmetic.

**Answers that changed** (before: `ArithmeticException` "integer overflow" in every program, unless said):
- D1, `+ - * inc dec` past the long range (the wrapped value by default, "long overflow" under the mode):
  `t1_raw_carry_test` (4 rows), `jit_long_rung_test` (9), `jit_long_rung_param_test` (6), `rung_checked_multiply_test`
  (44, plus 39 exact twins), `rung_range_test` (15, plus 6 exact twins), `pkt_a2_numbers_test` (4),
  `numerics_strings_test`, `numerics_strings_bench` (a user `+`; `vs.core/num-add` written directly wraps in both
  modes), `jit_perf_gate_test`, `core_census_renames_test`, `ns_marker_clojure_prefix_test`,
  `ns_marker_js_prefix_test`, `rung_door_long_test` (2), `rung_demote_split_test`, `rung_undemote_test`,
  `seq_fold_test` (2), `c9_long_loop_test`, `vec_cursor_test`, `auto_par_scan_test` (`reduce +`), `fold_par_test`
  (`[1 MAX -1]` folds to MAX under wrap), `collate_compiler_wat_test`, `pscr_agg_test` (2: the fused sum),
  `l07_c1_stmt_swap_known_fn_test` (`(swap! b + 1)` at MAX stores MIN; under the mode it throws and the atom keeps
  MAX).
- D3, `(long 1e30)` saturates: `rung_door_long_test` (`(door-sum [1e30 0] 1)` is `Long/MAX_VALUE`; before: "Value out
  of range for long").
- D4, `int` wraps a long and saturates a Double: `pkt_a2_numbers_test` (`(int 2147483648)` -2147483648, `(int 2.5e9)`
  2147483647), `fin_u7_arrays_test` (`aset-int` of 3000000000 stores -1294967296),
  `test/xfail/eve-migration/calls/cross_ns_inline_test` (`(unchecked-multiply-int 0x1ffffffff 2)` is -2).
- D5, `short` / `byte` wrap: `pkt_a2_numbers_test` (`(byte 128)` -128), `pkt_b3_bodies_test` `short-cast` (-32768.5 →
  -32768, 32767.5 → 32767, NaN → 0, 15000000.5 → -7744, 32768 → -32768, -32769 → 32767; before: "Value out of range
  for short"), `fin_u7_arrays_test` (`aset-byte` of 300 stores 44).
- `un_mode_test.vs` `the-session-word-exists` is restated as `the-mode-reaches-the-compiler-in-its-text` (the
  directive in analyzer.vs and in the front's compose): the design point named under "Where this differs", still the
  coordinator's to rule.

**Read and left as they are** (their answers do not change): `pkt_b3_bodies_test` `subvec-int-casts` and
`pkt_b3_fixes_test` (an int PARAMETER's refusal, item 15), `pkt_a6a_math_test` `exact-family` (the exact functions
throw "long overflow" in both modes; `toIntExact` "integer overflow"), `door_tuple_test` (a BigInt at `^long`).

**Not restated, named:** `test/xfail/jit-backend/probe-long-rung.sh` and `probe-long-rung-param.sh` pin "integer
overflow" in their overflow sections (4 lines). They are bash probes outside every suite; their rows are the two
`.vs` tests above. No bash is edited or added; they read red on the pair until they are removed with the rest.

**Found while restating** (none is in pair 1; each is charged to pair 2 or to the table):
1. **The fused aggregation's table merge traps on a long overflow, in both modes, today.** macros.vs's recognizer
   maps a `+` combiner to PSCR byte 1 ("checked +"). The row step (`pscr_merge_staged_chk`) answers 1 on overflow and
   the fold falls back to the generic step, which is right in both modes and slow at that row. The table-merge path
   (`pscr_merge_staged` → `pscr_combine` op 1, program_runtime.vs) is `unreachable` on overflow. Read, not run. Pair
   2: the recognizer picks byte 3 (the wrapping combiner, `unchecked-add`'s today) for `+` / `inc` / `dec` under
   wrap, and the merge's overflow arm deopts instead of trapping under throw. macros.vs cannot read the analyzer's
   atom today; the mode has to be readable from there.
   **CORRECTION, 2026-12-11 (pair 2's entry, "Checked here"): the headline is wrong.** No recognised site reaches the
   table's merge: `-agg-admit` (macros.vs) answers `:p2-unwired` for every site that is not P1, so a merge is never
   lowered and `absorb!` has no caller. What discriminated it: the merge's overflow run on the shipped pair answered
   the catchable "integer overflow" (the generic merge's), and `VS_F5_TRACE=1 bin/vs compile` over the same shapes
   names `add-row tier 1` alone. "Read, not run" was the tell. The arm is real only for a call of the row by name.
2. **`unchecked-*-int`'s operand casts now wrap** (the JVM throws on an operand past the int range). It follows from
   D4 and is written into §2.1 D4 with this entry.
3. **`aset-int` / `aset-short` / `aset-byte` follow the cast** (clojure.core defines them over `(int val)` …), while
   an int parameter of `subvec` / `drop` / `nth` keeps Clojure's refusal (no cast is written there). §2.1 D4 / D5.
4. **The exact functions take the general overflow test, not E1's literal window** (`w5-emit-rung-exact` passes no
   literal operand), so the window serves only the throw mode's `num-*x` names. Correct either way; a speed row for
   pair 2 if `add-exact` with a literal operand reads over the JVM.

### N.2 items 5 and 6, 2026-12-11 (4:22 PM – 4:58 PM ET): the front's `--long-overflow` option [packs], and docs/semantics.md

**SUPERSEDED IN PART (2026-12-11, "N.2 correction", below):** wherever this section says the front writes a directive
form (items 5, 6 and 8, the `harvest-requests` sentence, and "a throw compile always has a prelude"), read the launch
word `ovfthrow` instead: the front writes no form, and the analyzer refuses one. The option's parse, the children's
words, the keys and the record's line stand as written.

Seven front sources change (`src/vs/main/front.sources` rows: they land with their packs, after L1's pair, as §3 item 5
sequences it), the board, two docs and one test. No bash, no Python. The pair's five files are untouched: pair 1 is
still built from `72b1ce67a`.

**The change list.**

`src/vs/main.vs` — the option, parsed on every verb that compiles a user program:
1. `overflow-spec` (`[nil "--long-overflow MODE" …]`) and `overflow-refusal` (a word that is neither `wrap` nor `throw`
   exits 2, naming it). On `compile-specs`, `test-specs`, the run / eval arm (`split-file-args`: before the file, as
   `--max-threads`), `-e`'s parse (after the form) and `bench` (checked before the board compiles). The plan carries
   `:long-overflow` only when the option was given, so every default plan is the map it was.
2. `vs test --rebank --long-overflow throw` is refused: the receipt is the default mode's suite.
3. The front's own children take the mode as a word of their command line: a sixth word of `--test-one`, a second of
   `--compile-windowed` / `--compile-core` (`throw`, absent for the default).

`src/vs/main/help.vs`: `vs compile`'s block and the closing lines name the option (the two blocks `main_test.vs`
already lists as the front's own; every other block stays the frozen leg's, byte for byte).

`src/vs/main/run.vs`:
4. `with-overflow`: the parsed word becomes the context's `:long-overflow "throw"` (absent for `wrap`), on `:compile`
   `:run` `:eval` `:eval-form` `:test` `:test-one` `:compile-windowed`.
5. THE INCREMENTAL RUN: the mode joins the records tree's key (`long-overflow throw` in the hashed text; nothing for
   the default); the harvest session is put in the mode by an `eval` of the directive before the file, its records are
   written with `--overflow=throw`, and the split reads the tree for its mode.

`src/vs/main/build.vs`:
6. `ovf-directive`: `(--vs-long-overflow "throw") ` for a throw context, `""` otherwise. `compose` writes it in front
   of the library part (after a served stream's shapes, which the join drops by count), or as the first piece of the
   program's own tail when there is no library part; a throw compile always has a prelude. It ends with a space, not
   a newline, so no prelude line moves and `pre.map` needs no row (a directive-only prelude gets its `<prelude>` row).
7. `compile-file*`: `:long-overflow "throw"` joins the flags `compile-cache-key` hashes, from the verb's option or the
   context; absent for the default.
8. `lib-stream-dir`: `ovf=throw` joins the keyed text (nothing for the default: every stream minted before keeps its
   key). `lib-stream`: a served stream's prelude gets the directive again, after the shapes.
9. `vs-tool-src`: a toolchain program is compiled in the default mode whatever the run's.

`src/vs/main/test.vs`: the mode goes to the child fronts as their word (item 3); a throw run's summary line ends
` long-overflow=throw`; a throw run has no legs (they run their own commands in the default mode).

`src/vs/toolchain/session.vs`: `read-record-header` reads a record's `overflow` line; `partition-set` takes the mode as
a sixth argument (`"wrap"` for the five-argument call) and a record of the other mode is stale; `harvest-requests`
takes leading `eval` texts (none for the one-argument call). One more kernel search a record in `collect`
(`lines-starting` for `overflow `): its cost on the corpus's ~30k records is not measured here; the land step's
speed gate reads it.

`src/vs/toolchain/records.vs`: `write` takes `--overflow=throw` and `record-text` writes the line `overflow throw`
before the layout line. A default record has no such line and is byte for byte what it was.

`test/perf/scoreboard/scoreboard.vs` (the board; not a front source): `--long-overflow throw` runs every VS process
as `vs run --long-overflow throw <file> <n>`, and the receipt's VS line shows the command.

`docs/semantics.md`: a section "Numbers: the wasm instruction's answer, then Clojure's" — the rule, D1–D6 with their
forms, the Clojure layer, and the overflow mode (its verbs, its reach, its keys, `(vs.core/long-overflow-mode)`, the
other answer by name). The model section's "a long that overflows by throwing" is restated.
`docs/maintenance.md`: tier 3's second run of the suite (`bin/vs test --long-overflow throw -j 3`).
`docs/build.md`: one paragraph, the option on `vs compile` and what it keys.

**Where this differs from §3 item 5 and §2.4a, and why.**
- **No leg in `scripts/tier3`.** The file is bash and no bash is added (CLAUDE.md; John, 2026-11-23 and 2026-12-08).
  The second run is the command docs/maintenance.md names, read by its own summary line. `un_mode_test.vs`
  `the-suite-runs-under-both-modes` pinned the bash file; it is restated to pin the documented command, the summary's
  mode word and the `--rebank` refusal, with this reason.
- **The compile cache's default key is not "what it was"**: it never is across a front change (`launcher-id` hashes the
  front's sources into it). What holds: a default compile's flags, prelude, library-stream key and records-tree key
  gain nothing, so nothing of the default mode is re-keyed by the mode's existence.
- §2.4a's launch word is the directive form (N.2, above); the front's part of that design is item 6.

**Not in this list:** THE -e ENTRY and the snapshot (aot/vs.c) need nothing — `eval_slot` answers -1 for any word after
the form but `-q`, read again here (vs.c:798-808), so `vs -e '<form>' --long-overflow throw` is always the front's.

**Checked here** (this box, the shipped pair `53e611a8919c290b` under the edited front; the front rebuilt itself from
the seven sources twice, rc 0, 314 s and 178 s):
- The refusals, each exit 2 with its line: `vs compile --long-overflow bogus p.vs` ("compile: --long-overflow is wrap
  or throw, not 'bogus'"), `vs run --long-overflow` ("needs a mode (wrap or throw)"), `vs run --long-overflow sideways
  p.vs`, `vs -e '(+ 1 2 3)' --long-overflow sideways`, `vs bench --long-overflow sideways`, and `vs test --rebank
  --long-overflow throw` ("test: --rebank banks the default mode's suite — not with --long-overflow throw").
- The default is what it was: `vs run p.vs` and `vs run --long-overflow wrap p.vs` print `42 42`; `vs -e '(+ 1 2 3)'`
  prints 6.
- The directive reaches the compiler's text: `vs run --long-overflow throw ovf.vs` exits 1 with "Unable to resolve
  symbol: --vs-long-overflow in this context" — the shipped compiler predates the directive, so the throw mode fails
  loudly here and nowhere runs as the default by accident.
- `VS_TEST_DIR=<abs>/test/xfail/type-system/un bin/vs test -v un_rows_test un_mode_test`: `un_mode_test.vs` 18 passed,
  0 failed; `un_rows_test.vs` 41 passed, 0 failed (`VS-TEST: files=2 pass=2 fail=0 walled=0`, 50 s). These are the two
  files' text pins — the option's words in main.vs / help.vs / test.vs, docs/maintenance.md's command, the board's
  rows; their rows that run arithmetic are the 27 restated in item 4, which need L1's pair.
- `bin/vs run test/xfail/type-system/un/un_rows_test.vs` answers a session compile `E 7 0 5 0 0 0 report-pass!`, rc 1,
  where the suite runner passes the same file: the file is a suite file (it needs the runner's `report-pass!`), not a
  program. No defect of the option.

**Not checked here:** the throw mode end to end (a throw compile's answers, its records, its library stream, the
incremental run's tree per mode, the suite under `--long-overflow throw`) — every one needs a compiler that reads the
directive, which is L1's pair. The seven front sources need their packs and a front seed of the landing commit
(`toolchain/engine-prebuilt/check-pin.sh`); none is built here.

**Found, not this unit's:** `bin/vs test test/vs/main_test.vs` answers `WALLED(run: form 1418
vs.main.read/core-publics)` on this branch and, by reading, at main `118cc688a50`: `test/vs/main_test.vs:424,426` call
`rd/core-publics`, which no source defines at either commit (`git grep core-publics` finds only docs/cohost-in-vs).
With those two rows cut from a scratch copy the file answers 275 passed, 5 failed, the five in code this branch does
not touch: the front-only help set lacks `vs bench` (help.vs:51 has the block), the chain of `/src/vs/host.vs`
(`c/lib-chain`), and three `c/default-libs` rows. Attribution is by reading: the base front was not rebuilt to run it
(two more rebuilds, 178–314 s each as measured above). §8 carries the line for the coordinator.

### N.2 pair 2, 2026-12-11 (finished 6:01 PM ET; begun beside items 5 and 6, start not clocked): the doors, the table's add by mode, the long division — written, NOT BUILT

Four files on top of pair 1 (`72b1ce67a`), cumulative: a pair built from this commit carries pair 1's five files and
these. `src/vs/macros.vs` is the one file pair 1 did not touch. **Nothing here has run**: this box builds no pair (N.0
b), so the emitter, macro and kernel edits below are read, balanced and loaded in a dev session ("Checked here"), and
the kernel port assembled; their first execution is the coordinator's pair. Pair 1's own "Not in this list" said the
guarded unbox "is not something to write without a pair to run it on": it is written here against pair 1 so that one
build can carry both (rule 22), and that sentence is the risk it carries — if pair 1 is already building, read pair 1
first and build this second.

**What it is for** (the rows pair 1 does not move; N.0's numbers, pair `53e611a8919c290b`, ns an operation, VS / JVM):
`add-boxed` 331 / 9.0, `dbl-boxed` 650 / 4.5, `eq-boxed` 404 / 10.5, `div-ratio` 1,770 / 16.6. And the fold table's
`+`, which is the kernel's checked add in both modes today: once a long `+` wraps by default, a row whose sum wraps
would leave the table for the generic step — the same answer, off the fast path for the rest of the chunk.

**The change list.**

`src/vs/jit_wasm.vs`, each with its twin in `src/vs/wasm/backend.vs`:
1. **The number boxes read in place.** `w5-emit-lngbox-test` / `d-lngbox-test`: an i32 that is not a Long in i32 is a
   Long the door reads without a call — inside the slab, the FLOAT64 key, and the LONG mark, or no `UPA2` mark and a
   double in [-2^53, 2^53) that is integral and not -0.0. `w5-emit-f64box-test` / `d-f64box-test`: a FLOAT64 block that
   is not a BIGF, whose double @+16 is its `(double x)`. The words are the ones the tower's `$nkind` / `$lng_v` read; no
   tag, no layout change. The Long test is narrower than the tower's (an unmarked integral double from 2^53 to 2^63 is
   a Long there): a miss takes the row.
2. **THE DOUBLE DOOR.** Typing: `w5-rung-dd-fold-mt` (called by `w5-rung-fold-mt` after T1's door) — a `+ - *` fold
   whose accumulator is already a rung Double takes an operand the rung does not class; the first operand may be the
   unclassed one when the second is a Double; a long accumulator meeting one stays unclassed. `w5-rung-call-mt` op 76:
   a Double `/` takes one unclassed operand. Emission: `w5-emit-rung-dbl-door` / `d-rung-dbl-door` from
   `w5-emit-fold-step`, `w5-emit-rung-fold`, `w5-emit-rung-ddiv` (`d-rung-fold`, `d-rung-ddiv`): the operand boxed
   into the derived i32 scratch; a Long in i32 unboxed and converted; else, unless the FLOAT64 block is read in place,
   `vs.core/num-double` by name over the box; then the double @+16.
3. **T1's door reads a boxed Long.** `w5-emit-t1-door` / `d-t1-door`: between the Long-in-i32 arm and the bail, a Long
   box read in place (item 1) feeds the carry, so a vector of Longs past the int range stays in the rung copy.
4. **THE EQ DOOR.** `w5-rung-test?` ops 15 / 16 admit `=` / `not=` of a rung long and an unclassed operand, either
   order. `w5-emit-rung-eq-door` / `d-rung-eq-door` (from `w5-emit-rung-cmp` / `d-rung-cmp`): both operands evaluated
   in their order, then set; a Long in i32 or a Long box read in place compared as an i64; anything else the node's own
   row over the two boxes in operand order, read through `u.tr`.
5. **The scope is kept.** `w5-sc-door-call?`: a call typed through THE DOUBLE DOOR or THE EQ DOOR is not pure for the
   iteration-scope proof (`w5-sc-pure?`), because the door's other arm is a row call over boxes (a BigInt's double, the
   `=` row's boxed long) and an elided scope would log one block an iteration into the enclosing scope. The iteration
   keeps the scope it had before the call was typed. `w5-why-impure` names it `door:<callee>`. T1's door is not this
   (its other arm leaves the loop).

One rule over items 2 and 4: **a door's operand is a box** (`w5-door-operand?`, asked by `w5-rung-dd-fold-mt`,
`w5-rung-call-mt` op 76 and `w5-rung-test?` ops 15 / 16). A door is admitted for an operand the rung does not class
AND the walk types a slab offset (`w5-value-mt` answers `w6-mt-host`). A raw scalar the walk typed itself — a test's
boolean, a count — keeps the path it had at `433bd7cf3`. The first draft admitted on the rung's verdict alone; such an
operand would reach the door's `w5-emit-as-boxed` raw, which gaps the frame where no boxer is in reach (`w5-coerce`'s
0x7f → offset arms need the uni flag or the host-call ABI). That is read from the source, not measured.
`un_doors_test.vs` `a-doors-operand-is-a-box` pins seven raw rows; they pass on the shipped pair and must after.

`src/vs/macros.vs`:
6. **The table's `+` follows the site's mode.** `-agg-wrap-ops`, `-agg-mode-word`, `-agg-open-call`: a field the
   recognizer read as `+` / `inc` / `dec` is the kernel's checked add (byte 1) under the throw mode and its wrapping
   add (byte 3) by default; the two packed words are chosen where the table opens, by `(= (vs.core/long-overflow-mode)
   :throw)`, which the analyzer answers for the site's namespace. A table with no `+` field expands as it did.

`src/vs/kernel/wasm/program_runtime.vs` (a kernel port):
7. `pscr_combine` op 1: an overflow raises ArithmeticException "long overflow" (`nr_lovf`, the `num-addx` rows' own)
   in place of `unreachable`. The arm is `absorb!`'s (its second pass, `pscr_merge_staged`; the step rows test the
   overflow first and deopt). No recognised site calls `absorb!` today — `-agg-admit` answers `:p2-unwired`, and the
   `__aggmerge` it would expand to names two rows the kernel does not export (`promote`, `deopt`) — so the arm is
   reached by a call of the row by name, and there it is MEASURED ("Checked here"): the instance ends inside a `try`.
   It is in this pair because item 8 re-encodes the file anyway and the throw mode's byte has to throw wherever it is
   read; it is no program's bug today.
8. `n_div`, two longs: an exact quotient answers the Long before the gcd (`rem` then `div`; zero and
   `Long/MIN_VALUE` are handled above it); any other quotient is `rat_small` — the reduced Ratio written in one block,
   in the layout the reader's ratio literal writes (`$ratl`), where `rat_make` over two `bign_of_i64` blocks made three
   blocks and ran the BigInt reduction for two longs already reduced. An operand `Long/MIN_VALUE` keeps `rat_make`.

**Answers that change.** None by design in a program's own unmarked code: a door hands the row whatever it does not
read in place, and under the default mode the table's wrapping add is the answer the generic step's `+` gives (item
6 changes where an overflowing row is summed, not its sum). Two edges, named:
- A namespace still carrying `{:vs/lang true}` answers `:wrap` to the mode query, so its table's sum past the long
  range wraps where tier 1 deopted to the marked `+`'s double. Tier 2's inline store was already `lngv` of that
  double. The marker leaves in N.6.
- THE DOUBLE DOOR raises a non-number's exception from `num-double`'s row, not the op's: both call `nr_notnum x`
  (read: `n_dbl`, `ncat2`), so the class and message are one; `un_doors_test.vs` pins the equality.
Everything else is the row's answer by construction: a door's in-place arms read a Long or a Double, and every other
operand is handed to the row. `test/xfail/type-system/un/un_doors_test.vs` holds that, shape by shape against the
function-value form, with the JVM's numbers beside it.

**New red tests** (`test/xfail/type-system/un/`): `un_doors_test.vs` (the three doors over a Long in and past the int
range, past 2^53, the ends, 3.0, -0.0, NaN, a BigInt, a Ratio, a BigDecimal, nil and non-numbers; the long division's
quotients, Ratios, signs, hashes and the zero) and `un_table_mode_test.vs` (the table's step and the merge of two
chunks overflowing under each mode, the next fold clean). The first also holds seven rows whose operand is a raw
scalar (`a-doors-operand-is-a-box`), which no door may take. The second is red for pair 1's reasons (the mode query, the
wrapping `+`); for pair 2 it is the pin that item 6 moves no answer, and its merge rows run the generic merge, since
no merge is lowered.

**Checked here** (pair `53e611a8919c290b` and its dev image; the logs are on the box under `.work/n2/`, not tracked).
- Brackets balance in the four sources and the three tests. Tier 1 GREEN on the tree (`scripts/check-tier1`,
  `check-dsl-backend-reuse` among it).
- The kernel port emits and assembles: `scripts/dsl-port-gate program-runtime` → `DSL-PORT program-runtime EMITTED
  1426887 B … exports=1360 declared=903 … defns=3251/3251 … DSL-PORT: 1/1 emitted` (pair 1: 1,426,743 B, 3,250).
- All 25 changed emitter forms and twins load in one dev session, each compiled by the image's own compiler, each
  framed and encoded by the UNI frame with no gap (`VS_UNI_FRAME=why`: `frame` → `framed` → `encoded` for every root,
  no `UNI-GAP`). The order matters and is the one a load check needs: the new emission forms and twins, the scope
  forms, the typing forms last, so no form is compiled by a compiler already running half of this list.
- The typing forms then run in the session's compiler. A trace line in `w5-door-operand?` shows every operand it was
  asked about classed -1 by the rung and typed 0xF0 by the walk (an IRLocal, an IRCall); a trace line in `d-rung-cmp`
  shows `(= x 5)` of a boxed x arriving as op 15 with classes -1 and 0xF2, which is the eq door's case.
- The three macro forms load and expand: `-agg-wrap-ops` turns each byte 1 into 3; `-agg-mode-word` is `(if
  (clojure.core/= (vs.core/long-overflow-mode) :throw) 16908544 50463488)` for word 0 and 0 for word 1;
  `-agg-open-call` carries that `if` for a table with a `+` field and the plain word 512 for one without.
- The new tests on the shipped pair, in a scratch copy with `mode` fixed `:wrap` (as written both are WALLED there:
  the pair has no `vs.core/long-overflow-mode`): `un_doors_test.vs` 768 passed, 2 failed — the two long-feed
  overflow rows, "integer overflow" from the shipped pair's throwing `+`, which pair 1 turns;
  `un_table_mode_test.vs` 5 passed, 3 failed — the step's, the four-wrap and the merge's sums, the same message.
- Item 7's arm, by name: a scratch program calling `vs.ThreadUnsafePscr/absorb!` with the checked word over a sum past
  the long range ends the instance inside a `try` (`wasm trap: wasm 'unreachable' instruction executed`, rc 134); with
  the wrapping word it answers the wrapped sum.

**CORRECTION (2026-12-11): what the session probes did and did not show.** Two things were written down while this
pair was checked and neither stands; both are re-derived here so nobody works them as defects.
- "The doors' emitted code ran in a session and answered right." It did not run. A form the session compiles cannot
  call these four-argument members of the image by name: `(d-emit-as-boxed nil nil nil host-type)`, `(d-emit-rung
  nil nil nil 0xF2)` and `(d-coerce nil 7 0x7f 0x7f)` each answer "Wrong number of args (4) passed to a fn", the last
  also through `apply` and as a function value. One- and three-argument backend members answer, and so do
  `vs.compiler-utils/dsl-list4` and `dsl-list6` with four and six arguments, so pair 1's sentence ("an image member
  of four or more arguments") is too wide as written; the cause is not known. A step log in a reloaded
  `d-rung-eq-door` stops at its first such call. The probes' right answers came from frames that took no door.
- "The load check found a defect: a function reading `(ir-type-key node)` compiles to a stub that throws its own
  name." That was the session's state, not this pair's code. The image's `d-rung-test` holds the old `d-rung-cmp`
  inlined; with the new typing forms live that old body is handed `(= x L)` of an unclassed x and emits `wasm/>=`
  over two types (`UNI-GAP vs.wasm.encode: wasm/>=: operand types disagree`), and with the twins' callers reloaded
  as well the walk stops at the four-argument call instead. Either way the UNI frame gaps and the function is a
  stub. A build compiles every form together, so neither state exists there. The discriminators: the `UNI-GAP` line;
  no trace line from the reloaded `d-rung-cmp` until its callers were reloaded; the step log.
- A session's `in-ns` does not carry `{:vs/lang true}`: a form evaluated in `vs.jit-wasm` is compiled as unmarked
  code, its `=` the `vs.core/num-equals` row. That is why the emitter's own `(= tn …)` met a door in the session; in a
  build the corpus is marked until N.6 and its `=` is not that row.
The rule "a door's operand is a box" was written during that chase. It is kept for the reason given under the change
list, which does not rest on the retracted reading.

**Not checked, and why.** No door's emitted code has run, from either emitter: this box builds no pair (N.0 b) and a
session cannot execute a reloaded emission form (the CORRECTION above). The kernel rows (`rat_small`, `n_div`'s
exact arm, `pscr_combine` op 1) are assembled, not executed. The macro edit has not expanded inside a build. The pair
is the first execution of items 1–8, and the first place the two emitters' forms for a door can be compared
(`toolchain/dsl-backend-parity`).

**What the pair must show** (the commands):
- `bin/vs test test/xfail/type-system/un/un_doors_test.vs` and `… un_table_mode_test.vs`, each also with
  `--long-overflow throw`; `bin/vs test test/vs/pscr_agg_test.vs` (its overflow rows were restated in item 4).
- `bin/vs bench test/perf/scoreboard/num_rows.clj`: `add-boxed`, `dbl-boxed`, `eq-boxed`, `div-ratio` are the rows
  whose emitted form or row changes. **Expected, with its basis:** the three boxed rows lose their per-trip row call
  over two boxes and, for `add-boxed`, the fall to the boxed loop copy; what stays in each trip is the `nth` row call
  and the iteration scope it forces. A scope alone was measured at 25.2–25.8 ns an iteration (jit_wasm.vs, THE ARM
  THAT NEVER RUNS, pair `6ef27a1a`, char-scan), which is above the JVM's 9.0 / 4.5 / 10.5. So these three rows are
  expected to fall and NOT to reach the bar on this pair; by how much is unknown until the board runs. The next cut is
  `nth` of a vector at a long index read inline, with the scope's proof — it is not in this pair, and it should be
  sized from this pair's numbers.
- `div-ratio`: the row makes a Ratio two trips in three. After item 8 that is one block and two decimal writes in
  place of three blocks and a BigInt reduction; the number is unknown until it runs, and it is not expected to reach
  16.6 ns. See the blocker below.

**Blocked: `div-ratio` at or under the JVM.** A Ratio is a block of decimal text (`[-]digits NUL digits`), the
representation every reader of it shares (`=`, `hash`, the printer, the tower's arithmetic). The JVM's is two
BigIntegers. Reaching 16.6 ns needs either a second, binary representation of a small Ratio — a persistent layout
change, which the ruling excludes ("no tagged word, no persistent layout change") — or a compiler arm that answers
`(integer? (/ a b))` without making the Ratio, which serves the benchmark's spelling and no program's. Neither is
written. Recommendation: keep the text Ratio, take item 8's gain, and report `div-ratio` as the one number row above
the JVM with its measured gap — or John rules that a small Ratio may have a binary form.

**Ruled (the coordinator, 2026-12-11 ~6:20 PM ET): `div-ratio` keeps the text Ratio.** No persistent layout change
(PLAN §3a). This pair's gain is banked and the gap reported. `add-boxed`, `dbl-boxed`, `eq-boxed`: the measured gap is
reported with its named cause, the `nth` call and its iteration scope.

### N.2 correction, 2026-12-11 (6:24 PM – 6:45 PM ET): the flag decides the mode, never program text; ONE pair, its change list frozen

**The correction (the coordinator, ~6:20 PM ET, on John's ruling of a compile-time flag).** As written in pair 1, the
analyzer obeyed `(--vs-long-overflow "throw")` wherever it met the form, so any source file could compile itself in
throw mode: a per-file semantics marker, the shape of `{:vs/lang true}`. Three ways were offered: (a) honor the form
only as the first form of the text the front composes, an error anywhere else; (b) the mode in every compiled
definition's key, the session's per-definition cache included, with no session-wide atom standing in for a key; (c)
if (a) and (b) are not airtight through the directive, the spec's launch word.

**Chosen: (c), the launch word `ovfthrow`. Why (a) and (b) are not airtight through a directive** (read in the
sources, 6:24–6:40 PM ET; nothing here was run):
- *Position proves nothing.* A default compile has no composed text in front of the user's file (`compose`: no
  prelude without libraries, data or shapes), so the user's first form IS the first form of the text, and a file that
  begins with the directive would be obeyed. The other drivers of the compiler hand it raw text with no front in
  between: the session's `eval` and `load` requests (THE INCREMENTAL RUN's harvest, `vs build`'s harvest, the dev
  loop), and the `-e` evaluator. The analyzer cannot tell the front's form from a program's.
- *The session's cache is keyed in boot.vs.* `ses_key` / `ses_hit` serve a definition by its source bytes and its
  dependencies' generations. To key it by a mode an atom in the analyzer holds, boot.vs must be told the mode — so the
  reason pair 1 gave for the directive (no boot.vs change) is gone either way.
- With the word, both hold by construction: the mode is read from the command line once, before the first form, and
  nothing a program or a request says can move it; one process has one mode, so every entry of its cache is of that
  mode, and a second mode is a second process.

**The change list of the correction** (added to pair 1's and pair 2's; nothing of theirs is withdrawn but the
directive).

`src/vs/kernel/wasm/boot.vs` (a kernel port; the pair's second):
1. `ovf_word_p [stg]`: is `ovfthrow` a word of the command line before its last element. `ovf_mark`: the Var
   `01 "ovf"` set to 1 (`vars/vr-set`, a content-keyed name leaf, as `ses_exm`'s). Called in two places, each right
   after `boot-init` and before a form is read: the `session` verb (every word of `session [units] [exec] [lazy]
   [macros] [library] …` may sit beside it) and the `compile` verb (`compile [pair w<S>:<C>] ovfthrow [link <t>]
   [test <pre>] <file>`). No other verb compiles a program's text; `pairlink` links records.

`src/vs/kernel/wasm/program_runtime.vs` (pair 1's port, one row more):
2. `ovf_throwq`, exported `prog:__vs-long-overflow-throw?`: true when the Var is set. A registry read, no mint.

`src/vs/analyzer.vs`:
3. `ovf-throw?` asks the row (never for a `vs.` namespace; the namespace test is first, so the corpus's own compile
   never calls it). The atom `long-overflow-throw` and `ovf-directive!` are deleted: the analyzer holds no mode.
4. `(--vs-long-overflow …)` is a compile error wherever `vs-analyze` meets it (`ovf-refuse!`): "--vs-long-overflow is
   not a form of the language: the overflow mode is the command line's option --long-overflow wrap|throw (of vs run,
   eval, -e, compile, test and bench), never a program's text".

The front [packs] (`src/vs/main/build.vs`, `run.vs`, `test.vs`; `src/vs/toolchain/session.vs`):
5. `ovf-directive` is gone; `ovf-words` answers `["ovfthrow"]` for a throw context and `[]` otherwise, and is spliced
   into every builder command line that compiles a program: THE SESSION's (`session lazy macros ovfthrow <stem>.vs`,
   which THE INCREMENTAL RUN's compile also is), a window's (`compile pair w<S>:<C> ovfthrow …`), the whole compile's
   (`compile ovfthrow link …`), the test verb's own compile, and the harvest session of THE INCREMENTAL RUN (`session
   macros library ovfthrow session.vs`). `compose` writes nothing for the mode: a throw compile's composed text and
   prelude are the default's, byte for byte. `lib-stream` no longer re-adds a form to a served prelude.
6. The keys are what they were: `compile-file*`'s flags (`:long-overflow "throw"`), `lib-stream-dir`'s `ovf=throw`,
   the records tree's key and each record's `overflow throw` line, `partition-set`'s mode. The composed prelude no
   longer differs by mode, so the compile cache's key differs by the flags alone.
7. `ses/harvest-requests` is main's again (its `pre` argument carried only the directive).

`docs/semantics.md`: "It is the command line's, and nothing else's", in place of the sentence that named the form.

**New red tests** (`test/xfail/type-system/un/`):
- `un_mode_test.vs`, restated (the third statement of its row; the header says why): `the-mode-is-a-launch-word-of-
  the-compile` (the word in boot.vs at both verbs, the row, the analyzer's ask, `ovf-words` at each launch) and
  `no-program-text-sets-the-mode` (no atom and no directive in the analyzer, no form written by the front, and the
  analyzer run in the test's own process refusing the form first, as `wrap`, nested in a `do` and in a `defn`).
- `mode_keys.vs`, a program (a test's host runs no child process; `test/vs-e-new/new-expr.vs` is its model): the same
  `(defn f [x] (+ x 1))` asked at Long/MAX_VALUE by `bin/vs run` in wrap, throw, wrap, throw — two answers, each
  mode's second run served from its own entry — then the file's records trees counted (2, one a mode); `-e` in wrap,
  throw, wrap; and the form refused first in a file, in a definition, under the flag, and in a `-e` line. It prints
  `MODE-KEYS: PASS n/n`.

**Checked here** (nothing of the correction has run on a pair):
- Tier 1 GREEN on the working tree, 6:43 PM ET (`scripts/check-tier1`, rc 0).
- Brackets balance in the nine edited and new files.
- `scripts/dsl-port-gate boot program-runtime`, launched 6:40 PM ET, reported at 6:47 PM ET (after commit
  `515e062ac`, which says it had not): `DSL-PORT: 2/2 emitted`, rc 0. `boot` EMITTED 173,827 B (492/492 defns,
  sha256 5b657c31…); `program-runtime` EMITTED 1,426,947 B, exports 1,361, declared 904 (one more of each than pair
  2's 1,360 / 903: the new row), 3,252/3,252 defns, generated CURRENT, sha256 83599b1a…. Its driver compiled in 356 s:
  the gate runs `bin/vs`, and the launcher first rebuilt the front, whose sources this change edits. So both kernel
  edits emit and assemble; neither has executed.
- Not run: the analyzer and front edits. The dev image's kernel has no `__vs-long-overflow-throw?` row, so a dev
  session cannot answer the new `ovf-throw?`; the pair is its first execution.
- On the shipped pair `53e611a8919c290b` with this branch's front (rebuilt by the launcher), 6:48–6:52 PM ET:
  - `bin/vs compile test/xfail/type-system/un/mode_keys.vs -o <scratch>/mode_keys.wasm`: rc 0, 5,469,877 B. Its first
    compile stopped at `X 2 0 4305 No such namespace: System` (rc 75): the file was in a `vs.` namespace, which
    resolves no Java name without the marker. Renamed `un-mode-keys` (`fd278b482`). The program has not been run: on
    the shipped pair the word is ignored and the form is an unresolved symbol, so its rows mean nothing there.
  - `VS_TEST_DIR=<tree>/test/xfail/type-system/un bin/vs test -v un_mode_test`: `FAIL un_mode_test.vs (31 passed, 4
    failed)`. The verb prints no row detail; four failures is the count of the rows that ask the shipped analyzer to
    refuse the form (it answers an unresolved symbol, not the flag), and it is not read row by row.
- **The front's launches, traced** (`strace -f -e trace=execve`, shipped pair, this branch's front, 7:00 PM ET; a
  two-line program `w.vs`). The shipped kernel ignores the word, so this shows the command lines and not the mode:
  - `bin/vs run --long-overflow throw w.vs`: the harvest is `session macros library ovfthrow session.vs`, the
    compile `session lazy macros ovfthrow w.vs`.
  - `bin/vs run w.vs`: `session macros library session.vs` and `session lazy macros w.vs`, the command lines main
    writes.
  - `bin/vs -e '(+ 40 (count [1 2]))' --long-overflow throw`: `compile pair w0:1000000 ovfthrow e.vs`.
  Not traced: the whole compile without a core (`compile ovfthrow link …`) and the test verb's own compile.
- `bin/vs build --plan` on `b7d3cac91`, 6:58 PM ET (it builds nothing): `stale set: 112 records in 7 files` —
  corpus `analyzer.vs` 7, `core.vs` 26, `jit_wasm.vs` 38, `macros.vs` 3, `wasm/backend.vs` 17; kernel `boot.vs` 3,
  `program_runtime.vs` 18. No record of an unknown family and no cohost record, so the build has no refusal to meet
  before its harvest. The merge with main may add to the set.
- **CORRECTION of every command line above that reads `bin/vs test test/xfail/type-system/un/<file>`** (pair 1's,
  pair 2's and this entry's "What the pair must show"). MEASURED 6:48 PM ET: that command answers `VS-TEST: files=0
  pass=0 fail=0 walled=0 (no .vs test file matched under <tree>/test)`, rc 1 — `test/xfail` is outside the default
  suite (`test/.vs-test-fixtures`). The command is `VS_TEST_DIR=<tree>/test/xfail/type-system/un bin/vs test [-v]
  [--long-overflow throw] <name>`. `test/vs/pscr_agg_test.vs` is in the suite: `bin/vs test pscr_agg_test`.

**Not covered, named** (read in the sources, not run):
- A `^{:vs/repl true}` program's own `eval` at run time compiles in the default mode whatever the program was
  compiled under: the run process is not launched with the word. It is the reach §2.4a already states for everything
  not compiled with the program (the corpus, the REPL engine), and it is not changed here.
- The reach of a library depends on how it arrives. A library composed in front of a program compiles in the
  program's mode (§2.4a, and THE LIBRARY STREAM is keyed by it). eve's stream and the Java prelude's are served from
  records minted once, in the default mode, and `served-ctx` / `eve-stream-decide` read no mode (build.vs has no
  `long-overflow` outside `ovf-words`, `lib-stream-dir` and `compile-file*`), so under `throw` their namespaces wrap
  when served and would throw if the same sources were composed (`VS_EVE_STREAM=0`). §2.4a's sentence "the corpus,
  the shims and the kernel are compiled once, in the default mode" covers the shims and not eve by name. Pair 1 had
  the same reach; the launch word does not change it. For the coordinator: a rule by namespace (the closure's
  sources never routed, as `vs.` is) would make the two arrivals agree; it is not in this pair.

**THE ONE PROBE PAIR (rule 22): its change list, frozen.** Built once, by this lane, with `bin/vs build --link <work>`
on `ts/unit-n` merged with main once main carries `4329607cdf1` (the harvest fix; before it the build reproduces N.0
b's red). It carries, and nothing else:
- pair 1: "N.2 … L1's probe pair" items 1–15 (kernel rows, the analyzer's routing, core.vs, the emitter's bare ops
  and typed arms, the library casts), with item 4's atom and directive replaced by items 1–4 above;
- "N.2 item 4" (the restated tests) and "N.2 items 5 and 6" (the front's option, its keys, docs/semantics.md), with
  the front's directive replaced by items 5–7 above;
- pair 2: "N.2 pair 2" items 1–8 and the rule "a door's operand is a box";
- the correction: items 1–7 above.
Kernel ports in it: `program_runtime.vs` and `boot.vs`. Corpus files: `analyzer.vs`, `core.vs`, `jit_wasm.vs`,
`wasm/backend.vs`, `macros.vs`. Front and toolchain sources: `main.vs`, `main/build.vs`, `main/run.vs`, `main/test.vs`,
`main/help.vs`, `toolchain/session.vs`, `toolchain/records.vs`.

**What the pair must show** (run on it, in this order, each alone):
1. `VS_TEST_DIR=<tree>/test/xfail/type-system/un bin/vs test <name>` for `un_doors_test`, `un_table_mode_test`,
   `un_semantics_test`, `un_mode_test`, each again with `--long-overflow throw`; `bin/vs test pscr_agg_test`.
2. `mode_keys.vs` (its two commands are in its header).
3. `bin/vs bench test/perf/scoreboard/num_rows.clj`, against N.0's board, the gap to the JVM first.

### N.2 the probe pair, 2026-12-11 (8:05 PM ET –): main's harvest fix merged, the one pair built

- **The merge** (coordinator, ~8:05 PM ET: "Stop waiting for main: merge the fix now"). `git fetch origin
  claude/brave-babbage-fnyrq0` → `73bbd6d735a`; `118cc688a50` (origin/main) is its ancestor and
  `git log --oneline 118cc688a50..FETCH_HEAD` shows exactly `ef85e5f0046` (the harvest fix), `4329607cdf1` (its
  records) and `73bbd6d735a` (the landed pair). `git merge --no-edit FETCH_HEAD` into `ts/unit-n`: no conflict, merge
  commit `45982a3f0`, pushed. `sha256sum src/vs/kernel/wasm/valuescript.wasm` starts `f4717ea8c7e38ecb`. `boot.vs`
  carries both this lane's `ovf_word_p` / `ovf_mark` and the fix's `ses_bare_defn_p` / `ses_span_ins`.
- **The first launches on the new compiler** (the installed engine pack is the previous compiler's; `vs upgrade` not
  run, as ruled). The box had restarted just before (uptime 2 min at 8:02 PM ET); files and caches survived.
  - `bin/vs -e '(+ 1 2 3)'`, 8:03:05 PM ET: printed `6`, rc 0, **2.6 s** wall. It said "building this commit's fast
    evaluator in the background"; that build took the prebuilt `eval-any/snap.wasm` (the dump the size it was baked
    for), built `snap.so` + `snap.img` and published at 8:03:13 PM ET (its log's `native check (+ 1 2): 3`).
  - `bin/vs run` of a two-line program, 8:03:20 → 8:12:59 PM ET: printed `42`, rc 0, **579.0 s** wall. The native
    engine compiled the new pair's dev image (`valuescript-dev.wasm`, `vs-aot --build` from 8:03:24 PM ET) and the
    builder (`valuescript.wasm`, sha memo at 8:08:08 PM ET), each once, with up to three `cc-wasm` compiles side by
    side on this 4-core box (seen in `ps` at 8:03:57 and 8:04:47 PM ET). The split between the two is inferred from
    file times, not timed one by one: about 288 s before the builder's sha memo (8:08:08 PM ET) and 291 s after it.
    This is the one extra cost the coordinator named; it is not repeated while the pair stands.
- **The build**: `bin/vs build --link /home/user/un-work/p1` on `45982a3f0`, alone, in the background, logged
  (`.work/n2/build-link-p1.log`), from 8:13:52 PM ET. Its stale set (8:21:28 PM ET) is the one `--plan` read before the
  merge: 112 records in 7 files (corpus `analyzer.vs` 7, `core.vs` 26, `jit_wasm.vs` 38, `macros.vs` 3,
  `wasm/backend.vs` 17; kernel `boot.vs` 3, `program_runtime.vs` 18) — the merge added none.
- **The build is RED: the harvest session runs out of its 2 GiB slab in `analyzer.vs`.** The failing command, on
  `45982a3f0` (pair `f4717ea8c7e38ecb`, its dev image `valuescript-dev.wasm`): `bin/vs build --link
  /home/user/un-work/p1`. Its harvest (`.work/vs-build/harvest.err`):
  `START {"fresh": 1791, "stale": 1040, "builtin": 9, …}` then `session ended during load 5 (rc=70)`, at 8:36:22 PM
  ET. The harvest is one session for every stale corpus file (`src/vs/toolchain/session.vs` `harvest-requests`: per
  file an `eval` of its ns form and a `load` of the whole file, then one `dump`), here `macros.vs` (load 3),
  `analyzer.vs` (load 5), `core.vs`, `jit_wasm.vs`, `wasm/backend.vs`. Load 5 stopped after its form 2557 (the Var
  store of `bind-entry-key`, `analyzer.vs:19740`, top-level form 1,347 of the file's 1,667), with no E row and no
  out-of-memory line (`session.err` ends in `W` rows).
  - **Measured cause.** The session rows' page count (the V row's and the P row's `(wasm/memory-size)`,
    `boot.vs:15483` and `:15512`): 1,729 after `inst`, 1,969 → 6,385 over `macros.vs` (647 top-level forms), 7,457 at
    `analyzer.vs`'s first form, **32,753 after form 2557**. The image's memory is `initial=263 max=32768`
    (`wasm-objdump -x -j Memory src/vs/kernel/wasm/valuescript-dev.wasm`), the 2 GiB ceiling of
    `docs/architecture.md` ("slab offsets are signed i32, so the ceiling cannot rise"). Each of the last eight
    definitions with its Var store added exactly 16 pages (32,641, 32,657, … 32,753), so the next needed page 32,769.
    The growth is steady from the file's first form: 848–1,296 pages every 100 session forms, with no step where the
    new `vs-analyze-list` (form 822) or `vs-analyze` (form 2022) loaded, so it is not a defect of this pair's
    analyzer. (The sentence that stood here, "the session keeping each form's compile", was wrong: see the correction
    below.)
  - **CORRECTION, the cause (coordinator, 2026-12-11 evening; read here in the source, not run).** The 16 pages a
    definition are `ef85e5f0046`'s `ses_span_ins` (`boot.vs:17727`): on every bare defn it copies the file's span
    table into a fresh `ses_leaf` of (spans + 1) × 8 bytes, and `ses_leaf` (`boot.vs:14557`) serves a leaf past 10,240
    bytes from a fresh coalescing page, a 1 MB region (16 pages), and dies with code 70 when none is left: the
    harvest's `rc=70`. `analyzer.vs`'s table is over that size from its first defn, which is why the growth is steady
    from form 0. The fix is the coordinator's `3282935ca5c` on `claude/brave-babbage-fnyrq0` (spans inserted into one
    table sized at twice the scanned count), in their probe build now; it lands on main with new packs.
  - **Retracted, wrongly — reinstated:** I first blamed the session cache `ef85e5f0046` keeps on, then retracted that
    after reading `ses_put` (`boot.vs:15190–15228`), which keeps only the source bytes and a small dependency table. The
    retraction read the wrong function: the defect is that commit's other half, `ses_span_ins`. The first attribution
    (to `ef85e5f0046`) stands.
  - **Dropped (coordinator's ruling):** the split-harvest proposal and its per-file projection. Splitting `analyzer.vs`
    across sessions would work around a defect being fixed at its producer.
  - **Until main moves** (coordinator's ruling): no harvest of `analyzer.vs` and no new probe pair; the steps that need
    no new pair go on. When the coordinator says main has moved: merge main, then build the probe pair in the
    background with a 2-hour limit and a log, judged by its own lines (the harvest's rc, the check's `stale 0 ·
    doubled 0`), never by its exit code alone.
  - The rest of the build, before the stop: the kernel leg finished `boot.vs` (`KERNEL-CENSUS … defns 493 · written
    493 · refused 0 · failed 0`, `KERNEL-ENCODE-PARITY: 493/493 equal`, `KERNEL-RECORDS: vs.kernel.wasm.boot 493
    defns`) and was in `program_runtime.vs` when the job stopped. The job was stopped at 8:43:52 PM ET by this
    session's 30-minute limit on a background command, a limit I did not raise: a miss, charged here. It changed
    nothing, because the harvest had died 7½ minutes earlier and the build would have ended `FAILED`. Its boot records
    (570 changed files, 2 new directories) were not committed: a records tree is committed after the check reads it
    clean. They were saved under the scratchpad and the tree restored to `45982a3f0`'s records.
- **CORRECTION of "What the pair must show" item 3 above** (and the pair 1 / pair 2 lines that spell it the same
  way): the board's command is `bin/vs bench --prog test/perf/scoreboard/num_rows.clj --ns perfc.num-rows` (§2.7,
  `test/perf/scoreboard/scoreboard.vs:211–213`).

### N.3, 2026-12-11 (10:01 PM – 10:06 PM ET): the census on the tree L1 leaves

- Run on `ts/unit-n` at `18c624a00` (the merge `45982a3f0` plus L1's frozen change list; L1 not landed). The tool and
  its command are N.0's, the tool compiled again (103.2 s, `6869af487525c612`, pair `f4717ea8c7e38ecb`); N.0's check
  made first (`src/vs/cst.vs`: 46 sites, rows byte-equal to N.0's). 38 runs, every one exit 0. Receipt:
  `docs/receipts/2026-12-11-unit-n-census-n3/README.md`.
- **712 files, 18,342 sites** (N.0: 711, 18,303). Every home but three answers N.0 exactly; the keyed diff (file,
  class, head, text) is 5 gone and 44 new, each from L1's edits or the file the unit added: `corpus` 2,039 → 2,042
  (`analyzer.vs` declares `__vs-long-overflow-throw?`; `core.vs` the two ±2^63 bounds of the saturating cast, §2.1 D3);
  `test-vs` 252 → 250 (the restated overflow rows, `thrown?` → `try`); `test-xfail` 28 → 66 (`un_mode_test.vs`, which
  names the marker in its docstring and carries none).
- The work list (receipt §4): N.4 624 files / 15,968 sites, plus the front 2 / 105 [packs]; N.5 69 / 157; N.6 the
  corpus 13 / 2,042 and three `ns_marker_*` tests retired (32). N.4 and N.5 start once L1's pair stands: their
  rewrites are checked under L1's table and spelled with N.1's byte functions, which reach a program only through that
  pair, and a source edit committed now would ride into the pair's frozen change list.

### N.4, 2026-12-12 (commits 12:34 AM – 3:00 AM ET): the non-corpus files, written on `ts/unit-n-n4`, NOT VERIFIED

- **Where, and why now.** N.3's last line above ("N.4 and N.5 start once L1's pair stands") is superseded by the
  coordinator's 12:15 AM and 12:30 AM ET rulings (mailbox `out/un.md`). The rewrites are written while the pair waits,
  on `ts/unit-n-n4`, a lane branch off `ts/unit-n` (`fe9c73c89`), pushed and **not** merged into L1's frozen change
  list. They are checked on L1's pair the moment it stands. Until then every commit is "written, NOT VERIFIED": the
  byte functions (`vs.core/byte-count`, `byte-subs`, `byte-index-of`, `byte-last-index-of`, `vs.core/byte`) are N.1
  vocabulary, and no engine carries them before that pair. Tier 1 is GREEN on every commit.
- **The measure.** Tracked files that spell `:vs/lang` (`git grep -l ':vs/lang' | wc -l`): **750** at
  `origin/ts/unit-n` `fe9c73c89`, **143** at `ea6b30f0d`, **142** with this entry (the modc-vs README leaves with
  it). None added.
- **The commits, by step** (each message names its files, its defects and its answer changes):
  - N.4.1 `src/vs` libraries: `6817a53d5` … `f7b7d5387` (batches 1–23), `20bf8fc05` (the correction below),
    `dfb8640f4` (src_api; a deftest for the 3-arg byte-index-of), `1a5d102bb` `c0a841191` `0a8b63d7a` `ea6b30f0d`
    (batches 33–36: base/bin, browser-loader, cljs/string, interop, cljs, four comments).
  - N.4.2 `toolchain/*.vs`: `1910f43ec` … `7d898f0b3` (batches 1–11).
  - N.4.3 shims (`src/java`, `src/js`, `src/goog`, `src/clojure`, cljs-thread): `4b7f13158` … `5f5efc0db` (batches
    1–23).
  - N.4.4 apps (`src/veil`, `src/edit`, `test/veil`): `83777fce7` (prep) … `59b6419a1` (batches 24–29).
  - N.4.5 `bazel/rules_vs`, `src/engine`, `vendor`, the image-runner spike: `2e73fd3f0` `f8c57e87b` (batches
    30–31), and this entry's commit for `src/engine/emit-c/modc-vs/README.md`'s prose.
  - N.4.6 tests and fixtures: `ff01bea36` (batch 32).
  - The coordinator's lint fix, cherry-picked: `bab9e174e` (= `69d495b8df0`; check-compiler-lints files a qualified
    prog row under the plain name, as the link binds it).
- **The byte contract, kept on purpose.** `.charCodeAt`, `.indexOf`, `.lastIndexOf`, `.-length`, `.slice`,
  `.substring`, `.startsWith` and `.trimStart` are host legs that answer bytes in every namespace
  (`program_runtime.vs:36`). A module that mixes them with `count` / `subs` keeps its unit through the byte functions,
  never by staying marked. The modules: js/String, js/RegExp, js/globals encode/decode, goog/string format, veil's
  and edit's text, term_editor, text_render, decoration, search, highlight, markdown, page, image_jar's zip arithmetic,
  the cljs parsers, the toolchain's wasm and binary readers, and the census's own spans.
- **Defects found and fixed at their producers** (read from source, none run; every one answers wrong or throws once
  the namespace is unmarked):
  - Number.toPrecision looped on 0: an `=` over a double was never true → `zero?`.
  - Date's floor division made Ratios → long floor division. TimeClip added (NaN past 8.64e15), as ES specifies.
  - goog/math/Long's `-pow2` wrapped at 2^63 → word arithmetic in masks and `unchecked-int`.
  - Math.imul/clz32 and Number's radix printing leaned on 32-bit bit ops and double `/` → explicit ToInt32 and
    doubles.
  - text_render's bare `(byte 27)` is the checked cast unmarked and throws past 127 → `vs.core/byte`.
  - heightmap's estimate-height `(* n lh)` is a long → `(double n)`. This is the producer behind view_test's
    `(= 2000.0 …)`.
  - interop's `-java-hash` wrapped String.hashCode with `(bit-or … 0)`. Unmarked, bit-or on a long does not wrap, so a
    long string's hash grew past int → `(unchecked-int (+ (* 31 h) c))` per step, as Murmur3's in batch 20.
  - vs.cljs: `js-truthy?` of 0.0 was true; `to-str` and Number toString printed `5.0` (silent since batch 20,
    js/Number); `-uint32` of NaN or an infinity answered NaN. Fixed by the new `num->str` (Number::toString) and
    ToUint32.
  - The java shims (N.4.3: batch 9's ten files, Random, Charset and the CJK codecs, URI's scanEscape, StrictMath,
    SimpleDateFormat's `-letter?`): each defect is listed in its commit.
- **Answer changes, named** (each commit lists its own; the kinds):
  - Text measured in characters where the marker measured bytes: cljs.string's index-of, last-index-of, capitalize,
    trim-newline and split; SimpleDateFormat's pattern and parse positions; display caps (REFUSED excerpts, the
    cohost-boot log line at 300 chars); input's one-key test; ansi's backspace buffer; the writer's write(x, off, len);
    a JS string's index and length through vs.cljs.
  - Numbers as Clojure and the JDK print and compare them: `(str 5.0)` is "5.0" (String.valueOf, `-java-to-string`,
    hiccup); doubleValue and floatValue answer 5.0; a REPL input's `(/ 10 4)` is 5/2, was 2.5 (repl/session's
    r-div); `-java-hash` of 1.0 is no longer Long's; Long.toNumber returns a double; Date results pass TimeClip.
  - JavaScript's `===` where the shims test identity: a new `vs.cljs/strict-eq?` serves Array indexOf, lastIndexOf,
    includes and goog/array (1 finds 1.0). This withdraws batch 19's "goog/array indexOf changes".
  - Miniature build keys (Engine B keys are digests of fixture bytes; batch 32): app `a0338f80…3c03`, unused
    `7a083cd9…e0c1`, core unchanged. Re-derived by a control first (the old sources reproduce the old keys exactly),
    then regenerated by build-starlark over a src-only root (the old sources give the committed tree byte for byte).
- **Correction `20bf8fc05`.** Batch 2 (`7db33792d`) dropped wasm/types' marker, saying "integer? routes alike". It does
  not: the two-model probe on `95a011effe3a3f6b` measured `(integer? 1.0)` false unmarked, true marked. The literal
  inference now tests `(or (integer? form) (== form (long form)))`. transpile.vs and parse.vs, the rest of the kernel
  emit path, go with N.5: their text emission is measured by the ports' parity checks.
- **A gap in the census.** Its `eq` class lists `=` / `not=` with a float-literal operand or over a `/` result
  (`toolchain/num-census.vs:232`). An `=` of a long literal against a value that is a double at run time is
  syntactically invisible, so `js-truthy?`'s `(= x 0)` and toPrecision's loop were in no work list; reading found
  them. N.7's re-measure should not read the census's zero as the absence of such sites.
- **For the coordinator, not fixable on this branch:**
  - `vendor/cohost/src/cohost/hosts/vs_core_fns.vs` is GENERATED by atom.broker's
    `docs/vs-cohost/tools/gen-core-fns.py`, which writes the marker. A regeneration puts it back until that generator
    changes.
  - Seven tracked files keep the marker as recorded inputs: the five copies under `bazel/rules_vs/docs/evidence/`
    (sandbox receipts) and `toolchain/fixtures/linktools/src/declared.vs` and `retyped.vs` (oracle inputs pinned in
    `FIXTURES.sha256`). `un_no_marker_test` scans every tracked file. Asked at the 3:01 AM ET check-in; the
    recommendation is a declared exemption list in that test, one entry per file with its reason, failing when an
    entry goes stale.
- **Front sources [packs].** N.4.1 already moved four front sources (`src/vs/main/front.sources` rows): base/crypto,
  toolchain/sha256, toolchain/wasm and toolchain/seal (`6817a53d5`, `7db33792d`, `b74e31cb4`, `4243abec0`; told to
  the coordinator at the mailbox check-in that named them). So N.4's landing needs a front seed and both packs,
  whatever N.4.7 adds.
- **Held, by step** (at this entry's commit; N.4.7's progress is the next entry):
  - N.4.7 [packs], the front sources: `cljs/json` (its number-str prints with `(str x)` and will need `num->str`),
    `host`, `cli.vs` (a comment only), `toolchain/{bytes,bake,records,served,serving,session}`. bake.vs moves with
    bytes.vs, byte for byte.
  - N.5: `src/vs/kernel/wasm` (63 files), `test/kernels` (5), `test/eve-kernel` (3), `toolchain/eve-kernel.vs:528`
    (the generator), `wasm/transpile.vs` and `wasm/parse.vs`.
  - N.6: the corpus; `scripts/vs-wasm-leg`, `check-member-arity`, `check-compiler-lints`, `toolchain/chain`; the three
    `ns_marker_*` tests; rows whose namespace is the -lang one (merkle_eq's strict zero, merkle_sorted's
    language-namespace row, attestation's strict-0 rows, compile_refusals' a-language-namespace-is-not-checked and
    verify.sh's c8-lang-ns probe, retirement-epochs' binding_holds_shape_proof.vs with its emitter and README); the
    docs (semantics, abi, maintenance, binary-native, chicory-selfhost, wave8-perf, w4d, cohost-in-vs); front.wasm.
  - Not N.4's: `docs/receipts/` (7) and `docs/type-system/` (5) are outside the test's scope.

### N.4.7, 2026-12-12 (begun after the N.4 entry's commit, 3:03 AM ET; batch 37 committed 3:08 AM ET): the front sources [packs], written on `ts/unit-n-n4`, NOT VERIFIED

- Batch 37 (this entry's commit): `toolchain/serving.vs`, `toolchain/served.vs`, `cljs/json.vs`, `host.vs` and
  `toolchain/bytes.vs` leave the marker; bake.vs's `;; ── bytes` section is the same bytes again (bake.vs itself keeps
  its marker until its own review: the section answers alike under both models).
  - Each scans with `.charCodeAt`, which answers bytes in every namespace. Its string counts and cuts are
    `vs.core/byte-count` / `byte-subs`, and json's and host's searches are `byte-index-of`. Collection counts stay
    `count`. host's request URL split (index-of + subs, a consistent pair) stays in characters.
  - Defect fixed: bytes.vs's byte table wrote `(byte b)`, the checked cast unmarked, which throws past 127. It is
    `vs.core/byte`.
  - JavaScript's Number::toString has one home, `vs.cljs.json/js-number-str` (the JSON writer is a front source and
    cannot require vs.cljs). json's `number-str` prints with it, so JSON text is unchanged: 5.0 is `5`, 1e21 is
    `1e+21`. `vs.cljs/num->str` (batch 35) is that fn now, and vs.cljs requires vs.cljs.json.
  - host.vs: no answer changes. Its internal comparisons of decoded numbers are cross-category `<` and `-int`'d ids.
    `:ws/id` and `:ws/code` stay the doubles the JSON reader gives: user code compared them unmarked before UN too.
  - Red test: `test/xfail/type-system/un/un_front_bytes_test.vs` (the byte table, the byte layer's counts, LEB and
    JSON, and json's byte positions and number text).
- Batch 38: `toolchain/session.vs` leaves the marker, and the comments of `cli.vs` and `main/read.vs` stop spelling it.
  - session.vs reads every byte with `vs.core/rt-str-byte-at`. Its string counts and cuts are byte-count and
    byte-subs. That includes the harvest request frame `<op> <id> <n>\n` + n bytes, whose n is a byte count. Its
    collection counts stay `count` (a name's positions, a split row's fields, a line vector).
  - No answer changes. `seconds` gets longs (`System/currentTimeMillis` in session-start.vs), and the plan JSON's
    numbers are integers by contract.
  - Correction: this entry's header first read "from 3:15 AM ET", a time written without a clock. The clock read
    3:09 AM ET at batch 37's push, and the git commit times above are the measure.
- Batch 39: `toolchain/bake.vs` leaves the marker. It is not a front source, but its `;; ── bytes` section is bytes.vs
  copied byte for byte (batch 37).
  - The rest of the file is byte-oriented throughout: wasm modules as byte strings, read with `.charCodeAt`,
    `.indexOf` and `.lastIndexOf`. Every `subs` is `vs.core/byte-subs`. Every `count` whose argument can be a string
    is `vs.core/byte-count`, which falls through to `count` for anything that is not a string (`core.vs:13812`), so a
    site read wrong either way still answers right. That includes the data segments' and interned blocks' lengths,
    `(count (second s))`. Plain `count` is kept for the named collections.
  - No answer changes. The only bit ops outside the section are the FNV-1a-64 limbs, kept under 2^26, so 64-bit and
    32-bit words answer alike. Every char literal is below 128. There is no `/`, no bare `(byte n)` and no cast.
- Measured: 134 tracked files spell the marker after batch 38 (137 after batch 37), 133 after batch 39.
- Left in N.4.7: `toolchain/records.vs` (after the re-stamp landing, which changes it). `main/compose.vs`'s
  `lang-ns-src?` is N.6.

### N.4 correction, 2026-12-12 (3:18 AM – 3:22 AM ET): four host methods count chars in an unmarked non-`vs.` namespace

- **N.4's byte contract above is wrong for four methods.** It says `.indexOf`, `.lastIndexOf` and `.substring`
  answer bytes in every namespace. MEASURED 3:18 AM ET on pair 95a011ef, in `vs -e`'s user namespace (unmarked):
  `[(.indexOf "éc" "c") (.lastIndexOf "écc" "c") (.substring "éc" 2) (.charCodeAt "éc" 2)]` is `[1 2 "" 99]`.
  The first three answers are char positions; only `.charCodeAt` reads a byte. `.-length` of "aéb" is 4 and
  `(.slice "aébc" 1 3)` is "é", both bytes.
- **Why.** The analyzer routes the Java string arms for a namespace where `java-lowering?` holds and the marker is
  absent: `.charAt` → `nth`, `.substring` → `vs.core/char-subs`, and `.indexOf` / `.lastIndexOf` at 2 or 3 operands
  → `prog-h-jindex-of` / `prog-h-jlast-index-of` (analyzer.vs:5228-5236, 20538-20577). `java-lowering?` is false for
  a namespace named `vs.…` (analyzer.vs:20151), so the language's own namespaces keep the host legs' bytes.
  Unmarking drops a namespace not named `vs.` into the char arms. N.6's step 2 keeps the arms on `java-lowering?`
  alone, so this is the final answer, not a transition.
- **The defects, fixed at their producers.** Ten files unmarked in N.4, none named `vs.`, paired one of these
  methods with byte cuts or byte counts:
  - `src/js/String.vs` `index-of` / `last-index-of`;
  - veil's `app.vs` (three defn / def name cuts at 544, 3043 and 3049; the file-tree menu's parent path),
    `search.vs` (both searches), `app/search.vs`, `app/palette.vs`'s score, `app/file_list.vs`'s scores,
    `app/server.vs`'s commit split, `app/markdown.vs`'s link, `app/diff.vs`'s hunk header and
    `app/boot.vs`'s testid path.
  - Each now reads `(or (vs.core/byte-index-of …) -1)` or `vs.core/byte-last-index-of`, the byte answer the marked
    code gave. `app.vs`'s outline prefix is `byte-count`.
  - Kept: the boolean `(>= (.indexOf a b) 0)` tests (app.vs:2334, palette.vs:36), where the unit cannot change the
    answer, and the tests' ASCII-only or boolean uses (numerics_strings, decoration, panel, pkt_a6d).
- **N.5 is untouched by it.** The ports and the emit path are `vs.` namespaces (`vs.kernel.wasm.…`, `vs.tool.wat-port`,
  `vs.wasm.transpile`), so their `.indexOf` and `.charCodeAt` stay bytes once unmarked.

### N.5, 2026-12-12 (begun 3:22 AM ET): the kernel ports, the emit path, the test kernels — written on `ts/unit-n-n4`

- **What moved (batch 41, `0b183069d`).** The marker leaves all 63 files of `src/vs/kernel/wasm`, `src/vs/wasm/transpile.vs`,
  `src/vs/wasm/parse.vs`, the five of `test/kernels`, and `toolchain/eve-kernel.vs`'s generated `(ns …)`.
  `test/eve-kernel` stops grading the marked model. Measured by a grep of tracked files for the marker: 133 → 56.
- **The ports carry no number the marker could read.** A grep of the 63 files with strings and comments removed finds no
  float literal (`1.0`, `1e3`, `##Inf`). The DSL's typing (`integer?` → `:i32`, `float?` → `:f64`) and the WAT's
  number text (`(str v)`) therefore see only longs and hex text, unmarked as marked. The generators (ed25519, sha512,
  poseidon2, kernel.vs) build their forms from `range`, `*`, `quot` and hex strings.
- **The text scans are bytes.** wat-port, node_shapes and parse's tokenizer read with `.charCodeAt`, so their counts, cuts
  and searches are `.-length`, `.slice` and `.indexOf`. In a `vs.` namespace these answer bytes unmarked (MEASURED,
  3:26 AM ET, pair 95a011ef, `(ns vs.probe.bytes)` under `vs run`):
  `[(.indexOf "éc" "c") (.lastIndexOf "écc" "c") (.substring "éc" 2) (.charCodeAt "éc" 2) (.-length "éc")
  (.slice "éc" 2) (count "éc") (subs "éc" 1) (clojure.string/index-of "éc" "c") (.indexOf "éc" "z")]` is
  `[2 3 c 99 3 c 2 c 1 -1]`.
- **Defects fixed at their producers:**
  - parse.vs `parse-int-literal` relied on its accumulator only growing. A long wraps past 2^63, so
    `0x8000000000000000` would have read back negative and lost its text. It now holds the value once past 2^53.
  - transpile.vs's float zero-init test was `(= 0.0 v)`, false for the integer literal `0` unmarked. It is
    `(zero? v)` now.
- **The gate, MEASURED: every port's emitted WAT is byte-identical.** `scripts/dsl-port-gate`, all six modules:
  - BEFORE on main's checkout at `fe9c73c89` (pair 95a011ef), 3:23 – 3:24 AM ET, `DSL-PORT: 6/6 emitted` (program-runtime
    from the emit cache).
  - AFTER on a scratch worktree of `fe9c73c89` carrying batch 41's 70 files of `src/vs/wasm`, `src/vs/kernel/wasm` and
    `src/vs/kernel_collections.vs` byte for byte (`git show 0b183069d:<path>`), 3:34 – 3:37 AM ET: `DSL-PORT: 6/6
    emitted`, its cache cold (the driver changed), so every defn emitted again (program-runtime 3,252 of 3,252 in 95
    windows, 114 s; generated=CURRENT).
  - Each module's sha256, the same before and after:

    | module | bytes | sha256 |
    | --- | --- | --- |
    | boot | 174274 | `a6df7309492c3a18646efc2d7b7b2835ca016a90d4f5e16ed850cb62cc6a5997` |
    | slab-io | 487 | `e42bfb66b31596436154567a2514a362934115c86b3fea8d2383a38c23f70bc1` |
    | vars | 5304 | `34d18241c3f82eee04e12bdf915906541967d349fb6bf76dfbe60a03faedbb85` |
    | program-runtime | 1426947 | `83599b1aa8f793b7cf62d06330d408d0e84e5b50da6c93504013fa7322fee979` |
    | closures | 1780 | `83ec483832c6219a854e59054146e725ec2029f9b72dbce6db0fc0a8effa6421` |
    | mesh | 4916 | `7617d866c36abedeefcc2d6a1f2aa78f40bbf7682d318ddc408ac8b1a2ef6b44` |
- **parse.vs, MEASURED: its WAT → DSL text is byte-identical.** wat-to-vs.vs compiled by `bin/vs compile` (before on main's
  checkout, 3:30 – 3:32 AM ET; after on the scratch worktree, 3:38 – 3:40 AM ET) and run under wasmtime on the same five
  emitted WATs (the gate's before run; program-runtime's 1.4 MB left out). The inputs carry 15 hex `i64.const` literals
  at or past 2^63; each keeps its text (`(wasm/i64-const "0x8080427c10808080")`), as the fix intends. sha256 of each
  output, the same before and after:

    | module | sha256 |
    | --- | --- |
    | boot | `87feb46cd4015eb3dcc230c85beda801b9c1ee8d2b445e83a56824ff69faf003` |
    | slab-io | `d5bf65a0c906ec66376b9ba9343aba07bd5cfd7eb04b70f9dc8c84b80c3e7782` |
    | vars | `69c3e7ea09ec23e3ee7f8ad2dfbf9ca375449f0aa956e001b0697b1a54ddcabe` |
    | closures | `8f4177a4028b80c2222bbbcad4ef38768b75f38e6dc6a213e2b042eaaa8e45e7` |
    | mesh | `899adab0287abc6e249193256ab34c1b2f08acb609cdc571d6f64159c71c5885` |
- **The kernel's WAT, MEASURED: `scripts/kernel-rebuild` is byte-identical.** `vs-to-wat.vs` composed and run on
  wasmtime (window 160, `KERNEL_KEYSTREAM=1`). BEFORE ran on main's checkout at `fe9c73c89`, 3:40 – 3:44 AM ET:
  driver 6,093,739 B. AFTER ran on this branch at `0b183069d` from a clean tree, 3:44 – 3:48 AM ET: driver 6,359,159 B (the
  difference in driver size is not traced here). Both read 1,893 function bodies and wrote 3,322,524 B in 12 windows,
  rc=0, sha256 `bc81cb30dd471eff9821a83e7f357afe9b1f6079930dacef772cc6338df60fc7`; `cmp` reports no difference.
- **The test kernels' expectations, MEASURED: the JVM writes them as edited.** `jvm_values.clj` now prints
  `(= a b) (hash a) (hash b)` and no longer prints the marked column. The script was run on `ke2/values.cases` and
  `ke2/colls.cases` (3:48 AM ET, Clojure CLI 1.12.0.1530), and `cmp` finds each output equal to the hand-stripped
  `ke2/values.expected` (86 lines) and `ke2/colls.expected` (108 lines).
- **`kernel-encode-parity` was not run: its producer is not in this tree.** `git ls-files` lists
  `toolchain/kernel-encode-parity`, `toolchain/kernel-records` and `toolchain/kernel-records.vs`, but no
  `toolchain/kernel-encode`, which writes the parity check's input. The port's re-encode at the landing is census k1
  (`toolchain/prices.tsv` `kernel-census`: 1,594 s for program_runtime.vs's 3,175 defns), and L2 is the coordinator's.
  The reasoning, not a measurement: the census encodes the same DSL data whose WAT text is byte-identical above, and
  that text would show any long/double change (`(str 1.0)` prints `1.0` unmarked and `1` marked).
- **What still carries the marker after N.5 (56 tracked files outside `records/`, by the grep above):**
  - The 13 corpus files: `analyzer.vs` (13 lines), `analyzer_scope.vs`, `compiler_utils.vs`, `core.vs`, `ir.vs`,
    `jit_wasm.vs`, `macros.vs` (2), `reader.vs`, `src/vs/jit/{runtime_abi,wasm_builder,wasm_numtype}.vs` and
    `src/vs/wasm/{backend,encode}.vs`.
  - `src/vs/main/compose.vs` (4) and the seed `front.wasm` (3).
  - `src/vs/toolchain/records.vs` (N.4.7, behind the re-stamp landing).
  - `scripts/vs-wasm-leg` (3), `check-member-arity`, `check-compiler-lints` and `toolchain/chain` (2).
  - The tests: `test/vs` 6 and `test/xfail` 4.
  - The docs.
  - The recorded inputs the 3:02 AM ET ruling keeps under a declared exemption: the two `toolchain/fixtures/linktools`
    sources and the five `bazel/rules_vs` evidence copies.
  - No kernel port, emit-path file or test kernel still carries the marker.
- **The grader, MEASURED: one model, and it runs** (3:48 – 3:51 AM ET). `python3 test/eve-kernel/kernel_values.py
  src/vs/kernel/wasm/kernel.wasm test/eve-kernel/ke2/values.cases test/eve-kernel/ke2/values.expected --vs
  <main's checkout>/bin/vs` (pair 95a011ef) printed:
  - kernel `=`: 68/82 as the JVM, 0 differ, 14 unanswered (no bigint, decimal or ratio kind);
  - kernel hash: 0/164, no entry point;
  - language `=`: 82/82;
  - language hash: 0/164, 164 differ;
  - intern: 0/4 one value.

  It exits 1. The kernel's columns are KE-2's open bars, which the script's header names. The language hash column is
  the next bullet.
- **Found: the spec's hash row does not hold today, and no step of L1 moves it.** §2.1's row and `un_semantics_test.vs`
  `hash-is-clojures` want the JVM's Murmur3 (`(hash 1)` 1392991556), and §4 says the Clojure-layer rows "hold today in
  a user namespace". They don't. MEASURED on 95a011ef, `vs -e '[(hash 1) (hash 1N) (hash 1.0) (hash
  9223372036854775807) (hash -1)]'` gives `[-1774424801 -1774424801 346363421 1205562860 -1325173453]`.
  - The language hashes by eve's scheme on purpose. `core.vs:22348-22350`: "`hash` is eve's scheme since Merkle Phase 2
    (program_runtime.vs $hash_raw: xxh3-128 of a value's canonical eve.codec bytes, folded to 32 bits), not
    clojure.lang.Murmur3 … (stream 8, 2026-11-23; operator: "Yes, eve hashes")".
  - The scheme is consistent with `=` as the JVM's is: `(hash 1)` equals `(hash 1N)`, and `(hash 1.0)` differs.
  - Recommendation, for the coordinator: keep eve's hash under the standing ruling. Name it in §2.1 as a deliberate
    difference from the JVM. Restate `hash-is-clojures` to pin what both schemes promise, `(= (hash 1) (hash 1N))` and
    `(not= (hash 1) (hash 1.0))`, with eve's values for the five cases. The test file is unchanged until that is ruled.

### N.6 item 1, 2026-12-12 (begun 3:56 AM ET): the corpus rewrite by §2.6, written on `ts/unit-n-n4`, NOT BUILT

The thirteen corpus files are the compiler itself, so nothing here can run until the L2 probe pair. Each file is
rewritten to answer the same under the marker and without it. The markers and the declares stay until item 2. Every
edit below is static reading against the census rows
(`docs/receipts/2026-12-11-unit-n-census-n3/corpus.rows.tsv`); the one run is the SHA-256 probe.

- **Batch 44** (`118a03808`, 4:06 AM ET):
  - `runtime_abi.vs`: the 14 funcidx marks `(bit-or idx 0)` are now `(int idx)`.
  - `backend.vs`: `numstr-value`'s byte read and `(jw/w5-env-get env (int node))`.
  - `macros.vs`: `-even?` reads the low bit.
  - `analyzer_scope.vs`: `byte-subs` where the index is a `string-length` or a byte scan; `(int i)` for the three index
    truncations.
  - `ir.vs`: the SHA-256 that names CIDs, over two shift helpers (`-ir-i32`, `-ir-u32`) that are ToInt32 and `>>> 0` in
    both models.
  - `reader.vs`: `vs-parse-digits` (a long) for the digit folds, `long` where a radix or `\u` value is an integer, and
    `byte-subs` / `byte-count` in the `#inst` parser.

  MEASURED: `ir.vs`'s rewritten functions, run as a program on 95a011ef (9:01:49 – 9:03:48 UTC), match `sha256sum` on
  "abc", on the bytes 0–199 and on the empty input.
- **Batch 45:**
  - `wasm_builder.vs`:
    - `wasm-buffer-f64-bits`' two truncations are `long`.
    - The 15 index forms `(bit-or (+ k 0.0) 0)` are `(int k)`.
    - The word writes (`-wasm-buffer-slab-byte`, `-slab-patch`, `-word-put-byte`) read the word back as a signed i32 by
      `(bit-shift-right (bit-shift-left x 32) 32)`.
    - `wasm-buffer-sleb` takes its operand as a signed i32 and `wasm-buffer-uleb` as an unsigned one, by the same shift
      pair.

    A shift by 32 is a shift by 0 in a 32-bit word, so each pair is a no-op under the marker and the wrap without it.
  - `encode.vs`:
    - `quot` for the five `(bit-or (/ a b) 0)`.
    - `lit-type`'s integer test is `(and (integer? n) (>= n -2147483648) (<= n 2147483647))`. Under the marker, `(= n
      (bit-or n 0))` was false for a double (`=` keeps Clojure's long/double split) and for a long past i32.
    - `vs.core/byte-count` / `byte-subs` wherever the string's index is a byte index: `name!`, `hexf-of-text`,
      `f64-of-text`, `dec-limbs`, `sleb-hex!`, the `i64-const` arm, and the `od-*` byte-string layer (`bcat`, `ascii`,
      `name-bytes`, `section`, `od-init-bytes!`).

      The layer's strings hold bytes 128–255 that are not UTF-8, so char `count` and `subs` would read them wrong.
- **Found, for the L2 change list: a long stored in a frame's int slot.** The emitter's `frame-set-slot-int` arm
  (`jit_wasm.vs:15763`, twin `backend.vs:4544`) stores a value plainly only when its static machine type is i32. Any
  other value goes through `r.ss` with `w6-emit-host-operand-unboxed`. That function unboxes an INT32 block alone
  (tag -791621423, `backend.vs:4122`).
  - Once the marker drops, every corpus frame that calls a `vs.core/num-*` row is a rung frame, and its bit ops are rung
    longs (`w5-rung-bit-mt`). A long boxes as `mk_lng` boxes it: an INT32 block when it fits, else a FLOAT64 block
    (`eve_core.vs:12-15`).
  - So a word past the i32 range would be stored as its box's OFFSET. That is why batch 45 wraps every word write.
  - The same arm costs speed. The byte writer's word stores were plain i32 stores; a rung long reads BOXED in value
    position (`w5-value-mt`, the `w5-rung-type?` arm), so each store would box and take the custody leg.
  - Recommendation: one emitter arm in both twins. `frame-set-slot-int` of a rung long lowers to `i32.wrap_i64` and a
    plain store, as wasm's instruction would. This goes in L2's change list beside item 3. Not written yet.
- **Batch 46:**
  - `analyzer.vs`:
    - 43 `subs` across 40 lines are `vs.core/byte-subs`. Each one's index is a `string-length`, a byte scan
      (`vs-str-index`, `str-last-slash`, `-last-dot`, `cursor-peek-byte`), a wasm byte offset, or a cut the old model
      made in bytes.
    - `long-string-node` cuts a literal in bytes because the link's leaf bound is in bytes. Its `string-literal-node`
      and its debug message's length use `vs.core/byte-count`.
    - `quot` replaces the two `(bit-or (/ a b) 0)` there and `ksr-rewrite-loop-site`'s `(/ (form-count bv) 2)`.
      Under the old model, an odd binding vector gave `nb` 1.5, and `(* nb 2)` equalled the count. Under Clojure, `(* 3/2
      2)` is 3, so the evenness check never fired in either model. With `quot` it does: the rewrite refuses an odd
      vector, and the loop's own analysis reports it.
    - Four cuts stay `subs`: each is guarded by a length test and cuts after an ASCII prefix (lines 3689, 4208, 8165,
      13939).
  - `jit_wasm.vs`:
    - 32 ToInt32 sites: `(int x)` for a long or an index form.
    - The two that may read nil (`symref-const-i32`, `-u37-hash-intern-field`) read nil as 0, as `bit-or` did.
    - `-u41-no-init?` compares the kind field to 1 directly.
    - The two env keys that are an IR node's ADDRESS (`w5-ah` at lines 19871 and 19885) use `vs.core/rt-addr`: the word
      as a number, which is what `(bit-or node 0)` read under the marker. Under Clojure, `bit-or` of a block throws.
    - 14 string sites are `byte-count` / `byte-subs`. `w7i-tail-after-slash` cuts at a `.lastIndexOf`, a host leg that
      counts bytes. `-u5-strip-dot` (`(subs nm 0 2)`) and the `js/` / `Heap` tests (`(subs cn 0 3)`, `(subs js 0 4)`)
      cut with no length guard: the old `subs` clamped an end past the string (`$sub_clamped`), Clojure's throws, and
      `byte-subs` keeps the clamp.
  - `reader.vs`: the same unguarded cut in `vs-hex-token?` and `vs-hex-bigint`.
- **No edit needed, by reading:**
  - The F3r range proof (`w5-rng-*`) keeps every bound in [-2^61, 2^61] and gates `*` to operands inside 2^31. So no
    bound computation can wrap as a long.
  - The `rt-lng-bits` interval (line 5139) becomes exact past 2^53, a precision fix to name at the landing.
  - The closure CID (`-cid-byte`, FNV-1a-64 in 16-bit limbs) keeps every intermediate below 2^31. Each byte it takes
    is masked by 255, so a 64-bit unsigned shift of a negative word gives the same byte.
  - `wasm_numtype.vs` needs no item-1 edit: its rows are vector `nth` and double literals. It is LIVE
    (`expr-machine-type`, `jit_wasm.vs:19605`), and a CLJS-dialect namespace keeps the intrinsic `+`
    (`num-ns?` is `(not (cljs-lowering? ns))`). So item 3 cannot delete it as unreachable without a measurement.
- **MEASURED: `str` of a double differs by the model of the namespace that wrote the literal** (pair 95a011ef,
  09:18:26 – 09:18:59 UTC). Run with `vs run`, two namespaces in one program; library roots set to the probe directory:

  | expression | `{:vs/lang true}` namespace | unmarked namespace |
  | --- | --- | --- |
  | `(str 5.0)` | `"5"` | `"5.0"` |
  | `(str 1e10)` | `"10000000000"` | `"1.0E10"` |
  | `(str 1e21)` | `"1e+21"` | `"1.0E21"` |
  | `(pr-str 5.0)` | `"5"` | `"5.0"` |

  `(str 1.5)`, `(str 5)`, `(str -0.0)` and `(str 0.1)` are equal in both.
  - `str` is not routed by the number model (`num-name` has no `str` row). The difference is the literal: a marked
    namespace compiles `5.0` as an f64, which boxes as the integer 5.
  - The reader marks a double it reads (`tagFloat`), so data from user source prints the same in both models. That
    covers `vs-form-to-string` (hashed into a form's gensym tag, `mx-gensym-form!`) and the closure CID's `(str w)` of
    a quoted number.
  - The census's 11 `print` rows all print longs. No corpus site found prints a double the corpus computed.
- **Batch 47** (`core.vs`, plus two kernel-port edits that L2's probe pair builds with the corpus):
  - **The 32-bit bit rows** (`prog--bit-and--2` … `prog--bit-flip--2`, through `prog-h-bit-num` and `prog-h-bit-of`).
    They serve a call through a value (`apply`, `reduce`, `partial`) from a CLJS-dialect namespace and promise
    ClojureScript's 32-bit words. Unmarked, their `bit-and` would be the 64-bit `num-band`.
    - `prog-h-bit-num` now answers the operand's word: `(long x)`, then the shift pair. `bit-and`, `bit-or` and `bit-xor`
      of two words are already a word.
    - A shift count is `(bit-and n 31)`. The left shift is wrapped back by the pair. `unsigned-bit-shift-right` shifts
      `(bit-and w 0xFFFFFFFF)` and reads the result signed, as the row's comment promises.
    - No definition is added: the core set keeps these names (`toolchain/core-set.tsv`, `keep vs.core/prog-h-bit-num`
      and `prog-h-bit-of`).
  - The lazy-seq generators' slot stores `(bit-or kind 0)` and the like are `(int kind)`. The rung types `(int x)` of a
    long as a long (ops 32/33 in `w5-rung-call-mt`), as it types the bit door. So the frame-store arm recommended above
    serves both spellings alike.
  - `(/ (alength coll) 2)` twice is `quot`: a js-map array holds key-value pairs, so its length is even.
  - **Found: three text self-routes.** In an unmarked namespace, `text-core-name` and `text-full-name` route `count` and
    `clojure.string/replace` (and the rest) to `vs.core/char-*`. `vs.core` defines those functions and calls the plain
    names inside them, so once its marker drops:
    - `char-count`'s last arm `(count x)` and `prog--count--1`'s last arm would route back to `char-count`: an
      infinite recursion for any value that is not text. Both call the ground row `$cnt`, what the marked `(count x)`
      compiled to (the emitter's `u.f1` row `["u.f1" "count" "cnt"]`). **Corrected 2026-12-18 (landing #29, below):**
      this step first spelled it `rt-count` (`program_runtime.vs` `f1074`), which is not `$cnt`: `f1074` is
      `(cbox_i32 (kernel/cnt x))`, the kernel module's root count, 0 for anything that is no vector, map or list root.
      `$cnt` is now exported as `prog:vs.core/rt-cnt` (`f1074a`) and the two arms call that.
    - `char-replace`'s fallback `(clojure.string/replace s m r)` would call itself. The byte row's one export name,
      `prog:clojure.string/replace`, is the name routing now takes away. **Kernel-port edit:** `program_runtime.vs`
      exports the same row again as `prog:vs.core/rt-byte-replace` (`re_byte_replace`), and `char-replace` calls it.
    - `prog-h-fmt-lower`, `prog-h-fmt-upper` and `prog-h-proto-class-key` now name `char-lower-case` /
      `char-upper-case`, and `prog-h-pp-w` names `char-count`. The answers change for non-ASCII text only, to the JDK's:
      format's upper-case conversions map every letter, and pprint's width counts chars. Named for the landing.
  - **Found: CLJS's value arithmetic needs the JS model.** In an unmarked namespace, a number name routes to the
    `num-*` rows "in call position and as values alike" (`num-core-name`). So after N.6 only CLJS-dialect namespaces
    reach these rows, whose inline ops keep the JS model (`num-ns?`): `prog--+--2`, `prog--*--2`, `prog-----1`,
    `prog-----2`, `prog--inc`, `prog--dec`, `prog--abs--1`, `prog--mod--2`, `prog--rem--2`, and the `/` of
    `prog-h-sr-op2` and `prog------&`. They were compiled in that model while `core.vs` carried the marker.
    MEASURED on pair 95a011ef (4:32:32 – 4:33:07 AM ET), the rows' bodies in a marked and an unmarked namespace:

    | the row's body over | marked namespace | unmarked namespace |
    | --- | --- | --- |
    | `+` of 2.5 and 2.5 | `5` | (not reached) |
    | `*` of 2^32 and 2^32 | `18446744073709552000` | threw "integer overflow" (wraps to 0 once L1 lands) |
    | `+` of 2^53 and 1 | `9007199254740992` | (not reached) |
    | `/` of 1 and 3 · `/` of 6 and 3 | `0.3333333333333333` · `2` | (not reached) |

    No unmarked spelling makes the JS model's number: an unmarked FLOAT64 box, which reads as a Long when it is
    integral (`program_runtime.vs`, the A2 slice 2 comment). `(+ (double a) b)` makes a Double, which prints `5.0`.
    **Kernel-port edit:** five rows, `prog:vs.core/rt-js-add`, `-sub`, `-mul`, `-div` and `-neg` (`jsv_*`). Each boxes
    the f64 operation with `runtime_box_f64`, as the emitter's JS-model arithmetic does (its unary minus is
    `f64.neg`, `jit_wasm.vs` `0x9a`). The rows above call them, and `core.vs` declares them.
  - **Found: `=` of a Double and a long literal.** Clojure's `=` is false across the two classes. The census's `eq`
    class lists only float-literal operands and `/` results, so these were found by reading:
    - `prog--zero?` and the zero-divisor tests of `mod`, `rem` and `quot` use `num-zero?` (the kernel's sign test,
      true of 0, 0.0 and -0.0).
    - In format, `prog-h-fmt-double-hash`, `prog-h-fmt-float`, `prog-h-fmt-decfloat` and `prog-h-fmt-hexdbl` use
      `num-zero?`. Without it, `%h` of -0.0 would answer 0 where the JDK answers -2147483648.
    - `prog-h-fmt-bits64` (`%x` and `%o` of a long) recurred its low half as `(+ lq (* hr 268435456.0))`, a Double, so
      `(= l 0)` never held: an infinite loop without the marker. The multipliers are now the integer literals 2^28 and
      2^29.
    - `prog-h-fmt-utc`: `(* days 86400000)`, so the time of day is a long.
    - `prog-h-fmt-hexdbl` (`%a`) hands the fraction and a subnormal's significand to the digit loop
      (`prog-h-fmt-radix`), whose `(= u 0)` and string index need integers. Each is now `num-long`, and `(/ sh 2)` is
      `quot`.
  - **Left as is, by reading:**
    - `to-number-decimal`: no caller in the tree (`grep -rn`).
    - The `.charAt` host legs: a `vs.` namespace keeps the host leg (`java-lowering?` is false there).
    - The index splits `(bit-and q 4095)` / `(bit-shift-right q 12)`, the mmap and kstat byte reads, and the binary
      search's midpoint.
    - The range checks against ±9.223372036854776E18, the time comparisons, and `prog-h-rand-double`: double
      arithmetic in both models.
  - Nothing in this batch is measured beyond the probe above. The rows' answers wait for the L2 probe pair, which
    builds the kernel port with the corpus.
- **The hash ruling, applied** (coordinator, 2026-12-12 4:28 AM ET, on the 3:54 AM ET finding above). eve's hash
  stays. §2.1 names it D7, its row and §2.2's `(hash a)` row give eve's answers, and the test is renamed
  `hash-is-eves-scheme`. The test pins `(= (hash 1) (hash 1N))`, `(not= (hash 1) (hash 1.0))` and eve's five values
  as measured on 95a011ef. The frame-store emitter arm (a rung long: `i32.wrap_i64`, then a plain store, in both twins)
  is on L2's change list by the same message.

### N.6 item 2, 2026-12-12 (begun 4:42 AM ET): the marker's readers, written on `ts/unit-n-n4`, NOT BUILT

- **Batch 48** (`analyzer.vs`; static reading only, nothing runs until L2's probe pair):
  - `text-chars-ns?` is deleted, along with its row in the file's `declare` list. Each of its five readers tested
    `(and (text-chars-ns? ns) (not (cljs-lowering? ns)))`, and now tests only the CLJS dialect: `subs-call-name`,
    `num-literal-node`, `quote-num-kind`, `text-full-name` and `text-core-name`.
  - `num-ns?` is now `(not (cljs-lowering? ns))`, as §7 Q1 says.
  - `fn-arities-error` checks every namespace.
  - `gd-site?` is `(java-lowering? ns)`. The 3-operand `.indexOf` / `.lastIndexOf` arm and the three string arms of
    `java-served-node` (`charAt`, `substring`, 2-operand `indexOf` / `lastIndexOf`) keep only `java-lowering?`. That
    is §7 Q4; `java-served-node` is reached only under `java-lowering?`, analyzer.vs 5245.
  - The comments that described the marker's rule now describe the rule as it stands.
  - **Still on the marker:** `vs-declare-lang`'s gate (analyzer.vs 2061, §7 Q2), `user-def-meta?` (1984, §7 Q3), and
    `nsc-lang?` itself (`analyzer_scope.vs`). The 13 corpus files keep their markers until those two are settled.
- **Q2, measured (4:44 AM ET): the registry the recommendation names does not hold the names.** The corpus declares
  594 names it never defines:

  | file | declared | no def in the file |
  | --- | --- | --- |
  | `core.vs` | 1,915 | 555 |
  | `analyzer.vs` | 418 | 25 |
  | `analyzer_scope.vs` | 4 | 4 |
  | `jit_wasm.vs` | 104 | 6 |
  | `wasm/backend.vs` | 46 | 2 |
  | `jit/runtime_abi.vs` | 3 | 2 |

  Measured with a `perl` token count of `(declare …)` lines against `(def… name` lines; core.vs's 555 is above the
  spec's 488, because this tree adds N.2's and N.6's kernel rows. None of core.vs's 555 is a `;;@arity` name (`comm`
  of the two sets: 0). They are kernel `prog:` exports (`rt-*`, `num-*`), read by the link from the template's ground
  rows, and stub names (`.unresolved-callees`, 97 lines: `am-assoc-arm`, `host-chunk`, `cons-cell` …), which no module
  defines and the link binds to a name-throwing stub. The link's registry is the running table, which `st_open`
  (boot.vs 1655) opens for one link from the root cell at 65508. Analysis has no call into it today. core.vs uses 498
  of the 555 names at 9,829 bare sites (token count); 57 are declared and never used.
- **Q2, the two ways it can go** (asked of the coordinator at 5:00 AM ET):
  - **(a) Spell each such name qualified** (`vs.core/rt-js-add`), and delete its declare. The qualified arm makes the
    var node the language declare made: `make-var-node` of the interned `"vs.core/rt-js-add"`. For a `vs.` namespace
    `java-static-name` answers the plain `c/m` (analyzer.vs 20154–20163), and `unknown-alias?` is false for the
    namespace's own name (23074). So the records keep the same calls. There is no kernel change and no bootstrap
    step. It is the rule every other namespace already uses for a name another module serves: the link names it, and
    under `VS_UNRESOLVED=strict` it is refused. The cost is the text: 9,829 sites in core.vs, rewritten mechanically.
  - **(b) A kernel call that analysis can make** (`__vs-link-serves?`). It would answer from the running table's
    ground rows and core members, as `lk_core_serves` does, and `unresolved-served?` would consult it. This is a
    boot.vs change that the compiling pair must already carry. It answers by the compiling pair's table rather than
    the linked one's. The stub names are in no table, so they still need (a).
  - **Recommendation: (a)**, because it is checkable by reading and changes neither the kernel nor the link.
- **Q3 needs a mechanism that does not exist.** "Built lazily from the record when `meta` asks" covers `{:ns :name}`
  today: core.vs's `meta` makes those two from the var's name. `:arglists` and `:doc` are built only by
  `user-def-meta?`'s eager path, which cost c0343 124 → 248 ms when the shims took it. Nothing in the tree builds them
  lazily. Asked of the coordinator at 5:00 AM ET. **Recommendation:** every namespace takes the eager path, with
  c0343 measured at L2 as the gate. If c0343 grows, the lazy builder is new work and is priced before it is written.
  How much metadata the corpus's defs would carry on that path is not measured.

### N.6 item 3, 2026-12-12 (4:48 AM ET): the frame store of a rung long, written on `ts/unit-n-n4`, NOT BUILT

- **Batch 49** (`jit_wasm.vs`, its twin in `wasm/backend.vs`). This is on L2's change list by the coordinator's ruling
  (2026-12-12 4:28 AM ET). In the one model `(int x)` of a long is a long, which ops 32 and 33 type 0xF2. So the corpus's
  `(frame-set-slot-int d i (int n))` hands the store an i64 that the rung keeps unboxed. `w5-value-mt` reads that
  value as host (jit_wasm.vs 2701), so it took the store through the tally leg `r.ss`, with the value boxed and then
  unboxed.
  - The scope-frame arm now has three cases:
    - a value whose static type is i32 is stored plain, as before;
    - a value with `(w5-rung-mt v env)` = 0xF2 is emitted as the rung's i64, then `i32.wrap_i64` (0xa7), then stored
      plain;
    - anything else goes through `r.ss`, as before.

    A number has no custody, so the second case is the first case's. The DSL twin gains `rlong?` beside `raw?`. It
    tests only when `raw?` is false, and its arm is `(wasm/i32-wrap-i64 <d-emit-rung … 0xF2>)`.
  - The frame without a scope (the `do` arm, and the twin's second `let`) is unchanged. It reads the operand through
    `w6-emit-host-operand-unboxed`, which boxes a rung long and unboxes it again. That is still the right int, but
    slower.
  - Checked by reading only: `w5-rung-mt` (3793), `w5-emit-as` (4917) and `w5-op` (4946) are defined above the arm.
    `d-emit-rung` takes `[cx node env target]` and returns a form, not a pair (backend.vs 788, 1702). Nothing runs
    until L2's probe pair.

### N.6 items 4–6, 2026-12-12 (4:50 – 5:00 AM ET): the scripts, the docs, the tests, written on `ts/unit-n-n4`

- **Batch 50.**
  - **Item 4, the scripts that do not wait on Q2:**
    - `scripts/check-member-arity` selects the corpus by a list (`CORPUS`, the 13 files of `toolchain/vs-build.vs`)
      instead of the marker regex. That regex matched 10 files: compiler_utils, backend and encode carry the marker
      after a docstring with parens, and `[^)]*` stopped there. MEASURED with `python3 -I scripts/check-member-arity`:
      before, PASS over 10 files with 43 exactly-eight and 70 rest arms; after, PASS over 13 files with 0 offenders,
      45 exactly-eight and 70 rest arms.
    - The `check-compiler-lints` self-test prelude is `(ns vs.macros)`.
    - `toolchain/chain`'s `ns_form` fatal on an unmarked half was dropped here, then restored by the next commit:
      `nsc-lang?` still drives `user-def-meta?`, so the check guards something until N.6 item 2 deletes it. Its
      retirement is its own commit then (C, 4:53 AM ET, item 3).
      That commit is the one after 2a75ed12a, which deleted `nsc-lang?`.
    - `src/repl/gen-vocab.py` names no marker (grep: 0), so it needed no edit.
    - Held for Q2: `scripts/vs-wasm-leg` (a carried namespace keeps its declares under the marker) and `compose.vs`
      `lang-ns-src?` [packs].
  - **Item 5, the docs.**
    - `docs/semantics.md` states one model. Its strings table names the byte functions. The compile refusals check
      every namespace but a CLJS-dialect one. The 32-bit bit operations are the CLJS dialect's.
    - `docs/abi.md`'s strings paragraph and `docs/maintenance.md`'s check-lang-marker row are reworded.
    - The history pages (binary-native, chicory-selfhost ×3, cohost-in-vs K6, w4d's battery receipt, wave8-perf P3)
      say "language-marked" where they spelled the marker. No sentence's meaning changed.
    - Measured: `git grep -l` of the marker over `*.md` outside docs/type-system and docs/receipts finds 0 files.
  - **Item 6, the tests.**
    - `test/vs/ns_marker_{clojure_prefix,js_prefix,opt_in}_test.vs` are retired. The two prefix files' nine
      assertions are each in `un_semantics_test.vs`, read row by row: lines 72, 77, 138, 198, 199, 163, 43, 191 and
      187. The opt-in file pinned the marked model, which no longer exists.
    - `merkle_eq_test`, `merkle_sorted_test` and `attestation_test` kept a marked first namespace to reach the
      language's strict-0 `=`. Their `eq` now names it, `(vs.core/= a b)`, in an unmarked namespace.
      MEASURED (pair 95a011ef, 4:54–4:55 AM ET): in an unmarked namespace `(vs.core/= 1 1.0)` and
      `(vs.core/= {:a 1} {:a 1.0})` answer true, plain `=` false, and a marked namespace's `=` true for both. The
      route is `num-full-name`'s `vs.core/` arm (analyzer.vs 20391), which answers the bare core name. The three
      restated files, run on that pair (from 4:56 AM ET): `merkle_eq_test` `VS-TEST: files=1 pass=1 fail=0
      walled=0`. `merkle_sorted_test` and `attestation_test` were still running at this commit; their lines go in the
      next entry.
    - `compile_refusals_test`'s `a-language-namespace-is-not-checked` became `no-namespace-is-exempt`: a `vs.`-named
      context gets Clojure's refusal. verify.sh's `c8-lang-ns` became `c8-vs-ns`, a refusal.
    - retirement-epochs' `binding_holds_shape_proof.vs` spells the core's raw rows `vs.core/+`, `vs.core/inc`,
      `vs.core/*` and `vs.core/<` in an unmarked `vs.hold-shape`. Its EXPECT row in `binding_holds_emit.py` is
      re-measured on L2's pair; NOT MEASURED here, since the module indexes may move by one.
  - Comments that spelled the marker are reworded in analyzer.vs (12), macros.vs (1), check-member-arity and chain.
    The analyzer comment on `=` records the probe above.
  - **What still carries the marker** (`git grep -l`, outside docs/type-system, docs/receipts and the seven declared
    exemptions): 17 files. They are the 13 corpus ns forms, `scripts/vs-wasm-leg`, `src/vs/main/compose.vs`,
    `src/vs/toolchain/records.vs` (after the re-stamp landing, N.4.7) and `src/vs/main/front.wasm` [packs]. All of
    them wait on Q2's answer, the landing or the packs.
  - **Q2, the other half, measured (5:00 AM ET).** The corpus also declares 1,923 names that it does define later:
    core 1,360, analyzer 392, jit_wasm 98, backend 44, macros 15, wasm_numtype 7, encode 4, and one each in reader,
    runtime_abi and wasm_builder. These are forward declares (`comm -12` of the declare and def sets). Under Clojure's
    `declare` each one makes a var that its def then binds. What they add to the `println` link is L2's gate to
    measure; it is not measured here.

### N.6 item 2, Q2, 2026-12-12 (5:02 – 5:50 AM ET): the link-served names spelled qualified, on `ts/unit-n-n4`

- **C's answers (4:53 AM ET).**
  - Q2: option (a). Its gate: every rewritten form compiles to the same module bytes. Each declare is deleted in the
    same commit as its sites, and §7 Q2's "the link's own registry" sentence is amended in that commit.
  - Q3: eager for every namespace, with c0343 measured at L2 as the gate. If c0343 grows, the lazy builder is part of
    L2.
  - Item 3: check-member-arity's list fix goes with its measurement, and chain's marker fatal is retired in its own
    commit. Batch 50 had been pushed (5:02) before I read this and folded the fatal's drop; 784ae0a1f restores the
    fatal (see above).
- **The two restated files still running at batch 50** (pair 95a011ef): `attestation_test` `VS-TEST: files=1 pass=1
  fail=0 walled=0`, rc=0 (it ended 5:04:51 AM ET); `merkle_sorted_test` below.
- **`merkle_sorted_test`, open** (C, 5:14: not batch 50's).
  - Provenance: pair 95a011effe3a3f6b (the main checkout's `bin/vs test`).
  - Restated (ts/unit-n-n4 a4c25f5a8): rc=124 at the run's 400 s bound, 4:57 – 5:04 AM ET.
  - Unchanged marked (ts/unit-n fe9c73c89): rc=124 at 300 s, 5:05 – 5:10 AM ET.
  - Its own header asks 120 s. The cause is not measured.
- **The rewrite.** Each name a file declares and never defines is a name the link serves: a ground row, a kernel
  export, a HOST arm, or a name-throwing stub. It is now spelled `<ns>/<name>` at every use, and its declare is gone.
  - Counted by the file's top-level `declare` and def-like forms:

    | file | names deleted from its declares | sites spelled | names used |
    | --- | ---: | ---: | ---: |
    | core.vs | 555 | 9,817 | 498 |
    | analyzer.vs | 25 | 3,351 | 23 |
    | jit_wasm.vs | 6 | 174 | 6 |
    | analyzer_scope.vs | 4 | 4 | 4 |
    | backend.vs | 3 | 3 | 1 |
    | runtime_abi.vs | 2 | 1 | 1 |
    | **total** | **595** | **13,350** | |

  - The tool was a scratch token scanner, an editing tool kept out of the tree. It rewrites a bare token outside
    strings, comments, char literals and the ns form. It leaves quoted data alone and reports it: 0 sites were inside a
    quote or a syntax-quote. A `__vs` name stays bare (`unresolved-served?` serves it by its tail, the var node the
    declare made): `__vs-long-overflow-throw?`, `__vs-session-exec?` ×2, `__vs-lit-intern`.
  - Why the node is the same: a declared bare name resolves at `nsc-resolve` (the namespace's def → `<ns>/<name>`).
    The qualified name takes the qualified arm (analyzer.vs 215–239; `java-static-name` answers plain `<ns>/<name>` in a
    `vs.` namespace). Both go through `num-full-name`, `text-full-name` and `subs-call-name` on the same string.
  - Comments that described the deleted declares now say the names are spelled qualified: core.vs's header and its
    head comment, analyzer.vs ×2, analyzer_scope.vs, jit_wasm.vs, runtime_abi.vs and backend.vs ×3.
- **The gate** (`vs build mint --serial --builder 95a011effe3a3f6b`, the six files at 784ae0a1f, then rewritten):
  - Before: 6,457 definitions and 20,028 stamps, check `stale 0 · doubled 0`. Wall 1,024.4 s (5:10:32 AM ET on), which
    includes the build tool's one compile; the sessions' wall-sum was 848.1 s.
  - After: 5:31:14 – 5:47:26 AM ET, 6,457 definitions. Its check reads `stale 2,776`, each line "its span matches no
    form of the current source": the check reads the tree, which still held the unrewritten source. They are exactly
    the 2,776 records whose `span` line changed, i.e. the rewritten forms.
  - **The comparison:** 6,457 records on each side, 6,457 equal, 0 differ, 0 missing, 0 extra. Equal means the
    `name`, `module`, `leaf` and `layout` lines, the `deps` file and every `.wasm` are byte for byte the same. So every
    one of the 2,776 rewritten forms compiles to the same module bytes. GREEN.


### N.6 item 2, the rest, 2026-12-12 (5:52 AM – 5:52 AM ET): Q3, Clojure's `declare`, `nsc-lang?` deleted, on `ts/unit-n-n4`, NOT BUILT

- **Q3, as C ruled (4:53 AM ET).** `user-def-meta?` is `(if ns (not (nil? (nsc-name ns))) false)`: every named
  namespace's defs carry Clojure's metadata. Its other readers take the program behaviour in every named namespace too.
  They are the literal duplicate-key refusal (`literal-dup-node`), metadata on quoted data (`quote-meta-wrap`,
  `lit-meta-wrap`), `opt-allow-unresolved-ns?`, VS_TUPLE's two opt-ins (off unless the variable is set) and the
  defmacro arm's comment. §7 Q3 is amended to what ships.
- **`declare` is Clojure's everywhere.** `vs-declare-lang` and its branch in `vs-analyze-expansion` are deleted.
  The 595 link-served names it stood for are spelled qualified since 83db047f5. The 1,923 it still covers are forward
  declares of later defs.
- **`nsc-lang?` is deleted** (analyzer_scope.vs), with its last two readers. Nothing in the tree's sources names
  it (`git grep` over src, toolchain, scripts and test, outside the red test and history comments).
- docs/semantics.md's first section is headed "One model in every namespace". un_one_path_test's
  `semantics-md-has-one-model` forbids the old heading.
- **Checked statically, for L2's sake.**
  - `opt-allow-unresolved-ns?` is now true for the corpus. A scan of the 13 files for a one-segment lowercase prefix
    that the file's ns form does not alias finds only `js/` (core 123 sites, macros 17), which its own arm takes
    before the alias test, and `wasi/` 22 and `mmap/` 116 in core, which the test exempts by name.
  - The harvest's "defines a name twice" refusal counts def words only (session.vs `def-words`), and `declare` is
    not one.
- **NOT MEASURED, L2's to read:**
  - what the records layout makes of a corpus declare's unit;
  - whether a corpus map literal has two equal keys, or a quoted datum carries metadata that the new arms now read;
  - c0343. Its growth is already measured with the shims as program namespaces (124 → 248 ms, the comment at
    `user-def-meta?`), and N.4 made the shims program namespaces. So by rule 22 the lazy builder is foreseeable.
    Asked of C before L2's list is frozen.

### N.6 item 1, the markers, 2026-12-12 (5:56 – 6:00 AM ET): dropped from the corpus and its two carriers, on `ts/unit-n-n4`, NOT BUILT

- **The 13 corpus `ns` forms** lose their attr-map's marker (13 lines, nothing else): reader, ir, analyzer_scope,
  macros, analyzer, core, jit/wasm_numtype, jit/wasm_builder, jit_wasm, jit/runtime_abi, compiler_utils, wasm/backend,
  wasm/encode. toolchain/chain's check that refused them was retired in df52a21a7.
- **The two carriers that tested for it** lose that test: compose.vs `lang-ns-src?` is deleted, and `carried-data`
  and `top-level-defs` carry `(ns <ns>)` and the value defs only, never a declare. scripts/vs-wasm-leg `carried_data`,
  their twin, does the same. With the corpus unmarked, the deleted branch could not fire, so their output for the
  corpus is what the marker drop alone makes it. The front is compiled from compose.vs, so its `front.sources` row
  and the committed front seed are now stale: both are the pack builder's, at L2's landing.
- **What the current builder (95a011ef) does with an unmarked corpus file:** its program model, i.e. Q3's def
  metadata and Clojure's `declare`. That is the one model the new analyzer has.
- **Carriers left** (un_no_marker_test's source paths, `git grep -l`): `src/vs/toolchain/records.vs` (after the
  re-stamp landing, which C's branch builds on it), the front seed (packs), and the 7 declared exemptions. 23 tracked
  files carry the text in all, the other 12 under docs/receipts and docs/type-system, which the doc check exempts.
- **NOT MEASURED yet, next:**
  - Q3's cost, one corpus file per fresh session (C's 5:35 AM ET condition): run on copies, marked and unmarked,
    since 5:56:47 AM ET.
  - Whether a program that requires vs.analyzer composes and runs with the carry as it is now. Before the marker,
    the 2026-12-04 measurement had every such file refuse at `make-vector`. Q2 spelled that name
    `vs.analyzer/make-vector`. One such test (lu_noret_test) runs on the current pair after Q3's run.

### Q3's corpus cost, measured, 2026-12-12 (5:56 – 6:34 AM ET): one file a session, pair 95a011ef

- **C's rulings this hour** (mailbox out/un.md):
  - 5:35 AM ET: no objection to a session compile of the corpus without a probe pair or records, on one condition:
    one file per session, a fresh session each, with each file's last P row's pages logged beside its E-row count.
  - 5:56 AM ET: "(a), as my 4:53 answer already said for this case (if c0343 grows, the lazy builder is part of L2,
    fixed there). Measure first … The source at run time stays in band: the def's own record. Its module carries the
    :arglists / :doc data as a literal (or a builder fn) in the SAME module, and meta reads it when asked. No module
    per defn, and no side file or JSON beside the records (CLAUDE.md rule 26). If that needs a record-format change,
    name it in your change list before L2 freezes."
- **The run.** `vs build mint --serial --builder 95a011effe3a3f6b`, which compiles each file in its own fresh session.
  - Marked: the 7 files without a baseline ran 5:56:47 AM ET on, at df52a21a7, E 0.
  - The other 6 are the Q2 gate's "before" sessions (784ae0a1f). They are byte-equal per form to today, except for
    2a75ed12a's few analyzer forms.
  - Unmarked: all 13 copies with the marker removed (4ec92293a's sources), 6:02:21 – 6:34:07 AM ET.
  - The runs' notes and logs are in the session scratchpad, not the tree.

  | file | modules | last P pages | session wall s | E rows |
  | --- | --- | --- | --- | --- |
  | analyzer | 3,175 → 4,744 | 9,617 → 12,561 | 318.4 → 513.9 | 15 |
  | core | 6,108 → 8,965 | 10,913 → 14,721 | 261.8 → 411.2 | 4 |
  | jit_wasm | 2,722 → 4,063 | 6,897 → 9,073 | 179.3 → 291.5 | 3 |
  | macros | 1,276 → 1,905 | 5,601 → 6,465 | 222.6 → 402.4 | 3 |
  | backend | 660 → 962 | 2,817 → 3,153 | 63.6 → 93.5 | 0 |
  | runtime_abi | 354 → 529 | 1,201 → 1,345 | 11.1 → 24.9 | 1 |
  | analyzer_scope | 320 → 481 | 1,217 → 1,361 | 14.1 → 22.4 | 0 |
  | encode | 357 → 527 | 1,633 → 1,809 | 30.5 → 47.6 | 0 |
  | ir | 220 → 325 | 1,025 → 1,137 | 7.2 → 38.3 | 0 |
  | reader | 241 → 365 | 1,233 → 1,345 | 12.7 → 20.1 | 0 |
  | wasm_builder | 261 → 395 | 1,057 → 1,201 | 9.7 → 19.1 | 0 |
  | wasm_numtype | 99 → 148 | 897 → 961 | 4.1 → 5.7 | 0 |
  | compiler_utils | 64 → 96 | 817 → 833 | 1.5 → 2.6 | 0 |
  | **corpus** | **15,857 → 23,505 (×1.48)** | peak 14,721 (core, 920 MiB) | **1,136.4 → 1,893.2 (×1.67)** | **26** |

  - Every defn becomes two modules. One is its def. The other is the `prog-h-def-meta!` statement its top-level `do`
    unrolls into (boot.vs stage 4). In analyzer_scope, 163 forms make two modules and 155 make one; marked, every
    form makes one.
  - No session came near 2 GiB (32,768 pages).
- **Found: the 26 E rows are the program-runtime arms.** 24 are `No such namespace: System` (getenv,
  currentTimeMillis, nanoTime) and 2 are `… Thread` (core.vs's `Thread/sleep`).
  - In a `vs.*` namespace the program model has no java lowering. So `unknown-alias?` refuses the class before
    `java-static-name` keeps the arm as spelled. This is the gap front.vs's header measured on 2026-11-23.
  - The new analyzer refuses them the same way (static reading). So would L2's first generation, which the builder
    before it compiles.
  - item 2's static scan (above) looked only at lowercase one-segment prefixes, which is why it missed them.
  - The fix, written and held as a patch for C's answer on where it lands (mailbox in/un.md 6:17 AM ET, Q-N1/Q-N2):
    analyzer.vs's alias arm (line 209) takes `(not (vs.analyzer-scope/java-arm? (string-concat-3 sNs "/" nm)))`, so
    a JAVA-ARMS name reaches the arm it reached under the marker.
- **NOT MEASURED yet:** what the records layout makes of a meta statement and of a corpus forward declare, which is
  now Clojure's `(def x …)` root. A mint of the 8 files with no E row is writing records (6:34:48 AM ET on).

### The records mint of the unmarked corpus, and the lazy builder's design, 2026-12-12 (6:34 – 6:50 AM ET)

**The records** (the 8 unmarked files with no E row; builder 95a011ef, one fresh session per file, 6:34:48–6:39:47
AM ET):
- E 0. RECORDS-CHECK: definitions 1079, stale 0, doubled 0.
- Units and skipped counts are equal to the marked mint, file for file.
- 614 of the 614 records the two mints share differ. In the ones read (vs.compiler-utils/acc,
  vs.wasm.encode/limbs-divmod, vs.wasm.backend/d-emit-as), fn.wasm is byte-identical. The record gains a second
  module, `module meta meta.wasm … kind=0`: the `(vs.core/prog-h-def-meta! (var f) (merge …))` statement, with about
  16–20 leaves and 6 more deps. Every def has one: 1,079 meta modules for 1,049 fn and 30 value defs.
- records.vs `linkstream` writes every module of a record into the builder link, so each meta module would be linked.
  That is the ×1.48 of the Q3 table.
- A forward-declared name (d-emit-as, one of backend.vs's 15 declares) has one record: the defn's fn and its meta,
  with no :declared. The declare's own unit is not in the records.
- The coordinator's 6:39 AM ET answer: ×1.48 modules and ×1.67 session wall is too much to land eager; go ahead with
  the lazy builder, and post its design before writing it.

**What the eager statement does today**, from the source (analyzer.vs vs-def-core, the `make-do-node` after the def;
core.vs prog-h-def-meta!):
1. it sets the var's metadata: {:ns :name}, the name's reader metadata evaluated, :doc, a defn's :arglists and
   attr-map, and :declared;
2. :dynamic makes the var bindable at load (rt-var-dynamic!);
3. prog-h-def-var! notifies a watched var's watches (UP1 D1);
4. the def answers its var (`(var? (def one 1))` in a deftest body);
5. a def with no metadata still takes `(prog-h-def-var! (var f))`, so every def root has the second statement.

The marked corpus did none of the five. Its vars took {:ns :name} on first read (core.vs prog-h-var-meta), with
:doc / :arglists for clojure.* names from THE DOC TABLE: printed text, read when asked (prog-h-doc-meta,
prog-h-misc-read1). MEASURED 6:49–6:50 AM ET, pair 95a011ef: `vs -e '(defn f [] 1)'` prints `#object[fn]`, in `user` and
in a vs.* namespace. So (4) is not what eval prints for a def today.

**The design** (for the coordinator's yes; no code written). It follows THE DOC TABLE's shape: printed text in band,
read when asked, now in the def's own module.
- **A, the analyzer** (vs-def-core). A top-level def root takes no second statement when all of these hold:
  - its metadata is constant data: :doc, :arglists, and a reader map or attr-map whose values are strings, numbers,
    keywords, booleans, nil, symbols or quoted forms;
  - it is not :dynamic;
  - it is not a def that loads now (`mx-def-loads-now!`: a macro);
  - its name has no earlier def or declare in the same unit, so a watch added to a declared var still sees the def
    (UP1 D1).

  The def node carries that metadata as one printed string. Every other def keeps today's statement, unchanged. A
  nested def (not a root) keeps today's `do`, which costs no module.
- **B, the emitter.** Every def root's module takes one more function, `$meta () -> i32`, exported, whose body is
  `global.get` of one more leaf: the printed metadata. That is one global import, one function and one export. There
  is no call and no collection ABI, so every framer takes it the same way. The framers are runtime_abi.vs
  def-module-for's six: wmulti, wretclo, wuni, wxc, wext and the def_store frame. Rows for L2's list: those framers,
  or the module finisher they share if they share one (not read yet).
- **C, the records.** The text is one more `leaf fn k "…"` line, and the record loses its `meta` module. No new record
  line, no side file. Read at 6:50 AM ET: records.vs reads no module's exports (`export` appears only in
  `export-of`, a kernel port's `:export`), and it refuses only a global or data section (records.vs:1771). So a
  second export passes as module bytes.
- **D, the link** (boot.vs). The link reads only `$entry` today (the export walk after THE HOIST). It would register
  `$meta` under a private name: 0x01 "mt" followed by the def's name, at arity 0. The precedent is 0x01 "va" + name
  ($lk_isva). The name goes in the table `fn-fi(name, n)` reads, and the dropped-member rule must keep it, since no
  direct call reaches it. Rows for L2's list: the export walk, the row fill, the keep rule.
- **E, the core** (core.vs prog-h-var-meta). Today it builds {:ns :name} when a var has no metadata. When the var's
  metadata is nil, or only a declare's {:declared true}, it would ask the image for 0x01 "mt" + `<ns>/<name>`. On a
  hit it calls it, reads the text with prog-h-misc-read1, merges it over {:ns :name} and CASes as today. Not read
  yet: whether core.vs reaches fn-fi, or which program-runtime row it would call. That is a kernel row for L2's list.
- **What it keeps:** (2) and (3) stay eager by rule A: a var can only hold a watch before its def when a declare or an
  earlier def made it, and such a name keeps its statement. (5) goes. (4), the printed value, is unchanged: see the
  6:49 measurement.
- **L2's gate.** User records change: a def root's record loses meta.wasm, and its fn.wasm gains `$meta` and a leaf.
  So "user programs compile to byte-identical records under L1 and L2" cannot hold for def roots, and it holds for
  every other unit. This needs the coordinator's ruling on the gate's L2 form: for example, byte-identical except
  each def root's fn.wasm, compared with `$meta`, its leaf and its export removed.
- **To measure before L2 freezes:** modules and session wall per file, with the lazy builder, against the marked
  baseline in the Q3 table (the target: the same module count). And how many defs stay eager by rule A: 7 `:dynamic`
  lines, 0 attr-map defns and 427 `(declare` lines in the corpus by grep, before 6:49 AM ET, which is a grep and not a
  measurement. If most of the 427 stay eager, the other choice is the coordinator's: make a declared name lazy too, and
  give up a watch on a declared var seeing the def.
- **No size of the work is quoted.** It is unknown until B, C, D and E's "not read yet" are read (rule 19).
- **Correction, 6:51 AM ET:** this entry first went out (95659e979) with three times that were not read from the
  clock: "6:55" for its end, "6:52" for the `vs -e` measurement and "6:50" for the grep. The clock read 6:49 before
  the measurement and 6:50 after the commit. The times above are now the clock's.
- **lu_noret_test, the carry without declares** (entry 6:53 AM ET): `VS_ENGINE=wasmtime bin/vs test
  test/vs/lu_noret_test.vs` on ts/unit-n-n4 839f3a963, builder 95a011ef, 6:52:06–6:53:31 AM ET:
  `WALLED(compile rc 1: X 2 0 1889 No such namespace: System)`. The test requires vs.reader, vs.analyzer and
  vs.analyzer-scope, whose carried sources no longer have the marker (4ec92293a). So the compile meets Q-N1's
  refusal, and 95a011ef's analyzer lacks the fix (0c6c7df05, for L1). Whether the carry without declares resolves
  `vs.analyzer/make-vector` is still NOT MEASURED. It is re-measured on the first pair that carries Q-N1.

### The lazy def-metadata builder written (A, B, D, E), its gate tool, and L2's change list, 2026-12-12 (7:02 – 8:13 AM ET)

**The coordinator's rulings** (out/un.md, verbatim):
- 7:02 AM ET:
  - "The design (6:51): yes. The metadata is a leaf in the def's own module, read when asked: in band, no side
    record. Rule A's four conditions as written. The private name 0x01 "mt" + name, as the "va" precedent."
  - "E's kernel row (an rt-* that answers a member's value for a name, or nil) goes on L2's list by name."
  - "Gate form (2): yes. Every other unit's record byte-identical; each def root's fn.wasm byte-identical once $meta,
    its leaf and its export are removed. The removal is a .vs tool, no Python or bash."
  - "Declares (3): a declared name stays eager. Clojure's watch on a declared var sees the def. Report how many defs
    stay eager by rule A's fourth condition, counted from the mint's records, not grep."
  - "On my defect list, not L2's: vs -e '(defn f [] 1)' prints #object[fn]; Clojure prints #'user/f."
- 7:46 AM ET:
  - "D/E: (a), register at load. It changes no table format (docs/abi.md) and no session install, and costs one call
    and one registry write per lazy def against a whole module per def today."
  - "Condition: the probe pair measures it. Report the load cost (the front's start and a core-heavy program's start,
    on the probe pair against main) beside the module count and compile wall. If the load cost is measurable, say so
    with the number and we look at (b) then."
  - "Rule A's narrowing (numbers, symbols other than :tag, sets, chars, regexes stay eager): yes. Read back must equal
    what was written."

**A and B, the compiler half (e0a8649b4, 7:33 AM ET; tier 1 green; NOT RUN).** The commit message has the rows. Two
refinements of the design, both narrower than it (the second is the narrowing C approved at 7:46):
- A root is a standing top-level `def` / `defn` / `defn-` form, marked by ses-top-unroll (THE SESSION's top-level
  unroll) and taken once by vs-def-core. A compile outside THE SESSION marks nothing, so its defs stay eager. A def
  inside a macro's expansion that is not one of those three forms (defonce, defmulti, defrecord …) stays eager.
- Constant metadata is strings, keywords, booleans, nil, a symbol or form under a quote, and :tag's symbol. A number,
  a char, a regex and a set keep the statement (the printer does not print them back yet), and so does an unquoted
  symbol other than true / false / nil.
- B: every def root's module takes `$meta () -> i32`, exported, whose body is `global.get` of one more leaf, the
  printed metadata.

**D and E, the run-time half (19cea2973, 8:03 AM ET; tier 1 green; NOT RUN).** C's (a):
- **D, the link** (boot.vs, a kernel port). lk_prog's export walk reads `$meta` beside `$entry`. A def's module (its
  def word, or a value def's store leaf) that exports `$meta` gets one more entry, run as a value def's store is:
  `key · call $meta · call d.s · drop` (d.s is vr-set). The key is the new `$lk_mtkey`'s: 0x01 "mt" + the def's name,
  written in the link's own allocation and interned with `kernel/string_intern` (boot.vs:109), as THE INSTALL interns
  a bundle's leaves; lk_note puts it in the K-list. One arm serves every link: a program's, a pair's and THE
  SESSION's delta (`$lk_delta`'s driver runs the same entries; read 7:58 AM ET).
- **E, the core.** program_runtime.vs (a kernel port) gains `rtmetadefkey`, export `prog:vs.core/rt-meta-defkey`:
  01 "mt" + x, built from its own literal (`mklit 7630081 0 3`), as rt-meta-strkey's is, since a core.vs literal
  that starts with byte 01 reads as a symbol. **This is the kernel row C's 7:02 ruling puts on L2's list by name.**
  The lookup itself is an existing row: `vs.core/rt-var-find` (f1165, `vars/vr-find-str`) answers a registry value
  for a name, or nil; core.vs already uses it for private keys (" vs-at-exit", " vs-task-micro"). core.vs
  prog-h-var-meta, when the var has no metadata, reads `(rt-var-find (rt-meta-defkey "<ns>/<name>"))`; on a hit it
  reads the text with prog-h-misc-read1 and merges it over {:ns :name}, before the doc table and the CAS, as the
  eager statement merged.
- rt-meta-strkey (f1167) keys string metadata as 0x01 "mt:" + text. A namespace name never begins with ':', so
  0x01 "mt" + ns/name never equals one of its keys.
- THE LAZY INSTALL keeps a session fn def pending until a request's leaves name it (`ses_nmatch`), so a session def's
  text is stored when the def is installed; `(meta #'f)` names `f` and installs it first. Read, not measured.
- **The REPL re-def, read and not measured.** The analyzer's `ns-registry` atom (analyzer_scope.vs:231) is never reset,
  and THE SESSION reads its load namespace's context from it. So a re-def in a later request sees the earlier def,
  stays eager by rule A's fourth condition, and resets metadata and watches as Clojure does. The probe pair measures
  it, one request each: `(defn f "a" [] 1)` · `(:doc (meta #'f))` · `(defn f "b" [] 2)` · `(:doc (meta #'f))`.

**The gate tool, `toolchain/meta-strip-compare.vs`** (C's gate form (2); 04576d45e, ab09d9157, 677704c96). It walks two
records trees, `<eager> <lazy>`, root / ns / def:
- A record that is lazy in the second tree (no `meta` module where the first has one) must: match the first record's
  lines once the meta lines and the new leaf line are dropped; have a fn.wasm byte-identical to the first's once the
  strip removes `$meta`'s body, its function and export entries, its leaf's global import when no other body reads it,
  and its type when no other function uses it; have the same files less meta.wasm, every other file identical; and
  name no new dep (each dropped dep is counted).
- Every other record must be identical file for file; it prints `STAYED-EAGER <ns>/<def>` and its meta module's
  keyword leaves.
- `RESULT PASS|FAIL records N lazy N stayed-eager N differ N deps-dropped N`; exit 0 PASS, 1 FAIL, 2 a usage or input
  refusal. The roots are read from the guest root (the working directory): an absolute host path outside it reads as
  no directory (MEASURED 7:48 AM ET).
- `scripts/check-symbol-fence` lists it as a record-module reader (tier 1 refused it without the entry).

**Its tests** (pair 95a011ef, `bin/vs run`, each alone in the background with a log). The tool is unmarked, so on
95a011ef it meets Q-N1 (RUN-TRIP "No such namespace: System"); the tests ran a scratch copy with the marker added and
nothing else changed. The trees are copies of the unmarked records mint above (1,079 records), plus one hand-made
record, `zz.test/synth`, whose `$meta` uses a type no other function uses:
- `eager eager`: `RESULT PASS records 1080 lazy 0 stayed-eager 1080 differ 0 deps-dropped 0`, rc 0, 127 s
  (7:49 AM ET).
- The lazy tree: `vs.wasm.encode/binop%3f` made lazy by hand (its fn.wasm rebuilt through `wasm2wat` / `wat2wasm
  --enable-all`, a byte-identical round trip, with `$meta` and its `{:private true}` leaf added; its record's meta
  lines, meta.wasm and four meta deps removed), and `zz.test/synth` likewise.
- **A trip, and its re-derivation.** The first version's strip called `vs.core/byte-subs` and `vs.core/byte-count`,
  and the run stopped with `RUN-TRIP form 460 vs.core/byte-subs` (a debug copy: `form 449 vs.core/byte-count` at the
  first call; MEASURED 7:56 AM ET). Re-derived at 8:10 AM ET, it is no defect: the byte functions are N.1's
  (9f7892f39, unit N's L1, `ts/unit-n`; not on the re-stamp landing's branch: see below), origin/main 1a649fd6b's
  core.vs defines neither, and main's vs.toolchain.bytes calls neither, so pair 95a011ef has no such names. (The
  7:56 reading, "the same calls run inside library namespaces", was wrong: those namespaces are served as main
  compiled them, without the calls.) The tool must run on a pair before L1 as well as after it, so the strip now
  writes the module as pieces, ranges of the input and encoded LEBs, with `b/leaf` and `b/put8`, and reads bytes
  with `.charCodeAt`.
- `eager lazy`, the rewritten strip: `RESULT PASS records 1080 lazy 2 stayed-eager 1078 differ 0 deps-dropped 5`, rc 0,
  201 s (ended 8:05:42 AM ET). The five dropped deps: binop%3f's `vs.core/prog-h-def-meta!`, `rt-kvmap-own`, `rt-ns-of`,
  `rt-var-of-fn`; synth's `rt-var-of-fn`.
- `eager neg` (the lazy tree with one byte appended to `vs.wasm.encode/b%21/pos`):
  `meta-strip-compare: DIFFER vs.wasm.encode/b%21 pos differs` and
  `RESULT FAIL records 1080 lazy 2 stayed-eager 1078 differ 1 deps-dropped 5`, rc 1, 147 s (ended 8:08 AM ET): the
  one changed file and nothing else.
- `eager eager`, the rewritten strip: `RESULT PASS records 1080 lazy 0 stayed-eager 1080 differ 0 deps-dropped 0`, rc 0,
  136 s (ended 8:10:26 AM ET).

- These STAYED-EAGER counts are of a hand-made tree over the eager mint, so they are not rule A's count. That count is
  read from the lazy mint, which needs L2's builder.

**L2's change list (rule 22), frozen for the coordinator's one probe pair.** `ts/unit-n-n4` at 677704c96 against
L1 (`ts/unit-n` at `fe9c73c89`): 748 files, +14,231 / −12,881 lines (`git diff --shortstat fe9c73c89..677704c96`).
The 18 commits of `1a649fd6b..fe9c73c89` are L1's, which lands first (C, 8:50 AM ET, below). It carries, and nothing
else:
1. **N.4, the non-corpus sources leave the marker** (6817a53d5 … 64f113388, batches of N.4.1–N.4.7 with their
   corrections; "written, NOT VERIFIED" in each title): 82 `src/vs` libraries outside the corpus, the kernel,
   the toolchain and the front; 53 `src/vs/toolchain` sources and the `toolchain/` tools; 236 shims under `src/java`,
   `src/js`, `src/goog`, `src/clojure`, `src/cljs`; 72 files of `src/edit` and `src/veil`; 25 of `bazel/rules_vs`;
   `src/engine`, `vendor`; tests and fixtures. bab9e174e (check-compiler-lints reads a qualified prog row).
2. **N.5, the kernel ports** (0b183069d, 2915ab15f, f9088c4ae): 49 `src/vs/kernel/wasm/*.vs` files, the five
   assembled ports among them (boot.vs, slab_io.vs, vars.vs, program_runtime.vs, closures.vs), and 10 files under
   `test/kernels` and `test/eve-kernel`. N.5's own edit kept every port's emitted WAT byte-identical (2915ab15f);
   batch 47 (item 3) and D and E (item 8) then add rows to program_runtime.vs and boot.vs.
3. **N.6, the corpus** (118a03808, 01442b67f, af6cd26de, 440db51da, 8edce7d1b, 30c868cd2, 11401fc25): all thirteen
   corpus files rewritten by §2.6; the analyzer's marker readers; eve's hash as §2.1's D7; the emitter's
   `frame-set-slot-int` arm for a rung long (30c868cd2, the row C put on L2's list).
4. **N.6 items 4–6** (a4c25f5a8): the scripts, the docs, the tests.
5. **N.6 item 2** (83db047f5 Q2, 2a75ed12a): link-served names spelled qualified and their declares deleted; Clojure's
   declare; `nsc-lang?` deleted; def metadata in every namespace.
6. **The marker dropped** (df52a21a7 toolchain/chain's check retired; 4ec92293a the thirteen ns forms and their two
   carriers). 784ae0a1f's restore is superseded by df52a21a7.
7. **Q-N1** (0c6c7df05): already in the re-stamp landing as `1dcc8bef54c` (`claude/brave-babbage-fnyrq0`).
8. **The lazy def-metadata builder**: A and B (e0a8649b4), D and E (19cea2973), with the kernel row
   `prog:vs.core/rt-meta-defkey` (program_runtime.vs `rtmetadefkey`).
9. **The gate tool** (04576d45e, ab09d9157, 677704c96) and its symbol-fence entry.

Kernel ports in it: the five assembled ports and 44 more kernel `.vs` files. Corpus files: all thirteen. Front sources:
13 `src/vs/main/front.sources` rows change (`src/vs/cli.vs`, `src/vs/host.vs`, `src/vs/base/crypto.vs`,
`src/vs/cljs/json.vs`, `src/vs/main/compose.vs`, `src/vs/main/read.vs`, and `src/vs/toolchain/` `bytes.vs`, `seal.vs`,
`served.vs`, `serving.vs`, `session.vs`, `sha256.vs`, `wasm.vs`), so the front seed and the packs are the pack
builder's, at L2's landing. No pack, seed, tag or main push is on this branch.

**What the pair must show** (each alone, in this order):
1. The gate, C's form (2): the suite's user programs minted under L1's pair and under L2's, then `bin/vs run
   toolchain/meta-strip-compare.vs <L1 tree> <L2 tree>` from the directory holding both: `RESULT PASS`.
2. The corpus mint under L2's builder: modules and compile wall per file against the marked baseline (the Q3 table),
   and the count of defs that stay eager by rule A's fourth condition, read from that mint's records (C, 7:02).
3. The load cost (C, 7:46): the front's start and a core-heavy program's start, on the probe pair against main.
4. The REPL re-def above, and a watch added to a declared var seeing the def.
5. The un tests (`test/xfail/type-system/un/`), `lu_noret_test`, and the `un_java_arms` pin.
6. §3 N.6's landing gates: the fixed point and build-twice; the land step's SPEED-GATE; `harvest-form` and `t-edit`
   at or under N.0's baseline; the first `vs -e '(+ 1 2 3)'` on a fresh clone at 50 ms or less with no build; the
   `println` link size (no growth); c0343; tier 3's suite.

Nothing in items 1–8 has run on a pair; what runs is the gate tool (above) and the port gate (below). No size of the
pair's build is quoted here (rule 19).

**The port gate on D and E** (`scripts/dsl-port-gate boot program-runtime`, scratch worktree at fe9c73c89 carrying
N.5's batch 41 and 19cea2973's boot.vs and program_runtime.vs): `DSL-PORT: 2/2 emitted`, rc 0,
8:10:40 – 8:12:59 AM ET. Each module's DSL emitted, assembled by wabt and exported at least its declared names:
- `DSL-PORT boot EMITTED 174796 B … exports=4 declared=2 … defns=495/495 … secs=15` (N.5's run, 2915ab15f: 174,274 B,
  494/494). The one new defn is D's `$lk_mtkey`.
- `DSL-PORT program-runtime EMITTED 1427261 B … exports=1368 declared=911 … defns=3259/3259 … generated=CURRENT
  secs=121` (N.5's run: 1,426,947 B, 1,361 / 904, 3,252/3,252). The seven new defns are batch 47's six (`rt-js-add`,
  `-sub`, `-mul`, `-div`, `-neg`, `rt-byte-replace`, 440db51da) and E's `rt-meta-defkey`. So this is also the first
  emit of batch 47's program_runtime.vs rows.
- What the gate does not show: that the emitted code does what it is meant to. That needs the probe pair.


### Which commits are L1's: a name clash, and the three landings' order (C, 8:29 and 8:50 AM ET), 2026-12-12 (8:35 – 8:58 AM ET)

**C, 8:29 AM ET** (out/un.md, verbatim): "Correction: 9f7892f39 (N.1, the byte functions) is not on L1's list. It is an
ancestor of neither L1's branch (claude/brave-babbage-fnyrq0) nor main. Your 8:14 line says it is; fix that line. N.1
rides in L2 with the rest of ts/unit-n-n4, so L2's list should name it as L2's."

**Re-derived, 8:36 AM ET.** `git merge-base --is-ancestor 9f7892f39 <ref>`: not in `claude/brave-babbage-fnyrq0`
(1dcc8bef5), not in `origin/main` (1a649fd6b), in `fe9c73c89` and `677704c96`. `git log 1a649fd6b..fe9c73c89` is 18
commits and none of them is on that branch. At 8:37 AM ET this entry took C's "L1" to be the spec's and moved the 18
commits into L2's list; C's 8:50 answer (below) shows the clash was a name, and the 8:13 entry's lines are restored
with the names made explicit.

**The 18 commits, items 10–12: unit N's L1** (`ts/unit-n` at `fe9c73c89`; against main, 140 files, +35,398 / −436,
`git diff --shortstat 1a649fd6b..fe9c73c89`; with L2, 677704c96 is 872 files, +49,590 / −13,278 against main):
10. **N.0** (b24d9e682): the number rows, the compile-price baseline, the census.
11. **N.1** (9f7892f39): the byte functions, `vs.core/byte-count`, `byte-subs`, `byte-index-of`,
    `byte-last-index-of`.
12. **N.2**: pair 1's change list (72b1ce67a), the restated tests (3944e70b7), the front's `--long-overflow` option and
    docs/semantics.md (433bd7cf3), pair 2, the doors and the long division (97df4962e), the correction (515e062ac, the
    launch word `ovfthrow`), `mode_keys.vs` (fd278b482); **N.3**'s census (bac93e21d); the ledgers and receipts
    (2dd3e544d, 9c50f4aad, b7d3cac91, d30d4d730, 4d2449085, df6b5e37a, 18c624a00); the merges of the landing branch
    (45982a3f0) and of main (fe9c73c89).

**What it does to the gate: asked of C (mailbox, 8:37 AM ET).** The spec's L1 is N.2's pair, built from `ts/unit-n`
(§3 N.2 "[probe → landing L1]", "THE ONE PROBE PAIR (rule 22)" above), and §3 says why it lands before L2: "L2's gate
is 'no user program's records change', and L1's change is exactly a change to user programs' records. One build
cannot pass both gates". If N.2 rides in L2 on top of `claude/brave-babbage-fnyrq0`, form (2) of the gate compares
L2's records with a pair that has no N.2, so every user program whose arithmetic N.2 changes (wrap by default, the
throw mode, the double edge) differs, and the gate cannot pass. Two readings:
- (i) **Recommended:** unit N's L1 is `ts/unit-n` at `fe9c73c89` (items 10–12), built once and landed on top of the
  re-stamp landing, as the spec has it; L2 is items 1–9, probed on top of L1, and form (2) compares L1's pair with
  L2's.
- (ii) One pair for all of items 1–12 on top of the re-stamp landing. Then the gate needs a third mint, items 10–12
  without 1–9, to compare L2 with; or form (2) is restated with N.2's changed answers named.

**C's answer, 8:50 AM ET** (out/un.md, verbatim): "Read 8:37. (i), the spec's order. Three landings, in this order:
1. the re-stamp landing (mine; what I have been calling "L1" in out/all.md: kernel memory fix, records rule, core
literals, Q-N1, the eve re-mint); 2. your L1: ts/unit-n at fe9c73c89 (items 10-12: N.0, N.1, N.2, N.3's census), one
build on top of the re-stamp landing; 3. your L2: items 1-9, probed on top of your L1; gate form (2) compares L2 with
your L1's pair." · "From now on "L1" and "L2" mean your spec's, and mine is "the re-stamp landing". Keep the ledger
that way."

So, in this ledger from here on:
- **the re-stamp landing** is C's, from `claude/brave-babbage-fnyrq0` at `1dcc8bef54c`, Q-N1 in it (started 8:52 AM
  ET, out/all.md);
- **L1** is items 10–12, `ts/unit-n` at `fe9c73c89`, one build on top of the re-stamp landing, with its frozen change
  list "THE ONE PROBE PAIR (rule 22)" above;
- **L2** is items 1–9 of the 8:13 entry, `ts/unit-n-n4` at 677704c96, probed on top of L1; the gate's form (2)
  compares L2's records with L1's pair's.
- Earlier entries that say "for L1" of Q-N1 (0c6c7df05) meant unit N's L1; C carried it in the re-stamp landing
  instead (7:02 AM ET).

### L1 on the one base, 2026-12-14 (about 10:59 AM – 11:35 AM ET): the merge, the blocker re-derived, the change list frozen again

- **The order.** C, 10:57 AM ET (out/all.md, and in a message to this session). out/un.md 11:01 AM ET: unit N is this
  session's. The order: merge `claude/brave-babbage-fnyrq0` `9fdefce30cc` into L1, build L1's pair on this box, run
  this entry's tests, post ready. The base is main `0f57675ede0` + ts/unit-1 `30486e37919` (units 1, 2, 7) + the
  accconj fix: eleven commits over main, none yet built on a pair.
- **The merge, `30aef635f`** (ts/unit-n `b9472235d` + the base), pushed. Three files conflicted, the three C named:
  - `jit_wasm.vs`: unit 2's T1 door (THE K-CARRY's `w5-t1-door-j`, a Long or a Double carry) replaces L1's
    `w5-t1-door?`, which admitted a Long carry only. L1's THE DOUBLE DOOR typing answers where no T1 door does
    (`w5-rung-fold-mt`).
    - The op 32 cast keeps unit 2's static mark (`w5-static?`, which retired `w5-rung-mt-static`) and adds L1's
      truncation of a rung Double.
    - The door is unit 2's pair, `-d` and `-l`. The last op of `-l` is L1's: it wraps (i64.add / i64.sub) under
      `w5-range-safe-env?` and is `w5-emit-long-checked` otherwise.
    - Unit 2's long test (`w5-emit-long-test`, a Long in any representation) subsumes L1's pair 2 read of a Long
      past i32 in the door.
  - `wasm/backend.vs`: the DSL twins, resolved the same way.
  - `toolchain/records.vs`: `record-text` takes unit 2's `type` and L1's `overflow`; its one caller passes both.
  - No name is left dangling and no definition is doubled. L1's own sources are still the frozen list's fourteen
    (`git diff --name-only` of the merge base against `b9472235d`).
- **Tier 1 GREEN on the merge: 22/22, 11:24:53 – 11:25:35 AM ET.**
  - Its `release-check-caps` was the one slow check, run first on its own at 11:19:44 – 11:24:48 AM ET:
    `RELEASE-CHECK-CAPS: OK 22436 records within their libraries' caps (63 libraries) · proven · 302253 ms`.
  - The first commit attempt was stopped at 11:19 AM ET by this session's 15-minute limit on a background command,
    which I set. It stopped inside that check, while the merged front sources rebuilt the front. That is a miss,
    charged here; it lost nothing (the merge stayed staged, the front was cached).
- **The 11:21 PM (12-12) blocker, re-derived at this pin: GONE.**
  - The blocker: 212 records stale for their minter alone, minted by `3d8cfced…`, which diverged from the tree's
    builder of record `fcd4192b…`.
  - The run: `bin/vs build --plan` on `30aef635f`, 11:25:47 – 11:34:54 AM ET, rc 0.
  - Its re-stamp set (`.work/vs-build/restamp`, the names the check faults for their minter alone) is empty, 0
    bytes. The discriminator is main `479f946a426`'s re-mint.
  - The stale set is the sources' own: **658 records in 14 files**.
    - corpus `analyzer.vs` 236, `core.vs` 26, `cost/axioms.vs` 19, `cost/infer.vs` 68, `jit/runtime_abi.vs` 28,
      `jit/wasm_builder.vs` 1, `jit_wasm.vs` 164, `macros.vs` 3, `meter/schedule.vs` 33, `toolchain/sha256.vs` 3,
      `wasm/backend.vs` 38, `wasm/encode.vs` 6;
    - kernel `boot.vs` 12, `program_runtime.vs` 21.
  - L1's seven files are among them. The other seven are the base's units, which the pair builds too.
- **THE ONE PROBE PAIR (rule 22), its change list frozen again.** It carries:
  - "THE ONE PROBE PAIR" above (pair 1, item 4, items 5–6, pair 2, the correction), unchanged;
  - the base's eleven commits `0f57675ede0..9fdefce30cc`;
  - the merge's resolution above.
  - Nothing else. Kernel ports: `boot.vs`, `program_runtime.vs`.
  - The command: `bin/vs build --jobs 4 --link /home/user/un-work/l1` on `30aef635f` (or this entry's commit, which
    changes only this file). It runs alone, in the background, with a 2-hour limit and a log, and is judged by its own
    lines (the harvest's rc, the check's `stale 0 · doubled 0`). "What the pair must show" is the list above,
    unchanged, item 3 as corrected.

### L1's probe pair, 2026-12-14 (11:46 AM – 12:54 PM ET): one build, its harvest out of slab, the records verified apart, the pair linked

- **The build.** `bin/vs build --jobs 4 --link /home/user/un-work/l1` on `7bad44983`, 11:46:26 AM – 12:19:01 PM ET.
  It ran alone, in the background, with a 2-hour limit and a log. It ended `VS-BUILD FAILED (kernel rc 0 · corpus
  rc 1)`.
  - The kernel leg was green:
    - `boot.vs`: defns 509 · written 509, `KERNEL-ENCODE-PARITY` 509/509 equal;
    - `program_runtime.vs`: defns 3259 · written 3259, parity 3259/3259 equal.
  - The corpus harvest wrote its records: `RECORDS-WRITE: units 5923 · records changed 1081 · diverged 0`, then
    `RECORDS-STAMPS: 57606 stamps over 22987 definitions`.
  - Then it died in its own records check: `out of memory: no memory left in the slab, building a runtime block`,
    `vs-load: trap: unreachable` (`.work/vs-build/harvest.err`).
- **The defect, re-derived: the harvest driver ran out of the slab. A product defect, in the tooling.**
  - TREE: `session-start.vs`'s harvest runs partition, bundle, THE SESSION's rows, records write, stamps and the
    check in one compiled process. A compiled program frees only what an atom's write replaces, so each phase's
    allocations stay until the process ends.
  - The data is small:
    - the records tree is 65 MB (37.5 MB of record modules, 21 MB of record text);
    - THE SESSION's rows are 6.3 MB.
  - The 7528 `RECORDS-SKIPPED … an unnamed unit` lines are not it: earlier mints print thousands of them too.
  - MEASURED: a scratch program ran the harvest's last two phases over this tree in a fresh process, 12:27 – 12:28 PM
    ET. Its slab, in 1 MB regions of the 2,046:
    - 51 at start, 178 after `records/stamps`, 586 after `records/check`;
    - `RECORDS-CHECK: definitions 22990 · stale 0 · doubled 0 · … · minter 427bca2a7acd79af 19076`.
  - So the driver held at least 1,511 regions before its stamps began. The base's growth to 22,987 definitions (from
    19,432 on 12-12) is what took it over.
  - The fix, at the producer (a tooling commit of its own, after this entry):
    - session-start's harvest takes `--split`: it stops after its rows;
    - `write` and `close` (stamps, the check, the HARVEST line) each run as a fresh process of the same tool;
    - toolchain/vs-build runs them in turn.
- **The records, committed once a check read them clean.**
  - The first commit (12:29 – 12:32 PM ET) was refused by tier 1: `RELEASE-CHECK-CAPS: FAILED 123 finding(s) over
    22990 records`, each `its namespace … is owned by no library in the caps set`.
  - The namespaces are `vs.cost.axioms`, `vs.cost.infer`, `vs.meter.schedule` and `vs.toolchain.sha256`: unit 7's
    step-5 corpus files, whose first records this harvest wrote.
  - The base moved to `8e785842e8b` with library `vs/cost` (C, 12:34 PM ET; unit 4 found the same red at 12:21 PM ET).
  - Merged as `f1f3b1c4f` (only `release/RELEASE.edn` and `release/caps/vs/cost.caps.edn`), TIER1 GREEN 12:35 – 12:38
    PM ET.
  - The records went in as `a3d38cfb7`, TIER1 GREEN 12:38:59 PM ET.
- **The pair.** The same command on `a3d38cfb7`, 12:39:21 – 12:54:18 PM ET, rc 0. This is not a second build: its
  stale set was `0 records in 0 files`, so it ran the check and the link.
  - `RECORDS-CHECK: definitions 22990 · stale 0 · doubled 0`.
  - `byform VALID: 23227186 B sha a97ad26c33840f1b`: `/home/user/un-work/l1/link/byform.wasm`.
  - Link: `pairlink rc=0 wall=50s`; `DROPDEL-VERIFY: … -> OK` (22454 of 22878 functions reachable from 10823 roots).
  - The pair carries the frozen change list unchanged, plus `8e785842e8b`'s caps, which no compiled code reads.
- **Not in the pair:** base `8a13a96bf02` (ty-prelude's "make-fn-value" constant) and `4a1a7c12c1e` (unit 3's bound
  edge in `jit_wasm.vs`). C, 12:48 PM and 12:50 PM ET: merge them before the next records commit. C's note said a pair
  build runs no land step, so the constant would not show in a lane's numbers. It did:

### L1's pair a97ad26c is void: every program link on it took the coarse fallback (12:55 – 1:01 PM ET)

- **Measured.** un_doors_test, the first of L1's list on the pair: `VS-TEST: files=1 pass=0 fail=0 walled=1`,
  `WALLED(compile rc 1)`. Its direct compile printed `E 985 15372 33687969 0`, `L 16259063`, then `vs: compile: the
  source map was not attached: out of memory: no memory left in the slab, building a vector`.
- **Re-derived on the smallest program.** `(ns tiny)(defn f [x] (+ x 1))(println (f 41))`, compiled on each pair, 12:59
  – 1:01 PM ET, both rc 0:
  - on the pair: `E 992 15509 33687969 0`, a 15,791,006 B program;
  - on the installed pair: `E 720 15025 0 0`, a 2,083,707 B program.
- **The cause is 8a13a96bf02's.** The E row's third field is the mint-rule-off fallback (boot.vs: `E <arms elided>
  <bytes saved> <mint rule off> <entries rooted>`), the same family as the landing's `E 2017 44866 33661825 0`. The bare
  text "make-fn-value" in U1 step 3's ty-prelude table keys make-fn-value/1's closure row (THE LINK's rule (3)), and the
  walk turns its mint rule off. Measured result: the 3-line program is 7.6 times the size. Which entries the walk then
  roots was not measured here.
  - The land step refuses that row. A program link does not refuse it; the program just grows, so a test walls or runs
    out of slab.
- **What was done.** The test run was stopped after un_doors_test. `4a1a7c12c1e` was merged as `ab23ea168` (no conflict,
  TIER1 GREEN 1:09:25 – 1:09:48 PM ET), and the pair rebuilt. That rebuild is the second build of this unit (rule 22),
  charged to this named producer defect.

### L1's pair #3, 2026-12-14 (1:09 PM – 1:43 PM ET): the base merged, the pair built, the fallback still on, every producer found

- **The merge, `ab23ea168`.** Base `4a1a7c12c1e` (8a13a96bf02, ty-prelude's two cut keys, plus unit 3's bound edge
  0d0df8a48). No conflict. TIER1 GREEN 1:09:25 – 1:09:48 PM ET.
- **The build.** `bin/vs build --jobs 4 --link /home/user/un-work/l1b` on `ab23ea168`, 1:10:02 – 1:35:29 PM ET, rc 0.
  - Stale set `3 records in 2 files`.
  - THE SPLIT HARVEST (`927422971`) ran in the build: `HARVEST: src/vs/analyzer.vs src/vs/jit_wasm.vs · minter
    427bca2a7acd79af · stale 0`.
  - `RECORDS-CHECK: definitions 22991 · stale 0 · doubled 0`.
  - `DROPDEL-VERIFY … 22418 of 22842 functions reachable from 10824 roots -> OK`. Linked `98ba674453d81b6e`.
  - The records went in as `340f00131`, TIER1 GREEN 1:40:08 – 1:43:06 PM ET.
- **The fallback is still on.** The 3-line program: `E 992 15509 33687969 0`, 15,801,711 B.
  - The walk's path, read as program_runtime.vs names: a defn's function index is 2001 + its source order, which five
    named functions confirm in both names files. pm_serve/0 → pm_ask_key → pcall1 → leg_W1 → fobj_call → vfn_acc →
    vfn_self → pcall2/1 → fobj_call/2 → mfn_call/2 → clo-invoke1/1 → invoke/d1/2 → **rt-var-of-fn/0** → var_fn/1 →
    fnval → clo0 → clo-new.
  - On a97ad26c the same path ran through make-fn-value/1 instead. 8a13a96bf02 removed that arm, and lookup-value's:
    invoke/d1 has 274 arms, against 276.
  - So L1's list is not run on this pair either.
- **Every producer, by one method.** wasm-objdump of each pair:
  - invoke/d1's arms on this pair minus the clean pair's (427bca2a7acd79af) = 42 arms. For each, the global its arm
    compares, then every function that reads that global, besides invoke/d* and pl:init.
  - A reader that compares or stores the global is a string constant that THE LINK's rule (3) (boot.vs lk_dsite)
    relocated into a closure cid, because its text keys a closure row:
    1. rt-var-of-fn ← ty-redef-name's walk closure, `(= hn "vs.core/rt-var-of-fn")`. **On the path.** Its text is in
       records/vs.analyzer/ty-redef-name/record and clo-b21dc2964e2a82e3.wasm, not in a value.wasm.
    2. rt-var-root ← ty-infer-def!, `(= hn "vs.core/rt-var-root")`.
    3. rt-drop-own ← ty-prelude's table, a key 8a13a96bf02 did not cut.
    4. num-incx and num-decx ← num-ovf-name, num-core-name and num-full-name, and jit_wasm's w5-ovf-checked-name?,
       w5-ovf-checked?, w5-range-safe-env? and w5-rung-opname. **L1's own, from N.2 (`72b1ce67a`).**
  - Sites 1 and 2 came with unit 1's step 4 (`e93d6aa92`, 2026-12-12), site 3 with its step 3.
  - The other new arms are vs.cost.*'s, read by their own namespaces' top-level forms, and prog-h-defmulti's, whose
    global no other function reads.
  - C found site 1 the same way at 1:36 PM ET. C's rule names the minting rows, so only sites 1–3 can turn the mint
    rule off. Site 4 cannot, but its relocated texts were still compared and returned as closures where the names were
    meant.
  - What that changed at run time on this pair was NOT measured. `vs run` of a probe program (`w5-ovf-checked-name?` of
    the cut name, and `inc` past Long/MAX_VALUE under each mode), 1:40 – 1:46 PM ET, ran out of slab attaching the
    mesh link's source map. That is the fallback's bloat, the un_doors wall.
- **The split (C, 1:41 PM ET).**
  - C cuts sites 1–3 in the base: `aa1796b5e5a` (ty-redef-name), then rt-var-root and rt-drop-own in one more commit.
  - I cut site 4 on ts/unit-n as `19e43d528` (TIER1 GREEN 1:43:28 – 1:43:54 PM ET). num-incx-name and num-decx-name are
    each cut once in analyzer.vs, not inline: a long compile frees nothing, so a `subs` per call on these paths would
    add up.
  - Pinned by `test/xfail/type-system/un/un_cut_names_test.vs`. That test cuts its own expected names too, because a
    program's constants link by the same rule.
- **Builds, against rule 22.**
  - #1 (11:46 AM, the harvest out of slab): its fix is the split, a tooling defect.
  - #2 (12:39 PM) re-minted nothing: its stale set was 0, so it was the check and the link.
  - #3 (1:10 PM) is charged to the bare prelude constant.
  - #4 is charged to sites 1–3, the base's. Site 4, L1's own, rides in it and costs no build of its own. Missed by L1
    at N.2: I never checked a new name constant against the core's closure rows.

### L1's pair #4: the change list, frozen before the build

- It carries:
  1. ts/unit-n `19e43d528` (pair #3's tree plus site 4's cut and its test);
  2. the merge of the base commit C posts after `aa1796b5e5a`, with sites 1–3 cut;
  3. nothing else.
- The command: `bin/vs build --jobs 4 --link /home/user/un-work/l1c` on the merge. It runs alone, in the background,
  with a 2-hour limit and a log, judged by its own lines.
- The pair's first check, before any test is read: the 3-line program's E row reads 0 in its third and fourth fields.
- Then "What the pair must show" as above. Item 1 adds `un_cut_names_test` in both modes.

### L1's pair #4, 2026-12-14 (1:47 PM – 2:40 PM ET): the fallback gone, the list run, three causes found

- **The build.** `bin/vs build --jobs 4 --link /home/user/un-work/l1c` at `27a40d176` (pair #4's frozen list above, plus a
  comment fix of zero build cost), 1:47:45 – 2:06:33 PM ET, rc 0. Stale set 8 records in 2 files (analyzer 6, jit_wasm 2);
  `HARVEST: … stale 0`; `RECORDS-CHECK: definitions 22993 · stale 0 · doubled 0` (2:00:16 PM ET). The pair is
  8853641af46c411c; its records are `683b6835b` (71 files, TIER1 GREEN 2:10:46 – 2:14:05 PM ET).
- **The first check.** The 3-line program reads `E 9686 380094 0 0`, no O/P lines, rc 0, 4,063,128 B (pair #3 read
  `E 992 15509 33687969 0` and 15,801,711 B). The fallback is gone.
- **The list, as first run** (2:09 – 2:18:25 PM ET, `bin/vs test` per file, both modes):

  | test | wrap | throw |
  | --- | --- | --- |
  | un_doors_test | WALLED(compile rc 1) | WALLED(compile rc 1) |
  | un_table_mode_test | PASS | PASS |
  | un_semantics_test | 115 passed, 1 failed | 115 passed, 1 failed |
  | un_mode_test | WALLED(compile rc 75: X 2 0 1169 Unable to resolve symbol: w5-ty-slot-install! in this context) | the same |
  | un_cut_names_test | the same at 929 pages | the same |
  | pscr_agg_test | PASS | |

- **Cause 1: the base's hook installs (fixed in the base).** A program that requires vs.jit-wasm on a pair that carries
  it compiles that namespace's top-level defs, and a language namespace's declares, in front of itself, but never its
  defns (compose.vs carried-data). U2's `5ba62b61f` made the three hook installs `(def w5-ty-slot-hook
  (w5-ty-slot-install! …))`, with the defn named bare, so the carried def resolved to nothing. The fix calls them
  `vs.jit-wasm/w5-…-install!`. The carry is read from the source tree at compile time, so the fix was measured on pair
  #4 itself: un_cut_names_test PASS wrap 2:26:38 and throw 2:27:12, un_mode_test PASS wrap 2:28:45 and throw
  2:29:47 PM ET. It was committed here as `167aa5b8d`, then reverted as `4ad7ac231` at C's request (2:33 PM ET), and C
  took the same edit into the base as `908b1c030de`.
- **Cause 2: un_doors' wall is pre-existing, and the size is the coreless probe pair's.** The direct compile prints
  `O 25127 0 2 0` · `P 3875 0 0 0` (program/leg:utility.closure-0) · `P 5266` (closures/clo0) · `P 5263` (clo-new),
  `E 1035 16306 34358497 0`, `L 16268070`. Then the source map's attach fails: `out of memory: no memory left in the
  slab, building a vector`.
  - 25127 is form292. Its closures pass their cid as `(if (< cid 65536) cid (i32.load +20 (host.var-or-fn-value cid)))`,
    the session's mint site (backend.vs w5-emit-mkclo, THE SESSION'S CLOSURES, 2026-10-31). The walk does not fold the
    `if`, so the else arm's load makes the mint's cid unknown.
  - The installed pair takes the same path: `O 13031 0 2 0` → `P 2855` → `P 4224` → `P 4221`, `E 575 9501 33971425 0`.
    It links over its core, so the program is 4,392,984 B and the map attaches. Pair #4 has no core beside it, so the
    program links over the whole builder: 16,268,070 B.
  - The source map's tool compiled for pair #4 is 4,492,398 B (`~/.cache/vs-tools/attach-sourcemap-73a8f1bab15c6e1a`,
    2:09 PM ET); for the installed pair it is about 2.86 MB.
  - With the map off (`VS_SOURCEMAP=0`): `un_doors_test.vs (770 passed, 0 failed)` in wrap (2:31:41 PM ET) and in throw
    (2:32:01 PM ET).
  - Why the session's flavor reaches form292 in a program compile (ses_flavor: the `ils` or `exm` Var) is not known.
    That fallback is not unit N's; it is named here for the coordinator.
- **Cause 3: un_semantics' red is `hash-is-clojures`, and it was never green.** The native run (2:31:20 PM ET) prints
  `FAIL: (= [1392991556 1072693248 1392991556 -2106506049 1651860712] [-1774424801 346363421 -1774424801 1205562860
  -1325173453])`. A 5-line program of the same five hashes answers the same on the installed pair (4be8653ef7c, 2:33:45
  PM ET) and on pair #4 (2:34:04 PM ET). The language's `hash` is eve's wide hash folded to int32: program_runtime.vs
  "Merkle Phase 2: eve's hash scheme, plan §1b — Murmur3 retired from program values". The analyzer gives Java's hash
  only in a `--vs-java` namespace.
  - CORRECTION: §2.1's hash row (Clojure's Murmur3) was written from the older UP1 A2 slice 4 comment. "The
    Clojure-layer rows hold today in a user namespace (pins)" was wrong for this row. It held on no pair.
    The discriminator: the installed pair and pair #4 answer the same five values, so nothing unit N changed made the
    row red.
  - The ruling (C, 2:38 PM ET): "Merkle Phase 2 §1b already decided this … a standing ruling to apply, not a new
    decision." §2.1's row is restated as a named difference, D7 (D6 is the old "integer overflow" message. The label
    was not free: L2 had named eve's hash D7 on 2026-12-12, see "L2 merged with L1's head" below). The test is now
    `hash-is-eves`. It pins eve's five values and the hasheq contract they already hold: (hash 1) = (hash 1N), and
    (hash 1.0) ≠ (hash 1). §2.2's `(hash a)` row and §7 Q6 are moot by D7. The test-table cell
    "the Clojure-layer rows hold today … (pins)" now names the exception.
- **The counts on pair #4** (`-v`): un_table_mode_test 8 passed, 0 failed in both modes (2:32:27, 2:32:55 PM ET).
- **mode_keys (ledger item 2): not a result on this pair.** With the source map on, its compile ran out of slab in the
  attach (`E 11585 474983 0 0`, 5,359,290 B, 764 forms with vs.host's library stream). With it off, rc 0 (2:35:18 PM
  ET). The run (`vs-aot --host --inherit-env --dir /::/ mode_keys.wasm <vsroot> <scratch>`) stopped 7 s in, before
  its first row: `out of memory: no memory left in the slab, building a vector`, rc 134. It has run on no pair yet
  (§9, 12-11: "The program has not been run"). On coreless pair #4 it links over the whole builder
  (`LINK-TEMPLATE byform.wasm`). Its first run is the landing's pair.
- **The restated un_semantics on pair #4** (`1b8782967`'s file, `-v`): `un_semantics_test.vs (118 passed, 0 failed)` in
  wrap (2:40:07 PM ET) and in throw (2:41:46 PM ET). The two added rows are the hasheq contract.
- **The num_rows board (ledger item 3): not a result on this pair.** `bin/vs bench --prog test/perf/scoreboard/num_rows.clj
  --ns perfc.num-rows`, 2:35:25 – 2:38:04 PM ET, rc 134: `out of memory: no memory left in the slab, building a vector`,
  before any row printed. The scoreboard tool, compiled on the pair, is 5,910,474 B. Three programs of 4.5 MB and more,
  each linked over the whole builder on this coreless pair, ran out of slab: the source map's tool, mode_keys and this one.
  The un tests (4.6 MB for un_semantics) ran. The core is made by the land step, the coordinator's, so the board and
  mode_keys are measured first on the landing's pair. N.0's board (×18.9 geomean) is the comparison then.
- **The base merged**: `908b1c030de` as `469799fc7` (no conflict, TIER1 GREEN 2:42:18 PM ET). It carries the qualified
  hook installs (cause 1) and core-modules' four compiler namespaces (C, 2:30 PM ET). The three hook defs' records are
  stale on the base too; the landing's harvest re-mints them.
- **L1's list on pair #4, in sum.** un_doors 770/770, un_table_mode 8/8, un_semantics 118/118 (as restated), un_mode
  PASS, un_cut_names PASS, each in both modes; pscr_agg PASS. un_doors ran with the source map off. un_mode and
  un_cut_names ran with the hook installs qualified, which the carry reads from source. mode_keys and the board wait for
  the landing's core.

### L2's pair build out of slab, 2026-12-16 (6:48 PM – 8:30 PM ET): the producer is THE BOUND EDGE's carry

- **What failed.** `bin/vs build --jobs 4 --link /home/user/un-work/l2` on ts/unit-n-n4 `da077842d9`, 6:48:43 – 6:49:52 PM
  ET, rc 134: `vs: compiling the build (toolchain/vs-build.vs) …`, then `out of memory: no memory left in the slab,
  building a vector` and `vs-load: trap: unreachable`.
- **Re-derived at main 7a1a33a5e97's installed pair, each compile fresh (`VS_COMPILE_CACHE=0`):**
  - The front's Java-stream mint (`served-ctx` → `records/evestream`) runs out of slab in `session-form-of` →
    `each-body`, on `records/java.lang.%53ystem/__form0/meta.wasm` (39 B).
  - Main's `records.vs` (marked) streams the same source in 5 s (`33 definitions · 36 modules`). L2's `records.vs`
    (unmarked), put in main's tree and nothing else changed, runs out of slab the same way.
  - Not the library stream: with `VS_LIB_STREAM=0` the module is byte-identical and runs out the same way.
  - Not the inference: with `VS_TYPES=0` the module is byte-identical too.
  - A print inside `each-body`'s loop test hides the fault: every copy that answered right carried prints.
  - A 12-line program reproduces it: `each-body` over the 39-byte module.
- **The cause, read from that program's module (`wasm2wat`).**
  - Both of `each-body`'s loops take THE BOUND EDGE (U2-unboxing.md §5.1): the outer test `(= k cnt)` and the inner
    `(< j nl)`. Both bounds are unclassed results of `vs.toolchain.wasm/uleb`.
  - Both long copies of the bound are written to local 43, the frame's T1 carry.
  - After the inner loop runs, the outer test compares `k` with the inner `nl`, 0 here. It never matches, and the walk
    conj's until the slab is full.
  - `w5-lb-env` was to mark the carry taken, so that no second edge nests inside the copy (`w5-lb-plan`'s comment). It
    wrote the mark with `w5-env-put` of a key already in the env, and `w5-env-get` answers the first match, so the
    mark was never read. `0d0df8a486` fixed the same hazard for `b` with `w5-env-set` and left the key.
- **Why L2 shows it and main did not.** On main `records.vs` was a language namespace, and the rung and its edge are
  the user-namespace path. L2 deletes the marker, so main's pair compiles the toolchain onto the edge.
- **Main's user programs answer wrong, silently**, on main's pair (scratch programs, 8:24 – 8:31 PM ET):
  - a loop of `(= k cnt)` over `(parse-long "3")`, around one of `(< j m)` over `(parse-long "1")`, collects `[10]` for
    `[10 10 10]`;
  - the same shape summing with `<` answers 4 for 10;
  - over `(first v)` it collects `[2 2]` for `[2 2 2 2]`.
- **The fix.** `w5-lb-env` sets the key (`w5-env-set`). It is one form. `backend.vs`'s `d-emit-lb-loop` calls
  `jw/w5-lb-env`, so the DSL twin takes the same fix.
- **The test.** `test/xfail/type-system/un/lb_nested_carry_test.vs` has five rows; each outer loop stops itself past 20
  trips, by a test of `k` alone.
  - On main's pair it is red: `lb_nested_carry_test.vs (2 passed, 3 failed)`, 8:27 PM ET.
  - Printed by `bin/vs run`, the rows answer `[10]`, `[]` (right), `4`, `[2 2]`, and the records walk stops at its
    guard.
  - Not explained: the run shows four wrong rows where the test counts three failures.
- **L2 is blocked on it.** L2's pair cannot be built while main's pair compiles the toolchain and harvests L2's unmarked
  corpus: every user-namespace form of this shape would carry the fault.
  - The fix goes first, on its own branch `ts/unit-n-lbfix` off main. L2 merges it and builds on the pair that
    carries it.
  - L2's second build is charged to this producer defect (rule 22).
- **To re-derive on a fixed pair (unverified, not claimed).** `mode_keys` and the `num_rows` board ran out of slab
  "building a vector" on L1's pair #4 (above), recorded then as program size on a coreless pair.

### The fix's probe pair: the change list, frozen before the build

- It carries:
  1. main `7a1a33a5e97`;
  2. `src/vs/jit_wasm.vs`: `w5-lb-env` sets the carry key, with its comment and `w5-env-set`'s;
  3. `test/xfail/type-system/un/lb_nested_carry_test.vs`;
  4. this ledger;
  5. nothing else.
- The command: `bin/vs build --jobs 4 --link /home/user/un-work/lbfix` on `ts/unit-n-lbfix`. It runs alone, in the
  background, with a 2-hour limit and a log, and is judged by its own lines.
- What the pair must show:
  - the records check `stale 0 · doubled 0` after the harvest, and its RECORDS-CHANGED set;
  - `lb_nested_carry_test` 5 passed, 0 failed;
  - the same five rows printed right by `bin/vs run`;
  - `test/vs/u2_bound_edge_fn_frame_test.vs` and the rung tests (`test/vs/rung_*`, `jit_long_rung*`) as on main's pair.

### The fix's probe pair, 2026-12-16 (8:39:59 – 9:06:25 PM ET): green on its list

- **The build.** `bin/vs build --jobs 4 --link /home/user/un-work/lbfix` on `be2c41fb04`, alone, in the background, with
  a log; rc 0.
  - `VS-BUILD stale set: 1 records in 1 files` (8:41:17 PM ET): `jit_wasm.vs`, the one changed form.
  - `HARVEST: src/vs/jit_wasm.vs · minter a0388bd686e1352b · stale 0`.
  - `RECORDS-CHECK: definitions 23619 · stale 0 · doubled 0 · layout value 17495 c` (8:52:08 PM ET).
  - DROPDEL-VERIFY OK; UNRESOLVED-CALLEES `sites=1142 names=42` CLEAN; ARM-CHECK CLEAN.
  - `VS-BUILD linked /home/user/un-work/lbfix/link/byform.wasm c7eae9f00b11b8cc` (9:06:25 PM ET). The pair is a probe
    and stays out of the tree.
- **The records it wrote** are commit `04a492b7e7` (tier 1 green). It changes 1,563 files in four namespaces:
  `vs.jit-wasm` 1,380, `vs.wasm.backend` 146, `vs.jit.runtime-abi` 35, `vs.wasm.encode` 2.
  - 331 files are modified: 248 records and 78 `fn.wasm`.
  - 1,231 built stamps are renamed to new hashes, and 1 stamp is deleted.
  - The fix's own outputs are `w5-lb-env` and its two callers in `jit_wasm.vs`, `w5-lb-plan` and `w5-emit-lb-loop`.
- **Not explained, for the coordinator: the harvest rewrites forms the fix does not touch.**
  - Of the 248 records, 74 gain `typed` lines (91 lines in all) and 5 lose some (6 lines). 67 `leaf` lines are
    added and 22 removed.
  - Main's committed records do not have those lines under the same minter, `a0388bd686e1352b`. For example,
    `vs.jit-wasm/call-arg` gains `typed 0 any,long>any fn$t0` and `typed 1 any,double>any fn$t1`.
  - So a harvest by main's dev image does not reproduce main's own records for these forms. The cause is not
    measured.
- **On the pair** (`VALUESCRIPT_PATH=/home/user/un-work/lbfix/link/byform.wasm`):
  - `lb_nested_carry_test`: `VS-TEST: files=1 pass=1 fail=0 walled=0` (9:07 PM ET). On main's pair it was 2 passed,
    3 failed.
  - The five rows printed by `bin/vs run` (9:10 PM ET): `[10 10 10]`, `[]`, `10`, `[2 2 2 2]`, `[[35 36 39]]`.
  - `eb0`, the 12-line copy of `records.vs`'s each-body with no guard, ran out of slab on main's pair. On this pair it
    answers `[[35 36 39]]`.
  - In eb0's module text, `local.set 43` falls from 6 to 4, loop bodies from 12 to 10, and each-body from 2,455 to
    2,047 lines. The inner loop no longer copies its bound into the outer loop's local.
- **The rung tests answer as on main's pair.** The command is `bin/vs test 'rung_|jit_long_rung|u2_bound_edge'`:
  - main's pair (8:30:18 – 8:39:38 PM ET): `VS-TEST: files=17 pass=16 fail=1 walled=0`;
  - the fix pair (9:11:46 – 9:21:17 PM ET): `VS-TEST: files=17 pass=16 fail=1 walled=0`;
  - the one red on both is `vs/rung_param_arm_test.vs (8 passed, 3 failed)`, so it predates the fix.
- **What is next.**
  - `ts/unit-n-lbfix` is ready to land: the fix, its test, its records and this ledger.
  - Once it lands, `lb_nested_carry_test.vs` moves to `test/vs/`.
  - Then L2 merges main and rebuilds its pair on a compiler that carries the fix.

### mode_keys on main's pair, 2026-12-16 (9:31 – 9:50 PM ET): the overflow mode is lost in the windowed compile

- **The first run on a landed pair** (ledger item 2): `bin/vs compile test/xfail/type-system/un/mode_keys.vs`, then
  `vs-aot --host --inherit-env --dir /::/ mode_keys.wasm /home/user/un-main <scratch>`, on main's pair
  `a0388bd686e1352b`, from `ts/unit-n-lbfix` `ef2506e778`.
  - The compile: rc 0, 5,590,743 B, 9:31:04 – 9:32:54 PM ET. It links over the core (`LINK-TEMPLATE
    valuescript-core+rx+lib.wasm`). It does not run out of slab, so the out-of-slab on coreless pair #4 (above) was
    the program's size over the whole builder.
  - The run (9:32:54 – 9:34:06 PM ET): `MODE-KEYS: FAIL 9/13`.
    - Every wrap row is right, and so are the four refusals of `(--vs-long-overflow …)` (exit 75).
    - The four throw rows (`run` twice and `-e`) print `-9223372036854775808` with exit 0.
    - `records trees of the file`: want 2, got none.
- **Re-derived by hand** on the same pair:
  - `bin/vs -e '(+ 9223372036854775807 (count [1]))' --long-overflow throw` prints `-9223372036854775808`, rc 0. It
    does the same with `VS_RUN_CACHE=0 VS_COMPILE_CACHE=0`, so it is not a cache. (aot/vs.c's -e entry refuses a
    line with any word but `-q` after the form, so the front serves this line.)
  - `bin/vs compile --long-overflow throw` of a three-line file writes the same bytes as the wrap compile.
  - By route, a body never compiled before (`(defn g7q [x y] (+ (* x 3) y 40961))`, throw mode):
    - in-process (`VS_LINK_CORE=0`): the run throws `long overflow`;
    - windowed (`VS_COMPILE_WINDOW_BYTES=1`), with the core and without it: the run wraps.
  - `VS_TEST_DIR=test/xfail/type-system/un bin/vs test --long-overflow throw un_table_mode`: `files=1 pass=1 fail=0
    long-overflow=throw`. The test route compiles in-process (`compile ovfthrow …`).
  - The builder itself (`vs-aot … valuescript.wasm compile <words> ovf2.vs`, the records' arithmetic names):
    - `pair ovfthrow`, `ovfthrow pair` and `pair ovfthrow w0:1000000` record `vs.core/num-addx` and `num-mulx`;
    - `pair w0:1000000 ovfthrow`, `pair w0:5 ovfthrow`, `pair w1:1000000 ovfthrow` and `pair w0:1000000 x ovfthrow`
      record `vs.core/num-add` and `num-mul`.
- **The cause.** `boot.vs`'s compile arm asked `ovf_word_p` after the source read. The read's iovec is stg+32/+36,
  which is argv[4] and argv[5] of the staging block's pointer array. The windowed compile's
  `compile pair w<S>:<C> ovfthrow …` holds the word at argv[4].
- **What users saw.** Under `--long-overflow throw`, every `vs run` and `vs -e` (mesh-run compiles windowed) and a
  `vs compile` beside a core compiled in wrap, silently. `vs test` was right.
- **The records-trees row is another producer, the landing's.** The landed dev image's key,
  `src/vs/kernel/wasm/valuescript-dev.key`, reads `a0388bd686e1352b-8c36e5f450f36dee`. `8c36e5f450f36dee` is the
  records tree of `9ca3977d6b`. Main's records tree has been `580513a4179a3970` since `6747330612`, the re-stamp
  commits. The front uses a landed image only when its key names this records tree (build.vs `landed-image`), so no
  `vs run` on main takes THE INCREMENTAL RUN, and the row finds no trees. It is reported to the coordinator and not
  fixed here.
- **The fix.** `$start` reads the word into a local, `ovfw`, right after its verb scan and before anything writes the
  staging block. The compile arm marks from `ovfw`. THE SESSION already asks before its first read.

### The overflow fix's probe pair: the change list, frozen before the build

- It carries:
  1. `ts/unit-n-lbfix` `ef2506e778`: the bound-edge fix, its records and its ledger;
  2. `src/vs/kernel/wasm/boot.vs`: `ovfw`, its comment, and `ovf_word_p`'s comment;
  3. this ledger;
  4. nothing else.
- Gated first, on the fast path: `scripts/dsl-port-gate boot` must read EMITTED. It did, 9:49:03 PM ET:
  `DSL-PORT boot EMITTED 183225 B … windows=19 defns=513/513`, `DSL-PORT: 1/1 emitted`.
- The command: `bin/vs build --jobs 4 --link /home/user/un-work/ovfwin` on `ts/unit-n-ovfwin`. It runs alone, in the
  background, with a log, and is judged by its own lines. The last build of this kind, the bound-edge fix's, took
  26 min 26 s.
- What the pair must show:
  - the records check `stale 0 · doubled 0`, and its RECORDS-CHANGED set;
  - by hand, `compile pair w0:1000000 ovfthrow` records `vs.core/num-addx`;
  - `mode_keys` with `VALUESCRIPT_PATH` at the pair: the four throw rows right. The records-trees row stays red, since
    a probe pair has no landed dev image beside it; so the expected count is 12 of 13;
  - `lb_nested_carry_test` 1 passed, as on the bound-edge pair;
  - `un_table_mode_test` and `un_mode_test` under `--long-overflow throw`, as on main's pair.

### The overflow fix's probe pair, 2026-12-16 (9:50:57 – 10:05:09 PM ET): green on its list but one row, which was mine

- **The build.** `bin/vs build --jobs 4 --link /home/user/un-work/ovfwin` on `93bd994ac0`, alone, in the background,
  with a log; rc 0, 14 min 12 s.
  - `VS-BUILD stale set: 2 records in 1 files` (9:52:02 PM ET): `boot.vs`'s `ovf_word_p` and `start`.
  - `kernel boot: defns 512 · written 512 · refused 0 · failed 0 · KERNEL-ENCODE-PARITY: 512/512 equal · 0 refused ·
    0 differ`.
  - `RECORDS-CHECK: definitions 23619 · stale 0 · doubled 0 · layout value 17495 c` (9:59:05 PM ET).
  - UNRESOLVED-CALLEES `sites=1142 names=42` CLEAN; ARM-CHECK CLEAN; DROPDEL-VERIFY OK.
  - `VS-BUILD linked /home/user/un-work/ovfwin/link/byform.wasm fa00bfea79d076c7` (10:05:09 PM ET). The pair is a
    probe and stays out of the tree.
- **Its records** are commit `326566ca90` (tier 1 green): 514 files, all of `vs.kernel.wasm.boot`.
- **On the pair**, each check judged by its own lines (10:05 – 10:12 PM ET):
  - by hand, `compile pair w0:1000000 ovfthrow` records `vs.core/num-addx` and `num-mulx`; without the word, `num-add`
    and `num-mul`. On main's pair the first line recorded `num-add`.
  - `mode_keys` (main's compile of it; its children run `bin/vs` on this pair): `MODE-KEYS: FAIL 12/13`. The four
    throw rows are right: `run throw` twice answers `long overflow`, and `-e throw` exits 1 naming it. The one red is
    `records trees of the file` (want 2, got none), which is the landing's dev image key, above. On main's pair:
    9 of 13.
  - `lb_nested_carry_test`: `VS-TEST: files=1 pass=1 fail=0`.
  - `bin/vs test --long-overflow throw 'un_table_mode|un_mode_test'`: un_table_mode passes; `un_mode_test.vs (34
    passed, 1 failed)`.
- **The un_mode row was a pin of the defect.** `the-mode-is-a-launch-word-of-the-compile` counted the text
  `(wasm/when (ovf_word_p stg) (ovf_mark))` in `boot.vs` and wanted 2: one for `session`, one for `compile`. The
  fixed tree has 1, main's has 2.
  - The row reads the source, not the pair: main's pair read the same 34 passed, 1 failed over the fixed tree (10:12
    PM ET).
  - Restated: the session's line once; and in `$start`, `(wasm/set! ovfw (ovf_word_p stg))` before the first
    `fd_read`, with the compile arm's `(wasm/when ovfw (ovf_mark))`. It now checks where the word is read, which the
    old row could not see.
  - On the fix pair it passes in both modes: `--long-overflow throw` `VS-TEST: files=1 pass=1 fail=0` (10:14:38 PM
    ET), wrap `files=1 pass=1 fail=0` (10:15:33 PM ET). On main's tree it is red: main's `boot.vs` has no `ovfw` and
    two of the session's line.
- **What is next.**
  - `ts/unit-n-ovfwin` is ready to land. It carries the bound-edge fix (`ts/unit-n-lbfix`), so landing its tip
    lands both with one build.
  - Once it lands, mode_keys reads 13 of 13 only when the landed dev image's key names the landed records tree.

### L1's item 3, the num_rows board, on main's pair, 2026-12-16 (10:19:10 – 10:23:10 PM ET)

- The command: `bin/vs bench --prog test/perf/scoreboard/num_rows.clj --ns perfc.num-rows`. It ran alone, in the
  background, with a log; rc 0, 4 min 0 s.
  - Builder `a0388bd686e1352b`, main's; engine `out/vs 5dd936568a15ede0`.
  - Tree `eaf7aa5b30`: main with the two fixes above, which the installed pair does not carry.
  - The receipt is `docs/receipts/2026-12-16-unit-n-board/`.
- `scoreboard: GEOMEAN VS÷JVM ×1.1 · 17 rows · 3 processes a side · answers 17/17`. N.0's board read ×18.9.
- **The gap to the done bar** (each row ≤ ×1.0, answers agree): seven rows are over, largest first, N.0's ratio
  after each.
  - `add-exact` ×1616.0 (×1658): the largest gap, almost unmoved;
  - `div-ratio` ×22.1 (×106);
  - `dbl-boxed` ×7.7 (×146);
  - `add-boxed` ×4.1 (×36.9);
  - `eq-boxed` ×3.5 (×38.5);
  - `mul-unchecked` ×3.3 (×3.6);
  - `eq-long` ×1.1 (×1.04).
- At or under ×1.0, ten rows:
  - `quot-long` ×0.981 (×3.1), `dbl-math` ×0.980 (×304), `bits-64` ×0.972 (×2389), `long->double` ×0.936 (×1069);
  - `double->long` ×0.525 (×110), `eqeq-mixed` ×0.273 (×287), `mul-long` ×0.194 (×0.195);
  - `rem-mod` ×0.126 (×0.27), `add-unchecked` ×0.015 (×0.015), `add-long` ×0.009 (×0.63).
- Not explained: `add-long` reads 0.005 ns a trip, against 0.326 ns at N.0, and `add-unchecked` 0.004. A trip that
  cheap suggests the loop's body was folded away; the answers agree. Not measured.
- The out-of-slab on coreless pair #4 (above) was the program's size: on the landed pair, which links over the core,
  the board ran.

### The merge of main f7957e9f391 (landing #20), 2026-12-17 (10:57 – 11:08 AM ET)

- C, 10:54 AM ET: #20 landed (pair `84d843e7bb4b9a9b`); merge main, run tier 1, push, and post the tip if it is ready
  for #21.
- **Sources merge clean.** #20's `boot.vs` change (the `leg!stext` import, and `ses_install`'s tag 11 through it)
  touches neither `$start`'s `ovfw` nor the compile arm. Main changed none of this branch's other six files. The
  merge differs from main by this branch's seven files: 363 insertions, 8 deletions.
- **Records take main's tree whole.** `HEAD:records` is `ad6a37b56d9c5703`, main's.
  - 237 conflicts, all under `records/`, take main's side. 1,231 paths that only the two probe harvests added are
    removed.
  - Those harvests (04a492b7e7, 326566ca90) were minted by #19's pair `a0388bd686e1352b` over #19's tree. #20
    re-stamped the universe by `84d843e7bb4b9a9b` (2b6e003fb2) and re-minted eve's closure (41f42cafa2), so they are
    superseded. They stay in history as their probe pairs' receipts.
  - So the merge's stale set is this branch's edited forms and the callers built against them, and the #21 landing
    harvests them. On the probe pairs those harvests were 1,563 files (the bound-edge fix: `vs.jit-wasm` 1,380,
    `vs.wasm.backend` 146, `vs.jit.runtime-abi` 35, `vs.wasm.encode` 2) and 514 files (the overflow fix:
    `vs.kernel.wasm.boot`).
- **The landing defect, re-derived on #20.** `valuescript-dev.key` reads `84d843e7bb4b9a9b-c7e1086dcc8bcd5c`.
  - `c7e1086dcc8bcd5c` is the records tree of 74e06aa56b, the landing's own harvest. The key was last written in
    2b6e003fb2, the universe re-stamp, which moved the tree to `8073a24ab9c98330`; eve's closure (41f42cafa2) moved
    it to `ad6a37b56d9c5703`, main's.
  - #19 had the same shape: key `a0388bd686e1352b-8c36e5f450f36dee`, against main's `580513a4179a3970`.
  - So the landed dev image is refused on main, and mode_keys's records-trees row stays red until the landing writes
    the key after its last records commit.
- **Tier 1 on the merge:** `scripts/check-tier1` → `TIER1: GREEN`, rc 0, ended 11:07:55 AM ET. Its
  `release-check-caps` ran in full, about 6 min, since the re-stamped records missed its cache.
- **What is next.** This branch's tip is ready for #21: the bound-edge fix and the overflow fix, one build, over
  #20. L2 (`ts/unit-n-n4`) follows once #21 is on main.
### L2 merged with L1's head, 2026-12-14 (2:44 PM – 2:50 PM ET): the merge resolved, its commit waits for L1's landing

- **The merge**: `ts/unit-n-n4` (`29cf959c7`) with `ts/unit-n` at `0934087e9` (L1, posted ready for landing at 2:43 PM
  ET; it carries base `908b1c030de`). Two files conflicted:
  - `un_semantics_test.vs`: L2's `hash-is-eves-scheme` (2026-12-12) and L1's `hash-is-eves` (2026-12-14) pin the same
    five values and the same contract. The name kept is `hash-is-eves`; its comment cites both applications.
  - this file: §2.1's hash row and D7, §2.2's `(hash a)` row (moot by D7, as L1 has it), §4's row. Each now cites
    "Yes, eve hashes" (stream 8, 2026-11-23), the coordinator's application on L2 (2026-12-12 4:28 AM ET) and on L1
    (2026-12-14 2:38 PM ET).
- **The merge's own lines**, beyond both parents. They come from the scratch merges of L2 with L1 at `a3d38cfb7` and
  `ab23ea168` (never pushed):
  - `vs.analyzer/…` spelled qualified at 14 lines of analyzer.vs, where L1's and the base's new code calls a name
    whose declare L2's Q2 deleted;
  - `vs.jit-wasm/emit-gap` at one jit_wasm.vs site, for the same reason;
  - `vs.core/byte-count` at four sites in toolchain/release.vs and src/vs/toolchain/install_objs.vs. Base code counted
    a file's bytes with `count`, which counts chars once the marker is gone (§2.3);
  - the fifth lazy condition and its `cost-wants-cert?` declare, where unit 7's cost certificate meets L2's lazy root.
    The coordinator's yes (2026-12-14 11:38 AM ET): "a def that claims a cost (cost-wants-cert?) stays eager, beside
    rule A's four … pin it with a test: one cost-claiming def stays eager, one like it without the claim goes lazy."
    The rule's comment now gives the reason, and `un_lazy_cost_test.vs` pins it (§4).
- **The records**: no definition is stamped twice by name (`git ls-files records`, the `built/` stamps with their
  `@hash` cut, `uniq -d`: 0). The full records check runs with L2's harvest, which re-mints every form L2 changed.
- **Blocked: tier 1 is RED on the merge** (`scripts/check-tier1`, 2:46:59 – 2:47:43 PM ET: `FAIL release-check-caps
  (exit=75)`). `bin/vs release check --caps` first rebuilds the front, because L2 changes its sources (N.4.7), and the
  front's compile against the committed pair answers `unresolved callee vs.core/byte-count` and `… vs.core/byte-subs`
  (`LINK-TEMPLATE valuescript.wasm (the core does not carry 2 name(s) this program names: U 2)`). Those are N.1's byte
  functions. L1 carries them (`0934087e9`, core.vs `(defn byte-count …)`), and the committed pair gets them only when
  L1 lands. The check entered tier 1 after L2's last head (`c29927678`, not an ancestor of `29cf959c7`). So the merge
  commits once main carries L1, as the coordinator ordered on 2026-12-12 at 8:29 AM ET ("probed on top of L1 once
  main carries L1"). The resolved tree is kept locally until then. It is never committed with the hook off.
- **A rule-24 defect, owned.** On 2026-12-14 at 2:36 PM ET L1 put the hash question to the coordinator as new. A
  standing ruling had already answered it ("Yes, eve hashes", stream 8, 2026-11-23, which `core.vs` cites). L2 had
  applied it on 2026-12-12 (N.5's finding at 3:54 AM ET; "The hash ruling, applied" at 4:28 AM ET, above). The
  question cost the coordinator a ruling it had already given, and L1's entry gave D7 as "the next free" label when L2
  held it already (corrected in place above). The check that was skipped: read L2's ledger for the row before asking.
- **The pin test's shapes, corrected (6:52 PM ET).** As first written, `un_lazy_cost_test.vs` compared what
  `vs-analyze` answers with the IR's keys (IRDef 0x4e444546, IRDo 0x4e444f20). `vs-analyze` answers the analyzer's
  AST nodes, the 0x41 family; the IR is made later. MEASURED on L1's pair #4 (a probe program calling the artifact's
  `vs.analyzer/vs-analyze`): an eager `defn` and an eager `def` in a named namespace both answer 0x41444f20 ("ADO ").
  The test now reads "ADEF" 0x41444546 as lazy and "ADO " 0x41444f20 as eager. The same probe, analyzing
  `(defn ^:no-alloc f [x] x)`, stopped with `RUN-TRIP form 302 vs.core/conj-slab-arm`: the cost claim's certificate
  path reaches a name the probe's link did not serve on that coreless pair. It is the risk to read first when this
  test runs on L2's pair.

### L2 merged with main at landing #19 (`7a1a33a5e97`, which carries L1), 2026-12-16 (from the coordinator's 5:55 PM ET post; the commit's time is the measure)

- **The merge**: `ts/unit-n-n4` (`29cf959c7`) with main `7a1a33a5e97`, landing #19, which carries L1 (`0934087e9` is an
  ancestor of it). It replaces the local merge with L1's head of 2026-12-14 (the entry above, kept as
  `refs/wip/l2-merge-c5`, never pushed): that merge's resolutions and its own lines are carried here whole. The tier-1
  blocker that entry names (`unresolved callee vs.core/byte-count`, `… byte-subs`) was L1's byte functions missing from
  the committed pair; main's pair now carries them.
- **Eleven files conflicted.**
  - Seven took the 2026-12-14 merge's text, because main's version of each equals L1's:
    `docs/image-runner/image_jar.vs`, this file, `src/vs/wasm/encode.vs`, `un_semantics_test.vs`,
    `toolchain/vs-install.vs`, `src/vs/toolchain/install_objs.vs`, and `un_lazy_cost_test.vs`, which is new in that merge.
  - Three merged clean three ways (`git merge-file` over L1's text): `src/vs/jit_wasm.vs`, `src/vs/toolchain/release.vs`,
    `toolchain/release.vs`.
  - `src/vs/core.vs`: main's only change since L1 adds `rt-meter-left rt-meter-set!` to the `rt-*` declare block, which
    Q2 deleted. Both names are used only qualified (`vs.core/rt-meter-set!` in cost/pin.vs), so the block stays deleted.
  - `src/vs/main/compose.vs`: see "Unit 7's carry meets Q2" below.
  - `src/vs/analyzer.vs`, nine conflicts. Two are declare lines: main's `cost-record-note! cost-dump-onto
    cost-sigma-note!` join L2's `cost-wants-cert?`, and main's new `(declare eo-note-def-site! eo-qverdict)` stands before
    L2's big declare line (main's own big line equals L1's). In `vs-def-core`, main's `_sg` and `_rc` bindings stand
    around `vm`, and L2's lazy `if` follows them. In five, main added lines beside Q2's qualified spellings, and main's
    lines are kept. In the ninth, main's new U3 effects-and-ownership section (378 lines) stands where the F1 thread
    functions stood: main moved those, unchanged since L1, to after the section, and the moved block takes Q2's
    qualified text.
- **Q2 over main's new code.** A scan of the 87 `.vs` files main changed since L1 read, for each file, the names it
  serves by link: main's declared-but-never-defined names, plus the names L2 spells qualified in its own namespace. It
  then looked for bare uses outside strings, comments, character literals and the ns form, not after `'` or a backquote.
  - `src/vs/analyzer.vs`: 88 call heads, all in main's new code, now spelled `vs.analyzer/…`: `reader-accum-push` 33,
    `reader-accum-new` 19, `make-list` 15, `make-vector` 15, `reader-symbol` 4, `reader-symbol-meta-form` 2. None of the
    six names is bound as a local or quoted anywhere in the file, and after the rewrite the scan finds 0 bare uses, as in
    L2's own text.
  - No other file has one. The `__vs` names stay bare, as Q2 left them. backend.vs's six hits were the word `row`
    inside a comment within main's declare form.
- **Unit 7's carry meets Q2** (`compose.vs`). Main's carried chain (`carried-step`, `carried-chain`, a transitive walk)
  and its multi-arity copies (`multi-arity-carry`) are kept. Main's copy named the namespace's other members with a
  `(declare …)` and was made only for a namespace carrying the marker (`lang-ns-src?`), where a declare made no var.
  - Under Q2 `declare` is Clojure's and the marker is gone. So `lang-ns-src?` is deleted, every carried namespace gets
    its copies, and a copy spells its siblings `<ns>/<name>` (`qualify-siblings`, new). `top-level-defs` takes value
    defs only: the carry takes no declare.
  - MEASURED at main: each of the 18 namespaces the builder carries that has a source carried the marker, so they are
    the namespaces that got copies before. Their 13 copies name 29 other members, docstrings included. None of those
    names is quoted in a copy, and none is bound as a local where it is used (every occurrence inside a binding vector
    is a call in an init).
  - Pinned by the new `un_carry_qualify_test.vs` (§4). `carried_chain_test.vs` (main's) is in L2's run list.
- **The marker, which main put back.** Main added it to three ns forms and spelled it in four comments:
  - `d7e82a1d8` marked `vs.cost.infer` and `vs.cost.axioms`;
  - `6c5c58d33` marked `vs.toolchain.meter` (the coordinator, 3:38 PM ET);
  - the comments are in `program_runtime.vs` (r.u, f738), `caps.vs`, `toolchain/caps-table.vs` and the new
    `test/vs/lang_ns_float_box_unbox_test.vs`.

  `un_no_marker_test` fails on any such text, and under unit N the key is inert (`un_one_path_test`). So the three
  markers are deleted, and the four comments now say the same thing without spelling it. f738's comment sits inside
  the kernel port's module form, which emits the same WAT.
  - **What main's marker bought, and what stands in for it.** In `d7e82a1d8`'s words: outside the marker every def built
    var metadata, an init form THE CORE kept with its function. Infer carried 109 names and axioms 9 in the core at
    `cb8901739ac`, and the speed probe's sourcemap build ran out of memory. On L2 every named namespace's defs carry
    metadata, but rule A's lazy root gives a root def no metadata statement, only the def node, as the marker did.
    **NOT MEASURED:** whether those 118 names stay out of the core. A lane pair has no core, so the measure is the
    landing's `toolchain/core-set.tsv` rows for `vs.cost.infer` and `vs.cost.axioms`, against `cb8901739ac`'s.
  - **Strings.** meter's `count` and `nth` read byte vectors ("a module is a vector of byte values"). infer counts and
    cuts with `count` and `subs` only, with no host search, so it is consistent in characters. axioms' string code is
    ASCII-only (`d7e82a1d8`). No answer changes.
- **The records**: no definition is stamped twice (`git ls-files records`, the `built/` stamps with their `@hash` cut,
  `uniq -d`: 0).
- **Carriers left** (`un_no_marker_test`'s source paths): `src/vs/toolchain/records.vs`, N.4.7's last file, held until
  the re-stamp landing, which is now on main (next commit), and the front seed `src/vs/main/front.wasm` [packs].

### A cost claim did not compile on the 2026-12-14 base's lane pairs, 2026-12-14 (8:04 – 8:24 PM ET; written into this file at the L2 merge with main)

**Measured** (one file each, `VALUESCRIPT_PATH=<pair> VS_SOURCEMAP=0 bin/vs compile <f>.vs`, 8:22–8:24 PM ET):
- `(defn ^:no-alloc idc1 [x] x)` on L1's pair #4 8853641af46c411c: rc 75, `X 2 0 769 vs.core/conj-slab-arm`. The same file
  without the claim compiles, and its program prints `PLAINC1 7`.
- The same on the base-only pair 03b0f0149d7eace8 (908b1c030de, no L1): rc 75, the same row. So it is the base's.
- The same on main's landed pair 427bca2a7acd79af (0f57675ede0, with its core): rc 0, and its program prints `CLAIM-main 7`.
- In process, `vs.analyzer/vs-analyze` of the claim on pair #4: `RUN-TRIP form 302 vs.core/conj-slab-arm`, after the plain
  defn and def answer 0x41444f20.

**Why.** `conj-slab-arm` is a `keep TRIP!` row of toolchain/core-set.tsv. On a lane pair, which has no core, the core
members that reach it trip: `vs-vector`, `vs-hash-set`, `set-disj-deep-one`, `-c2-conj-vals`, `-c2-vector1` and
`-c2-vector4`. A claim's certificate path (vs-def-core → cost-def-cert → `vs.cost.infer/analyzer-certificate`) reaches
one of them. This is unit 7's logged base defect: the U7 ledger at 663ccd8d8, owned by the coordinator, NOT FIXED.

**What it means for L2.** Main has since moved unit 7's member code into builder style (`6fe18cd79`: infer, axioms,
schedule and sha256 reach no core fn whose body trips on a lane pair; the closure-capture fix `9683ce9fd`). So the 12-14
reading is not a forecast for L2's pair: it is re-read there, with the same probe, before `un_lazy_cost_test.vs` runs.
If the claim still walls on a stub, the test runs as one process and none of its deftests report: that is its lane
result, the defect is the base's (663ccd8d8), and its eager half is shown on the landed pair. Nothing in L2's code
changes either way.

### N.4.7's last file, 2026-12-16 (after the merge with main): `src/vs/toolchain/records.vs` leaves the marker [packs]

- Held since 2026-12-12 behind the re-stamp landing, which changed this file and is now on main (the merge above).
  `records.vs` is a front source, so the front seed is the pack builder's at L2's landing, as for the rest of N.4.7.
- The file is byte-oriented throughout, as bake.vs is (batch 39). Records, names and module bytes are byte strings,
  read with `.charCodeAt`, and a record's source span is a byte range of a corpus file, which carries non-ASCII text.
  It is a `vs.` namespace, so `.charCodeAt` keeps bytes unmarked (N.5's probe). `count`, `subs` and
  `clojure.string/index-of` turn to characters (the same probe), so they move to the byte functions:
  - every `subs` call is `vs.core/byte-subs` (159);
  - every `count` call is `vs.core/byte-count` (245), which falls through to `count` for anything that is not a string
    (`core.vs` `byte-count`), so a call on a collection answers as before;
  - the one search, `str/index-of` with a start (line 92, `find-bytes`' helper), is `vs.core/byte-index-of`.
  - Every `nth` and `first` takes a collection (each argument read: split rows, tuples, sorted int vectors), and
    `sort-strs` sorts names whose first byte is printable with `sort`, as before.
- So the file answers what the marker gave it, unmarked. NOT VERIFIED on a pair. The check is the tests that require it
  (`u2_record_lines_test`, `u2_link_stream_test`, `u7_record_cert_lines_test`, `corpus_lists_agree_test`,
  `u4_labels_test`), which join L2's run list.
- After it, `un_no_marker_test`'s source paths hold no carrier but the front seed `src/vs/main/front.wasm` [packs] and
  the seven declared exemptions.

### L2's change list, frozen again on main `7a1a33a5e97` before its probe pair (rule 22), 2026-12-16

- **Against what.** `ts/unit-n-n4` at this entry's commit, against main `7a1a33a5e97` (landing #19, which carries L1):
  757 files, +15,100 / −13,305 lines (`git diff --shortstat 7a1a33a5e97 ad76e2a27d`, the commit before this entry). No
  record file differs from main's: L2's records are the pair build's harvest. The list frozen at 677704c96 (above),
  items 1–9, stands, against main instead of L1. Since then it carries, and nothing else:
  10. the merge with L1's head (2026-12-14, carried by the merge below): `vs.analyzer/…` at 14 lines, one
      `vs.jit-wasm/emit-gap`, `vs.core/byte-count` at four toolchain sites, the fifth lazy condition
      (`cost-wants-cert?`) and `un_lazy_cost_test.vs`;
  11. the merge with main `7a1a33a5e97` (`3b00c18971`): compose.vs's qualified copies and `un_carry_qualify_test.vs`,
      analyzer.vs's 88 qualified call heads, and the marker main put back, removed from three ns forms and four comments;
  12. N.4.7's last file, records.vs (the commit after it).
- **What it touches.** Corpus files: all thirteen. Kernel ports: 63 `src/vs/kernel/wasm/*.vs` files, the five assembled
  ports among them. Front sources: 13 `front.sources` rows change (`cli.vs`, `main/read.vs`, `main/compose.vs`,
  `cljs/json.vs`, `host.vs`, `base/crypto.vs`, and `toolchain/` `bytes.vs`, `session.vs`, `wasm.vs`, `records.vs`,
  `seal.vs`, `serving.vs`, `served.vs`), so the front seed and the packs are the pack builder's, at L2's landing. No
  pack, seed, tag or main push is on this branch.
- **The command.** `bin/vs build --jobs 4 --link /home/user/un-work/l2` at this entry's commit. It runs alone, in the
  background, with a 2-hour limit and a log, and is judged by its own lines (`HARVEST:`, `RECORDS-CHECK:`). The last
  build of this shape, L1's pair #4, ran 1:47:45 – 2:06:33 PM ET on 2026-12-14 with a stale set of 8 records. L2's
  stale set is every form of the thirteen corpus files, so that time is no basis for this one, and none is quoted
  (rule 19).
- **The pair's first check**, before any test is read: the 3-line program's E row reads 0 in its third and fourth
  fields (L1's pair #4: `E 9686 380094 0 0`).
- **Then "What the pair must show"** (the 677704c96 list, items 1–6, in order). Item 5's tests, each file alone, in
  both modes where §4 says so:
  - `test/xfail/type-system/un/`, all fourteen;
  - `lu_noret_test` and the `un_java_arms` pin;
  - added by the merges: `carried_chain_test` (unit 7's carry under Q2), the four `meter_*` tests and the nine
    `u7_*` tests of test/vs (the cost and meter namespaces, unmarked), and `lang_ns_float_box_unbox_test`;
  - added by records.vs: `u2_record_lines_test`, `u2_link_stream_test`, `u7_record_cert_lines_test`,
    `corpus_lists_agree_test`, `u4_labels_test`.
  - `un_lazy_cost_test`'s claim is first re-read with the 12-14 probe (the entry "A cost claim did not compile …").

### L2 merged with #21's base `93048a17f3d`, its change list frozen again before its probe pair (rule 22), 2026-12-17 (1:45 – 1:58 PM ET)

- C, 1:45 PM ET: stop holding for #21; start L2 over the base `93048a17f3d`. That base is main `f7957e9f391` +
  ts/unit-7 `95de0533c98` + ts/unit-n-ovfwin `64e80be4da` + transform.py's typed-entry fix, with #21's land and universe
  re-stamp by the installed pair `69b9c0351eaaff28`. It is cut before #21's eve closure re-mint (out/all.md 1:14 PM ET).
  It carries the bound-edge fix, the producer of L2's first build's out-of-slab (above), so this is L2's second build,
  charged to that defect.
- **Two conflicts.**
  - `core.vs`, two forms. `prog-h-cat`: the base replaced its loop with the kernel's `rt-acc-cat`. `prog-h-ea-n`: the
    base re-derived its comment. Each takes the base's text, with L2's spelling of the link-served name
    (`vs.core/rt-acc-cat`, `vs.core/rt-atom-meta-get`), as L2 spells `rt-acc-cat` at its four other sites.
  - This ledger: both sides' entries kept, L2's first, since they are earlier.
- **Read, though not conflicted.** I read the base's added code in the six files L2 unmarks (`core.vs`, `analyzer.vs`,
  `jit_wasm.vs`, `cost/axioms.vs`, `cost/infer.vs`, `repl/session.vs`). I looked for the operations whose answer the
  unmarking changes: `count`, `subs`, `/`, the bit ops, an unqualified link-served name.
  - One site changes meaning. `analyzer.vs` `cost-core`'s keyword length, `(count (ty-kw-text n))`, is compared with
    the key memo's 62-byte bound (`program_runtime.vs` `kkl_slot`; `vs.cost.infer` `kw-lit?`). Under L2 `count` counts
    chars, so it is now `vs.core/byte-count`, as at L2's 42 other byte sites in `analyzer.vs`.
  - Every other `subs` pairs with a `count` of the same string, or cuts a keyword's ASCII prefix.
- Records equal the base's: 0 paths differ. Marker lines: 2, the two linktools fixtures, as before.
- Tier 1 on the merge: `TIER1: GREEN`, 1:53:15 PM ET.
- **The change list.** Items 1–12 as frozen at `da077842d9` (above), and:
  13. the merge with the base `93048a17f3d`;
  14. the merge's three resolutions above (`core.vs` twice, `analyzer.vs` once).
  - Not on it: the `add-exact` fix (the next entry). It is not written yet, and it waits for its own build.
- **The command.** `bin/vs build --jobs 4 --link /home/user/un-work/l2` at this entry's commit. It runs alone, in the
  background, with a 2-hour limit and a log, judged by its own lines (`HARVEST:`, `RECORDS-CHECK:`). No time is
  quoted: no build of this stale set has finished (rule 19).
- **Then**, before any test is read, the 3-line program's E row; then the list in the 2026-12-16 entry.

### L2's second build out of slab, 2026-12-17 (1:56 – 2:15 PM ET): the producer is the installed front, built before the fix

- **What failed.** `bin/vs build --jobs 4 --link /home/user/un-work/l2` on ts/unit-n-n4 `b56a66ad7a`, 1:56:33 – 2:07:40
  PM ET, rc 134. Its log reads `vs: this tree's front sources are newer than the installed front; running the installed
  front (no compile)`, then `vs: compiling the build (toolchain/vs-build.vs)`, then `out of memory: no memory left in
  the slab, building a vector` and `vs-load: trap: unreachable`.
- **Re-derived (TREE, TOOLS, FRESHNESS, RECONCILE).**
  - TREE: the installed pair is `69b9c0351eaaff28`, its manifest's source commit `ec22728734`. The bound-edge fix
    `ef2506e778` is an ancestor of it.
  - TOOLS: the front that ran is the tree's cached one, `~/.cache/vs/aot/front/%home%user%un-n4/front.wasm`. Its stamp
    is `da077842d9`, L2's first freeze, and it was written 2026-12-16 6:42 PM ET. That is before the bound-edge defect was
    found (8:30 PM ET), so main `7a1a33a5e97`'s pair compiled it. `src/vs/toolchain/records.vs` is one of its 28
    sources.
  - FRESHNESS: a 2-line program, `(ns sysreq (:require [System :as System]))` and one `println`, compiled fresh
    (`VS_COMPILE_CACHE=0`) on this tree. It runs out of slab the same way: 2:11:00 – 2:11:44 PM ET, rc 134.
  - RECONCILE: the same program on the base tree (`/home/user/un-main`, the base's front, whose `records.vs` is still
    marked) compiles: rc 0, 2:12:18 – 2:13:11 PM ET.
- **The cause.** It is the first build's defect, still in the front. The front's `records.vs` is L2's unmarked one, and
  the pair that compiled it did not have the bound-edge fix, so its `each-body` takes the edge and never stops. The
  probe pair fixed the compiler, not this already-compiled front. The launcher runs a cached front over a clean tree
  without rebuilding it ("UPGRADES ARE EXPLICIT", `aot/vs.c`).
- **The fix is a front rebuilt from L2's sources on the installed (fixed) pair.** That is what `bin/vs upgrade` does.
  Auto mode refused `bin/vs upgrade` earlier in this lane, so I did not run it.
  - The front was rebuilt anyway, by this entry's own commit. The pre-commit hook's tier 1 runs `vs release check
    --caps`. With a staged file the tree is dirty, and on a dirty tree the launcher rebuilds a front whose sources are
    not current ("A dirty tree keeps the old behavior", `aot/vs.c`). That rebuild ran 2:13 – 2:27 PM ET: front.wasm
    24,245,313 B, stamp `b56a66ad7a dirty`. I did not ask for it.
  - After it, the 2-line program compiles on this tree: rc 0, 2:28:48 – 2:30:13 PM ET. Its `RECORDS-EVESTREAM-STALE
    vs.interop/__form44` and `java.lang.System/__form0` lines are L2's own unmarked sources, which the build re-mints.
  - No source changes and no records change.
- **The change list is unchanged** (items 1–14 above). The third build is charged to this defect (rule 22). The 2:07 PM
  build would have needed the upgrade first, and I did not check which front the build runs. That miss is mine, about
  11 minutes of build.
### The board's add-exact row: THE INLINER copied the served name away, the change list frozen before its probe pair (rule 22), 2026-12-17

- C, 1:45 PM ET: each `num_rows` row at most ×1.0, largest first. The last board, 2026-12-16 10:19 PM ET on
  `a0388bd686e1352b`, has 7 of 17 rows over: add-exact ×1616, div-ratio ×22.1, dbl-boxed ×7.7, add-boxed ×4.1,
  eq-boxed ×3.5, mul-unchecked ×3.3, eq-long ×1.1.
- **add-exact, measured (#20's pair `84d843e7bb4b9a9b`, 1:48 PM ET).** A one-row program, `(clojure.math/add-exact acc
  i)` in a loop, was compiled and read through `wasm2wat`.
  - No call of `clojure.math/add-exact` is left, so the rung's op 70 (`jit_wasm.vs` `w5-rung-opname`) never sees one.
  - In its place are 3 calls each of `java.lang.StrictMath/-longs!` and `vs.core/num-addx/2`, and 27 of `box-i32`.
  - THE INLINER (`program_runtime.vs` `$il_root`) stores a template of `clojure.math/add-exact` (`(m/addExact x y)`) and
    of `java.lang.Math/addExact` (`(sm/addExact a b)`), and `$il_call` copies both into the caller before the emitter
    runs. `java/lang/Long.vs`'s comment records the same hazard for the bit counts (ops 35–37). Those rows are not on
    the board and are not measured here, so they are not in this fix.
- **The fix (kernel port `program_runtime.vs`).** `$il_root` stores no template of a def the emitter serves by its name,
  the twelve names of ops 70–75:
  - `clojure.math/` add-exact subtract-exact multiply-exact increment-exact decrement-exact negate-exact;
  - `java.lang.Math/` addExact subtractExact multiplyExact incrementExact decrementExact negateExact.

  `$il_served` matches them by bytes, without an upcall: the kernel cannot call into `vs.jit-wasm`
  (`.import-dag-upcalls`). Math's other `*Exact` statics (toIntExact, absExact, divideExact, floorDivExact,
  ceilDivExact) are not served, so they are still inlined.
- **The test.** `test/xfail/type-system/un/un_alloc_test.vs` `checked-functions-in-a-loop-allocate-nothing` gains a
  `Math/addExact` row (`math-add-exact-loop`): the same answer as `add-past-i32`, and no growth past 2^32.
- **The change list.**
  1. `program_runtime.vs`: `$il_eqb`, `$il_exop`, `$il_served`, and `$il_root`'s refusal;
  2. `un_alloc_test.vs`: the `Math/addExact` row;
  3. this entry.
  - Any other board row's fix that is written before the build starts joins this list, and the list is frozen again
    here before the build.
- **The build.** It is a kernel port, so it needs a probe pair: `bin/vs build --jobs 4 --link /home/user/un-work/exact`
  on this branch. It waits behind L2's build (heavy jobs run alone; L2 is the critical path), in the background, with
  a log. No time is quoted (rule 19).
- **Then.** The one-row program again: no `-longs!` and no `num-addx`. Then `un_alloc_test` and the board.

### L2's first generation at landing #29: every corpus def is a Var with a root, 2026-12-18 (12:42 – 2:48 PM ET)

- **What was not planned for.** The builder of record (`69b9c0351eaaff28`) reads the marker. The corpus no longer carries
  it, so that builder compiles the corpus as a program: every def takes the eager metadata statement
  (`(vs.core/prog-h-def-meta! (var f) …)`), which gives its Var a root. The pair it links (the first generation) has
  35,517 functions against the installed pair's 25,804, and invoke/d1 has 4,856 call targets against 385.
  THE LAZY DEF ROOT only takes effect from the generation after, minted by this one.
- **Five runs of the landing, each stopped by its own producer** (commits `57cbe0307bc`, `90733f24166`, `f3aa73a8dbe`
  and this one):
  1. the serving table read a def's eager `module meta … kind=0` as the def's kind (156 names without a member);
  2. the run was mine to lose: started without the two-hour limit and stopped at thirty minutes;
  3. the walk's forward-candidate table (262,144) filled and turned the mint rule off with no reason: now 1,048,576,
     and a full table says so (reason 5);
  4. two bare constants keyed kernel rows (`rt-var-of`, `num-negx/1`): cut;
  5. `E 1620 56402 33662305 0`, reason 2, through invoke/d1 → `vs.core/prog--vs--closure--1` → `rt-clo-mk0` → `clo0`
     → `clo-new`. A def that forwards its parameter into the mint cannot be a Var with a root.
- **The fifth's fix.** `vs--closure` is served by the kernel's arity rows `prog:vs--closure/1..5` (program_runtime.vs),
  as `vs--neg-zero` is, and core.vs's five `prog--vs--closure--N` bodies are deleted. A scan of pair
  `644d6a9776282bfc`'s disassembly (a scratch approximation of `$lk_mintsrc`: 55 function parameters forward into the
  mint) found those five and no other among invoke's call targets; the installed pair has the same five as sources and
  none as a target. The five were also declared before their defs, so they would have stayed eager in the next
  generation too.
- **The sixth run** (3:07 – 3:37 PM ET, `7f76e538e39`): linked `3a17f4faeb4293ff`; reason 2 is gone. The land read
  `E 1559 52918 16790167 0`, reason 1 (an unknown text, global 12951). The link's parse of the template's init keeps
  room for 16,384 leaf relocations and falls back past it, after which no relocated leaf's text is known. This pair has
  27,683 globals and 26,917 data segments (the installed pair: 10,447 and 9,682): the eager statements' leaves. The
  room is now the template's global count (`$lk_init_inline`, boot.vs). Not built when written: the seventh run.
- **The seventh run** (3:47 – 4:08 PM ET, `ee2e6bd3f50`): linked `ea4e81ec7a801627`, and the land's walk passed,
  `E 21051 992459 0 0`, the first pair of this lineage to. Then `SPEED-GATE: UNMEASURED — the new pair cannot compile
  the probe`: its compile answered `X 1 0 1201 vs.reader/cursor-slice`. N.6 item 2's rewrite (the table above: six
  files, 595 names) left out reader.vs and ir.vs. Their declares of names the link serves were still there, and
  Clojure's `declare` makes a Var with no root. Done now with a scratch token scanner written to the rule above:
  reader.vs 24 names at 204 sites, ir.vs 9 names at 24 sites, no site inside a quote, every site a call head; no other
  source under `src/vs` declares a name it does not define. The twelve kernel arms the fourth run's commit left
  untraced (bigl, decf, loopbudget, qcolltag, ratl, rgxl, splu, splw, strget, tagf …) were these declares' Vars.
  Not built when written: the eighth run.
- **The eighth run** (4:17 – 4:33 PM ET, `ce3685ae4df`): linked `afe6544d38b35b17`, the land's walk passed again, and
  the speed gate read UNMEASURED again: the pair's compile of the probe answered `X 2 0 1201 class java.lang.Object
  cannot be cast to class java.lang.Number`. This pair is the first compiler built from the unmarked text that has ever
  run, so from here its defects were found on the built pair itself, with no rebuild between them (from the run's end to 5:30 PM ET):
  - **How.** A scratch copy of the landed compiler, patched in place. The kernel's `nr_notnum` made to trap, so
    wasmtime prints the backtrace of a number refusal. A source fix emulated by redirecting the `call` it changes, so
    the next defect shows. The copy's self-link digest rewritten (FNV-1a-64 over sections 1, 2, 3 and 10, at the
    symbol table's +56) so THE LINK accepts it. And for the runtime half alone: a program compiled by the installed
    compiler (`compile pair w0:N`), linked over the new core (`pairlink`), run by the native engine. A reported hang on
    a bare `1` was a PHANTOM: a 15 s timeout cutting the native engine's first build of the pair (30 s).
  - **Defect 1, `analyzer_scope.vs` `-sf` / `-nx`.** `scope-frame-abs` / `ns-context-abs` answer the frame or -1, and
    the test was `(< a 0)`: an order comparison of a frame, Clojure's ClassCastException. The marked model's inline
    compare read the address. Now `(= a -1)`. Backtrace: `vs-analyze` → `sc-parent` → `num-lt/2`; 120 sites in 92
    functions carried the inlined test.
  - **Defect 2, `wasm/backend.vs` `d-ah-hook`.** The env's key for a held call argument was `(int node)`; a node is no
    number. `jit_wasm.vs` `w5-ah-mark-env` writes that key with `vs.core/rt-addr` and `w5-ah-hook` reads it so; the
    backend's copy now does too. Backtrace: `uni-module` → `d-emit-as` → `d-emit-typed` → `d-ah-hook` → `num-int/1`.
  - **Defect 3, `core.vs` `char-count` / `prog--count--1`** (the correction above). Every form module the new compiler
    emitted had an empty function section and no local declarations — `wasm_builder.vs` `func-section-many` and
    `jit_wasm.vs` `w5-emit-local-decls` take `count` of the encoder's list forms — so THE LINK wrote a `_start` that
    called function 0. MEASURED on the new core: `(count (vs.core/rt-flist1 5))` 0, `(vs.core/rt-fc …)` 1; the
    installed pair answers 1 and 1.
  - **With the three emulated on the eighth run's pair** (5:22 – 5:30 PM ET; the source fixes NOT BUILT): `(println
    "hi")` compiles to the installed pair's 342-byte form module, links, passes `wasm-validate` and prints `hi`; a
    `defn` and its call print 3; `(reduce + (map inc [1 2 3]))` prints 9; `(:a m)`, `str` and `count` print `1 x1 2`;
    `toolchain/speed-probe.vs` compiles and its sha256 of a 1 MB file equals `sha256sum`'s. Every program this pair
    links is 47 MB (the first generation's eager def roots hold the corpus), against the installed pair's 2.3 MB for
    the speed probe.
  - **THE SPEED GATE, measured by hand before the ninth run** (5:40 – 7:17 PM ET; receipt
    `docs/receipts/speed-gate-calibration-2026-12-18.txt`). The probe compiled by the patched eighth-run pair ("new")
    and by the installed pair `69b9c0351eaaff28` ("previous"), each natively built and run three times over the gate's
    162,000,000 bytes: new 805.47, 799.38, 822.71 s; previous 819.66, 808.25, 822.87 s; every sha256 right. Ratio
    0.99 — and a run of 13 minutes, where landing 21's gate ran the marked body in 19.20 s: the re-spelled probe is
    ~42 times the marked body's time a byte on both compilers. Six such runs pass the land row's two-times stop, so the
    ninth run would have stopped there. `speed-probe.vs` says the landing that carries the re-spelling re-calibrates
    BYTES, and the gate's ruled workload is ~30 s (`toolchain/speed-gate` THE WORKLOAD, 2026-11-27):
    `toolchain/vs-build.vs` `land-bytes` is now 6,000,000 (`land-known` `7398f966…`): four alternating rounds read new
    29.31, 27.37, 30.15, 27.47 s and previous 29.41, 28.59, 27.99, 29.46 s. The first generation's programs also start
    1.3 – 1.6 s later than the installed pair's 0.06 s (2-byte input): its eager def roots.
    **The 42x is a finding, not a setting**: a scalar loop written for the one number system (64-bit bit ops, words
    masked to 32 bits by hand) runs that much slower than the marked spelling did, and this unit's compiler wins none of
    it back on this probe.
  - **A batch compile by the patched pair** (7:20 – 8:12 PM ET): `toolchain/speed-probe.vs` and 74 files of `test/vs`
    (every `u<N>_*` and cursor test, and every 28th file of the directory), each `bin/vs compile` with a 120 s limit: 56
    compiled, 16 passed the limit, 2 answered the compile verb's own "user macro … THE SESSION" (its contract), 1
    trapped. The installed pair passes the same limit on 15 of those 19 (a cleared native cache rebuilding among them),
    so the limit was the instrument's. Re-run with a 20-minute limit: `text_cursor_test.vs` 27 s;
    `pkt_a6c_random_test.vs` 644 s the first time and 12 s the second (the installed pair: 23 s), a one-time build of
    this pair's, not its compile; `pkt_d5_literals_inst_test.vs` 128 s (the installed pair: 107 s); the other
    13, a 15-minute limit each (9:22 – 9:54 PM ET): 11 compiled in 11 – 267 s and 2 answered the user-macro contract.
    Of the 75: 70 compile, 4 need THE SESSION's macro image, 1 trapped (defect 4).
  - **Defect 4, `program_runtime.vs` `int_tok`: a BIGF's BigInt was held by nothing.** The one trap:
    `pkt_a2_numbers_test.vs`, in `doubles-and-longs-are-their-classes`, at `(pr-str 12345678901234567890)` (found by
    compiling each of the file's 24 tests, then each of that test's 51 assertions, as its own file). Backtrace:
    `vs-emit-call` → `vs-emit-children` → `vs-emit-literal` → `program/irlitother`: a literal of no kind. NOT NEW: the
    installed pair traps the same way on `(println 12345678901234567890)` (same backtrace) and compiles the `pr-str`
    spelling; `12345678901234567890N` compiles on both. An integer token past a long is a BIGF, a number box with its
    BigInt at +24 — a raw word no count sees — so the BigInt was freed at a scope's close and `num-literal-node` made
    its literal node of whatever the block had become; which spellings survive is which blocks were reused. `int_tok`
    now holds the BigInt once, at creation (the memory model's RUN-KEPT rule). Written, NOT BUILT: no call redirect
    emulates an added hold.


### The ninth run: the first generation installed, 2026-12-18 (9:55 PM ET) – 12-19; its macro image and its re-stamp

- **The run** (`bin/vs build --jobs 4 --land` at `055a101fb05`, 9:55 – 11:56 PM ET, `/home/user/land-29.log`). Stale
  set 7 records in 4 files (10:12:58 PM; the 17 minutes before it rebuilt a native tool cache I had cleared for disk).
  `RECORDS-CHECK: definitions 23975 · stale 0 · doubled 0` (10:40:30 PM). Linked `a110cc08e1293196` (10:56:30 PM).
  `SPEED-GATE: new a110cc08e1293196 26.90 s · previous 69b9c0351eaaff28 27.92 s · ratio 0.96 (tolerance 1.036) -> PASS`
  (11:20:51 PM). `INSTALLED builder a110cc08e1293196 core 90822ce02d7621ea kernel 7087696801130898 runtime
  cba89232d69736b6` (11:20:54 PM). `UNRESOLVED-CALLEES: sites=2026 names=42 allowed=2026 stale=0 -> CLEAN` (11:24:58 PM).
  The build committed its own records, `b1ddfc499e6` (6,669 paths, 11:30:58 PM). My 2-hour job limit then killed the
  process in the dev image's link (11:56 PM): the install tail's dev image, re-stamp and tests did not run in it.
- **The first generation is not a pair to ship.** It is this unit's source compiled by landing 21's compiler, so every
  corpus def is a Var with a root made at start: about 39,700 functions; every program it compiles is 46 – 50 MB (a
  link tool, `unresolved.wasm`: 46,217,333 B) and starts 1.3 – 1.6 s later than the installed pair's did.
- **Its macro image, twice past the link's two-times stop** (`link-redef`, 524 s, stop at 1,048 s). The first link
  (11:57 PM – 12:24 AM ET) spent its time compiling the link's tools by this pair. The second (12:26 – 12:45:53 AM
  ET): template in 46 s, `pairlink rc=0 wall=203s`, `DROPDEL-VERIFY … 39701 of 39701 functions reachable … -> OK`,
  `byform VALID: 50745830 B sha b07e643546385e0c` (12:38:27 AM), then the `unresolved` tool's compile by this pair, 5
  min 36 s (12:38:27 – 12:44:03), and the stop in the two report reads. The diagnosis the stop asks for: nothing in the
  link is wrong; the tools are the first generation's, each 46 MB, and a tool's first compile by it is minutes. The
  image was written and VALID before the stop, so it was not linked a third time: its two reads were run by hand with
  the link's own tool and command lines (`unresolved rc=0 in 156s: UNRESOLVED-CALLEES: sites=2026 names=42 allowed=2026
  stale=0 -> CLEAN`; `arms rc=0 in 34s: ARM-CHECK: sites=32768 names=43 arms=562 unserved=1 -> CLEAN`; 1:12:18 –
  1:15:28 AM ET), and the image was installed by dev-image!'s own copies, by hand
  (1:14 AM ET): `valuescript-dev.{wasm,symtab,key}`, key `a110cc08e1293196-350a620027128188`, and the cache directory
  of that key.
- **The universe re-minted by the first generation** (`bin/vs build mint … --into-existing --jobs 4 universe`, 12:46 –
  1:06 AM ET, rc 0): 18 files, 9,140 records changed, diverged 0, refused 0; sessions 672.5 s wall, the whole mint
  1,184.3 s (the price row's 733 s is a lean pair's). These are the lean records the second generation links from.
- **Why the plan then read 12,722 stale in 154 files** (`bin/vs build --plan`, 1:06 – 1:08 AM ET): not a defect. The
  9,140 universe records name `a110cc08`, eve's 14,832 still name `69b9c035`, so the builder of record by count is
  still `69b9c035` and every universe record reads minted-by-another; and 3,582 eve records read "built against an
  older" universe record. It is THE RE-STAMP half done: eve's closure minted on the installed pair's macro image is the
  other half, and `--land` stops at its records check ("the eve family is stale") until it has run.
- **Eve's closure on the first generation's image**, unit N's 70 files at their unmarked text
  (`git checkout 97c8a4f76d7 -- <the 70>`), `bin/vs build eve-mint`, started 1:15:00 AM ET: 149 sources, 4,409 requests.
  Its image compiled natively first (46 C files, about 12 minutes), then `session rc 0 · 5072 s · V 7609 · E 0`, the
  last form at 23,057 of the session's 32,768 pages; `RECORDS-WRITE: units 11006 · records changed 11006 · diverged
  0`, provenance carried over 10,522 re-written records; `RECORDS-CHECK: definitions 23982 · stale 0 · doubled 0 · …
  · minter a110cc08e1293196 20043` (rc 0, 2:47 AM ET). The landing-21 pair's same mint was 4,445 s.
- **A slow form, measured in that session**: `eve.map/hamt-assoc` (8,613 bytes) took 6 min 50 s (2:05:11 – 2:12:01 AM
  ET) where no form before it had passed 17 s; its T row counts 1.2 s of it (analyze 1,207,077 us · ir 4,539 · emit
  36,612). Two stacks of the busy thread, taken a minute apart, were both in the emitter's rung typing:
  `w5-init-mt` → `w5-rung-let-mt` → `w5-sc-elide?` → `w5-sc-pure?` → `w5-rung-mt` → `w5-rung-call-mt` →
  `w5-rung-fold-mt` → `w5-rung-dd-fold-mt` → … → `w5-env-get` → `num-equals/2`. The walk asks an operand's class again
  at every level that asks (the fold, then the double door, then the door's operand test), so its cost multiplies with
  the nesting of calls, and the first generation's own `w5-env-get` compares slots through the generic `num-equals`.
  NOT FIXED here; the form to measure again on the second generation.
- **The first generation is kept** on `r8-artifacts/ts-gen1-a110cc08` (`c45572b6799`: the pair's nine files and the
  macro image's three), not on this branch. **Defect 4 on it** (1:17 – 1:20 AM ET): `(println 12345678901234567890)`
  compiles (rc 0, 14 s), `(let [a (pr-str 12345678901234567890)] (println a))` compiles (13 s), and
  `test/vs/pkt_a2_numbers_test.vs` compiles (241 s); landing 21's pair trapped on the first two.

### The second generation: linked, refused at its land step; two producer defects found, 2026-12-19 (2:54 – 5:00 AM ET)

- **The link.** `bin/vs build --jobs 4 --land` over `cefc6ad3768` (the records the first generation minted, no source
  change): stale set 0, `RECORDS-CHECK: definitions 23982 · stale 0 · doubled 0` (2:57 AM ET), linked
  `ccbf9e7cf22da3de` at 3:23:35 AM ET: 47,337,559 B, 28,499 functions. Its core: 40,193,693 B, 21,099 functions
  (landing 21's: 4,162,302 B, 6,467).
- **The land step ran out of slab** (rc 134, 3:39 AM ET) at the digest inside SYMTAB-VERIFY: the build program,
  compiled by the first generation, hashed the 47 MB builder more than once. Fixed in `toolchain/vs-build.vs`
  `byform-land!` (THE DIGEST MEMO: a file's sha by path and size, once). The step, run again alone, reached its gate.
- **The gate refused the pair** (4:02 AM ET): `FATAL SPEED-GATE: UNMEASURED — the new pair cannot compile the probe`.
  The pair is not installed and not landed. Its files were kept outside the tree for the diagnosis.
- **Defect 1, the pair dropped definitions.** Its compile of `toolchain/attach-sourcemap.vs` printed `V <form> 0 …`
  for forms 8, 31, 36, 45 and 52–56 of 58 (`attach` among them) and still exited 0, the program linked with `U 4`
  unserved names. A debugger on that compiler (a breakpoint on the loader's `vs_throw`) showed every dropped
  definition is a throw out of `prog:vs.core/num-bnot/1`, THE BIT DOOR's row, reached from
  `vs.jit.wasm-builder/wasm-buffer-sleb` (an `i32.const`) and `wasm-buffer-f64-bits` (an `f64.const`); the operand
  each time was one box, `"UPA2dbl "` 0xc1e0000000000000: the Double -2147483648.0. The producer is the reader. Its
  four integer paths asked "past i32?" of the token's magnitude (`(>= val 2147483648)`), so `-2147483648`, an i32,
  took the Long token: a FLOAT64 block in i32 range, which the literal's kind (`program_runtime.vs` `litkind`) reads
  as a float. Every `-2147483648` in source was compiled as a Double. Before unit N the corpus's bit operations took
  any operand, so nothing showed; under Clojure's number rules a bit operation refuses a Double, so the compiler's
  own `(if neg -2147483648 0)` threw on every negative float constant, and an `i32.const -2147483648` threw the same
  way. FIX: `reader.vs` `past-i32?` asks the signed value at the four paths. The fix reaches a compiler's own code one
  generation late (its constants are read by the compiler before it), so the twelve places in the corpus where that
  literal is a value and not a comparison bound are spelled `(- -2147483647 1)` (core.vs 4, wasm_numtype.vs 1,
  wasm_builder.vs 2, jit_wasm.vs 4, backend.vs 1).
- **Defect 2, the core kept the compiler.** Dropping one function from the builder's core, `rt-var-of-fn`, took the
  same core from 40,193,693 B to 8,285,246 B (the core verb, 3 s a run; dropping `rt-var-of`, the `vs--closure/1..5`
  arity rows, the closure makers or the fn-value makers moved nothing). The builder holds 2,604 call sites of it, each
  in an init form, against landing 21's 0; they are the statement `(prog-h-def-meta! (var f) {…})` of exactly the
  corpus's forward-declared functions (2,603 names appear in a `declare` and a later `defn`: core.vs 1,429, analyzer.vs
  499, jit_wasm.vs 417, backend.vs 63, …). THE LAZY DEF ROOT excluded a name with an earlier `declare`, so each kept
  its statement; `(var f)` mints f's fn value by name at start-up; an init form is a root of the core; so the core
  kept every one of those functions and what they reach. Before unit N a language namespace's `declare` made no var
  and its defs took no statement, which is why landing 21 shows none. FIX: `analyzer.vs` THE DECLARED DEF — a def
  whose only earlier def is a `declare` is a lazy root too, unless the unit took `(var name)` between the two (a watch
  can only have reached the var through it); `core.vs` `prog-h-var-meta` lets the def's metadata leaf answer over the
  declare's `{:declared true}`. The limit, stated in the code: a watch put on a declared var found by `resolve` /
  `ns-resolve` / `intern` before its def, with no `(var name)` in the unit, does not see the def.
- **What the two fixes cost.** Both are rules of the compiler, so the corpus is right only when minted by a compiler
  that has them: the next landing's pair (this source, minted by the first generation) carries the rules and is still
  as large as this one; its re-stamp mints the lean records; the landing after it links them.

### Landing 31: the second generation with its two fixes, installed; the build tool's whole-file reads, 2026-12-19 (5:05 – 7:22 AM ET)

`bin/vs build --jobs 4 --land` over `2e2395b5a3f`, by the first generation `a110cc08e1293196`. Three runs; the first
two died in the build tool, not in the compiler, for one reason.

- **The pair.** Stale set 16 records in 7 files; the harvest's three rounds ended with 0 E rows and no dropped form
  (`HARVEST: … · minter a110cc08e1293196 · stale 0`, 6:24 AM ET); linked `dde1b3739bf83862` at 6:37 AM ET, 47,710,504 B.
  Its core: 40,543,339 B, 21,093 functions. As large as the pair it replaces, as said above: its records are the first
  generation's.
- **The speed gate, 7:12 AM ET.** `new dde1b3739bf83862 31.54 s · previous a110cc08e1293196 33.73 s · ratio 0.94
  (tolerance 1.036) -> PASS`. The new pair compiled the probe (39,039,518 B), which the refused pair
  `ccbf9e7cf22da3de` could not: the reader's fix holds for the gate's program.
- **Installed 7:12 AM ET** (`INSTALLED builder dde1b3739bf83862 core 6232cef9fc86cfa9`), callees `sites=2066 names=42
  allowed=2066 stale=0 -> CLEAN`, the landing's 7,171 record paths committed by the build (`0408bda68f6`).
- **Run 1 died in the harvest tool (5:29 AM ET).** Round 1's session ended clean (0 E rows, `harvest.rows` written)
  and `session-start` died `out of memory: no memory left in the slab, building a runtime block` at the minter's read
  of the builder. That run had made the builder's first precompiled image (231,526,048 B) and, in one process, read
  the 49.9 MB builder four times and the image twice. Run 2 found the image and passed the harvest.
- **Run 2 died in the land step (6:53 AM ET)**, after both probes compiled, at the previous builder's digest.
- **The cost, measured** on programs of the first generation (the region counter `kr.region_ctr`; a loop of reads):
  a write of a 49.9 MB string takes 150 one-megabyte regions and one of 46.7 MB takes 141, three times its bytes, and
  a second write of the same string takes none; a whole-file read is its bytes once more (38 reads of 49.9 MB fit, the
  39th died with the same message). None is given back. The land step copied the builder twice and the core once by
  read-and-write and read them seven more times for digests.
- **Fixed in `toolchain/vs-build.vs` `byform-land!`:** a digest is `sha256sum`'s and a copy is `cp`'s, each a child, as
  the gate's input check already was. Run 3 is the land step alone over run 2's link (`vs build --land-step`):
  12 minutes to BYFORM-LAND DONE.
- **Not fixed here:** `session-start`'s first-image path (run 1's death). The pairs it would meet next are the lean
  ones; the fix (one digest of a file per process, the image's digest handed from its make to its check) is written
  and not yet run.

### The second generation's re-stamp, 2026-12-19 (7:22 – 10:23 AM ET)

- **Its macro image:** the first link stopped at the step's price (1,048 s), most of it compiling the build's tools
  with the new pair; the second, with the tools cached, ended rc 0 at 8:02 AM ET (`byform VALID: 48463530 B sha
  7322d2d9c7daa368`, ARM-CHECK CLEAN).
- **Universe, by `dde1b3739bf83862`:** 18 files, 9,143 units, every record changed, 0 diverged; check `stale 0 ·
  doubled 0`; wall 1,168.8 s; ended 8:39 AM ET.
- **The coordinator's error:** the universe records were committed before eve's mint. The macro image is looked up by
  `<pair>-<HEAD:records>`, the commit moved the second half, and the mint exited at once (rc 2, 8:48 AM ET: `no macro
  image at …dde1b3739bf83862-75230e6341b337c1`). The rerun named the landing's own image through
  `VS_CLI_SESSION_IMAGE` (`src/vs/kernel/wasm/valuescript-dev.wasm`, key `dde1b3739bf83862-b8c240aa7728095f`). No
  records are committed between a pair's macro image and its eve mint.
- **Eve, on that image:** 149 sources, 4,409 requests; session rc 0, 5,126 s, V 7,609, E 0; `RECORDS-WRITE: units
  10997 · records changed 10997 · diverged 0`; `RECORDS-CHECK: definitions 23985 · stale 0 · doubled 0 · … minter
  dde1b3739bf83862 20046`; ended 10:23 AM ET.
- **Measured on this pair, not fixed here:** `test/vs/pkt_declared_def_test.vs` fails one assertion of thirteen.
  `(declare x) (def x 7)`, a def with no metadata of its own that takes the statement, keeps `:declared true` on its
  var: the statement is `prog-h-def-var!`, which leaves the declare's map alone. A def with a docstring and a defn
  clear it (their statements store their own map). The declared defn's assertions and the watch count pass.
- **Next:** landing 32, link only over these records. The pair is an intermediate: its twelve files are not committed
  here (`r8-artifacts/ts-gen2-dde1b373`).

### L2 read from the code at `97c8a4f76d7`, 2026-12-18 (through 11:20 AM ET): N.6's seven items, the carriers, the byte cuts other units' merges brought in

Read and written in a worktree of `97c8a4f76d7` (sparse, no `records/`), with no compiler run: nothing below was
built, nothing was tested, nothing is committed. The coordinator's commit after this base, which puts the marker back
on the ns forms of the 70 marked files of `toolchain/eve-closure.txt` so the installed compiler can mint them for this
one landing, is not in this tree and is not counted here; no ns form was edited.

**N.6, item by item (file and definition).**

1. *The corpus rewritten, the marker dropped.* The thirteen ns forms carry no marker: in tree. The rewrite was not
   complete for code that other units' branches, written against a marked corpus, merged after L2's last reading
   (units 1, 3 and 5 in `src/vs/analyzer.vs`): eight forms cut or counted a string by chars at an index that counts
   bytes. Written 2026-12-18, NOT BUILT, NOT TESTED, each by §2.6's table (`subs` at a byte index → `vs.core/byte-subs`,
   `count` beside `.charCodeAt` → `vs.core/byte-count`):
   - `eo-split`, `eo-int`, `eo-parse-entry` (the index is `string-length`'s);
   - `pl-edn-str` (the bound is `string-length`'s);
   - `ty-str-lt`, `ty-tok`, `ty-esc`, `ty-pk-lt` (the loop reads `.charCodeAt`).

   Each answers as before for ASCII text and changes only for text holding a character of two or more bytes, where it
   answers again what the marked corpus answered. They are corpus edits: they join the landing's change list (rule 22).
   The other additions to the corpus since `55d39ab06a8` (3,129 added lines, read by grep for `/`, the bit operations,
   `quot`/`rem`/`mod`, the casts, the hints and float literals) need no rewrite by this reading: `eo-lab` and
   `pl-row-within?` work on small non-negative values, the same at 32 and 64 bits. E1's simplifications (the no-64-bit
   rule, `w5-guard-bit`) were not attempted: their bar is byte identity, which no reading shows.
2. *The readers gone.* In tree. `nsc-lang?`, `text-chars-ns?` and `vs-declare-lang` have no definition (comments name
   them at `analyzer_scope.vs` and `kernel/wasm/boot.vs`); `num-ns?` is `(not (cljs-lowering? ns))`; `user-def-meta?`
   answers true for every named namespace; `fn-arities-error` checks every namespace; `gd-site?` is `(java-lowering?
   ns)`; the three-operand `.indexOf` / `.lastIndexOf` arm and `java-served-node`'s string arms keep `java-lowering?`
   alone; `subs-call-name`, `num-literal-node`, `quote-num-kind`, `text-full-name` and `text-core-name` test only
   `cljs-lowering?`. Q2, read by a scan of the thirteen files: every own-namespace name that has no `def` (core 495,
   analyzer 23, jit_wasm 6, analyzer_scope 4, backend 1, runtime_abi 1) is spelled qualified at every use. The shipped
   `.names` / manifest and the front seed still hold the old names until the landing re-makes them. The comment above
   `num-param-conv` still speaks of "a user namespace's alone"; it was left (a comment, in a file other units edit).
3. *The marked-model emitters.* NOT WRITTEN (no deletion). Still in `src/vs/jit_wasm.vs`: `w5-arith-rt`,
   `w5-arith-rt-n`, `w5-fold-safe-int-lit?`, mode 2 of `w5-rung-scan`, `w5-intrinsic-numeric-call?`,
   `w5-body-rung-frame?`; and `src/vs/jit/wasm_numtype.vs`, read from `expr-machine-type` / `w13-expr-mt`. The reason:
   item 3 deletes them "with a census of zero uses", the census is a compile, and by reading they have uses — a CLJS
   dialect namespace keeps the intrinsic `+` (`num-ns?` is false there), and the qualified spellings `vs.core/=` and
   `vs.core/+` in test/vs (attestation, merkle_eq, merkle_sorted) reach the intrinsic path. The corpus stays thirteen
   files; `docs/build.md`, `scripts/check-artifact-freshness` and `toolchain/core-set.tsv` are unchanged.
4. *The generators.* In tree, each a removal: `src/vs/main/compose.vs` has no `lang-ns-src?` (it has
   `qualify-siblings`, `multi-arity-carry`, `top-level-defs`, `carried-data`); `scripts/vs-wasm-leg` `carried_data`,
   `toolchain/chain` `ns_form`, `scripts/check-member-arity`, `scripts/check-compiler-lints` and
   `src/repl/gen-vocab.py` name no marker. No bash or Python was added.
5. *The docs.* In tree: `docs/semantics.md` is headed by the one model; `docs/abi.md`, `docs/maintenance.md` and
   `docs/binary-native.md` do not spell the marker.
6. *The three `ns_marker_*` tests.* In tree: none of the three is in the worktree or the index.
7. *The un tests move to `test/vs/`.* NOT WRITTEN: a parked test stays parked until it has answered on a landed pair,
   and no pair of L2 exists.

**The carriers** (`grep -rIl` of the key over the worktree). Outside `docs/type-system` and `docs/receipts`: the seven
declared exemptions of `un_no_marker_test.vs` (five venue-w3 evidence files, two linktools fixtures), the binary
`src/vs/main/front.wasm` [packs], and two files unit 6's branch brought in after L2's last grep:
- `src/vs/vsm/check.vs` — two docstrings (`def-row`, `unit-n?`) spelled the marker. Reworded 2026-12-18, NOT BUILT, NOT
  TESTED; no code changed.
- `toolchain/vs-prove.vs` — `marked-source?` held the text as its needle, and two docstrings spelled it. The needle is
  built at run time now (`(str ":vs" "/lang true")`, §4's own way) and the docstrings are reworded. Written
  2026-12-18, NOT BUILT, NOT TESTED. The reader itself was kept: while the 70 files are marked again for this landing
  it still has rows to class; it goes with them.

**N.4 / N.5, the byte contract in files that had already left the marker.** A scan of 874 non-kernel `.vs` files for a
top-level form that pairs a byte index (`.indexOf` / `.lastIndexOf` in a `vs.`-named namespace, `.charCodeAt`,
`string-length`) with a char `subs` / `count`. Written 2026-12-18, NOT BUILT, NOT TESTED, all `subs` → `vs.core/byte-subs`
unless said, all in `vs.`-named namespaces, none a `front.sources` row, none in `toolchain/eve-closure.txt`:
- `src/vs/toolchain/manifest.vs`: `source-digests`, `pair-digest`, `named-functions`, `drop-list`;
- `src/vs/toolchain/mintplan.vs`: `blanked-file`, `base-of`;
- `src/vs/toolchain/invs_engine.vs`: `str-bytes` (`count` → `vs.core/byte-count`);
- `toolchain/cohost-boot.vs`: `bench-emit!` (and `(count prog-mark)` → `vs.core/byte-count`: the mark holds four
  three-byte characters, so its `count` is 8 short of its bytes whatever the input);
- `toolchain/core-modules.vs`: `module-of`, `compiler-member?`;
- `toolchain/mint.vs`: `ns-of`, `names-array`, `mint-pair`;
- `toolchain/symtab.vs`: `basename`;
- `toolchain/unresolved.vs`: `arms-main`;
- `toolchain/vs-build.vs`: `byform-land!` (three cuts);
- `toolchain/vs1-freeze.vs`: `tail-of`, `ns-of`, `freeze`.

Left as they are, by reading: `bigdec-parts` (`base/atom.vs`), `py-repr` / `py-round` (`mintplan.vs`), `-method-name`
(`s3_sign.vs`), `text-before?` / `canon-word` (`meter/schedule.vs`) — their text is ASCII by construction;
`src/inspect/check.vs`, `src/inspect/launch.vs`, `src/term/demo/repl.vs`, `toolchain/test/file_test.vs` and
`src/vs/main/java.vs` `cljs-libs` never carried the marker (`git log -S`: none), so their answers did not move with N.
What the scan does not find: an index computed in one function and cut in another, and anything in the kernel ports.
The ToInt32 census (§2.6's `(bit-or x 0)`): 73 text hits, 44 of them in `src/vs/kernel_collections.vs` (read as text
by `node_shapes.vs`, never compiled), the rest comments and tests but one corpus site, `wasm-buffer-rewind`
(`wasm_builder.vs`), whose operand is a long; left.

**The parked tests** (16 files: 15 test files and `mode_keys.vs`, 92 deftests), each read against the tree. By reading,
the tree is meant to satisfy every one once L2's pair exists, with these conditions:
- `un_no_marker_test.vs`: `no-source-file-carries-the-marker` cannot hold while the 70 ns forms are marked again, and
  held two more carriers before today's rewording; `the-front-seed-does-not-carry-it` needs the re-made front seed
  [packs]; `the-index-is-readable` reads `.git/index`, so it runs in a full checkout (in a linked worktree `.git` is a
  file) with an index of version 2.
- `un_alloc_test.vs` `a-typed-call-and-return-allocate-nothing` is unit 2's typed entries.
- `un_mode_test.vs`, `un_rows_test.vs`, `un_lazy_cost_test.vs` `the-rule-says-why`, `un_one_path_test.vs`,
  `un_cut_names_test.vs` `the-sources-hold-no-bare-constant`: every source text they look for was looked for here and
  is present (the launch word in `boot.vs`, the keys in `build.vs` / `run.vs` / `session.vs`, the 17 rows of
  `num_rows.clj`, rule A's fifth condition at `vs-def-core`).
- The others (`lb_nested_carry`, `un_carry_qualify`, `un_cljs_numbers`, `un_doors`, `un_front_bytes`, `un_java_arms`,
  `un_semantics`, `un_table_mode`, `mode_keys.vs`) pin answers of running code; every function they call has a
  definition in the tree. Nothing more can be said without a pair.

**This document, corrected.**
- The entry "L2 merged with #21's base `93048a17f3d`" says every other `subs` pairs with a `count` of the same string
  or cuts an ASCII prefix. It does not hold for the eight forms of item 1.
- §4 lists eight test files and gives `un_no_marker_test.vs` five deftests; the folder holds fifteen test files and it
  has six (`every-exemption-is-current`).
- N.4's byte contract was not met at the toolchain forms listed above.
- N.6 item 3's condition (a census of zero) cannot be met while the CLJS dialect keeps the intrinsic path; the item
  needs restating as "what the CLJS dialect still needs stays".

**N.7.** Nothing written; it needs L2's pair. Its commands are the `command` column of §5's table, and before them
the pair's first check and "What the pair must show" (the 677704c96 list, items 1–6, as the entry "L2's change list,
frozen again on main `7a1a33a5e97`" restates them; it says "all fourteen" un test files, and the folder holds fifteen).
