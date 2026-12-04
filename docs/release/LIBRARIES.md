# Libraries: build one, publish it, depend on it (Release R3)

This page shows how to make a ValueScript library, build it into a jar that carries its proven capabilities
(`META-INF/vs/caps.edn`), publish it to a git repository, and use it from another project's `deps.edn` with a git
coordinate. Git is the package store: the published repository holds the source, the lockfile, the
capability proof and the jar, and a consumer pins a commit. There is no Clojars or Maven step.

Receipts for the fresh-checkout walkthrough below are in [`r3-runs/`](r3-runs/).

## What you need

- A checkout of this repository. Below, `$VS` is its root (the directory holding `bin/vs`).
- `wasmtime` and `git` on `PATH`. `bin/vs` needs them anyway.
- The Clojure CLI (`clojure`) for the consumer step. It is the `deps.edn` resolver: `vs` does not resolve
  `deps.edn` itself yet (see "Proposals for R1").
- Read access to the library's git repository. For a private repository, see "Private repositories".

## The commands

Library side, from an empty directory:

```sh
mkdir greet && cd greet
$VS/bin/vs run $VS/toolchain/vs-lib.vs new acme/greet acme.greet   # 1. scaffold
$VS/bin/vs compile src/acme/greet.vs -o out/vs/acme.greet.wasm     # 2. compile the namespace
$VS/bin/vs run $VS/toolchain/vs-lib.vs build                       # 3. prove, enforce budgets, lock, jar
$VS/bin/vs run $VS/toolchain/vs-lib.vs check                       # 4. the publish gate
git init -b main && git add -A && git commit -m "acme/greet 0.1.0" && git tag v0.1.0
git remote add origin https://github.com/<you>/<repo>.git
git push -u origin main v0.1.0                                     # 5. publish
git rev-parse 'v0.1.0^{commit}'                                    # the sha consumers pin
```

Consumer side, from another empty directory:

```sh
mkdir app && cd app
# deps.edn:
#   {:paths ["src"]
#    :deps {acme/greet {:git/url "https://github.com/<you>/<repo>.git"
#                       :git/tag "v0.1.0" :git/sha "<the sha>"}}}
# src/app/main.vs:
#   (ns app.main (:require [acme.greet :as g]))
#   (println (g/greeting "VS"))
clojure -Spath                                                     # 6. resolve and fetch the git dep
VS_CLJ_ROOTS="$(clojure -Spath)" $VS/bin/vs run src/app/main.vs   # 7. run against it
```

`vs-lib.vs` runs under `vs run`, which makes the working directory the program's `/`. Run every `vs-lib` verb from
the library's own directory. The first `vs run` of the tool compiles it: 378 s on the fresh-checkout walkthrough (a loaded box, and that run also
built `vs-embed` into an empty cache). After that, runs come from the run cache in about a second.

## What each step does

1. **`vs-lib new <group/name> <ns>`** writes:
   - `deps.edn` with `{:paths ["src"]}`, so a `deps.edn` git coordinate resolves to `src/`.
   - `bazel.vs.edn`: one `:library` target per namespace (`//src/acme:acme.greet`). Its `:caps {:vs #{…}}` is the
     library's capability budget.
   - `caps.inferred.edn`: the Layer-1 inferred set the proof is held to.
   - `caps.modules.edn`: where the compiled module lives (`out/vs/<ns>.wasm`).
   - `src/<ns>.vs` with a starter `greeting` function, `.gitignore` (`out/`), and an empty `out/vs/`.

   It refuses a directory that already has a `bazel.vs.edn`.
2. **`vs compile`** is the existing verb. For a library with several namespaces, compile each one, with
   `VS_LIB_ROOTS=src` so they find each other, and list each in `bazel.vs.edn` and the two `caps.*.edn` files.
3. **`vs-lib build`** is the packaging path, in one process. Nothing is written unless every check passes.
   - **Layer 1:** a library whose inferred set exceeds its budget is a compile error
     (`build-model/check-analysis-budgets!`).
   - **Layer 2, per target and leg:** prove the module's imports. Drift: proven ⊆ inferred. Re-check the
     budget: proven ⊆ budget (`build-proof/package-leg!`).
   - **Writes:**
     - `caps.proof.edn`
     - `bazel.lock.edn`, whose `:caps` is the proven sets (`build-model/lock-with-caps`)
     - `jar/<ns>.jar`, whose `META-INF/vs/caps.edn` is the lock's proven set (`build-jar/pack-jar`: a STORE zip,
       byte-identical for the same inputs)
     - `lib.edn`, holding the name, version, and each target's jar and source sha256

   It prints the jar's `caps.edn`.
