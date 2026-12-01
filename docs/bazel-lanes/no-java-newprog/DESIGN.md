# A never-seen program still needs java (ModC): routing it through Track B, or the exact blocker

Lane `bazel-grok/compiled-hosts-no-java-newprog` (compiled-hosts), cut from main `756ea9355250b4f4f73d3d0f9091dce6c3bd06a4`
(Track B + front-store landing; `git ls-remote origin refs/heads/main` at 10:10 PM ET Nov 30 gave the same sha).
Coordinator order, 9:57 PM ET: make the first `vs run` / `vs -e` of a NEW program on a no-JDK box reach native without
java, through Track B's TeaVM slice (`spike/endive-jit-teavm`), or say exactly what blocks it. No second compiler.

## 1. How a new program reaches native today (file:line at 756ea93552)

1. `bin/vs` execs the native front (`spike/chicory-selfhost/aot/out/vs`, bin/vs:29), which runs `src/vs/main/front.wasm`.
   With the front-store objects in `VS_AOT_STORE`, the front, builder, core and tools are fetched: no java (front-store
   MANIFEST, docs/release/front-store/MANIFEST-linux-x86_64.md:32–44).
2. The program is compiled and linked to one wasm module (`compile-here`, src/vs/main/build.vs:1848), then validated by
   the native engine: `validate-module` (build.vs:1882) → `aot-build` (build.vs:163) → `vs-aot --build <m>`
   (build.vs:172). A non-zero exit becomes `the native engine's build exited N` (build.vs:1900).
3. `vs-aot --build` (spike/chicory-selfhost/aot/vs-aot.c:1100) looks for, cheapest first (vs-aot.c:33–39):
   `<key>/<host>.<recipe>/module.so` → `<key>/c/BUILD` (universal C, compiled by cc) → **emit**.
4. Emit (vs-aot.c:476–525) is Java twice:
   - vs-aot.c:491–498 — `javac -cp <endive jar> -d … emit-c/spike/modc/ModC.java <Encoding patch>` (once per source);
   - vs-aot.c:508–515 — `java -Xss64m -Xmx… -cp <classes>:<jar> spike.modc.ModC <m.wasm> <out>/module.c --split …`.
   ModC = Endive's wasm parser (the pinned `run.endive` jar) + the C emitter. The interpreter tier's IR (`--ir`, ModI,
   vs-aot.c:653–690) is Java the same way. So a module whose key is in no store has no JVM-free route to native.
5. Nothing in vs-aot.c, src/vs/main/*.vs, bin/vs or scripts/vs-wasm-leg names ejt, TeaVM or the slice
   (`rg -n "ejt|teavm|TeaVM|slice"` over them: no hook).

## 2. Re-derived failure on 756ea93552 (10:12 PM ET, box, load ~20)

Engine built with the JDK (`cc -o out/build build.c && out/build`, as for the front-store gate). Then a PATH with every
program except the JDK's (`command -v java javac` → none), JAVA/JAVAC/JAVA_HOME unset, HOME, XDG_CACHE_HOME, TMPDIR and
VS_AOT_CACHE fresh, VS_AOT_STORE = the front-store store (8 objects):

    env -u JAVA -u JAVAC -u JAVA_HOME PATH=<nojava-bin> HOME=<g>/home XDG_CACHE_HOME=<g>/xdg TMPDIR=<g>/tmp \
      VS_AOT_CACHE=<g>/aot VS_AOT_STORE=<store> bin/vs -e "(* 6 7)"

- rc **66**, 93,514 ms, no stdout.
- stderr: `vs: the front is the committed seed … (its sources unchanged)` / `vs-aot: fetched module bc20026142a1 (key
  f43982e3ac1c) from store` / the link receipts / `vs: compile: the linked module does not validate: function[?]: the
  native engine's build exited 72`.
- `<aot>/57774ad9467ff452….failed/build.log`: `vs-aot: javac of …/emit-c/spike/modc/ModC.java failed` (vs-aot.c:498).
  The same key (57774ad9…) as the front-store finding: the program's linked module is byte-stable across caches.
- Had the ModC classes been present, the next step is the `java … spike.modc.ModC` spawn at vs-aot.c:515, also absent.

## 3. Track B on this tip: what the slice is, and why it cannot take this step

- **Its input is a JVM class file.** `ejt-slice <class-file> <method> <descriptor> --slice <slice.wasm> …`
  (spike/endive-jit-teavm/launch/ejt-slice.vs:7, :154); `MethodSlice <class-file> <method> <descriptor> <out.wasm>`
  (docs/bazel-lanes/endive-jit-teavm/DESIGN.md:200). Those classes are Endive's per-function JVM classes, made by
  Endive's compiler **on the JVM, at bundle time** (DESIGN.md:483; and :530 "Endive's compiler (JVM classes, about 200
  reflection sites) is not in wasm, so class generation is still JVM at bundle time").
- **Its scope is one method.** A call leaving the class is refused (DESIGN.md:205–206); objects beyond endive's
  Memory/Instance model are out of the subset (§7.5). ModC (3,600 lines over 4 classes, collections, strings, NIO
  files) and Endive's parser are not slice-able units.
- **Its output is wasm, not native.** `ejt-link` writes units back into the program's wasm module (DESIGN.md:486–494);
  that module then takes the same `vs-aot --build` → ModC path to native (DESIGN.md:513: "vs-aot's first run of each
  module includes its native build").

So the slice neither replaces ModC (wasm → C) nor runs without a JVM-made input. Routing the first build of a new
program "through the slice" is not possible as the slice stands. Exact blocker: **vs-aot.c:491–515 has no JVM-free
wasm → C (or wasm → IR) translator; the TeaVM slice (MethodSlice/ejt-slice) compiles JVM methods to wasm and needs
Endive's JVM output as input.**

## 4. The route Track B's pieces do open (same ModC, no second compiler)

Track B's driver `spike/endive-jit-teavm/driver/ejt/Build.java` (`ejt.Build <mainClass> <outDir> <wasm|c> [opt]
[cp…]`, Build.java:13–14) runs upstream TeaVM 0.14.1's C target over any Java main, with Track B's
`teavm-patches/` (class-loader resources, **C file system**, class literals, GC). The chicory spike already compiled
Endive itself through TeaVM's C backend (docs/chicory-selfhost/STATUS.md:2041–2074). The candidate:

1. On a JDK machine, once per ModC source + Endive pin: `ejt.Build spike.modc.ModC <out> c` → `all.c` (TeaVM's C
   for ModC + Endive's parser), stored by content key like the front-store objects (C is host-neutral).
2. On the no-JDK machine: cc builds `modc-native` from that C once (as vs-aot already builds module C, tier 2).
3. The hook, vs-aot.c emit: when `JAVA`/`java` is absent and the toolchain holds `modc-native`, spawn
   `modc-native <m.wasm> <out>/module.c --split … --names …` with the same argv as vs-aot.c:515. Gate: its module.c
   must be byte-identical to the JVM ModC's on the same wasm (the vs-embed-native.c:422 law), then the no-JDK first
   `vs -e "(* 6 7)"` prints 42.

Status: probing step 1 next (feasibility: TeaVM C over ModC — NIO `Files`/`Path`, Endive's parser). Receipts and the
result, or the exact TeaVM refusal, are appended below.
