# session-compile macro defects (2026-11-16)

Run each under the session compile over a `:redef` dev image
(`BYFORM_LINK_POLICY=redef toolchain/byform-link <work> <stream>`):

    VS_CLI_SESSION_IMAGE=<work>/byform.wasm VS_CLI_HOST=embed VS_CLI_COMPILE=session bin/vs run <file>

Tree: branch claude/awesome-sagan-ri6xi7 (release/vs 5815b56d2 + 698bc754). Tools: wasmtime 45.0.1, wabt 1.0.39.
Fresh directory per run.

| file                         | before the lr_publish fix (image 8fc477e7) | after (image f3dbd994)                         |
| ---------------------------- | ------------------------------------------ | ---------------------------------------------- |
| `rest_arg_macro.vs`          | `image trapped: unreachable`               | prints `u3 1` — FIXED (5b8f41cd, 1cbe0ac7)     |
| `cons_in_macro_body.vs`      | spins (killed at 15 s)                     | spins (killed at 15 s) — OPEN, not fixed       |
| `conj_list_in_macro_body.vs` | not run                                    | `image trapped: unreachable` — OPEN, not fixed |

What is known about the open one: `cons` called from code loaded for a defmacro spins — bare, `clojure.core/cons`, or
through a helper `defn` the macro calls. `list*`, `concat`, `list`, `vec`, `count` in the same position work; `cons` in
a value def's init (`(def c (count (cons 1 nil)))`) works. Cause not found. eve.host's core macros are
`(cons 'clojure.core/<name> args)`, so a program requiring eve.host spins the compile to its trap (260 s).
