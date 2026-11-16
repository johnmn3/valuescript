# eve-pin — point VS at the Eve release tip and measure what "VS is Eve" holds today

Lane M, phase 2. Started Nov 16 2026, 1:24 AM ET (clock read). Every claim is tagged **measured here** (command and
log), *read* (file:line at the pin) or *cited*. A section headed PENDING has not been measured yet.

## 0. Pins and tools (measured, Nov 16 2026 1:24–1:36 AM ET)

| tree | path | commit | commit date (ET) |
|---|---|---|---|
| ValueScript, this lane | `/home/user/valuescript` (branch `lane-m/vs-flat-analysis`) | `810a1d5f3` at start (product code = main `e62199fce` + the two gate fixes of `620dcabb8`) | — |
| Eve, public release | `/home/user/eve` | `4a921298168080c2af9f57fcfcdee2db570dec4c` | Nov 9 2026, 10:11 PM |
| Eve, release branch **pin** | `/home/user/eve-0932-pin` (detached) | `67fbb79bfd1fff421aa3410d9eba2731fe4b06b0` | Nov 15 2026, 11:27 PM |
| Eve, release branch **tip** (moving) | `git ls-remote origin refs/heads/release/eve-0.9.3.2` at 1:25 AM ET | `e3f43054bc6ce05aa36dc2105d72e7aeecd8006c` | Nov 16 2026, 12:37 AM |
| atom.broker main (reference) | `/home/user/atom.broker` | `e8b087ce309398d566d45e438706c292167aee0b` | Nov 14 2026, 9:19 PM |

- The jank lane's fix `aeea95040` ("flat arraycopy wall fix") IS an ancestor of the pin
  (`git merge-base --is-ancestor aeea95040 67fbb79bfd` → 0).
- The tip is 13 commits past the pin. Under `src/` and the `:vs` row's roots those commits touch 8 files
  (`git diff --numstat 67fbb79bfd e3f43054bc`): `src/eve/flat/{check +2/-1, contract +6/-2, freeze +87/-3, place +3/-3,
  sister +51/-1, transfer +5/-5}.cljc`, `src/eve/record.cljc +7/-1`, `src/eve/vec.cljc +37/-41`. `hosts.edn`, `bb.edn`
  and `test/eve/runner/vs_main.vs` are unchanged between pin and tip. Everything below is measured at the PIN.
- Tools on the PATH: wasmtime 45.0.1 · wabt `wasm2wat` 1.0.39 · babashka 1.13.229 · python3 with the `wasmtime`
  package 45.0.0 (no `xxhash` package) · node at `/opt/node22/bin/node`.
- **TOOLS finding**: the `vs` on the PATH is `/usr/local/bin/vs` → `/home/user/atom.broker/vs/bin/vs` — atom.broker
  main's VS, not this repository's. Every run below names `/home/user/valuescript/bin/vs` by path or puts
  `/home/user/valuescript/bin` first on the PATH.

## 1. What changed in Eve for VS (public `4a92129` → pin `67fbb79`)

Tool: `tools/evediff.py` and `tools/nsdiff.py` (read-only walks, sha256 per file). Full listings:
`tables/evediff-public-vs-pin.md`, `tables/nsdiff-public-vs-pin.md`. **Measured here.**

### 1.1 The `:vs` host row itself changed

`hosts.edn` `:vs` row: 16 roots in public, **18 at the pin**. Two roots are new, and one of them is not an adapter:

| root | public | pin |
|---|---|---|
| `apps/network-atoms/src` | absent | **position 1** (first) |
| `adapters/crypto/portable/src` | not in the row (the directory exists, 1 file) | position 16 |
| the other 16 (`adapters/slab-io/vs/src` … `adapters/journal-file/unsupported/src`) | positions 1–16 | positions 2–15, 17, 18, same order |

The row's comment is unchanged at the pin and at the tip (*read*, `hosts.edn:83-91` at the pin): "eve/deftype's
expansion waits on a builder carrying EM4's held half".

### 1.2 Files, per root

| root | identical | changed | added | removed | lines + | lines − |
|---|---:|---:|---:|---:|---:|---:|
| `src` | 26 | 35 | 33 | 47 | 16,191 | 14,414 |
| `apps/network-atoms/src` | 0 | 0 | 15 | 0 | 3,252 | 0 |
| `adapters/crypto/portable/src` | 1 | 0 | 11 | 0 | 1,413 | 0 |
| `adapters/codec/byte-array/src` | 0 | 1 | 0 | 0 | 16 | 4 |
| `adapters/process/vs/src` | 0 | 1 | 0 | 0 | 39 | 4 |
| `adapters/coll/protocols/src` | 0 | 1 | 0 | 0 | 61 | 23 |
| the 12 other adapter roots of the row | 1 each | 0 | 0 | 0 | 0 | 0 |

Three movements explain most of it:

1. **`eve.net.*` left `src/`.** 26 files are gone from `src/eve/net/` (only `bytes.cljc` and `u64.cljc` stay, both
   identical). 15 of them are now under `apps/network-atoms/src/eve/net/` (atom, blobs, broker, broker_disk, codec,
   crypto, gateway, graft, pages, platform, presign, run, snapshot, store, wire) and 11 under
   `adapters/crypto/portable/src/eve/net/` (aes, bignum, bigops, ed25519, edwards, ell2, gcm, portable_crypto, sha256,
   sha512, xxh3).
2. **`eve.flat` arrived**: `src/eve/flat.cljc` (94 lines) and 16 files under `src/eve/flat/` (10,733 lines).
3. **`eve.aegis.*` (10 files), `eve.rrb-vector.*` (8), `eve/deftype/{int_map,rb_tree}.cljc` and
   `eve/shared_atom.cljs` left `src/`**; 16 other files were added (`numeric.cljc` 1,714 lines, `record.cljc`,
   `dataset/batch.cljc`, `deftype_proto/{emission,type_io}.cljc`, `type_readers.cljc`, `compare`, `edn`, `uuid`, …).

### 1.3 The namespaces VS reads or compiles

