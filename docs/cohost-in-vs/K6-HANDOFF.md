# K6 handoff — all of `vs` on core.clj (2026-12-05, ~10:30 PM ET 12-04)

Operator: "All of `vs` will use the core.clj surface" · "Finish the migration of `vs` to core.clj" · chose "Port every
file now" (no language-marker exemption). Scope: everything the front composes — the front (`src/vs/main`), every tool
(`toolchain/`, `src/vs/toolchain`), every library, programs, `vs -e`. Not the 13 corpus files (they compile cohost.core),
not the kernel DSL ports (`src/vs/kernel`), not the vendored families. Branch `claude/beautiful-euler-4a2vht`, rebased on
main `26794c09eef`. Plan of record: `docs/cohost-in-vs/PLAN.md` K6.

## Done (pushed)
- Surface: `vs.main.compose` THE DEFAULT CORE refers `vs.main.read/core-publics` (646 names minus 126 `$` emitter
  helpers) into every source the front composes. The `src/` exclusion and the language-marker exemption are REMOVED
  (marker no longer decides). `VS_CORE=vs` is the opt-out.
- `vs -e`: `toolchain/eval-any.vs` refers cohost.core into `user` before the snapshot point (f8164552c8f). MEASURED
  before: `vs -e "(str #'map)"` → `#'clojure.core/map`. The engine pack's prebuilt `prebuilt/eval-any/eval-any.wasm`
  is still the old module: rebuild it from this tree (`bin/vs compile toolchain/eval-any.vs -o …`) and re-cut the pack;
  vs.c `eval_any_run` never recompiles it from source (no key) — a defect to fix in vs.c (key it by source hash).
- Native build time of a new program: `src/engine/aot/vs-aot.c` `file_opt` compiles each `<base>.big<k>.c` giant at -O0
  (boot 490/484/18 s at -O2/-O1/-O0; invoke/d1 389/338/27 s). New default-core program: 328 s end to end (was ~18 min).
  Runtime price of -O0 dispatchers NOT measured yet (bench: `docs/cohost-in-vs/k6-probes/bench.vs` — fib/hof/assoc/fnvals/strs).
- Records writer va-lookup fix + cohost family re-mint (earlier; PLAN.md §4).
- `toolchain/attach-sourcemap.vs`: byte reads use `.slice`/`.-length` (5 sites) — the first port.

## Open defects (measured, fix first — they block the front)
1. **THE LINK spread misses a split defn's rest arm.** `(str a … i)` (9+ args) → `RUN-TRIP form 5949 cohost.core/str &9`.
   Fix written, NOT landed: `boot.vs` `$lk_dspread` (1b) asks `$lk_restdef` in a program link; `$lk_spshape` kind 3
   (commit "THE LINK: a spread reaches…"). Needs a landing with `--kernel` (`vs build --land <work> <commit> --kernel
   --tests "<test>"`; procedure.md §3). Add a deftest: `(defn mv ([x] x) ([x y] [x y]) ([x y & m] (count m)))`,
   `(mv 1 2 3 4 5 6 7 8 9)` = 7, 12 args = 10.
2. **`apply` of a cohost.core variadic past 3 args throws** "Wrong number of args (5) passed to a fn"
   (`(apply min [5 4 3 1 2])`; 3 args works). Hypothesis, unverified: `program_runtime.vs` `$calln` packs 4–8 args only
   when `(clo_core f)` is 0, and `clo_core` is true for ANY capture-free closure whose cid is a string — the by-name
   `clo0` of a program defn (cohost.core/min) included — so it falls to the arity throw. Repro program:
   `docs/cohost-in-vs/k6-probes/apply-arity.vs` (apply/direct at 3/4/5/9 on cohost `min`, a program split variadic `mv`, `[& xs]`, values).
   Run it, then fix `clo_core`/`$calln` (a program name-cid should pack; `$lk_pkarm` already asks `$lk_restdef`). Land
   with defect 1 in ONE landing (rule 22).

## The port (the remaining work)
File list (463 by the 4,000-byte scan this command used before; 485 with the marker read anywhere in the first 20,000
bytes — 22 files carry it deep in a long ns docstring, five of them the tools in `src/vs/kernel/wasm` (`wat-port`,
`node_shapes`, `vs-to-wat`, `vs-to-wat-big`, `wat-to-vs`), which are tools, not DSL ports, and are ported): every
language-marked file minus `toolchain/eve-closure.txt`, the kernel DSL ports in `src/vs/kernel/`, `bazel/`,
`test/kernels`, `src/engine/endive*`, fixtures, vendor, records, docs. Regenerate:
```bash
for f in $(git ls-files '*.vs' '*.clj' '*.cljc' | grep -v "^vendor/\|^records/\|fixtures/\|^test/xfail\|^docs/"); do head -c 20000 "$f" | tr '\n' ' ' | grep -q ':vs''/lang  *true' && echo "$f"; done | grep -vxFf <(grep -v '^#' toolchain/eve-closure.txt) | grep -v '^src/vs/kernel/\|^bazel/\|^test/kernels\|^src/engine/endive'
```
Sites that change meaning (measured over the 463, 186,399 lines): `(count ` 3,411 · `(subs ` 1,520 · bit ops 1,242 ·
`(/ ` 110 · `str/index-of|last-index-of` 78. Under core.clj (docs/semantics.md, the Clojure model): count/subs/index-of
read chars; `/` of ints is a ratio; longs overflow by throwing; `(= 1 1.0)` false; `(str 1.0)` "1.0"; bit ops 64-bit.
Rules per site:
- a byte string (file bytes, wasm, LEB, records, names) or a byte offset: `(.-length s)`, `(.slice s a b)`,
  `.charCodeAt` — byte-exact under either core. `.indexOf`, `.lastIndexOf` and `.substring` index CHARS (MEASURED
  during the port; this line said otherwise before): a byte search is `(__vs-rt-str-find s pat from)` (a byte index,
  nil when absent). A collection's `count` stays.
