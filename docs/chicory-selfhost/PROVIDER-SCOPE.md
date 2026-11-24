# Build provider — Stage 4: PROVIDER-SCOPE

Lane: `spike/chicory-selfhost` (valuescript). Banked 2026-11-23. Stage 4 extends the `vs` tool's dependency resolution
with a **build provider**: a coordinate naming source plus a build, materialized as the dep.

This document answers from the trees what exists to build on. The decisions are in `PROVIDER-SPEC.md`.

**Gate.** Stage 4's design may begin once stage 3 step 2 is green. It went green on 2026-11-23 (STATUS.md). Step 2 ran right after
the step-1 builds that finished at 12:03:51 PM ET (Chicory 1.7.5) and 12:10:20 PM ET (Endive 1.2.0), by the build
logs' own timestamps.

## §0 Corrections carried in, re-derived

1. **Chicory is now Endive, at 1.2.0.** The dispatch said "Endive 1.0". Primary sources:
   - `github.com/bytecodealliance/endive`, tag `1.2.0` = `9e7aee0e` (2026-10-30), `README.md:26`: "Endive is a fork
     of Chicory by Dylibso, Inc.";
   - Maven Central `run/endive/runtime/maven-metadata.xml`: `<release>1.2.0`.

   This lane's artifacts use `run.endive:runtime:1.2.0` and `run.endive:wasm:1.2.0`, packages
   `run.endive.{runtime,wasm}` (STATUS.md, re-pin).
2. **Bazel embeds Chicory; Bazel is the precedent, not a consumer.** Evidence in §4: Bazel's own `MODULE.bazel` pins
   Chicory, and its repository-rule API executes Wasm through it. Chicory 1.7.5's `README.md:147` and Endive 1.2.0's
   `ADOPTERS.md:21` list "Bazel — WebAssembly execution in repo rules". Nothing in this stage runs the spike's runner
   inside Bazel, or Bazel inside the runner.

## §1 How the `vs` tool resolves dependencies today

- **The shipped resolver is ns-form, git only.** `scripts/vs-wasm-leg:1170-1243` (GIT COORDINATES):
  - What it reads: a `:require` spec whose lib symbol carries `^{:git/repo R :git/sha S}` (or `:git/tag` /
    `:git/branch`), or options `:git/repo` / `:sha` / `:tag` / `:branch`, or an `io.github.<user>.<repo>` lib.
  - The grammar lives in `scripts/cljs-ns` `gitdeps` (`:252-286`; pin precedence `:git/sha` > `:sha` > `:git/tag` >
    `:tag` > `:git/branch` > `:branch`).
  - Where it fetches: with `git` into `${VS_HOME:-~/.valuescript}/gitlibs/<name>-<sha256(repo)[0:8]>/<pin>/`, `.git`
    removed, marked `.vs-fetched`.
  - Cache rule: "a pin already there is never fetched again". The tree's `src/` (else the tree) is appended to
    `VS_GIT_ROOTS`, which `lib_roots` reads.
- **The materialized thing is source.** A git dep contributes a library root of `.vs`/`.clj*` namespaces. No coordinate
  today names a finished binary artifact.
- **The shell performs no deps-map resolution.** `-Sdeps`, `-A*`, `-X`, `-T` are refused by name: "aliases are inputs
  to the deps basis; the vs shell performs no resolution — the resolver family owns it"
  (`scripts/vs-wasm-leg:3984-3998`).
- **`deps.edn` exists, for tools.deps.** `vs/deps.edn` is a tools.deps manifest (`:deps {cohost/cohost {:git/url …
  :git/sha …}}`, plus `:cohost/vendor` source vendoring), resolved by tools.deps through cohost, not by `vs`.

## §2 How a deps map tells coordinate kinds apart (tools.deps, the model `vs` follows)

`clojure/tools.deps` @ `2a09cb86`, `src/main/clojure/clojure/tools/deps/extensions.clj:49-64`. `coord-type`
intersects a coordinate's keys with each registered procurer's key set:

| procurer | its keys                                                          |
| -------- | ----------------------------------------------------------------- |
| `:mvn`   | `#{:mvn/version}` (`extensions/maven.clj:36-38`)                  |
| `:git`   | `#{:git/url :git/sha :git/tag :sha}` (`extensions/git.clj:41-43`) |
| `:local` | `#{:local/root}` (`extensions/local.clj:27-29`)                   |

