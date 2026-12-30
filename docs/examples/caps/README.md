# docs/examples/caps — a capability grant, a refusal by name, and the lockfile

A VS program touches the outside world only through the capabilities it is **granted**. This project shows the
three parts of that, each one checked by a command below:

1. **The grant.** `src/caps/main.vs` starts under a grant of clocks, randomness and stdio, and nothing else
   (capability plan §6.1).
2. **A refusal by name.** The program then asks for `wasi:http/outgoing-handler`. The grant does not hold it, so the
   startup check (§8.2 `check-world!`) refuses it, naming the capability, and the program exits 3.
3. **The lockfile.** `bazel.vs.edn` gives the program a `:caps` budget. `build-proof` proves what the compiled
   module imports. `build-lock` writes the proven set into `bazel.lock.edn`, which is checked in, and `verify`
   holds it to the budget (D2 program gate). The jar that `build-jar` packs carries the same set as
   `META-INF/vs/caps.edn` (Wave 7).

```
docs/examples/caps/
├── deps.edn              {:paths ["src"]}
├── bazel.vs.edn          the program target //src/caps:caps.main and its :caps budget
├── caps.inferred.edn     the set the module is held to (drift rule: proven ⊆ inferred)
├── caps.modules.edn      the module the program ships: caps.wasm
├── bazel.lock.edn        the lockfile: the proven :caps, written by build-lock (do not edit by hand)
├── refused.vs            (ns caps.refused): the same grant and one definition outside it, which the compile refuses
└── src/caps/main.vs      (ns caps.main): the grant, one granted check, one refused check
```

## Run it

From the root of a fresh clone of this repository (you need `wasmtime` 45 and `unzip` on your `PATH`):

```console
$ export PATH=$PWD/bin:$PATH
$ cd docs/examples/caps
$ vs compile src/caps/main.vs -o caps.wasm
$ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 caps.wasm   # exit 3
grant: wasi:cli/exit wasi:cli/stderr wasi:cli/stdin wasi:cli/stdout wasi:cli/terminal-input wasi:cli/terminal-output wasi:cli/terminal-stderr wasi:cli/terminal-stdin wasi:cli/terminal-stdout wasi:clocks/monotonic-clock wasi:clocks/wall-clock wasi:io/streams wasi:random/insecure wasi:random/insecure-seed wasi:random/random
clock+random: granted wasi:clocks/wall-clock wasi:random/random
http: refused wasi:http/outgoing-handler (missing-grant)
```

The first line lists the grant's capabilities. The request for clocks and randomness passes. The HTTP request is
refused by name before anything runs, and the exit code is 3.

## The grant is the compile's too

The ns form declares the same grant, `^{:vs/grant {:clock :system :random :system :stdio true}}`. The compile holds
every definition of the program to it (`docs/type-system/U4-capabilities.md` §2.5), so a definition that reaches the
HTTP client is a compile error, not a run-time refusal. `refused.vs`, beside this README, is the program's ns form
with one such definition:

```clojure
(ns ^{:vs/grant {:clock :system :random :system :stdio true}} caps.refused
  (:require [vs.cap :as cap]))

(defn get-page [c req] (cap/send-request c req))
```

and `vs compile` refuses it, naming the definition, the capability, the ceiling and the path to it:

```console
$ vs compile refused.vs -o refused.wasm   # refused CAP REFUSED: caps.refused/get-page reaches wasi:http/outgoing-handler outside its ceiling (grant of caps.refused)
```

The whole line reads:

```
CAP REFUSED: caps.refused/get-page reaches wasi:http/outgoing-handler outside its ceiling (grant of caps.refused); path caps.refused/get-page -> vs.cap/send-request
```

The program as written compiles: asking `check-world!` for a capability passes data, and asking is not reaching.

## The lockfile

```console
$ vs compile ../../toolchain/build-proof.vs -o build-proof.wasm
$ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-proof.wasm --package .
...
  //src/caps:caps.main :vs proven ["wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout" "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/poll" "wasi:io/streams" "wasi:random/random"]
$ vs compile ../../toolchain/build-lock.vs -o build-lock.wasm
$ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-lock.wasm caps .
$ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-lock.wasm verify .
$ git diff --exit-code bazel.lock.edn
$ vs compile ../../toolchain/build-jar.vs -o build-jar.wasm
$ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-jar.wasm --lock bazel.lock.edn --label //src/caps:caps.main --ns caps.main -o caps.jar --leg vs caps.wasm
$ unzip -p caps.jar META-INF/vs/caps.edn
{:aggregate-world #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout" "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/poll" "wasi:io/streams" "wasi:random/random"} :analyzers {:layer1 nil :layer2 nil} :caps {:vs #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout" "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/poll" "wasi:io/streams" "wasi:random/random"}} :label "//src/caps:caps.main" :namespaces {"caps.main" {:vs {:proven #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout" "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/poll" "wasi:io/streams" "wasi:random/random"}}}} :vs/manifest 1}
```

What each step does:

- `build-proof --package .` reads the imports of `caps.wasm`, which are what the program can reach at most, and
  checks them against `caps.inferred.edn` (the drift rule). It writes `caps.proof.edn`.
- `build-lock caps .` writes the proven set into `bazel.lock.edn`.
- `build-lock verify .` holds that set to the budget in `bazel.vs.edn`. A program whose lock goes past its budget fails
  here, and the failure names the capability.
- `git diff --exit-code` shows that the lock checked into the repository is the one the tools write. If the proven set
  ever changes, this step fails until the new lock is reviewed and committed.
- The jar's `caps.edn` carries the lock's proven `:caps`.

The grant (what this run may touch) is narrower than the module's proven set (what any run of this module could reach).
The startup check enforces the grant. The lockfile records the reach.

## Proven

Every command in the two `console` blocks above is run as written, and its output checked, by
`toolchain/check-examples.vs` (see `docs/examples/README.md`).
