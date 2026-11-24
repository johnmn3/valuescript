# Polyglot fixtures — real modules from real toolchains (INTEROP-2)

Data for `vs/test/vs/wasm_polyglot_test.vs`, `wasm_polyglot_wide_test.vs` (the WIT path), `wasm_polyglot_raw_test.vs`
(the same WIT modules at W5's raw level, marshaled by hand), `wasm_recognize_test.vs` and `wasm_recognized_calls_test.vs`
(the recognition path). Every `.wasm` here is a toolchain's output, committed with its source
and the command that rebuilds it; none is written by hand.

Toolchains (installed on the work's box): rustc / cargo 1.97.0 (`wasm32-unknown-unknown`), wit-bindgen-cli 0.63.0 and
the `wit-bindgen` crate 0.47, emscripten `emcc` 6.0.12, tinygo 0.39.0 (Go 1.24.7, LLVM 19.1.2), clang 18.1.3,
wasm-tools 1.262.0, wabt 1.0.39.

## The WIT path — `shapes.wit`, three implementations

`shapes.wit` is one interface (`vs:shapes/api@0.1.0`) touching every shape the Canonical ABI lowers: strings; lists of
scalars, records, strings and chars; records (one holding a list); a variant whose cases share a joined flat slot
(`circle(f32)` / `rect(point)` → i64); an enum; flags; `option`; `result` with and without an ok payload; a tuple;
64-bit integers; every scalar in one call (`describe`, 12 core params); and a call past MAX_FLAT_PARAMS (`spill`,
17 params → one pointer).

| module                  | language                                           | built by                                                                                                   | carries                                                                          |
| ----------------------- | -------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------- |
| `rust/shapes-rust.wasm` | Rust (`src/lib.rs`)                                | `rust/build.sh` — wit-bindgen's `generate!` macro, `cargo build --release --target wasm32-unknown-unknown` | no imports; a 41-entry table + an element segment; `cabi_realloc`; `cabi_post_*` |
| `c/shapes-c.wasm`       | C (`shapes_impl.c` over `gen/`)                    | `c/build.sh` — `wit-bindgen c`, `emcc -O2 --no-entry -sSTANDALONE_WASM -sFILESYSTEM=0`                     | no imports; a 5-entry table + an element segment; `_initialize`; libc's malloc   |
| `go/shapes-go.wasm`     | Go (`gen/export_vs_shapes_api/api.go` over `gen/`) | `go/build.sh` — `wit-bindgen go`, `tinygo build -target=wasm-unknown`                                      | no imports; a 1-entry table; `_initialize`                                       |

`wit-bindgen go` targets the Go toolchain's wasip2 through `go.bytecodealliance.org/pkg` v0.4.0 (which declares go
1.27.1); `go/build.sh` fits it to tinygo in three deterministic steps it documents (the package vendored as `witpkg/`,
its runtime file replaced by `runtime_tinygo.go`, two `runtime.Pinner{}` in the generated exports respelled).

## The recognition path — `raw/`, no WIT

`raw/strings.c` (and its Rust and Go twins) — C strings in and out, a (pointer, length) buffer, a static string in
`.data`, a 64-bit result, an exported allocator — built with no WIT and no bindings generator:

| module                   | built by                                                                                                                                 | carries                                     |
| ------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------- |
| `raw/strings-clang.wasm` | `clang --target=wasm32 -O2 -nostdlib -DBUMP_ALLOC -Wl,--no-entry -Wl,--export=…` (its own bump malloc)                                   | no imports, no table; `malloc` / `free`     |
| `raw/strings-emcc.wasm`  | `emcc -O2 --no-entry -sSTANDALONE_WASM -sFILESYSTEM=0 -sEXPORTED_FUNCTIONS=_malloc,_free,_shout,_count_vowels,_sum_bytes,_greeting,_fib` | a table, `_initialize`, libc's malloc       |
| `raw/strings-rust.wasm`  | `raw/rust`: `cargo build --release --target wasm32-unknown-unknown`                                                                      | a table; `alloc` / `dealloc`                |
| `raw/strings-go.wasm`    | `raw/go`: `tinygo build -target=wasm-unknown`                                                                                            | a table; `alloc` / `dealloc`; `_initialize` |

Each `raw/strings-*.wat` is `wasm2wat --generate-names --fold-exprs` of its module — the text `vs/scripts/vs-recognize`
reads (committed so the recognition tests need no wabt). `vs/scripts/vs-recognize <module.wasm> <ns> [<out-dir> [<from>]]`
writes a module's bindings namespace and its report; `raw/regen` rewrites all four. Each bindings namespace is an input
of `wasm_recognized_calls_test.vs` (`raw/.vs-test-fixtures`), and names its module relative to `vs/test/vs/`, that
program's directory — the compile and THE LINK read a composed library's `:require-wasm` module from the requiring
program's own directory and the working directory (`vs-wasm-leg` foreign_dirs), so the suite runs from `vs/` or from
the repository that nests it alike. The five interop / polyglot tests under `vs/test/vs/` name theirs the same way
(`wasm/vectors/…`, `wasm/polyglot/…`).
