# A never-seen program still needs java (ModC): routing it through Track B, or the exact blocker

(2026-12-25: superseded. The translator is ValueScript's own, `src/engine/emit-c/modc-vs`, carried in the engine as C; the native
copies of the Java one this document builds, their patches and `build-modc-native.vs` are gone from the tree. They are at
`5febf4addbf`.)

Lane `bazel-grok/compiled-hosts-no-java-newprog` (compiled-hosts), cut from main `756ea9355250b4f4f73d3d0f9091dce6c3bd06a4`
(Track B + front-store landing; `git ls-remote origin refs/heads/main` at 10:10 PM ET Nov 30 gave the same sha).
Coordinator order, 9:57 PM ET: make the first `vs run` / `vs -e` of a NEW program on a no-JDK box reach native without
java, through Track B's TeaVM slice (`spike/endive-jit-teavm`), or say exactly what blocks it. No second compiler.

## 1. How a new program reaches native today (file:line at 756ea93552)

1. `bin/vs` execs the native front (`src/engine/aot/out/vs`, bin/vs:29), which runs `src/vs/main/front.wasm`.
   With the front-store objects in `VS_AOT_STORE`, the front, builder, core and tools are fetched: no java (front-store
   MANIFEST, docs/release/front-store/MANIFEST-linux-x86_64.md:32–44).
2. The program is compiled and linked to one wasm module (`compile-here`, src/vs/main/build.vs:1848), then validated by
   the native engine: `validate-module` (build.vs:1882) → `aot-build` (build.vs:163) → `vs-aot --build <m>`
   (build.vs:172). A non-zero exit becomes `the native engine's build exited N` (build.vs:1900).
3. `vs-aot --build` (src/engine/aot/vs-aot.c:1100) looks for, cheapest first (vs-aot.c:33–39):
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

## 5. Built and measured (2026-11-30, 10:17–11:10 PM ET, box, load 13–80)

**The translator.** `spike/no-java-modc/build-modc-native.vs` (run on a JDK machine:
`vs-aot --host --inherit-env --dir /::/ build-modc-native.wasm <repo> <store>`) javacs Track B's driver and
teavm-patches, the chicory sister's C-backend classes, ModC + its Encoding patch, and this lane's classlib patches,
runs `ejt.Build spike.modc.ModC <c> c 2` (TeaVM 0.14.1 C target, heap 64..2047 MiB), then `cc -O2 all.c -lm -lrt
-pthread`. TeaVM: 719 classes, 5,666 methods, severe 0, 10–22 s; cc 38–278 s by load; `modc` 6,206,656 B,
sha256 `e32a085c171f…`. It publishes `<store>/modc-native/<toolchain id>/<HOST>/modc` + `modc.inputs` only after its
built-in gate passes. Fresh-cache tool run: 76 s.

