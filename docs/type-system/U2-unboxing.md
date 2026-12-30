# Unit 2 — unboxing from types (T1, and wave-8 U1–U3)

Skeleton spec, 2026-12-11 (ET), written at valuescript main `73cc31ba0f2` on branch `claude/brave-babbage-fnyrq0`. Every
file:line below was read at that commit. Nothing here was built or run; no number below is new: each is cited. Tests:
`test/xfail/type-system/u2/`.

## 0. The unit

The rung (`src/vs/jit_wasm.vs`'s unboxed long / Double typing, and its DSL twin `src/vs/wasm/backend.vs`) stops deriving
its own two classes and reads unit 1's type table instead. Then, with the table's facts in hand, it closes the boxing
sites that the table makes provable:

- a long or a Double carried by a loop whose feed has an operand of type `any` (T1, generalized: every carry, both
  scalar types, and a Long past i32);
- a long or a Double crossing a call edge to a definition whose summary proves the signature. The edge is a **typed
  entry**: an instance of the callee, compiled in the callee's own record and keyed by that definition's content plus
  the type arguments (PLAN §4, "Specialization, keyed by definition"; CLAUDE.md, "Compiled code is keyed by
  definition, never by expression");
- a protocol call whose receiver's type the table proves to be a type with an inline impl (wave-8 U3,
  `docs/wave8-perf/P4b-call-views.md` §6 (a)).

Every other call takes the generic entry. Every path, typed or generic, answers by PLAN §3a's number semantics (§2.3
below): wasm's instruction where there is one, so `+ - * inc dec` on longs wrap; then Clojure's.

The plan's row, verbatim (`docs/type-system/PLAN.md` §8):

> | 2 | **Unboxing from types** (T1, and wave-8 U1–U3) | the rung reads the table, and no 0xF2 / 0xF3 test remains outside it | vec-nth 720 → 131–158 ns, protocol call 1,345 → 440 (GEOMEAN-LEVERS §0 hand gates); double-add ×14.8, closure-call ×137 (PLAN §0.1) |

## 1. What exists today

### 1.1 The rung's two class codes (re-counted at `73cc31ba0f2`; the plan's count is stale)

PLAN.md §1 says "134 lines there, 59 in `wasm/backend.vs`", copied from P3-immediates.md §5.2, which was measured on an
earlier tree. Re-counted here with `grep -nE '0x[Ff][23]\b'`:

| file | lines | code lines (text before `;;`) | comment-only lines | occurrences | defns that hold one |
| --- | --- | --- | --- | --- | --- |
| `src/vs/jit_wasm.vs` (19,579 lines) | **158** | 147 | 11 | 201 (160 × 0xF2, 41 × 0xF3) | 79 |
| `src/vs/wasm/backend.vs` (4,582 lines) | **71** | 70 | 1 | 87 (71 × 0xF2, 16 × 0xF3) | 35 |

No other `.vs` file under `src/vs` uses them as class codes. `src/vs/toolchain/seal.vs:99` has a byte `0xf2` in a hash
constant, and `src/vs/kernel/wasm/runtime.vs:3378` has one in a comment; neither is a class code.

Where the codes are defined and read:

- `jit_wasm.vs:3414–3432`: THE UNBOXED RUNG's header. "The two codes — 0xF2 long (wasm i64, w6-valtype 0x7e) and 0xF3
  dbl … — live only in a binding's env type and in w5-rung-mt."
- `jit_wasm.vs:3433–3435`: `w6-mt-long`, `w6-mt-dbl`, `w5-rung-type?`.
- `jit_wasm.vs:3717` `w5-rung-mt`: the class of a node. It is the one typing predicate ("ONE predicate for typing and
  emission", 3583), and it answers only inside a rung frame (`w5-rung-frame?`, set where `w5-body-rung-frame?`, 3960,
  holds). Its arms:
  - an IRLocal reads the env type, or a guarded parameter (3722–3727);
  - an IRCall goes to `w5-rung-call-mt` (3645), the op table;
  - an IRIf goes to `w5-rung-if-mt` (3686);
  - a let goes to `w5-rung-let-mt` (3782);
  - a loop goes to `w5-loop-rung-mt` (3755).
- `jit_wasm.vs:3843` `w5-rung-mt-static`: a second, env-free copy of the op table (17 of the file's lines).
- `jit_wasm.vs:3638` `w5-rung-fold-mt`: the class of `+ - *`. `jit_wasm.vs:3206` `w5-loop-mts`: a loop's joined
  binding types. `jit_wasm.vs:3785` `w5-init-mt`: the rung class, else the older lattice `w5-value-mt` (2681).
- `jit_wasm.vs:15694` `w6-valtype`: 0xF2 → `0x7e`, 0xF3 → `0x7c`.
- `wasm/backend.vs` does not type anything itself. It calls `jw/w5-rung-mt` (26 call sites, e.g. 871, 874, 891, 900)
  and only compares the answers. Its class-code lines are emission arms (`d-rung-fold` 7, `d-mmap-store` 4, …) and
  `d-box-local` (794).

A second lattice sits beside the rung: `w6-mt-host` 0xF0 (13060), `w6-mt-host-f64` 0xF1 (13075), and the wasm
valtypes 0x7f / 0x7c. A third is `src/vs/jit/wasm_numtype.vs` (485 lines, `{:int32 :float64 :mixed :unknown}`). Neither
is in this unit's done bar (§7 Q4).

### 1.2 How a long is boxed at a loop carry today, and T1 as built

- **T1 is built and on by default** (`jit_wasm.vs:2185–2190` `w5-f3-read-mask`: `VS_T1` bit 2048, "default on,
  2026-12-03"; `w5-t1?` 2204). GEOMEAN-LEVERS §4.1 ("not yet built") predates it. Its pieces:
  - `w5-t1-plan` (12812) admits a loop when exactly one binding is a slab offset and every other is a rung long or
    Double; the one is the accumulator.
  - The accumulator's only feeds are `(+ acc x)`, `(+ x acc)` or `(- acc x)` (`w5-t1-x-idx` 3622, `w5-t1-feed-ok?`
    12752, `w5-t1-tail-ok?` 12764).
  - `w5-emit-t1-loop` (12887) emits the loop twice: the rung copy, with the accumulator an i64, then the boxed copy as
    THE BAIL ENTRY (`w5-emit-loop-at2`, 12499).
  - `w5-emit-t1-door` (12862) tests x with `w5-emit-guard-test-one` (7164: `$i32p`, a raw scalar below 65,536 or an
    INT32 box). It unboxes with `w5-emit-unbox-q` (7088) and bails on anything else.
  - The door's add is `w5-emit-long-checked` (5419, called at the end of `w5-emit-t1-door`). That function is
    `i64.add` / `sub` / `mul` plus an overflow flag (`w5-emit-ovf-flag`). On overflow it boxes both operands
    (`w5-emit-box-local` with 0xF2, twice) and calls the node's own row by name, which throws. Every checked long op
    in the rung goes through it (11 mentions in `jit_wasm.vs`); its twin is `d-long-checked` (backend.vs 843). Under
    PLAN §3a this overflow path goes (§2.3).
  - The DSL twins are `d-t1-door` (backend.vs 2750) and `d-emit-t1-loop` (2773).
  - The answers are pinned by `test/vs/t1_raw_carry_test.vs`. Its `a-long-overflow-throws` (four rows) pins the
    pre-§3a answer and becomes wrong under §3a (§2.3).
- **What T1 does not cover:**
  - A **Double** carry: the door answers only long (`w5-t1-door?` 3630 compares with 0xF2).
  - A **Long past i32**: the door's test is `$i32p` only, so such a value takes the bail ("correct and slower", the T1
    header, `jit_wasm.vs:12689–12711`, at 12707).
  - **Two or more** boxed carries in one loop: the plan answers `no-acc`.
  - A feed other than `+` / `-`.
  - **Call edges**: B1, B7 and B8 in P3-immediates.md §1.
- **Measured T1 verdict** (`docs/receipts/2026-12-03-levers/VERDICTS.md:57`): with `VS_T1=1` against `VS_T1=0` on the full
  composition pair `08eb915035051988`, the geomean was ×1.00 native and ×1.12 wasmtime. Likely-slower rows:
  map-get-int native ×0.82, vec-nth native ×0.86.
- **How a value is boxed:**
  - A rung value leaving the rung is boxed by `w5-emit-box-local` (4876): `r.bi` when it fits in i32, else
    `vs.core/rt-lng-bits` over two words; a Double goes through `r.bf` and `vs.core/num-double`.
  - A value in a boxed context is emitted by `w5-emit-as-boxed` (4835).
  - The parameter edge (`w5-guard-params` 4213; the long test at 7164) tests a parameter once, at the frame's entry, and
    picks one of two whole bodies (GEOMEAN-LEVERS §4.1, "the existing guarded frame tests ONCE at entry").

### 1.3 Call edges, inlining, redefinition

- **No typed entry exists.** `def-module-for` (`src/vs/jit/runtime_abi.vs:152`) frames a defn as one module with one
  `$entry` (`def-functypes`, 140). A call's arguments and its result are uniform i32 handles. The only crossing without
  a box is THE INLINER, which runs in the kernel pre-pass:
  - `il_root` (`src/vs/kernel/wasm/program_runtime.vs:16500`) stores a template for a fixed-arity defn of at most 8
    params, of at most 256 nodes in a program namespace and 64 in a `vs.` one (16549–16553);
  - never for a `^:dynamic` / `^:redef` def (`defvarp`, 16531, D9-41);
  - never in THE SESSION (16567–16572: "a REPL calls the NEWEST definition");
  - and a template that an earlier unit stored for the same name is dropped (16508–16511).
  - The template edge on the caller's record is `il_note` (15994), which becomes the record's `inline` lines.
- **Redefinition reaches callers through the Var.** THE LINK writes the name-last `u.d0`–`u.d8` members (`boot.vs`
  `lk_dredef`, 12366; `docs/dynamic-link-abi.md` §3). PLAN §9 item 5 says that "the developer image does not keep it
  today for calls of four to eight arguments" (the "D10-19 F2" guard), and calls that fix a prerequisite of this plan.
- **A name defined twice in one unit has no template**, and every call after the second def answers the second
  (`test/vs/jit_redef_reads_test.vs`; `test/xfail/jit-backend/redef_test.vs`, the JVM-measured rows).
- **THE SESSION never recompiles a caller**: "their calls reach the new definition through its Var"
  (`docs/procedure.md` §1 step 3).
- **THE IN-FRAME VIEW** (`dvw_*`, `program_runtime.vs` 18863–19005; `dvw_agg` 18961) is U2 of wave 8. It is built, and it
  is out of this unit's scope except as a consumer of the table (§6).

### 1.4 The instruments

- `vs.memstat/lap!` (`src/vs/memstat.vs:126`) answers the blocks allocated and freed per size class since the last lap.
  `lap-bytes` (139) sums them in bytes.
- The difference-of-two-runs method, which cancels fixed costs, is `test/vs/d2_stream_alloc_test.vs`'s `per-line`.
- The rows are `test/perf/scoreboard/prim_rows.clj`, and the table is `bin/vs bench` (`src/vs/main/help.vs:51`).

## 2. Interfaces

### 2.1 What this unit consumes from unit 1 (ASSUMED: `docs/type-system/U1-types-as-facts.md` did not exist when this was written)

If unit 1's spec names these differently, unit 1's names win. The reconciling commit edits this section and the
`tt/` names in `u2_table_census_test.vs` (the only u2 test that requires `vs.type-table`), and nothing else.

The table must live in a **corpus file**. `jit_wasm.vs` and `backend.vs` are corpus files (`docs/build.md:171–173`), and
the compiler is compiled from the corpus alone. So a table outside the thirteen corpus files cannot be required by the
rung.

| assumed name | answers | P3 §5.2 field |
| --- | --- | --- |
| `(tt/id :long)` / `(tt/id :double)` / `(tt/id :any)` | the table id. The long and double ids keep 0xF2 and 0xF3 ("so today's rung reads the table unchanged") | `:id` |
| `(tt/long? t)` `(tt/double? t)` `(tt/scalar? t)` | the predicates. `scalar?` is today's `w5-rung-type?` | — |
| `(tt/in-flight t)` | `[0x7e]`, `[0x7c]`, `[0x7f]` (any) | `:in-flight` |
| `(tt/unbox t)` | the unbox recipe from `any`: `:long` is raw / INT32 / LONG, `:double` is the FLOAT64 key | `:unbox` |
| `(tt/join a b)` | the join of P3 §5.2 "Joins" | — |
| `(tt/summary name)` | `{:params [t…] :result t :reason nil-or-string}` for a top-level definition, read from its record's summary line; nil when none | per-definition summary (PLAN §4.1, "Whole-program, at by-form cost") |
| `(tt/slot-type f slot)` | the type unit 1 inferred for a param or a let / loop binding slot of the IRFn `f` being emitted; `(tt/id :any)` when none | per-frame facts |
| `(tt/struct-impl type-id proto method)` | the impl fn's name when the type has an inline impl (not `extend`-ed later), else nil | the table's `struct` row |

### 2.2 What this unit adds

All of it is in the corpus (`jit_wasm.vs`, `backend.vs`, `runtime_abi.vs`), plus one kernel port for THE LINK.

**(a) The rung reads the table** (owner: this unit; `jit_wasm.vs`, and `backend.vs` for the twins):

- `w6-mt-long` / `w6-mt-dbl` (3433–3434) answer `(tt/id :long)` / `(tt/id :double)`. `w5-rung-type?` (3435) becomes
  `(tt/scalar? t)`.
- Every `(= x 0xF2)` becomes `(tt/long? x)`, and every `0xF3` test becomes `tt/double?`. Every literal used as a value
  becomes `(w6-mt-long)` / `(w6-mt-dbl)`. That is 147 + 70 code lines.
- Docstrings that spell a code (e.g. `d-box-local`, backend.vs 795) are reworded to name the type.
- `w6-valtype` (15694) reads `(first (tt/in-flight b))` for a scalar id.
- `w5-rung-mt`'s IRLocal arm (3722–3727) reads `(tt/slot-type f slot)` before the env and the guard. A slot that unit 1
  types long or double is a rung local, whether or not the body-scan heuristic `w5-body-rung-frame?` (3960) fires.
- `w5-rung-call-mt` (3645) gains one arm, THE TYPED CALL: a direct call of a defn whose `(tt/summary name)` result is
  scalar, from a site where `w5-typed-sig` (below) proves every argument, answers the summary's result id.
