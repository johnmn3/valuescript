# Raw nil / boolean values boxed as integers — census (lane p667)

Measured 2026-10-04, 06:10–06:42 PM ET (clock reads: the corpus emit 06:22:16–06:22:48, its read-back done 06:32:43,
the toolchain emit 06:36:33–06:37:07, its read-back done 06:42:25), on the committed builder `valuescript.wasm`
`34c7769c…` (the Phases 1–4 landing; it does not carry lane p665's emitter change), corpus at `b9401435`. Method and
tooling follow p665's census (`numeric-test-census.md`).

## The defect

`(println (not 0) (not 1) (not nil) (not false) (not :a))` → `1 0 true true false`; `(let [z 0] (println (not z)))` →
`1`; `(when true (not 0))` → `1`; in an 8-parameter defn `(println nil true false)` → `0 1 0`, `(let [x 1] nil)` → `0`;
`(pr-str "a" "b" "c" "d" "e" "f" "g" "h")` → `a b c d e f g h` (no quotes: it printed instead of pr'ing). All verified
here. A nil or a boolean the emitter carries as a **raw i32** — `not` over a raw operand, an inline compare, and
outside the UNI frame a nil/true/false literal — reaches a slab offset through `box_i32`, so it reads back as the INT
0 or 1; the INT 0 is truthy, so a `false` flag passed that way reads true (the 8-argument `pr-str`'s `false`
"readably" flag reached `prog-h-pr-join` as the INT 0).

The crossings (jit_wasm.vs): `w6-emit-host-operand` — every call argument, UNI vector/set/map element, spread element,
interop operand — boxes any raw i32 with `box_i32`; `w5-emit-as` (a defn's return, a def's init, an if-join branch, a
let-bound value…) boxes canonically (`r.bn` / `r.bb`) only a bare `w5-nilbool-node?` or a bool-marked let local, so a
nil/bool in the tail of a let / do (every `when`) / if goes through `box_i32`; `w5-emit-coll-item` (wxc vector/map
items) boxes with `box_i32` too. And the wxc frame (runtime_abi.vs `wxc-module-for`) imports no bool box at all: its
`(not <host value>)` arm calls the fixed funcidx 24 (`wext-fi-box-bool`), which in wxc is `k.vj` — an invalid module
(wasmtime: `type mismatch in call`).

## Question

Does the compiler's own code — the ten corpus files it compiles itself from — reach those crossings with a raw nil or
boolean? A fix that boxes such a value canonically changes exactly those sites' lowering (and their behaviour: an INT
0 becomes `false` / nil, which the truthiness decode reads falsy).

## Method

1. **Emit.** One `compile pair <file>` process per corpus file on the committed builder — the chain's posture, the
   argv `scripts/corpus-emit` runs — keeping every `m<k>.wasm`; `W <form> <module> <bytes>` rows map modules to
   forms. All ten `rc 0`, 0 gaps:

   | file                       |     forms |   modules |
   | -------------------------- | --------: | --------: |
   | reader.vs                  |        79 |        80 |
   | ir.vs                      |       113 |       121 |
   | analyzer_scope.vs          |       111 |       111 |
   | macros.vs                  |       285 |       288 |
   | analyzer.vs                |       291 |       325 |
   | core.vs                    |       971 |     1,071 |
   | src/vs/jit/wasm_numtype.vs |        50 |        50 |
   | src/vs/jit/wasm_builder.vs |       135 |       135 |
   | jit_wasm.vs                |       829 |       956 |
   | src/vs/jit/runtime_abi.vs  |       157 |       157 |
   | **total**                  | **3,021** | **3,294** |

2. **Frame.** Each module's frame read from its import section: UNI (`u.tr` imported) 3,257 — 1,702 of them with the
   bool boxes (`r.bn` / `r.bb`, the frame's `nb?`); wext (`h.E`, no collection ABI) 19 — 3 with the boxes; wxc
   (`h.E` + `k.vc`) 8 — none can have them; import-free (the `ns` forms) 10.

3. **Read back.** Every module disassembled (wabt 1.0.39 `wasm2wat`); every `call` to `r.bi` (`box_i32`, by import
   name) found, and the instruction that pushed its argument located by stack-effect accounting (call arity from the
   type section; a block/if `end` stands for its result) and classified: a **compare** (`i32.eq` … `f64.ge`,
   `i32.eqz`), a **raw-0/1 import** (`h.E`, `h.T`, `u.tr`, `r.qe`, `r.sf`, `r.cp`, `r.ci`), an **and/or/xor** (both
   operands classified), an **if-join** (both arms classified), a **local** (every `local.set`/`local.tee` of it
   classified), a **0/1 constant**, another constant, or arithmetic / loads. A raw boolean shows as a compare, a raw-0/1
   import, or an and/or, join or local built only of those.

## Result — the corpus (13,731 `box_i32` calls)

| what pushed the boxed value                                                               | sites |
| ----------------------------------------------------------------------------------------- | ----: |
| **a raw boolean: a compare, a raw-0/1 import, or an and/or / join / local built of them** | **0** |
| a 0/1 constant, or a join / local of 0/1 constants, in a UNI frame                        | 4,512 |
| a 0/1 constant in a wext or wxc frame (read in source below)                              |     9 |
| another constant                                                                          | 4,948 |
| an f64 truncated to i32 (the runtime number box)                                          | 1,453 |
| arithmetic, shifts, masks, loads (numbers)                                                | 1,368 |
| a local with a non-boolean definition                                                     |   993 |
| an if-join with a non-boolean arm                                                         |   448 |

In a UNI frame a nil / true / false literal is never raw at a crossing (`w5-emit-literal` boxes it with `r.bn` /
`r.bb`; a body with such a literal always plans them), so a UNI 0/1 constant there is a number literal — read in source
for every join and local of them: `vs-hash-scalar`'s `(if val 1 0)`, `-sbind-new` … `sc-lookup`'s 0/1 flags,
`nsc-add-js-module!`'s inlined `(if (nil? x) 0 x)` over a literal 0, `w5-emit-literal`'s `i0 (if neg 1 0)`. None is a
nil or a boolean in the IR.

The nine wext / wxc sites, read in source:

| site                                                                                                                                                                                                    | frame        | today                                                               | after the fix                                                                                          |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------ | ------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| analyzer_scope.vs `nsc-add-wit-module!` (line 808): the `nil` it passes to `-nsmod-mid!` (slot 7)                                                                                                       | wext + boxes | `box_i32(0)`                                                        | `r.bn` — nil. **No caller**: nothing in the tree calls it (only its definition and two fixture copies) |
| core.vs `subvec-3` (line 1414): the `0` in `(< s2 0)`                                                                                                                                                   | wext + boxes | `box_i32(0)`                                                        | unchanged (a number)                                                                                   |
| core.vs `prog--pr-str--8` `prog--prn-str--8` `prog--print-str--8` `prog--println-str--8` `prog--pr--8` `prog--prn--8` `prog--print--8` (lines 7637–7688): the `false` / `true` flag to `prog-h-pr-join` | wxc          | `box_i32(0/1)` — an 8-argument `pr-str` prints its strings unquoted | `r.bb` — `false` / `true`, with the wxc frame's boxes                                                  |

**Classification: no box site in the corpus's 3,257 UNI modules boxes a raw nil or boolean**, so the fix changes no UNI
module's bytes; it changes one site in wext (`nsc-add-wit-module!`, which nothing calls) and the seven wxc `pr`/`print`
8-argument arities (their flag, and their import section: `r.bn` / `r.bb` appended, `$entry` 39 → 41). The compiler's
own behaviour is unchanged (none of those eight functions runs in a self-compile: nothing calls the first, and no
corpus form calls `pr-str` / `prn-str` / `print-str` / `println-str` / `pr` / `prn` / `print` with 8 arguments), and the self-compile's fixed point
(gen3 = gen2) is unaffected: both generations carry the same emitter.

The fixed funcidx 23 / 24 (`wext-fi-box-nil` / `wext-fi-box-bool`) the fix makes frame-aware: 14 of its 15 call sites
already pick `boxbool-fi` / `boxnil-fi` under the UNI flag and the fixed index otherwise; the fifteenth, the wext `(not <host>)` arm,
occurs once in the corpus — core m115 (`subvec-3`, wext, where 24 is `r.bb`); its byte signature
(`call 14 · i32.eqz · call 24`) is in no UNI module. `boxbool-fi` / `boxnil-fi` default to 24 / 23 wherever
`mark-boxfi` was not called (verified: a wext defn returning `nil` lowers to `i32.const 0 · call 23`), so the swap is
byte-identical in every UNI and wext module.

## Beyond the corpus: the toolchain and the DSL transpiler

The 42 `.vs` programs the chain and the gates compile (`toolchain`, `src/vs/toolchain`, `src/vs/wasm`,
`wat-port.vs`, `scripts/eval-render.vs`), emitted and read back the same way: all `rc 0`, 0 gaps, 2,777 modules (UNI
2,735, wext 1 without the boxes, import-free 41, no wxc). 13,564 `box_i32` calls: **0 raw booleans**; 4,511 UNI 0/1
constants (numbers, as above); 1 wext 0/1 constant in a frame without the boxes (unchanged: `code.vs` `same-instr?`);
the rest constants, number boxes, arithmetic, locals and joins with non-boolean definitions. No toolchain module's
lowering changes.

## The suite (what else the bake changes)

`vs test` compiles every `.vs` under test with the builder; read back the same way (06:57–07:10 PM ET, committed
builder, `compile pair`, 128 files — this lane's `bool_box_test.vs` included — all `rc 0`, 0 gaps, 5,723 modules; one
invalid: `bool_box_test.vs` `eight-not`, the wxc `(not <host>)` defect itself). 11,124 `box_i32` calls: **20 raw
booleans, all in `bool_box_test.vs`**; the 10 non-UNI 0/1 sites are 8 in `bool_box_test.vs` and the two number literals
of `wxc_core_ops_test.vs` `wxc-get` (unchanged; its `when` has no else node, so its wxc frame plans no box). So no
suite file's lowering moves but the new test's. The eval-parity bank has no `not` / `when` / `if-not` / `when-not`
case and no pin on a boolean printed as an integer.

## Not changed, measured

- `quote-finite?` is not in `w6-bool-op-names`, so a body whose only bool op it is plans no box and its arm's box call
  names the frame's default funcidx 24. Measured: every `js-nan?` / `quote-finite?` box call in the corpus and the
  toolchain (3) targets `r.bb`. Left as it is.
- A raw nil beside a raw false (an if whose arms are a nil and a boolean, outside the UNI frame, or a one-armed `when`
  over a raw boolean there) cannot be boxed right at the crossing: both are the raw 0. Nor can an empty `(do)` in a
  frame that planned no box.
