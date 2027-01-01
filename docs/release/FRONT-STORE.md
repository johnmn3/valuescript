# The front's native object in a content store (FRONT-STORE)

Lane: compiled-hosts. Unit: coordinator 2026-11-30 8:17 PM ET ("THE FRONT'S NATIVE OBJECT IN A CONTENT STORE").
Branch `bazel-grok/compiled-hosts-front-store`, cut from main `77056c3806d6304906ba77ce9a3e96dc684ee135`
(re-derived by `git ls-remote origin refs/heads/main`, 2026-11-30 8:30 PM ET).

Gate: with java off PATH and the store populated, the first `vs -e "(+ 1 2 3)"` → 6; digests and sizes posted.

## 1. Why a first native run needs a JDK today (re-derived on 77056c3806)

- `bin/vs` execs `src/engine/aot/out/vs` when built (bin/vs, line `n="$d/../spike/chicory-selfhost/aot/out/vs"`).
- `aot/vs.c` runs the front native: `exec <aot>/out/vs-aot --host --inherit-env --env VSROOT=<tree> … <front.wasm>`
  (vs.c:10–11, execv at vs.c:593). The front it runs is `<cache>/front/<key>/front.wasm`; a fresh cache adopts the
  committed seed `src/vs/main/front.wasm` (with `front.names`) when the committed `front.sources` still holds
  (vs.c:231–242 `seed_adopt`, called at vs.c:568). The adopted front is byte-identical to the seed, so its object key is
  the seed's.
- `aot/vs-aot.c` `native_object` (vs-aot.c:982–1027): if `<cache>/<key>/<HOST>.<recipe8>/module.so` is absent it first
  tries the store (vs-aot.c:1004), else emits C with Endive's ModC **under java** (`emit_c`, vs-aot.c:455) and compiles
  it with cc (`compile_native`, vs-aot.c:1024). The java step is the JDK dependency. The store hit skips both java and cc.

## 2. The key and the layout (vs-aot.c, quoted)

(2026-12-25: the translator is VS's own, in the engine, and no step here starts Java. The toolchain id is
`sha256("modc <VS_MODC_ID of aot/vs-modc-seed.c>\nvsmod.h <sha256 aot/vsmod.h>\nsplit 8 from 16384\n")`; the rest of the layout is as
below.)

- Module key — vs-aot.c:993–995:
  `key = sha256("toolchain:<tid>\nmodule:<sha256 front.wasm>\nnames:<sha256 front.names>\n")`
  (the `names:` line only when `<module>.names` sits beside the module — it does for the front).
- Toolchain id — vs-aot.c:349–360:
  `tid = sha256("emit-c <sha256 emit-c/spike/modc/ModC.java>\nvsmod.h <sha256 aot/vsmod.h>\nendive-encoding <sha256 endive-patches/…/Encoding.java>\njar <pin of wasm-1.2.0.jar from pins.sha256>\nsplit 8\n")`.
- Recipe — vs-aot.c:713–723: `recipe = sha256("cc <$CC or cc>\ncompile -O2 -fPIC -fvisibility=hidden <-DVS_GUARD|-UVS_GUARD> -w -c\nlink <-shared | -shared -undefined dynamic_lookup> -lm\n")`;
  the directory uses its first 8 hex digits.
- HOST — vs-aot.c:69–84: `<linux|darwin|unix>-<x86_64|aarch64|unknown>`.
- Store lookup — vs-aot.c:921–981: `VS_AOT_STORE` is a list of directories or http(s) URLs (separators `,` `;` space tab,
  and `:` not followed by `//`), then `<aot>/prebuilt` if present. Each is probed at
  `<store>/<key>/<HOST>.<recipe8>/module.so`; a hit is copied (or `curl -fsSL`'d) into the cache at the same relative
  path, chmod 755, and stderr says `vs-aot: fetched module <mhex12> (key <key12>) from store`.
- `vs-aot --law` prints `<tid>\n<cache>\n<HOST>.<recipe8>` (vs-aot.c:1075–1083) — the tool to read the key inputs on a
  host without building anything.

Re-derived values at 77056c3806 (box, linux-x86_64, CC unset):

| item | value |
|---|---|
| sha256 front.wasm (7,035,851 B) | `fb499db9acc1a0ca70c003bd0be573da72f739202a9293ab867ff132e84bff9c` |
| sha256 front.names (684,812 B) | `e392921e4c2500a6aec06acb15347a8d0a3d399e67006807d80e4489ae838a73` |
| toolchain id | `83cce6880719ba47b4703d28e849cf98f1ef971137085472cde5842abd0ccd2e` |
| module key | `0a5fa10c14dc5efa4121372fa144aec382fa175d540635bc75efb0320fc9d727` (hand-derived with sha256sum; vs-aot printed `key 0a5fa10c14dc`) |
| linux-x86_64 recipe8 (`cc`, `-DVS_GUARD`, `-shared`) | `8e8064be` |
| darwin-aarch64 recipe8 (`cc`, `-DVS_GUARD`, `-shared -undefined dynamic_lookup`) | `33f88618` (computed from the recipe text; confirm with `vs-aot --law` on the Mac) |

## 3. eve-release's key (claude/vs-first-run-native @ adbdaedd91c)

`git diff 77056c3806 origin/claude/vs-first-run-native -- src/engine/aot/vs-aot.c` touches only
`aot_dir()` (no checkout path compiled in: `VS_AOT_DIR` defaults to `""` and the sources are found as the executable's
directory's parent) — `toolchain_id`, `recipe_hash`, `native_object` and `fetch_one_store` are unchanged. Their
`docs/release/vs-first-run-native.md` ("The JDK question") names exactly this path: "the front's object (or its
universal C) comes from a content store: `VS_AOT_STORE` / `<aot>/prebuilt` (vs-aot.c fetch_one_store) already read one."
So this unit uses vs-aot's key unchanged; no second key derivation is introduced. One consequence to keep in view: the
toolchain id hashes files found under `aot_dir()`, so it depends on the sources' bytes, not their path — a Bazel-built
`//engine:vs-aot` and an `aot/build.c` one compute the same key for the same tree.

Caveat on the recipe: it hashes `$CC`'s *name*. A user with `CC=clang` gets another recipe8 and misses the store (then
builds, needing java). The store is for the default `cc`. Not changed here (vs-aot is not ours to widen silently);
named for eve-release.

