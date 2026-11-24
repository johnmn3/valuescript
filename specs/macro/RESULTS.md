# User macros in ValueScript — results (the macro lane, branch `claude/tender-cori-vvq56x`)

All times ET. Every row: tree (commit), tools, fresh directory per run. Tools throughout: wasmtime 45.0.1
(`/usr/local/bin/wasmtime`), the C embedder `term/hosts/c/vs-embed` built against wasmtime 45.0.1's prebuilt C API,
python3 `/usr/local/bin/python3`, bb 1.13.229 (the Clojure reference for the table).

## The base (2026-11-16 ~8:15 PM ET)

`claude/tender-cori-vvq56x` = `release/vs` 1138a72d3 + the unlanded macro fixes found on other branches:

| commit (here)         | from                                                                              | what                                                                                                                                                                                              |
| --------------------- | --------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0885487ea … fc63572f3 | `claude/pensive-einstein-3n121g` 85cfc483d..c9deceb26 (11 commits, VS files only) | the brave-davinci VS fixes (Double/Float without `def-nan`, session vocab), their records, kernel 3e0c1ae9, the landed pair builder ce1145cd; the cohost-vs standing lane's compile_session fixes |
| b81871169             | `lane-m/vs-session-macros` 698bc7541                                              | launcher: the session compile runs in `VS_CLI_SESSION_IMAGE` with `--exec-load abi`                                                                                                               |
| 1f9b0410d             | `claude/nice-keller-r7n2fz` e8cfd5ee2                                             | `VS_SESSION_KEEP=1` (session_done only; the two lanes' compile_session disagree on the dump renumber — this branch keeps no-renumber)                                                             |
| …                     | `claude/awesome-sagan-ri6xi7` 5b8f41cd1, 1cbe0ac7b, 9e33ef843                     | the rest-arm join in the loader; its record; the session-macro repros                                                                                                                             |
| 027c77aef             | —                                                                                 | eac6bb1b5's 3-line `#vs/dialect "vs"` reader hunk held back (no record; the shipped builder's mint of reader.vs diverges from the tree's builder of record on 122 records)                        |

Records: `records.py check` stale 0 · doubled 0 — run through a `vs/` layout (`/home/user/vsroot/vs -> ../valuescript`):
in the standalone repo the toolchain resolves `vs/src/...` one directory too high and reads all 9,258 stale.

## The defects found and fixed

1. **3def1ed14 — boot.vs `lk_dredef`:** a loaded record's u.d<n> member asked the pair dispatcher's canonical arms
   before fn-fi (THE LINK's order for a program's call), so a bare core name the compiler's dispatcher arms kept the
   COMPILER's meaning in a macro body. Now fn-fi first.
2. **3db0ce951 — program_runtime.vs `redef_var`:** the member's Var route found
   var_or_fnval's tail cache under a bare name (`conj` → the compiler's `accconj`). A bare name fn-fi resolves now skips
   the Var route; qualified names keep it (redefinitions still reach loaded callers).
3. **309856a10 — vs-embed `VS_EMBED_TRAP_TRACE=1`:** a trap's frames, to name where it happened.

## Measured: a core fn called in a defmacro body, THE SESSION, vs bb

Each case `(defmacro m [] (let [r <expr>] (list 'quote r)))` + `(println (pr-str (m)))`, its own fresh directory,
`VS_CLI_SESSION_IMAGE=<dev image> VS_CLI_HOST=embed VS_CLI_COMPILE=session bin/vs run`, 40 s kill.

| image                           | tree      | result                                                                                                                  |
| ------------------------------- | --------- | ----------------------------------------------------------------------------------------------------------------------- |
| 0f081aff (`:redef`, before)     | 027c77aef | of the 10 run: SPIN cons, cons-vec, rest, next, seq, into · TRAP conj-list · OK conj-vec, first, concat (stopped early) |
| a0888723 (`:redef`, both fixes) | 3db0ce951 | **51/53 OK** — `try` matches by intent (bb cannot read `:default`); SPIN syntax-quote with `~@` (below)                 |

