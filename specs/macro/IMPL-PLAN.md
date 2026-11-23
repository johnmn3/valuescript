# IMPL-PLAN — user macros in ValueScript: handoff after session 3

> **STANDING ORDERS for whoever picks this up (added 2026-11-17 10:20 AM ET — read this block first).**
>
> 1. **Proceed without asking.** Once the tree is on your box, run §4.0, then the units of §5 in their order, one
>    after another. Do not ask the operator whether to go on, whether to start the next unit, or whether to build:
>    the order of this plan IS the instruction. Report results (numbers first), not requests.
> 2. **There is no open decision.** U1 is settled — option 1 (§5 U1). Do not put it, or any question this plan or a
>    standing ruling already answers, to the operator. A question is legitimate only when neither answers it, and
>    then once, with your recommendation, while you carry on with everything that does not depend on it.
> 3. **Always work from the branch tip**, not from the copy of this plan you were started with: `git fetch` and
>    re-read this file before each unit. The copy first handed over (at `05daedb4`) still called U1 the operator's
>    decision; that wording was this lane's mistake and is corrected here.
> 4. **One worker.** The session that wrote this plan stopped work on the units at 10:20 AM ET and pushes nothing
>    more to the units' files. The branch's work is yours from the tip.

Written 2026-11-17 ~2:00 AM ET. Branch `claude/tender-cori-vvq56x`, HEAD `05daedb4` when this file was written (this
file's own commit follows it). Every statement below is tagged by how it is known:
**[M]** measured this session (the command or the log is named) · **[R]** read from source at `05daedb4` ·
**[H]** hypothesis, not verified. Re-derive anything tagged [H] before building on it, and re-derive any [M] whose
image or tree is no longer the one in front of you (the parent repo's "Phantom defects" rule).

Read with it: `RESULTS.md` (sessions 2 and 3: receipts for everything fixed), `CLOJURE-MACROS.md` (§1 how Clojure
1.12.0 builds macros, from its source; §2 the probe table; §3 question A), `../../docs/procedure.md` (records,
mints, landings), `../../docs/memory-model.md` before touching anything that allocates or frees.

---

## 1. Goal, acceptance, and where each stands

Goal (the lane's): a program or library that defines and uses its own macros compiles and runs with plain
`vs compile` / `vs run` — no env knobs, no hand-linked image — including macro-defining macros (eve's
`eve.host/defcore`, `eve-deftype`), **with Clojure 1.12.0's macro semantics** (the operator, session 3: macros on
Vars, `&env`, syntax-quote, macros that define and name each other: "these core semantics have to match").

| # | acceptance                                                                                                              | status                                                                                                                                                                                                                                                                    |
| - | ----------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1 | `probes/s1.vs` prints `S1 1 3 5 3` under plain `bin/vs run`                                                             | [M] PASS with the image named by env on `013a4daf`; the launcher's automatic image pick was last verified on an older image — unit U8                                                                                                                                     |
| 2 | `probes/flat1.vs` (requires `eve.flat.chunk`) compiles and runs to `equal? true`                                        | [M] **NOT MET**, moved: on dev25 (`6b2f7ccc`, tree `28715e5e`) the session compiles eve with 0 E rows and no panic (U2, U3, U4 fixed — RESULTS.md session 4); the LINKED program traps before its first output (163 unresolved callees, 149 of them eve.flat.chunk's own) |
| 3 | eve's `:vs` row flips (atom.broker `release/eve-0.9.3.2`, `test/eve/flat/host_suite.cljc` `no-suite :vs`; `bb test:vs`) | not started — unit U11                                                                                                                                                                                                                                                    |
| 4 | no regression: the shipped pair's land SPEED-GATE passes; `vs test` suites touching the compile route stay green        | not started (needs a landing: the operator's word) — unit U10                                                                                                                                                                                                             |
| S | the semantic probes `sem/*.vs` equal JVM Clojure 1.12.0                                                                 | [M] **7 of 12** on `013a4daf` — units U1 (4 probes), U5 (1 probe)                                                                                                                                                                                                         |

## 2. State at handoff

**Tree**: `05daedb4`, clean, pushed. `records.py check`: `definitions 9268 · stale 0 · doubled 0` [M].

**Dev images on the box** (`/home/user/w/dev<N>/work/byform.wasm`, `.symtab` and `.names` beside each; NOT in the
repository — the box is ephemeral, §4.3 rebuilds one in ~6 min):

| dir       | image sha (8)  | linked from tree | note                                                                                  |
| --------- | -------------- | ---------------- | ------------------------------------------------------------------------------------- |
| dev9      | `ae8b9e05`     | `bb6eac12`       | session 2's final                                                                     |
| dev10     | `69c49c56`     | `84a74493`       | syntax-quote, `&env`                                                                  |
| dev11     | `1bce21e3`     | `cd6654ce`       | produced empty programs (the analyzer answered nil across to boot)                    |
| dev12     | `d0c716d0`     | `adf2ed4b`       | the Var + top-level rule, neither working yet                                         |
| dev13     | `b3a0f9db`     | `0670b7fe`       | the four defects of §2.1 fixed                                                        |
| **dev14** | **`013a4daf`** | **`ee676160`**   | **current**; `1ee38885` after it changes comments only (bodies byte-equal by control) |

**Scoreboard** [M] (`sem.sh vs` on `013a4daf`, each probe in a fresh directory, reference `clojure -M` 1.12.0):

| probe       | what it asks                                                                                                                                                         | result    |
| ----------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------- |
| `sq1` `sq2` | syntax-quote's reader forms; lists past five parts                                                                                                                   | OK        |
| `env1`      | `&env`: nil without locals, else local symbol -> binding; a fn's own name is no local                                                                                | OK        |
| `top1`      | `(do (defmacro …) (use))`, a macro writing two macros + a defn using them, `ev?`/`od?` naming each other, `(let [] (defmacro …))`, a macro expanding to a `defmacro` | OK        |
| `var1`      | the Var's `:macro`, `(@#'m nil nil)`, `macroexpand-1`, `defn` over a macro, `&form`, a local over a macro                                                            | OK        |
| `var2`      | `(def ^:macro m4 (fn [form env x] …))`                                                                                                                               | OK        |
| `lit1`      | a fn called by a macro AND by the program; a def's keyword keys read by a macro; a Var's metadata read by a macro; 10- and 11-argument calls                         | OK        |
| `state1`    | a macro reads state an earlier top-level CALL made (`swap!`, `defmethod`)                                                                                            | DIFF — U1 |
| `alt1`      | `(alter-meta! #'f assoc :macro true)` then `(f 1)`                                                                                                                   | DIFF — U1 |
| `arity1`    | wrong macro arity: the error is equal to Clojure's; the `SEM` line before it is not printed                                                                          | DIFF — U1 |
| `priv1`     | private macro across namespaces: the error is equal; two `SEM` lines before it not printed                                                                           | DIFF — U1 |
| `spec1`     | `(defmacro if …)`: Clojure allows it, the special form still wins                                                                                                    | DIFF — U5 |

**Regression on `013a4daf`** [M]: `mt.sh` macro-body table 52 OK of 53 (+ `try`: VS answers 9, the reference tool
cannot read the case — unchanged since session 2); `cases-value.tsv` 20 of 20; `s1` `c4` `u1` `mwm1` as before.
`fwd1` last run on `b3a0f9db`: the same refusal as Clojure's. `toolchain/fast-loop`: 30/30 right, 0 traps, RED on
its timing bar — U7.

### 2.1 What session 3 fixed (commit · producer · the receipt that found it)

| commit                                              | fix                                                                                                                         | receipt (before)                                                                                                              |
| --------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| `84a74493`                                          | syntax-quote writes Clojure's reader forms; `&env`                                                                          | `sq1`, `env1`                                                                                                                 |
| `cd6654ce`, `adf2ed4b`                              | macro-ness read from the Var (`mx-macro-ref`); Clojure's top-level rule (`ses-top-unroll`), boot tells "stands" by identity | `top1`, `var1`; image `1bce21e3` produced empty programs when the analyzer answered nil                                       |
| `1dae7212` boot `ses_unit`                          | a form the posture loads is emitted in the loader's flavor for its statements too                                           | `d0c716d0`: `(def p (keyword? :a))` loaded false; a Var's meta keyed `"\u0002:macro"`; every macro call compiled as a fn call |
| `1dae7212` boot `pair_dump`, `lk_note`              | the stream writer names a canonical keyword/char constant as the marked leaf the link takes                                 | `69c49c56`: a fn the macro load framed, called at run time, answered `[false "#object[]"]`                                    |
| `1dae7212` boot `ses_unit`                          | the form index handed to the analyzer is boxed                                                                              | `d0c716d0`, `top1`: the splice re-spliced until 32,753 of 32,768 pages                                                        |
| `1dae7212` runtime `redef_var`, `leg_W1`, `ld_spr*` | THE SPREAD BY NAME: a 9+-argument call in loaded code                                                                       | `d0c716d0`: `println &9` trapped                                                                                              |
| `0670b7fe`, `ee676160` analyzer                     | a def that makes or unmakes a macro loads before the next form, and reads its own name so its fn installs                   | `b3a0f9db`: `(def ^:macro m4 (fn …))` — `E … vb.main/m4`                                                                      |

---

## 3. How the machinery works (the map you need before editing)

Line numbers are at `05daedb4`; trust the function names, re-grep the lines.

### 3.1 Two worlds — the fact that shapes every fix

|                       | the SESSION (compile time)                                                                                                            | the PROGRAM (run time)                                                                                                                                             |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| what runs             | the **dev image**: a `:redef` link of THIS TREE's records (compiler + runtime) under the C embedder `term/hosts/c/vs-embed.c`         | a standalone wasm linked by the **shipped builder over the shipped core** (pair `ce1145cd`, `src/vs/kernel/wasm/valuescript.wasm`) from the session's dump `p.rec` |
| how user code gets in | each record's module is instantiated as-is (`--exec-load abi`): imports bound by name to image exports, constants valid as they stand | THE LINK relocates leaf constants, binds calls, strips nothing it was not told                                                                                     |
| what you can change   | anything in the tree: analyzer, emitter, boot, program_runtime (mint/encode, re-link the image, ~6 min)                               | **nothing without a landing** (the operator's word): the shipped builder's link and the shipped runtime are fixed                                                  |

Consequences [M]:

- A record must be correct in BOTH worlds from one emission. The dump writer (`pair_dump`, tree-side) is the one
  place a record can be described differently to the link without changing its code.
- A fix that needs a new function in the linked program's runtime or core is a landing. A fix in the session's
  image is not.
- The shipped `prog:__vs-lit-intern` is a compile-time helper (answers a boxed OFFSET), not a run-time
  canonicalizer [M: `li1.vs`, session 3]; `vs.core/prog-h-misc-form-val` leaves canonical values alone [M] and does
  not convert a marked string [M].

### 3.2 The launcher (`scripts/vs-wasm-leg`) [R]

- `macro_source` (2299): the file, or a file of its `lib_chain` (858), contains `(defmacro`.
- `session_route` (2307), called by `compile_windowed` (2069): macro-bearing sources take THE SESSION route; every
  other source compiles on the shipped builder exactly as before. **A source with no `defmacro` never enters the
  session** unless forced (`VS_CLI_COMPILE=session`).
- `macro_image` (2319): `VS_CLI_SESSION_IMAGE` → `<pair dir>/valuescript-dev.wasm` (a landed image; none exists) →
  the cache `<cache>/vs-hosts/dev-image/<pair sha16>-<git HEAD:records id16>/byform.wasm` → `macro_image_link`
  (2334: linkstream + byform-link under `.work/dev-image/vs -> ../..`).
- `compile_session` (2368): stages the source in `/tmp/vs-session-compile.XXXXXX/r0`, pipes the requests
  `load 5 <prelude>` (optional) · `load 1 <stem>.vs` · `emit 2 0` · `dump 3 0` · `quit 4 0` to
  `vs-embed --exec-load abi --cwasm … --dir r0::/ <image> session lazy macros <stem>.vs`, stdout → `rows`,
  stderr → `err`. Success = a `D 1` row AND a `D 3` row AND `p.rec` AND **no line starting `E `** in `rows`. Then
  `link_stream` (shipped builder, shipped core) → `<stem>.wasm`.
- Knobs: `VS_CLI_SESSION_IMAGE=<image>` · `VS_CLI_HOST=embed` · `VS_CLI_COMPILE=session` (force the route) ·
  `VS_SESSION_KEEP=1` (keep the scratch dir; its path is printed `kept …`) · `VS_SESSION_PRELUDE=whole` ·
  `VS_EVE_ROOT=<eve checkout>` · `VS_EMBED_TRAP_TRACE=1` (a trap's frames `T <depth> <fn index> <offset>` and
  `M <pages> <region counter>`; name an index with `awk '$1==<index>' <image dir>/byform.names`).
- **The session's program output goes into `rows`, interleaved with the protocol rows** [M]. A `println` in a loaded
  form is not shown to the user. To read it: `VS_SESSION_KEEP=1`, then grep the kept `rows`.

### 3.3 One form through the session compile — `boot.vs ses_unit` (14508) [R]

Per top-level reader form `pf = acc[pfi]`:

1. **Top-level rule**: `vs.analyzer/ses-top-unroll acc (box pfi) scope ns` (analyzer 9581). It resets
   `ses-saw-defmacro`, asks `ses-top-forms` (9564): a `do` → its forms; a user macro call → its one expansion; else
   the form stands. It answers `acc` ITSELF when the form stands (boot compares identity), else a new accumulator
   with form i replaced; boot re-enters the loop on the same `pfi` (bounded by `nu < 1048576`).
2. **Stage 2** `vs.analyzer/vs-analyze pf scope ns` (`ss+1400`, `ss+1404`). A `defmacro` anywhere in the form sets
   `ses-saw-defmacro` (analyzer 1456; `vs-analyze-defmacro` 1475); so does `mx-def-loads-now!` (9428) for a def that
   makes or unmakes a macro.
3. **Stage 3** `vs.ir/vs-emit-children`, then `program/premark1` per root.
4. **The load decision, taken BEFORE stage 4** (new in `1dae7212`): under THE MACROS POSTURE (`ss+1500` and
   `ss+1504`) and when this is not the last form (`pfi + 1 < pnf`), `ldn = truthy(vs.analyzer/ses-load-now? pf)`
   (analyzer 9534: the flag, else a literal `defmacro`, else a value `def` whose init is no `fn` form).
   `ldn` turns the loader's emission flavor on (`ses_exm stg ss 1`, 13940: the Var `01 "exm"`) for the whole of
   stage 4 and off after it.
5. **Stage 4** `e4_emit` per root: a statement root is framed now (a record; `V` row). A **fn def root is PENDING
   under `lazy`** — no record until something frames it (`ses_frame` 15033; `ses_emitall` 15043 at `emit`).
6. **The load**: if `ldn` and no error: `ses_exm 1 · ses_exec stg ss id rec0 · ses_exm 0`.

`ses_exec` (15465) [R]: includes the request's own records that are no fn definition; `ses_redef` (15140) adds any
pending/record redefinition of a name already installed or defined by the image; then, to a fixed point, every
pending fn def **whose name a leaf of an included record names** (`ses_leaves` 14833, `ses_inc` 15197) is framed
and included. The delta `d<id>.rec` is written (`ses_wrec` 15334) and the embedder instantiates each module: a fn
def becomes a table row (`L … N:held row=<row>`), a statement runs (`L … 0:ran`, or `0:ran-trapped … text=<name>`).

Two idioms follow from "installed only when a leaf names it" [M]:

- `vs-analyze-defmacro` compiles `(do <def> name (var name))`: the bare read of `name` is the leaf that pulls the
  macro's fn in. `vs-def-core` (1347) now does the same for a def `mx-def-loads-now!` marked.
- A def nothing names stays pending; calling it by VALUE through its Var (`@#'f`) then trips with the def's own
  name as the text (`E … ns/f`). This matters for U1.

### 3.4 Emission flavors and literals [R, M]

- `vs.wasm.backend/d-interned` (backend.vs 549): a string/keyword/char literal is its interned STRING_LEAF's
  address — the text led by the emitter's mark (0x02 keyword, 0x04 char, 0x03 an escaped string;
  `jit_wasm.vs -w1-lit-mark`). Under `__vs-session-exec?` it is instead `(__vs-lit-intern off)`: the CANONICAL
  value's address in the session heap (`program_runtime.vs lit_intern` 24855 → `leg!intern` 24829).
- `__vs-session-exec?` = `program_runtime.vs ses_execq` (24278): the Var `01 "ils"` (a REPL-style exec session:
  process-wide) or `01 "exm"` = 1 (the macros posture: around a loading form's stage 4 and its load).
- A keyword is a block of class `'kwlf'` (typekey 1802988646), a char `1667787878`: **STRING_LEAF's layout under
  another typekey** — byte length @+16, text @+24 (`kw_mk` 21805, `ch_mk`). STRING_LEAF's CID word is 2610732338.
- The link relocates a constant only if the stream lists it as a leaf `(address · len · bytes)`. `pair_dump`
  (boot 7435) fills that list by running the link's body walker; `lk_note` (2990) is its per-constant hook. With
  `L+960` set (by `pair_dump` only; every link state block is zero-filled), a constant addressing a `'kwlf'`/char
  block is listed too, and the writer emits its bytes behind the mark. The linked `_start` re-interns it.
- **Known limit, not fixed (U6)**: a STRING literal whose text begins with U+0002/3/4, in a loader-flavored record,
  is written as the unmarked canonical string; the linked `_start` would read its first byte as a mark.

### 3.5 Calls and values by name from loaded code [R]

A loaded record's call-direct import `u.d<n>` binds to the member `DIRECT/redef-<n>` (boot `lk_dredef` 11930, the
`i < 0` case; hand-assembled bytes): `(a0 … a(n-1), name)` →

1. the Var route: `v = redef-var(name)` (`program_runtime.vs redef_var` 24118); non-zero → `apply-value-n(v, a…)`
   (n ≤ 3; past 3 the PACKED call through `redef-pack`);
2. the canonical arms, then the by-name route `fn-fi` (`fn_fi` 24440: override rows — with the LOADED TWIN `S/L`
   asked first — `vs.core/prog--S`, ground, alias), then the pair's name-first dispatcher (a miss throws the name).

Built on that this lane:

- `ld_value` (`prog:lookup-value/L`, 86968): a core fn read as a VALUE by loaded code is `clo1(name, name)`,
  memoized; `closures.vs clo_invoke0..3` send a closure whose one capture equals its cid to the chain's service arm
  (boot `lk_clofill` 3699) and so back to `DIRECT/redef-<k>`.
- THE SPREAD BY NAME: a call wider than the frame's slots is `<vec> · "S &N" · u.d1` (`jit_wasm.vs w5-spread-off`,
  backend `d-emit-spread` 3230). The link resolves it (`lk_dspread` 6057); in loaded code `redef_var` answers a
  one-slot `'sprd'` block (1685221491, `mkblk`'s layout, the name leaf raw @+24) for a name of that shape
  (`ld_sprn` 87014) and `leg_W1` (24093) applies it: `(apply <S's value by ld_value> vec)` (`ld_spread` 87045).
- `sv_nest` (13932): the eight associative variadics nest past five arguments, with or without `clojure.core/`.
- **A loaded module's LEG imports** (`h.*`, `u.*` wire codes: string methods, host arms) are bound by the embedder
  from the image's sealed symbol table: rows of kind 5 → the image's export `f<index>`
  (`vs-embed.c` 276–292, `rec_instantiate` ~355). A leg with no row is a trap stub that throws the leg's name. The
  dev image has **127 leg rows**; `program_runtime.vs leg-names` (87509) has 475 rows by grep [M] — U2.

### 3.6 The analyzer's macro path (`src/vs/analyzer.vs`) [R]

- A call head → `vs-analyze-macro-call` (2305) → `mx-macro-for-head` → `mx-macro-ref-for-head` (9448: a bare name
  that is this namespace's def or a refer; a qualified one through its alias) → `mx-macro-ref` (9436):
  `mx-var-of` (9391: `vs.core/prog-h-ns-known?` + `prog-h-ns-own`; nil for `clojure.core`), then
  `mx-var-flag? v :macro` (9401); a `:private` Var of another namespace is refused `var: #'ns/name is not public`;
  no Var yet → `mx-lookup` (9367: the arities of defmacros this compile analyzed).
- `mx-expand` (9611): `mx-var-fn` (9632, the Var's current fn; nil → "is not loaded"), the arity message
  (`mx-arity-ok?`: `Wrong number of args (n) passed to: ns/name`), then `mx-call-loaded` (9640):
  `(apply f form-val env-val arg-vals…)` with `vs.core/prog-h-misc-form-val`, the result printed and re-read.
- `defmacro` → `mx-defmacro!` (9492) → `(def name (fn name ([&form &env params…] body…) …))` with `:macro` in the
  def's metadata; `vs-def-core` (1347) wraps a def as `(do <def> [name] (vs.core/prog-h-def-meta! (var name) <meta>))`
  in a namespace whose defs carry metadata (`user-def-meta?` 1441: not a `{:vs/lang true}` namespace).
- Specials: `head-never-shadowed?` (2251) is Clojure's true special forms; `special-head-replaced?` (2285) lets a
  user macro replace a VS-special that Clojure spells as a macro (`let`, `fn`, `loop` …) when the namespace excludes
  or defines it.
- Syntax-quote: `sq-concat` (9883), `sq-expand` (9907). `&env`: `mx-env-map` (9510); `analyzer_scope.vs
  sc-local-names` skips a fn's own name (`"fnself"`).

### 3.7 Rows seen in `rows` / `err` (as read from logs this session — `boot.vs ses_row`'s callers are the authority)

`V <req> <form> <module bytes> <record> <pages> <µs> <name>` a root emitted · `K <first record> <count> <src start>
<src end> … <name>` a form's records and source span · `L <req> 0 <record> <bytes> <µs> <stage> <status>` a record
loaded (`N:held row=`, `0:ran`, `0:ran-trapped … text=`) · `E <req> <form> 2 …` an analysis error; `E <req>
<record> 5 …` a load error · `X …` fatal · `Y …` a leaf the lazy install scanned · `J` a template inlined · `T`,
`P` stage times and pages · `D <req> …` a request answered · `Q`, `R` a load's frame and its answer.

---

## 4. Box, build loop, tests

### 4.0 A fresh box (added 2026-11-17 ~2:45 AM ET, after the next session opened on one)

**The session that wrote this plan worked on U2 from 9:55 to 10:20 AM ET on its own box, then stopped** (STANDING
ORDERS 4). What it measured is in U2 below; nothing of it is built.

Nothing of §4.1 survives a new box: the repository clone, `/home/user/vsroot`, `/home/user/w` and every dev image
are per-box. The lane's tree is **`johnmn3/valuescript`, branch `claude/tender-cori-vvq56x`** (`1f4e3a31` when this
was written) — a repository of its own, not `atom.broker/vs/` (which has no `specs/macro/`). A session started
without that repository must have it attached before any of this plan can run; if the attach is refused, that is
the operator's to grant (approve the attach, or start the session with the repository selected). Do not fetch it
another way.

Commands below are [R] — written from what this box has, **not run on a fresh box**; check each as you go.

```bash
# 1. the tree, at the path the lane's tools default to, on YOUR session's branch cut from the lane's
git clone <the clone command the attach gives you> /home/user/valuescript
cd /home/user/valuescript && git fetch origin claude/tender-cori-vvq56x \
  && git checkout -B <your session's branch> FETCH_HEAD
```

```bash
# 2. the layout the toolchain names its files in (a RELATIVE link), and the scratch root
mkdir -p /home/user/vsroot /home/user/w/probes && ln -s ../valuescript /home/user/vsroot/vs
```

```bash
# 3. the tree reads clean before anything is built on it
(cd /home/user/vsroot && python3 vs/toolchain/records.py check vs/records | tail -1)   # stale 0 · doubled 0
```

```bash
# 4. eve at the pin the probes were measured on: a detached worktree of atom.broker
git -C /home/user/atom.broker fetch origin release/eve-0.9.3.2 \
  && git -C /home/user/atom.broker worktree add --detach /home/user/w/eve-rel FETCH_HEAD
git -C /home/user/w/eve-rel rev-parse --short HEAD      # 84bfc7c81 last session; a newer head moves U3's rows
```

```bash
# 5. one dev image (§4.2 step 4), then the scoreboard (§4.3) — it must read the 7 OK of §2 before any edit
```

What a fresh box builds on first use, and what that needs:

- **`term/hosts/c/vs-embed`** is gitignored; the launcher runs `term/hosts/c/build` the first time
  `VS_CLI_HOST=embed` is used. It downloads the prebuilt wasmtime 45.0.1 C API from the wasmtime GitHub release
  (sha256-checked) into `~/.cache/vs-hosts/` and compiles with `cc` — it needs that download to be reachable.
  A blocked download is an environment setting, not a lane defect: say so and stop on it.
- **`.work/`** is gitignored: `ndefn.sh` compiles its encoder and `wat-port` into `.work/kc/` on first use (a
  link's bake-cut leaves a `wat-port.wasm` it can copy; otherwise it compiles one with `bin/vs`).
- **Paths the tools assume** (override, or keep the layout): `ndefn.sh` `VS=/home/user/valuescript` ·
  `mint1.sh` `MINT_ROOT=/home/user/vsroot`, `MINT_W` · `mt.sh` `MT_VS=/home/user/vsroot/vs/bin/vs`, `MT_DIR` ·
  `sem.sh` `SEM_VS` (default: this repository's `bin/vs`), `SEM_DIR=/home/user/w/sem` · `run1.sh` has
  `/home/user/w/probes` and `/home/user/vsroot/vs/bin/vs` written in.
- **Use this repository's `bin/vs`**, not a `vs` already on PATH (that one is another tree's launcher and pair).
- `/home/user/w/clj-src` held four files of Clojure 1.12.0 (`Compiler.java`, `LispReader.java`, `RT.java`,
  `Var.java`) for reading only; `CLOJURE-MACROS.md` §1 carries what was read from them with line references.

Branch rule for the next session: develop on the branch your session names for this repository, cut from
`claude/tender-cori-vvq56x`; do not push to `claude/tender-cori-vvq56x` itself, nor to `release/vs`, `1brc` or
`main`, without the operator's word.

### 4.1 Layout (this box; recreate on a fresh one)

- `/home/user/valuescript` — the repository (standalone layout).
- `/home/user/vsroot/vs -> ../valuescript` — a RELATIVE symlink: the toolchain names its files `vs/...`. Run
  `records.py`, `mint-records`, `byform-link`, `fast-loop` from `/home/user/vsroot`.
- `/home/user/w/` — scratch: `dev<N>/` images, `eve-rel/` (a git worktree of atom.broker at
  `release/eve-0.9.3.2` @ `84bfc7c81`; eve's sources are `eve-rel/src/eve/…`), `clj-src/` (Clojure 1.12.0 sources),
  `probes/`, logs.
- Tools on PATH: wasmtime 45.0.1 (the version the panic text of U4 prints), `clojure` (JVM 1.12.0; `sem.sh ref`
  needs it), wabt (the repository pins 1.0.39; not re-printed this session).
- `.work/kc/<port>/` inside the repository: `ndefn.sh`'s scratch (the encoder preopens the repository as `/`).

### 4.2 The loop, in the order that works

```bash
# 1. kernel ports FIRST (boot.vs, program_runtime.vs, closures.vs, vars.vs, slab_io.vs): K1-encode the defns you edited
cd /home/user/valuescript
bash specs/macro/tools/ndefn.sh program_runtime vs.kernel.wasm.program-runtime <edited defn>… --control <unedited defn>…
bash specs/macro/tools/ndefn.sh boot vs.kernel.wasm.boot <edited defn>… --control <unedited defn>…
python3 -I specs/macro/tools/ndefn.py install /home/user/valuescript /home/user/valuescript/.work/kc/<port> <ns>
```

```bash
# 2. corpus files (analyzer.vs, analyzer_scope.vs, core.vs, wasm/backend.vs …): ALL edited files in ONE mint
MINT_W=/home/user/w/mintN bash specs/macro/tools/mint1.sh src/vs/analyzer.vs [more files] [--drop <ns>/<removed def>]
```

```bash
# 3. the tree must read stale 0 · doubled 0, then commit SOURCE WITH RECORDS and push
(cd /home/user/vsroot && python3 vs/toolchain/records.py check vs/records | tail -1)
```

```bash
# 4. the image (one per unit — freeze the change list first)
w=/home/user/w/devN; mkdir -p $w; cd /home/user/vsroot
python3 vs/toolchain/records.py linkstream vs/records $w/stream > $w/link.out 2>&1 \
  && BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 vs/toolchain/byform-link $w/work $w/stream >> $w/link.out 2>&1
```

Rules of the loop, each paid for:

- **Kernel records go into the tree before a corpus mint.** The mint checks the whole tree it writes; a port edited
  but not re-encoded reads stale and the mint is refused (`serial tree check failed`) [M: one mint lost].
- **Do not install `ndefn` records while a mint is running**: `mint1.sh`'s last step copies everything that differs
  from its scratch copy of the tree back over the tree.
- `ndefn.sh` controls: an edited defn's HEAD text re-encoded under the new context must equal the tree's `k1.body`;
  name two or three `--control` defns (the port's last among them). A NEW defn is allowed only appended after the
  port's last defn. Adding/removing an import, or inserting a defn anywhere else, moves the index space: use `--all`.
- **A comment edit inside a defn, or anywhere in a kernel port, makes records read stale** (the defn's span; the
  port's `module-form`) [M]. Re-encode; the body will be byte-equal.
- One heavy job at a time; every job over ~20 s is a tracked background job with one log; nothing detached.
- The emitter (`jit_wasm.vs`, `wasm/backend.vs`) and the linker (boot `lk_*`) have many frame variants: prefer a fix
  at the analyzer, the session loop, the runtime's by-name routes or the dump writer.

Measured costs on this box [M]: `mint1.sh` over `analyzer.vs` 185 s · `byform-link` under `:redef` 366 s (three
links) · `fast-loop` ~35 s · eve `flat1` whole prelude 390 s (`ae8b9e05`) / 479 s (`b3a0f9db`). `ndefn.sh` for
3–6 defns, `sem.sh vs` (12 probes) and the `mt.sh` tables each ran in a few minutes; not timed separately.

### 4.3 Tests

```bash
IMG=/home/user/w/dev14/work/byform.wasm; cd /home/user/valuescript
SEM_ENV="VS_CLI_SESSION_IMAGE=$IMG VS_CLI_HOST=embed VS_CLI_COMPILE=session" SEM_DIR=/home/user/w/semN \
  bash specs/macro/sem/sem.sh vs [probe…]            # OK / DIFF per probe against <probe>.want
```

```bash
bash specs/macro/sem/sem.sh ref <probe>               # (re)write <probe>.want from clojure -M — only for a new or edited probe
```

```bash
MT_IMG=$IMG MT_DIR=/home/user/w/mtN  bash specs/macro/tools/mt.sh                              # 53 macro bodies
MT_IMG=$IMG MT_DIR=/home/user/w/mtNv bash specs/macro/tools/mt.sh specs/macro/tools/cases-value.tsv   # 20 value reads
```

```bash
for p in s1 c4 u1 mwm1 fwd1 cc1; do bash specs/macro/tools/run1.sh $p specs/macro/probes/$p.vs 120 \
  VS_CLI_SESSION_IMAGE=$IMG VS_CLI_HOST=embed; done
```

```bash
(cd /home/user/vsroot && vs/toolchain/fast-loop $IMG /home/user/w/flN)     # the image argument is required
```

```bash
bash specs/macro/tools/run1.sh flat1w specs/macro/probes/flat1.vs 900 VS_SESSION_PRELUDE=whole \
  VS_EVE_ROOT=/home/user/w/eve-rel VS_CLI_SESSION_IMAGE=$IMG VS_CLI_HOST=embed VS_SESSION_KEEP=1 VS_EMBED_TRAP_TRACE=1
```

`SEM_ENV` forces the session route. It is needed: the launcher routes by the text `(defmacro` (§3.2), so a probe
or a repro without that text — `sem/var2.vs` (`^:macro`), `sem/alt1.vs` (`alter-meta!`), any plain def you write
to test a load — compiles on the shipped builder and tells you nothing about the image (U8). To see what a
loaded form printed or why it tripped: `VS_SESSION_KEEP=1`, then `grep -E '^(K|L|E|X) ' <kept>/rows`.

Expected, not regressions: `fwd1` rc 75 `Unable to resolve symbol: h` (Clojure refuses it too) · `mt.sh`'s `try`
row · the session's `quit` after a complete dump traps (rc 134, a bare `X 4 0 0 0`): the launcher reads success
from the `D 1` / `D 3` rows.

---

## 5. Work units, in order

Each unit: freeze its change list, one image build, the done bar is a probe line. Units U2–U4 are independent of
U1's decision and are next.

### U1 — Question A: a compile runs every top-level form (4 probes) — **settled: option 1; do not ask it again**

**Settled by the operator's standing ruling** (2026-11-16, verbatim: "These core semantics have to match."): Clojure
evaluates each top-level form once, at load; option 2 evaluates every effect twice and matches nothing Clojure
does. So option 1. This is the lane applying a ruling already given (the parent repository's rule 24) — the lane
put it to the operator as a question in three reports and in the next session's first message, which was the
mistake. Its costs (item 7 below) are measured and reported, never asked. `CLOJURE-MACROS.md` §3. Clojure has one model: load = compile and run each top-level form
in order. Here a compile loads only what defines or feeds a macro (`ses-load-now?`), then the linked program runs.

- Option 1 (the one to build): for `vs run` of a macro-bearing source **the load is the run** (one evaluation, as
  `clojure file.clj`); `vs compile` loads every form and writes the program (Clojure's AOT meaning).
- Option 2: load every form, then run the linked program too — every top-level effect twice, the first hidden.

Nothing is built yet. The work is [H throughout — a design, not a measurement]:

1. **Load every form.** `boot.vs ses_unit`: under the posture `ldn = 1` for every form, the last included (drop
   `pfi + 1 < pnf`). Keep `ses-load-now?` only if `vs compile` is to stay selective (ask). Check the `ns` form and
   `declare` first: today they are never loaded by the posture — measure what their records do when run.
2. **Fn defs must be installed, not pending.** Under `lazy` a `defn` nothing names stays pending and a value call
   through its Var trips (§3.3). Either run the posture eager (`session macros` without `lazy` — measure eve's
   whole prelude: time and pages) or give every def the read-its-name idiom. Measure both on `flat1` before choosing.
3. **Program output and the protocol share stdout.** Rows and a loaded form's `println` interleave in one stream,
   and the launcher treats any line starting `E ` as a compile error. Give rows their own channel: read
   `boot.vs ses_row` and the embedder's row printing, then either write rows to another fd under the posture or
   frame them (the `ESC _ vshost …` envelope already exists for host frames). Program output must reach the user
   unbuffered and in order; a row must never land mid-line.
4. **stdin.** The session reads its requests (`load`, `emit`, `dump`, `quit`) from fd 0; a program that reads stdin
   at top level would consume them. Requests need another route (argv or a file) before the load can be the run.
5. **Exit status and errors.** An uncaught throw at load → the launcher prints Clojure-shaped text and exits 1 AFTER
   the output already produced (that is what `arity1` and `priv1` check). `(System/exit n)` inside the session must
   become the launcher's exit code — measure what the embedder returns today.
6. **`vs run` skips link and run** for a macro-bearing source; `vs compile` still dumps and links.
7. **Cost to report before shipping**: the program now runs in the compiler image through by-name members. Time a
   compute loop both ways and give the operator the number.

Done bar: `state1`, `alt1`, `arity1`, `priv1` OK; the other eight unchanged; `mt.sh` tables unchanged; a probe
whose top-level form appends to a file shows ONE append. Depends on U2 (the image must be a whole runtime).
Size: unknown until items 1–4 are read and measured.

### U2 — the compiler image is not a whole runtime: leg imports of loaded code (`probes/cc1.vs`)

[M] on `b3a0f9db`: `(def c1 (.charCodeAt "abc" 1))` loaded at compile time →
`L … 0:ran-trapped … text=charCodeAt`; a macro calling a fn that uses the method → `E … charCodeAt`. In eve it is
3 of the 19 rows. Expected output of the probe: `CC 98 122 65`.

**Corrected 2026-11-17 ~9:55 AM ET — the hypothesis first written here was wrong.** [M] with
`tools/symtab.py` on `013a4daf`'s table (8,828 rows; kind 5 = leg: 141 rows, 127 bound):

- the leg `h.c1` IS in the table and bound — to image function 4633, `leg:host.method-call-1`, the pair's own
  dispatcher for that wire code. No leg row is missing; "127 against 475" compared a count of leg rows with a
  grep over two tables.
- **no row of any kind names `charCodeAt`** — not in the image's table, and not in the shipped core's
  (`valuescript-core.symtab`, 4,047 rows) or the shipped builder's either. A linked program does not find the
  method through a table row: THE LINK resolves the site (`h.c1` + the constant name) when it links, and the
  program-runtime ground table's line `["h.c1" "charCodeAt" "cca" 0]` (program_runtime.vs ~87487) is what it reads.
- a loaded module gets the dispatcher for every name, the dispatcher has no entry for this one, and its miss throws
  the name: the `text=charCodeAt` of the receipt.

**The root cause, measured (10:00–10:20 AM ET, image `013a4daf`):** the method dispatcher matches the method's
NAME BY LEAF IDENTITY against the template's baked leaves, and a loaded record passes a different leaf of the same
text.

- [M] `probes/cc3.vs` under `SEM_ENV`: in loaded defs `.indexOf`, `.toLowerCase`, `.startsWith` (and `cc1`'s
  `.charCodeAt`) each throw their own name; `.substring` with two arguments runs. `probes/cc2.vs` on the shipped
  builder: all of them run in a linked program (`CC2 98 122 2 el`).
- [M] the failing record's module (`VS_SESSION_KEEP=1`, `wasm-objdump -d <kept>/r0/m<record>.wasm`) calls the
  import `h.c1` with the name as `i32.const 19202176` — the same number the L row prints as the thrown
  `word=19202176`. It is a compile-heap leaf.
- [M] the image's function 4633 (`leg:host.method-call-1`; disassembled from `byform.wasm`, 195 lines) is, per
  ground name: `if name == <constant> { if recv > 0 and f815(recv) { return program/<fn>(recv, arg) } }`, falling to
  `HOST-LEG!host.method-call-1` (4618), which throws the name. The constants are 16873952 … 16888016 — the bake's
  interned names (`src/vs/toolchain/bake.vs` 637 `interned-base` 16867120; 497 `leaf-stride`; 759–773 the list).
  Every `h.c1` ground name has its arm (`cca iof incl sub1 stw slc charat edw liof hcnth nil2`): **no arm is
  missing; the comparison misses.**
- [R, not traced] a program link gives a record's leaf the baked address when the text is a baked name (boot.vs's
  notes: "each a baked leaf by text"), which is why the linked program works.
- [H] why two-argument `.substring` runs in loaded code: not determined (another emission route, or its leaf
  happens to be the baked one because the compiler's own code names it).

Fix candidates, none built — choose after reading the generator; all are consumer-side, so one record stays right
in both worlds (§3.1):

1. **The dispatcher's miss canonicalizes the name by text and dispatches again.** The arms are generated in
   `src/vs/toolchain/bake.vs` (~1498, `ground-arms`; the dispatcher bodies near 1601). A toolchain file: [H] it
   takes effect at the next image link with no mint — verify that `byform-link`'s template build runs it. The miss
   path is the only place that pays. Needs a run-time "text → baked leaf" (a binary search over the interned names:
   base, stride and count are the bake's own numbers).
2. **Every intern of a baked text answers the baked leaf**: seed the intern table with the interned names at image
   boot. Check first that the string intern can adopt a block it did not allocate (`program_runtime.vs leg!intern`
   → `pg_string_intern`).
3. Canonicalize at the session's emission (the name leaf replaced under the loader's flavor). Least preferred: it
   makes one more thing depend on the flavor, and the dump writer must still list the constant as a leaf.

The other name-first dispatchers of the image (`leg:host.method-call-0` 4632, `-2` 4634, the `h.g` / `h.n*` legs)
[H] compare the same way: disassemble one before choosing, and fix them together.

Steps: (a) read `bake.vs` 1394–1610 (how arms and the miss stub are written); (b) pick 1 or 2 by what that shows;
(c) one image; (d) the done bar: `cc1` prints `CC 98 122 65`, `cc3` loads with no `ran-trapped` row, eve's three
`charCodeAt` rows are gone, `mt.sh` and the sem scoreboard unchanged.

Steps:

1. List the image's 127 keys (the table's format is in `vs-embed.c` 276–279: `VSYMSEAL` + 44 bytes + `VSYM`; nrows
   @16, rows @20, pool @32; a row is 24 B: key offset u32, key length u16, kind u8, n u8, function index i32) and
   diff against `leg-names`. That is the full list of what loaded code cannot call — likely far more than
   `charCodeAt`.
2. Find where a link writes kind-5 rows (boot: the symbol-table writer; `bake.vs host-kernel-exports` is cited by
   the embedder's note) and what selects them; check the leg's function is exported `f<index>` in a `:redef` image.
3. Fix at the producer: a `:redef` image carries a row for every leg whose function it contains. Kernel-port edit
   → `ndefn.sh`, one image.

Done bar: `cc1` prints `CC 98 122 65`; the leg-row count is reported before and after; eve's three `charCodeAt`
rows are gone. Size: unknown until step 2 is read.

### U3 — eve's remaining 16 E rows (`flat1.vs`, whole prelude; eve `84bfc7c81`, file `src/eve/flat/chunk.cljc`)

[M] on `b3a0f9db` (rc 1 after 479 s; 1,913 `V` rows; the last is form 1915 `eve.flat.chunk/pg-map-conj`):

| form                     | def                                  | stage | message                                                    | count |
| ------------------------ | ------------------------------------ | ----- | ---------------------------------------------------------- | ----- |
| 1754                     | `eve.flat.chunk/buf`                 | 2     | `Unable to resolve symbol: IBuf in this context`           | 2     |
| 1790                     | `eve.flat.chunk/utf8-bytes`          | 2     | `vs-analyze: unsupported form ?`                           | 1     |
| 1808                     | `eve.flat.chunk/write-offsets-node!` | 2     | `unsupported form ?`                                       | 1     |
| 1813                     | `eve.flat.chunk/write-symtab!`       | 2     | `unsupported form catch`                                   | 1     |
| 1821                     | `eve.flat.chunk/pack-all`            | 2     | `unsupported form ?`                                       | 1     |
| 1890                     | `eve.flat.chunk/row-digest-of`       | 2     | `unsupported form ?`                                       | 1     |
| 1906                     | (no `V` row)                         | 2     | `unsupported form ?`                                       | 4     |
| 1912                     | `eve.flat.chunk/unpack`              | 2     | `unsupported form ?` ×2 · `Unable to resolve symbol: t` ×3 | 5     |
| records 2279, 2281, 2288 | —                                    | 5     | `charCodeAt` (U2)                                          | 3     |

Form numbers move with every unroll change; re-run and re-read them. The method: `VS_SESSION_KEEP=1`, find the `E`
row in `<kept>/rows`, the `V` row of the same form names the def, open that def in `chunk.cljc`, cut it to the
smallest file that reproduces the row under `SEM_ENV`, keep the cut in `probes/`, fix at the producer, re-run eve.

Leads, each [H]:

- `IBuf`: `chunk.cljc` 175–200 defines it under `#?@(:jank … :bb … :glj … :clj (definterface IBuf …))` — there is
  **no arm a ValueScript read takes**. That is an EVE-side gap (acceptance 3's "eve-side changes on an atom.broker
  branch off release/eve-0.9.3.2, never on it"), or the reader's feature set needs to select an existing arm. Read
  which features the VS reader presents first.
- `unsupported form ?`: the analyzer met a list whose head it could not name — after `IBuf` is unresolved, a
  method call on it or a reader-conditional splice left in call position. Several of these may fall with `IBuf`.
- `unsupported form catch`: a `catch` outside the `try` the analyzer was looking at — a macro expansion that
  rebuilds a `try`, or a `try` whose body failed first. Cut `write-symtab!`.
- `t`: locals of `unpack` unresolved — a binding form (a `let` from a macro, a destructure) that did not analyze.

Done bar: zero E rows on `flat1`; then acceptance 2's line `equal? true`.

### U4 — the wasmtime panic at the end of eve's compile

[M] `thread '<unnamed>' panicked at crates/wasmtime/src/runtime/store.rs:2556:17: assertion failed:
fault.is_none()` (wasmtime 45.0.1), after the last `V` row, on `ae8b9e05` and on `b3a0f9db`. Not diagnosed.
Take it after U3 (it may be the session's teardown trap of §4.3 meeting a pending fault, or a real fault under
memory pressure — pages were 8,049 of 32,768 at the last row). First receipt to take: does it happen with zero E
rows; does it happen before or after the `D 3` row (is `p.rec` whole).

### U5 — `(defmacro if …)` (`sem/spec1`)

[M] `E … reserved name: if is a special form; choose another name`. Clojure: the macro (or any def) may be named
after a special form; the special form wins at a call.
[R] `check-reserved-defmacro` (7628) → `check-reserved-name` (7618) refuses before the arguments are analyzed;
the def path (`vs-def-core` → `ns-add-def`) has its own check; `mx-register!` sets `mx-special-macro?` for a
special's name, and `special-head-replaced?` (2285) already excludes `head-never-shadowed?` names — so a call of
`if` would stay special. The comment above `check-reserved-name` says the runtime's reserved names are refused because "the link
and the emitter read those by their tails": a def named `ns/if` must be shown not to collide there.
Steps: let `head-never-shadowed?` names through the defmacro check; probe what the def path, the emitter and the
link do with `ns/if` (a three-line file under `SEM_ENV`, then the linked program); only then widen to `def`.
Done bar: `spec1` OK, `mt.sh` unchanged.

### U6 — a string literal beginning with a mark byte, in a loader-flavored record

[R] §3.4. Probe to write first: a fn returning `"\u0002x"`, called by a macro (so it is framed in the loader's
flavor) and by the program; Clojure's answer is the string. Fix at emission, not in the writer (the writer cannot
tell an unmarked canonical string from a name). Low priority; do not let it ride silently — it is listed in
`RESULTS.md`.

### U7 — `fast-loop`'s timing bar

[M] `resolve-in 2` took 1,133–1,267 ms on `013a4daf` (3 runs; compile part 477–525 ms) against the 1,000 ms bar;
the same case on `ae8b9e05` run right after took 1,124 ms (compile part 366 ms, one run) where it had read 834 ms
earlier in the session. The verdict is not attributable; the compile part may be slower.
Steps: alternate five runs on each image, compare the compile column of that case only. If the new image is
slower, the candidates are `redef_var`'s miss path (every Var-routed call of the image now calls `ld_sprv` →
`ld_sprn`: test the name's last byte inline before the call) and `mx-def-loads-now!` (a registry lookup per def).

### U8 — acceptance 1 without env knobs; the route's test; the image's first link

[R] The launcher takes THE SESSION route only when the source or a library of it contains the text `(defmacro`
(`macro_source`). A source that makes a macro another way — `(def ^:macro …)`, `alter-meta!`, a macro that arrives
only through a required library's `defmacro`-free code — compiles on the shipped builder and its macro call
becomes a fn call. `sem/var2.vs` and `sem/alt1.vs` are such sources: they pass (or would) only under `SEM_ENV`.
Decide the rule with U1 (if a compile loads every form, the route's test is what selects "compile by loading" at
all) and measure both probes under plain `bin/vs run`.

[R] `macro_image` keys its cache by the pair and by `git HEAD:records`: every records change means a first-use
link (366 s here; the launcher's comment measured 618 s on a 4-core box against `byform-link`'s 694 s
TWO-TIMES STOP). Re-run `bin/vs run specs/macro/probes/s1.vs` with no env on the current tree and time it.
Landing the image beside the pair (`<pair dir>/valuescript-dev.wasm`) removes the link from a user's first
compile: a landing-procedure change — the operator's.

### U9 — the prelude filter

[R] `compile_session` stages the prelude through `session_prelude_filter`; `VS_SESSION_PRELUDE=whole` is still a
switch. [M, session 2] with the filter, `flat1` links with the file's own requires missing from the dump
(`RUN-TRIP … eve.flat.chunk/pack`). Make the whole prelude the default once U3 reads zero E rows; measure the
compile time both ways.
**DONE 2026-11-18 (`95bc7a4e4`; EVE-IN-LANDING-PLAN §4 session 3, D13).** U3's condition held — eve's whole closure,
staged whole, loads `#'eve.host/defcore` with 0 E rows on the probe image `aefb473f0a82b7cc` and the landed pair
`625e97625ced596e` — and the filter's defect re-derived on both pairs with a two-form library (`unresolved callees: 3`,
`RUN-TRIP form 1 lz.lib/plus1`; whole: `D13 42 L7 2` = JVM). `session_prelude_filter` is deleted; `VS_SESSION_PRELUDE`
is no longer read. Compile time both ways: §4 session 3.

### U10 — a landing and its SPEED-GATE (acceptance 4) — the operator's word

`docs/procedure.md` §3. Until a landing, the linked program's runtime and the builder's link are `ce1145cd`'s
(§3.1). List what a landing would change for macro programs before asking for it.

### U11 — eve's `:vs` row (acceptance 3)

atom.broker `release/eve-0.9.3.2`, `test/eve/flat/host_suite.cljc` `no-suite` (line ~182): `:vs "Wave 3 (plan
§4): ValueScript does not expand eve-deftype at this pin"`. After U2–U4: remove the row on a branch **off**
`release/eve-0.9.3.2` (never on it), add whatever eve-side arms U3 showed are missing, `bb test:vs` passes.

---

## 6. Lessons that cost a build each (take the receipt first)

- **Print the state before writing the rule.** Four texts of a shape test were written against an assumed IR and
  each cost a build; two diagnostic images that printed the real root kinds ended it. The same for the Var's flag:
  the receipt (`(vs.analyzer/mx-var-flag? #'m1 :macro)` called from a loaded def → true; `mx-macro-ref` → nil)
  pointed at the keyword's representation in one step. **Loaded code can call the compiler's own functions by
  qualified name** (`vs.analyzer/…`, `vs.core/…`): use it to probe the image from inside.
- **A value crossing from boot into corpus code must be a value.** A raw `i32` index compares unequal to a boxed
  one; `nil` from the analyzer reads true in `ses_truthy`'s caller unless it is the box boot mints. Box integers
  (`runtime/runtime_box_i32`), answer identity for "unchanged".
- **`wasm/bit-and` / `wasm/bit-or` evaluate both operands.** Guard a memory read with nested `wasm/when`s.
- **Inlining hides defects.** A fn called directly from a top-level statement may be inlined from its IR and never
  run its own record; call it through another fn (or a macro's fn) to test the record.
- **A linked program's output is not the session's.** Two prints of the same line can come from two worlds with
  two answers; keep the session and read `rows`.
- **One build per unit**: write the change list, run every fast check, then link once. This session's builds:
  dev13 carried four fixes; dev14 one (found by dev13's probes — unforeseen, not a tweak).

## 7. Binding rules (the lane's and the repository's)

- Product code is `.vs` or WAT; tooling is bash or Python; **no JavaScript**. No stubs, shims or out-of-band
  stand-ins.
- Commit a source edit together with its records, never apart; commit and push per unit.
- **Never push to `release/vs`, `release/eve-0.9.3.2`, `1brc` or `main` without the operator's word.** No pull
  request unless asked. Eve-side changes go on an atom.broker branch off `release/eve-0.9.3.2`.
- Long jobs are harness-tracked background jobs with one log; nothing detached; no foreground command over ~20 s;
  no sleep loops.
- Report landings numbers-first with provenance (tree, tools, fresh-repro); times in America/New_York.
- No subagents without permission, no workflows, no large file readouts; stay on the mission.
- A defect is a measurement: re-derive at the current image before fixing; a claim that dies is banked as a
  correction.

## 8. Corrections banked this session

- "`macroexpand-1` at run time needs a landing" — false: it passes in `var1`.
- "2 of 9 when asked" — the earliest scoreboard of the probe set is 2 of 9 on `d0c716d0`, measured after the first
  two batches, not at the time of the request.
- A date one day ahead was written into three source comments; corrected in `1ee38885` (three record descriptors
  re-encoded, bodies byte-equal).
- The first analyzer mint of the unit was refused (kernel records not yet in the tree): one 3-minute mint lost.
