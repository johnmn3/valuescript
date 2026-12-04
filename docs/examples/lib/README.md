# docs/examples/lib — a library, its capability budget, and a program that uses it

`greet.core` (in `src/greet/core.vs`) is a small library. `app/main.vs` is a program that requires it.
`bazel.vs.edn` names the library as a build target with a **capability budget** (`:caps`), the set of WASI
capabilities it may use. A library that goes over its budget is a compile error (rule D2).

```
docs/examples/lib/
├── deps.edn              {:paths ["src"]}
├── bazel.vs.edn          the target //src/greet:greet.core, :kind :library, its :caps budget
├── caps.inferred.edn     the set the library is held to (drift rule: proven ⊆ inferred)
├── caps.modules.edn      the module the library ships: greet.wasm
├── src/greet/core.vs     (ns greet.core) — greeting, shout, version
└── app/main.vs           (ns app.main) — requires greet.core
```

## Build it, use it, check its budget

From the root of a fresh clone of this repository (you need `wasmtime` 45 on your `PATH`):

```console
$ export PATH=$PWD/bin:$PATH
$ cd docs/examples/lib
$ vs compile src/greet/core.vs -o greet.wasm
$ VS_CLJ_ROOTS=src vs run app/main.vs Ada
Hello, Ada!
HELLO, ADA!
greet 1.0.0
$ vs compile ../../toolchain/build-proof.vs -o build-proof.wasm
$ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-proof.wasm --package .
...
  //src/greet:greet.core :vs proven ["wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout" "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/poll" "wasi:io/streams" "wasi:random/random"]
```

What each step does:

1. `vs compile` builds the library into `greet.wasm`.
2. `vs run` builds and runs the program. `VS_CLJ_ROOTS=src` is where the compiler looks for required namespaces. The
   compiler does not read `deps.edn`; the REPL does.
3. `build-proof --package .` is the packaging check, a `.vs` tool from `toolchain/`, run the way its own usage says.
   It reads the imports of `greet.wasm` (the proven set) and checks that they fall inside `caps.inferred.edn` and
   inside the budget in `bazel.vs.edn`. It writes `caps.proof.edn` only when every check holds and exits 1, naming
   the capability, when one does not.

The VS leg has no capability tagger in this tree yet, so `caps.inferred.edn` is written by hand: it is the runtime's
import baseline, which every `vs compile` module imports. Its jar form (`META-INF/vs/caps.edn`, the proven sets from
`caps.proof.edn`) comes with Wave 7's `vs_wasm_jar`.

## Under Bazel

`bazel.vs.edn` is also the input that `rules_vs` reads. The Bazel build of this project runs on the build venue, not on
the development box. Its receipt request is `docs/release/r6/JOB-R6-BAZEL-1.md`.

## Proven

Every command in the `console` block above is run as written, and its output checked, by
`toolchain/check-examples.vs` (see `docs/examples/README.md`).