- `w5-rung-mt-static` (3843) is retired. Its callers read `w5-rung-mt` under an empty rung env (one op table, not two).
- As written (2026-12-18, NOT BUILT, NOT TESTED; change-list item 2, §3.1's 2026-12-18 status), with the names unit 1
  landed (`vs.analyzer`, U1 §6) and two differences from the bullets above:
  - `w6-mt-long` / `w6-mt-dbl` answer `(vs.analyzer/ty-id-t ":long")` / `(… ":double")`, the table's id of the term.
    That is what `(ty-id ":long")` answers, without `ty-read` parsing the text at every read (the ids are read at every
    typing step). `w5-rung-type?` is `vs.analyzer/ty-scalar?`. Every `(= x 0xF2)` / `(= x 0xF3)` is
    `(vs.analyzer/ty-long? x)` / `(vs.analyzer/ty-double? x)`, and every other spelling of a code is `(w6-mt-long)` /
    `(w6-mt-dbl)` (`(jw/w6-mt-long)` / `(jw/w6-mt-dbl)` in `backend.vs`).
  - `w6-valtype` asks `ty-long?` / `ty-double?` and keeps the bytes 0x7e / 0x7c in its two arms. `ty-in-flight` takes a
    type's text and `ty-in-flight-t` its term, neither an id, and each answers a fresh vector a read; the two arms are
    the table's in-flight valtypes of `:long` and `:double`, pinned by `u2_table_census_test.vs`'s last three rows.
  - The IRLocal arm's slot read and THE TYPED CALL's rung class are not in this bullet's edit: §3.1's 2026-12-18 status,
    items 3 and 6.
  - Second wave (written 2026-12-18, NOT BUILT, NOT TESTED): `w6-mt-long` / `w6-mt-dbl` now answer
    `(vs.analyzer/ty-long-id)` / `(vs.analyzer/ty-double-id)`, two readers of the table's ids that compare no string
    (`analyzer.vs`, beside `ty-long-slot-mask`). `ty-id-t` compared the term to `":long"` on every read, once for a
    Long and twice for a Double, and the ids are read at every typing step. `u2_table_census_test.vs`
    `the-constant-readers-answer-the-tables-ids` holds the readers equal to `(ty-id ":long")` / `(ty-id ":double")`.
  - Second wave (written 2026-12-18, NOT BUILT, NOT TESTED): the IRLocal arm reads one more fact, for a parameter only.
    A parameter the frame tested at entry as a Double (THE DOUBLE PARAMETER, §3.1's status item 3) answers the double
    id under the rung body's env, as a guarded long parameter answers the long id.

**(b) THE GUARDED CARRY** (T1 generalized; `jit_wasm.vs`, twins in `backend.vs`):

- `w5-t1-plan` (12812) admits any number of carries, each of whose init is a scalar id. Each feed is
  `(op c x₁ … xₖ)` where `op` is a rung op of the table (`w5-rung-call-mt`'s ops, not only `+` / `-`), every operand is
  scalar or `any`, and no operand reads another carry's slot. The carry's id is the init's.
- `w5-t1-door?` (3630) answers the carry's id, long or double.
- `w5-emit-t1-door` (12862) unboxes each `any` operand by `(tt/unbox id)`:
  - long: the `$i32p` test (7164) and then the LONG block's key, so a Long past i32 stays raw;
  - double: the FLOAT64 key. A long operand of a double carry is converted (`f64.convert_i64_s`, the rung's category
    rule).
- Anything else takes the existing bail entry (`w5-emit-loop-at2`, 12499). It is unchanged, and so is its answer.
- New env key: none. The carries' slots are listed under the existing `-7049` key as a vector, so `w5-t1-slot` (3615)
  becomes `w5-t1-slots`.
- THE MULTIPLY FEED (written 2026-12-18, NOT BUILT, NOT TESTED; `jit_wasm.vs` `w5-t1-x-idx`, `w5-emit-t1-door-l`;
  `backend.vs` `d-t1-door-l`): `(* acc x)` / `(* x acc)` is a door's shape, as `(+ acc x)` / `(+ x acc)` is. The door's
  parts were already the op's own: the bail's row is the node's callee leaf, the Double op is `w5-emit-dbl-op`'s
  `f64.mul`, the checked long op is `w5-emit-long-checked`'s multiply; only the bare long op's byte was `add` / `sub`.
  On a bail x's place still holds 0 / 0.0, so the carry's local takes 0, which nothing reads (the landing takes a bailed
  carry from its bail local).
- THE OUTER OP (second wave, written 2026-12-18, NOT BUILT, NOT TESTED; `jit_wasm.vs` `w5-t1-over-k?`, `w5-t1-over-d`,
  `w5-t1-over-j`, `w5-emit-t1-over`, `w5-emit-t1-door-lo`, `w5-emit-rung-divmod-tail`; `backend.vs` `d-t1-over`,
  `d-t1-door-lo`, `d-rung-divmod-ab`): a feed that is a division op over the door, `(rem D k)` / `(quot D k)` /
  `(mod D k)`, D the door's shape over a long carry (`(+ acc x)`, `(- acc x)`, `(* acc x)`, x on either side where the
  door takes it) and k an i32 literal or a local other than the accumulator. The shape of `u2_loop_carry_test.vs`'s
  `mulmod-any`.
  - Typing needed no edit: under the T1 env D is a long (the door) and the division of two longs is a long
    (`w5-rung-long-n`). Only `w5-t1-feed-ok?` refused the feed, and it now admits it when both rows' name leaves are
    present.
  - The fast path is D's own long arm, then k, then the division's own instructions (`w5-emit-rung-divmod`, cut in two
    so the door's answer can be its first operand; no byte of it moves for any other division).
  - The bail: the door's slow arm computes the feed's WHOLE boxed value, the outer row over the inner row's answer and
    k boxed (k is read once on either path), and holds that one value where the door held its own answer before. The
    inner row's answer is a call temporary of the scope and is not held. So the bail local takes the accumulator's
    next value and the replaced-hold question of the first wave's note does not arise: nothing is replaced.
  - The slow arm then leaves a `block (result i64)` opened around the whole feed, with 0. Neither the inner long op nor
    the division runs over the placeholder (a `(rem 0 0)` would throw where Clojure does not).
  - A zero divisor on the fast path is the division's own throw; on the bail it is the outer row's.
  - Long carries only. A Double carry's feed of this shape is not a rung value (the division is two longs or nothing),
    so the plan refuses it as before (`w5-t1-plan-env`: the feed's class must be the carry's).

**(c) THE TYPED ENTRY** (owner: this unit; `runtime_abi.vs` `def-module-for`, `jit_wasm.vs` framing, `boot.vs` THE
LINK):

- **Which definitions get one.** A defn gets typed entries only when all of these hold:
  - it is top-level, of fixed arity, with at most 8 params, and not variadic;
  - it is not `defvarp` (not `^:dynamic` / `^:redef`);
  - it is defined once in its unit;
  - it is not compiled in THE SESSION: the session under `exec`, the compile where boot.vs `ses_open` sets the `01 "ils"`
    Var (boot.vs 16814–16820), read as `(not (vs.wasm.backend/__vs-session-exec?))` (program_runtime.vs `ses_execq`,
    29142–29156), the condition THE INLINER refuses on (program_runtime.vs 16567–16572); not the minting session, not
    `ses_flavor` (C, out/u2.md, 2026-12-12 1:57 AM ET);
  - its summary has a scalar result, or a param whose type is scalar or a `Num` class variable.
- **The instances.** `def-module-for` emits, beside `$entry`, one wasm function per signature in
  `(w5-typed-sigs summary)`:
  - the summary's concrete scalar params, as they are;
  - every `Num`-variable param instantiated to long in one instance and to double in another;
  - so at most two instances per definition (§7 Q1).
  - Each instance takes its params at their in-flight valtypes.
  - As written (step 4 piece 2, `runtime_abi.vs` THE INSTANCES): every frame that can take a def with signatures
    writes them through one set of writers, after its own functions — wext, wxc, the uni frame's bytes and its DSL
    route (`backend.vs` `uni-module` carries them as a trailing `(wasm/typed sigs)` part; `encode.vs`
    `write-uni-module!` writes it with the same writers). Each is exported `fn$t<k>`. wretclo imports no boxer, so a
    def with signatures is not admitted there and takes the uni frame. wmulti never has one (`ty-typed-sigs` answers
    none for a multi-arity fn), and a multi-arity def with signatures traps, named. A module with no signature is the
    bytes it was.
  - Which def a frame frames (`jit_wasm.vs` `w5-typed-def-set!`): `def-module-for` names every def it frames, and the
    uni frame names the def from its 'WBUF' slot 49 (`wuni-module-for`). The second is needed because under `link`,
    `session` and `pair` a fn def's first frame is boot.vs's arm (1b), the uni frame over the def's fn, which does not
    go through `def-module-for` (read 2026-12-12, boot.vs 676-698; `def-module-for` is arm (3), reached when (1b)
    gaps). Both arms stamp slot 49 with the def's nameId.
  - The same naming serves step 2's slot facts and step 6's `^:unboxed` claim: one call, `jit_wasm.vs`
    `w5-frame-def-set!`, names the def for all three, from `def-module-for` and from the uni frame (written 2026-12-12,
    about 6:40 AM ET). Before it, only `def-module-for` named the def for steps 2 and 6, which had two effects. An arm
    (1b) frame read no slot facts and no claim. And the claim was never cleared between defs: after an `^:unboxed` def
    that `def-module-for` framed, every later arm (1b) frame would refuse its box sites under that def's name. Arm (1)'s
    record over a root holds slot 49 at 0 (program-runtime `$wbnew` writes all 54 slots), so that frame clears all
    three.
  - Only a def whose init is a `(fn …)` form has signatures (C, `out/u2.md` 2026-12-12 5:35 AM ET). That is the fact
    its frames are chosen by: such an init analyzes to an `'NFN '` node, which `def-module-for` frames with its
    instances and arm (1b) takes (`def_fn_name`). `vs.analyzer` notes it per def (`ty-fn-init-names`, beside
    `ty-def-counts`), and `ty-typed-sigs` answers none for any other init. So a callee's instances and a caller's
    typed-calls come from one fact. A def whose init is not one, yet has signatures, is a defect, thrown by name.
  - The instance's body is, for now, the BOXING ADAPTER (`jit_wasm.vs` `w5-emit-typed-instance`): each param boxed at
    its valtype, `call $entry`, the handle answered as tag 1. It gives `$entry`'s answers in every frame, so every
    signature a summary names has its instance and a typed call never meets a refusal for a frame's reason. The adapter
    is not under the `^:unboxed` claim's refusal: it is the entry's, not the body's (`w5-emit-box-local-raw`).
  - THE RAW INSTANCE (written 2026-12-12, committed 6:29 AM ET; `backend.vs` `d-typed-raw`, `encode.vs` `typed-bodies!`,
    `jit_wasm.vs` `w5-typed-raw-slots` and the watch above `windex`). It is in the uni frame, not wext: wext is no rung
    frame (§2.2 (d)), so the earlier plan's "wext first" had a wrong premise.
    - What it does: an instance of a guarded uni frame enters `$entry`'s rung body at once. It keeps `$entry`'s locals
      (the same param count, its long params at i64), and a prologue sets each guarded parameter's i64 alias from its
      param, with no test and no unbox.
    - Its answer: tag 0 and the raw long when the signature's result is long and the body walks as a rung long (walked
      again at 0xF2). Otherwise tag 1 and the rung body's host offset, made the payload as the adapter makes it.
    - It stays the adapter:
      - when the signature does not qualify: its long params must be exactly the frame's guarded longs, with no string
        or array edge and no double param (the parameter edge has no double door);
      - when the rung body reads a guarded long as its boxed argument, which an instance does not have. Every such
        read goes through `windex` / `local-windex` (a rung read of a guarded parameter is its alias), and while the
        backend walks the rung body those reads of the watched slots are noted. The walk's output is unchanged.
    - The bytes route's twin (written 2026-12-12, 6:40-6:50 AM ET; `jit_wasm.vs` `w5-emit-raw-instance` and
      `w5-emit-raw-body`, `runtime_abi.vs` `uni-typed-bodies`, `wasm_builder.vs` `wasm-buffer-rewind`). Under
      `VS_UNI_FRAME=bytes`, `wuni-module-for-bytes` makes the same choice per signature:
      - `$entry`'s rung walk is watched (`w5-emit-guarded` answers whether it was noted), and the watched slots are
        `w5-typed-raw-slots-of`, now shared by both routes (the backend's own copy is gone).
      - Each instance's code entry is written after `$entry`'s, with `$entry`'s local bytes. A 0xF2 walk the watch
        notes cannot be dropped as forms are, so its bytes are rewound (the buffer's length set back) and the entry is
        written again at tag 1.
      - The tag 1 body is a fresh rung walk at host, where the backend reuses `$entry`'s rung form.
      - Parity: `toolchain/dsl-backend-parity`'s ENCODE column compares the two routes per root. No def has signatures
        until unit 1's table lands, so no root measures this yet; every root today has no instance, and its bytes
        route is unchanged but for the watch calls, which write nothing.
    - THE INSTANCE'S SELF-CALL (written 2026-12-17 by C, NOT BUILT, NOT TESTED; `jit_wasm.vs` `w5-typed-self`,
      `w5-emit-typed-self-call`, `w5-emit-self-call`; `runtime_abi.vs` `uni-typed-bodies`; `backend.vs`
      `d-emit-typed-self-call`, `d-emit-self-call`, uni-module's raws; `encode.vs` `wasm/typed-self`). While an
      instance's body is walked, the frame knows the instance's signature and its own funcidx (byte route: $entry's + 1
      + k; DSL route: $entry's + 1, or + 5 with invoke-defns' four, + k). A fixed-arity self-call whose every argument
      matches the signature (a long / double param an argument of that rung class, an any param anything) calls the
      instance itself: the arguments raw, `call`, the payload parked, then tag 1 the handle and tag 0 the scalar boxed
      once, as a typed call's boxed context. It reads its arguments through the aliases, so the watch notes no boxed
      read for it, and a body whose only boxed read of a guarded parameter was a self-call's argument now qualifies as
      THE RAW INSTANCE. Any other self-call goes through `$entry`, boxed, as before. Not written on 2026-12-17: tag 0
      continuing raw in a rung context (a self-call is no door's typed site, and `w5-rung-mt` gave it no rung class),
      §2.2 (d)'s; the next entry writes it.
    - THE INSTANCE'S SELF-CALL IN THE RUNG (written 2026-12-18, NOT BUILT, NOT TESTED; `jit_wasm.vs` `w5-self-raw-key`,
      `w5-self-raw-fi-key`, `w5-self-raw-n`, `w5-self-raw-fi`, `w5-self-raw-env`, `w5-self-raw-call?`,
      `w5-self-raw-same-locals?`, `w5-self-raw-env-for`, `w5-emit-self-raw-call` (new), `w5-rung-call-mt`,
      `w5-emit-rung-call`, `w5-emit-raw-body`, `w5-emit-raw-instance` (edited); `backend.vs` `d-self-raw-call` (new),
      `d-rung-call`, `d-typed-raw` (edited); `encode.vs` unchanged: the form is `wasm/typed-self` under `wasm/when`).
      - The defect it answers: THE RAW INSTANCE answers tag 0 only when its body walks as a rung long, and a body that
        ends in a self-call or folds over one (`(if (<= k 0) x (step (+ x 1) (dec k)))`, fib) never did, because the
        self-call had no rung class. Such an instance was written at tag 1, and every call of it boxed its answer.
      - Two env keys, -7060 (the instance's param count) and -7061 (its own funcidx), set only on the env the tag-0
        walk of one instance runs under (`w5-self-raw-env-for`, asked by `w5-emit-raw-instance` and `d-typed-raw`).
        Under them a fixed-arity self-call with the instance's argument count, whose argument at every guarded long
        param is a rung long, is a rung long (`w5-self-raw-call?`, the op-0 arm of `w5-rung-call-mt`).
      - Emission (the op-0 arm of `w5-emit-rung-call` / `d-rung-call`): each argument at its param's valtype, `call` of
        the instance itself, the payload set into the i64 scratch s0, `if (tag) unreachable end`, then s0 read back raw.
        No box, no park, no name leaf, no typed-call row.
      - Why the class is sound: the callee is the instance being written, at tag 0, whose every return is its body's raw
        long. When that walk is given up (the watch notes a boxed read of a guarded parameter), the entry is written
        again at tag 1 without the keys, where no self-call is classed. The tag test traps on a tag 1 instead of
        reading a handle as a long.
      - What keeps the earlier instance (the keys are not set):
        - a signature whose result is not long, or a body that is still no rung long under the keys;
        - a body that binds a self-call's answer to a let or loop local. The instance keeps `$entry`'s local
          declarations, typed without the keys, so the keys are set only when every binding of the body has the same
          type with and without them (`w5-self-raw-same-locals?`, over `w5-collect-pairs`);
        - a multi-arity frame (its self-call redispatches through `$entry`).
      - What keeps the boxed self-call at one site: an argument at an `any` param that THE ARG HOLD could hold
        (`w5-ah-cand-kind?`: a call, an `if`, a `do`, a let, a loop). The rung walk reaches the call outside
        `w5-emit-call-ah`, so it holds no argument.
      - Not covered: a Double result or a Double param (THE PARAMETER EDGE guards longs only, so a signature with a
        double param stays the boxing adapter), and a typed call of ANOTHER definition, which keeps step 5b's rule: its
        tag is decided at run time, so only a door, which has a slow path, takes it raw.
      - The purity walk is unchanged: the call is no op of `w5-sc-numeric-call?`, so `w5-sc-pure?` reads it impure, as
        before.
- **The result** is the table's union with `any`, as `(i32 tag, payload)`. Tag 0 means the payload is the scalar. Tag 1
  means the payload's low word is an `any` handle. This is P3 §5.2's `:tag` for `union`, and it is what lets a Var
  rebound at run time answer a non-scalar without a wrong answer (§7 Q2).
- **The record lines** (the record format of `records/<ns>/<name>/record`; the callee's record, so the instance is keyed
  by the definition's own provenance: span, dependencies, layout family, minter):

  ```
  typed 0 long,long>long fn$t0
  typed 1 double,double>double fn$t1
  ```

  The format is `typed <k> <param-ids,…>'>'<result-id> <export>`, with ids spelled by the table's `:name`.
- **The caller's record** gains, per typed call it makes:

  ```
  typed-call vs.user/step long,long>long
  ```

  It also gets a `built/` stamp over the callee's summary line, the way an `inline` line has one over a template. So
  when the callee's span, and therefore its summary, changes, the records check marks the caller stale, and `vs build`
  recompiles it (`docs/procedure.md` §1 step 5, "every caller built against an edited form recompiles with it").
- **THE LINK** (a kernel port: `boot.vs`, THE TYPED CALLS) ties a typed call to its callee's instance by the callee's
  name and the signature, never by the callee's instance number (C's ruling, ts/mailbox `out/u2.md` 2026-12-12 3:45 AM
  ET). The two k's are different numbers: `typed <i> …` is the callee's own instance index; `u.t<k>` is the link's.
  - The caller's import names the signature: module `u`, field `t:<sig>`, the signature compact — a letter per param
    (`l` long, `d` double, `a` any), `>`, the result's letter: `long,long>long` is `u.t:ll>l`. The compact form keeps
    the leg key within the embedders' 31 bytes (`vs-embed-native.c` `leg_t`), which the long form of four doubles
    passes. The record lines keep the long form; THE LINK converts a `typed` line's signature to compare.
  - `u.t<k>`: k is the signature's index in the link's table — one row per distinct signature that a typed-call import
    of the link names or that an instance's `typed` line names, as `u.d<n>` is one member per arity. A member exists for
    every instance's signature, so a record loaded later (a delta, a session's load) finds its signature's member rather
    than being refused for no reason of its own (C, ts/mailbox `out/u2.md` 2026-12-12 5:14 AM ET). The member takes
    `(a0 … an-1, name)`, name last, and answers `(tag, payload)`.
  - The callee's instance is found by signature: the link stream carries each record's `typed` lines (tag 12, after
    the record's modules: `vs.toolchain.stream`); THE LINK takes the callee's line whose signature equals the call's
    and binds its export `fn$t<i>`.
  - A stream site binds as a `u.d<n>` site does: `call <the instance>` in a `:direct` link; in a `:redef` link, or for
    a `^:dynamic` / `^:redef` callee, an adapter — the Var's value, when it holds a fn, applied over the boxed args
    (`apply-value-n`) and answered `(1, handle)`; otherwise the instance. This is the Var route `lk_dredef` takes for
    `u.d0`–`u.d3`.
  - The member `u.t<k>`, which a loaded record's import binds through the leg row `u.t:<sig>`: the same Var route,
    then one arm per instance of signature k (the callee's name, by `leafeq`), then the image's `u.d<n>` member over
    the boxed args. A redefinition published through the Var reaches every caller.
  - A `typed-call` whose callee is a definition of the link's stream with no `typed` line of that signature is refused,
    exit 84, naming caller, callee and signature: both sides come from one `w5-typed-sigs` over one summary, and the
    stamp over the summary line makes the caller stale when it moves, so a mismatch is a defect, never a fallback.
    THE DELTA refuses every typed site the same way: under `exec`, `ty-typed-sigs` answers none, so a typed site there
    came from outside the session (C, `out/u2.md` 4:52 AM ET). A callee the stream does not define (a definition of the
    template), or one a pair override replaces, takes the image's call of the name, boxed. Exit 86: an import whose
    type is not its signature's, or an instance whose type is not its line's.

**(d) The typed call site** (`jit_wasm.vs`):

- `w5-typed-sig node env` answers the call's signature when every argument's `w5-rung-mt` is a scalar id matching an
  instance, else nil.
- `w5-emit-typed-call` emits the arguments raw and calls `u.t<k>`. Then:
  - in a rung context, tag 0 continues raw. Tag 1 reads the handle as a long when it is one (a raw scalar, an INT32
    box, a LONG box). Otherwise it takes the enclosing loop's bail or, outside a loop, the door's slow path, with the
    handle standing for the call's value. A call is never run twice (C, `out/u2.md` 7:02 AM ET, on `in/u2.md` 6:51 AM
    ET: the node's own row is the consuming op's, never the callee's). As written, the rung context is a door's
    operand (step 5b, below);
  - in a boxed context, the payload is boxed by `w5-emit-box-local`, once.
- Every other call takes `u.d<n>`, exactly as today.
- As written (step 4 1d), the boxed context in the wext fn frame (`runtime_abi.vs` `wext-module-for`, the frame
  `def-module-for` gives a plain fixed-arity fn):
  - Before the body is walked, a pre-scan (`w5-typed-call-sigs`) collects, without duplicates, every signature of
    every named callee's instances. It runs only for the def's own fn.
  - The frame imports `u.t:<sig>` for each signature after its hold legs, its functype after the instances'
    (`typed-call-functypes`: the params, the name leaf last, → `(i32, payload)`). `$entry` moves by their count.
  - Only the signatures whose functypes fit the frame's one-byte type section are imported (`typed-call-fit`; the
    table is 91 B, each signature adds n + 6). A call of a signature that does not fit takes `u.d<n>`.
  - The named-call arm asks `w5-typed-site`: the frame's table (`w5-typed-calls`, keyed by the frame, cleared after
    the body), then `w5-typed-sig`, then the park of the result's valtype.
  - `w5-emit-typed-call` emits each argument raw at its param's valtype (an `any` param's as its slab offset), then
    the name leaf, then `call`. The payload waits in the frame's raw park. Tag 1: its low word is the handle. Tag 0:
    `w5-emit-box-local`. An `any` result is the handle either way. The site is noted as a `typed-call` row.
  - The wext frame is not a rung frame (`w5-rung-mt` answers -1 there), so a long or double param matches no
    argument. In that frame today only a signature whose params are all `any` can match. The rung context (tag 0
    continuing raw) is the uni frame's (below).
- As written (step 5a, 2026-12-12 7:00-7:30 AM ET), the same site in the uni frame, both routes
  (`runtime_abi.vs` `wuni-module-for-bytes`; `vs.wasm.backend` `uni-module`, written by `vs.wasm.encode`
  `write-uni-module!`):
  - The same pre-scan. `uni-typed-calls` keeps the signatures whose functypes (n + 6 bytes each) fit the one-byte type
    section beside the table (66 B, or 91 B wide) and the instances' functypes.
  - One `u.t:<sig>` import each after `r.cy`, at `hfi + 6 + k`; their functypes after the instances'
    (`typed-call-ft!`, the bytes of `typed-call-functypes`, written in place by `wuni-type-section-t`). `$entry`, its
    export and the self-call index move by their count. The hold legs keep their indices.
  - The frame table is set before the body is walked and cleared after the instances, so THE RAW INSTANCE's body
    calls typed as `$entry` does. The backend's table names the backend's own buffer. The encode route carries the
    signatures as the third item of the `(wasm/typed sigs raws calls)` part and each site as
    `(wasm/typed-call park fi sig arg… noff)`; `write-uni-module!` writes the imports after the callee table's, so
    they never count toward its wide test.
  - `w5-emit-uni-call` and `d-emit-uni-call` ask `w5-typed-site` after the str door's raw long, before the argument
    literal. The site answers the handle in every context but a door's operand (step 5b, below): a boxed context takes
    it as is, and any other rung context reads it as it reads any named call's answer.
  - Every frame that names its def clears the table (`w5-frame-def-set!`). A frame that gaps leaves its table naming
    its buffer; the scope unwind frees that buffer, and the next try's fresh one can be minted at the same address.
  - Dormant until unit 1's `ty-env` writer lands (`ty-typed-sigs` answers []): measured by compile checks and pins only.
- As written (step 5b, 2026-12-12 7:15-7:45 AM ET), THE TYPED CALL AT A DOOR, both routes (`jit_wasm.vs`
  `w5-emit-door-x` / `w5-emit-door-x-end`; `vs.wasm.backend` `d-door-x`):
  - A door takes an operand x that the rung does not class, evaluates it boxed into the derived i32 scratch t, and
    tests t. Three doors take a typed operand:
    - T1's long door and T1's double door (`w5-emit-t1-door-l` / `-d`, `d-t1-door-l` / `-d`): in a loop's rung copy,
      the slow path is the row over the boxed carry and t, then the loop's bail (THE BAIL ENTRY);
    - F3f's `(long x)` door (`w5-emit-rung-long-door`, `d-rung-long-door`), in a loop or not: the slow path is the
      `num-long` row over t.
  - The door marks x (`w5-door-begin!`: the frame's `w5-door-typed`, `[x vt tp]`) and evaluates it boxed, as before.
    Only when x itself reaches the typed arm of `w5-emit-uni-call`, after every earlier arm of the call chain
    (self-call, intrinsics, the apply fold), and the door takes the result as it is, is the site in door mode:
    - a long result fits every door; a double result fits only the double door;
    - the arguments raw, `call`, the payload parked; then `if (result vt)` on the tag;
    - tag 1: the handle, which the door sets into t. The door's own test and arms run over it unchanged: T1's long
      test reads a raw scalar, an INT32 box and a LONG box as the long; F3f's `$i32p` reads the first two, and a LONG
      box takes `num-long`, which answers it unchanged; anything else takes the slow path;
    - tag 0 (`w5-emit-door-x-end`): the payload raw, and a long into the double door converted (`f64.convert_i64_s`).
  - The callee runs once: the slow path calls the door's row (`+`, `-`, `num-long`) over t, never x. T1's overflow
    arm (`w5-emit-long-checked`) boxes the values already on the stack.
  - In the DSL route, the site gives the handle as x's form and leaves its `(wasm/typed-call …)` to the door, which
    writes `(wasm/if :- vt <the call> (wasm/do (wasm/set! t <x's form>) <the door>) <tag 0>)`.
  - A door inside x's arguments nests: each door saves the mark it finds and puts it back. Every frame-table set or
    clear (`w5-typed-calls-set!`) clears the mark, so a gapped frame's operand is never read.
  - Every other place a typed call stands keeps step 5a's site. That includes the other doors (THE BIT DOOR, the
    memory arms' address, THE SERVED SHAPE), each correct over the handle, at one box on tag 0. The typed call gets no
    rung class (`w5-rung-mt` answers -1), so no consumer without a slow path takes it raw.
  - Pinned by `u2_typed_door_test.vs` (TS-U2.15): alter-var-root on a plain defn reaches its typed member's Var route,
    which answers tag 1. A ^:redef callee never has an instance (TS-U2.6). The new fn bumps an atom, so the counts show
    one call per evaluation of the call: in a T1 loop, through `(long x)`, for a Double answer and a Long one.
    MEASURED on the shipped pair `95a011ef` (7:27-7:31 AM ET): red, 1 of 8. The generic path links a call of a plain
    defn directly, so alter-var-root reaches neither caller: each row answers the old fn with no bump, e.g. `[1 0]`
    for `[0.5 1]`. Green needs the typed path.
  - That direct link is the defect (C 7:46 AM ET). Clojure's caller sees alter-var-root on a plain defn. The producer
    fix is the alter-var-root arm of THE REDEF SCAN (program_runtime.vs `$dfs_redefs`; docs/semantics.md
    §Redefinition). A name the unit hands to alter-var-root, by `(var f)` or `#'f`, goes through the var as a
    twice-defined name does. It is a kernel port edit and joins the landing after L1.
  - Reasoned from source, not measured: with that arm, this pin's same-unit redefinition sends every `dstep` call
    through the var. `$sv_walk` turns the call into a call on the var's value, so no typed site forms. The rows answer
    Clojure's on the generic path, and the pin no longer reaches tag 1.
  - TAG 1 WITHOUT A REDEFINITION (C 8:07 AM ET). Neither an eval-unit redefinition nor the one pin as it stood: unit 4
    measured at 8:03 AM ET that alter-var-root from eval does not move a var the file defined at all
    (docs/receipts/2026-12-12-eval-alter-var-root), so such a pin would test that separate defect.
    - Instead, the pin's `hstep` takes a long, answers a Long below 5 and a Double from 5 on, and bumps an atom on
      every call. So its body never walks as a rung long, and its instance answers tag 1 with the handle for every
      input (§2.2 (c), THE RAW INSTANCE's answer).
    - Rows (`tag-1-without-a-redefinition-runs-the-callee-once`), Clojure's values and a count of 1 per call:
      - T1's long door: `[10 5]`, a Long, and `[27.5 10]`, a Double;
      - T1's double door: `[27.5 10]`;
      - F3f's `(long x)` door: `[4 1]` and `[5 1]`.
    - The redefinition rows stay as generic-path rows.
- A protocol call `(m t a…)` whose receiver's `(tt/slot-type …)` is a struct with `(tt/struct-impl …)` is emitted as a
  direct call of that impl, through its typed entry or its template (P4b §6 (a), "a protocol method on a type the frame
  proves"). **DROPPED for this unit** (C 2026-12-12 1:20 AM ET; open point 7). Step 5 read it (2026-12-12, about 1:00 AM
  ET): an inline impl is an anonymous `(fn …)` put in the protocol's map and its method table (macros.vs
  `expand-extend-type-leg*`, 2554-2595, which `vs-deftype`'s inline impls reach through `expand-deftype-leg-k*`'s
  `:vs-inline`), not a named defn per method. So there is no impl to call directly or to give a typed entry. A protocol
  call keeps its dispatch. `u2_protocol_call_test.vs` (TS-U2.11) pins the answers a static binding would have to keep.

**(e) The `^:unboxed` claim** (PLAN §6), the emitter's half:

- On a defn whose meta carries `:unboxed`, any box site the emitter writes in its frames is a compile error naming the
  definition and the node: `^:unboxed vs.user/f: a long is boxed at <what>`. The box sites are `w5-emit-box-local`,
  `w5-emit-as-boxed` over a scalar id, and the T1 bail entry.
- The claim is the def its frame frames, named by `w5-frame-def-set!` (§2.2 (c), "Which def a frame frames"): by
  `def-module-for` and by the uni frame, which is a fn def's first frame under `link`, `session` and `pair`. A frame
  that names no def clears it.
- The checked certificate is unit 7's.

### 2.3 The number semantics this unit emits (PLAN §3a, John 2026-12-11)

John's ruling, verbatim: "we'll default to wasm number semantics, then clojure number semantics, then cljs semantics".
PLAN §3a (commit `9353b831bf1`) applies it op by op:

- `+ - * inc dec` on longs are the bare `i64.add` / `i64.sub` / `i64.mul`. They wrap, as `unchecked-*` do, and throw
  nothing.
- `quot` / `rem` are `i64.div_s` / `i64.rem_s`. A trap (division by zero) surfaces as Clojure's exception.
- `/` keeps Clojure's Ratio. `=` and `==` are Clojure's.
- Checked arithmetic exists only by name, and `+'` promotes.

Unit N owns the op sequences (`docs/type-system/UN-one-number-system.md` §2.2). This unit calls the one emitter it
leaves, and adds no arithmetic of its own.

**What the guarded carry and the typed entries no longer need:**

- **T1's door loses its overflow path.** `w5-emit-t1-door` ends in `w5-emit-long-checked`, whose overflow arm boxes the
  carry and x and calls the node's row so that the row throws (§1.2). Under §3a that arm is gone: the door's feed is the
  bare instruction. Two `w5-emit-box-local … 0xF2` calls, and their twins in `d-long-checked`, disappear with it, which
  also shrinks step 1's census.
- **What stays:**
  - The **type** guard: `$i32p` / the LONG key / the FLOAT64 key on an `any` operand.
  - The bail entry, for an operand that is not the carry's type (a Double into a long carry, a Ratio, a BigInt, nil).
  - `w5-t1-feed-ok?`'s `(>= (-wcoff f) 0)` test (12752): it is the bail's call of the node's row, not only the
    overflow path's.
  - So the guard is about type only. No carry tests for overflow.
- **Typed entries carry no overflow slow path.** An instance's `+ - *` are bare instructions. Its `(tag, payload)` result
  (§2.2 (c)) exists only for a rebound Var, never for overflow. The `^:unboxed` claim's list of box sites (§2.2 (e))
  loses the checked op's overflow boxes: there are none left to report.
- **The range proof F3r** (`w5-rng-within?`, which today only drops the overflow flag, 5413–5418) has nothing left to
  drop for `+ - *` in a carry or an instance. Unit N decides its retirement; this unit does not depend on it.
- **`quot` / `rem` of `Long/MIN_VALUE` by -1:** `i64.div_s` traps, while JVM Clojure answers `-9223372036854775808` and
  0 (UN §2.1's table, row "at the edge"). §3a names only division by zero as the trap that surfaces. This unit does not
  pin MIN/-1 (§7 Q6).
- **Existing pins that §3a makes wrong** (not this unit's files; listed so the landing names them, per §3a's done bar):
  `test/vs/t1_raw_carry_test.vs` `a-long-overflow-throws` (four rows); UN's own `checked-overflow-throws` and
  `overflow-still-throws-on-the-fast-path` rows, if UN has not yet been revised.

**Flags:** none new. `VS_T1` (bit 2048) keeps its meaning, now over the generalized carry. `VS_RUNG=why` gains
`TYPED-OFF <frame> <callee> <why>` lines beside `T1-OFF` (12807). As written (2026-12-18, NOT BUILT, NOT TESTED;
`jit_wasm.vs` `w5-typed-why`, `w5-typed-callee?` (new), `w5-typed-site` (edited); the DSL route asks the same
`jw/w5-typed-site`): one line per walk of a named call whose callee has instances and whose site is refused, the why
being `no-signature` (no instance's params match the arguments' rung classes), `no-import` (the signature's functype did
not fit the frame's type section) or `no-park` (the frame has no raw park of the result's valtype). A callee with no
instance prints nothing.

## 3. The work, in dependency order

Every step below edits a corpus file or a kernel port, so **none is on the fast loop**. An emitter rule is "anything
other code is compiled _from_" (`docs/procedure.md` §1 step 3), and the analyzer and kernel cannot be reached by THE
SESSION either (`docs/escape-analysis-ARCHAEOLOGY.md` "Notes from building on it"). By rule 22 the whole change list is
frozen first and carried by **one probe pair** (P), then one landing (L). Steps 1–7 are each written and gated on the
fast path that exists for them: a per-file emit of `jit_wasm.vs` / `backend.vs` (`scripts/corpus-emit <file>`,
`docs/build.md:283`) and `scripts/dsl-port-gate` for the kernel port. They are then built together.

0. **Measure first** (rule 18). Read phase 0's receipt (`docs/receipts/2026-12-11-type-system-phase0/`) for the four
   plan rows, and for protocol-bi, record-field, kw-lookup and map-get-int. Then measure the two hand gates of §5 on the
   same pair. Write the expected delta of each row into this file before step 1. A row whose hand gate does not move is
   reported and dropped (PLAN §8 preamble). No test.
1. **The table read, byte-identical** (needs unit 1's table in a corpus file).
   - Apply §2.2 (a)'s mechanical part: the ids, predicates and `w6-valtype` through `tt`, and `w5-rung-mt-static`
     retired.
   - Gate: per-file emit of `jit_wasm.vs` and `backend.vs`, and the corpus emitted by the probe builder
     byte-identical to the shipped pair's in code. Unit 1's own bar is that the facts change no byte.
   - Turns green: `u2_table_census_test.vs`.
2. **Slot facts into `w5-rung-mt`** (the IRLocal arm and `w6-valtype`).
   - A frame unit 1 types gets rung locals with no `num-*` body scan.
   - Turns green: the two-carry and multiply rows of `u2_loop_carry_test.vs`, with step 3.
3. **THE GUARDED CARRY** (§2.2 (b)): the multi-carry plan, the double door, the LONG arm of the long unbox, and the
   twins in `backend.vs`.
   - Turns green: `u2_loop_carry_test.vs` whole.
   - `test/vs/t1_raw_carry_test.vs` must stay green, except `a-long-overflow-throws`, which §3a rewrites to the wrapped
     answers in unit N's landing (§2.3).
   - The door emits the bare op that unit N's emitter gives (§2.3): no overflow arm.
4. **THE TYPED ENTRY** (§2.2 (c)): `w5-typed-sigs`, the instance frames in `def-module-for`, the `typed` /
   `typed-call` record lines and the `built/` stamp.
   - **Kernel port:** THE LINK's `u.t<k>` members in `boot.vs`, gated by `scripts/dsl-port-gate`, re-encoded, and
     KERNEL-ENCODE-PARITY.
   - Prerequisite: PLAN §9 item 5's D10-19 F2 fix (a redefinition reaching 4–8-argument callers), or typed entries
     limited to ≤ 3 params until it lands.
5. **The typed call site and the protocol call** (§2.2 (d)).
   - Turns green: `u2_call_edge_test.vs` and `u2_redef_test.vs`.
6. **`^:unboxed`** (§2.2 (e)).
   - Turns green: the `^:unboxed` positive rows of `u2_loop_carry_test.vs`.
   - The refusal test is §7 Q3.
7. **Answers** across steps 3–5: `u2_answers_test.vs` green, and the whole of `test/vs/` green on the probe pair, with
   the battery's `RESULT:` line read. `long-arithmetic-wraps` needs unit N's §3a ops in the same pair (or an earlier
   landing). Until then it is red by design, and that is the only u2 row unit 2 alone cannot turn green.
8. **(P) the probe pair**, then **(L) the landing**. The four rows are measured on the landed pair (§5). The tests move
   from `test/xfail/type-system/u2/` to `test/vs/` in the commit that turns each green (`test/xfail/type-system/README.md`).
   Unit 8 later retires T1's shape premise (`w5-t1-plan`'s "exactly one slab-offset binding") in its own commit.

### 3.1 Step 1 read against the tree, and the frozen change list (2026-12-11 ET, main `118cc688a50`)

**Unit 1's table is not on main.** `src/vs/analyzer.vs` at `118cc688a50` defines none of `ty-id`, `ty-long?`,
`ty-double?`, `ty-scalar?`, `ty-in-flight`, `ty-entry-get`, `ty-summary`, `ty-slot-types` (U1 §2.2, §6), and no probe
pair of unit 1 is landed. Steps 2 and 4–7 wait for it; nothing of theirs is staged.

**Step 1's retirement of `w5-rung-mt-static` is not a substitution.** §2.2 (a) says its callers read `w5-rung-mt` under
an empty rung env. Read arm for arm (`jit_wasm.vs` 3717 against 3843), the two answer differently on nodes an empty env
does not neutralize:

| node | `w5-rung-mt-static` | `w5-rung-mt`, empty rung env |
| --- | --- | --- |
| a Double literal (`ir-lit-kind` 6) | 0xF3 | -1 (its literal arm answers only `w5-lit-i32?`) |
| `do` (0x4e444f20) | the body's class | -1 (no arm) |
| `if` with one arm unclassed | the other arm's class | -1 unless both arms agree (or THE ARM THAT NEVER RETURNS, F3h's served shape, THE STRING EDGE) |
| `let`, `loop`, interop char code | -1 | `w5-rung-let-mt`, `w5-loop-rung-mt`, 0xF2 for `w5-char-code-at?` |
| op 0 (`aget`), 32 under F3f, 22–29 under THE BIT DOOR, 35–37, 46/47, 62–64, 69 | -1, or all-long only | the array edge, F3f's long, the bit door, the bit counts, the CAS arms, the division ops, scan16 |

Its only consumer is `w5-rung-test-shape?` (3891), which `w5-rung-scan`'s mode-2 veto reads (3952, 3993): a changed
answer there changes which frames are rung frames, and so the emitted code of any program with such a test. So the
retirement is byte-identical only if one of these holds, and neither can be shown without running a builder built from
the edit:

- (i) `w5-rung-mt` gains the static arms under a marked env (the literal, `do`, the one-arm `if`) and drops the others
  there: one op table in name, two behaviours by env, every new branch taken only under the mark. Equal by
  construction, but the gate (§3 step 1) is still the corpus emitted by the probe builder against the shipped pair's;
- (ii) the differences never reach a test shape in the corpus or the suite: a measurement, the same gate.

The gate needs a builder linked from the edited `jit_wasm.vs`: a probe pair, which the coordinator lands, and the
unit's one build (rule 22). `scripts/corpus-emit src/vs/jit_wasm.vs` (WHOLE / GAPS) shows only that the edited file
compiles, not that its output is unchanged. So step 1 is written into the change list below and not staged.

**Step 3's typing suffices on its own** (each carry's class is its init's `w5-rung-mt`, the operands' classes are the
rung's, no table read), but it has no gate before the probe pair either: `u2_loop_carry_test.vs`'s rows run only on a
pair built with it. It is in the change list, not staged.

**The change list, frozen for the unit's one probe pair** (§3 step 8), in commit order:

1. **(step 1, now)** `w5-rung-mt-static` retired by (i): a static-env mark in `w5-rung-mt`'s literal, `do` and `if` arms,
   the env-reading arms answering -1 under it; `w5-rung-test-shape?` reads `(w5-rung-mt n (w5-static-env))`. Gate: the
   probe builder's corpus emit byte-identical in code to the shipped pair's.
2. **(step 1, after unit 1)** the ids, predicates and `w6-valtype` through unit 1's names: `w6-mt-long` → `(ty-id ":long")`,
   `w6-mt-dbl` → `(ty-id ":double")`, `w5-rung-type?` → `ty-scalar?`, every `(= x 0xF2)` / `0xF3` test → `ty-long?` /
   `ty-double?`, literals as values → `(w6-mt-long)` / `(w6-mt-dbl)`, `w6-valtype` → `(first (ty-in-flight …))`; the twins
   in `wasm/backend.vs`; `u2_table_census_test.vs`'s `tt/` names → unit 1's. Gate: the same byte identity; census 0.
3. **(step 2, after unit 1)** `w5-rung-mt`'s IRLocal arm reads `(ty-slot-types name arity)` mapped to the IRFn's slots,
   before the env and the guard; `w6-valtype` for a typed slot.
4. **(step 3, now in typing)** THE GUARDED CARRY: `w5-t1-plan` admits k carries (init a rung class, feeds over rung ops
   with `any` operands not reading another carry); `w5-t1-slot` → `w5-t1-slots` under -7049; `w5-t1-door?` answers the
   carry's class; `w5-emit-t1-door` unboxes by class (long: `$i32p` then the LONG key; double: the FLOAT64 key, a long
   operand `f64.convert_i64_s`); the door's feed the bare op (no `w5-emit-long-checked` overflow arm, §2.3, with unit N's
   emitter); twins `d-t1-door` / `d-emit-t1-loop`. Targets: §5.2.
5. **(step 4, after unit 1 and PLAN §9 item 5)** THE TYPED ENTRY: `w5-typed-sigs` from `ty-summary`, the instances in
   `runtime_abi.vs` `def-module-for`, the `typed` / `typed-call` record lines and the `built/` stamp; the kernel port
   `boot.vs` `u.t<k>` (dsl-port-gate, re-encode, KERNEL-ENCODE-PARITY).
6. **(step 5)** `w5-typed-sig`, `w5-emit-typed-call`; the protocol call on a proven type (`ty-struct-impl`, this unit's,
   over unit 1's struct row).
7. **(step 6)** `^:unboxed`, the emitter's half.
8. **(step 7)** answers: `u2_answers_test.vs` and `test/vs/` on the probe pair.

**Status of the change list (2026-12-11, 7:05 PM ET, branch `ts/unit-2`):** (as it stood that evening; the item-by-item
reading of 2026-12-18 is at the end of this section)

- item 1 written (`816e7ec169`): `w5-rung-mt-static` gone; THE STATIC MARK (`w5-static-key` -7050, `w5-static-env`,
  `w5-static?`) in `w5-rung-mt`, `w5-rung-call-mt`, `w5-rung-bit-mt`; `w5-rung-test-shape?` reads `(w5-rung-mt x se)`.
  Forms edited: `w5-static-key`, `w5-static-env`, `w5-static?` (new), `w5-rung-bit-mt`, `w5-rung-call-mt`, `w5-rung-mt`,
  `w5-rung-test-shape?`, `w5-rung-mt-static` (removed). Its proof is the pair's harvest: no other record changes.
- item 4, first part written (`4b8e855c5e`): THE LONG ARM of T1's door (`w5-emit-long-test`, `w5-emit-f64-at16` new,
  `w5-emit-t1-door` edited; twins `d-long-test` new, `d-t1-door` edited). Not written: the k-carry plan, the Double door
  and feeds other than `+` / `-`. They change the frame's T1 locals (one i64 carry and one i32 bail a frame today, key
  -7048, declared by both framers through `wuni-local-bytes`) and need the next pair.
