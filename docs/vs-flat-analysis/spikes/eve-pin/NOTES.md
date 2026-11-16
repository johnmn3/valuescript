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
whose public → pin change VS meets the moment the Eve root moves: three changed (`eve.net.codec`, `eve.net.snapshot`,
`eve.tally`, `eve.deftype-proto.alloc` — four), and three of them moved root.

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
pin: two Eve trees in one kernel module, silently.** (Measured form of this claim: PENDING `logs/equiv-pin.log`.)

### 2.3 The edit (banked with these notes)

`toolchain/eve-kernel`, 4 changes, `git diff` 19 insertions / 6 deletions:

1. `E="${VS_EVE_ROOT:-$R/eve}"`, made absolute, and **exported** as `VS_EVE_ROOT` — so the launcher that composes each
   set's compile reads the same tree.
2. `host_roots` reads EVERY root of the `:vs` row (`grep -o '"[^"]*"'`), as the launcher does.
3. A `--check` no longer `mkdir -p`s the module's directory in the tree (three sets have no committed module, and a
   check created `test-kernels/{coll,atom,types}/vs/eve_kernel_test/` as empty directories).
4. A `--check` keeps the module it regenerated as `<work>/regen-<set>.vs`, so a STALE verdict's difference can be read.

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
| shipped | public `4a92129` | **FATAL** (rc 1) | 71 s | `X 2 0 1649 macroexpand: the macro eve.host/defcore is not loaded — a user macro expands only through its own fn, loaded into the running compiler (THE SESSION; the CLI's session compile); this compile loaded none` |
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
  and nothing checks it: `eve-kernel --check` is named by `scripts/check-extcid-consts:84-87` as what holds the module
  "byte for byte to eve's source", but no gate runs it (*read*, `grep -rn eve-kernel scripts/ toolchain/`). Since
  `eve.hamt-util`, `eve.host`, `eve.encoding` and `eve.int32` are byte-identical in the two Eve trees (§1.3), the
  module regenerated from the pin would be the module regenerated from the public tree — **moving the Eve pin forces
  no kernel rebuild for the shipped set** — but that is an argument from identical inputs, not a FRESH verdict: no
  verdict can be had until the generator's compile expands Eve's macros again. A STALE verdict, when one can be had,
  costs a kernel landing: `eve-kernel` rewrites the module (a kernel source), then `kernel-rebuild` → linkstream → link
  → land, 2,022 s on the ledger (`toolchain/prices.tsv` rows `landing-kernel` = 1,236 + 4 + 347 + 435; the control
  kernel rebuild measured on this box by the lane was 324 s, `STATUS.md` Nov 16 12:17 AM ET).

The other five sets: PENDING (queued).

## 3. VS tests that need Eve roots — PENDING

## 4. Eve's own VS seat (`bb test:vs`) at the pin — PENDING

## 5. Flat on VS, per namespace — PENDING

## 6. The answer to "Right?" — PENDING