| namespace | public | pin | change |
|---|---|---|---|
| `eve.hamt-util` (the SHIPPED kernel set) | `src/eve/hamt_util.cljc` 726 lines | same path | **identical** |
| `eve.host`, `eve.encoding`, `eve.int32` (what the shipped set's compile also composes) | adapters, `.vs` | same paths | **identical** |
| `eve.net.u64`, `eve.net.bytes` | `src/eve/net/` | same paths | identical |
| `eve.net.xxh3` | `src/eve/net/xxh3.cljc` | `adapters/crypto/portable/src/eve/net/xxh3.cljc` | identical, **moved root** |
| `eve.net.codec` | `src/eve/net/codec.cljc` 1,097 lines | `apps/network-atoms/src/eve/net/codec.cljc` 1,109 lines | **changed +14/−2, moved root** |
| `eve.net.snapshot` | `src/eve/net/snapshot.cljc` 140 lines | `apps/network-atoms/src/…` 129 lines | **changed +61/−72, moved root** |
| `eve.net.atom` | `src/…` 476 lines | `apps/network-atoms/src/…` 448 lines | changed +206/−234, moved root |
| `eve.net.graft`, `.pages`, `.wire`, `.sha256`, `.portable-crypto` | `src/eve/net/` | moved root | identical |
| `eve.map` | 1,827 lines | 1,892 lines | changed +96/−31 |
| `eve.set` | 1,108 lines | 1,154 lines | changed +61/−15 |
| `eve.vec` / `eve.list` | 1,012 / 464 | 1,013 / 477 | changed +4/−3 · +21/−8 |
| `eve.atom` | 1,772 lines | 2,131 lines | changed **+391/−32** |
| `eve.stm` / `eve.tally` / `eve.mem` | 971 / 574 / 387 | 997 / 749 / 452 | changed +59/−33 · **+180/−5** · +71/−6 |
| `eve.slab-io`, `eve.types`, `eve.region` (VS adapters, `.vs`) | adapters | same | identical |
| `eve.process` (VS adapter, `.vs`) | 50 lines | 85 lines | changed +39/−4 |
| `eve.codec` (byte-array adapter) | 800 lines | 812 lines | changed +16/−4 |
| `eve.core` (the protocols adapter VS uses) | 352 lines | 390 lines | changed +61/−23 |
| `eve.deftype` | 47 lines | 66 lines | changed +36/−17 |
| `eve.deftype.macros` / `.registry` | 183 / 189 | 235 / 249 | changed +75/−23 · +68/−8 |
| `eve.deftype.slab-runtime`, `eve.deftype-proto`, `eve.deftype-proto.coalesc`, `eve.platform` | — | — | identical |
| `eve.deftype-proto.alloc` | 1,733 lines | 2,017 lines | changed **+295/−11** |
| `eve.deftype-proto.macros` | 135 lines | 409 lines | changed **+287/−13** |
| `eve.deftype-proto.sio` | 419 lines | 637 lines | changed +223/−5 |
| `eve.deftype-proto.{data,proto-map,serialize,vocab}` | — | — | changed +43/−5 · +40/−0 · +50/−3 · +85/−27 |
| `eve.deftype-proto.emission`, `.type-io`, `eve.record` | absent | present | **added** |
| `eve.dataset` / `eve.array` | 275 / 1,012 | 288 / 920 | changed +36/−23 · +67/−159 |
| `eve.flat` and the 16 `eve.flat.*` | absent | present | **added** |

What VS's own sources read from the Eve tree today (*read*, `grep` over `src/`): `vs.net.blob-io` requires
`eve.net.codec` (`src/vs/net/blob_io.vs:35`); `vs.net.remote-atom` requires `eve.net.snapshot`, `eve.net.codec`,
`eve.net.bytes` (`remote_atom.vs:38-40`); `vs.eve-disk` requires `eve.tally`, `eve.deftype-proto.alloc`, `eve.slab-io`
(`eve_disk.vs:46-48`). **Correction to the phase-1 report**: it called `vs.eve-disk` "Eve's cross-process disk format
written again, byte for byte" — the format code is, but its reclamation is canonical Eve read from the Eve tree
(`eve_disk.vs:37-45`: "Reclamation is eve's own code, read as-is"). So every one of those seven Eve namespaces is one
whose public → pin change VS meets the moment the Eve root moves: four of them changed (`eve.net.codec`,
`eve.net.snapshot`, `eve.tally`, `eve.deftype-proto.alloc`) and two of those moved root (`eve.net.codec`,
`eve.net.snapshot`).

### 1.4 What the pin changes in MEANING for VS (read at `67fbb79`)

1. **Flat is inside Eve's core at the pin, not beside it.** Both type macros require the flat sister registry
   (`src/eve/deftype.cljc:36-39`, `src/eve/deftype_proto/macros.cljc:27-39`), and on the branch VS reads the sister
   requires the chunk (`src/eve/flat/sister.cljc`, `#?@(:cljd [] :clj [[eve.flat.chunk]])`). `eve.tally` knows a
   `:frozen` block kind (`tally.cljc:124`), `eve.deftype-proto.{alloc,serialize,sio}` name `eve.flat.sister` /
   `eve.flat.source`, and `eve.atom`'s deref delivers flat through a hook `eve.flat.freeze` registers at load
   (`atom.cljc:962-1010`, `freeze.cljc:643`). So any host that compiles Eve's types at this pin compiles the flat
   chunk with them: a probe requiring only `eve.deftype` composes 49 files, 785 KB of Eve
   (`tables/compose-chain-pin.md`).
2. **The two sister types are generated only where a host's `eve.types` adapter has `flat-type`**
   (`src/eve/deftype_proto/emission.cljc:102-111`: `(when-let [st (resolve 'eve.types/flat-type)] (st ctx))`; "a host
   whose eve.types has no flat-type realizes no class … the type registers its layout alone"). At the pin two adapters
   have it: `adapters/types/jvm/src/eve/types.clj:81-87` and `adapters/types/js/src/eve/types_js.cljc`. **VS's adapter,
   `adapters/types/vs/src/eve/types.vs`, has none — it is byte-identical to the public release's** (§1.2). So even with
   everything else working, an `eve/deftype` on VS would register a layout and get no flat class.
3. **The flat handles are JVM classes on the branch VS reads.** `eve.flat.chunk`'s handle constructors are stubbed
   off by name on `:jank`, `:bb` and `:glj` ("eve.flat handles are not available on this host yet",
   `chunk.cljc:2331-2432`); VS has no feature of its own, reads `:clj` (`src/vs/reader.vs:1602-1617`,
   `docs/semantics.md:85-91`), and so meets the JVM's realisation: `definterface`, `deftype`s over
   `clojure.lang.{Counted, Indexed, ILookup, Seqable, IHashEq, IObj, Associative, IReduce, …}`, and two `proxy`s of
   `clojure.lang.APersistentMap` / `APersistentSet`, written by two macros (`defseqhandle`, `defmapproxy`). Eve's own
   VS doc says what VS does with such a type: "VS's core never reaches a type's interfaces … `count` and `seq`
   refuse, `get` answers nil, `=` is identity" (`doc/hosts/valuescript.md:60`, measured Oct 19; re-measured below).
4. **The network wire moved a generation.** `eve.net.snapshot` at the pin writes VERSION 3 references to *trunk
   images* (`eve.codec/value->eve-bytes` of the whole collection) and refuses a v2 reference
   (`apps/network-atoms/src/eve/net/snapshot.cljc:3-17,24,79-82`: ":legacy-band-root"); the public release's writes
   v2 references to `eve.net.codec` band roots. `vs.net.remote-atom` is written against v2 ("every block
   eve.net.codec's image … level by level (the keys an image names: eve.net.codec/child-keys)",
   `src/vs/net/remote_atom.vs:20-27`). Every name VS calls still exists at the pin (`snapshot`, `value-of`,
   `ref-keys`, `ref?`, `entries`, `MAGIC`; `band-of`, `child-keys`, `map-of-bands`; `read-u32le`, `unhex` — checked by
   name), but what `:blocks` holds changed, and `eve.net.snapshot` now requires `eve.codec` and `eve.host`.
5. **Eve's macro surface on the branch VS reads: 33 `defmacro` forms in 13 files** under `src/` and the `:vs` row
   (`tools/cljsel.py` selection, then a count): `eve.thread` 8, `eve.host` (VS adapter) 4 — one of which writes about
   55 more —, `eve.alpha` 4, `eve.deftype` 3, `eve.deftype-proto.macros` 3, `eve.flat.chunk` 2, `eve.stm` 2,
   `eve.type` 2, and one each in `eve.core`, `eve.flat.stream`, `eve.guard`, `eve.protocol`, `eve.record`.
6. **Eve's own VS seat lost three of its test namespaces' root.** `test/eve/runner/vs_main.vs` (identical in both
   trees) requires `eve.net.wire-test`, `eve.net.remote-atom-test`, `eve.net.broker-test`; at the pin those files
   are under `apps/network-atoms/test/eve/net/`, and `bb.edn:77` composes `test:vs`'s roots as
   `(roots :vs "adapters/slab-io/test" "test")` — the bb and nbb tasks carry `"apps/network-atoms/test"`
   (`bb.edn:40,43,55,60`), `test:vs` does not.

## 2. `toolchain/eve-kernel` and `VS_EVE_ROOT`

### 2.1 What was read

- The launcher finds Eve as `${VS_EVE_ROOT:-<vsroot>/../eve}` and appends, LAST among the library roots, Eve's `src`
  and then every root of its `hosts.edn` `:vs` row that is a directory (*read*, `scripts/vs-wasm-leg:762-775`
  `eve_vs_roots`; `lib_roots` `:744-766`).
- `toolchain/eve-kernel` hard-wired `E="$R/eve"` (the directory beside the VS tree), read only the row's roots that
  START WITH `adapters/` (`grep -o '"adapters/[^"]*"'`), put them — and then `E/src` — FIRST (`VS_CLJ_ROOTS`), and
  left the launcher's own Eve root at its default (*read*, `toolchain/eve-kernel:20,33-38` before the edit).
- Its work directory must lie under the VS tree's PARENT (`:28`): `wasmtime --dir "$R::/"` hands the driver paths
  relative to it. The Eve tree itself is read only by bash (the launcher concatenates the libraries into a prelude
  file under `$TMPDIR`), so it may be anywhere.

### 2.2 The hazard the old script had at the release pin (read, then the edit)

At the pin the row opens with `apps/network-atoms/src` — where `eve.net.codec`, `eve.net.snapshot` and `eve.net.atom`
now live. The old regex drops that root. With `E` pointed at the pin by any means short of exporting `VS_EVE_ROOT`,
a set that needs `eve.net.codec` (the codec set) would not find it under the pin's roots and would fall through to
the launcher's own default Eve tree — **the public `eve.net.codec` compiled into a module otherwise made from the
pin: two Eve trees in one kernel module, silently.**

**Measured** (`tools/equiv.sh /home/user/eve-0932-pin`, `logs/equiv-pin.log`, 1:52:14–1:58:24 AM ET — the roots as the
script computed them before the edit, launcher's Eve root at its default, against the roots after it):

| set | prelude with the OLD roots, aimed at the pin | prelude with the edit | reading |
|---|---|---|---|
| shipped | `vs1-prelude-220801297` | the same | the same bytes as the PUBLIC tree's (§2.3): the four Eve files it composes are identical in both trees |
| xxh3 | `vs1-prelude-540811741` | the same | the same bytes as the public tree's (`eve.net.xxh3` moved root, unchanged) |
| codec | `vs1-prelude-866387047` — **the public tree's prelude, byte for byte** | `vs1-prelude-978616920` (313,835 B, 17 pieces from the pin) | the old script aimed at the pin composes the PUBLIC `eve.net.codec` |
| coll | `vs1-prelude-828986745` | the same | 115 pieces, 1,375,456 B, 53 from the pin (public: 98 pieces, 1,073,449 B) |
| atom | `vs1-prelude-4093812457` | the same | 127 pieces, 1,589,346 B, 65 from the pin (public: 111 pieces, 1,260,446 B) |
| types | `vs1-prelude-1048950713` | the same | 102 pieces, 1,132,341 B, 45 from the pin (public: 50 pieces, 612,021 B) — at the pin `eve.deftype` pulls the flat sister and the chunk in |

### 2.3 The edit (banked with these notes)

`toolchain/eve-kernel`, 5 changes over two commits (`9ab0acd1a`, `f0cea5e34`), 26 insertions / 6 deletions against
main:

1. `E="${VS_EVE_ROOT:-$R/eve}"`, made absolute, and **exported** as `VS_EVE_ROOT` — so the launcher that composes each
   set's compile reads the same tree.
2. `host_roots` reads EVERY root of the `:vs` row (`grep -o '"[^"]*"'`), as the launcher does.
3. A `--check` no longer `mkdir -p`s the module's directory in the tree (three sets have no committed module, and a
   check created `test-kernels/{coll,atom,types}/vs/eve_kernel_test/` as empty directories).
4. A `--check` keeps the module it regenerated as `<work>/regen-<set>.vs`, so a STALE verdict's difference can be read.
5. `EVE_KERNEL_TRIAL` — one more row of the set table, taken from the environment and only with `--check`: a trial set
   is regenerated and reported, never written into the tree (§5.6 uses it for the flat namespaces).

**Default behaviour unchanged — measured** (`tools/equiv.sh /home/user/eve`, `logs/equiv-public.log`, 1:26–1:31 AM ET):
for the default tree the row's roots are the same list (16 roots, all `adapters/…`), and for each of the six sets the
prelude the launcher composes for the set's probe is the same file before and after the edit — the launcher names a
prelude directory by the checksum of its content:

| set | prelude, before | prelude, after | pieces | bytes | pieces from the Eve tree |
|---|---|---|---:|---:|---:|
| shipped | `vs1-prelude-220801297` | same | 8 | 130,056 | 4 |
| xxh3 | `vs1-prelude-540811741` | same | 2 | 12,800 | 2 |
| codec | `vs1-prelude-866387047` | same | 33 | 312,866 | 17 |
| coll | `vs1-prelude-257026448` | same | 98 | 1,073,449 | 48 |
| atom | `vs1-prelude-4215943083` | same | 111 | 1,260,446 | 58 |
| types | `vs1-prelude-854697974` | same | 50 | 612,021 | 25 |

(One `--print-argv compile` costs about 20 s of bash on this box — the library chain is resolved in the shell.)

### 2.4 `--check` per set, both trees

Runner: `tools/ek-check.sh <label> <eve-root> <set>` (one `toolchain/eve-kernel --check --set <set>`, its own work
directory under `.work/eve-pin/`), each run alone behind the lane's lock. **Measured here.**

**The shipped set (`eve.hamt-util` → `src/vs/kernel/wasm/eve_hamt_util.vs`) is neither FRESH nor STALE: the generator no
longer runs — against either Eve tree.**

| set | Eve tree | verdict | wall | first refusal |
|---|---|---|---:|---|
| shipped | public `4a92129` | **FATAL** (rc 1) | 71 s | `X 2 0 1649 macroexpand: the macro eve.host/defcore is not loaded — a user macro expands only through its own fn, loaded into the running compiler (THE SESSION; the CLI's session compile); this compile loaded n` (the compiler cuts an `X` row at 211 bytes: the sentence ends "loaded none") |
| shipped | pin `67fbb79` | **FATAL** (rc 1) | 29 s | the same row, the same page count |

(`logs/ek-pub-shipped.log` 1:44:56–1:46:07 AM ET; `logs/ek-pin-shipped.log` 1:47:04–1:47:33 AM ET; VS tree
`5d3d790e2` — product code and builder unchanged from `e62199fce`.)

- The refused form is `(defcore)` in Eve's own ValueScript core adapter, `adapters/core/vs/src/eve/host.vs:24-45`
  (*read*; the file is identical in both trees): `eve.host` writes its whole vocabulary — `aget`, `aset`,
  `byte-array`, `unchecked-int`, `volatile!`, `locking`, `field`, … — as macros, by one macro that writes the others.
  Its own docstring says why: "VS's macro evaluator runs a macro body over special forms, macros and clojure.core
  fns".
- VS's compiler at this pin has no macro evaluator (*read*, `src/vs/analyzer.vs:9238-9247`, `:9471-9488`): "THE MACRO
  EVALUATOR, which interpreted the arities, is deleted (U2.5, D3-35) … A host that loaded nothing — the stock wasmtime
  CLI's batch compile — refuses the call, named." A user macro expands only by calling its own compiled fn, loaded
  into the running compiler — which only THE SESSION (the REPL) and the launcher's session compile
  (`VS_CLI_HOST=embed VS_CLI_COMPILE=session`, `scripts/vs-wasm-leg:2205-2235`) do.
- Re-derived without Eve (`logs/p-user-macro.log`, 1:46:23 AM ET, fresh scratch directory): a three-form program —
  `(defmacro twice [x] (list 'do x x))` and one call — compiled by `bin/vs compile` exits 75 in 2 s with
  `X 2 0 1393 macroexpand: the macro mp.main/twice is not loaded …`. The cost-model seat measured the same refusal
  independently (`spikes/cost-model/NOTES.md` §2, §9).
- `toolchain/eve-kernel` runs the batch compile directly (`compile pair`, `:83-93`), so every set whose compile
  composes `eve/host.vs` stops there. *Read* (`tools/chain.py`, a static walk of the `:clj`-selected ns forms): 20 of
  the 24 Eve namespaces probed below compose it; of the six sets only xxh3 does not.
- **What it means for the kernel.** The committed `eve_hamt_util.vs` (115 forms, 642,522 B, sha256 `0f0f591fa5ea2efa…`)
  was generated by a builder that still had the macro evaluator. It is spliced into `kernel.wasm` by `kernel.vs:47`,
  and no gate checks it: `eve-kernel --check` is named by `scripts/check-extcid-consts:84-87` as what holds the module
  "byte for byte to eve's source", but neither `scripts/gate-battery` nor the pre-commit hook runs it, or
  `test/eve-kernel/run` (*read*, `grep -rn eve-kernel scripts/ toolchain/`; §3.3 runs the latter by hand). Since
  `eve.hamt-util`, `eve.host`, `eve.encoding` and `eve.int32` are byte-identical in the two Eve trees (§1.3), the
  module regenerated from the pin would be the module regenerated from the public tree — **moving the Eve pin forces
  no kernel rebuild for the shipped set** — but that is an argument from identical inputs, not a FRESH verdict: no
  verdict can be had until the generator's compile expands Eve's macros again. A STALE verdict, when one can be had,
  costs a kernel landing: `eve-kernel` rewrites the module (a kernel source), then `kernel-rebuild` → linkstream → link
  → land, 2,022 s on the ledger (`toolchain/prices.tsv` rows `landing-kernel` = 1,236 + 4 + 347 + 435; the control
  kernel rebuild measured on this box by the lane was 324 s, `STATUS.md` Nov 16 12:17 AM ET).

**The session posture, measured, and the plan's own record of why.**

| program | posture | result | wall | log |
|---|---|---|---:|---|
| `(ns mp.main)` · `(defmacro twice [x] (list 'do x x))` · `(twice (println "expanded"))` | the default compile | `X 2 0 1393 macroexpand: the macro mp.main/twice is not loaded …`, rc 75 | 2 s | `logs/p-user-macro.log` |
| the same three forms | `VS_CLI_HOST=embed VS_CLI_COMPILE=session` (the C embedder, `session lazy macros`) | the macro's load answers (`R 1 2 … #'mp.main/twice`), then the image spins — resident set growing about 10 MB a second to 2 GiB — and ends `vs-embed: image trapped: wasm trap: wasm unreachable instruction executed`, rc 1 | 215 s | `logs/p-user-macro-session.log` |

- The cost-model seat saw the same trap on a different 12-line program (3 min 43 s, `spikes/cost-model/NOTES.md` §5):
  two seats, two programs, fresh scratch each.
- *Cited* — the plan's own ledger names both halves (atom.broker `e8b087ce`,
  `docs/port-gap-closure/coordination/reports/model-migration-audit-STATUS.md`): "`vs compile` / `vs run` / `vs test`
  under the stock wasmtime CLI expand user macros ONLY through mx-eval today. With mx-eval deleted, the 14 test
  files' and the 7 src files' defmacros stop compiling unless those verbs move onto the C embedder AND the batch
  compile loads a defmacro before the forms after it" (`:15868-15871`, Oct 31), and "the builder the CLI runs must
  be a `:redef` link (on the shipped `:direct` pair every load traps …) — a landing decision" (`:17657-17659`;
  again `:17935-17936`). The macro evaluator was then deleted (the operator's D3-35, "G3 ONE COMPILER", `:12818`),
  and the shipped pair is `:direct` (`docs/procedure.md` §1 step 1: "The shipped pair stays `:direct`"). Eve's VS
  adapter is not among "the 14 test files and the 7 src files" that entry counted: it lives in the Eve tree.
- The session compile itself works: the same posture on a program with NO macro — `(defn f [x] (+ x 1))` and a
  `println` — compiles in 2 s and runs (`no macro 42`; `logs/c-session-nomacro.log`, 2:11 AM ET). And Eve's own
  adapter under it ends the same way as the three-form program: a probe requiring only `eve.host` loads
  `#'eve.host/defcore`, spins to 2 GiB and traps, rc 1 after 217 s (`logs/p-eve.host-session.log`).
- So at this pin **a user macro has no working compile on the shipped CLI**: the default compile refuses it by rule,
  and the session compile needs a `:redef`-linked builder that is not installed (none on this box: the lane's control
  link reproduced the `:direct` builder; making one is a `byform-link`, excluded from this round). Not re-run on a
  `:redef` image — an open item.

**Every set, both trees** (the log of each run is `logs/ek-<tree>-<set>.log`; filled as the batch drains):

<!--GEN:ek-->
| set | committed module | Eve tree | verdict | wall | what it printed |
|---|---|---|---|---:|---|
| shipped | `src/vs/kernel/wasm/eve_hamt_util.vs` (642,522 B) | `4a92129` | **FATAL** (rc 1) | 71 s | `EVE-KERNEL: FATAL shipped: compile pair: X 2 0 1649 macroexpand: the macro eve.host/defcore is not loaded — a user macro expands only through its own fn, loaded into the running compiler (THE SESSION; the CLI's session compile); this compile loaded n` |
| shipped | `src/vs/kernel/wasm/eve_hamt_util.vs` (642,522 B) | `67fbb79bf` | **FATAL** (rc 1) | 29 s | `EVE-KERNEL: FATAL shipped: compile pair: X 2 0 1649 macroexpand: the macro eve.host/defcore is not loaded — a user macro expands only through its own fn, loaded into the running compiler (THE SESSION; the CLI's session compile); this compile loaded n` |
| xxh3 | `test-kernels/xxh3/…/eve_net.vs` (262,669 B) | pub | (no result yet) | | |
| xxh3 | `test-kernels/xxh3/…/eve_net.vs` (262,669 B) | pin | (no result yet) | | |
| codec | `test-kernels/codec/…/eve_codec.vs` (466,091 B) | pub | (no result yet) | | |
<!--/GEN:ek-->

## 3. VS tests that need Eve roots

### 3.1 Which tests those are (read)

`tools/eve-tests.py` follows each test file's requires through VS's own `src/` and reports the namespaces that have no
file there and start with `eve.` — they can only come from the Eve tree. **15 test files** compose Eve, through three
VS namespaces:

| VS namespace | Eve namespaces it requires | test files |
|---|---|---|
| `vs.net.blob-io` (and `vs.net.walk`, which requires it) | `eve.net.codec` | `blob_enc`, `merkle_diff`, `merkle_sorted`, `net_load`, `net_run`, `net_walk`, `tl_01b_blob_roundtrip`, `tl_01c_blob_sha_index`, `tl_01d_blob_missing_error` (9) |
| `vs.net.remote-atom` | `eve.net.snapshot`, `eve.net.codec`, `eve.net.bytes` | `net_remote_atom`, `shape_int64`, `shape_list`, `shape_map`, `shape_vector` (5) |
| `vs.eve-disk` | `eve.tally`, `eve.deftype-proto.alloc`, `eve.slab-io` | `eve_disk` (1) |

(A sixteenth, `src_registry_test.vs`, requires `eve.text` — the `libs/eve-text` library beside a monorepo's `vs/`, not
the Eve tree; there is no `libs/` beside this checkout.) None of the fifteen is in the suite's receipt
(`.vs-test-receipt.json`: 117 files, measured Oct 4 2026), so no banked expectation exists for them. `eve_wire_test`,
`net_snapshot_test` and `net_graft_test` compose no Eve namespace (`vs.net.eve-wire`, `vs.net.snapshot` and
`vs.net.graft` are VS's own).

### 3.2 The pass / fail table

`tools/eve-tests-run.sh <label> <eve-root>`: the shipped CLI's own test verb over the fifteen files,
`VS_EVE_ROOT` at each tree, each file's compile and run bounded at 600 s (the verb's default is 60 s), run from a
scratch directory holding a copy of `test/vs/fixtures` (the tests read fixtures by a path relative to the working
directory). The verb's own verdict lines:

<!--GEN:tests-->
```
tests-pub: NOT RUN
tests-pin: NOT RUN
tests-shim-pub: NOT RUN
tests-shim-pin: NOT RUN
```
<!--/GEN:tests-->

### 3.3 The eve-kernel test sets' own checks

| check | what it runs | result |
|---|---|---|
| `test/eve-kernel/run` | each case of `hamt_util.cases` answered by the `eve.hamt-util` functions INSIDE the committed `kernel.wasm` (sha256 `950b8a43…`), against `hamt_util.expected` (Eve's answers on the JVM, committed) | **`EVE-KERNEL hamt-util: 39/39 cases answer as the JVM`**, rc 0, 0.39 s (`logs/kernel-eve-run.log`, 2:20 AM ET; a light check, run outside the lock) |

So for the one Eve namespace that ships inside the kernel, "the same code on the inside" holds by execution: the
kernel's copy answers as Eve's reference host answered. It does not depend on the Eve tree (no Eve file is read).

The rest (`tools/ek-tests.sh`): the JVM answers re-derived from each Eve tree and compared with the committed
`.expected` files, the test kernels `run-xxh3` / `run-codec` need, `run-values` and `run-colls`:

<!--GEN:ek-tests-->
```
NOT RUN
```
<!--/GEN:ek-tests-->

## 4. Eve's own VS seat (`bb test:vs`) at the pin

Runner: `tools/bb-test-vs.sh <eve-tree> <label>` — a COPY of the tree under the scratch directory (the pinned tree
gains no `target/`), `/home/user/valuescript/bin` first on the PATH (the `vs` otherwise on the PATH is atom.broker
main's, §0), `VS_EVE_ROOT` naming the copy (the launcher appends its own Eve roots after the task's `VS_CLJ_ROOTS`;
unset, they would be the public tree beside the VS tree). babashka 1.13.229, wasmtime 45.0.1. **Measured here.**

| run | Eve tree | result | wall | the task's output |
|---|---|---|---:|---|
| `bb test:vs`, as the task is written | pin `67fbb79` | **FAILS, rc 75 — no summary line; nothing compiled** | 35 s | `X 2 0 0 Could not locate eve/net/wire_test.vs, eve/net/wire_test.clj, eve/net/wire_test.cljc or eve/net/wire_test.cljs on the library roots: no source for namespace eve.net.wire-test (required by vs_main.vs)` · `Error while executing task: test:vs` |

(`logs/bbvs-pin.log`, 2:01:29–2:02:04 AM ET.) This is §1.4 item 6, executed: the runner still requires three
`eve.net.*-test` namespaces whose files moved to `apps/network-atoms/test/`, and `bb.edn:77` does not give the VS seat
that root. An Eve-side defect of the release branch, one line.

The diagnostic run past it (the missing root handed to the launcher as `VS_LIB_ROOTS`; the task's own roots
untouched) and the public release's run, as printed:

<!--GEN:seat-->
```
--- bbvs-pin
    BB-TEST-VS label=pin source=/home/user/eve-0932-pin (67fbb79bf) copy=<scratch>/eve-pin/bbvs-pin-1794812489/eve vs=/home/user/valuescript/bin/vs (36d296eed) bb=babashka v1.13.229 wasmtime=wasmtime 45.0.1 (83166ba31 2026-06-05)
    X 2 0 0 Could not locate eve/net/wire_test.vs, eve/net/wire_test.clj, eve/net/wire_test.cljc or eve/net/wire_test.cljs on the library roots: no source for namespace eve.net.wire-test (required by vs_main.vs)
    Error while executing task: test:vs
    BB-TEST-VS rc=75 wall=35s wasm=none
bbvs-pin-diag: NOT RUN
bbvs-pub: NOT RUN
```
<!--/GEN:seat-->

## 5. Flat on VS, per namespace

Runner: `tools/flat-probe.sh <namespace> <eve-root> <label>` — a one-line program `(ns flatprobe.main (:require
[<namespace>]))` in a fresh scratch directory, compiled by the shipped CLI (`bin/vs compile probe.vs -o probe.wasm`)
with `VS_EVE_ROOT` at the pin; when it links, the module is run. Each run alone behind the lane's lock. The whole
composition a probe makes (files, bytes, absent namespaces — none) is `tables/compose-chain-pin.md`; what stands behind
each first refusal, counted in the branch VS reads, is `tables/behind-the-refusal.md`. **Measured here**; rows marked
PENDING are queued.

### 5.1 A flat HANDLE in miniature (no Eve at all) — measured first, because every flat read depends on it

`probes/jvm/handle.vs`: a `deftype` over a byte array implementing the `clojure.lang` interfaces Eve's JVM flat handles
implement (`Counted`, `Indexed`, `ILookup`, `Seqable`, `IHashEq`, `Object`'s `equals` / `hashCode` / `toString`), then
read through `clojure.core`'s own vocabulary — what a delivered flat value has to answer. Compiles (12 s, 2,515,213 B)
and runs (`logs/j-handle.log`, 2:05:54 AM ET):

| call | ValueScript answers | the type's own method says |
|---|---|---|
| `(.count r)` — the method, called directly | `3` | 3 |
| `(count r)` | **throws** `count not supported on this type: Row` | 3 |
| `(nth r 1)` | `6` | 6 |
| `(get r :first)` | **`nil`** | 5 |
| `(:first r)` | **`nil`** | 5 |
| `(seq r)` | **throws** `Don't know how to create ISeq from: jvmprobe.handle.Row` | (5 6 7) |
| `(first r)` | **`nil`** | 5 |
| `(reduce + 0 r)` | **throws** `Don't know how to create ISeq from: object` | 18 |
| `(= r r2)` (equal bytes, a declared `equals`) | **`false`** | true |
| `(hash r)` | `42` | 42 |
| `(str r)` | `"Row!"` | "Row!" |
| `(counted? r)` | **`false`** | true |
| `(instance? clojure.lang.Counted r)` | `true` | true |

So today a flat value realised the way Eve's `:clj` branch realises it would answer `nth`, `hash`, `str` and
`instance?`, and nothing else of the core vocabulary: `count`, `get`, a keyword call, `seq`, `first`, `reduce` and `=`
do not reach a deftype's interface methods. Eve's own VS note says the same of Oct 19 ("VS's core never reaches a
type's interfaces", `doc/hosts/valuescript.md:60`) — which is why Eve's VS types adapter translates every interface
onto `eve.core`'s protocols, and why Eve code on VS calls `eve.core`'s functions. A *user's* `(:score row)` on a
delivered flat value is `clojure.core`'s.

### 5.2 The require probes

One row a namespace: the one-line program, `VS_EVE_ROOT` at the pin, the shipped CLI as it is. "wall" is indicative
only (up to three probes shared the box under one lock hold). The refusal sentence, the same in every refused row and
cut by the compiler at 211 bytes, is: `… is not loaded — a user macro expands only through its own fn, loaded into the
running compiler (THE SESSION; the CLI's session compile); this compile loaded none`.

<!--GEN:probes-->
| namespace | compiles? | wall s | first refusal, as printed | class | the run |
|---|---|---:|---|---|---|
| `eve.flat` | **yes** (1,218,162 B) | 5 | — | — | rc 0: `LOADED eve.flat` |
| `eve.flat.source` | **yes** (1,351,843 B) | 7 | — | — | rc 0: `LOADED eve.flat.source` |
| `eve.flat.sio` | **no** (rc 75) | 113 | `X 2 0 2049 macroexpand: the macro eve.host/defcore is not loaded — …` | macro — Eve's VS adapter `eve.host` | — |
| `eve.flat.contract` | **yes** (1,333,102 B) | 10 | — | — | rc 0: `LOADED eve.flat.contract` |
| `eve.flat.image` | NOT RUN | | | | |
| `eve.flat.chunk` | **no** (rc 75) | 145 | `X 2 0 2321 macroexpand: the macro java.lang.Double/def-nan is not loaded — …` | macro — VS's own `java/lang/Double.vs` | — |
| `eve.flat.check` | **no** (rc 75) | 77 | `X 2 0 1713 macroexpand: the macro eve.host/defcore is not loaded — …` | macro — Eve's VS adapter `eve.host` | — |
| `eve.flat.build` | NOT RUN | | | | |
| `eve.flat.place` | **no** (rc 75) | 148 | `X 2 0 2209 macroexpand: the macro java.lang.Double/def-nan is not loaded — …` | macro — VS's own `java/lang/Double.vs` | — |
| `eve.flat.freeze` | NOT RUN | | | | |
| `eve.flat.sister` | **no** (rc 75) | 207 | `X 2 0 2497 macroexpand: the macro java.lang.Double/def-nan is not loaded — …` | macro — VS's own `java/lang/Double.vs` | — |
| `eve.flat.column` | **no** (rc 75) | 71 | `X 2 0 2097 macroexpand: the macro java.lang.Double/def-nan is not loaded — …` | macro — VS's own `java/lang/Double.vs` | — |
| `eve.flat.container` | **no** (rc 75) | 59 | `X 2 0 1889 macroexpand: the macro eve.host/defcore is not loaded — …` | macro — Eve's VS adapter `eve.host` | — |
| `eve.flat.io` | **no** (rc 75) | 174 | `X 2 0 2433 macroexpand: the macro java.lang.Double/def-nan is not loaded — …` | macro — VS's own `java/lang/Double.vs` | — |
| `eve.flat.stream` | NOT RUN | | | | |
| `eve.flat.transfer` | NOT RUN | | | | |
| `eve.flat.transit` | NOT RUN | | | | |
| `eve.deftype` | NOT RUN | | | | |
| `eve.dataset` | NOT RUN | | | | |
| `eve.array` | NOT RUN | | | | |
| `eve.host` | **no** (rc 75) | 14 | `X 2 0 1505 macroexpand: the macro eve.host/defcore is not loaded — …` | macro — Eve's VS adapter `eve.host` | — |
| `eve.hamt-util` | **no** (rc 75) | 34 | `X 2 0 1649 macroexpand: the macro eve.host/defcore is not loaded — …` | macro — Eve's VS adapter `eve.host` | — |
<!--/GEN:probes-->

### 5.3 What stands behind the first refusal (read — the compiler stops at the first, so the rest is counted)

Each namespace's OWN file, the text VS's reader keeps (`tools/cljsel.py`: the first of `:clj` / `:default` in each
reader conditional), counted by `tools/behind.py`. VS has no reader feature of its own (`src/vs/reader.vs:1602-1617`:
the file's dialect, `clj` by default, else `:default`), so wherever Eve's file says `#?(:clj … :cljs …)` VS reads the
JVM's side.

| namespace | forms | own macros | `deftype` / `definterface` / `proxy` | `System/arraycopy` | `Double/` `Float/` statics | classes VS has no file for | `requiring-resolve` | `clojure.lang.*` names |
|---|---:|---:|---|---:|---:|---|---:|---:|
| `eve.flat` | 9 | 0 | 0 / 0 / 0 | 0 | 0 | — | 1 | 0 |
| `eve.flat.source` | 3 | 0 | 0 / 0 / 0 | 0 | 0 | — | 0 | 0 |
| `eve.flat.sio` | 12 | 0 | 1 / 0 / 0 | 2 | 0 | — | 0 | 0 |
| `eve.flat.contract` | 38 | 0 | 0 / 0 / 0 | 0 | 0 | — | 0 | 0 |
| `eve.flat.image` | 44 | 0 | 1 / 0 / 0 | 3 | 0 | — | 0 | 1 |
| `eve.flat.chunk` | 178 | 2 | 8 / 1 / 2 | 0 | 5 | `java.lang.Iterable`, `java.math.BigInteger`, `java.security.MessageDigest` | 0 | 21 |
| `eve.flat.check` | 35 | 0 | 1 / 0 / 0 | 0 | 0 | — | 0 | 0 |
| `eve.flat.build` | 2 | 0 | 1 / 1 / 0 | 3 | 0 | — | 0 | 0 |
| `eve.flat.place` | 17 | 0 | 0 / 0 / 0 | 1 | 0 | — | 0 | 0 |
| `eve.flat.freeze` | 43 | 0 | 3 / 0 / 0 | 0 | 0 | — | 0 | 12 |
| `eve.flat.sister` | 31 | 0 | 0 / 0 / 0 | 0 | 2 | — | 1 | 0 |
| `eve.flat.column` | 27 | 0 | 0 / 0 / 0 | 3 | 2 | `java.math.BigInteger`, `java.nio.ByteBuffer`, `java.nio.ByteOrder` | 0 | 1 |
| `eve.flat.container` | 40 | 0 | 0 / 0 / 0 | 1 | 0 | `java.util.zip.Deflater`, `java.util.zip.Inflater` | 0 | 0 |
| `eve.flat.io` | 23 | 0 | 2 / 0 / 0 | 0 | 0 | `java.io.Closeable` | 0 | 0 |
| `eve.flat.stream` | 35 | 1 | 3 / 0 / 0 | 9 | 0 | — | 0 | 0 |
| `eve.flat.transfer` | 39 | 0 | 0 / 0 / 0 | 0 | 0 | — | 1 | 0 |
| `eve.flat.transit` | 2 | 0 | 0 / 0 / 0 | 0 | 0 | — | 2 | 0 |
| `eve.deftype` | 4 | 3 | 0 / 0 / 0 | 0 | 0 | — | 0 | 0 |
| `eve.dataset` | 22 | 0 | 0 / 0 / 0 | 0 | 0 | `java.lang.Iterable` | 0 | 6 |
| `eve.array` | 65 | 0 | 0 / 0 / 0 | 0 | 0 | `java.lang.Iterable` | 1 | 12 |

- `eve.flat.build` and `eve.flat.transit` are ONE `#?(:clj (do …))` each: JVM-only files that VS reads whole.
  `eve.flat.column` says so in its docstring ("JVM only in this wave") and reads through `java.nio.ByteBuffer`.
- The classes VS has no file for, over the 17 flat files: `java.nio.ByteBuffer`, `java.nio.ByteOrder`,
  `java.util.zip.Deflater`, `java.util.zip.Inflater`, `java.io.Closeable`, `java.security.MessageDigest`,
  `java.math.BigInteger`, `java.lang.Iterable` (VS ships 161 class files under `src/java/` — `Arrays`, `ArrayList`,
  `HashMap`, `ArrayDeque`, the byte-array streams and `File` among them — and 21 under `src/clojure/lang/`).
- `System/arraycopy`: 22 call sites in seven of the files; the cost-model seat measured it unserved (`unresolved
  callee java.lang.System/arraycopy`, a `RUN-TRIP` at the call that `(catch Throwable …)` does not catch —
  `spikes/cost-model/NOTES.md` §9). Re-measured below with the rest of the statics.
- The whole vocabulary, per file: `tables/flat-jvm-census.md`.

### 5.4 The JVM vocabulary, measured — one small program a kind, no Eve namespace required (`probes/jvm/`)

<!--GEN:jvm-->
```
--- j-handle.log: compile rc 0 (12 s, 2,515,213 B); unresolved: none; run rc 0
    HANDLE (.count r) direct method -> 3
    HANDLE (count r) -> THREW count not supported on this type: Row
    HANDLE (nth r 1) -> 6
    HANDLE (get r :first) -> nil
    HANDLE (:first r) -> nil
    HANDLE (seq r) -> THREW Don't know how to create ISeq from: jvmprobe.handle.Row
    HANDLE (first r) -> nil
    HANDLE (reduce + 0 r) -> THREW Don't know how to create ISeq from: object
    HANDLE (= r r2) -> false
    HANDLE (hash r) -> 42
    HANDLE (str r) -> "Row!"
    HANDLE (counted? r) -> false
    HANDLE (instance? clojure.lang.Counted r) -> true
    HANDLE probe: reached the end
```
<!--/GEN:jvm-->

### 5.5 The tiny uses, the one eve-deftype type, VS's own Eve-composing namespaces, and what lies behind the refusal

`u-*`: the tiny uses (`probes/use-*.vs`) and the ONE eve-deftype type — the eve-kernel `types` set's own probe
(`test-kernels/types/cljc/eve_kernel_test/types.cljc`: `(eve-deftype Apple [^:int32 n label] IFruit …)`) called from a
program, and the same type defined in the program. `v-*`: a one-line require of each VS namespace that composes Eve,
at each tree. `s-*`: the same require probes with `probes/shim-eve-host` read before Eve's roots — a measurement
stand-in for `eve.host` (functions where Eve's adapter writes macros), to see what stands BEHIND the first refusal;
it proves nothing about Eve's adapter. `c-*`: the session posture's controls.

<!--GEN:uses-->
```
--- u-source.log: use-source [use, eve 67fbb79bf] compile rc 0 (7 s, 1,420,525 B); unresolved: none; run rc 0
    USE -field :score -> 1.5
    USE -field-map -> {:id 7, :score 1.5}
    USE -source-bytes length -> 4
    USE satisfies? -> false
--- c-session-nomacro.log: session-nomacro [session, eve 67fbb79bf] compile rc 0 (2 s, 1,194,204 B); unresolved: none; run rc 0
    no macro 42
```
<!--/GEN:uses-->

## 6. The answer to "all of the new flat stuff will automatically be in there, because eve is in there. Right?"

**Not today.** The sentence is right about Eve's source and wrong about what VS compiles and ships. Three parts.

### 6.1 What is true today

1. **VS holds no copy of Eve; it reads whichever Eve tree stands beside it.** *Read*: the launcher's last library
   roots are `${VS_EVE_ROOT:-<vs>/../eve}`'s `src` and its `hosts.edn` `:vs` row (`scripts/vs-wasm-leg:762-775`).
   The only record of which Eve that should be is one prose row of `README.md:56`, and it names the public release
   `4a92129`; nothing compares the tree with it. So "rebasing VS on the latest Eve" is not a VS commit today — it is
   which directory is beside the VS tree. On this box that directory is the public release, which has no `eve.flat`
   at all (§1.2).
2. **One Eve namespace is inside the shipped kernel, and moving the pin does not touch it.** `eve.hamt-util` →
   `src/vs/kernel/wasm/eve_hamt_util.vs`, 89 kernel functions; `kernel.wasm` exports 84 of them. *Measured*: the
   generator's whole compile input is the same bytes at both Eve trees (§2.2), so the release pin forces no kernel
   rebuild. *Read*: no kernel or corpus source calls an `eve_hamt_util__*` function — the one caller is the test
   driver, `test/eve-kernel/kernel_eve.py`.
3. **VS's own sources compose seven canonical Eve namespaces** from that tree (§1.3): the network atom's wire
   (`eve.net.codec`, `eve.net.snapshot`, `eve.net.bytes`) and the disk atom's reclamation (`eve.tally`,
   `eve.deftype-proto.alloc`, `eve.slab-io`).
4. **At this VS pin the shipped CLI compiles no user macro, so no Eve namespace that reaches `eve.host` compiles —
   at either Eve tree** (§2.4, §3, §5). That is 20 of the 24 Eve namespaces probed, all of VS's own Eve-composing
   namespaces, the kernel-module generator, and every Eve type.
5. **At the release pin flat is inside Eve's core** (§1.4 item 1), so the premise "Eve is in there, therefore flat is
   in there" is true of the SOURCE: a VS that compiled Eve's types at this pin would compile the flat sister
   registry and the chunk with them, with no side library.
6. **And Eve's own ValueScript seat for flat is not written yet** (§1.4 items 2–3): VS's types adapter has no
   `flat-type`; `eve.flat.chunk` carries arms for the JVM (78 `:clj`), ClojureScript (72), jank (41), glojure (31)
   and babashka (25) and none for VS (0 `:vs` — VS has no such feature), so VS meets the JVM's handles;
   `eve.flat.column` ("JVM only in this wave"), `eve.flat.build`, `eve.flat.io`, `eve.flat.container`,
   `eve.flat.stream` ("JVM-first") and `eve.flat.transit` have a JVM arm and a "not built on this host" throw.

### 6.2 The gap — ordered units

Each unit names its failing command and message. "VS" and "Eve" say whose tree the change lands in.

| # | whose | the unit | failing command → message (measured here unless marked *read*) |
|---:|---|---|---|
| 1 | VS | **A user macro expands in the CLI's compile.** The model-migration plan's own open half of U2.5 × U2.4 K1 ("the builder the CLI runs must be a `:redef` link … a landing decision", §2.4). Nothing below it can be measured further on VS until it lands. | `bin/vs compile probe.vs` of `(defmacro twice [x] (list 'do x x))` and one call → `X 2 0 1393 macroexpand: the macro mp.main/twice is not loaded — a user macro expands only through its own fn, loaded into the running compiler (THE SESSION; the CLI's session compile); this compile loaded none`, rc 75. The same under `VS_CLI_HOST=embed VS_CLI_COMPILE=session` → `vs-embed: image trapped: wasm trap: wasm unreachable instruction executed`, rc 1 after 215 s. |
| 2 | VS | **VS's own `java.lang.Double` and `Float` files make `NaN` with a macro** (`src/java/lang/Double.vs:23-24`, `Float.vs:19-20` — library files, not corpus), so a namespace that only names `Double` or `Float` is refused even with no macro of its own. | `(ns p (:require [eve.flat.column]))`, `VS_EVE_ROOT` at the pin → `X 2 0 2097 macroexpand: the macro java.lang.Double/def-nan is not loaded …`, rc 75 |
| 3 | VS | **`toolchain/eve-kernel` runs again, and a gate runs its `--check`.** The shipped set has no verdict at either Eve tree; three of the six sets (coll, atom, types) have no committed module; no gate runs the check. | `VS_EVE_ROOT=<either tree> toolchain/eve-kernel --check --set shipped` → `EVE-KERNEL: FATAL shipped: compile pair: X 2 0 1649 macroexpand: the macro eve.host/defcore is not loaded …`, rc 1 |
| 4 | Eve | **`bb test:vs` finds its own tests**: `"apps/network-atoms/test"` joins the roots at `bb.edn:77`, and the task refuses `0 passed` (its regexp accepts an empty run; the extraction's proof C recorded one, *cited*). | `bb test:vs` in a copy of the pin → `X 2 0 0 Could not locate eve/net/wire_test.vs, … no source for namespace eve.net.wire-test (required by vs_main.vs)` · `Error while executing task: test:vs`, rc 75 |
| 5 | VS | **The pin is recorded and checked** (§6.3): today the launcher reads whatever is beside the VS tree. | `tools/eve-pin-check.py proposed/eve-pin.edn` (no tree named: the launcher's default) → `EVE-PIN DRIFT (/home/user/eve …): roots digest 7f8c1399… (manifest 2637f980…); HEAD 4a921298… (manifest 67fbb79b…)`, rc 1 |
| 6 | VS | **`vs.net.remote-atom` moves to the wire's generation 3.** At the pin Eve writes v3 references (one trunk image a collection entry) and refuses v2; VS's client walks v2 band roots. Eve's own note: "VS peers that write VSNP roots need the same migration on their side" (`apps/network-atoms/WIRE-FOLD-NOTE.md:17`). | *read* — not executable today: `vs.net.remote-atom` does not compile at either tree (unit 1; §3.2) |
| 7 | Eve | **VS's `eve.types` gains `flat-type`**, so an `eve/deftype` on VS generates its flat sister instead of registering a layout alone. On the JVM it is one line over the shared generator (`adapters/types/jvm/src/eve/types.clj:87`: `(sio/flat-type ctx (hooks))`). | *read* (§1.4 item 2) — the expansion cannot run on VS before unit 1 |
| 8 | Eve + VS | **A flat HANDLE VS can read.** Eve: `eve.flat.chunk`'s handles get a VS realisation (they are JVM classes on the branch VS reads; jank, bb and glj are stubbed off by name). VS: either its core readers reach a type's `Counted` / `ILookup` / `Seqable` / `equals`, or the flat kind is one the kernel's readers know. | `probes/jvm/handle.vs` → `(count r)` throws `count not supported on this type: Row`; `(get r :first)` and `(:first r)` answer `nil`; `(seq r)` throws; `(= r r2)` is `false` (§5.1) |
| 9 | VS | **The JVM vocabulary the flat code names** — see §5.4 for each row as measured: `System/arraycopy` (22 sites), `java.nio.ByteBuffer` / `ByteOrder` (`eve.flat.column`), `java.util.zip.Deflater` / `Inflater` (`eve.flat.container`), `java.io.Closeable`, `java.security.MessageDigest`, `java.math.BigInteger`, `definterface`, `proxy` of `clojure.lang.APersistentMap`. | PENDING §5.4 |
| 10 | Eve or VS | **A lane a static program can find.** `eve.flat`'s verbs and `eve.atom`'s flat delivery reach their lane by `requiring-resolve`; VS answers it by `resolve` over what the program linked (`src/vs/core.vs:17243-17249`), so a lane the program did not itself require is "not built". | PENDING §5.5 |
| 11 | Eve | **`hosts.edn`'s `:vs` comment is stale both ways**: EM4's F1 is on VS main (`src/vs/analyzer.vs:2249,2264`), and the macro evaluator it speaks of no longer exists. `doc/hosts/valuescript.md` still records `bb test:vs` 260 passed (Oct 22). | *read* |
| 12 | both | **Speed, once it compiles**: Eve's byte readers as the JVM branch spells them cost 3,110–52,468 ns a read on VS against 9.6 ns through a memory arm (*cited*, `spikes/cost-model/NOTES.md` §9); VS has no reader feature for Eve to hang a VS spelling on. | *cited* |

### 6.3 What "vendoring off the release branch" should record

*Read*: the procedure that existed (atom.broker `docs/eve-extraction/EXTRACTION.md:51-73`, `EXTRACTION-MAP.md:125-139`)
is a file copy of the dep checkout at the pin, a sha256 walk of the copy against the checkout, and `bb test:vs` run
inside the copy — "procedure, not a file": no manifest was ever written. Its recorded proof C accepted `bb test:vs`
printing `0 passed, 0 failed` (`PROOFS.md:92-97`): the task's own regexp passes an empty run. And the VS tree's only
record is the README row. Three things follow.

1. **A manifest, in the VS tree, read by a check.** Proposed: `proposed/eve-pin.edn` (written; nothing reads it):
   - *where from*: repository `https://github.com/johnmn3/atom.broker`, branch `release/eve-0.9.3.2`, **the commit**
     (`67fbb79bfd1fff421aa3410d9eba2731fe4b06b0` here — the branch moved 13 commits past it within 70 minutes on
     Nov 16), and the commit's date (Nov 15 2026, 11:27 PM ET);
   - *how the tree is checked*: git's tree id of the commit (`2f9036825ac7a3201d07422d48c6319b9e3f2f39`) for a
     checkout, and one **roots digest** — a sha256 over (sha256, path) of `hosts.edn` and every file under `src/`
     and the `:vs` row's roots (`2637f980…`, 138 files at the pin; `7f8c1399…`, 125 files at the public release) —
     which a plain copy answers too and which moves on any edit under a root VS reads
     (`tools/eve-roots-digest.py`);
   - *the `:vs` row as read* (18 roots), since two of them are new and one is not an adapter;
   - *what is compiled into the kernel*: per shipped set, the module's sha256 and the sha256 of the generator's whole
     compile input, so "the inputs did not move" is checkable in a second and a STALE module is known to be a kernel
     landing before anyone starts one;
   - *what was run*, by which VS commit and builder, with each check's own count — never an empty green.
2. **A check, run where the launcher runs.** `tools/eve-pin-check.py <manifest> [<tree>]` (written, proposed): reads
   the tree the launcher would read and answers `EVE-PIN CURRENT` or `EVE-PIN DRIFT: …`. **Measured here**: the pin
   reads CURRENT; the public release DRIFT (roots digest, HEAD, tree); the moving work tree DRIFT (and "5 uncommitted
   changes under the roots VS reads"); and with no argument — the tree beside the VS tree, what every `vs compile` on
   this box reads — DRIFT. It belongs beside `scripts/check-artifact-freshness`, and `toolchain/eve-kernel --check`
   belongs in the same place once it can run.
3. **Where the tree lives is a decision the manifest makes checkable, whichever way it goes.** Today it is a
   convention — the directory beside the VS tree — with `VS_EVE_ROOT` as the override; a VS checkout standing alone
   has no Eve unless someone puts one there. The other form has a precedent in this tree: `vendor/cljs/` holds
   thirteen libraries' unmodified sources (1,020 KB) which the launcher already reads as roots. What the launcher
   reads of Eve at the pin is 138 files, 2.7 MB (`hosts.edn`, `src/`, the `:vs` row's 18 roots), so a committed
   `vendor/eve/` of exactly those files, with the manifest beside it, is small; Eve's tests, docs and other hosts'
   adapters (the rest of the 16 MB tree) would stay in Eve's repository, and `bb test:vs` would still run there.
   Either way the check is the same digest. Not decided here.
4. **The README's Dependencies row** should then say what the manifest says — the atom.broker repository, the release
   branch, the commit — in place of `SeniorCareMarket/eve` `4a92129`, and drop "consumed as git deps": the launcher
   resolves no git dependency for Eve (*read*, `eve_vs_roots`), it reads a directory. Not edited here.

## 7. Tools, probes and logs beside this file

| path | what it is |
|---|---|
| `tools/evediff.py`, `tools/nsdiff.py` | §1: the file and namespace diff of two Eve trees over `src/` and the `:vs` row's roots |
| `tools/cljsel.py` | the text VS's reader keeps of a `.cljc` file (first of `:clj` / `:default`), and a JVM-vocabulary census of it |
| `tools/chain.py`, `tools/behind.py`, `tools/eve-tests.py` | static walks: what a require composes; what stands behind a first refusal; which VS tests compose Eve |
| `tools/equiv.sh` | §2: the launcher's composed prelude for each eve-kernel set, before and after the `VS_EVE_ROOT` edit |
| `tools/ek-check.sh`, `tools/ek-tests.sh` | §2.4, §3.3: one `eve-kernel --check --set`; the eve-kernel test sets' own checks |
| `tools/flat-probe.sh` | §5: one probe program compiled by the shipped CLI and run (posture, roots and Eve tree by environment) |
| `tools/eve-tests-run.sh`, `tools/bb-test-vs.sh` | §3.2, §4: the Eve-composing VS tests; Eve's `bb test:vs` in a copy of a tree |
| `tools/runall.sh`, `tools/runall-driver.sh` | every measurement by batch — one lock hold a batch, restartable; `queue*.sh` are the first, serial drivers they replaced (kept for the record: a background job on this box stops at 30 minutes unless given a longer limit) |
| `tools/collect.py`, `tools/assemble.py`, `tools/ek-table.py`, `tools/finalize.py` | logs → the tables of this file |
| `tools/eve-roots-digest.py`, `tools/eve-pin-check.py` | §6.3: the digest of what VS reads of an Eve tree; the proposed check against a manifest |
| `probes/use-*.vs`, `probes/jvm/*.vs` | the tiny uses and the JVM-vocabulary programs |
| `probes/shim-eve-host/` | a MEASUREMENT stand-in for `eve.host` (functions where Eve's adapter writes macros) — §5.7; never to be shipped or vendored |
| `proposed/eve-pin.edn`, `proposed/README-dependencies-row.md` | §6.3: the proposed manifest and README row (nothing reads them) |
| `tables/` | the full listings behind §1 and §5.3 |
| `logs/` | every log named above, trimmed of per-form rows; scratch originals under `/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/` |