- the loop-bound edge (§5.1): producer named, red test added; the fix is not written (it touches the rung's scope
  decision as well as its typing: the same next pair).
- items 2, 3, 5–8 not written. U1 §6 is ambiguous for the two names step 2 and step 5 need:
  - `ty-slot-types name arity` (U1 line 268, §6 line 678): "one text per slot of that arity's frame", of "the last root
    inferred". It does not say whether its slot index is the analyzer's or the emitted IRFn's after stage 4's link
    posture (an arity split, a hoisted letfn, boxed captures), nor how an IRFn names its definition. Step 2's IRLocal
    arm reads `ir-local-slot`.
  - `tt/struct-impl` (§6 line 680, "Unit 2 adds it over unit 1's struct row"): the struct row (§2.2, id 0x108) lists the
    fields' in-flight types; no field of `ty-entry-get` ("id" … "eq") holds a type's inline impls.
  Steps 4–7 also need `ty-summary`'s text grammar (`ty-read`), which §2.1 gives; they wait for step 2's slot answer
  because a typed entry's params are its frame's slots.

**The change list, re-frozen for the unit's one build (2026-12-11, 8:30 PM ET, branch `ts/unit-2` over the merge of
`73bbd6d735a`, pair `f4717ea8c7e38ecb`).** In the build: item 1 (step 1), item 4's first part (THE LONG ARM), and THE
BOUND EDGE (the loop-bound fix, §5.1). Not in it: the rest of item 4 (the k-carry plan, the Double door, feeds other than
`+` / `-`; these grow the frame's T1 locals under -7048 in `-wuni-local-bytes-from`, which every rung frame's
declarations read, so they come with their own measured pair), and items 2, 3, 5–8 (U1 §6, above).

