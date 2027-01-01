# Per-host prebuilt native engine

This pin is the **engine** (the native `vs`, `vs-aot` and the prebuilt objects). The **records** ship separately, as a
release: base jar plus delta jars pinned in `release/RELEASE.edn` (`docs/release/RELEASE-MODEL.md`). A records-only
change moves the release and never this pin. `bin/vs upgrade` moves both, the engine first; neither moves on launch.

Digest-pinned artifacts on branch `r8-artifacts/engine-native` of `johnmn3/valuescript` (the same shape as
`r8-artifacts/llvm-wasm` and `toolchain/cc-wasm/pin.h`): a commit id, then each file's sha256. Not a tag or a
GitHub Release. A host whose pack the CI mirror built (`SeniorCareMarket/valuescript`, enterprise-paid Actions;
the `darwin-aarch64` pack from 2026-12-03 to 2026-12-07) names that repository in its own block of `pin.h`
(`ENGINE_PREBUILT_PIN_REPO`), and the pin is the mirror's `r8-artifacts/engine-native` commit. Since 2026-12-08 the
`darwin-aarch64` pack is cross-built on Linux and published here (THE MAC PACK IS CROSS-BUILT ON LINUX, below).

Each tarball holds, for one `HOST` (`linux-x86_64`, `linux-aarch64`, `darwin-aarch64`, `darwin-x86_64`,
`windows-x86_64`):

- `out/vs`, `out/vs-aot`, `out/vs-load` (and `out/vs-term`, `out/engine.sources`)
- `prebuilt/<key>/<HOST>/module.so` for the front, the kernel (`valuescript.wasm`), `core+lib`, `core+rx`,
  `core+rx+lib`, `eval-any`, `eval-snap` and `attach-sourcemap` (and their `.threads` modules when the compile emits them)
- `prebuilt/eval-any/eval-any.wasm` (and `.names`, and `eval-snap.wasm` when it compiled)
- `prebuilt/tools/attach-sourcemap*.wasm` (and the keyed `vs-tools` copies `fetch.sh` seeds into `$XDG_CACHE_HOME/vs-tools`)

`bin/vs` on a clone with no `out/vs` fetches the host's tarball, checks the compressed digest, decompresses, checks
the raw tar digest, and unpacks into `src/engine/aot/`. The first `-e` runs the packed `eval-any` module
(no compile of the form, no `attach-sourcemap`, no clang.wasm). `vs-aot` finds the objects at
`<aot>/prebuilt/<key>/<HOST>/module.so` (host-only; no cc recipe).
A stale engine (`out/vs` exits 78 because a pull changed engine sources) is also replaced by fetching the pin — never
a clang.wasm self-build. A host with no pin, a digest mismatch, or a pin that is itself stale for this tree fails
immediately (exit 69) with a message; it does not compile. `VS_PREBUILT=0` is the explicit developer self-build
(`vs_boot`, clang.wasm). `VS_ENGINE=wasmtime` still uses the interpreter leg.

Edit-compile / src-program / vs-tool write a deterministic `<stem>-<key>.building.wasm` (then rename to
`<stem>-<key>.wasm`); vs-aot progress must never show a timestamped `repl-<key>.<ts>-N.wasm`. The pack harvests
`vs-edit` (repl, repl-host, edit, serve, veil-page, vs-build, inspect-*), `vs-src`, `vs-tools`, and the fixture
AOT objects, and the zero-compile gate fails on any "compiling the …" line.

POSIX `-e` after the first of a commit uses the native snapshot (`vs-load --image` over a CoW `snap.img`,
r8-native-snap; this supersedes the wasmtime dense-image path). Windows keeps wasmtime.

THE C COMPILER IS A SECOND FILE an install fetches, once and only when clang changes: `toolchain/cc-wasm/PIN.md`, "The kit"
(clang precompiled for the host, pinned by digest in `toolchain/cc-wasm/pin.h`). It is published before the packs are built:
that pin.h is in their source key and compiled into their `out/cc-wasm-boot`. THE PREPARE fetches it (`aot/vs.c`), so a new
function's first `-e` compiles that function and nothing else. `check-pin.sh` refuses a kit that is not published or was made
from another clang than the one pinned; `gate-fresh-clone.sh` runs a new function through it (`aot/test/define-e.c`), from
the published kit, or from `clang-kit-<host>.tar.*` put beside the pack.

