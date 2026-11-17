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