0 matches → `"Coord of unknown type"`. 2 or more → `"Coord type is ambiguous"`. A new procurer registers its own keys
(`coord-type-keys` is a multimethod, `:36-47`).

**Consequence for the declaration form:**

- A build coordinate that carried a git procurer's keys at its top level would be read as a plain git dep by any
  resolver that lacks the build procurer. That is a **silent** wrong materialization: source instead of outputs.
- If its only top-level keys are the build procurer's, a resolver without it fails **loudly** ("unknown type"), and a
  resolver with it matches exactly one type.

## §3 The platform's basis-keyed cache — the law a build cache extends

`cohost.cljc` @ `1db42b2`, `src/cohost/aot.cljc:1-161`, "the platform's compile cache". Operator's law, 2026-11-14,
as quoted there: "a sister's compiled form is a function of its BASIS … Same basis, same artifact, whoever asks — the
cache is per-user (~/.cache/cohost/aot), never per-app or per-checkout."

- **stamp** (`basis-stamp`, `:83-94`): SHA-256 over `sister`, `runtime`, `extra` (e.g. the resolved classpath), then
  every file's path and content in sorted path order ("mtimes lie … content is the identity").
- **artifact** (`artifact-dir`, `:96-100`): `<cache-root>/aot/<sister>/<stamp>/`.
- **build** (`ensure!`, `:126-161`): under a lock directory, with a 30 min abandoned-lock timeout. Published per entry
  (an entry is marked by its compiled presence), so a crashed build leaves its finished entries usable.

## §4 The precedent — Bazel executes WebAssembly in repository rules, on Chicory

- **The proposal.** `bazelbuild/bazel` discussion #25537, "Executing WebAssembly in repository rules":
  - opened 2025-03-12 for jmillikin's design `bazelbuild/proposals/designs/2025-03-07-wasm-repository-rules.md`;
  - approved 2025-05-14 ("We've decided to **approve** this proposal");
  - its MVP "uses Chicory's interpreter";
  - its stated purpose: "to avoid the need for pre-compiled native binaries".
- **Shipped.** Bazel main @ `73873c7b` (2026-11-23), `MODULE.bazel:200-203`: `com.dylibso.chicory:{compiler,log,
  runtime,wasm}:1.7.5`. `src/main/java/com/google/devtools/build/lib/bazel/repository/starlark/`:
  - **The surface.** `repository_ctx.load_wasm(path, allocate_fn='allocate', watch='auto')` and
    `execute_wasm(module, function, input, timeout=600, memory_limit=64 MiB)`. Both are gated by
    `--experimental_repository_ctx_execute_wasm` (`BuildLanguageOptions.java:866`). Compiling instead of
    interpreting is gated by `--experimental_repository_ctx_wasm_compilation` (`:875`)
    (`StarlarkBaseExternalContext.java:2325-2470`).
  - **The ABI.** `func(input_ptr, input_len, output_ptr_ptr, output_len_ptr) -> u32`, plus an exported
    `allocate(size, align) -> *u8`. The host allocates and copies the input in, allocates an 8-byte out-params struct,
    calls the function, and reads the output back (`StarlarkWasmModule.java:239-260`).
  - **The sandbox.** The instance is built with **no import values at all**, `withStart(false)`, `_initialize` called
    if exported, `ByteArrayMemory`, and memory limits from `memory_limit` (`:196-226`, `:297-322`). It runs on its own
    platform thread; a timeout interrupts it (`:170-193`).

  So a Bazel Wasm helper is a pure function, bytes in and bytes out: no filesystem, no clock, no network, no
  processes.

## §5 The precedent for a compiler as Wasm — javac on Endive, emitting `.class`

- **The article.** Foojay, "Endive 1.0 Is Here: Wasm on the JVM Ships Under the Bytecode Alliance", Andrea Peruffo,
  2026-06-29: "we compiled javac itself to Wasm via GraalVM WebImage and ran it back in Endive. It produced valid
  `.class` files."
- **The code.** `github.com/andreaTP/metacircular-java-wasm` @ `54ab19a0` (2026-06-25). `README.md` example3:
  "`javac` compiled to Wasm via WebImage, run in Endive (interpreter mode) — compiles `.java` to `.class` through
  Wasm"; example3.1 is the same with Endive's build-time compilation.
  - `example3.1/README.md`: "compiles the Java compiler (javac) to a ~36 MB Wasm module".
  - `JavacRunner` "reads `HelloWorld.java` from disk, passes it to the Wasm-compiled javac running in Endive on the
    JVM, and writes the resulting `.class` file to disk".
