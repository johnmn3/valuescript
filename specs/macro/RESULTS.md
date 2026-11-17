# User macros in ValueScript — results (the macro lane, branch `claude/tender-cori-vvq56x`)

All times ET. Every row: tree (commit), tools, fresh directory per run. Tools throughout: wasmtime 45.0.1
(`/usr/local/bin/wasmtime`), the C embedder `term/hosts/c/vs-embed` built against wasmtime 45.0.1's prebuilt C API,
python3 `/usr/local/bin/python3`, bb 1.13.229 (the Clojure reference for the table).

## The base (2026-11-16 ~8:15 PM ET)

`claude/tender-cori-vvq56x` = `release/vs` 1138a72d3 + the unlanded macro fixes found on other branches:

| commit (here) | from | what |
|---|---|---|
| 0885487ea … fc63572f3 | `claude/pensive-einstein-3n121g` 85cfc483d..c9deceb26 (11 commits, VS files only) | the brave-davinci VS fixes (Double/Float without `def-nan`, session vocab), their records, kernel 3e0c1ae9, the landed pair builder ce1145cd; the cohost-vs standing lane's compile_session fixes |
| b81871169 | `lane-m/vs-session-macros` 698bc7541 | launcher: the session compile runs in `VS_CLI_SESSION_IMAGE` with `--exec-load abi` |
| 1f9b0410d | `claude/nice-keller-r7n2fz` e8cfd5ee2 | `VS_SESSION_KEEP=1` (session_done only; the two lanes' compile_session disagree on the dump renumber — this branch keeps no-renumber) |
| … | `claude/awesome-sagan-ri6xi7` 5b8f41cd1, 1cbe0ac7b, 9e33ef843 | the rest-arm join in the loader; its record; the session-macro repros |
| 027c77aef | — | eac6bb1b5's 3-line `#vs/dialect "vs"` reader hunk held back (no record; the shipped builder's mint of reader.vs diverges from the tree's builder of record on 122 records) |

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

| image | tree | result |
|---|---|---|
| 0f081aff (`:redef`, before) | 027c77aef | of the 10 run: SPIN cons, cons-vec, rest, next, seq, into · TRAP conj-list · OK conj-vec, first, concat (stopped early) |
| a0888723 (`:redef`, both fixes) | 3db0ce951 | **51/53 OK** — `try` matches by intent (bb cannot read `:default`); SPIN syntax-quote with `~@` (below) |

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

| probe | result |
|---|---|
| `lk1.vs` | `LK true true`, rc 0, 2.6 s |
| `flat1.vs`, prelude filtered (c9deceb26's default) | compiles through THE SESSION in 323 s; links with 1 unresolved callee; runs its first line (`persistent map x407 … 5207 us`) then `RUN-TRIP form 5 eve.flat.chunk/pack` — the file's own requires dropped from the prelude never reach the dump |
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

| check | result |
|---|---|
| `c4.vs` | `CJ (2 1)` (was the trap) |
| `u1.vs` | `SU (su1.main/foo 2 3)`, 2.2 s (was the spin) |
| `c1.vs` · `s1.vs` | `CJ (2 1)` · `S1 1 3 5 3` |
| the macro-body table, 53 cases (`mt.sh`, bb in `(ns mt.main)`) | **52 OK + `try`** (VS 9; bb cannot read `:default`) — syntax-quote now OK |
| `cases-value.tsv`, 20 value-read / splice cases | **19 OK**: conj / concat / rest / cons / into as values, `(map conj …)`, `(reduce conj …)`, `(apply concat …)` at 2 and 5, `mapcat rest`, `comp`, `partial`, `(apply str …)` at 5, `(let [f +] (f 1 2 3 4 5))`, splices into a list / vector / map. WRONG: `(identical? conj conj)` false — each read minted its block; fixed in the follow-up (one block a name), not yet in an image |
| `toolchain/fast-loop` | 30/30 right · T-edit max 894 ms · 0 traps -> GREEN |

## Open item 2 (the form-804 trap) — what is known

The trap's innermost frame f1048 is `tally.vs tl_chunk` (read from the template's disassembly: class by `older`,
`tl_alloc`, `<= 0` -> `unreachable`, then the four header stores), f1098 `tl_log_note`, f367 `alloc_block`: THE TALLY's
allocation log could not get a chunk — an allocation refusal, not a registry write. `alloc_block` answers the sentinel
when a page claim fails (`claim_region`: the region counter past LAST_SOUND_REGION_SLOT 2046, or `memory.grow` refused).
vs-embed's trap trace now prints `M <pages> <region counter>` to tell the two apart.
