# Installers: ship wasm, compile native on first run (Release R5)

WIP (2026-11-30, first commit): the survey and the design. The walkthrough, its times and receipts follow
under `docs/release/r5-runs/`.

An installer carries the app **precompiled to wasm** (its module, its capabilities and the runtime). The
native compile is the **last step before the app runs on the user's machine**: the first run compiles the
module to machine code and caches it; every later run starts from the cached native code. A changed module is
a new cache key, never a stale hit.

## Survey: what exists today (integration 0345be93d3 + R3 0a90c94d69)

| Path | What it is | Cache and key | Fit for an installer |
|---|---|---|---|
| **wasmtime's code cache** | `wasmtime run` compiles the module with Cranelift and stores the machine code | `$XDG_CACHE_HOME/wasmtime/modules/wasmtime-<engine commit>/<hash of module bytes + engine config>`; on by default in wasmtime 45.0.1 | **Chosen.** Needs only the wasmtime binary on the target. Measured on the R3 consumer: first run 1.49 s, second 0.14 s |
| `wasmtime compile` → `.cwasm` | explicit AOT, run with `--allow-precompiled` | none of its own; the leg's `vs compile --aot` writes `<out>.cwasm` beside the module, `vs src` keys `vs-src/<program>-<key>.cwasm` | Same machine code as the cache, but the caller must pick the key and spawn `wasmtime compile`: needs a launcher that starts processes (see gaps) |
| `vs-aot` (spike/chicory-selfhost/aot/vs-aot.c) | wasm → C (Endive parser + ModC emitter, Java) → `cc` → `module.so`, run by `vs-load` | `~/.cache/vs/aot/<sha256(toolchain id + module sha)>/<host>.<recipe8>/module.so` | Option. Needs Java, the pinned Endive jar and `cc` on the target |
| C embedder `vs-embed` (term/hosts/c) | the run cache's fast path (`scripts/mesh-fast`): a standing mesh entry runs with no compile | `~/.cache/vs/mesh-run/<tree>@@<program>`, keyed by the tree, program and switches | Not an installer path: its key names a VS checkout and a `.vs` source, not a shipped module |
| R4 `vs dist static|dynamic|jvm` (release/r4-dist, not on integration) | one native executable built **at build time** (vs-aot --objects + linked loader), or a JVM jar | build time | The opposite trade (native before shipping). R5 ships wasm and compiles on the target |
| `claude/fix-run-cache-key` | the native front's run-cache hand-off (vs/run-mesh keys) | per tree | Dev-loop cache, not an installer path |

## Design (minimal)

```
greet-app/                     the installer (a directory; tar it to ship)
  INSTALL.edn                  name, module sha256, engine (wasmtime 45.0.1), the run command, caps
  app/app.wasm                 the app, precompiled to wasm (`vs compile`)
  app/run.toml                 the engine flags the module needs (threads, shared memory, exceptions, stack)
  app/META-INF/vs/caps.edn     the capabilities (from the library's jar / the module's proof)
  runtime/wasmtime             the runtime
```

Run: `greet-app/runtime/wasmtime run --config greet-app/app/run.toml greet-app/app/app.wasm`.
The native code lands in the user's wasmtime cache on the first run.

## Gaps (to fill as the walkthrough lands)

- A one-word launcher (`greet-app/bin/greet`) needs either a script (not allowed: .vs only) or a native verb.
  A `.vs` tool under `vs run` is WASI and cannot start processes (the R3 limit).
