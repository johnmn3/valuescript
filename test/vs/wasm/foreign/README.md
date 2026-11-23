# A foreign compiler's module — `vs detranspile`'s fixture

`fib.c` compiled by clang 18 to wasm32, and the text `vs detranspile` reads it as (vs/docs/sourcemap.md: a module that
embeds no source reads back as wasm DSL). Data for `vs/test/vs/wasm/detranspile_foreign_test.vs`.

| file       | what                                                                                                                                                            |
| ---------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `fib.c`    | five functions — a loop, a switch (compiled to a lookup table in `.rodata`), a pointer walk, a static string and a static int (`.data`), an i64 / f64 signature |
| `fib.wasm` | `clang --target=wasm32 -O2 -nostdlib -Wl,--no-entry -Wl,--export-all -o fib.wasm fib.c` (clang 18.1, wasm-ld 18)                                                |
| `fib.wat`  | `wasm2wat --generate-names --fold-exprs fib.wasm -o fib.wat` (wabt 1.0.39) — `vs detranspile`'s own step                                                        |

Rebuild: the two commands above, in this directory.
