# Binary migration — status at tip (2026-12-06)

The migration from byte strings to B1's binary value (docs/binary-native.md §7; rows V1/V3/V6 of §7.1.1), re-derived
item by item against the Nov 26 inventory (docs/chicory-selfhost/U1b-BYTE-STRINGS-INVENTORY.md, line numbers of
`/home/user/c7` at a517822ed3). Tree: `claude/amazing-dijkstra-uj6ahi` at 12dcbce12d, read 2026-12-06 1:50–2:10 PM ET.
Every file:line below is of this tree. States: **FIXED** (the fix is in the tree; its commit) · **OPEN** (still a byte
string) · **RETIRED** (the file is gone) · **KEPT** (category 2: a real text boundary) · **BLOCKED** (the fix needs a
seed, pair or kernel change this lane may not make — what it needs is written).

Tests run on the wasmtime leg (`VS_ENGINE=wasmtime bin/vs test`, `VS_TEST_TIMEOUT=600`: the box's load was 15–27 from
other lanes, and the 60 s default walled two compiles at 1:54 PM ET). Logs: `image-runner-spike/logs/bin-*.log`.

## Rows V1 / V3 / V6 (binary-native.md §7.1.1)

| row | what | state | evidence |
|---|---|---|---|
| V1 | B1's binary value | FIXED (B1 rounds 2–4) | kernel rows `rt-bin?/-of/-str/-len/-ubyte` program_runtime.vs:93981-94010, `rt-bin-sub` :94012 (CP31); core `binary` / `binary-ubyte` / `slurp-bytes` core.vs:13442-13467 |
| V3 | eve's host bytes on VS (`byte-array`, rt-arr kind 1) | OPEN — interoperates by copy; BLOCKED from becoming the binary | eve.encoding's `make-bytes` is still `(byte-array n)` (vendor/eve/adapters/encoding/vs/src/eve/encoding.vs:176); eve.bin's host type is `(type (enc/make-bytes 0))` (vendor/eve/src/eve/bin.cljc:113-117). Interop: the flat-io VS root's chunk IS a binary and a byte-array handed to `chunk` is copied once (flat_io.vs:10-13, :38); `binary` takes a byte-array piece (core.vs:13437) — but through `prog-h-arr-bytes-str` (core.vs:13427-13430), one `rt-bytes` per byte: **quadratic**. Why blocked: eve's writers `aset` into the byte-array, and a binary is immutable — there is no kernel row that fills a fresh binary in place (only `bin_new` inside the port, program_runtime.vs:93937, not exported). Needs (1) an exported builder row (`rt-bin-new` n + `rt-bin-put!` / a seal), a kernel port change → a probe pair and a landing; (2) eve.encoding/eve.bin re-pointed at it (eve records `eve.encoding`, `eve.bin`, `eve.flat-io` are in `records/` → a harvest of the eve family). |
| V6 | byte-view strings: `bytes`/`byte`, vs.net.bytes, vs.toolchain.bytes | OPEN; vs.toolchain.* BLOCKED by the front seed | `byte`/`bytes` still the byte view (core.vs:13408-13418). `vs.net.bytes` is now eve.net.bytes's facade (vectors of 0..255, src/vs/net/bytes.vs:1-27) — its byte-string library moved to `vs.base.net.bytes`, which 8 sources still require (below). `vs.toolchain.bytes` builds mutable string leaves (`__vs-rt-strleaf` / `__vs-rt-strput`, src/vs/toolchain/bytes.vs:13-59), required by 53 files; it, `vs.toolchain.wasm`, `records`, `seal`, `serving`, `served` are pinned by sha in the committed front seed (src/vs/main/front.sources:16-23), so any edit makes `src/vs/main/front.wasm` stale — a seed rebuild, which this lane may not do. They also need the same builder row as V3 (the writers fill a leaf in place). |

## Category 4 — possibly broken by B1

