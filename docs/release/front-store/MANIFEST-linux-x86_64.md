# Front-store manifest — linux_x86_64 (compiled-hosts, 2026-11-30)

Layout (vs-aot.c:921–955): `<store>/<key>/linux-x86_64.8e8064be/module.so`. Key per vs-aot.c:993–995 — unchanged on
eve-release's claude/vs-first-run-native. Toolchain id `83cce6880719ba47b4703d28e849cf98f1ef971137085472cde5842abd0ccd2e`;
recipe8 `8e8064be` (`cc`, `-DVS_GUARD`, `-shared`). Tree: this branch (main 77056c3806 + the re-minted seed 411c9e6ca6).
Objects are NOT committed (FRONT-STORE.md §5); they sit in the box's store `/workspace/ch-front-store-work/store`.

| key | module | size (B) | sha256 of module.so |
|---|---|---|---|
| `f43982e3ac1c9209a6fc53f6b60433920d98d3d7bb44df81d9aef7abb2c572dc` | **the front** — committed seed `src/vs/main/front.wasm` bc20026142a1f91b… + `front.names` 0ef96be7784b555a… (this branch) | 18,540,952 | `8e6206aa437f8efed0aedb8135e01eadfdf9b3e211382bb55f9eceb276947669` |
| `3b660ef5955d2c8a17c2a2758bd4ce369ee5ba75cd568f177a662e830c1c874f` | the builder `src/vs/kernel/wasm/valuescript.wasm` + `.names` | 39,822,768 | `cad31f6f3d0b6c79a885f875c294ce22ff08b380d2bc1a8828cae1ff99c75e37` |
| `63b4783bfb271608295c9768c4cca46db3a22929513c33c4a5a7e77c86c277bb` | core variant `valuescript-core+lib.wasm` (derived under `$XDG_CACHE_HOME/vs/core-modules/d0c0e34bde1171a7826b9560/`) | 9,953,808 | `f7d1d9b2bd1d4c7516dd20e69d310c9b5fa3096889b9d26caf951360035a1aee` |
| `91b005a2c82076b55e97c91092fc1909fc56ff4f06018fe85256df816476c012` | tool `attach-sourcemap-9fe73ed79d0b64db.wasm` (`$XDG_CACHE_HOME/vs-tools/`) | 5,593,232 | `956b1ac545898297db0ef3b0c55519827a0df27f4fcc301662643f5c161919da` |
| `0f1f907e9672165a5deeeb447a4175c636704cd426a6fe5792ff80616468d648` | the gate program `(+ 1 2 3)`: `e.wasm` | 5,068,184 | `d6afed80353e998cfeaf84bdfd94dd070fdea83079caa51417b744184481c94e` |
| `90b30a500b3e21c1c1a66a2eda9bc90b7c9f050033fd3ba63e0e69a27b1508b1` | the gate program `(+ 1 2 3)`: `e.threads.wasm` | 11,153,120 | `973c8e98481adcedced0ba7ca77e34b8b2e345387c3ff379f05efc93ee556458` |
| `0a5fa10c14dc5efa4121372fa144aec382fa175d540635bc75efb0320fc9d727` | main's stale seed front fb499db9acc1… (superseded by the re-mint; kept for main as is) | 18,359,264 | `ad899926f89ff13cab2f8056496760d1c89e6a62670c5fe8c24b99d53734cb52` |
| `01ddd68cb95a2df491a1cfee8e43e365aa8a3dc9519f80420154186e733b62be` | built during the java discovery run (another core variant or program; not fetched by the gate) | 11,320,792 | `07c71b2391314da4ddc9a96d01d139c1b22d78f25c6cbfb30f6fee757efc4282` |

The no-java gate (below) fetched the first six rows and built nothing.

## Producing (java on PATH — this box: OpenJDK 21.0.13.1)

```
cd spike/chicory-selfhost/aot && mkdir -p out && cc -o out/build build.c && out/build && cd ../../..
VS_AOT_CACHE=<produce> bin/vs -e "(+ 1 2 3)"     # every object a fresh clone's first run needs, 1315 s on this box (load 17–30)
(cd <produce> && for o in */linux-x86_64.*/module.so; do mkdir -p <store>/$(dirname $o) && cp $o <store>/$o; done)
```

