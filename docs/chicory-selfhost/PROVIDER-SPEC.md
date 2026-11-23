# Build provider — Stage 4: PROVIDER-SPEC

Lane: `spike/chicory-selfhost` (valuescript). Banked 2026-11-23. Every "§n" below without a file name is
`PROVIDER-SCOPE.md` §n.

A **build dep** is a coordinate that names source plus a build. The tool fetches the source, runs the build through a
**provider**, and materializes the declared outputs as the dep. After that, the dep is indistinguishable from a
downloaded one. Decisions are made from the scope's evidence. Anything that changes the `vs` tool's shipped deps
format is designed here, not built, and listed under Forks.

## P1 — The declaration form

A build dep is an entry in the same deps map as artifact deps, keyed by a lib name like any other. Its coordinate
carries **only `:build/*` keys at top level**. The source is an ordinary coordinate **nested** under `:build/source`:

```clojure
{:deps
 {org.clojure/data.json {:mvn/version "2.5.0"}                         ; artifact dep, unchanged
  io.github.acme/util   {:git/url "https://github.com/acme/util"
                         :git/sha "…"}                                  ; git (source) dep, unchanged
  emsdk/hello-world                                                     ; build dep
  {:build/provider :bazel
   :build/source   {:git/url "https://github.com/emscripten-core/emsdk"
                    :git/sha "a7c808831a666cc903fedb906c171a718cd97341"}
   :build/spec     {:bazel   "9.3.3"                                    ; the provider's own version pin
                    :root    "bazel"                                    ; the Bazel module inside the source
                    :targets ["//hello-world:hello-world-wasm"]
                    :flags   ["--features=wasm_standalone"]}
   :build/outputs  {:wasm {:path "hello-world-wasm/hello-world.wasm"   ; relative to the target's output files
                           :door :runner}}}}}
```

| key               | meaning                                                                                                                                                                                                                |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `:build/provider` | **required.** `:bazel` or `:chicory`. This key is the procurer's key set (`coord-type-keys :build → #{:build/provider}`), so the coordinate types as `:build` and as nothing else.                                     |
| `:build/source`   | **required.** An ordinary coordinate: `{:git/url :git/sha}` (or `:git/tag` resolved once to a sha), or `{:local/root}`. It is resolved by that procurer's own rules; for git that is the shipped resolver's fetch, §1. |
| `:build/spec`     | **required.** The provider's target spec, an EDN map; its keys are per provider (P3, P4).                                                                                                                              |
| `:build/outputs`  | **required.** Named outputs: `{<name> {:path <rel> :door <door>}}`. Only declared outputs are materialized.                                                                                                            |
| `:build/expect`   | optional. `{<name> "sha256:<hex>"}`: pins an output's content, as a lockfile pins an artifact (fork FP6).                                                                                                              |

**Why nested, and why there is no ambiguity** (§2). tools.deps types a coordinate by which procurer's keys it carries,
and throws on 0 matches ("unknown type") or 2+ ("ambiguous") (`extensions.clj:49-64`).

- A **top-level** `:git/sha` beside `:build/provider` would make a build-aware resolver throw "ambiguous". Worse, a
  resolver **without** the build procurer would read the coordinate as a plain git dep and silently materialize the
  source tree where the outputs belong.
- **Nested**, a resolver without the build procurer throws "Coord of unknown type" (loud). A resolver with it matches
  exactly one type.
- Ordinary entries are untouched: no existing coordinate carries a `:build/*` key.

**Deps map only.** The shipped `vs` resolver reads git coordinates from `ns` forms (§1). A build dep's outputs are
artifacts, not namespaces, so an `ns` form cannot declare one: a `:require` names a namespace, and no output of a build
dep is a namespace. Declaring build deps in a deps map that `vs` reads is a change to the shipped deps format (fork FP1).

## P2 — The provider protocol and the cache law

**Inputs** (all canonicalized before hashing):