Other probes on a0888723: `rest_arg_macro.vs` `u3 1` · `cons_in_macro_body.vs` `v2 2` (was a spin) ·
`conj_list_in_macro_body.vs` `x3 3` (was a trap) · `s1.vs` `S1 1 3 5 3` in 1.9 s (no `VALUESCRIPT_PATH` /
`VS_COMPILE_WINDOW_BYTES` workaround: the launcher's `VS_CLI_SESSION_IMAGE`) · `toolchain/fast-loop`
30/30 GREEN on 0f081aff, 3f25b89b (fix 1) and a0888723 (both): loaded compiler forms unchanged.

## Open, measured

- **A core fn read as a VALUE in loaded code** answers the compiler's fn: `(let [f conj] (f (list 1) 2))` traps
  (a0888723). Syntax-quote's splice expands to `(seq (apply clojure.core/concat (list …)))` (analyzer.vs `sq-concat`),
  a value read of `concat`: `` `(foo ~@[2 3]) `` spins; the same written `(seq (concat (list 'foo) [2 3]))` answers.
  `inc`, `odd?`, `pos?`, `+` as values answer.

## Eve (2026-11-16 ~9:30 PM ET) — image a0888723, eve = atom.broker `release/eve-0.9.3.2` @ 84bfc7c81 (worktree, `VS_EVE_ROOT`)

| probe                                              | result                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| -------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `lk1.vs`                                           | `LK true true`, rc 0, 2.6 s                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| `flat1.vs`, prelude filtered (c9deceb26's default) | compiles through THE SESSION in 323 s; links with 1 unresolved callee; runs its first line (`persistent map x407 … 5207 us`) then `RUN-TRIP form 5 eve.flat.chunk/pack` — the file's own requires dropped from the prelude never reach the dump                                                                                                                                                                                                              |
| `flat1.vs`, `VS_SESSION_PRELUDE=whole` (29c115dfa) | past `eve.host/defcore` and its first invocation (`eve.host/aget`, 67 s), through form 803 `eve.host/lock-table`, then `unreachable` at form 804 (`lock-slot`, the plan's "form 749" — now 804, image pages 3137 ≈ 196 MB). Frames (VS_EMBED_TRAP_TRACE, innermost first): f1048 · f1098 · f367 · f2891 · program/kcas · f1751 · vars/vr-set · program/unrarm · f1707 · f1737 · f1739 · _start — kernel functions with no name in .names or the name section |

Next (S3): name f1048 / f1098 / f367 / f2891 (the template's assembly map), and read whether the trap is an allocation
refusal (every vars.vs / kernel `alloc_block` < 0 is `unreachable`) or a registry write.

## Session 2 (2026-11-16 ~9:30 PM ET onward) — open item 1: a core fn read as a VALUE in loaded code

Box: fresh clone at 00914f79c; the `:redef` dev image linked from the tree's records is **a0888723747c6b3b**, byte for
byte the handoff's (550 s, the first link's tool compiles included). Same tools as above.

Re-derived on a0888723 before any edit (fresh dir each): `c4.vs` `(let [f conj] (f (list 1) 2))` rc 1, trap frames
`accconj` <- `invoke/d2` <- `closures/clo-invoke2` <- `leg:utility.apply-value-2`; `u1.vs` `` `(foo ~@[2 3]) `` rc 124
(20 s kill); `c1.vs` `CJ (2 1)`; `s1.vs` `S1 1 3 5 3`.

The route, read from the loaded module (`m6.wasm` of the kept session dir, wasm2wat): the read is
`u.d1(<"conj" leaf>, <"lookup-value" leaf>)` — the member's by-name call of `lookup-value` — so `fn-fi` hands the
loaded record `prog:lookup-value`, whose answer is clo0(name): a NAME-cid closure, applied through `invoke.d<k>`, the
pair link's chain, whose arms match the name by content (leafeq) and bind the IMAGE's meaning (the compiler's `conj` =
the ground row `accconj`; its `concat` the builder's vs-cons family).

**The fix, b7ca915c + its follow-up (three kernel ports, records with them):**

- `program_runtime.vs` `fn_fi` step (0L): an override row's LOADED TWIN, the row keyed `S/L`, answers before S's own
  override row. Only the member's by-name route asks fn-fi; THE LINK's `$st_resolve` reads `S` and `S/<n>`, so an
  image's own sites and a linked program keep S. One twin exists: `prog:lookup-value/L`.
- `prog:lookup-value/L` (`ld_value`, appended after the port's last defn): a qualified name's registry value first;
  then a name the image binds as a function at some arity is THE LOADED READER'S FN VALUE BY NAME — clo1(name, name),
  one capture that is its own cid, one block a name (fnval's table, the entry beside the name's own); else
  `prog:lookup-value`. `clo_core` and `rt-clo-name` read the block as a core fn value, so `apply`'s by-name spread and
  `$calln`'s arity rule answer as in a linked program.
- `closures.vs` `clo-invoke0..3`: such a block is handed to the chain with cid 0 and the NAME in the block parameter.
- `boot.vs` `lk_clofill`: a `:redef` link writes THE CHAIN'S SERVICE ARM at the tail's head (before the row prologue):
  cid 0 -> `DIRECT/redef-<k>(a…, name)` — the loaded record's own by-name call (the Var route, fn-fi, the dispatcher).

Records: `specs/macro/tools/ndefn.sh` (onedefn.sh for several defns, an appended new defn allowed). Controls, every
edited defn: its HEAD text under the new context == the tree's `k1.body`; unedited `lk_dredef`, `lk_rowpro`,
`clo-value-invoke3`, `clo_cap_at`, `sst_canon`, `f1024`, `redef_var`, `fnval` the same (no index moved).
`records.py check`: definitions 9259 · stale 0 · doubled 0.

**Measured on the dev image f7201240ca3659f9** (tree b7ca915c; link 310 s; unresolved callees CLEAN, arm check CLEAN;
its sealed table holds the row `lookup-value/L`, a0888723's does not):

| check                                                          | result                                                                                                                                                                                                                                                                                                                                                                                 |
| -------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `c4.vs`                                                        | `CJ (2 1)` (was the trap)                                                                                                                                                                                                                                                                                                                                                              |
| `u1.vs`                                                        | `SU (su1.main/foo 2 3)`, 2.2 s (was the spin)                                                                                                                                                                                                                                                                                                                                          |
| `c1.vs` · `s1.vs`                                              | `CJ (2 1)` · `S1 1 3 5 3`                                                                                                                                                                                                                                                                                                                                                              |
| the macro-body table, 53 cases (`mt.sh`, bb in `(ns mt.main)`) | **52 OK + `try`** (VS 9; bb cannot read `:default`) — syntax-quote now OK                                                                                                                                                                                                                                                                                                              |
| `cases-value.tsv`, 20 value-read / splice cases                | **19 OK**: conj / concat / rest / cons / into as values, `(map conj …)`, `(reduce conj …)`, `(apply concat …)` at 2 and 5, `mapcat rest`, `comp`, `partial`, `(apply str …)` at 5, `(let [f +] (f 1 2 3 4 5))`, splices into a list / vector / map. WRONG: `(identical? conj conj)` false — each read minted its block; fixed in the follow-up (one block a name), not yet in an image |
| `toolchain/fast-loop`                                          | 30/30 right · T-edit max 894 ms · 0 traps -> GREEN                                                                                                                                                                                                                                                                                                                                     |

## Open item 2 — the "form-804 trap" is a write that never wins, hiding an error (session 2, ~10:10 PM ET)

Re-derived on f7201240 (tree f75a57d9): `flat1.vs`, `VS_SESSION_PRELUDE=whole`, eve 84bfc7c81 — 803 forms loaded (pages
3137), then rc 1 after 318 s: trap `unreachable`, frames f1048 <- f1098 <- f367 <- f2891 <- `program/kcas` <- f1751 <-
`vars/vr-set` <- `program/unrarm` <- f1707 <- f1737 <- `_start`, and vs-embed's new trap line **`M 32753 2048`** (pages ·
alloc.vs's region counter): every 1 MB region claimed, the memory at its 2 GiB extent. Named from the template's
disassembly against the sources: f1048 `tally.vs tl_chunk` (`tl_alloc <= 0 -> unreachable`), f1098 `tl_log_note`, f367
`alloc_block`, f2891 `k_extcid`. So: an allocation refusal, reached because a loop had spent the slab.

**Cause 1 (the hang) — 1195b4b7, `program_runtime.vs unr_add`.** The unresolved-name ledger's two VECs are registry
roots, i.e. atom values, and an atom's write compares the content image of the value it replaces with the image its slot
took at publication (`atom.vs atom_cas`, `eve.vs slot_store_root`). `unr_add` appended in place (`vjl` keeps a root with
room), so a second note onto one root changed its image under the slot, and the key's next write — `unrarm`'s re-arm —
lost its CAS for ever, each attempt noting two blocks in THE TALLY's log. A whole-file compile arms once; THE SESSION
re-arms after a form whose stage 2 failed, before its E row is written. So the session hung on a failed form whenever a
ledger had been noted twice, and the error never printed. Fix: every note is the persistent conj and its own
publication. Reproduced in three lines, `probes/fwd1.vs` (`(defn g [x] (h x))` before `h`): rc 124 at the 25 s kill on
f7201240.

**Cause 2 (the error it hid) — 3dbc297a, `boot.vs ses_unit`.** `probes/mwm1.vs`: a macro whose expansion is
`(do (defmacro …) (defmacro …))`, its call, then a defn using a written macro — eve.host's `(defcore)` and
`eve.host/lock-slot` (which calls the written `unsigned-bit-shift-right`). The written macros are registered at analysis
but THE MACROS POSTURE's load rule (`vs.analyzer/ses-load-now?`) reads the READER form: `(defcore)` is a call, so the
block is never loaded and the first use fails stage 2. Fix, boot only: a form whose analyzed root is a top-level `do` of
fn definitions (every form an IRDef whose init is an IRFn — `ses_fnblock_p`) is loaded too; a `declare`, a value def and
a block holding any other form keep the reader rule.

**Measured on the dev image 9cc3a6422cbcc01a** (tree 1195b4b7 = the ledger fix + f75a57d9's one-block-a-name; link
311 s, unresolved callees CLEAN, arm check CLEAN):

| check                                                                                                      | result                                                                                                                                                                            |
| ---------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `probes/fwd1.vs`                                                                                           | rc 1, `E 1 1 2 2 1425 3715 Unable to resolve symbol: h in this context` (was the hang; plain `vs run` of the same file: `X 2 0 1393 Unable to resolve symbol: h in this context`) |
| `probes/mwm1.vs`                                                                                           | rc 1 in 1.7 s, `E 1 3 2 15 1441 11267 macroexpand: the macro mwm1.main/unsigned-bit-shift-right is not loaded …` (was the hang) — cause 2, now named                              |
| `(identical? conj conj)` · `(let [a concat b concat] [(identical? a b) (= a b) (identical? conj concat)])` | `true` · `[true true false]`, as bb                                                                                                                                               |
| `c4.vs`                                                                                                    | `CJ (2 1)`                                                                                                                                                                        |

## S4 — THE MACRO ROUTE: plain `vs run` / `vs compile`, no environment (session 2, ~10:40 PM ET)

`scripts/vs-wasm-leg` (39f90554): `compile_windowed` asks `session_route` — the env pair as before, or `macro_source`:
the file or a library of its require chain (`lib_chain`) spells a `defmacro`. `compile_session`'s image is
`macro_image`: `VS_CLI_SESSION_IMAGE` when set; else a landed `<pair dir>/valuescript-dev.wasm`; else this box's,
`<cache>/vs-hosts/dev-image/<pair sha16>-<records tree git id>/byform.wasm`, linked there ONCE by the tree's own link
(`records.py linkstream` + `byform-link` under `:redef`, through `.work/dev-image/vs -> ../..`, the layout the toolchain
names its files in — so the standalone repository needs no hand-made `vsroot`). The program is still linked over the
shipped core by the shipped builder; the image only compiles.

**Acceptance 1 — PASS.** Tree d90b556d, wasmtime 45.0.1, fresh dir each, `VS_CLI_SESSION_IMAGE` / `VS_CLI_HOST` /
`VS_CLI_COMPILE` unset, `/home/user/valuescript/bin/vs run`:

| run                                                   | result                                                                                                                                                               |
| ----------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `s1.vs`, first on the box                             | `S1 1 3 5 3`, rc 0, **618 s** — the launcher linked the macro image itself (a9f5ca06c993c2b1; its template rebuilt, the link's other path having built the last one) |
| `s1.vs`, again                                        | `S1 1 3 5 3`, 1.9 s                                                                                                                                                  |
| `c4.vs` · `u1.vs`                                     | `CJ (2 1)` 1.5 s · `SU (su1.main/foo 2 3)` 1.6 s                                                                                                                     |
| `fwd1.vs` (no defmacro: the plain compile, unchanged) | rc 75, `X 2 0 1393 Unable to resolve symbol: h in this context`                                                                                                      |

Open on this route: (1) the first compile's link is 618 s here and `byform-link`'s TWO-TIMES STOP is 694 s (prices.tsv
`link` 347 s x 2): a slower box loses the image to the guard. (2) S1's choice stands as the plan left it: (a) land the
dev image beside the pair (`valuescript-dev.wasm` + `.symtab`: 14.4 MB + 0.45 MB a landing, one more pair link —
85 s of the 310 s measured here) — the launcher already prefers it; that is a landing-procedure change, the operator's.
(3) the cache key reads the records tree at HEAD: uncommitted record edits are not seen (a lane names its image).

## A macro that writes macros (`mwm1.vs`; eve.host's `(defcore)`) — loaded at bb6eac12, by a stopgap

The rule that loads such a form is `boot.vs ses_unit`'s `dr` (3dbc297a … bb6eac12). Four texts on four images did not
load `(defcore)` (no K / L rows after its V row; the use answered `macroexpand: the macro … is not loaded`); the fifth does:

| image               | tree                | the text                               | why it could not fire (read after the run)                                    |
| ------------------- | ------------------- | -------------------------------------- | ----------------------------------------------------------------------------- |
| cd94907d            | 39f90554            | root an IRDo of IRDefs                 | a defmacro analyzes `(do (def …) name (var name))`                            |
| 59997165 / a9f5ca06 | 4094de52 / d90b556d | the same shape, on `pnode`             | `pnode` is the analyzer's node; the IR kinds are stage 3's (`pir`)            |
| 64d66573            | fdf90279            | stage 3's roots: fn def / read / block | — (the form's six emitted records are all FORM records: two x def, read, var) |
| 4b4abffa            | 9d0b221d            | the fn def told by kind alone          | — unknown; a receipt of the roots' kinds is the next step, not a fifth text   |

| b1feda5b, 0cd042ee | (uncommitted receipts) | — | two diagnostic images printed stage 3's roots: every form is ONE root; a defmacro is NDO of 3 = [NDO of 2 = (NDEF, NCAL), NSYM, NCAL]; `(defcore)` is an NDO of two such |
| **ae8b9e05** | **bb6eac12** | the receipt's shape (`ses_fnblock_p`) | **loads**: `mwm1.vs` -> `MWM1 2`, rc 0; s1 `S1 1 3 5 3`, c4 `CJ (2 1)`, u1 `SU (su1.main/foo 2 3)` unchanged; link 311 s, unresolved callees CLEAN, arm check CLEAN |

Builds charged to this rule: 332 + 617 + 310 + 306 s for four texts written from assumptions, 310 + 309 s for the two
receipts, 311 s for the text that works. The lesson is in the commit messages: the first receipt should have come
before the first text.

**It is a stopgap.** `specs/macro/CLOJURE-MACROS.md` §2: Clojure has no rule for which forms to load — `Compiler.eval`
macroexpands the top-level form, unrolls a `do`, and compiles and runs each subform before the next. The shape test
loads the block AFTER the whole form compiled: a block whose second macro uses its first, or one that holds any other
form beside its defmacros, is still not served. The Clojure-shaped fix (unroll at the form level, in the session's
per-form loop) needs an `analyzer.vs` entry and so a compiler-file mint; put to the operator 2026-11-16 ~11:40 PM ET.

## Eve past the macro wall (session 2, ~11:55 PM ET) — acceptance 2 NOT met; the next boundary, measured

`flat1.vs`, `VS_SESSION_PRELUDE=whole`, eve = atom.broker `release/eve-0.9.3.2` @ 84bfc7c81 (`VS_EVE_ROOT`), dev image
**ae8b9e05** (tree bb6eac12), wasmtime 45.0.1, fresh dir: rc 1 after 390 s.

- **1,828 forms compiled** (V rows; the wall was form 803), pages 3025 at the last V row
  (`#'eve.flat.chunk/pg-map-conj`). `eve.host/lock-slot` and everything `(defcore)` writes are behind it.
- **15 E rows**, none a macro's:
  - stage 2 x5 `vs-analyze: unsupported form ? (the analyzer has no rule for this form yet)`;
  - stage 2 x5 `Unable to resolve symbol: buf in this context` · x1 `Unable to resolve symbol: IBuf in this context`;
  - stage 2 x1 `vs-analyze: unsupported form catch`;
  - stage 5 x3 `clo-<hash>` (`clo-a3eb723547ebe9de`, `clo-22e7428860bbd8bf`, `clo-7a6a025b1d7dc8f9`: a closure body
    the load did not find).
- then the host died: `thread '<unnamed>' panicked at crates/wasmtime/src/runtime/store.rs:2556:17: assertion failed:
  fault.is_none()` — a wasmtime panic inside vs-embed, not a trap of the image. Not diagnosed.

Not diagnosed further here; each is a unit of its own with its probe still to be cut small. `IBuf` / `buf` read like
eve's `.cljc` taking a branch VS has no arm for (the lane-m VERDICT's boundary: `eve.flat.chunk` has no VS arm, VS reads
`:clj`) — unverified; the form texts are in the kept session dir's staged prelude at those form indices.

## State at the end of session 2 (tree d8ec1a54 + this file), for whoever picks the lane up

| # | acceptance                                    | status                                                                                                                                                                 |
| - | --------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1 | `s1.vs` under plain `bin/vs run`              | **PASS** (no env; first run on a box links the macro image, 618 s here; then 1.9 s)                                                                                    |
| 2 | `flat1.vs` compiles and runs to `equal? true` | **NO** — the macro wall is passed (1,828 forms); 15 E rows and a wasmtime panic remain (above)                                                                         |
| 3 | eve's `:vs` row, `bb test:vs`                 | not attempted                                                                                                                                                          |
| 4 | no regression in the shipped pair             | nothing landed: every fix lives in kernel-port records + the launcher; the shipped pair's bytes are unchanged, its land SPEED-GATE has not been run over these records |

Regression on the final image **ae8b9e05** (tree bb6eac12, `mt.sh`, fresh dir per case): the macro-body table 52 OK of
53 + `try` (VS 9; bb cannot read `:default`); `cases-value.tsv` **20 OK of 20** (`(identical? conj conj)` true);
`toolchain/fast-loop` 30/30 right · T-edit max 834 ms · 0 traps -> GREEN.

Fixed and measured this session (each with its records, controls and receipts in its commit):
b7ca915c + f75a57d9 a core fn read as a value by a loaded record · 1195b4b7 the unresolved-name ledger's hang ·
3dbc297a … bb6eac12 the macro block's load (a stopgap) · 39f90554 THE MACRO ROUTE (the launcher) ·
vs-embed's `M <pages> <region counter>` trap line · `tools/ndefn.sh` (several kernel-port defns a pass).

Open, in the order this session would take them:

1. **The top-level unrolling, Clojure's rule** (`CLOJURE-MACROS.md` §2) in place of `ses_fnblock_p`'s shape test: an
   `analyzer.vs` entry (a compiler-file mint — check its builder equivalence first: the handoff's reader.vs note) and
   the per-form loop in `boot.vs ses_unit`. Awaiting the operator's word (asked ~11:40 PM ET).
2. The 15 E rows and the wasmtime panic above, each cut to a small probe first.
3. `VS_SESSION_PRELUDE=whole` is still a switch: the default filter drops the file's required libraries and their defs
   never reach the dump (handoff item 3). With the hang gone the filter's reason is gone too — measure the whole prelude
   as the default once item 2's E rows are zero.
   **Closed 2026-11-18** (`95bc7a4e4`): the prelude is staged whole; IMPL-PLAN.md U9.
4. The macro image's first link sits at 618 s against `byform-link`'s 694 s TWO-TIMES STOP; S1 (a) — landing the image
   beside the pair — removes the link from the user's first compile. A landing-procedure change: the operator's.
5. A landing of these records and the land's SPEED-GATE (acceptance 4), then eve's `:vs` row.
6. Not measured: a private macro used from another namespace; a macro body reading state an earlier top-level CALL
   made (Clojure runs it; a compile here does not) — `CLOJURE-MACROS.md` §2.

## Session 3 (the night of 2026-11-16, through ~1:40 AM ET 11-17) — Clojure's macro semantics, measured against JVM Clojure 1.12.0

The operator's order: macros on Vars, `&env`, syntax-quote, macros that define and name each other — "these core
semantics have to match". The measure: `specs/macro/sem/` (each probe a program `clojure -M` loads as it stands; its
output is the probe's `.want`), run through THE SESSION route. `CLOJURE-MACROS.md` §2 has the row-by-row table.

|                                                             | dev image    | tree         | probes equal to Clojure                                     |
| ----------------------------------------------------------- | ------------ | ------------ | ----------------------------------------------------------- |
| batch 1 (syntax-quote, `&env`)                              | 69c49c56     | 84a74493     | `sq1` `sq2` `env1`                                          |
| batch 2 (the Var, the top-level rule — neither yet working) | d0c716d0     | adf2ed4b     | 2 of 9: `sq1` `sq2`                                         |
| the Var, the top-level rule, a loaded form's literals       | b3a0f9db     | 0670b7fe     | 5 of 10                                                     |
| **final**                                                   | **013a4daf** | **ee676160** | **7 of 12**: `env1` `lit1` `sq1` `sq2` `top1` `var1` `var2` |

The five that differ are two questions. **A** (`state1`, `alt1`; `arity1` and `priv1` in their output before an error
that is itself equal to Clojure's): Clojure runs every top-level form while it compiles; a compile here loads only what
defines or feeds a macro. `CLOJURE-MACROS.md` §3 — the operator's decision, nothing built. **B** (`spec1`):
`(defmacro if …)` is refused as a reserved name.

What was wrong, each found by a receipt and fixed at its producer:

1. **A loaded statement's keyword was its marked STRING** (dev image d0c716d0: `(def p (keyword? :a))` loaded false; a
   Var's metadata keyed `"\u0002:macro"`), so the analyzer's `:macro` read of a macro's Var missed and every macro call
   compiled as a fn call. A form the posture loads is now emitted in the loader's flavor for its statements too
   (`boot.vs ses_unit`, 1dae7212).
2. **A fn the macro load framed carried a session address into the linked program** (dev image 69c49c56: `(defn hq [x]
   [(keyword? :lit) (pr-str :lit)])` called from a macro's fn at run time: `[false "#object[]"]`; called directly it was
   inlined, which hid it). The stream writer now names a canonical keyword / char constant as the marked leaf the link
   takes (`boot.vs pair_dump`, `lk_note`, 1dae7212). Known limit, not fixed: a STRING literal whose text begins with
   U+0002 / U+0003 / U+0004 inside such a fn is written without its 0x03 escape.
3. **The top-level splice never matched its position**: `ses_unit` passed the form index raw, `(= j i)` in the analyzer
   compared a boxed int with it, the form was spliced again each round until memory ran out (32,753 of 32,768 pages).
   Boxed (1dae7212).
4. **A call of nine or more arguments in loaded code had no route** (`println &9`): THE SPREAD BY NAME
   (`program_runtime.vs redef_var`, `leg_W1`, 1dae7212).
5. **A def that makes or unmakes a macro did not load** (`(defmacro m …) (defn m …)`, `(def ^:macro m (fn …))`):
   `mx-def-loads-now!` (0670b7fe) and the def's read of its own name (ee676160).

Corrections of this session's own statements: `macroexpand-1` at run time was said to need a landing — it passes
(`var1`). The first analyzer mint of the unit was refused because the kernel records were not yet in the tree (an
ordering mistake: one 3-minute mint lost).

Regression on **013a4daf**: the macro-body table 52 OK of 53 + `try` (as before); `cases-value.tsv` 20 of 20; `s1`
`c4` `u1` `mwm1` as before; `fwd1` the same refusal as Clojure's. `toolchain/fast-loop` on 013a4daf, three runs: 30/30 right, 0 traps, **RED on its timing bar** each time — one edit,
`resolve-in 2`, at 1267 / 1133 / 1152 ms against 1000 (compile 525 / 477 / 489 ms); the other 29 under 1000. The
same check on ae8b9e05 run right after: the same case 1124 ms, RED too (compile 366 ms) — that image read 834 ms GREEN
earlier in the session. So the bar's verdict is the box's state at ~1:35 AM ET, not this unit's; whether the case's
compile part is slower on the new image (3 samples against 1) is not separated.

Eve (`flat1.vs`, whole prelude, eve 84bfc7c81, dev image b3a0f9db): rc 1 after 479 s, **19 E rows** and the wasmtime
panic — acceptance 2 NOT met. One row cut to three lines, `probes/cc1.vs`: `(def c (.charCodeAt "abc" 1))` loaded at
compile time traps `charCodeAt` — the compiler image carries only the legs (`h.c1` …) the compiler itself uses. It is 3 of the 19;
the others (`unsupported form ?` x10, `Unable to resolve symbol: IBuf` x2 / `t` x3, `unsupported form catch` x1) are
not cut down yet.

Open, in order: question A (the operator's) · the image as a whole runtime (`cc1`) and eve's remaining E rows, each
cut to a probe first · question B · items 3–5 of the list above (the prelude filter, the image's first link, a landing
and its SPEED-GATE, eve's `:vs` row).

## Session 4 (2026-11-17, from ~10:15 AM ET) — U2, U3's first defects, U5; branch `claude/optimistic-cray-i901zo`

A fresh box. The tree at `378a5041` (+ the tip `0760a01a`) linked to **013a4daf** — byte-identical to session 3's dev14,
so the tree reproduces. eve = atom.broker `release/eve-0.9.3.2` @ **bbc78f5ff** (newer than 84bfc7c81): `flat1` on
013a4daf gave the same 19 E rows at the same form numbers, so the newer head moved nothing.

| image | sha        | carries                                      | scoreboard (sem, JVM 1.12.0)        | eve `flat1` (whole prelude)   |
| ----- | ---------- | -------------------------------------------- | ----------------------------------- | ----------------------------- |
| dev15 | `013a4daf` | the handoff's tree                           | 7 OK of 12 (+ new `di1` DIFF)       | 19 E rows + panic, 466.5 s    |
| dev16 | `4ed2e503` | `88698bd4`: U2 text arms, `definterface`, U5 | **9 OK of 13** (`di1`, `spec1` new) | —                             |
| dev17 | `ada4c932` | `f23a4033`: `splw` RUN-KEPT                  | —                                   | **4 E rows** + panic, 497.7 s |

- **U2 — done bar met** (dev16): `cc1` prints `CC 98 122 65`; a loaded `.charCodeAt` (literal and built receiver),
  `.indexOf`, `.toLowerCase`, `.substring` all `0:ran` (`/home/user/w/probes/cc4.vs`). The fix: a host leg's
  dispatcher (bake.vs `dispatcher-body`) repeats its arms comparing the name by TEXT (`leg:text-eq`,
  program_runtime.vs `leaf_text_eq`) after the identity arms, before the trap; a linked program is taken by an
  identity arm. eve's three `charCodeAt` rows are gone on dev17.
- **`definterface`** (U3's `IBuf` rows): the class `<munged ns>.Name` imported, as Clojure's expansion does.
  `sem/di1` OK; eve's two `IBuf` rows gone.
- **U5 — done bar met**: `(defmacro if …)` allowed — Clojure's true special forms are no Vars. `sem/spec1` OK.
  Measured first: the same macro in a `java.*` namespace (already free) compiled, `:special` at both call sites.
- **The splice use-after-free** (U3's `unsupported form ?` ×10, `catch` ×1, `t` ×3): a `#?@` branch's form and
  wrapper were compile data held by nothing; a spliced element's block was reused (`Unable to resolve symbol:
  rs:rq4.lib/e1` — an `$rs_key` string at its address; deterministic over two runs). `splw` holds both once
  (memory-model.md: compile data is RUN-KEPT at creation). `probes/sp1` (`lib/sp1`) prints `SP1 3 1 2 0` on dev17,
  JVM's answer; all 14 rows gone from `flat1`.
- Regression on dev16: `mt.sh` 52 OK of 53 + `try`; `cases-value.tsv` 20 of 20 — unchanged.
- **Corrections banked**: (1) "cc1 still fails on dev16" — my run-directory pick (`ls -d … | tail -1`) sorts by
  name, not time; it read dev15's run. Pick with `ls -td … | head -1`. (2) `sp1`'s expected line was first written
  from memory (`SP1 2 1 2 1`); JVM printed `SP1 3 1 2 0`, now in the probe.
- The link's price STOP (dev15, 694 s against 2 × 347): VALID at 665 s; the template was 352 s of it, 162 s of that
  compiling the toolchain programs on a cold box. The next link's template took 143 s.

**dev18** (`0531c38e`, tree `69781266`): the four rows were java.util.List's `remove(int)` / `remove(Object)` — one
name at one arity, overloaded by parameter type, in each `:vector?`/`:list?` handle's deftype. `java-merge-overloads`
(analyzer.vs) merges such a group into one spec that picks the overload at run time (a primitive-hinted param's
kind, else the Object overload); `sem/ov1` (new; JVM `SEM [:int 4] [:obj x] [[:obj :k] [:obj :k]]`) OK, `di1` OK.
**Eve `flat1`: 0 E rows** (19 → 4 → 0), 1,929 V rows, rc 1 after 511.1 s — the wasmtime panic (U4) is what is left
of acceptance 2: `assertion failed: fault.is_none()` in `wasmtime::runtime::trap::from_runtime_box`, under
`wasmtime_func_call` ← `session_main`, inside request 5 (the prelude load) after the stage row of form 1931; no
`D` row, no `p.rec`; 9,825 pages. Bisecting by prelude size next.

Two defects measured on the way, neither a macro defect, neither fixed:

- **`println` prints collections readably.** The shipped builder, no macros: `(println ["x" \a {:k "v"}] "y")` →
  `["x" \a {:k "v"}] y`; JVM 1.12.0 → `[x a {:k v}] y` (`print` and `prn` agree with JVM). A core defect; it reaches
  linked programs only through a landing. `sem/ov1` passes a symbol instead so it tests the overloads alone.
- **A V row prints some defmacros' names garbled**: `(defmacro dn "doc" [x & {:keys [k]}] …)` → `#'vasp2.lib/dn`
  (a plain `(defmacro dp [x] …)` → `#'sp2.lib/dp`; inside a `#?@` splice too). The macro expands and the program's
  answers are right (`SP2 [11 2 3]`); the row label only, as far as measured.

**Open, measured on dev17** (eve `flat1`, since closed by dev18 — kept for the record): four rows at form 1915, `Can't have 2 overloads with same arity` — the
first use of `defseqhandle` / `defmaphandle`, two macros eve defines inside a top-level `#?@(:bb … :glj … :clj
[(defmacro …)])`, whose V rows print the names garbled (`#'vaeve.flat.chunk/defseqhandle`; a plain defmacro prints
`#'cc4.main/m1`). Next: cut it to a probe like `sp1`. Then the wasmtime panic (U4), then U1.

### U4 — the wasmtime panic, found and fixed (images 195af3e3 … 6b2f7ccc, ~2:30–3:45 PM ET)

- The panic (`fault.is_none()` in `wasmtime::runtime::trap::from_runtime_box`) is wasmtime's report of an
  out-of-bounds access in the shared memory. `VS_EMBED_NO_SIGNALS=1` (new, `1fddc470`: explicit bounds checks, the
  `.cwasm` bypassed) turned it into a trap the trace names: `session → ses_unit → ses_defhead → the K1 load` of a
  wild form pointer.
- Bisected by cutting `chunk.cljc`: cut at 2712 completes (1,930 forms); cut at 4845 traps at form 1930. The
  difference is the four top-level `#?(:bb/:glj/:jank/:cljs (do …))` blocks a ValueScript read skips. In small
  libraries none of them trapped, alone or together: the defect needed the volume.
- `ses_unit` now stops a request on an element no block can be with an `E … 6/7` row and dumps its neighbours as
  `W` rows (`ae018817`, `6fd7023d`, `2592b26a`, `64688f09`). Read on eve: elements 1932–1935 of 1,966 were negated
  name strings `defn` `bytes` `&` `ns` — at the same addresses on three images. A per-unroll row (`ffaa7d6d`, removed
  again in `28715e5e`) showed no unroll put them there: they were the reader's own, one per skipped block.
- Cause: the reader's EOF / skip sentinels are a fresh class-3 block per call that nothing held; freed on the way up
  through the reader's frames and reused for a short string, their test (`skipp`) failed and the reader pushed them
  as forms. Fix (`28715e5e`): `eofs` / `skips` hold their block once (RUN-KEPT), the rule `splw` follows.
- **Correction banked**: the first fix tried — holding the session's form lists (`fba218fd`) — changed nothing (same
  row, same address); it was reverted in `64688f09`.
- **Result on dev25 (`6b2f7ccc`)**: eve `flat1` — no panic, no E row; request 5 completes (1,962 forms), then
  `D 1`, `D 2`, `D 3`; rc 134 is the session's known `quit` trap after a complete dump.

**The next boundary (acceptance 2), measured on dev25:** the LINKED program (`flat1.wasm`, the shipped builder over
the shipped core, under the stock wasmtime CLI) traps before its first output: `memory fault at wasm address
0x29600229 in linear memory of size 0x5f10000`, frames `_start → form268 → program/leg:host.var-or-fn-value → …`.
The link reported 163 unresolved callees, 149 of them `eve.flat.chunk`'s own fns (`read-value` ×20, `emit-i32le`
×14, `emit-framed!` ×10, `buf-u8` ×10, `row-handle` ×8, `utf8-bytes`, `scan!`, …), 8 `eve.encoding`, 6 `eve.core`:
fns the session compiled that the dump or the shipped link does not resolve. Not yet cut down. Under U1 (option 1)
`vs run` of a macro-bearing source runs in the session and does not take this path; `vs compile` does.

## Session 5 (2026-11-18, ~8:50–11 PM ET) — the landings

**Landed** (`byform-land`, nine files copied, `.unresolved-callees` CLEAN unchanged):

- `39fe89e4f` — builder `b284ffc7590b8ec7`, core `a707bcafee156cbc`, from `57ed8c133`: the lane's U2–U5 work, the
  closure mint in both worlds, `Class/forName` of array descriptors, Java collections as seqs (seq family), the host
  legs' text arms, the session's wide call as `(apply S <vector>)`.
- `c6d600c02` — builder `8be1be9933029d11`, from `c2c0e5ce3`: Java collections read as their items in the kernel's
  `$pitems` (every item reader: `rt-items`, `psort`, …) and in core's lazy HOFs and `keys`/`vals`.

**The core walk's coarse fallback — found by its path, after two wrong guesses (both banked as corrections):**

- Receipt on every land since the spread: `E 1482 32040 33554433 0` (reason 2: an unknown reaches the mint's cid).
- Wrong guess 1 (`d846315d1`, reverted in `05de7f68f`): the (function, param, constant) value set full. The doubled
  set gave the same receipt, its origin not the full-set marker.
- Wrong guess 2: `__vs-lit-intern` new in core code — it was already called at `backend.vs:557`.
- The path (`05de7f68f`: `$lk_vunk` prints `O`/`P` lines on a reason-2 fallback): `pm_serve → pm_ask → pcall1 →
  apply-value-1/2 → leg!not-callable → pthrow_cast → pstr1 → cv_prstr → clo-invoke1 → invoke/d1 → make-fn-value/1 →
  fnval → clo0 → clo-new`. `make-fn-value/1` was an arm of `invoke.d1` because the only `"make-fn-value"` constant of
  the corpus — `136ffc638`'s `d-emit-spread` — keyed its closure row (THE LINK's rule (3)). Fix `57ed8c133`: the text
  cut from `"make-fn-value "` (a space never occurs in a name). Walk after: `E 6670 259824 0 0`.

**The speed gate** at `57ed8c133`: first run new 9.77 s · previous 9.37 s · 1.04 → STOP. The probe's hot function
is identical up to renumbering in the two probes; the one hot callee that differs (the `.charCodeAt` host
dispatcher) shares its first 122 instructions — every identity arm — with the previous one. Re-run alone: 9.16 s ·
9.98 s · 0.92 → PASS. At `c2c0e5ce3`: 9.28 s · 8.98 s · 1.03 → PASS.

**Java collections, measured on the landed pairs** (an `ArrayList` [1 2], a `HashMap` {:a 1 :b 2}, each expression in
its own try, `/home/user/w/probes/sv/jv.vs`): on `39fe89e4f` 22 of 38 expressions walked the shim's own map or threw;
on `c6d600c02` the ArrayList reads right everywhere but `concat` and `clojure.string/join`; the HashMap's entries were
plain `[k v]` (no Map$Entry since UP1 unit 12) — fixed in the library (`87e77571e`, AbstractMap `-entries` and
MapEntry build `vs.core/rt-map-entry`; no landing). `concat`'s tail and `join` of any seqable: `core.vs` +
`program_runtime.vs` f1004, committed for the next landing. `sq` (JVM `SQ ([:a 1] [:b 2]) 2 [1 2] (2 3) {:b 2, :a 1}
3`) answers `SQ ([:a 1] [:b 2]) 2 [1 2] (2 3) {:a 1, :b 2} 3` — the map's print order is the JVM's hash order. `cn`:
`CN true false true true :cnf` = JVM.

**eve `flat1` on `39fe89e4f`** (session route, 1,341 s): `persistent map x407 (assoc! chain) 5749 us`, then NPE in
form 5 — `eve.flat.chunk/scan`'s `(filter member? counts)` / `(map … shapes)` over HashMaps (the gap above).

**Why compiled tools are slow (#6, read from the probe's code):** each `.charCodeAt` byte computes its index as an
f64, boxes it (`call 2062`, an allocation), dispatches through the host-method leg by name, and unboxes the answer.
An emitter rule for a string receiver with a numeric index (a direct kernel call on a raw i32) is the fix; not started.