The front alone: `VS_AOT_CACHE=<c> spike/chicory-selfhost/aot/out/vs-aot --build src/vs/main/front.wasm` — 133.8 s
(emit 18.5 s, 1319 C files compiled 113.9 s at 8 jobs, link 1.4 s) for main's seed.

## The gate (2026-11-30 9:08 PM ET, box, load ~20)

`nojava-bin` = symlinks to every program in /usr/local/bin, /usr/bin, /bin etc. except the JDK's (`command -v java javac` → none); JAVA, JAVAC, JAVA_HOME unset; HOME, XDG_CACHE_HOME, TMPDIR and VS_AOT_CACHE all fresh empty directories.

```
env -u JAVA -u JAVAC -u JAVA_HOME PATH=<nojava-bin> HOME=<g>/home XDG_CACHE_HOME=<g>/xdg TMPDIR=<g>/tmp \
  VS_AOT_CACHE=<g>/aot VS_AOT_STORE=<store> bin/vs -e "(+ 1 2 3)"
```

- stdout `6`, rc 0, **48,178 ms** first run. stderr:
  `vs: the front is the committed seed …/src/vs/main/front.wasm (its sources unchanged)` /
  `vs-aot: fetched module bc20026142a1 (key f43982e3ac1c) from store`.
- The fresh cache afterwards holds six `<key>/linux-x86_64.8e8064be/module.so`, each byte-identical to the store's, no
  `<key>/c` and no `.failed` — nothing was emitted or compiled.
- Second run, same caches: `6` in 68 ms.

## What the store does not cover (measured, same caches, no java)

`bin/vs -e "(* 6 7)"` — a program never seen — fails in 7.2 s: `vs: compile: the linked module does not validate: …
the native engine's build exited 72` (`<aot>/57774ad9….failed`: `vs-aot: javac of …/ModC.java failed`). Every new
user program's own object (and the interpreter tier's `--ir`, ModI) still runs Endive under java. The store removes
java from the front, the builder, the core variant and the tools; it cannot pre-key a program the user has not written.

## Two earlier gate runs (kept as receipts)

1. main's seed as committed, store = the seed's object only: the seed's object was **fetched** with no java, but
   `vs: the front's sources changed; rebuilding it` — main's `src/vs/main/front.sources` is stale in 5 files — and the
   rebuild needed the builder's object: `vs-aot: javac of …/ModC.java failed`, rc 75, 84 s.
2. main's seed, store = all 8 objects of a java discovery run in another cache: the builder was fetched, the front
   rebuilt, then its validation needed the rebuilt front's object under key `b6b6709e10a6…`, not the discovery run's
   `f43982e3ac1c…`: the rebuilt front is **not byte-stable across caches** — its embedded sourcemap names the entry
   relative to the output directory (`../../../../../../ch-front-store/src/vs/main/front.vs` vs five `../`), and the
   output directory is under `VS_AOT_CACHE`. rc 75, 365 s. Hence the re-minted seed: a current seed is adopted as is
   (vs.c:231–242), so its bytes — and its key — are the committed ones on every machine.

## Re-run on main 7895821ccc (2026-11-30 9:30 PM ET, box, load ~18–22)

Tree: merge 4fd43c6b009 (main `7895821ccc81dd9be2d313cbc238db3c63dfe049` into this branch, merge base `77056c3806`,
clean, no conflicts). main moved 31 commits but touched none of the key's inputs: no change under
`spike/chicory-selfhost/aot`, `emit-c`, `endive-patches`, `pins.sha256` or `src/vs/kernel/wasm/valuescript.wasm`;
`vs-aot --toolchain-id` is still `83cce688…ccd2e`; the re-minted seed is still current (every `front.sources` line
re-hashed, bad=0), so no re-mint was needed.

Same gate command, fresh HOME / XDG_CACHE_HOME / TMPDIR / VS_AOT_CACHE, no JDK on PATH: stdout `6`, rc 0,
**102,575 ms** first run (48,178 ms at 619865b6904 — the box load, not the work: the same six objects were fetched and
nothing was built); stderr `vs: the front is the committed seed … (its sources unchanged)` /
`vs-aot: fetched module bc20026142a1 (key f43982e3ac1c) from store`. The fresh cache held the same six keys as the
table above, each `cmp`-identical to the store's (sizes and sha256 unchanged), no `<key>/c`, no `.failed`. Second run:
`6` in 142 ms (68 ms before; load).