1. **source identity**: for git, the full commit sha (a tag or branch is resolved to a sha once, then recorded); for
   `:local/root`, a content hash of the tree in sorted path order (cohost's rule: "mtimes lie … content is the
   identity", §3).
2. **provider identity**: provider id plus provider version. For `:bazel`: the provider implementation's version and
   the Bazel version from `:build/spec :bazel`, with the Bazel binary's sha256. For `:chicory`: the build module's
   sha256 and the runner's Endive version.
3. **spec hash**: SHA-256 of the canonical EDN of `:build/spec` (keys sorted, no whitespace variance).
4. **output spec hash**: SHA-256 of the canonical EDN of `:build/outputs`.
5. **host key** (`:bazel` only): OS and architecture of the host that ran the build (see FP5).

**The stamp**, the cache key, in the exact shape of `cohost.aot/basis-stamp` (§3):

```
stamp = sha256( "provider:" id "\nversion:" provider-version "\nspec:" spec-hash
                "\noutputs:" output-spec-hash "\nsource:" source-identity "\nhost:" host-key "\n" )
```

**Outputs**, published at `${XDG_CACHE_HOME:-~/.cache}/vs/builds/<provider>/<stamp>/`:

- **`outputs/<name>/<file>`**: content-addressed. The manifest records each file's `sha256` and size, and resolution
  verifies them on every hit.
- **`build.log`**: the provider's full output; its sha256 goes in the manifest.
- **`manifest.edn`**: `{:stamp :provider :provider-version :source :spec-hash :outputs-hash :host
  :outputs {<name> {:file :sha256 :size :door}} :log-sha256 :built-at}`. Its presence marks the artifact complete.

**The cache law:**

1. A stamp builds **at most once per cache**. Resolution looks up `<stamp>/manifest.edn` first. If it is present and
   every output's sha256 verifies, that is a **cache hit**: no source fetch, no provider run.
2. **Publication is atomic.** The build runs in `<stamp>.tmp.<pid>/`, and the directory is renamed into place only
   after every declared output exists and its sha256 is written. Concurrent resolvers of one stamp serialize on a
   `<stamp>.lock/` directory, abandoned after 30 min, as `cohost.aot/ensure!` does (§3).
3. **A failed build publishes nothing** except `<stamp>.failed/build.log`, which is not a cache entry. Resolution fails
   naming the dep, the stamp and the log path. A later resolution retries.
4. **A declared output the build did not produce is a failed build**, never a partial artifact.
5. **`:build/expect`, when given, is checked after the build and on every hit.** A mismatch fails resolution and
   names both hashes.

This is the platform's basis-keyed AOT cache applied to builds:

- the "basis" is (source, provider, spec, outputs, host), with content as identity;
- the cache is per user, never per checkout;
- the same stamp yields the same artifact, whoever asks.

## P3 — `:bazel`: host-side

**Bazel runs on the host, never inside Chicory/Endive.** It is a JVM server that forks a process per action and lays
out a real filesystem (output base, execroot, sandbox trees). A Wasm guest has neither process creation nor a
filesystem beyond the WASI calls its embedder chooses to answer (§7). So the `vs` tool drives a host Bazel the way
the shipped resolver drives a host `git` (§1).

`:build/spec` keys:

| key        | meaning                                                             |
| ---------- | ------------------------------------------------------------------- |
| `:bazel`   | required: an exact Bazel version                                    |
| `:root`    | the Bazel module directory inside the source (default `"."`)        |
| `:targets` | the labels to build                                                 |
| `:flags`   | build flags, passed verbatim (e.g. `--features=…`, `--platforms=…`) |
| `:startup` | optional startup options                                            |

The algorithm, for a build-dep entry on a cache miss:

1. Resolve `:build/source` by its own procurer. For git that is a tree at the sha, without `.git`, in the gitlibs
   cache (§1).
2. Obtain Bazel `<version>` as a pinned artifact: download it, check it against the release's `.sha256`, and cache it.
   This is what Bazelisk does, with the sha required. The binary's sha256 is part of the provider version.
3. `bazel --output_base=<stamp-work>/ob <startup…> build <flags…> <targets…>`, run in `<source>/<root>`. It uses the
   shared `--repository_cache` under the cache root, so toolchain downloads are reused across stamps. Convenience
   symlinks are suppressed (`--experimental_convenience_symlinks=ignore`) so the source tree is not written.
4. `bazel cquery --output=files <flags…> <targets…>` lists the targets' output files. Each declared output's `:path`
   is matched against them as a suffix relative to the target's package output directory. A miss is a failed build
   (P2.4).
5. Copy the matched files into `outputs/<name>/`, hash them, write the manifest, and publish atomically (P2.2).
6. `bazel --output_base=… shutdown`; the work directory is removed.

**Doors** (§6), named per output by `:door`:

- **`:sister`** (a jar): the materialized jar joins the TeaVM sister's classpath, as jzlib does (`build.sh:78,194`).
- **`:runner`** (a `.wasm`): the materialized module becomes a class-path resource of the runner under the name
  `<lib>/<output>` (e.g. `emsdk/hello-world/wasm`), compiled in by the sister's `GenResources` (SPEC D5).
- **`:file`**: the artifact's path is returned for host-side consumers.

**Limits named, not solved:**

- A host build can read host state the stamp does not capture: host compilers, environment variables, the network
  during repository fetches. The stamp covers Bazel's version, the spec and the host OS and architecture, not the
  host's toolchains.
- Bazel's own hermeticity, meaning its toolchains as repository rules, is what makes the output a function of the
  stamp. A project that uses autodetected host toolchains is not hermetic (FP5).

## P4 — `:chicory`: in-process

The build is a Wasm module, executed on the runner (Endive's interpreter) inside the program, in the shape of the
demonstrated precedent: javac compiled to Wasm by GraalVM WebImage, run on Endive, emitting valid `.class` files
(§5, `andreaTP/metacircular-java-wasm` example3/3.1).

`:build/spec` keys:

| key             | meaning                                                                                                                                                          |
| --------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `:module`       | required: the build module itself, as a coordinate. It is a dep like any other — an artifact dep or itself a build dep — and its sha256 is the provider version. |
| `:args`         | an EDN value handed to the module verbatim                                                                                                                       |
| `:memory-limit` | default 64 MiB, as Bazel's (§4)                                                                                                                                  |
| `:timeout`      | default 600 s, as Bazel's (§4)                                                                                                                                   |

**What a build module receives and returns: Bazel's `execute_wasm` ABI exactly** (§4), so modules written for Bazel's
repository rules run here unchanged:

- Exports `allocate(size: u32, align: u32) -> *u8` and `build(input_ptr: *u8, input_len: u32, output_ptr_ptr: **u8,
  output_len_ptr: *u32) -> u32`.
- **Input bytes:** one archive. Each entry is a `u32` length-prefixed path followed by a `u32` length-prefixed body, in
  sorted path order. The entries are `spec.edn` (the canonical `:build/spec` with `:args`) and `src/<path>` for every
  file of the resolved source.
- **Output bytes:** an archive in the same format, holding `out/<path>` entries and `log`.
- **Return code:** 0 means success; anything else means failure, with `log` holding the reason.
- **No imports.** The instance is built with none, as Bazel builds it (`StarlarkWasmModule.java:196-226`).

A module that, like the WebImage javac, expects file reads and writes through host calls is bound to a host whose
`read`/`write` answer **only from the input archive and into the output archive**: the archive is its whole
filesystem (fork FP7).

**What the sandbox buys over a subprocess:**

1. **No ambient authority.** The module sees exactly its input bytes. It can produce exactly its output bytes. It
   has no filesystem, network, clock, environment or process.
2. **The stamp is complete by construction.** Every input is in the archive or the spec, so the cache law (P2) is
   sound, not hoped for. A subprocess can read anything the user can.
3. **Bounded.** A memory limit and a timeout that interrupts the interpreter thread (Bazel's mechanism, §4). A
   subprocess needs OS-level limits per platform.
4. **Portable and in-process.** The same module bytes run wherever the runner runs: on the JVM, in a TeaVM image under
   Node (STATUS.md steps 2–3), and in principle in a browser or Worker. There is no `fork`/`exec`, which those hosts
   do not have, and nothing to install per platform.
5. **The tool is a pinned artifact.** The compiler is a content-addressed dep, so "which compiler built this" is part
   of the stamp, not of whatever was on the `PATH`.

**Cost, as a class.** One interpretive layer, the class STATUS.md measured: `p.wasm`'s `_start` took 7.3 s on Endive
over HotSpot and about 108 s in the TeaVM image, against 656 ms under wasmtime. Endive's build-time compiler
(example3.1) or Bazel's compile flag (§4) is the escape on hosts that have a JVM.

## P5 — What consuming code sees

**Rule: a build is a resolution-time fact, never a load-time escape hatch.**

- **What consuming code names.** Only the dep and its output names. What it receives is the materialized artifact —
  bytes or a path in the cache — exactly as for a downloaded dep. The provider, the source coordinate, the spec and
  the stamp are not visible to it.
- **What the runtime cannot do.** There is no API, flag or environment variable by which a running or loading program
  triggers, extends or re-runs a build.
- **What load-time resolution may do.** A cache **miss** at load time is an error naming the unresolved dep: run
  resolution first. Resolution happens before the program's first form loads; a load only reads the cache.

**The failure mode this prevents.** If loading could build, every start of a program would depend on:

- the network (fetching source and toolchains);
- the build host's state (compilers, environment);
- minutes of build latency.

A build failure would surface as a runtime failure in production. Two machines running the "same" program could
load different artifacts. A dep's build step — arbitrary code from its author — would execute on every machine that
merely starts the program, with that user's authority. Keeping builds at resolution confines them:

- to one step;
- under one cache law;
- keyed by a stamp;
- with a log, run once, and visible in the resolved basis before anything runs.

## P6 — The miniature (the proof this stage owes)

Gate: stage 3 complete green. Read here as the required steps 1–3, all green; step 4 was the original dispatch's
stretch (STATUS.md).

- **Project.** `emscripten-core/emsdk` @ `a7c80883`, its `bazel/` module, target `//hello-world:hello-world-wasm`,
  flag `--features=wasm_standalone` (§8). That is a real open-source Bazel build, whose CI runs the module under Bazel
  8.x and 9.x.
- **Declaration.** The P1 example above, in `spike/chicory-selfhost/provider/deps.edn`, beside an ordinary git
  coordinate.
- **Provider.** `spike/chicory-selfhost/provider/vs-build`, written in Python (tooling is bash or Python, valuescript
  `CLAUDE.md`). It implements P1's typing, P2's stamp, publication and cache law, and P3's `:bazel` algorithm. It is
  not wired into `vs` (FP1).
- **Done when:**
  1. The first resolution builds and publishes `outputs/wasm/hello-world.wasm` with its manifest and log.
  2. A second resolution is a cache hit: no fetch, no Bazel.
  3. The runner, built with that output as resource `emsdk/hello-world/wasm`, instantiates it under Node and runs its
     `_start` with the D3 WASI binding. Stdout must read `hello world!` and the exit code must be 0.

## Forks for the operator

- **FP1 — The deps map in `vs`.** The shipped `vs` resolves only `ns`-form git coordinates and refuses deps-map
  options by name (§1). Build deps need a deps map that `vs` reads (P1). Whether `vs` gains one (and whose file:
  `deps.edn`, or a `vs.edn`), or build deps resolve through cohost's tools.deps path, is the operator's call.
- **FP2 — One cache root or two.** P2 puts builds at `~/.cache/vs/builds`. cohost's law keeps sisters' AOT at
  `~/.cache/cohost/aot` (§3). Unify under one root, or keep per-tool roots.
- **FP3 — Bazel provenance.** P3 downloads a pinned Bazel by sha256 per spec. The alternative is a host Bazel on
  `PATH`, which is faster to adopt but makes the stamp's provider version a claim instead of a measurement.
- **FP4 — Where output names live for VS programs.** The `:runner` door compiles outputs into the runner image (SPEC
  D5), so adding a build dep rebuilds the image (about 20 s, STATUS.md). A runtime-loadable module store would change
  that, as a load-time door that reads only the cache (P5 still holds).
- **FP5 — Host-build hermeticity.** P3's stamp does not capture host toolchains. Requiring hermetic toolchains (refuse
  autodetected ones), or adding a host-toolchain fingerprint to the stamp, is a policy choice.
- **FP6 — `:build/expect` as default.** Lock every output's sha256 on first build (a `vs`-side lockfile, like
  `deps.lock`), or keep it opt-in.
- **FP7 — The `:chicory` ABI.** P4 adopts Bazel's pure ABI, with an archive-confined file host as the bridge for
  WebImage-style modules. Making the confined file host the primary ABI instead is a choice about which ecosystem's
  modules come first.