## 4. Plan per platform

- **linux_x86_64** — on this box (OpenJDK 21 to *produce*): `VS_AOT_CACHE=<fresh> out/vs-aot --build src/vs/main/front.wasm`,
  copy `<key>/linux-x86_64.8e8064be/module.so` into `<store>/<key>/linux-x86_64.8e8064be/module.so`, then with a fresh
  cache, java removed from PATH and `VS_AOT_STORE=<store>`, the first `bin/vs -e "(+ 1 2 3)"` must print 6 and stderr
  must show `fetched module fb499db9acc1 (key 0a5fa10c14dc) from store`.
- **darwin_arm64** — vs-aot links with the host cc and Mach-O flags; the object cannot be cross-produced on this box (no
  Apple SDK; John's rule: ship no Apple file publicly). Venue job, or John's Mac, running the same
  `vs-aot --build` there.
- **windows_x86_64** — vs-aot.c has no Windows branch today (HOST falls to `unix-…`; fork/exec, `dlopen`); the Windows
  engine is teavm-driver's port. Filed as a job that records the gap, to run once that port lands.

## 5. Where the objects live (decision)

John, 2026-11-25 ~15:40/16:02 ET (docs/chicory-selfhost/C7-STATUS.md): "we don't need to put anything in tigris" — no
published store; VS_AOT_STORE stays an optional mechanism. John, 2026-11-30 8:09 PM ET: no prebuilt bootstrap binary.
So this branch commits the **manifest** (key, recipe, digests, sizes, the producing command) and not the 16 MB-class
`module.so` objects; the objects are produced by the command in the manifest on each platform and kept in a local
store directory (or `<aot>/prebuilt`, which vs-aot already reads and git does not ignore). Committing the objects under
`<aot>/prebuilt` or publishing them is John's call and is asked, not done.

## 6. Result (linux_x86_64) and what changed in the plan

Gate GREEN on the box at 9:08 PM ET: java off PATH, fresh HOME / XDG_CACHE_HOME / TMPDIR / VS_AOT_CACHE, the store
populated → the first `vs -e "(+ 1 2 3)"` printed 6 in 48.2 s, every object fetched, nothing built. Digests, sizes,
the commands and two failed earlier runs: `docs/release/front-store/MANIFEST-linux-x86_64.md`.

Two things the plan above did not know:

- **main's seed is stale** (5 sources differ from `src/vs/main/front.sources`), so a fresh clone rebuilds the front and
  the rebuilt front is not byte-stable across machines (its sourcemap names the entry relative to an output directory
  under `VS_AOT_CACHE`). A store cannot pre-key it. This branch re-mints the seed (411c9e6ca6); a current seed is
  adopted as is, so the front's key is the committed bytes' on every machine. **The seed must be re-minted whenever a
  front source changes, or the store misses.** A follow-up for the producer (the compile's sourcemap path) is named,
  not done here.
- **The first run needs more than the front's object**: the builder, the `core+lib` variant, the attach-sourcemap tool,
  and the program's own objects. The first four are content-stable and belong in the store. A program the user has not
  written cannot be pre-keyed: `vs -e "(* 6 7)"` with no java fails at its own object (ModC under java). Removing java
  from that path is Track B (cohost) or R7 (ModI off Java) — named for John, not this unit.