THE BOUND EDGE, as written: THE PARAMETER EDGE's guarded unbox can't reach a let-bound local (its test runs at frame
entry, before the local exists), so the edge tests the local at the loop's entry instead. `w5-emit-loop-at` (after the
idoor and T1, which keep precedence) asks `w5-lb-plan`; when it answers a slot b, `w5-emit-lb-loop` emits the loop twice
under one block: `br_if` past the bound copy unless b is a Long (`w5-emit-long-test`), else b's long (`w5-emit-lng-of`)
into the frame's T1 carry local and the loop under `w5-lb-env` (b a rung long, remapped to the carry; -7048 dropped so
no T1 loop or second edge nests inside). The plan admits only: a rung frame with the T1 carry declared and free, b a slab
offset the rung does not class and no binding of the loop, read in the loop only as a direct operand of a compare that
is an `if` test, no init reading b, nothing binding or setting b and no fn / letfn / try under the loop, and the loop's
joined types the same under both envs. The scope decision is not edited: under the bound copy's env the compare is a
rung op, so the iteration's first-impure node is what it would be with `(long n)` written by hand.
(Corrected 2026-12-14, 12:30 PM ET, on ts/unit-3-bound (C, 12:37 PM ET: one commit on the base). The measurements are in
ts/unit-3's U3-effects-ownership.md amendment of that time and its receipt §42. As built,
`w5-lb-env` gave b its rung long with `w5-env-put`, which appends. `w5-env-get` answers the first match, and the plan
takes only a b already in the env as host, so the compare was never a rung op in the bound copy. b went to the generic
num-lt as the raw carry, which is invalid wasm (`expected [i32, i32] but got [i32, i64]`) in every loop the edge took.
`w5-env-set` now replaces b's entry. The pin is `test/vs/u2_bound_edge_fn_frame_test.vs`.)

**Expected RECORDS-CHANGED (the forms edited; any other changed record of these two files is a defect).**

- `src/vs/jit_wasm.vs`:
  - step 1: `w5-static-key`, `w5-static-env`, `w5-static?` (new), `w5-rung-bit-mt`, `w5-rung-call-mt`, `w5-rung-mt`,
    `w5-rung-test-shape?`, `w5-rung-mt-static` (removed);
  - step 3: `w5-emit-f64-at16`, `w5-emit-long-test` (new), `w5-emit-t1-door`;
  - step 3's rest, THE DOUBLE DOOR and THE K-CARRY (2026-12-12): `w5-t1-dbl-key`, `w5-t1-k-max`, `w5-t1-slot2-key`,
    `w5-t1-dbl2-key`, `w5-t1-slot-j`, `w5-t1-k`, `w5-t1-dbl-j?`, `w5-t1-dbl?`, `w5-t1-carry-mt-j`, `w5-t1-carry-mt`,
    `w5-t1-env-j`, `w5-t1-env-d`, `w5-t1-base`, `w5-t1-carry-j`, `w5-t1-bx-j`, `w5-t1-carry`, `w5-t1-door-j`,
    `w5-emit-dbl-test`, `w5-t1-host-idxs`, `w5-t1-acc-j`, `w5-t1-plan-env`, `w5-emit-t1-door-d`, `w5-emit-t1-door-l` (new);
    `w5-t1-door?`, `w5-rung-fold-mt`, `w5-t1-plan`, `w5-emit-t1-door`, `w5-emit-t1-loop`, `w5-emit-recur`,
    `-wuni-local-bytes-from` (edited). Every rung frame declares four more locals (the f64 carry, and the second carry's
    three), so every rung frame's record changes in its local declarations;
  - the bound edge: the `declare` before `w5-emit-loop-at`, `w5-emit-loop-at`; `w5-lb-cmp-local`, `w5-lb-find`,
    `w5-lb-cmp-test?`, `w5-lb-reads-ok?`, `w5-lb-env`, `w5-lb-plan`, `w5-lb-rmt`, `w5-emit-lb-loop` (new).
- `src/vs/wasm/backend.vs`:
  - step 3: `d-long-test` (new), `d-t1-door`;
  - step 3's rest: `d-dbl-test`, `d-t1-door-d`, `d-t1-door-l` (new); `d-t1-door`, `d-emit-t1-loop`, `d-emit-recur` (edited).
- `src/vs/analyzer.vs` (step 4, §2.2 (c)): `ty-typed-sigs` (the session condition, `(not (vs.wasm.backend/__vs-session-exec?))`).
  - the bound edge: the `declare` before `d-emit-loop-at`, `d-emit-loop-at`, `d-emit-lb-loop` (new).
- A record whose code changes only because the edited emitter compiles it differently is read separately:
  a T1 loop's door (THE LONG ARM), or a loop `w5-lb-plan` admits (`VS_RUNG=why` names each: `LB-ON <frame> slot=<s>`).
  Such a record is the edit's effect and is listed by name. Any other record is a step 1 defect.

**Row 0x108's inline impls (2026-12-11, 11:10 PM ET; C's ruling 10:45 PM ET: `tt/struct-impl` is this unit's).** The field
name is `"impls"`: `(ty-entry-get "[:struct \"ns/Name\"]" "impls")`. Its value is the text of an EDN vector of
`[proto method arity]` triples, in source order.
- proto is a string, as written: `"P"` or `"ns/P"`;
- method is the method's name, a string;
- arity is an integer, the param vector's count (`this` included).

It is `"[]"` for a type with no inline impls, and nil for a name no deftype / defrecord defined (or a non-struct type).
`vs-deftype` notes each definition in `ty-struct-impls`, and the newest definition wins. The forms are
`ty-struct-impls`, `ty-impl-triples`, `ty-struct-impls-note!` and `ty-struct-impls-get` (new), plus `vs-deftype` and
`ty-entry-get` (edited), all in `src/vs/analyzer.vs`. Unbuilt (one build per unit).

**Step 2, THE SLOT FACTS (written 2026-12-11, about 11:45 PM ET, unbuilt; U1 §6 `tt/slot-type` = `(ty-slot-types name arity)`, per C's
10:45 PM ET ruling).** A parameter whose slot unit 1 types `:long` is guarded by THE PARAMETER EDGE without the body scan:
its bit joins `w5-guard-params`' mask, the frame tests it once at entry, and any other argument runs the boxed body (a
wrong fact costs speed, never an answer). The forms:
- `src/vs/analyzer.vs`: `ty-long-slot-mask` and `ty-slot-hook` (new). Bit p is set when slot p of `ty-slot-types` is a long
  (`ty-long?` of `ty-id`). The def installs it into vs.jit-wasm, because vs.analyzer requires jit_wasm, so jit_wasm can't
  call vs.analyzer.