| # | inventory site → tip | state | evidence | test |
|---|---|---|---|---|
| 1 | repl/host.vs:86-126 → src/repl/host.vs:94-140 marks-feed / err-feed | FIXED f399c23850 | byte indexes `bidx`/`bidx-from`/`blast` over `.indexOf`/`.lastIndexOf` :97-99 | none: the namespace runs `main` at load (:363) |
| 2 | inspect/blob_broker.vs:47-60 → src/inspect/blob_broker.vs:48-62 pct-decode | FIXED (the inventory commit) | `n (.-length s)` :53 | none: the namespace runs `run!` at load (:170) |
| 3 | src/vs/browser/serve.vs dirname / basename / type-of / read-text | FIXED f399c23850 | `blast` over `.lastIndexOf` :70-80, type-of :222-224; read-text's CRLF test on `.indexOf` :297-299 | `u1b_cat4_test` serve-paths: PASS at tip (VERIFIED, bin-cat4-r2.log) |
| 4 | src/vs/bin.vs (vs.bin) hex/unhex/b64/join/u32le | FIXED 49709b0b53, c4935a4412 | every op on the core binary through vs.base.bin (src/vs/bin.vs:57-77, src/vs/base/bin.vs) | new `vs_bin_test`: 35/35 PASS at tip (VERIFIED 2:07 PM ET, bin-cat4-r2.log) — hex, unhex, b64 both ways, hex-at, at/ubyte/nth sign, ints/of-ints, slice, zero-at?, u32le/read-u32le/read-i32le, u8, a byte join keeping a 0x01 lead and a split surrogate pair, unsigned compare |
| 5 | src/vs/session.vs HMAC `str` join | FIXED f399c23850; now a binary (category 1, below) | byte joins, src/vs/session.vs:47-55 | `u1b_cat4_test` session-hmac-0x01-pads (keys `7secret`, `]key`, Python's hmac) |
| 6 | src/vs/http/router.vs:134 `-byte` via `nth` | FIXED f399c23850 | `.charCodeAt` :134 | none (private; read in source) |
| 7 | inspect/launch.vs:156-158 → src/inspect/launch.vs:83-90 stat-of | FIXED f399c23850 | `.indexOf`/`.lastIndexOf` :87-88 | none (private, reads /proc) |
| 8 | test/vs/toolchain_sourcemap_test.vs:99,111 `(count body)` (latent) | DOES NOT REPRODUCE at tip (VERIFIED) — left as is | still `(count body)` :99, :111 | new case: non-ASCII file names (`pré.vs`, `ñ.vs`) and a section after `vs.pos`, sized with `(count body)`: 48/48 PASS (bin-r3.log, 2:13 PM ET), and the same with `.-length`: 48/48. The byte string `join-bytes` builds counts its bytes here, so the inventory's reading was wrong; the case stays as a pin |

## Kernel and compiler (category 1)

| site | state | evidence |
|---|---|---|
| crypto / base64 rows refuse a binary | FIXED 9bf8fe3593 | `u1b_crypto_binary_test` PASS at tip (VERIFIED 1:52 PM ET, bin-u1b-baseline-wt2.log); `rt-b64-decode-bin` program_runtime.vs:33059 |
| block / header / child image rows | FIXED e79c734c7f (`-bin` twins) | program_runtime.vs:33055-33058 |
| attest! / root-stamp! binary arms | FIXED 4e2724e1e0 | inventory batch 2 |
| `rt-slot-text` (base64 text) / `rt-slot-value` | OPEN (no `rt-slot-text-bin`) | program_runtime.vs:32696, :32718; callers vs.merkle :636, :724 |
| `binary` / `binary--&` built through byte strings, `--&` quadratic | OPEN — core form | core.vs:13442-13450 (each piece → string, `rt-bytes` fold, `rt-bin-of`) |
| `prog-h-arr-bytes-str` one `rt-bytes` per byte (quadratic) | OPEN — core form | core.vs:13427-13430 |
| `atom-ext-cid` / `atom-from-ext-cid` via `rt-strleaf`/`rt-strput` | OPEN — core form | core.vs:1073-1125 |
| `byte` / `bytes` (B6) | OPEN — core forms | core.vs:13408-13418 |
| wasm/encode.vs `od-*` byte layer | OPEN — compiler record | src/vs/wasm/encode.vs:1287-1294 (18 `od-put8`/`od-byte-str` uses) |
| binary sub-range row | FIXED (CP31) | `rt-bin-sub` program_runtime.vs:94012; vs.base.bin/slice uses it |

Core and compiler forms are in `records/` (`vs.core`, `vs.wasm.encode`): a change is a harvest of those records, and
`binary` is inlined/compiled-from code, so it is "not on the fast loop" (docs/procedure.md §1 step 3) — a probe pair.

## Core, host bridge, libraries

| site | state | evidence |
|---|---|---|
| vs.crypto `byte-string` refuses a binary | FIXED | src/vs/base/crypto.vs:75-80 (binary arm) |
| vs.session `-len`/`-byte`/`-str-of-bytes` | OPEN (cat 1; correct) | src/vs/session.vs:29-33 |
| vs.session base64url | KEPT (cookie text) | src/vs/session.vs:60-110 |
| vs.host frames, `:b64` read/write/fetch | KEPT (JSON frames); no `:as :binary` edge decode yet (OPEN) | src/vs/host.vs:437-454, :571, :663, :680-681 |
| eve_disk enc-bin / dec-bin (now vs.base.atom) | OPEN (two copies each way) | src/vs/base/atom.vs:619 `mmap/bytes!` of `rt-bin-str`; :628 `rt-bin-of (mmap/bytes …)` |
| image.vs slurps a .cwasm to hash | FIXED | src/vs/toolchain/image.vs:17, :98 (`slurp-bytes`) |

## Net stack, HTTP, tier, merkle, meter, aegis

| site | state | evidence |
|---|---|---|
| src/vs/net/{coordinator,blob_crypto,blob_io,eve_wire,remote_atom,walk,graft,snapshot}.vs, src/vs/tier.vs | RETIRED / moved | no such files at tip; their codecs live in vs.base.net.* and vs.base.wire (inventory batch 2) |
| vs.base.net.walk / blobs / pages / crypto (vs.base.net.graft was deleted in U4), vs.merkle, vs.meter.input, vs.aegis.header, vs.net.s3-sign | FIXED (inventory batch 2 group A/B commits) | none requires vs.base.net.bytes now |
| vs.base.net.snapshot, vs.base.wire | FIXED (U4) — decode reads a binary in place; a text field is cut by `rt-bin-sub` (vs.base.bin/slice) and viewed once | src/vs/base/net/snapshot.vs, src/vs/base/wire.vs |
| vs.http.net | FIXED (U4) — the connection buffer is a binary; head and `:body` stay text for the handler (KEPT: a handler parses them); response-bytes answers a binary | src/vs/http/net.vs |
| src/repl/host.vs, src/inspect/cf_sim.vs, src/inspect/blob_broker.vs | FIXED (U4) — frames decode to binaries; text read through one string view (KEPT: a terminal stream, an event's text); blob-broker holds binaries | requires are vs.base.bin |
| vs.codec text codecs, vs.crypto KDFs, vs.browser.serve paths | FIXED (U4) — vs.crypto's MACs and KDFs answer binaries; base64url-decode keeps its string answer (KEPT: a JWT's JSON) | src/vs/codec.vs, src/vs/crypto.vs, src/vs/browser/serve.vs |
| scripts/gen-net-fixtures.vs, test/hosts/progs/page_tier.vs, 16 tests under test/vs | FIXED (U4) | `git grep '\[vs\.base\.net\.bytes'` answers only src/vs/cohost/leaves.vs |
| vendor/eve/adapters/crypto/vs (eve.crypto) | FIXED (U8's vendored eve) — bytes are eve.bin binaries in and out, the kernel rows read them in place; vectors only inside the HMAC pads and the BigInt code | vendor/eve/adapters/crypto/vs/src/eve/crypto.vs |
| vs.base.net.bytes itself | OPEN — an eve-closure record (`records/vs.base.net.bytes`); its last requirers are src/vs/cohost/leaves.vs:20 (byte strings to and from java.nio.charset's byte[] rows) and atom.broker's src/aegis/bytes.vs; the vendored eve's crypto adapter no longer requires it | deleted when both move, with an eve-family mint |
| src/vs/wasm/encode.vs `od-init-bytes!` (`vs.core/rt-byte`, :1316) | BLOCKED — a corpus file (a landing), and its strleaf writer needs the in-place binary builder row (item 1 below) | |

## Toolchain (V6)

All OPEN and BLOCKED for this lane: bytes.vs + bake.vs's copied byte section (the copy rule, src/vs/main/seslink.vs:96),
module bytes in bake.vs (76 `.charCodeAt`), wasm.vs 29, validate.vs 15, callgraph.vs 24, symtab.vs 8, seal.vs 5,
stream.vs 2, code.vs 6, records.vs 92 (`read-bytes` :53, `filestat` byte :55). Two blockers, either sufficient:
1. **The front seed.** `src/vs/main/front.sources` pins bytes.vs, sha256.vs, wasm.vs, records.vs, seal.vs, serving.vs,
   served.vs (:16-23); an edit to any is a stale `front.wasm`/`.names`/`.sources` → a seed rebuild.
2. **No in-place binary builder.** The writers fill a leaf (`__vs-rt-strleaf` + `__vs-rt-strput`); a binary is
   immutable and the kernel exports no fill row.

Readers alone (wasm.vs's parse over `.charCodeAt`) could take a binary only if `.charCodeAt`/`.-length` answer on a
binary — NOT VERIFIED here (the string arms pass a binary by: program_runtime.vs:93923-93926), and blocked by (1) anyway.

## Results of this pass (2026-12-06, ET)

Fail-first runs (wasmtime leg, `VS_TEST_TIMEOUT=600`):

| test | before the fix | after | log |
|---|---|---|---|
| `u1b_cat4_test` (session 0x01 pads, serve non-ASCII paths) | f399c23850's session/serve hunks reversed: 6 passed, **3 failed** | 9/9 PASS | bin-cat4-r2.log (2:00–2:09 PM) |
| `u1b_cat4_test` + category-1 HMAC rows | the session change held back: 10 passed, **2 failed** (the HMAC was a byte string) | 12/12 PASS; `session_test` 25/25 | bin-r6-session.log (2:24–2:28 PM) |
| `vs_bin_test` | (vs.bin was already fixed by 49709b0b53 / c4935a4412; no before run) | 35/35 PASS | bin-cat4-r2.log |
| `toolchain_sourcemap_test` item-8 pin | `(count body)`: 48/48 | `.-length`: 48/48 — no fix needed | bin-r3.log |

**Per-byte cost, binary against byte string** (probe, scratch only, `vs run` on the wasmtime leg, load1 4.9-5.4,
2:21 PM ET; 200,000 reads in a summing loop, two runs): `.charCodeAt` on a string 121 / 124 ms, `binary-ubyte` on a
binary 114 / 105 ms, `nth` on a binary 131 / 130 ms — about 0.55 µs a byte each (VERIFIED, bin-r5-probe.log). The
binary is not a slower path than the byte string, and not a faster one: moving a reader onto it changes copies, not the
per-byte cost. **`.charCodeAt` on a binary walls** (`WALLED(run: form 12 charCodeAt)`, bin-r3.log, VERIFIED): a reader
written over host string methods cannot be handed a binary; it must move to `binary-ubyte` / `count`.

### Category 1 landed in this pass

| site | change | test |
|---|---|---|
| vs.session HMAC + signature (src/vs/session.vs:29-55, :99-120) | the key, pads, inner and outer digests are binaries joined by `vb/join`; `-b64url-decode` answers a binary; `-len`/`-byte` read a binary by `count`/`binary-ubyte` and text by `.-length`/`.charCodeAt` | `u1b_cat4_test` u1b-cat1-session-hmac-binary (binary, 32 bytes; an 80-byte UTF-8 key vs Python's hmac): RED → GREEN above; `session_test` 25/25 |

### What is left, in order, and what each needs

1. **A kernel binary builder row** (`rt-bin-new` + a fill / seal, or `rt-bin-join` over binaries): unblocks V3 (eve's
   byte-array → binary), the toolchain writers, `binary--&`'s quadratic fold and `prog-h-arr-bytes-str`'s per-byte
   join, and vs.base.bin/join's two extra copies. A kernel port edit (program_runtime.vs) → a probe pair
   (`vs build --link <work>`) and a landing; not a lane change.
2. **Core forms** (`binary`, `prog-h-arr-bytes-str`, `atom-ext-cid`, `byte`/`bytes`) and **wasm/encode.vs `od-*`**:
   `records/vs.core`, `records/vs.wasm.encode` harvests; `binary` is compiled-from code → a probe pair.
3. **The toolchain (V6)**: after (1), and only with a front-seed rebuild (`src/vs/main/front.wasm`, `.names`,
   `.sources`), the bytes.vs/bake.vs pair edited together.
4. **eve side**: eve.encoding `make-bytes`, eve.bin's host type, eve.crypto's vector round trip, eve.net.bytes —
   eve-repository changes plus an eve-family mint.
5. **Lane-sized, no seed/pair**: DONE in U4 (written 2026-12-09, replayed onto 665e058e4ef 2026-12-23) — vs.http.net, src/repl/host.vs,
   src/inspect/cf_sim.vs, src/inspect/blob_broker.vs, vs.codec, vs.crypto, vs.browser.serve, scripts/gen-net-fixtures.vs
   and the tests are on vs.base.bin; vs.base.net.snapshot / vs.base.wire read the binary in place and cut a text field
   with `rt-bin-sub` (one copy of the field, then its string view — two copies of the field, never of the body). Left: a
   `vs.host` `:as :binary` edge decode (vs.host is another lane's).

## Zero-copy archaeology

What was built toward zero-copy views over flat data, where it lives, and why each byte path above does not take it:
[zero-copy-ARCHAEOLOGY.md](zero-copy-ARCHAEOLOGY.md) (2026-12-06).
