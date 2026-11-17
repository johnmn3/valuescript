# TeaVM fork (C1)

Owned fork of TeaVM for the `:clj` body. Artifact version `0.14.1-c1`.

## Base

M1's fork base is the **published TeaVM 0.14.1 jars**, not the git tag named `0.14.1`.

Re-derived 2026-11-10 on this box: git tag `0.14.1` is commit `1b7e2445` (`gradle.properties` says `0.15.0-SNAPSHOT`) and already uses the post-expression wasm model. The classlib lane measured the same split (c0-classlib.md). Byte-diff of the published sources jars against git tag `0.14.0` (`114b2dc3`, "Trying to batch publication to Maven Central"):

| sources jar | same | different |
|---|---|---|
| teavm-core 0.14.1 | 1176 | `Renderer.java` |
| teavm-classlib 0.14.1 | 1052 | `TThread.java` |
| teavm-tooling 0.14.1 | 31 | — |
| teavm-interop 0.14.1 | 29 | — |

This tree is tag `0.14.0` plus those two jar files, so core/classlib/tooling/interop sources match the jars the C0 pipeline compiles against. The two jar deltas, verbatim:

- `TThread.join`: `if (currentThread() == this || !alive)`
- `Renderer`: dynamic class init emitted as `() => <clinit>()`

## Absorbed C0 patches

Every `multi-bodied/teavm/fix/**/*.java` file is copied onto its matching path in this tree (25 files, including `Intrinsified.java`, which is new at `interop/core`). The classpath-shadow pipeline in `build.sh` is unchanged and still builds from Maven jars plus `fix/`. This tree is the source those shadows now also live in.

One line is not byte-identical. `WasmGCClassGenerator.fillHeapFieldOffsets` constructs `ObjectIntHashMap` (com.carrotsearch.hppc, the name this source tree compiles). The shadow spells `org.teavm.hppc.ObjectIntHashMap` because the published jar relocates hppc. Same constructor, two compile classpaths. Measured the same way by the classlib lane.

`multi-bodied/teavm/test/fork-absorb.sh` checks the copy is byte-identical.

## Build

```
cd multi-bodied/teavm/fork
./gradlew :core:test --tests org.teavm.model.optimization.test.BoxingValueOfInliningTest \
  :classlib:compileJava :tools:core:compileJava -Pteavm.localNodeJS=true --no-daemon
```

`BoxingValueOfInliningTest` pins the G0.5 inlining-policy delta: ADVANCED `DefaultInliningStrategy(100, 7, 300, onceUsedOnly=true)` inlines multiply-used `Long.valueOf(long)` and `Integer.valueOf(int)`, and still refuses every other multiply-used method with complexity above 1. Depth and per-method complexity thresholds still apply.

`org.gradle.jvmargs=-Xmx2g` is set in this tree. The 0.14.0 tag did not set a heap; the compile above used 2g.

`teavm.localNodeJS=true` in `gradle.properties` sets the node plugin's `download` to false. Gradle uses the Node on `PATH` and does not fetch 18.17.1.

Upstream `src/test` trees and the gradle-wrapper jars, `cldr-json.zip`, and `tzdata2026a.zip` are not in git. `multi-bodied/teavm/fetch-fork-upstream.sh` restores them from tag `0.14.0`. The tests that stay are `BoxingValueOfInliningTest`, `WasmFunctionBodyLimitTest`, and `NullRefMoveTest`.

## Smoke

`bash multi-bodied/teavm/test/fork-hello.sh` builds the module jars, compiles `test/hello/Hello.java` with `TeaVMRunner -t wasm-gc -O1` and no `-p` (classes on the JVM `-cp`), and runs `classes.wasm` on Node. The printed line is 92 characters, past the 32-byte console window.

Do not run that Hello through `tools/cli/build/libs/cli-0.14.1-c1-all.jar` alone. Measured: the shadow merge keeps only `JCLPlugin` in `META-INF/services/org.teavm.vm.spi.TeaVMPlugin`, and `TeaVMRunner` still references `org.apache.commons.cli` while the jar ships `org.teavm.apachecommons.cli`. The module jars are the classpath the smoke uses.