- `src/vs/jit_wasm.vs`: `w5-ty-slot-fn`, `w5-ty-slot-install!`, `w5-ty-def-nid`, `w5-ty-def-set!` and `w5-ty-long-mask` (new);
  `w5-guard-install` (takes `tm`) and `-wuni-param-env-build` (takes the mask for every frame env it builds) are edited.
- `src/vs/jit/runtime_abi.vs`: `def-module-for` names its def (`w5-ty-def-set!` with the def's nameId, the interned
  qualified name, analyzer.vs `vs-def`) when its init is an IRFn. Amended 2026-12-12, about 6:40 AM ET: the naming is
  `w5-frame-def-set!`, called by `def-module-for` and by the uni frame from slot 49 (§2.2 (c)). Under `link`, `session`
  and `pair` a fn def's first frame is boot.vs's arm (1b), the uni frame, which `def-module-for` alone left unnamed.

The IRFn → (definition name, arity) map: the first frame env built after `def-module-for` names a def takes the name and clears
it. That env is the def's own fn's, which its code-begin builds before the body is walked, so a lifted closure framed later reads
no name and is Any. The arity is the param count, -1 for the variadic arm. A fn-level recur or more than 8 params gets no bit.
Today `ty-slot-types` answers nil for every name (unit 1's contract), so the mask is 0 and the step changes no emitted byte.
The "first env built" premise is the one thing a probe pair has to show; see the per-step report.

**D10-19 F2, the redefinition at eight params (written 2026-12-12, about 1:35 AM ET, unbuilt; C's ruling 1:20 AM ET: the
fix site is the defined-twice path's 8-param case in program_runtime.vs, a kernel port; it lands with step 4 or before).**
A name defined twice is marked rp: by `$rp_count` and each def's body is lifted under a private name (`$hb_lift`), so every
call goes through the var. `$rp_name` refused any fn with a fixed arm of eight or more params (`$rp_wide`), so at exactly eight
both defs kept the public name and every call linked to the first. Measured on pair `95a011effe3a3f6b`: the compiled module
held `q8/q8` and `q8/q8.1`, and q7's two defs were each `hbq8/q7#…`. The fix: `$rp_wide` now uses `$ma_wide`'s rule
(`$rp_wide_n`, new). Nine or more params stay excluded, and so does exactly eight with a body that mints a closure (both are
re-framed six-plus-rest). An arm of exactly eight with no closure is lifted, as 3-7 are. Forms, all in
`src/vs/kernel/wasm/program_runtime.vs`: `rp_wide_n` (new) and `rp_wide` (edited), plus the comment above `rs_key`.
Checked by the probe pair's kernel leg and `u2_redef_f2_test.vs` on that pair.

**`-c2-assoc3`, assoc with no host array (C, out/u2.md 2026-12-12 8:29 AM ET; this list frozen about 8:50 AM ET, before
the edit; it joins the landing after L1).**

The defect, as C gave it: as member code (code linked into the builder: bake.vs `c2-alias-members` maps a member's bare
3-arg `assoc` to `vs.core/-c2-assoc3`), assoc onto a vector, or onto a hash map past eight entries, traps
`host.construct-0`. Units 3 and 5 worked around it (`eo-vset`, `rt-passoc`). Ordinary programs are not affected: their
`assoc` is `prog--assoc--3`.

The old path's cases, read from its dispatch (core.vs:3456-3462). The arms' bodies are JavaScript of the retired tree:
`.unresolved-callees` classes all three as HOST, with no `.vs` definition. Neither checkout holds them (both are shallow;
atom.broker has no `19371a631`).
- `(type-byte coll)` 22, VSv1's T_ARRAYMAP, goes to `am-assoc-arm`, a HOST stub. The kernel's `$k7tb0`
  (program_runtime.vs:9499-9516) answers 22 for no value: a map or set root answers 237 / 238 at every size, then 18
  (vector), 19 (list), 20 / 23 (sorted), 26 (struct), 0 or -1. So the arm cannot be selected.
- Everything else evaluates `(js/Array.)` first, which is `host.construct-0`, and traps before `assoc-slab-arm` runs.
  `assoc-fallback` (HOST) would be reached only on that arm's nil.
- So, by source, every value that reaches `-c2-assoc3` traps. The route by which C found small maps working is not this
  member's; the emitter's `w3` core-op table (jit_wasm.vs:1105, `assoc` at 3 args) is one candidate, not traced.

The change list:
1. `src/vs/core.vs` `-c2-assoc3`: the body becomes `(prog--assoc--3 coll k v)`, the program's own assoc; its comment is
   rewritten. That path:
   - takes a map through `rt-passoc`, the kernel's `$passoc` (a canonical key, an identical value answers the map
     itself, sorted and array-map order kept);
   - takes a vector, a tuple and nil through `$passoc` too: `$pvassoc` for a vector, by Clojure's index rules (index =
     count appends, outside 0..count throws IndexOutOfBoundsException, else `vec_assoc_n`), and nil becomes `{k v}`;
   - first gives a deftype implementing Associative its own assoc, a line view its vector's, a set Clojure's
     ClassCastException, a record struct `prog-h-rec-assoc`, and a flat map its HAMT.
   - It is the route `vs-assoc`, the variadic member, already folds (core.vs:694). A fast path straight to `rt-passoc`
     was weighed and dropped: a deftype instance is a map with a typed kind (`prog-h-iface-method`), and it would lose
     its own assoc.
   - None of `prog--assoc--3`'s callees calls a bare `assoc`, so the alias cannot loop. No other form changes.
2. `test/vs/c2_assoc3_test.vs` (new), a program pin of the cases `-c2-assoc3` now delegates to, each Clojure's answer:
   - a vector replaced, appended at its count, and out of bounds (IndexOutOfBoundsException);
   - a map past eight entries (twelve, by assoc);
   - nil, and a sorted map keeping its order.
   It passes on today's pair through `prog--assoc--3`. The member-code leg is measurable only on a pair (C), so the pin
   carries that note. Whether a program can call `vs.core/-c2-assoc3` by its qualified name is unmeasured: the probe ran
   out of its 240 s bound with no output and was not retried.
3. The landing, not this lane: `records/vs.core/-c2-assoc3` is rebuilt (its deps drop `am-assoc-arm`, `assoc-fallback`,
   `assoc-slab-arm`, `type-byte`, `nil?`), and `.unresolved-callees` loses those three HOST lines. Only `-c2-assoc3` calls
   them (core.vs:3458-3461), so they read STALE against a builder carrying it. The file is read against the committed
   builder, so deleting them now would fail gate 12 on today's pair (its LANDING COUPLING note).
4. Checks: `scripts/corpus-emit` of `core.vs` alone, in the background with a log; the pin run once on today's pair;
   tier 1. A receipt.

**Status of the change list, read item by item against the tree (2026-12-18, 11:30 AM ET; a worktree of `97c8a4f76d7`;
nothing below was built or run).** "In the tree" means the definitions were found by name in the source. It says nothing
about a pair.

- **Item 1** (the static mark): in the tree. `w5-static-key`, `w5-static-env`, `w5-static?`; `w5-rung-mt-static` is named
  only in two comments of `jit_wasm.vs`.