- core.clj names whose contract is NOT the language's (MEASURED during the port; THE DEFAULT CORE refers them into
  every source): `make-array` (wants a class), `aget`/`aset`/`alength`/`aclone` (reflective), `bytes` (a cast),
  `byte`/`char`/`int`/`long`/`double` (checked casts), `hash` (hasheq), `read-string`, `format`, `into-array`,
  `object-array`, `int-array`, `double-array`. Where the language's behavior is meant, keep the name for the source:
  `(:refer-clojure :exclude [aget aset make-array …])` in the ns form, the call bare (vs.main.read/own-names: an
  excluded name is not referred, so the language's fn answers). NOT `vs.core/aget`: a qualified `vs.core/<name>`
  resolves only for the names analyzer.vs num-full-name routes (the arithmetic and casts — `vs.core/byte`, `vs.core/long`
  — the number predicates, `read-string`, `parse-double`); `vs.core/aget` is an unresolved callee (MEASURED: the
  front's link, 358 sites). And a `vs.*` namespace gets no Java prelude (analyzer.vs java-lowering?): `System/…`,
  `Thread/…` go through an alias of the bare arm namespace, `(:require [System :as System])`, as java.lang.System's
  shim reaches them; `Math/` has no arm — `js/Math.floor`, or `(== x (double (long x)))` for an integral test.
- `/` meaning a double: `(/ (double a) b)`; meaning floor: `quot`.
- 32-bit wraparound arithmetic (hashes: FNV, sha256, xxh): `unchecked-*` + `(bit-and … 0xffffffff)`; a shift whose
  32-bit meaning matters: mask explicitly.
- then DELETE the language marker from the ns form (the file is a user namespace on core.clj).
Order (each step verified before the next): (a) the front's own files (`src/vs/main/*`, `src/vs/main.vs`,
`src/vs/file.vs`, `src/vs/repl/*`, and every `src/vs/toolchain/*` the front requires: `vs compile src/vs/main/front.vs
--print-sources`); (b) `toolchain/eval-any.vs`'s closure; (c) the tools `vs build` runs (`toolchain/vs-build.vs` and
its closure: records, mint, session-start, byform-link/land tools); (d) the rest of `toolchain/`; (e) `src/java`,
`src/clojure/lang`, `src/edit`, `src/vs/*` libraries. Parallel agents per directory work; give each these rules.

## Verification (the done bar)
1. The front chain: the cached front (old rule) cannot build the new front (its attach trips) — bootstrap gen1 under
   `VS_CORE=vs VS_UPGRADE=1 bin/vs --version`; gen2 = gen1 `bin/vs compile src/vs/main/front.vs -o gen2.wasm` (MEASURED
   before the port: 742 s, 27.6 MB, 5,828 `cohost.core/` rows); gen3 = gen2 run natively (`src/engine/aot/out/vs-aot
   --host --inherit-env --env VSROOT=$PWD --env PWD=$PWD --env VS_FRONT=gen2.wasm --dir /::/ gen2.wasm compile
   src/vs/main/front.vs -o gen3.wasm`); `cmp gen2 gen3` (wasm and names) must be equal. Needs defect 1 landed.
2. Same output both ways: gen1 (VS core) and gen2 (core.clj) compile the same programs to byte-identical wasm.
3. `vs -e "(str #'map)"` → `#'clojure.core/map` (CORRECTED 2026-12-05: this line said `#'cohost.core/map`, which
   contradicts PLAN.md K6's "clojure.core is cohost.core" and is what the refer-only surface produces; K6-SCOPE.md);
   `(resolve 'clojure.core/map)` is the same var as `(resolve 'map)`; `` `map `` → `clojure.core/map`;
   `(map inc [1 2 3])` → `(2 3 4)`.
4. Named tests on the surface: `vs test main_test` (readers rows incl. the `$` exclusion), the spread/apply deftests,
   `ns_marker_*`, `vs test` of the touched tools' tests.
5. Install gen2 as the front + re-mint the seed (`src/vs/main/front.{wasm,names,sources}` — as `31d4cffe8`), and
   `toolchain/eval-entry.*`; then `toolchain/build-census.vs`, `build-lock.vs write /`, `build-gen.vs .`
   (`f90b25141`, `34201ec60`, `510514984`); `scripts/check-tier1` GREEN; push.
6. PLAN.md §4 results + `.work/status.md`.

## Notes
- Engine: build locally (`cc -o src/engine/aot/out/build src/engine/aot/build.c && src/engine/aot/out/build`), delete
  `src/engine/aot/out/pin.unpacked`, run with `VS_UPGRADE=1` so bin/vs does not fetch the pinned pack over it.
- One build per unit; heavy jobs alone in the background with a log. Native only for proofs/benches.
- Scratch from this session (`/tmp/claude-0/s/223034908747/scratchpad/`: gen/, k6b/, ea/) does not survive the box.
- MEASURED at handoff (2026-12-05 ~10:45 PM ET 12-04): `bin/vs compile toolchain/eval-any.vs` on the rebased tree
  exited 75 after 1,297 s — the cached front could not rebuild itself over the rebased sources ("the front was not
  rebuilt"), so no eval-any module exists yet. Start with the gen1 bootstrap (`VS_CORE=vs VS_UPGRADE=1 bin/vs
  --version`), then compile eval-any.