A platform is pinned only after `toolchain/engine-prebuilt/gate.sh` passes on that host: every `bin/vs` path
(REPL, `-e`, file run, compile, eval, count, src, dwarf, detranspile, dist, test, build, edit, inspect,
`--help` / `--version` / `-Sdescribe`, plus `vs-aot` and `src/repl/vs-nrepl --help`) is run on a fresh cache with
`VS_AOT_NO_COMPILE=1` and `cc` / clang.wasm hidden. The pack must include each module those paths look up
(`vs-edit/repl-<key>.wasm` and `repl-host-<key>.wasm`, the gate fixture's AOT object, `vs-src`, `vs-tools`,
…) under the exact key the client computes. The workflow runs this gate as a step on every non-Windows
platform; a failing gate is not pinned or merged.

The `darwin-aarch64` pin (artifact `4cab56a9dd1`, macos-15, source 1d015e06cfb) ships the engine, the AOT objects for
the front, kernel, `core+lib`, `core+rx` and `core+rx+lib`, and the packed `eval-any`, `eval-snap` and
`attach-sourcemap` tools. `vs.host` now serves `proc` `cwd` on Darwin via `posix_spawn_file_actions_addchdir_np`
(the earlier glibc-only guard left macOS failing those compiles).

Built by `.github/workflows/engine-prebuilt.yml` (`workflow_dispatch`, or a push that changes the engine or the
pinned front/kernel wasm). `darwin-aarch64` is built on `macos-15` (Apple silicon). The `macos-14` image was retired on 2026-11-02, so a
macos-14 runner is no longer available; the architecture and first-run artifact are the same. `darwin-x86_64` is built on `macos-15-intel`. `linux-aarch64` is built on
`ubuntu-24.04-arm`. Windows is taken as far as the port goes; gaps are in the receipt and in the workflow summary.

Each host's pin in `pin.h` has its own `ENGINE_PREBUILT_PIN_COMMIT` — the artifacts commit that actually contains
that host's tarball — plus the file's sha256. A shared COMMIT with another host's leftover tarball is how
`linux-x86_64` broke on main `d5f8e41de51` (COMMIT `4cab56a`, pinned zst `954b5ff4`, file at that commit `ce9fb7d1`):
a fresh linux clone exited 69 with a digest mismatch (MEASURED 2026-12-01 6:41 PM ET, zstd and gzip paths both).
A pin must also be current for the tree's engine sources: the tarball those linux digests did name (artifacts
`15019bdac6`, source `db2ecbc251`) is stale for `d5f8e41de51` (`vs-bridge.h` changed in `1d015e06cf`), so the pin
is the tarball `engine-prebuilt` built from `1d015e06cf` (artifacts `0525b5b6b5`, raw `8e173cd9`, 175,861,760 B).
A pin-only commit does not change `engine.sources`, so a binary built at the previous source commit stays current.

`fetch.sh` reads `pin.h` itself, in plain shell, and must run on bash 3.2 (the `/bin/bash` of macOS): no python3,
no here-document inside a command substitution (`engine-prebuilt` run 46760326361, job `darwin-aarch64`:
"fetch.sh: line 115: unexpected EOF"). It needs `curl`, `tar`, `zstd` or `gzip`, `sha256sum` or `shasum`, and read
access to this private repository: `GH_TOKEN` / `GITHUB_TOKEN`, or a signed-in `gh`.

A compressed tarball over 95,000,000 B is published in parts, `engine-<host>-p<i>of<n>.tar.<ext>` (`pack.sh`;
`PIN-<host>.txt` gives `ZST_PARTS` / `GZ_PARTS`, `pin.h` `ENGINE_PREBUILT_ZST_PARTS` / `ENGINE_PREBUILT_GZ_PARTS`):
GitHub refuses a file over 100 MiB in a push (`engine-prebuilt` run 46760326361's publish: the darwin `.gz` files,
110 and 115 MiB). The digest in the pin is the whole file's; `fetch.sh` joins the parts in order and checks it. The
`.zst` is `zstd -19 --long=27` (the modules share most of their code; the darwin-aarch64 pack of that run is
75,430,486 B at plain `-19` and 55,738,369 B with the long window; every zstd decodes it with no flag). `fetch.sh`
decompresses straight into `tar`, into a directory beside `out/`, and moves `out/vs` in last, so a fetch cut short
leaves no half engine; it keeps the compressed file in the cache and no raw tar.

