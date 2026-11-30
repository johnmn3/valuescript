# Our endive build: 1.2.0 plus a per-function compile cache

`compiler-1.2.0-vs-fncache.2.jar` is endive's `compiler` module
(github.com/bytecodealliance/endive, tag `1.2.0`, commit
`9e7aee0e645c8e5bef3e5cee329f848e0062af07`) with the patch series in this directory
applied. Every other endive module (runtime, wasm, wasi, log) stays 1.2.0 from Maven
Central. hosts/jvm/deps.edn puts this jar in place of `run.endive/compiler 1.2.0` (plus
asm 9.11.1, which the Maven pom used to bring).

The patch is endive's own JIT, runner-neutral: nothing in it knows about wasmtime or
any other runner.

## What the patch adds

- `run.endive.compiler.FunctionCache` (`byte[] get(String key)`, `void put(String key, byte[] bytes)`)
  and `MachineFactoryCompiler.Builder.withFunctionCache(FunctionCache)`.
- With a function cache, the compiler builds each `FuncGroup` class from per-function
  units. A unit is a class file holding one function's methods. Its key is a SHA-256
  over:
  - the patch version (`endive-1.2.0+vs-fncache.1`);
  - the module context a function depends on: class name, type section, imports,
    table and tag types, tail-call and object-ref facts, and `call_ref` types;
  - the class layout: functions per class and the `call_indirect` bridge layout;
  - the function's index, type, method name and tail-call flag;
  - its body: locals, plus every instruction with addresses relative to the body;
  - for every function or global the body references: that function's index, type,
    method name and tail-call flag, or that global's type.
- A cached unit is copied into the group as it is. Any other unit is compiled and stored.
- Two coarser entries sit on top:
  - A group class is stored under a key over its units' keys.
  - The classes that hold no function bodies are stored as one layout bundle. These
    are the main class, `MachineCall`, the dispatch and bridge classes, and `Shaded`.
    The bundle's key covers the module context and every function's signature.

  So a module seen before is a few reads, and an edit that keeps every signature
  recompiles only the changed functions.
- endive's whole-module `Cache` stays in front. A hit loads its classes and never
  consults the function cache.
- `-Dendive.functionCache.verify=true` rebuilds everything fresh. It fails on any byte
  difference from a cached unit, group or layout bundle.

The host side is `vs.host.endive-fncache`. It is a directory cache at
`-Dvs.endive.fncache=<dir>` (or `=on` for `~/.cache/vs-hosts/endive-fn`); it is off by default until it beats stock
on every case. `off`
disables it. Writes happen on a background thread. `vs.host.endive-jit/compile-factory`
wires it under the whole-module cache for `:endive-jit`, `:endive-point` and
`:run-endive`.

## Rebuild

From `hosts/jvm`, with the JDK already used for the host. No Maven is needed: the
build is javac in process over the module's sources, against the Maven Central
runtime, wasm and asm jars.

```
clojure -M:endive-patch prepare <dir>   # clone tag 1.2.0 (checks the commit), git apply endive-patch/*.patch in order
clojure -M:endive-patch build <dir>     # javac --release 11 + a deterministic jar -> endive-patch/compiler-1.2.0-vs-fncache.2.jar
clojure -M:endive-patch check <dir>     # rebuild and compare byte for byte with the committed jar
```

The jar is reproducible: sorted entries, fixed timestamps and a fixed manifest.
`check` passes on a fresh `prepare`. Its sha256 is
`63299ab0bc9e2052a37b0955029f8e3884c4b72f00b9b3b319f7fa76a2e11a23`.

To change the patch:

1. Commit in the prepared checkout.
2. Run `git format-patch --zero-commit --no-signature --no-stat -o endive-patch 9e7aee0e`.
3. Bump the version in `vs.host.endive-patch`, `FUNCTION_CACHE_VERSION` and the jar name.
4. Run `build`.