4. **`vs-lib check`** is the publish gate. It checks four things:
   - the lock verifies, with `build-model/verify-lock` reading each module digest from the jar's own leg;
   - each jar's `caps.edn` `:caps` is the lock's;
   - each jar's sha256 matches `lib.edn`;
   - each source's sha256 matches `lib.edn`. A source edited after the build fails until you rebuild.
5. **Publish is a git push.** The committed files are the store: `src/`, `deps.edn`, `bazel.vs.edn`, `caps.*.edn`,
   `bazel.lock.edn`, `lib.edn` and `jar/`. `out/` is not committed, because the jar carries the module.
6. **`clojure -Spath`** resolves `deps.edn` the standard way (tools.deps / tools.gitlibs). It clones the pinned
   commit into `~/.gitlibs/libs/acme/greet/<sha>/` and prints a classpath that holds its `src/`.
7. **`VS_CLJ_ROOTS`** is one of `vs`'s library roots (colon-separated, the same shape as a classpath; jar entries
   are ignored). The consumer's `(:require [acme.greet …])` is found under the fetched `src/`.

To read the capabilities of a dependency you fetched:
`unzip -p ~/.gitlibs/libs/acme/greet/<sha>/jar/acme.greet.jar META-INF/vs/caps.edn`.

## Budgets

The budget is the target's `:caps` in `bazel.vs.edn`. To see the budget refused, remove `"wasi:random/random"`
from it and run `vs-lib build`:

```
vs-lib: REFUSED build-model: compile error: library //src/acme:acme.greet leg :vs infers wasi:random/random
outside its declared :caps budget [...] — D2: a library over budget is a hard compile error [capability wasi:random/random]
```

The exit code is 1, and `bazel.lock.edn` and the jar are left as they were. A budget wider than the proven set is
allowed, and the difference is shown as `:headroom`.

**Today the VS leg's capabilities are the runtime baseline.** Every `vs compile` module links the same runtime and
imports the same 12 capabilities, whatever the library's code does. So the proven set is those 12, and a budget
narrower than that is refused. Per-function VS capability tagging (a Layer-1 VS analyzer tagger) is not on
integration. Until it lands, `caps.inferred.edn` states the baseline, as `test/fixtures/build/mini` does.

## Private repositories

`clojure -Spath` clones with your `git`, so a private repository needs git credentials that already work on your
machine. Either:

- **SSH:** use `:git/url "git@github.com:<you>/<repo>.git"` with an SSH key that is added to your GitHub account
  (`ssh -T git@github.com` should greet you).
- **HTTPS with a token:** keep the `https://` URL and give git a credential helper. With the GitHub CLI, run
  `gh auth login`, then `gh auth setup-git`, which installs `gh auth git-credential` as the helper for
  github.com. Alternatively, use any credential helper holding a fine-grained token with *Contents: read* on the
  repository.

`vs`'s own in-source git coordinates (`^{:git/repo … :git/sha …}` on a `:require`) clone with the same `git`, so
the same setup covers them. The walkthrough in `r3-runs/` used HTTPS through the box's `gh` credential helper,
against a private repository.

## Gaps and proposals for R1 (the CLI surface)

These are proposals. R1 (eve-release) owns the verbs, and nothing here adds a `vs` verb.

- **`vs lib new|build|check|publish` as verbs.** `vs-lib.vs` is a WASI tool, and WASI cannot start processes, so
  `build` cannot run `vs compile` itself, and `publish` cannot run `git`. The native front's `vs.host` proc family
  can do both. A `vs lib build` there would be compile plus `vs-lib build`, and `vs lib publish` would be
  `vs-lib check` plus commit, tag and push.
- **`deps.edn` resolution in `vs`.** For example, `vs run` could read `:deps` git coordinates from the project's
  `deps.edn` and fetch them the way `git_prefetch` already fetches in-source coordinates, with no Clojure CLI
  needed. The `-Spath` and `-Sdeps` spellings are refused today.
- **`vs compile -o dir/x.wasm` should create `dir/`.** Today it fails with `cannot write`. That is why `vs-lib new`
  creates `out/vs/`, and why a fresh clone of a library needs `mkdir -p out/vs` before compiling.
- **Run cache (measured, no gap):** the `vs run` fast path recompiled when the dependency's source changed under the same
  `VS_CLJ_ROOTS` (2026-11-30, box). A missing root is refused by name (`Could not locate acme/greet.vs … on the
  library roots`).
- **Per-definition records for user libraries.** Here the "records" a library publishes are its lockfile, proof and
  jar. The compiler's per-definition `records/` layout is minted only inside the core build's sessions, so it is not
  produced for a user library.