The pack also carries the `-e` snapshot's two modules, the instrumented evaluator and the baked one
(`build-and-pack.sh` `snap_objects`): they are functions of `eval-any.wasm` and `eval-snap` alone, so a clone builds
its snapshot after its first `-e` with no C compile and no wasmtime (`vs.c` `snap_kick` refuses to compile:
`VS_E_SNAP_COMPILE=1` allows it). `gate/snap-verify.sh` checks exactly that, in a scratch tree that is a git
repository at a clean commit: the snapshot publishes (`snap.img`, `snap.so`), its log shows no compile, and six
forms print what the packed eval-any prints. `vs-aot` runs a packed object where it lies
(`<aot>/prebuilt/<key>/<HOST>/module.so`), before it asks any compiler for its version.


THE MAC PACK IS CROSS-BUILT ON LINUX (since 2026-12-08: John, "Research how we can do mac builds without the mac
machine's … from our wasm tool chain"; no Mac and no CI is needed). The programs come from `build.c` in its cross mode
(`VS_BUILD_HOST_OUT` names a host `vs-aot`; `VS_AOT_CROSS_DARWIN_AARCH64` makes `vs-aot.c` target `darwin-aarch64`).
The modules and tier-up objects come from `vs-aot --cross-pack <linux pack prebuilt> <out prebuilt>`, which recompiles
the C the Linux pack's modules were made from. That C is in the `vs-aot` cache under each module key, and every key
is host-independent. The pack's `--build` keeps it for every module it packs, one whose object it reused (an
in-place prebuilt, an older pack's, the cache's own) too: `VS_AOT_KEEP_C=1` (`vs-aot.c` `keep_c`,
`src/engine/aot/test/cross-pack-c.c`); before, the cross-pack of main `3298335813` lacked it for 15 of 36 modules. The compiler is clang.wasm AArch64 (`r8-artifacts/llvm-wasm`) through `cc-wasm-boot`, linked by
`ld64.lld` (ad-hoc signed) against the macOS headers and `libSystem` stubs zig ships, used as files only and never
zig itself (John, 2026-12-08). The wasm pieces (`eval-any`, `tools`, `vs-edit`, `vs-src`, `vs-tools`) are the Linux
pack's. The first pack built this way is `r8-artifacts/engine-native` `2a0b67d80f5` (source key `8e958f2e8ecf252f`;
36 of 36 modules and 1786 of 1786 objects, all Mach-O arm64, 91 min on 4 cores). Its gate is the first `vs upgrade`
on a Mac: GAPS says it has not run on one.
Give the cross-pack `VS_AOT_STALL_S=3600`. clang.wasm is far slower than the host cc on the largest files, and the
default 900 s stall limit stopped the pack of `1c710f71a25` (2026-12-14) at one module's 7.3 MB `module.c`, which gcc
compiles in about 5 min. A rerun with 3600 passed in 105 min. That rerun began with a `git clean` of the cross
build's `src/engine/aot/out` and `prebuilt`, and it recompiled the modules the failed run had already finished. So
don't clean between a failed run and its rerun. Not measured: whether keeping those directories alone avoids the
recompile.