- **Item 2** (the table read): was not in the tree. At the base, 169 code lines of `jit_wasm.vs` and 94 of
  `wasm/backend.vs` named a code (the census test's rule: the text before `;;`). **Written 2026-12-18, NOT BUILT, NOT
  TESTED**, as §2.2 (a) "As written" says.
  - By hand: `w6-mt-long`, `w6-mt-dbl`, `w5-rung-type?`, `w6-valtype` (`jit_wasm.vs`); `d-box-local`'s docstring
    (`backend.vs`).
  - By token, the same rewrite in every other form that named a code. `jit_wasm.vs`, 74 more forms:
    `w5-rung-simple?`, `w5-rung-mt`, `w5-arr-param-mt`, `w5-arr-read-mt`, `w5-rung-long-n`, `w5-rung-bit-door-ok-n`,
    `w5-rung-bit-mt`, `w5-rung-dd-fold-mt`, `w5-rung-fold-mt`, `w5-served-long-if?`, `w5-rung-if-mt`,
    `w5-rung-intfold?`, `w5-rung-test?`, `w5-rung-test-shape?`, `w5-typed-park`, `w5-emit-box-local-raw`,
    `w5-emit-typed-instance`, `w5-emit-long-checked`, `w5-emit-fold-step`, `w5-emit-rung-fold`, `w5-emit-rung-neg`,
    `w5-emit-rung-exact`, `w5-emit-rung-step`, `w5-emit-rung-unchecked`, `w5-emit-rung-bit-operand`,
    `w5-emit-rung-int-long`, `w5-emit-rung-int`, `w5-emit-rung-ddiv`, `w5-emit-rung-todbl`, `w5-emit-rung-count`,
    `w5-emit-rung-divmod`, `w5-emit-rung-minmax`, `w5-emit-rung-scan16`, `w5-emit-rung-arr-aget`,
    `w5-emit-mmap-vals-raw`, `w5-emit-mmap-vals-boxed`, `w5-mmap-store?`, `w5-emit-mmap-store`, `w5-emit-rung-mmap`,
    `w5-aset-ix-pure?`, `w5-emit-raw-boxed-read`, `w5-emit-aget`, `w5-emit-aset`, `w5-door-op`, `w5-emit-raw-idx`,
    `w5-emit-raw-ix-ok`, `w5-raw-sv`, `w5-emit-raw-kind-ok`, `w5-emit-raw-store`, `w5-emit-door-f64`,
    `w5-emit-aset-stmt`, `w5-arr-dbl-pure?`, `w5-arr-aset-shape?`, `w5-arr-vs`, `w5-arr-vheld?`, `w5-emit-arr-ix`,
    `w5-emit-arr-aset-stmt`, `w5-emit-box-rung`, `w5-emit-rung-eq-door`, `w5-emit-rung-cmp`, `w5-emit-rung-pred`,
    `w5-emit-rung-charcode`, `w5-var-ix-kind`, `w5-emit-rel-all`, `w5-sc-mem-pure?`, `w5-sc-door-call?`,
    `w5-sc-raw-park`, `w5-emit-typed-call-park`, `w5-emit-typed-self-call`, `w5-lb-cmp-local`, `w5-lb-env`,
    `w5-str2-long?`, `w5-emit-str2-long`, `w5-emit-uni-call`.
    `wasm/backend.vs`, 41 more forms:
    `uni-module`, `d-long-checked`, `d-rung-fold`, `d-rung-neg`, `d-rung-exact`, `d-rung-step`, `d-rung-unchecked`,
    `d-bit-operand`, `d-rung-count`, `d-rung-int-long`, `d-rung-int`, `d-rung-ddiv`, `d-rung-todbl`,
    `d-mmap-vals-raw`, `d-mmap-vals-boxed`, `d-rung-mmap`, `d-mmap-store`, `d-emit-raw-boxed-read`, `d-emit-aget`,
    `d-emit-aset`, `d-raw-idx`, `d-raw-ix-ok`, `d-raw-kind-ok`, `d-raw-store`, `d-door-f64`, `d-emit-aset-stmt`,
    `d-rung-arr-aget`, `d-arr-aset-stmt`, `d-rung-divmod`, `d-rung-minmax`, `d-box-rung`, `d-rung-charcode`,
    `d-rung-scan16`, `d-rung-eq-door`, `d-rung-cmp`, `d-rung-pred`, `d-rel-all`, `d-emit-str2-long`,
    `d-emit-typed-call`, `d-emit-typed-self-call`, `d-emit-uni-call`.
  - Counted after the edit by the census test's rule (a grep, not a run of the test): 0 code lines in each file.
  - What still spells a code in `src/vs`: the table itself (`analyzer.vs` `ty-id-t` 30828-30829, `ty-long?`,
    `ty-double?`, `ty-scalar?` 30955-30957); comments of `jit_wasm.vs` and `backend.vs` that explain the two classes;
    and two lines that are not class codes (`kernel/wasm/runtime.vs` 3378, a comment on a type-CID placeholder;
    `toolchain/seal.vs` 99, a hash constant's byte). The decimal forms 242 / 243 appear in no code as a class code
    (`browser/serve.vs` 267 is a UTF-8 lead-byte range; `cost/axioms.vs` 279 is inside a string).
  - `u2_table_census_test.vs` names unit 1's functions (`vs.analyzer`: `ty-id`, `ty-long?`, `ty-double?`, `ty-scalar?`,
    `ty-in-flight`, each over a type's text; `any` spelled `"[:any :eval]"`). It stays parked.
  - Not known: whether the emitted bytes are identical (the item's gate), and what the ids cost a compile now that each
    read is a call into `vs.analyzer` and a string compare. Both need a builder linked from the edit.
  - **Second wave, reviewed 2026-12-18 (read, not built).** Every hunk of the first wave's edit of the two files was
    read against the base. A token-normalising diff found 158 changed line pairs in `jit_wasm.vs` and 91 in
    `backend.vs` that are the rewrite and nothing else; the other hunks were read by hand. No site changes polarity,
    class or the kind of argument: each `ty-long?` / `ty-double?` takes the id the `=` took. No replaced token sits in
    a `case`, a quoted list or a string. `ty-long?`, `ty-double?`, `ty-scalar?` and `ty-id-t` are public `defn`s, and
    the two files reach them by qualified name with no require, as the base already reached `ty-long-slot-mask`. No
    site was found wrong.
  - **Second wave, written 2026-12-18, NOT BUILT, NOT TESTED:** the string compare is gone. `w6-mt-long` / `w6-mt-dbl`
    answer `vs.analyzer/ty-long-id` / `ty-double-id` (new, `analyzer.vs`), which compare nothing. What remains over
    the base: each class test is a call into `vs.analyzer` of one integer compare where a literal compare stood. Its
    cost to a compile is not known; the speed gate on a builder linked from the edit is the measure.
  - Stale beside the edit, not changed (unit 1's text): the comment above THE TABLE READ in `jit_wasm.vs` that says
    `vs.analyzer` cannot be called from there, and this section's item 2, which names `(ty-id ":long")`.
- **Item 3** (slot facts): in the tree for parameters (THE SLOT FACTS: `w5-ty-long-mask`, the guard mask). Not written
  for a let or loop slot, and not written here either:
  - `ty-slot-types` gives one text per slot, and the emitter reuses a slot for several bindings of different types
    (`w5-demote-type`, the demote slots). Which binding a slot's text describes is not stated in U1 §6 or in
    `ty-slot-types`' source.
  - A parameter's fact is safe because the frame tests the argument at entry. A let or loop slot has no such test, so
    reading its fact in the IRLocal arm would make the answer depend on the fact. The env already gives a binding its
    init's rung class; a fact could add a class only where the value arrives boxed, which needs an unbox behind a test
    at the binding. THE BOUND EDGE is that test for a loop's bound and nothing wider is designed.
  - **Second wave, 2026-12-18: still not written for a let or loop slot.** What the source adds to the two reasons
    above:
    - `ty-slot!` (`analyzer.vs`) keeps the last text written for a slot, and `ty-narrow` writes a branch's narrowed
      type (`ty-minus-nil`, `ty-meet-nil`) into the same slots. So a slot's text can be one branch's occurrence, not
      the binding's.
    - A binding's wasm local takes its init's class (`w5-let-env`, `w5-binding-mt`, `w5-collect-pairs`). If the
      IRLocal arm answered the long id from the fact while the init is unclassed, the frame would read an i32 offset
      local as an i64: an invalid module, not a slow one.
    - Where the init is rung-classed the env already answers the class, so the fact adds nothing there.
    - No parked test names a let or loop slot's fact (`u2_loop_bound_test.vs` is THE BOUND EDGE's).
  - **Second wave, written 2026-12-18, NOT BUILT, NOT TESTED: THE DOUBLE PARAMETER**, the parameter half of the
    slot read for `:double`. A parameter is the one slot with a test at entry, so its fact is safe to read.
    - `analyzer.vs`: `ty-double-slot-mask` (new), `ty-long-slot-mask`'s twin over `ty-double?`.
    - `jit_wasm.vs`, new: `w5-guard-fmask-key` (-7062), `w5-guard-fmask`, `w5-guard-dbl-param?`,
      `w5-guard-alias-mask`, `w5-emit-guard-test-dbl`, `w5-emit-guard-test-f`, `w5-emit-guard-unbox-dbl`,
      `w5-emit-guard-unbox-f`, `w5-ty-dslot-fn`, `w5-ty-dslot-install!`, `w5-ty-dbl-mask`, `w5-guard-install-f`.
      Edited: `w5-guard-count`, `w5-guard-alias`, `w5-guarded?`, `w5-rung-local-index`, `w5-typed-raw-slots`,
      `w5-rung-mt` (the IRLocal arm), `w5-emit-rung` (the IRLocal arm), `w5-emit-guard-test` and
      `w5-emit-guard-unbox` (now the `-f` forms with no double bit), `w5-emit-guarded`, `-wuni-param-env-build`.
    - `backend.vs`, new: `d-guard-test-dbl`, `d-guard-test-f`, `d-guard-unbox-dbl`. Edited: `d-emit-rung` (the
      IRLocal arm), `d-guard-test` (now `d-guard-test-f` with no double bit), `d-guarded-parts`, `d-guarded-if`.
    - `jit/runtime_abi.vs`, edited: the uni frame's byte route (`gd`, the form that calls `w5-emit-guarded`) takes a
      frame with a double bit as guarded. It asked the long mask alone, where the DSL route asks `w5-guarded?`; a
      frame with only a string bit still differs between the two routes there, as it did (read, not changed).
    - The entry test of such a parameter: not a Long in any representation (`w5-emit-long-test`), then a FLOAT64 box
      that is not LONG-marked (`w5-emit-dbl-test`), the order THE DOUBLE DOOR asks them in. An unmarked FLOAT64 that
      is integral, not 0.0 and in range is a Long by the runtime's rule and runs the boxed body.
    - The alias is one of the frame's i64 aliases, ranked with the long parameters' in parameter order, and holds the
      Double's bits (one `i64.load` of the box's payload). The rung read is `local.get` + `f64.reinterpret_i64`, in
      the one place a rung local is read. So no frame declares a local of a new type and no layout site moves
      (`w5-guard-count` counts both masks). The parameter keeps its boxed value for every boxed read.
    - Evidence for a bit: only the slot fact. A bit a long, string or array test already holds is dropped. When the
      rung body's typing under the bit needs a demotion, the frame is the frame it was (`w5-guard-install`, unedited).
    - A frame with no double bit emits the bytes it emitted (each edited form is its old instructions when the mask
      is 0). Not measured; `toolchain/dsl-backend-parity` and the corpus emit on a builder linked from the edit are
      the measure.
    - A frame with a double bit keeps the boxing adapter for every typed instance (`w5-typed-raw-slots` answers nil).
      The raw instance's double prologue, a Double result at tag 0 and the self-call's double half are not written:
      `w5-emit-raw-body` / `d-typed-raw` answer tag 0 for a long result only, and `u2_raw_instance_test.vs`
      `the-qualifying-signatures` pins "a double param: none".
    - Not known: which source gives a parameter slot the text `:double`. A `^double` parameter is converted at arity
      entry by a call (`analyzer.vs` `num-param-conv`), so its value is a binding the env already classes; a
      parameter that is a `Num` / `Arith` variable is no `:double` slot. So how often the edge is taken is not known,
      and `u2_double_param_test.vs` proves no row took it.
    - `a-double-crosses-a-call-edge-unboxed` is not served by this, and cannot be by the pieces this spec describes:
      1. `ty-typed-sigs` gives `dstep` at most the all-long and the all-double signature (every variable takes the
         same scalar).
      2. `w5-typed-sig` matches each argument's class to the param's exactly, and `(dstep x 1)` has a Double and a
         Long: no signature, so the site is the generic call.
      3. With a signature, the (double, double) instance would still be the boxing adapter (above).
      4. The site is a carry's whole feed, not a door's operand (item 6).
      The test's own comment names the summary `(Num a, Num b) => a -> b -> a`: two variables. A (double, long)
      instance needs `ty-typed-sigs` to instantiate them apart, which §2.2 (c) rules out ("at most two instances per
      definition", §7 Q1).
- **Item 4** (THE GUARDED CARRY): in the tree: THE LONG ARM, THE DOUBLE DOOR, THE K-CARRY (two carries,
  `w5-t1-k-max`), the door's op bare under unit N's rule (`w5-range-safe-env?` over `w5-ovf-checked?`).
  - **Written 2026-12-18, NOT BUILT, NOT TESTED:** THE MULTIPLY FEED (§2.2 (b)): `w5-t1-x-idx`, `w5-emit-t1-door-l`
    (`jit_wasm.vs`), `d-t1-door-l` (`backend.vs`).
  - **Second wave, written 2026-12-18, NOT BUILT, NOT TESTED:** THE OUTER OP (§2.2 (b)), the feed that is a division
    op over the door (`(rem (* acc x) k)`, `mulmod-any`), which the first wave left not written. The outer row is
    applied inside the door's slow arm, before the hold, so the bail local takes the accumulator's next value and the
    recur needs no step. Names: §2.2 (b). Meant to serve `a-multiply-mod-carry`, and the two deftests added to
    `u2_loop_carry_test.vs` (`the-outer-op-leaves-for-the-boxed-answer`, `quot-and-mod-feeds-over-the-door`).
    - Read, not measured: the two routes write the same instructions for the placeholder (`block (result i64)`,
      `i64.const 0`, `br`, `end` against `(wasm/block X :- :i64 0 (wasm/br L))`). `toolchain/dsl-backend-parity` is
      the measure.
    - Not written: an outer op that is not a division (`(+ (* acc x) k)`, `(bit-and (* acc x) m)`), and an outer op
      over a Double carry. Each needs its own row for the bail and no parked row names one.
  - Not written: a third carry. Each carry adds three locals to every rung frame's declarations
    (`-wuni-local-bytes-from`), and no parked row or §5.2 target has more than two.
- **Item 5** (THE TYPED ENTRY): in the tree: `w5-typed-sigs`, the instances' writers (`runtime_abi.vs` `typed-bodies`,
  `uni-typed-bodies`, `typed-export-section`), the `typed` / `typed-call` lines (`w5-typed-call-note!`,
  `toolchain/records.vs`), THE RAW INSTANCE, THE INSTANCE'S SELF-CALL, `rp_wide_n`. 31 lines of `boot.vs` match `typed-call` or
  `u.t` (a grep count; the port was not read).
  - **Written 2026-12-18, NOT BUILT, NOT TESTED:** THE INSTANCE'S SELF-CALL IN THE RUNG (§2.2 (c)), the piece left "Not
    written" on 2026-12-17.
- **Item 6** (the typed call site): in the tree: `w5-typed-sig`, `w5-typed-site`, `w5-emit-typed-call`, THE TYPED CALL
  AT A DOOR.
  - **Written 2026-12-18, NOT BUILT, NOT TESTED:** the `TYPED-OFF` lines (§2.3 Flags).
  - §2.2 (a)'s rung class for a typed call of another definition is not written, by step 5b as written (§2.2 (d)): the
    member's tag is decided at run time, so only a door, which has a slow path, takes tag 0 raw. The frame's own
    instance is the case with a tag known when the body is written, and it is item 5's piece above.
  - **Second wave, 2026-12-18: still not written.** One more place has a slow path: a typed call that is a T1 carry's
    whole feed (`(recur (inc i) (dstep x 1))`), where tag 1 could take the loop's bail as a door's operand does. It
    is not written. The only parked row with that shape is `call-dstep`, and items 1 to 3 of the list under item 3
    stop that row before the feed is reached: no signature matches the site, and a double instance is the boxing
    adapter. A feed written now would be reached by no parked row and by no §5.2 target.
  - The protocol call: dropped (C 2026-12-12 1:20 AM ET, §2.2 (d)).
- **Item 7** (`^:unboxed`, the emitter's half): in the tree (`w5-unboxed-refuse!`, `w5-frame-def-set!`). The pieces written
  today add no box site.
- **Item 8** (answers): tests, not run here.

**Expected RECORDS-CHANGED of the 2026-12-18 edits** (on top of the lists above):

- `src/vs/jit_wasm.vs`: every form item 2 names; `w5-self-raw-key`, `w5-self-raw-fi-key`, `w5-self-raw-n`,
  `w5-self-raw-fi`, `w5-self-raw-env`, `w5-self-raw-call?`, `w5-self-raw-same-locals?`, `w5-self-raw-env-for`,
  `w5-emit-self-raw-call`, `w5-typed-why`, `w5-typed-callee?` (new); `w5-rung-call-mt`, `w5-emit-rung-call`,
  `w5-emit-raw-body` (a sixth parameter, the env the body is walked under), `w5-emit-raw-instance`, `w5-t1-x-idx`,
  `w5-emit-t1-door-l`, `w5-typed-site` (edited).
- `src/vs/wasm/backend.vs`: every form item 2 names; `d-self-raw-call` (new); `d-rung-call`, `d-typed-raw`,
  `d-t1-door-l` (edited).
- Item 2 is meant to change no emitted byte of any program. The other three change the code of: a definition with a
  raw instance whose body ends in or folds over a self-call (its instance moves from tag 1 to tag 0); a loop whose
  accumulator's feed is `(* acc x)` with x unclassed (it becomes a T1 loop); and nothing else.

**Expected RECORDS-CHANGED of the second wave's 2026-12-18 edits** (on top of the list above; nothing built):

- `src/vs/analyzer.vs`: `ty-long-id`, `ty-double-id`, `ty-double-slot-mask` (new).
- `src/vs/jit_wasm.vs`:
  - the ids: `w6-mt-long`, `w6-mt-dbl` (edited);
  - THE OUTER OP: `w5-t1-over-k?`, `w5-t1-over-d`, `w5-t1-over-j`, `w5-emit-rung-divmod-tail`,
    `w5-emit-t1-door-lo`, `w5-emit-t1-over` (new); `w5-emit-rung-divmod`, `w5-emit-rung-call`, `w5-t1-feed-ok?`,
    `w5-emit-t1-door-l` (edited);
  - THE DOUBLE PARAMETER: the twelve new names and the eleven edited forms status item 3 lists.
- `src/vs/wasm/backend.vs`:
  - THE OUTER OP: `d-rung-divmod-ab`, `d-t1-door-lo`, `d-t1-over` (new); `d-rung-divmod`, `d-rung-call`,
    `d-t1-door-l` (edited);
  - THE DOUBLE PARAMETER: `d-guard-test-dbl`, `d-guard-test-f`, `d-guard-unbox-dbl` (new); `d-emit-rung`,
    `d-guard-test`, `d-guarded-parts`, `d-guarded-if` (edited).
- `src/vs/jit/runtime_abi.vs`: the form that frames the uni frame's byte route (the one holding `gd`; edited).
- Every caller built against an edited form is recompiled with it. `w6-mt-long` / `w6-mt-dbl`, `w5-rung-mt` and
  `w5-emit-rung` are called from most of the emitter.
- Meant to change the code of: a loop whose long accumulator's feed is a division op over the door (it becomes a T1
  loop); a frame with a parameter whose slot fact is `:double` and that no other test holds (it becomes a guarded
  frame, or gains that test); and nothing else. The ids change no emitted byte.

## 4. The tests (`test/xfail/type-system/u2/`)

| file | gaps | deftests and what each asserts | green at |
| --- | --- | --- | --- |
| `u2_table_census_test.vs` | TS-U2.1 | `the-class-codes-live-only-in-the-table`: 0 code lines in `jit_wasm.vs` and `wasm/backend.vs` that name 0xF2 / 0xF3 (text before `;;`, docstrings included) · `the-table-keeps-the-rung-codes`: `(ty-id ":long")` 0xF2, `(ty-id ":double")` 0xF3, `ty-scalar?` true for both and false for `any`, in-flight `[0x7e]` / `[0x7c]` (unit 1's names in `vs.analyzer`, moved 2026-12-18) · `the-constant-readers-answer-the-tables-ids` (second wave, 2026-12-18): `(ty-long-id)` / `(ty-double-id)` equal `(ty-id ":long")` / `(ty-id ":double")` | 1 |
| `u2_loop_carry_test.vs` | TS-U2.2 TS-U2.3 | Every row checks its answer, and that the 100,000 extra iterations from n = 100,000 to 200,000 (every index past 65,535) grow the allocated blocks by at most 4: <br>- `vec-nth-carry-allocates-nothing-per-iteration`: the prim_rows row verbatim <br>- `a-long-past-i32-stays-an-i64`: elements 3,000,000,000, the sum past i32; today it takes the bail <br>- `two-carries-in-one-loop`: T1's `no-acc` <br>- `a-multiply-mod-carry`: a feed other than `+` / `-`, answer equal to the hand-hinted loop <br>- `a-double-carry-over-any-reads`: answer 5.0E7 exact <br>- `double-add-and-closure-call-stay-free`: the two plan rows, as no-regression pins <br>- `a-double-mid-stream-still-bails-correctly`: 11.5, a Double <br>- `unboxed-claim-holds`: a `^:unboxed` defn answers and grows nothing <br>- `the-outer-op-leaves-for-the-boxed-answer` (second wave, 2026-12-18; THE OUTER OP): a Double mid-stream of `(rem (* acc x) k)` equals the `reduce` reference in value and class, a Long past i32 feeds, a zero divisor throws ArithmeticException <br>- `quot-and-mod-feeds-over-the-door`: `(quot (+ acc x) k)` and `(mod (- acc x) k)` against their references, growth ≤ 4 | 2, 3, 6 |
| `u2_call_edge_test.vs` | TS-U2.4 TS-U2.5 | Allocation rows: <br>- `a-long-crosses-a-call-edge-unboxed`: a self-recursive callee (not a template) called with every argument past 65,535, growth ≤ 4 <br>- `a-double-crosses-a-call-edge-unboxed`: equal to the same operations written inline <br>- `a-protocol-call-on-a-proven-type`: the protocol-mono row, growth ≤ 4 <br>Generic entry: <br>- `any-call-sites-take-the-generic-entry`: apply, the Var's value, a fn read from a vector, `map`; Ratio 7/2, BigInt 3N, Double 4.5, a Long past i32, nil → NullPointerException, a string → an exception | 4, 5 |
| `u2_redef_test.vs` | TS-U2.6 | The values are captured at top level in run order, as `redef_test.vs` does: <br>- `a-redefined-callee-retires-its-instance`: a caller compiled while the callee returned longs answers the second def's Doubles (5050 → 7575.0), and a caller written after both answers 7575.0 <br>- `with-redefs-reaches-a-redef-callee`: 5050 / 2475.0 / 5050 <br>- `alter-var-root-reaches-the-caller` and `alter-var-root-by-var-quote-reaches-the-caller` (`#'f`): red on pair `95a011ef` (MEASURED 2026-12-12 7:33 AM ET, before the `#'f` rows: 8 passed, 2 failed, `a-after` 5050, a Long; with them, 8:04:53-8:06:09 AM ET: 9 passed, 4 failed, `q-after` 5050, a Long; the generic path links a plain defn directly). Clojure answers them; the producer fix is THE REDEF SCAN's alter-var-root arm (program_runtime.vs `$dfs_redefs`, C 7:46 AM ET), which joins the landing after L1 | 4, 5 |
| `u2_answers_test.vs` | TS-U2.7 | PLAN §3a's answers, the same through typed entries, carries and the generic path: <br>- `long-arithmetic-wraps`: + and inc past MAX in an instance give MIN; * of 3037000500 by itself in an instance gives -9223372036709301616; a long carry reaching 2^63 gives MIN; no throw <br>- `unchecked-wraps` (the same answers as `+`) <br>- `promotion-is-by-name`: `+'` past MAX gives 9223372036854775808N <br>- `division-answers-by-value` (3/2, a Long 2, 5N from a carry) <br>- `max-min-answer-the-winning-operand` <br>- `quot-and-category` (including `(quot 1 0)` throwing ArithmeticException, the trap surfaced; MIN/-1 not pinned, §7 Q6) <br>- `an-integral-double-stays-a-double` <br>- `equality-keeps-categories` (`=` false, `==` true for 1 and 1.0) | 3, 5, 7 (with unit N's semantics landed) |
| `u2_loop_bound_test.vs` | TS-U2.8 | a typed loop whose bound is a let-bound local from a read, from `parse-long`, or an inlined callee's parameter: answer and grown ≤ 4; a non-long bound still answers | the loop-bound edge (§5.1) |
| `u2_redef_f2_test.vs` | TS-U2.9 | D10-19 F2: a plain and a `^:redef` callee defined twice, with-redefs, alter-var-root, each at 3-8 params, read by a caller compiled before the change. 2 of 4 fail on pair `95a011ef` (defined twice at 8). | the probe pair, after the F2 fix |
| `u2_unboxed_claim_test.vs` | TS-U2.10 | the `^:unboxed` claim's positive half: a claimed defn with no box site answers as without the meta, and the claim rides the var meta | green on the current pair |
| `u2_protocol_call_test.vs` | TS-U2.11 | the answers a protocol call on a struct receiver keeps: own impl, two structs one method, an extend-type after the deftype, a redefined deftype's newest impl | green on the current pair (the arm is dropped) |
| `test/vs/u2_link_stream_test.vs` | TS-U2.12 | THE LINK's input: `the-writer` — `records/typed-stream-entry` writes tag 12 · the name · the count · each `typed` line's index, long-form signature and export, nil for a record with none, and dies on a malformed line · `the-reader` — `stream/read-stream` reads past a tag-12 entry and `stream/typed-entries` answers `[name [[i sig export] …]]` | step 4 piece 1 (moved to `test/vs/`) |
| `u2_delta_typed.vs` | TS-U2.13 | THE DELTA refuses a typed site: a record whose module calls `u.t:ll>l`, its name const `vs.user/step`, through `pairlink … program delta` exits 84 with `X 5 0 0 vs.user/step: cannot link: typed-call long,long>long in vs.user/caller: no typed line of that signature` and writes no module (C, `out/u2.md` 4:52 AM ET). A host driver, not a deftest file: neither `vs test` nor `vs run` serves `vs.host`'s proc family (measured 2026-12-12 5:19 and 5:22 AM ET); its header gives the `vs-aot --host` run | red on the shipped pair (exit 0, the import left unresolved, a module written: measured 5:28 AM ET); green needs a pair with THE TYPED CALLS |
| `u2_instances_test.vs` | TS-U2.14 | THE INSTANCES' writers: `the-functypes` — a signature's functype (params at their valtypes) -> (i32, the result's), the bytes they add · `the-function-section` — the frame's own type indices, then one per signature · `the-exports` — `fn$t<k>` after `$entry` and after the row's four entries · `the-instance-body` — the boxing adapter's bytes | step 4 piece 2; red on the shipped pair: walled, its 22 unresolved callees this piece's writers (measured 2026-12-12 5:45 AM ET); green needs a pair carrying them |
| `u2_frame_def_test.vs` | TS-U2.16 | THE FRAME'S DEF: `a-frame-over-a-def-names-it` — `w5-frame-def-set!` names a def's `^:unboxed` claim (and no slot-facts name or instances for an init that is not a fn literal); a frame over no def (nid -1) clears all three; an unclaimed def has no claim · `a-frame-naming-its-def-clears-the-typed-calls` — the typed calls' table a gapped frame left is cleared (step 5a) | steps 2/4/5a/6; red until a pair carries it |
| `u2_raw_instance_test.vs` | TS-U2.17 | THE RAW INSTANCE: `the-qualifying-signatures` — `w5-typed-raw-slots` answers a sig's long params' slots when they are exactly the frame's guarded longs, none for an any param the frame guards, an unguarded long, a double param, an unguarded frame or a string edge · `the-watch` — a read of a watched slot is noted, another slot's is not, none without a watch · `the-slots-of-a-frame` — `w5-typed-raw-slots-of` answers the first qualifying sig's slots, none for no qualifying sig or no sig · `a-rewind-drops-the-tail` — `wasm-buffer-rewind` sets the length back and the next byte lands where the dropped one was | step 4; red until a pair carries it |
| `u2_typed_call_test.vs` | TS-U2.15 | THE TYPED CALL's frame parts: `the-import-field` — `u.t:<sig>`'s field, the signature compact · `the-call-functype` — the params, the name leaf last, → (i32 tag, the result's valtype) · `the-type-section-fit` — the wext table's 91 B and which typed-call functypes fit beside it · `the-frame-table` — the frame that set it finds each signature at its import, another frame none · `the-uni-call-functypes` — the same functypes written in place, n + 6 bytes · `the-uni-type-section` — the uni table, then the instances', then the typed calls' functypes · `the-uni-fit` — beside the narrow table's 66 B · `the-uni-imports` — `u.t:<sig>`'s import bytes | step 4 1d, step 5a; red until a pair carries it |
| `u2_typed_door_test.vs` | TS-U2.15 | THE TYPED CALL AT A DOOR. `tag-1-without-a-redefinition-runs-the-callee-once` (C 8:07 AM ET): `hstep` takes a long, answers a Long below 5 and a Double from 5 on, and bumps an atom, so its instance answers tag 1 on every call — T1's long door `[10 5]` (a Long) and `[27.5 10]` (a Double: the row, then the bail), T1's double door `[27.5 10]`, F3f's `(long x)` door `[4 1]` and `[5 1]`: Clojure's values, one call each · the redefinition rows, generic-path rows (Clojure's answers), made with alter-var-root, whose new fn bumps an atom: `before-the-redefinition` — the answers with no redefinition · `a-double-answer-runs-the-callee-once` — T1's long door (the row, then the loop's bail) and F3f's `(long x)` door (`num-long` over the handle): one call each, one per iteration in the loop · `a-long-answer-runs-the-callee-once` — the handle read as the long, the same counts | step 5b; red on pair `95a011ef` (1 of 8: the generic path links a plain defn directly, so alter-var-root reaches no caller). THE REDEF SCAN's alter-var-root arm (C 7:46 AM ET; the landing after L1) sends this unit's `dstep` calls through the var: Clojure's answers on the generic path, and no tag 1 for them (reasoned from source). The hstep rows run the generic path today as well (MEASURED 8:21 AM ET: 8 passed, 7 failed, all seven hstep assertions passing); they reach tag 1 once unit 1's `ty-env` writer types hstep's calls |
| `u2_self_raw_test.vs` | TS-U2.4 TS-U2.3 | Written 2026-12-18 with the two pieces it pins, not run. THE INSTANCE'S SELF-CALL IN THE RUNG: `a-self-recursive-instance-answers` — `fibk` (a fold over two self-calls) and `climb` (a tail self-call), Clojure's Longs · `a-self-recursive-instance-boxes-nothing-per-call` — 1,220 more calls of `fibk` and 100,000 more of `climb`, every answer past 65,535, grow the blocks by at most 4 · `the-generic-entry-answers-every-category` — a Double, a Ratio, a BigInt, apply, nil's NullPointerException. THE MULTIPLY FEED: `a-multiply-carry-answers` — `(* acc x)` and `(* x acc)` · `a-multiply-carry-allocates-nothing-per-iteration` — growth ≤ 4 over 100,000 more iterations · `a-multiply-carry-bails-correctly` — a Double and a Ratio mid-stream answer Clojure's product | the pair that carries the 2026-12-18 edits and unit 1's typed signatures |
| `u2_double_param_test.vs` | TS-U2.4 | Written 2026-12-18 (second wave) with THE DOUBLE PARAMETER, not built, not run. `the-double-mask-reads-as-the-other-masks-do`, `the-aliases-rank-over-both-masks` (the aliases of both masks, in parameter order), `a-frame-with-a-double-parameter-keeps-the-boxing-adapter` (`w5-typed-raw-slots` nil), `the-tables-double-slot-mask` (no facts, no bit), `a-double-parameter-answers-clojures-for-every-argument` (a Double, a Long past i32, an integral Double, a Ratio, nil and a string: the answers either body gives). No row proves the edge was taken | 2 |

Each callee in the call-edge and redef files is self-recursive by name, so THE INLINER cannot replace the call by its
body. NOT VERIFIED that `il_root` / `il_size` refuse a self-call; step 5 checks it with `bin/vs compile --debug` and
`wasm-objdump -d` (P4b §3's method) before trusting the allocation rows.

## 5. The measurements

| row (prim_rows.clj name) | cited baseline in the plan | later citation | now |
| --- | --- | --- | --- |
| `vec-nth` | 720 ns native → hand gates 131 (`nth-acc-long`) – 158 (`nth-acc-small`) (GEOMEAN-LEVERS §0, §6) | 99.7 ns native ×11.4, 108.9 ns wasmtime (`docs/receipts/scoreboard-2026-12-07.txt:85`) | unmeasured: phase 0 receipt |
| `protocol-mono` | 1,345 ns native → 440 (`proto-result-unused`, GEOMEAN-LEVERS §6) | 313.0 ns native ×96.5 (`scoreboard-2026-12-07.txt:74`); hand instance 1.57–3.27 ns, 0 frees, against 2,258–3,005 (P4b §6 (d), shipped pair f7a16406) | unmeasured: phase 0 receipt |
| `double-add` | 12.0 ns / ×14.8 (wave-8 PLAN §0.1, U1 row, 2026-11-30) | 0.617 ns ×0.988 (GEOMEAN-LEVERS §2); 0.519 ns ×0.978 (`scoreboard-2026-12-07.txt:92`) | unmeasured: phase 0 receipt |
| `closure-call` | 889 ns / ×137 (wave-8 PLAN §0.1) | 0.539 ns ×0.028 (GEOMEAN-LEVERS §2); 0.538 ns ×0.037 (`scoreboard-2026-12-07.txt:98`) | unmeasured: phase 0 receipt |
| also on the T1 list (`test/perf/levers/t1.clj` header) | `protocol-bi`, `record-field`, `kw-lookup`, `map-get-int` | `scoreboard-2026-12-07.txt` 76, 79, 81, 78 | unmeasured: phase 0 receipt |

**The plan's row deltas are already met or are not this unit's.** On 2026-12-07, vec-nth (99.7 ns) and protocol-mono
(313 ns) were already below the plan's hand-gate targets (131–158 and 440). double-add and closure-call have been at or
under the JVM since 2026-12-02. So those four numbers cannot be this unit's expected delta. Step 0 restates it from:

- a fresh hand gate on the current pair, for protocol-mono / protocol-bi: the instance by hand, the shape of P4b §6 (d);
- and the allocation per operation that remains on each T1 row. P3 §1.1 measured 1.686 blocks an op for protocol-mono on
  2026-11-30; the number on today's pair is unmeasured (phase 0 receipt).

double-add and closure-call stay as no-regression pins (in `u2_loop_carry_test.vs`).

### 5.1 Step 0, measured (2026-12-11 ET; tree main `118cc688a50`, the pack's pinned engine, `bin/vs run`)

The receipt is `docs/receipts/2026-12-11-u2-step0/`: the logs as printed, and the gate programs
(`test/perf/levers/u2_gates.clj`, `u2_gates2.clj`, `u2_gates3.clj`, `u2_alloc.clj`). VS at n = 100,000, the row's
median of five timed runs after five warm ones (prim_rows' `row*`), then the median of three processes; JVM (OpenJDK 21)
at n = 1,000,000. Box: 8-core Xeon, shared with other agents' builds (load 4–7 for the board rows, 17–50 for the
call-edge rows); every comparison below is between two rows of the same process.

**The board rows.** "`-L`": the unclassed read held to a long by hand, `(+ acc (long …))`, the fact a typed carry door
or a typed entry gives the loop. "`-D`": protocol-mono with the impl's body called directly over the field read once
(a proven receiver, P4b §6 (a)). "`-F`": `(.-a r)` for `(:a r)`. "`-H`": the dispatch by hand (GEOMEAN-LEVERS §6
mm-by-hand). blocks/op: `u2_alloc.clj`, the run of 2n less the run of n, over n.

| row | VS ns | hand gate | gate ns | blocks/op (row, gate) | JVM ns (row) |
| --- | --- | --- | --- | --- | --- |
| vec-nth | 29.2 | -L | 29.8 | 0, 0 | 6.97 |
| protocol-mono | 0.509 | -L / -D | 0.510 / 0.505 | 0, 0 | 14.1 |
| double-add | 0.505 | — (typed already) | — | 0 | 0.506 |
| closure-call | 0.514 | -L | 0.516 | 0, 0 | 13.4 |
| multimethod-call | 138.7 | -L / -H | 129.4 / 182.2 | 0, 0 | 17.5 |
| kw-lookup | 63.5 | -L | 63.5 | 0, 0 | 6.51 |
| record-field | 38.0 | -L / -F | 35.6 / 59.2 | 0, 0 | 11.0 |
| map-get-int | 133.9 | -L | 125.9 | 0, 0 | 20.0 |

All answers agree with the JVM. **No board row allocates per operation today** (T1 and the earlier levers removed every
box on these shapes), and **no hand gate moves a row** beyond the spread between runs (≤ 10 %); the proven-type gates
written in source (`-F`, `-H`) are slower, because `.-a` and `methods` take generic paths of their own. What is left
on vec-nth, kw-lookup, record-field, map-get-int and multimethod-call is the read or the dispatch itself, not a box.

**The u2 red tests' shapes** (`u2_gates3.clj`; "grown": blocks for the extra 100,000 iterations, the tests' instrument;
the tests' bar is ≤ 4):

| shape (test) | VS ns | grown | hand gate | gate ns | gate grown |
| --- | --- | --- | --- | --- | --- |
| vec-nth over Longs past i32 (`a-long-past-i32-stays-an-i64`) | 359.5 | 100,001 | `(long (nth …))` | 250.0 | 100,000 |
| two carries (`two-carries-in-one-loop`) | 592.1 | 200,001 | both reads `(long …)` | 47.4 | 1 |
| multiply-mod carry (`a-multiply-mod-carry`) | 566.2 | 298,732 | `mulmod-hinted` | 27.0 | 1 |
| Double carry over `any` reads (`a-double-carry-over-any-reads`) | 360.1 | 100,001 | `(double (nth …))` | 421.9 | 100,001 |
| a long across a call edge (`a-long-crosses-a-call-edge-unboxed`) | 310.3 | 300,000 | the callee inlined by hand | 0.55 | 1 |
| a Double across a call edge (`a-double-crosses-a-call-edge-unboxed`) | 1,206.2 | 700,001 | `inline-dstep` | 2.01 | 1 |

The red tests on this tree: `u2_loop_carry_test.vs` 19 pass / 4 fail (the `grown` bars of vec-nth over `vbig`,
two-carries, mulmod-any, dsum); `u2_call_edge_test.vs` 17 pass / 2 fail (`grown call-step`, `grown call-dstep`). The
protocol-mono call-edge row already passes (0 blocks, 0.51 ns).

**Found while measuring (a defect, not this unit's to fix here):** the loop bound passed as a fn-value argument. With
`n` from `(parse-long "100000")` and the defn called through a fn value (`(g n)`), `(loop [i 0 acc 0] (if (< i n) (recur
(inc i) (+ acc (+ i 2))) acc))` costs 80–158 ns and grows 100,001 blocks for 100,000 extra iterations; the same defn called
with the literal `100000` costs 0.35 ns, and through `(fn [k] (f k))` it grows 1 block but still costs 83 ns
(one probe process). prim_rows.clj's own comment names the same family for `Long/parseLong`; the gate
programs therefore hold `n` as a literal, as the u2 tests do. **Re-derived (2026-12-11, 6:40–7:00 PM ET; receipt `docs/receipts/2026-12-11-u2-step0/loop-bound.txt`): not `join64`.**
`parse-long` answers an INT32 box from the box cache for 100000 (`program_runtime.vs` `f870` → `mk_lng` → `cbox_i32`), the
same representation THE PARAMETER EDGE accepts. The boxing follows where the bound lives, not what it is:

| cut (n = 100,000, one process) | 32-B blocks | ns an iteration |
| --- | --- | --- |
| `(f 100000)`, f's own frame | 4 | 0.34 |
| `(f p)`, p from parse-long, inside a thunk | 4 | 0.51 |
| a `^:redef` f (no template), `(fr p)` | 4 | 0.52 |
| f's body written in the caller with `(let [n p] …)` | 95,905 | 157.7 |
| the same with `(let [n (long p)] …)` | 4 | 0.53 |

The cause, from the emitter's own trace (`VS_RUNG=why bin/vs compile --debug` of `(let [n (first p)] (loop …))`):
`SCOPE-OPEN fn/1 loop first-impure=call:vs.core/num-lt`. The loop's test `(< i n)` has an operand the rung does not
class (a let-bound local, not a parameter, so `w5-guard-params` never tests it), so `w5-rung-test?` is false, the test
is emitted as the generic `vs.core/num-lt` row, the row is impure, the loop opens its iteration's scope, and its numbers such as `i` and
`acc` are boxed for it (which of the two each block is was not traced). THE INLINER makes the same shape out of `(f (parse-long
s))` inside a let: the template binds the parameter to the argument as a local. The block counts per class are
in the receipt (class 3, the 32-B number box, carries all of it). **The producer is the emitter** (`jit_wasm.vs`: the
rung's typing of a loop-invariant local; twin `backend.vs`), not a kernel row and not unit N's arithmetic doors. The fix
is THE PARAMETER EDGE extended to a let-bound local read by a rung loop's tests: test it once where it is bound
(`w5-emit-long-test`), carry it as an i64, and take the loop's boxed copy otherwise. It is not in this pair (§3.1).
Red test: `test/xfail/type-system/u2/u2_loop_bound_test.vs` (TS-U2.8): 5 pass / 3 fail on main's pair (every `grown` row).

### 5.2 The expected delta, restated from §5.1 (written before any code edit)

- **The eight board rows: no expected delta from this unit.** Each is at 0 blocks an operation and its hand gate does not
  move it, so by the PLAN §8 preamble they are reported and dropped as rows this unit moves. They stay as no-regression
  pins: after the landing each row within 10 % of §5.1's VS ns, and 0 blocks an operation. (The remaining cost is the
  read and dispatch paths: unit 1's struct rows plus a field-offset read, or unit 3 / 5's work; no source-level hand
  gate here shows a delta for them.)
- **The targets this unit is held to** are the red tests' shapes, each to its hand gate:
  - two carries: grown ≤ 4 (from 200,001), ns ≤ 1.2 × 47.4 = 57 (from 592);
  - multiply-mod carry: grown ≤ 4 (from 298,732), ns ≤ 1.2 × 27.0 = 32 (from 566);
  - a long across a call edge: grown ≤ 4 (from 300,000). ns: the inlined gate (0.55) is a floor, not a target, since a
    typed entry keeps the call; the target is set by the step-4 instance's own hand gate, unmeasured until then;
  - a Double across a call edge: grown ≤ 4 (from 700,001); ns as above (floor 2.01, from 1,206);
  - a Long past i32 at the carry and a Double carry over `any` reads: grown ≤ 4 (from 100,001 each). No source hand
    gate reaches either (`(long …)` and `(double …)` still box every iteration), so there is no measured ns target;
    the LONG arm and the FLOAT64 key of §2.2 (b) are what remove the box, and their ns is measured at the probe pair.
- The 1.2 × allowance is the spread between processes in §5.1 (up to 1.09 on one row) rounded up; it has no other basis.


Commands:

- the board, every row: `bin/vs bench --runs 3 --out <work>/rows.tsv` (`src/vs/main/help.vs:51`; what
  `docs/receipts/scoreboard-2026-12-07.txt` ran by hand). Heavy job: alone, in the background, with a log.
- one process, the four rows: `bin/vs run test/perf/scoreboard/prim_rows.clj 100000 | grep -E '^ROW (vec-nth|protocol-mono|double-add|closure-call) '`
- the allocation pins: `bin/vs test test/xfail/type-system/u2/u2_loop_carry_test.vs` and `…/u2_call_edge_test.vs`.
- which loops and calls the rung refuses: `VS_RUNG=why bin/vs compile test/perf/scoreboard/prim_rows.clj` (the
  `T1-OFF` lines, 12807, and the new `TYPED-OFF` lines).

## 6. Dependencies

- **Unit 1 → this unit:**
  - the table namespace in a corpus file (§2.1);
  - the per-definition summary, as a record line and through `tt/summary`, with each param's and the result's id or
    `Num` class variable;
  - the per-frame slot types (`tt/slot-type`);
  - struct rows with inline-impl lookup (`tt/struct-impl`).
  - Unit 1's bar that the facts change no byte is this unit's step 1 bar too.
- **This unit → unit 3:** nothing required. Unit 3's ownership may later let a typed entry take a borrowed handle
  param with no hold. Not here.
- **This unit → unit 5 (fusion):** the guarded carry and the table's `:unbox` are how a fused stage keeps an element in
  a typed local (PLAN §5, "Element values stay in wasm locals with their own types (L1 unboxing)").
- **This unit → unit 6:** the unbox rule (a box placed only at `any`, the bail preserving the answer) is a rewrite
  whose soundness unit 6 proves (PLAN §6 theorem 3). Unit 6 also needs the `(tag, payload)` result convention.
- **This unit → unit 7:** the `^:unboxed` emitter half (§2.2 (e)); unit 7 adds the certificate and the scoreboard
  claims.
- **This unit → unit 8:** T1's shape premise and the `w5-body-rung-frame?` body scan, which unit 8 retires.
- **Prerequisite outside the plan:** PLAN §9 item 5 (D10-19 F2, `boot.vs` `lk_dredef`).

## 7. Open questions, each with a recommendation

1. **How many instances per definition?** Instances can be compiled only at the callee (a caller has no callee IR past
   the template limit), so the signature set must come from the callee's own summary. **Recommend** the summary's
   concrete scalars, plus the two lockstep instantiations (all long, all double) of its `Num` variables: at most two
   instances per definition. Mixed signatures (long, double) take the generic entry. Revisit if step 0's hand gates show
   that a mixed signature matters on a row.
2. **The typed result: a bare scalar, or `(tag, payload)`?** A Var can be rebound at run time (`alter-var-root`,
   `with-redefs` on a `^:redef` var). A bare scalar result then has no correct answer when the new fn returns a
   non-number. **Recommend** `(tag, payload)`: one compare per call, and tag 1 rides the door's existing slow path. It is
   P3 §5.2's union representation, not a third integer representation: the payload is the in-flight scalar or an
   existing handle, never a tagged word (the wave-8 refusal of a tagged-immediate handle, PLAN §0, holds).
3. **How is `^:unboxed`'s refusal pinned?** A refusal is a compile event, and a VS test file that holds one does not
   compile. `test/xfail/jit-backend/compile_refusals_test.vs` drives the reader and analyzer for analyzer refusals, but
   box sites are known only in the emitter, after the kernel builds the IR. **Recommend** pinning the refusal in unit 7's
   checker tests, and here only the positive half. NOT VERIFIED whether a test program can drive the emitter.
4. **The other two numeric lattices** (`w6-mt-host` / 0x7f / 0x7c, and `wasm_numtype.vs`'s `{:int32 :float64 …}`) are
   the same kind of private notion that PLAN §1 objects to. **Recommend** keeping them out of this unit's done bar (it
   names 0xF2 / 0xF3 only), and naming them in unit 8's retirement list, so that no pass types numbers outside the
   table once unit 8 lands.
5. **Should the plan's row text be corrected?** **Recommend** yes, in the commit that lands step 0's numbers (rule 13,
   "Ledgers move with the work"):
   - the counts in PLAN §1 (134 / 59 → 158 / 71 at `73cc31ba0f2`);
   - row 2's baselines (§5 above: met, or at parity since 2026-12-02).
6. **`quot` / `rem` of `Long/MIN_VALUE` by -1.** Under §3a these are `i64.div_s` / `i64.rem_s`, and wasm traps on
   MIN/-1. JVM Clojure answers -9223372036854775808 and 0, with no throw (UN §2.1). §3a's order (wasm's answer first)
   would make this a trap, but §3a names only division by zero as a trap that surfaces. **Recommend** unit N decide it
   and pin it. The cheapest answer that keeps Clojure's result is a `b == -1` arm in front of `i64.div_s`: one compare,
   not taken on the hot path. This unit pins nothing for MIN/-1 until then.
7. **The protocol call on a proven type (§2.2 (d)), dropped.** Measured: an inline impl compiles to an anonymous fn in
   the protocol's table (macros.vs 2554-2595), so there is no named impl to call. A named def per inline method would
   change how every deftype and defrecord compiles, in macros.vs, which other code is compiled from. That isn't unit 2's
   change (C 2026-12-12 1:20 AM ET), and no new lane is opened for it. Open until a unit that owns macros.vs takes it.