What TeaVM refused, and the fix for each (none a stand-in; each keeps the JVM's bytes):

| TeaVM 0.14.1 refusal | reached from | fix |
| --- | --- | --- |
| `java.security.MessageDigest` absent | Endive `Parser.parse` (SHA-256, Parser.java:110, :289); ModC `hex16` (SHA-1, ModC.java:460) | `teavm-patches/classlib/.../TMessageDigest.java`: FIPS 180-4 SHA-1 + SHA-256 (600 random inputs equal to the JDK's) |
| `java.util.HexFormat` absent | ModC.java:460 | `THexFormat.java` (of, formatHex) |
| `System.exit(I)V` absent | ModC.java:199 | `plugin/ejt/nojava/SystemExit.java`, a TeaVM plugin adding the JDK's definition (Runtime.getRuntime().exit) over the sister's TRuntime (C exit) |
| `java.security.DigestInputStream` absent | Parser.java:290 | the chicory sister's stub `TDigestInputStream` |
| `%n` → UnknownFormatConversionException, rc 134 | ModC.java:204 (closing receipt) | `TFormatter.java`: upstream 0.14.1 + `%n` (no argument consumed) |
| SIGSEGV on a named emit (data segments hashed, `DataSegment.<init>` clone) | ModC.java:507 | the sister's `TObject.java` (primitive-array clone copied 8 B/element: chicory STATUS.md "A TeaVM defect the inlining exposed") |
| heap: default 128 MiB ran out; 3072 MiB overflowed ejt.Build's int MiB→B (Build.java:31–32) and segfaulted at start | ejt.Build | `-Dejt.maxHeapMiB=2047` |

**Equivalence (the translator's gate, and by hand).** JVM ModC and native modc on the same input, every file `cmp`-equal:
Track B's `prog.wasm` fixture (10 files, 21,048,779 B of C; 3.1 / 3.1 s), the tree's front with names (1,336 files,
111,963,875 B; JVM 5.3–7.9 s, native 14.1–14.6 s), the segfault's module `prog.threads.wasm` with names (1,012 files).
The `(* 6 7)` program's two modules emitted with no JVM gave the same C **and the same module.so** as a run with java
on PATH (57774ad9…: 530 files; 04ddbf72…: 1,014 files).

**The hook.** `src/engine/aot/vs-aot.c` (+58/−4): `native_translator()` before `emit_c()`; `emit_c` skips
the jar, javac and java when it returns a translator and spawns it with ModC's argv. The toolchain id does not change
(`83cce6880719…ccd2e`, as before: it hashes ModC.java, vsmod.h, the Endive patch, the jar pin, the split; vs-aot.c is
not an input), so every existing store object and cache key is unchanged. With a JVM on PATH nothing changes.
`fetch_from_store` is split into `fetch_from_store_rel` so the translator is fetched exactly like module objects.

**The gate, met (11:00–11:10 PM ET).** PATH = every program except the JDK's (`command -v java javac` → none),
JAVA/JAVAC/JAVA_HOME unset, fresh HOME / XDG_CACHE_HOME / TMPDIR / VS_AOT_CACHE,
`VS_AOT_STORE=<front-store store>,<the tool's store>`:

| run | result | first | second |
| --- | --- | --- | --- |
| `bin/vs -e "(* 6 7)"` | `42`, rc 0 | 312,367 ms (load 18–37; 150,716 and 129,385 ms in two earlier runs) | 102 ms |
| `bin/vs run newprog2.vs` (never seen: `(println (reduce + (map (fn [x] (* x x)) (range 1 11))))`) | `385`, rc 0 | 110,369 ms | 890 ms |

All four new modules' build.log say `emit-c with the native module compiler`, 6.6–16.9 s each; zero lines mention
javac or the JVM; no `.failed`/`.killed`; `.toolchain/lib` stays empty (the Endive jar is never fetched). The first
run's time is the native object's cc of the module C (as with java), not the translator.

**Not covered.**
- Other hosts: `modc` is built per host by the tool (darwin needs a Mac, as FS-1; windows waits on teavm-driver's port,
  as FS-2). TeaVM's C is host-neutral, so the same tool should serve them; not run.
- The interpreter tier's translator (ModI, `vs-aot --ir`) was JVM-only here; §6 closes it.
- The engine's own build (`aot/build.c`) still needs javac (modc/ classes, vs-embed-native's jni.h): the gate, like
  front-store's, used an engine built with a JDK.
- The translator is not committed (a 6.2 MB binary; John: no prebuilt bootstrap binary) — it sits in the box store
  `/workspace/ch-nojava-work/store-tool`; where it is published is John's call, as for the front-store objects.
- main moved to 33b9b7e9b7 after the cut (it re-mints `src/vs/main/front.wasm`); not merged: it touches no input of
  this change.

## 6. ModI, and the other hosts (2026-12-01, 12:00 AM ET on, box + GitHub Actions)

**ModI the way ModC went.** `build-modc-native.vs` now builds both translators with the same driver and patches:
`spike.modc.ModI` (javac'd with every source of `emit-c/spike/modc` plus the Endive patch, as `vs-aot.c ir_object`
does) through `ejt.Build … c 2` (693 classes, severe 0) and cc into `modi`, and gates it next to modc: JVM
`spike.modc.ModI <wasm> <out.vsi>` against the native one on Track B's prog fixture and the tree's front. It publishes
to `<store>/modi-native/<translator id>/<HOST>/modi` (+ `modi.inputs`).

TeaVM refused nothing new (ModI's `%5d`/`%-12s` go through the patched TFormatter). One defect, ModI's own: every
function body's `Out` started with a 64 KiB buffer, so the front (~25k bodies) held ~2 GB live. The JVM ModI needed
more than `-Xmx2g` with G1 (OOM at 512m, 1g and 2g; ok at 3g), and TeaVM's C heap cannot be made big enough —
ejt.Build takes the heap as int MiB×2^20 (2047 MiB at most), and writing a 64-bit heap into the generated
`teavm_initHeap` call does not help: TeaVM 0.14.1's GC keeps free-chunk sizes in `int` (`GC.java` `FreeChunk.size`,
`freeMemory`, `resizeHeap`), and modi built at 3072 and 4096 MiB segfaulted (rc 139) on the front. So
`ModI.Out` now starts at 256 B (`emit-c/spike/modc/ModI.java`, one line). The output is unchanged — old and new JVM
ModI give the same bytes on the front (`0d556289…7559`, 26,554,344 B) and on `prog.threads.wasm` (`6497c349…f421`) —
and the JVM ModI of the front now runs in `-Xmx512m`. That edit changes the **translator id**
(`c4985953…b423` → `038537a0…b6dc`: it hashes every emit-c source), so every cached `.vsi` re-translates once to the
same bytes. The **toolchain id is unchanged** (`83cce688…ccd2e`), and modc is the same binary
(`e32a085c…dde8`, 6,206,656 B).

The gate (box, 12:16–12:19 AM ET, load ~15), `MODC-NATIVE ok`:

| gate | files | JVM | native |
| --- | --- | --- | --- |
| modc prog | 10 byte-identical | 3,490 ms | 3,935 ms |
| modi prog | 1 byte-identical (`6f42952d…8038`) | 2,404 ms | 2,526 ms |
| modc front (+ names) | 1,336 byte-identical | 9,125 ms | 22,361 ms |
| modi front | 1 byte-identical (`0d556289…7559`) | 4,427 ms | 9,999 ms |

`modi` linux-x86_64: 5,690,744 B, sha256 `15d87939…2551`.

**The hook.** `vs-aot.c` `native_modi()` mirrors `native_translator()`: `VS_AOT_MODI`, else (only when no JVM is
reachable) `<cache>/.toolchain/modi-native-<trid16>/HOST/modi`, else the store's `modi-native/<trid>/HOST/modi`.
`ir_object` then skips the jar, javac and java and runs `modi <wasm> <tmp>` (stderr: `vs-aot: no JVM: translating with
the native ModI …`). `vs-aot --translator-id` prints the id the tool publishes under. On Windows both translators are
`<name>.exe` (`EXE_SUFFIX`).

**Windows and macOS.** `.github/workflows/no-java-newprog.yml` (push to this branch, or workflow_dispatch — wired as
release/r4-windows' `windows-gate.yml`) runs the tool's steps inline on windows-latest (MSYS2 mingw-w64 gcc) and
macos-latest (arm64, clang): vs-aot with the runner's cc, Track B's pins from Maven Central (sha-checked), the same
javac groups, `ejt.Build` for ModC and ModI, cc; the same byte-identical gate against that runner's JVM ModC/ModI;
then java off PATH (and JAVA/JAVA_HOME* unset), a fresh VS_AOT_CACHE holding the two translators, and `vs-aot --build`
+ `vs-aot --ir` of the prog fixture, whose C and IR must equal the JVM's. Results: §7.

## 7. Windows and macOS on Actions (2026-12-01, 12:27–2:40 AM ET)

Run on bazel-grok/compiled-hosts-modi and then on this branch. "ok" means byte-identical to that runner's JVM ModC/ModI.

| run | sha | macOS arm64 (Apple clang 21) | Windows x64 |
| --- | --- | --- | --- |
| [46583047827](https://github.com/johnmn3/valuescript/actions/runs/46583047827) | d8c3606484 | cc: `'uchar.h' file not found` | `ejt.Build` not found (the env file wrote `S=;`) |
| [46583348696](https://github.com/johnmn3/valuescript/actions/runs/46583348696) | 52b4907138 | cc: fiber.c `timer_t`/`SIGRTMIN` (no POSIX timers) | same |
| [46584046335](https://github.com/johnmn3/valuescript/actions/runs/46584046335) | e054c1926d | **gate 4/4 ok**: modc prog 10, modi prog (`6f42952d…`), modc front 1,336, modi front (`0d556289…`); modc 4,496,168 B `449aa9d2…`, modi 4,089,112 B `7a112c28…`; no-JDK step exit 127 | MSVC cl built both (modc 3,163,136 B `0e37afe9…`, modi 2,831,872 B `4a3e0c08…`); gate: modc.exe wrote no files |
| [46596305144](https://github.com/johnmn3/valuescript/actions/runs/46596305144) | 7f33d2c44c (main 14ce15ef merged) | **gate ok again**; no-JDK step exit 127 | — |

The fixes so far:
- **macOS, no `<uchar.h>`.** `spike/no-java-modc/darwin/uchar.h` (UTF-8 `c16rtomb`/`mbrtoc16`) goes on the include path.
- **macOS, no POSIX timers.** `darwin/fiber.c` (TeaVM's file, with the event-queue wait on a condition variable)
  replaces the generated fiber.c on darwin.
- **Windows compiler.** TeaVM's C takes its `TEAVM_WINDOWS` branches only under `_MSC_VER`; mingw gcc gets
  `TEAVM_UNIX` (mmap, timer_create). So the translators are built with MSVC `cl -O2 -std:c11`. Module objects still
  build with mingw gcc.

The two failures still open:
- **Windows: modc.exe wrote no files.** `CVirtualFile.createFile` threw "Could not create file" for `D:/…/module.c`.
  TeaVM 0.14.1's Windows path model (`TDefaultPath.isAbsolute`: `X:\` only) reads `D:/…` as a relative path. The
  JVM's WindowsPathParser takes both separators. Two fixes:
  - at the producer, `teavm-patches/classlib/…/nio/file/impl/TDefaultFileSystem.java` takes `/` as a separator on
    Windows;
  - in `vs-aot.c` `native_path`, the native translators get backslashed paths on win32.
- **macOS: the no-JDK step exited 127.** The step dropped every PATH entry that holds a `java`, and `/usr/bin` holds
  Apple's java stub, so the basic tools went with it. That stub also defeats `jvm_reachable()`, because it is there
  whether or not a JDK is installed. `vs-aot.c` `darwin_stub_without_jdk` now counts `/usr/bin/java` only when
  JAVA_HOME is set or /Library/Java/JavaVirtualMachines holds a JDK. The workflow keeps `/usr/bin` and moves that
  directory away.

**Blocked: the workflow edit cannot be pushed from the restored box.** The push was refused with:

    refusing to allow an OAuth App to create or update workflow `.github/workflows/no-java-newprog.yml` without `workflow` scope

The gh token here has the scopes 'gist', 'read:org' and 'repo'. The edited workflow is committed beside this file as
`no-java-newprog.yml.next`. It needs `gh auth refresh -h github.com -s workflow`, which John has to approve in a
browser, then a copy over `.github/workflows/`.

### 7a. After the box reset (2:10–2:50 AM ET; fresh clone at main 14ce15ef8e, merged; JDK reinstalled for the build only)

**Rebuilt on the box.** `build-modc-native.vs` was run with the classes from before the Windows path patch:
- `modc` came out at `e32a085c171f…dde8` (6,206,656 B), the same sha as before the reset;
- `modi` came out at `15d87939…2551` (5,690,744 B), also the same;
- gate: modc prog 10, modi prog, modc front 1,336 and modi front were all byte-identical (`MODC-NATIVE ok`, run 198 s).

**The ModI heap is fixed at the producer, in ModI.** `ModI.Out` now starts at 256 B. ModI fits the 2047 MiB TeaVM heap
on the front, so it needs no heap setting and no post-patch of the generated C (§6).

**The no-JDK interpreter tier, on the box (2:37–2:45 AM ET, load 15–33).** The setup:
- PATH = a link farm of /usr/local/bin, /usr/bin and /bin minus everything in /usr/lib/jvm (`command -v java javac` →
  none);
- `env -i`, with fresh HOME, XDG_CACHE_HOME, TMPDIR and VS_AOT_CACHE under /home/box/ch-irgate;
- `VS_AOT_STORE` = the tool's store;
- `VS_RUN_ENGINE=interp`.

The runs (newprog5 is never-seen: Σ i³, i = 1..14):

| run | output | rc | time |
| --- | --- | --- | --- |
| first `bin/vs run --max-threads 1 newprog5.vs` (builds the front natively with the fetched modc) | `ir:11025` | 0 | 472,971 ms |
| second | `ir:11025` | 0 | 950 ms |

What the cache showed afterwards:
- the IR went through `--ir`: `ir/bdbab246…c6d6c0.vsi`, 7,498,160 B;
- `.toolchain` holds `modc-native-83cce688…` and `modi-native-038537a0…` (fetched from the store);
- there is no `modi-<trid>` classes directory, and `.toolchain/lib` is empty (the jar was never fetched);
- the `.vsi` is byte-identical to the JVM ModI's on the same module (`78c41a58…92bb`).

**Actions [46599257167](https://github.com/johnmn3/valuescript/actions/runs/46599257167) (26b6b53d10, with the
TDefaultFileSystem patch).**

Windows x64, **all green** (modc.exe 3,163,648 B `c94d44c6…41de` and modi.exe 2,832,384 B `6fa7eac5…9a5d`, MSVC):
- gate: modc prog 10, modi prog, modc front 1,336 and modi front were all byte-identical;
- then **no JDK**: `vs-aot --build` rc 0 in 126 s ("emitting with the native module compiler …\modc.exe"), and
  `vs-aot --ir` in 2 s;
- the IR equals the JVM ModI's, the module C equals the JVM ModC's (10 files): `NO-JDK: PASS`.

macOS arm64 (modc 4,496,216 B `25d48a83…a713`, modi 4,089,176 B `11c702b8…995f`):
- gate 4/4 byte-identical;
- the no-JDK step is still the old one, which drops /usr/bin, so it exits 127. Its fix is in `no-java-newprog.yml.next`
  and waits on the `workflow` scope (§7).

**Merged-tree checks at 23de738f5a (2:49–3:06 AM ET):**
- `bin/vs toolchain/check-build-gen-fresh.vs .`: PASS/PASS.
- Compiled records with `/` preopened: definitions 18,850 · stale 0 · doubled 0.
- `cc -fsyntax-only -Wall` on vs-aot.c, vs.c, vs-load.c and build.c: clean.
- `bin/vs -e "(+ 1 2 3)"`: 6, both times (1,348 ms, then 92 ms).
- The tool re-run with the TDefaultFileSystem patch: gate 4/4 byte-identical, 136 s. Linux modc is now
  `a0155a7a…38b1` and modi `024dc773…5fb4`. The patch changes the TeaVM C, though not its output; the ids do not move.

**All three hosts green: Actions [46603635937](https://github.com/johnmn3/valuescript/actions/runs/46603635937) on
3253cae003, with the workflow from `no-java-newprog.yml.next`** (pushed 3:05 AM ET once the token had the `workflow`
scope). The first macOS attempt hit Maven Central `429`; the failed job was re-run.

| | macOS arm64 | Windows x64 |
| --- | --- | --- |
| modc / modi | 4,496,216 B `25d48a83…` / 4,089,176 B `11c702b8…` | 3,163,648 B `df7f63fa…` / 2,832,384 B `0020a6a9…` |
| gate (all byte-identical) | modc prog 10 · modi prog · modc front 1,336 · modi front | the same |
| no-JDK | `vs-aot --build` rc 0 in 21 s · `--ir` 1 s · IR = JVM ModI's · C = JVM ModC's (10 files) · `NO-JDK: PASS` | `--build` rc 0 in 113 s · `--ir` 4 s · the same equalities · `NO-JDK: PASS` |

The Windows sha differs between builds, though the sizes match: c94d44c6 in run 46599257167, df7f63fa here. The likely
cause is the timestamp MSVC puts in the PE header. The macOS and Linux shas reproduce from build to build.