- **What the build module receives and returns, in that precedent.** Source bytes in and class bytes out, through
  host functions `jsbody.readFile` / `jsbody.writeFile` (`example3.1/runner/src/main/java/com/example/metacircular/JavacRunner.java:105-150`).
  The rest of that 838-line host emulates GraalVM WebImage's JS-interop surface (`extern.wrap`,
  `convert.create.js*`, `box.*` / `unbox.*`).

  So the module is not a pure function in Bazel's sense: it reaches files through named host calls the embedder
  answers.

## §6 The existing doors into VS's world

- **Jars, through the TeaVM sister.** A JVM library enters by being on the TeaVM classpath of the sister's build step:
  jzlib is fetched at `build.sh:78` and placed on `CP` at `:194` (SCOPE §1(a)). The spike's runner used the same door
  for Endive's jars (`build-runner.sh` step 3b).
- **`.wasm`, to the runner.** The runner loads modules as class-path resources (SPEC D5). In a TeaVM body that is the
  sister's compiled-in table (`GenResources` → `spike.Resources`). On a stock JVM it is the class path. Proven:
  `add.wasm` and `p.wasm` (STATUS.md steps 2–3).
- **What a `.wasm` needs from the runner to run.** Its imports. The runner binds WASI by declared type, five calls with
  behavior (SPEC D3). A module that imports anything else is refused at instantiation, by name (`Instance.java`:
  "unknown import"). A Bazel-style pure module imports nothing and needs nothing.

## §7 Why Bazel never runs inside Chicory/Endive

Bazel is a JVM server that forks processes for its actions (compilers, linkers, test runners) and lays out a real
filesystem (output base, execroot, sandbox symlink trees). A Wasm guest on this runner has neither: no process
creation, and no filesystem beyond the WASI calls the embedder chooses to answer (SPEC D3/F5). So the `:bazel`
provider drives a **host** Bazel, as the shipped resolver drives a host `git` (§1). Bazel then uses Chicory itself
inside its repository rules (§4).

## §8 Measured for the miniature

- **Host Bazel.** 9.3.3 from `github.com/bazelbuild/bazel/releases/download/9.3.3/bazel-9.3.3-linux-x86_64`, sha256
  `24f30faa845410547a4fdeaa8d083e2eb9e95438b996ca76a0102ff8ef171334`, matching the published `.sha256`.
  The Bazel Central Registry answers 200 from this box.
- **Project.** `emscripten-core/emsdk` @ `a7c80883` (2026-11-21), its `bazel/` module (`module(name = "emsdk",
  version = "7.0.1")`). Its CI tests that module under Bazel `8.x` and `9.x` (`.circleci/config.yml:379-381`).
  - The target: `//hello-world:hello-world-wasm` = `wasm_cc_binary(cc_target = ":hello-world")` over a C++
    `std::cout << "hello world!"` (`bazel/hello-world/BUILD`, `hello-world.cc`).
  - `wasm_cc_binary`'s transition starts from the command line's own `features` and `linkopt` and appends to them
    (`bazel/emscripten_toolchain/wasm_cc_binary.bzl:7-8`). So `--features=wasm_standalone` given by the provider
    selects Emscripten's standalone (WASI-imports) output (`:26-28`) without editing the project.
- **Disk.** 57 GB free on this box.

## §9 What depends on the spike's runner, and what does not

| part                                                             | depends on the runner?                                                                                                                                               |
| ---------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| declaration form (§1, §2)                                        | no                                                                                                                                                                   |
| provider protocol and cache law (§3)                             | no                                                                                                                                                                   |
| `:bazel` provider (§4, §7)                                       | no — it runs on the host                                                                                                                                             |
| `.wasm` outputs consumed by a VS program through the runner (§6) | yes — green today (steps 2–3)                                                                                                                                        |
| `:chicory` provider (a build module executed on the runner)      | yes — the runner exists and runs WASI modules (steps 2–3). A WebImage-style module also needs its host-interop surface ported (§5; the same class of work as step 4) |

The spike did not kill the self-host path: steps 1–3 are green. So no part of the provider design died with it.