THE MODULE TRANSLATOR (operator, 2026-12-25: "this is VS. It's not Java"). A module's C, its register code for the
interpreter and the interpreter's adapters are written by one program in ValueScript, `src/engine/emit-c/modc-vs`, that the
engine carries as C: `src/engine/aot/vs-modc-seed.c`, the C that program writes of its own compiled module. `build.c` compiles it into
`vs-aot`, `vs-embed-native` and `vs-boot`, so no process is started to translate and a C compiler alone builds the engine.
`toolchain/modc-seed.vs make` writes the file from the sources and `check` compares; `build-and-pack.sh` runs the check, and
no pack is made on a difference. The file is one of the engine's sources, so a change to the translator changes the engine
key, and every module's key with it (`vs-aot.c` `toolchain_id`): a new pack. After such an upgrade a program compiled
before is translated and linked once more, the first time it runs, and none of its C files is compiled again (measured
2026-12-25 on a loaded Linux box: a 2.6 MB program, 571 of 571 C files reused, 1.2 s to translate and 0.9 s to link; a
2.4 MB program, 581 of 581, 1.2 s and 0.8 s). The two native programs the pack of
2026-12-24 carried (`modc-native/`, `modi-native/`, made on a machine with a JDK) are gone, and their size limit with them.

The pack's engine key (the sha256 of each of the engine's own sources, \`check-pin.sh --engine-key\`) is written beside its
source key in \`PIN-<host>.txt\` as \`ENGINE_KEY=\`; copy it into the host's \`ENGINE_PREBUILT_ENGINE_KEY\` in \`pin.h\`.
\`check-pin.sh\` refuses a pin whose engine key is not the tree's, and \`fetch.sh\` in a dev tree says "STALE for this tree"
before it downloads. A change under \`src/engine/aot\` therefore needs a new pack before it lands.

Pin and merge a host only after `toolchain/engine-prebuilt/gate-fresh-clone.sh` passes on that host (fetch the
just-built tarball into a clean tree, then `gate.sh` with compiles forbidden, plus `gate/snap-verify.sh` on six
`-e` forms, and last `src/engine/aot/test/define-e.c` with compiles allowed: a function the machine has never seen runs
at native speed on a clean tree, with a doc edited, and with no Java on PATH. Until 2026-12-23 no row defined a
function, so a line that ran interpreted at every run passed the gate). `test/no-java.c` then runs what a new user runs with a
Java on PATH that only records its starts: none; and `test/session-native.c` compiles a program with a macro whose record is
called often: it becomes machine code, and no "vsmod.h" stands in the session's err (an engine from a pack was built in
another folder, which an engine built in place never shows). Last, `test/hosts/native/e_line_answers.vs` asks the installed evaluator
its table of `vs -e` lines, each with what it prints and its exit code: "<n> passed, 0 failed", or the gate is red.

The pack brings eve's stream and part of eve's machine code. Its own run of `gate/eve.vs` leaves eve's stream (eve's records
linked as one library, some 17,000 small files) and the machine code of that program; the pack carries both, and `fetch.sh` puts
the stream into the cache. The stream's key holds the id of `records/`: after a records change a machine makes its own once.
Another program over eve makes no stream, and does not find all of the machine code: a C file holds positions in the module's
tables as plain numbers, and they move with the number of a program's definitions. MEASURED 2027-01-01, a five-line program over
`vs.atom`: of 8,207 C files 5,250 came from the pack and 2,957 were compiled; before that the libraries are compiled from their
source, at every start. First start 1,206 s, second start of the same file 939 s.

THE MEMORY MAPS. Linux allows a process 65,530 (`vm.max_map_count`), and every loaded module takes about four. The pack of
958fa00a9e2 has no IR translator without a JVM, so a compile loads each definition as a module of its own: over `vs.atom`
it ended at 65,437 maps, rc 1, after 4,662 s ("dlopen" is all it says); with the limit raised it reached 80,078, and then
the link failed on a module of 170 MB. Since 24b4772e7bf a definition runs from its IR. MEASURED at the default limit, empty home, this pack:
two starts and another program after them, at most 79 maps in any process of the engine.

`src/engine/aot/test/eve-first.c` is the gate's row. It wants at most 64 files compiled and 900 s, and stays red until both are
mended (below).

## Known gate failures

A row listed here is red on a pinned pack for the reason given. Any other red row is not pinned.

| row | packs | why it is not the pack | evidence |
|---|---|---|---|
| `detranspile` (exit 69) | linux-x86_64 of `41f42cafa21`, `0a30d4ff7b`, `e8153743cd`, `b3c93f15bb`, `971455795a`, `155f137c31c`, `c216dcb263`, and the one of 2027-01-01 (source key `5c87f6dca50a9b14`) | the wasm reading is not ported to the native front, and the verb says so | the gate's log |
| `dist-tool` (timed out after 45 s) | linux-x86_64 of `e8153743cd` | on an empty cache `vs dist` first runs the benchmark board once, about 45 s of fixed work, so the 45 s limit measured the machine; nothing is compiled. Accepted by John, 2026-12-23. The limit is 60 s since that day | same box, 2026-12-23: `vs dist` alone 44.9 s (new) and 48.6 s (the shipped pack of `0a30d4ff7b`); inside the gate with the limit raised 46.8 s and 45.8 s, both packs then 31 pass, 1 fail, 1 skip. At 45 s: the new pack failed the row 3 runs of 3, the shipped pack passed its 1 run |
| `dist-tool` (timed out after 60 s) | linux-x86_64 of `b3c93f15bb`, `971455795a` | the same fixed work on a slower machine: main's pack of `e8153743cd` took as long, minutes apart | same box, 2026-12-24, fresh installs, the board run `vs dist` makes: 69 s (new), 71 s and 69 s (the pack of `e8153743cd`); `vs dist` itself 73 s (new) |
| `eve-first` (stopped after 900 s) | linux-x86_64 of 2027-01-01 (source key `5c87f6dca50a9b14`) | the row is new and no pack has passed it. The program is compiled for longer than 900 s, as from the pack before; 2,957 of its C files are not in the pack; and it ends at its first read by EVE-ATOM-1 (docs/maintenance.md) | the same program without the time limit: 1,206 s for the first start, 939 s for the second, 1,093 s for another program after them; at most 79 memory maps, each compiled, linked and run, each ended at its first read of the atom's map (2027-01-01, 9:06 to 10:00 AM ET) |

A cross-built `darwin-aarch64` pack has no gate result until the first `vs upgrade` on a Mac.

Whatever the host, a new engine is tried before it is used (`vs.c` `engine_tried`, since 2026-12-26): it translates
and runs `src/engine/aot/test/tried.wat`, interpreted and, once the C compiler stands ready, compiled. The right answer is
recorded in `out/worked`. On a wrong one, or a translator that crashes or is refused its memory, the launch stops with
exit 69 before it prepares anything or runs any code of the user's, says what failed, and names the commit to go back to;
that version's pack is still in the download cache, so going back needs no network. The check is one small program: it says
the engine works on that machine, not that every program is right.

It is a part of the preparation and of nothing after it: `vs upgrade`, and the first launch after an unpack, which is the one
that prepares. When that launch is an install's own (`vs --version`, `vs hydrate`), both halves run there, and the first `-e`
after it finds `out/worked` written and starts nothing (gate row `first-e`). Somebody who unpacks and runs a line of
their own at once waits for the preparation in that line, and in it for the interpreted half alone; the compiled half is
then left to the next `vs upgrade`. Its cost (MEASURED 2026-12-26, a loaded Linux box, median of 11
launches that prepare and find the evaluator made): 76 ms with the interpreted half, 49 ms without, so 27 ms, beside the one to
three seconds that making the evaluator takes in the same launch; the compiled half was 82 ms more. A launch after the
preparation pays nothing.

## Every pack ships a .zst (2026-12-13)

`pack.sh` refuses to pack without `zstd`, removes this host's old compressed files and parts from the dest dir, and
always writes `ZST_SHA256` and `ZST_PARTS` into `PIN-<host>.txt`. When you pin a pack, copy both into the host's block
of `pin.h` (`ENGINE_PREBUILT_ZST_SHA256`, `ENGINE_PREBUILT_ZST_PARTS`), and fetch.sh takes the zstd path. Why: the
linux-x86_64 pin of fbb3b3a21a9 has `ZST_SHA256 ""` because its PIN file had none. The `.zst` parts at that commit are
an earlier pack's: raw sha256 61fb128e…, while the pin says 970fef29… (measured 2026-12-13 by fetching and decoding them).
So a fresh clone fetched the 279.9 MB `.gz` (19.8 s) and gunzipped it (13.8 s in the install; zstd decodes the same 1 GB
in 1.1 s on the box). The next pack's `.zst` gets pinned from its PIN file.

