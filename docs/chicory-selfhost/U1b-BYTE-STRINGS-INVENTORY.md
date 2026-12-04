# U1b inventory — byte-string workarounds after the flip to the binary

INSPECT-SIMULATOR-PLAN.md U1b (John, 2026-11-26 ~12:15 PM ET: "find all such examples of that across the code base … Finding and fixing all those cases must be part of your impl plan too"). Made 2026-11-26 12:20–12:35 PM ET by reading each site (a read-only sweep of src/vs, test, test-hosts, inspect, term, hosts, scripts, vendor/eve), against binary-native.md §7 (B1). Categories: 1 a byte-string workaround (becomes the binary) · 2 bytes as text at a boundary (kept only where the channel is text) · 3 real text (counts only) · 4 possibly broken by B1 (fixed first). Line numbers are of the tree at a517822ed3. Its `vs.bin` finding (item 4) and `blob_broker` pct-decode (item 2) were re-derived in source and fixed in the commit that adds this file; the rest are the work list.

I've finished the inventory. Nothing was edited. Paths below are absolute under `/home/user/c7`. Line numbers are from the current tree.

**What B1 changed** (docs/binary-native.md §7; docs/abi.md §Bytes lines 196-229; docs/semantics.md lines 380-399). This decides which sites are actually broken:
- **Host methods still read bytes in every namespace.** `.charCodeAt`, `.-length`, `.substring`, `.slice`, `.indexOf` and `.lastIndexOf` are unchanged. Code that reads a byte string only through them is still correct; it is category 1, not 4.
- **`count` and `subs` depend on the namespace.** They count UTF-16 units in a user namespace and bytes in a `{:vs/lang true}` namespace. In a user namespace, `clojure.string/index-of` and `last-index-of` also count units.
- **`nth`, `get`, `seq` and `first` of a string give UTF-16 chars in every namespace.**
- **`str`, `apply str` and `$scat`/`$pconcat_txt` are text joins.** Since B1 they rewrite the bytes `ED A0-AF xx` followed by `ED B0-BF xx` at a piece boundary into one 4-byte sequence (program_runtime.vs:9095-9097, 92453-92512). This only happens when both pieces are at least 3 bytes. A piece of 2 or more bytes that starts with 0x01 and has no TXT1 mark is printed as the symbol it carries, so the 0x01 is dropped. `rt-bytes`/`bytes` copy bytes unchanged (`bcat`, :27252).
- **`rt-byte` is built by `mklit` (:27242), which clears the TXT1 mark.** So `(byte 1)` is the unmarked 0x01 byte.

## Category 4 — possibly broken (fix first; none depend on other work)

1. **`/home/user/c7/repl/host.vs:86-126` (user namespace): `marks-feed` and `err-feed`.** They take indexes from `str/index-of` / `last-index-of` (units) and cut with `rt-ssub` and `.-length` (bytes). The data is the child's raw stdout/stderr bytes. Any non-ASCII output before an `ESC _` mark or an error header gives a wrong cut, and so does a read that splits a UTF-8 sequence. Should become: a binary buffer with a byte search, or `.indexOf` throughout.
2. **`/home/user/c7/inspect/blob_broker.vs:47-60` (user namespace): `pct-decode`.** `n` is `(count s)`, in units, but the loop reads bytes with `.charCodeAt` up to `n`. Raw UTF-8 in a query is cut short. Should become `.-length`, or build a binary.
3. **`/home/user/c7/src/vs/browser/serve.vs` (no `{:vs/lang true}` marker, so a user namespace):**
   - `:70-76` `dirname` / `basename`: a `str/last-index-of` unit index is passed to `rt-ssub`, which cuts bytes. A non-ASCII path gets the wrong name. `basename` feeds the `X-Veil-File` header (`:121`), and `dirname` gives the project root (`:295`, `:315`).
   - `:208-211` `type-of`: the same mix.
   - `:284-286` `read-text`: `nl` comes from `str/index-of` (units) and is then read with `(.charCodeAt raw (dec nl))` (bytes). CRLF is detected wrongly when non-ASCII text comes before the first newline.
4. **`/home/user/c7/src/vs/bin.vs` (`vs.bin`, the new public bytes API) is broken. It has no test and no caller.**
   - `:43-46` `hex`, `unhex`, `to-b64` and `from-b64` call `enc/bytes->hex`, `enc/hex->bytes`, `enc/bytes->b64` and `enc/b64->bytes`. On VS these are `(def … nil)` (`/home/user/c7/vendor/eve/adapters/encoding/vs/src/eve/encoding.vs:221-229`), so every call calls nil.
   - `:47-50` `join` and `u32le` pass a B1 binary to `eve.bin/of-bytes`. That function does `alength` plus `enc/arraycopy` on what it expects to be eve.encoding's byte array (`/home/user/c7/vendor/eve/src/eve/bin.cljc:113-117`, `:139-143`; `host-bytes-type` is `(type (enc/make-bytes 0))`). Core's `alength` has no binary arm (`core.vs:21820`). This is likely to throw; I have not run it.
5. **`/home/user/c7/src/vs/session.vs:45-51`: the HMAC joins byte strings with `str`.** The calls are `(str (-xor-pad k 92) (crypto/sha256 …))` and `(str (-xor-pad k 54) msg)`.
   - **Surrogate join (new with B1):** if a pad ends in `ED A0-AF xx` and the next piece starts with `ED B0-BF xx`, the bytes are rewritten. This is rare, but fixed for a given secret.
   - **Leading 0x01 (already there before B1):** a secret starting with `7` (0x37, so ipad starts 0x01) or `]` (0x5d, so opad starts 0x01) loses that byte, giving a wrong signature on any pair without the TXT1 lead mark. The mark is the generation-1 work (§7.2), not on the shipped pair.
   - Should become `binary`, or `rt-bytes`, joins.
6. **`/home/user/c7/src/vs/http/router.vs:134`: `(defn- -byte [s i] (int (nth s i)))`.** `nth` reads a UTF-16 char while the loop bounds (`:145`, `:157`) are byte counts in this lang namespace. It is harmless today, because the first non-ASCII char ends each loop. Should become `.charCodeAt`.
7. **`/home/user/c7/inspect/launch.vs:156-158` `stat-of`:** `str/index-of` / `last-index-of` (units) are cut with `rt-ssub` (bytes) on `/proc/<pid>/stat`. A non-ASCII process name breaks it.
8. **`/home/user/c7/test/vs/toolchain_sourcemap_test.vs:99, 111` (latent):** `(count body)` in a user namespace on a byte string. It is right only because every byte is below 0x80.

**Pitfall for every migration below.** `(vec binary)` and `(seq binary)` give *signed* bytes, and `bytes/byte-string?` is false for a binary. So the `:else (vec x)` arms would silently produce negative "bytes" if handed a binary. Those arms are in `coordinator.vs:62`, `blob_crypto.vs:33` and `blob_io.vs:52`.

## Kernel and compiler

**`/home/user/c7/src/vs/kernel/wasm/program_runtime.vs` (these rows are the prerequisite for everything else):**
- Rows that take only a string, so a binary is refused:
  - `rt-crypto-sha256` :31699 traps (`unreachable`) on a non-string, and `rt-crypto-aes-ctr` / `aead-seal` / `aead-open` (:31690ff) are in the same block.
  - `rt-b64-encode` :31107 returns nil.
  - `rt-block-adopt!` :31008, plus `rt-attest!` / `rt-root-stamp!` (:150).
  - Category 1. They should become binary arms: a binary's layout (count @16, bytes @24) is a string leaf's.
- Rows that return a byte string: `rt-block-text` :30978, `rt-block-image` :31042, `rt-child-image` :30815, `rt-header-ext` :30850, `rt-crypto-*`, `rt-b64-decode`, and the WASI `path-read` / `path-filestat` / `path-readdir` arms. Category 1. Each needs a binary result, or a binary twin row.
- `rt-slot-text` :31410 returns the 64-byte slot as base64 **text**, and `rt-slot-value` :31432 takes base64 text. Every caller decodes or encodes inside the same process. Category 2, with no boundary that needs text. Should become a binary slot row.
- `rt-byte` :27242, `rt-bytes` :27252, `rt-bytes-all` :27271: the byte view (B6 work).

**`/home/user/c7/src/vs/core.vs`:**
- `:1112-1141` `atom-ext-cid` builds the 64-byte ExtCID out of `rt-strleaf`, `rt-byte` and `rt-strput`. Category 1; should be a binary.
- `:1150-1165` `atom-from-ext-cid` relies on a string leaf's payload sitting @24, which is the binary layout. Category 1.
- `:13099-13113` `byte` / `bytes` (byte view). Category 1, B6.
- `:8714-8720` `(apply bytes …)`. Category 1, B6.
- `:13122-13125` `prog-h-arr-bytes-str` appends one byte at a time with `rt-bytes`, which is quadratic. Optimize to one `bin_new` and a copy.
- `:13127-13140` `binary` and `binary--&` are built through byte strings and then copied by `rt-bin-of`, so every build costs two copies, and the `--&` loop is quadratic in the number of pieces. Should become a kernel row that sizes the result once.

**Other compiler files:**
- `/home/user/c7/src/vs/wasm/encode.vs:1277-1297`: the `od-*` byte layer (module bytes as a leaf string, built from `rt-byte`). Category 1.
- `/home/user/c7/src/vs/jit_wasm.vs:12255-12262` and `13826-13832` measure the `str` + `(byte 1)` hazard. They are evidence, not sites to change.
- `/home/user/c7/src/vs/wasm/cabi.vs:262-268` lifts and lowers UTF-8 strings. Category 3.

## Core and host bridge

**`/home/user/c7/src/vs/host.vs`** (all category 2). Frames are JSON text in both directions (`:80-87`). Text is truly needed unless the frame format gains a binary payload. The VS side should still turn base64 into a binary once, at the edge (for example `:as :binary`), using a kernel base64 row.
- `:254-271` `net-read` / `net-write` with `:b64`.
- `:282-306` `:body-b64` from `body_b64`, and `respond!`.
- `:310-330` fetch `:as :b64` and `:body-as :b64`.
- `:395-418` `do-fetch` and `binding-fetch`.
- `:530-534` `random-hex` returns hex text of the bytes.
- `:538-575` the prove family's base64.
- `:68-77` `-frame-arg` has a fast path for long base64 strings, as does `/home/user/c7/src/vs/cljs/json.vs:84`. Both exist only because bytes ride as text.

**`/home/user/c7/src/vs/crypto.vs`** (category 1):
- `:44-91` the API is byte strings in and out. `byte-string` (`:73-91`) has no binary arm, so it refuses a binary.
- `:97-129` hex in both directions.
- `:136`, `:153`, `:170`, `:177` call the rows.
- `/home/user/c7/src/vs/main/build.vs:98-103` measured the existing hazard: a byte string starting with 0x01 is not `string?`, so `vs.crypto` refuses it.

**`/home/user/c7/src/vs/session.vs`:**
- `:29-35` `-len` / `-byte` / `-str-of-bytes`. Category 1.
- `:60-110` base64url. Category 2: cookie text is a real text boundary.

**`/home/user/c7/src/vs/eve_disk.vs`:**
- `:607-628` `enc-bin` / `dec-bin` go binary → `rt-bin-str` → `mmap/bytes!`, and `mmap/bytes` → `rt-bin-of`: two copies each way. Category 1, optimize with a binary-aware mmap row.
- `:456`, `:473`, `:584-592`, `:1538-1540`: text. Category 3.

**`/home/user/c7/src/vs/main/fs.vs:182-188`** documents that `str` drops a 0x01 lead from a byte string. It is evidence of the same hazard.

## Net stack (`/home/user/c7/src/vs/net/`, all `{:vs/lang true}`)

- **`bytes.vs`, the whole namespace.** Category 1. Retire it into `vs.bin` once `vs.bin` covers `of-ints`, `ints`, `slice`, `hex-at`, `zero-at?`, `read-i32le`, `u8`, `len` / `at`, and `binary?` in place of `byte-string?`.
- **`coordinator.vs`:**
  - `:57-62` `-ints`, `:66-77` base64, `:88-126` the skeleton codec over int vectors plus `of-ints`. Category 1.
  - `:79-80`, `:192-203`, `:221-225`, `:239-243` blobs in the broker's JSON body. Category 2; JSON needs text.
- **`s3_sign.vs`:**
  - `:61-75` `bytesToHex` / `hexToBytes` over vectors, `:82-83` `-bstr`, `:85`, `:89-100` HMAC pads built with `of-ints` and `rt-bytes`, `:127-134` key derivation. Category 1.
  - `:43-48`, `:108-123`, `:230`. Category 3.
- **`blob_crypto.vs`:**
  - `:30-35` `-ints` / `-bytes-str`, which is `(apply str (map byte v))`.
  - AES runs over persistent vectors (`:37ff`) although the kernel has `rt-crypto-aes-ctr`.
  - `:171` IV via hex round trips, `:183-200`.
  - Category 1, and a large speed win when moved to a binary plus the kernel row.
- **`blob_io.vs`:**
  - `:49-54`, `:58-64`, `:102`, `:160-168`, `:355-379` (the slot codec over vectors). Category 1.
  - `:171-187`, `:209-217`, `:230-231` GET `:as :b64`; `:265-268`, `:298-299` PUT `:body-as :b64`. Category 2.
- **`snapshot.vs:34-148`** (category 1). `:50` and `:105` are a base64 round trip with the kernel's slot rows. Category 2, internal only.
- **`eve_wire.vs:39-174`**: the encoded body is a byte string. Category 1. The strings inside are real UTF-8 payloads.
- **`walk.vs:57-341`**: block images via `rt-block-text` / `rt-block-image`; `:66` xor-ee through a vector round trip. Category 1.
- **`graft.vs:27-81`** (GRFT codec and Bloom filter) and **`remote_atom.vs:78-79, 157, 174, 186`**. Category 1.
- **`store.vs`, `run.vs`, `wire.vs`, `blobs.vs`, `broker.vs`, `presign.vs`** are faces over `eve.net.*`, which uses byte vectors. See the eve section.

## HTTP and Cloudflare

- **`/home/user/c7/src/vs/http/net.vs`:** `:12-14` says `:body` is a byte string; `:79-112`. Category 1. `:121`, `:129`, `:148` are the `:b64` read and write on the bridge. Category 2. `:31-69` is header parsing. Category 3.
- **`/home/user/c7/src/vs/browser/serve.vs`:** `:83` reads file bytes; `:100-110` `unquote-path` builds bytes with `rt-byte` and `vs.net.bytes/join`; `:240-268` `utf8?` is a validator over a byte string. Category 1. The category-4 sites are listed above.
- **`/home/user/c7/src/vs/cf/worker.vs`:** `:125-131` passes `:body-b64` through. Category 2. `:184-196`. Category 3.
- **`/home/user/c7/src/vs/http_server.vs:6`, `/home/user/c7/src/vs/base/http_server.vs:14-16`, `/home/user/c7/src/vs/base/http.vs:9`, `/home/user/c7/src/vs/http.vs:7`**: the `:body-b64` contract. Category 2.
- **`/home/user/c7/src/vs/http/url.vs`**: category 3.

## Toolchain (all `{:vs/lang true}`: not broken by B1; category 1, B6 work, migrate last)

- **`bytes.vs` and `bake.vs`'s `;; ── bytes` section (`bake.vs:15-366`)**: byte strings, LEB128, `join-bytes`, `bytes-of-ints`. Both files must be edited together (the byte-for-byte copy rule).
- **Module bytes:** `bake.vs:2820` emits the module as a byte string (82 join/put sites and 76 `.charCodeAt` in `bake.vs`).
- **The other readers:** `wasm.vs` (27 `.charCodeAt`, the binary reader), `validate.vs` 15, `callgraph.vs` 24, `symtab.vs` 7, `seal.vs` 5 (`:44`, `:108`), `stream.vs` 2, `code.vs`.
- **`records.vs`:** `:53` `read-bytes`, `:55` reads the `filestat` byte, `:85` `write-bytes!`; 92 `.charCodeAt` in all.
- **`session.vs:698-745`**: a base64 codec for the net bridge, used by `/home/user/c7/toolchain/session-start.vs:355-357`. Category 2.
- **`sourcemap.vs:19-60, 197-223`**: base64 inside the source map's `data:` URL. Category 2; the format needs it.
- **`image.vs`** slurps a `.cwasm` to hash it. Category 1.
- **`main/*.vs`** read bytes only through host methods, which is consistent. `/home/user/c7/src/vs/main/compose.vs:84-105` reads the symtab bytes. Category 1.

## Tier, merkle, disk, meter, aegis

- **`/home/user/c7/src/vs/tier.vs`:**
  - `:9-13`, `:82`, `:152-176`: the tier contract is "page CID → base64 text". The kernel side (`rt-page-tier!`, `eve_page_adopt_b64`) is in-process and could take a binary; only the OPFS/IDB host hop (`:692-697`, `host.vs` opfs/idb) needs text. Category 2.
  - `:219-227`, `:243-299`, `:306-388` (`rt-block-text`, the `from-b64` of the slot text at `:321`, `to-b64` at `:385-386`). Categories 1 and 2.
- **`/home/user/c7/src/vs/merkle.vs`:**
  - `:62-77`, `:125-180` (key text cut from byte strings, typed by their lead byte). Category 1.
  - `:97`, `:557`, `:656` call `rt-slot-value (rt-b64-encode …)`; `:626-628` and `:714-716` decode `rt-slot-text` from base64. Category 2, internal only.
- **`/home/user/c7/src/vs/meter/input.vs:78-80, 91-169, 238-352`**: category 1. `:273` does xor-ee through a vector round trip.
- **`/home/user/c7/src/vs/aegis/header.vs:60-117`** (user namespace, but safe: it only calls `vs.net.bytes`). Category 1.

## Tests (`/home/user/c7/test/vs/`)

- **19 files require `vs.net.bytes`** and migrate with it: attestation, attestation_branches, net_walk, struct_value_digest, scalar_blocks, meter_input, net_run, merkle_sorted, net_snapshot, net_wire_stand_in, tl_01b, tier_write_prog, net_remote_atom, extcid_v3_layout, mm_p2_value_words, blob_enc, eve_wire, merkle_diff, net_graft. Category 1.
- **Local byte-string helpers:** `net_fixtures_test.vs:13-45` and `eve_wire_test.vs` (`rt-bytes`). Category 1.
- **`atom_transfer_test.vs:246-251`** reads the ExtCID with `.-length` / `.charCodeAt`. Category 1.
- **`tl_02b_coordinator_lifecycle_test.vs`** covers the base64 wire. Category 2.
- **`binary_abi_test.vs`, `str_bytes_test.vs`, `print_bytes_test.vs`** pin the byte view itself. They get rewritten or retired with B6.
- **`b1_*`** tests already use the binary value.

## test-hosts, inspect, repl, scripts, hosts

- **`/home/user/c7/repl/host.vs`:** `:161`, `:189`, `:216`, `:246`, `:273`, `:283` are the `:b64` bridge (category 2); `:92`, `:118-119` are byte-string buffers (category 1); the category-4 site is above.
- **`/home/user/c7/inspect/cf_sim.vs`:**
  - `:64-82` `utf8-text` over a byte string. Category 1.
  - `:124-145`, `:160-174`, `:277` are `body` / `body_b64` and the net `:b64` path. Category 2.
  - `:219-233` scans frames in units, which is consistent. Category 3.
- **`/home/user/c7/inspect/launch.vs:86-108`** builds UTF-8 with `rt-byte`. Category 1.
- **`/home/user/c7/test-hosts/progs/blob_io.vs`, `page_tier.vs`, `/home/user/c7/test-hosts/workerd/progs/blob_io_worker.vs`**: `vs.net.bytes` users. Category 1.
- **`ring_hello.vs`, `workerd/progs/blob_store.vs:96-102`, `wasmtime/progs/echo_server.vs`**: base64 bridge. Category 2.
- **`/home/user/c7/scripts/gen-net-fixtures.vs:20-67`**. Category 1.
- **Host wrappers that do the other side of the base64 frames** (category 2): `/home/user/c7/hosts/cloudflare/wasi.mjs:154-193, 206, 290-292`, `/home/user/c7/term/hosts/node/vs-serve-node.mjs:45-65`, `/home/user/c7/term/hosts/browser/dom.js:84-92, 184-204`, `/home/user/c7/term/hosts/wasmtime/vs-term:775, 842, 864-882`, `/home/user/c7/hosts/lpy/lpy_host.py:17, 143-145` (region bytes as base64).

## Eve side (`/home/user/c7/vendor/eve`)

- **`src/eve/net/bytes.cljc`**: byte vectors are eve.net's binary form. On VS its codec slots are nil, so base64 and hex run the portable code one byte at a time over vectors. Category 1; should become `eve.bin` values, an eve-repository change.
- **`src/eve/bin.cljc:113-137`**: on VS the host byte type is eve.encoding's byte array, not the B1 binary. So `->bytes` copies byte by byte through `fio/u8`, and `of-bytes` refuses binaries. The VS host-bytes type should be `binary`. Category 1, and the root cause of item 4 above.
- **network-atoms (`apps/network-atoms/src/eve/net/`)**, references to `b/` per file: codec 90, pages 39 (`:460-461` page base64 ⇄ vector), snapshot 11, graft 10, blobs 7 (`:59`, `:74`, `:93` base64), atom 7, gateway 3 (`:176`, `:198`, the JSON wire), wire 2 (`:32`, `:109`), presign 1, crypto 1. Category 1, plus category 2 for the JSON wire.
  - `store.cljc:19, 42-79` keeps blobs **in memory** as base64 text. Category 2, and no boundary needs text there.
- **VS adapters (`adapters/*/vs/src/eve/`):**
  - `crypto.vs:10` sha256 goes vector → `of-ints` → row → `ints`, and AES/GCM stay portable over vectors although the kernel has the rows. Category 1.
  - `dom/vs_host.vs:28-35, 106, 132`, `http.vs:17-31, 40`, `http_server.vs:19-34`: base64 at the bridge (category 2) through per-byte vectors (category 1). `http_server.vs:27` re-encodes every text body to base64.
  - `encoding.vs:24-29, 168-177` emulates byte arrays (category 1). `:226-229`: the nil codec slots should be the kernel's base64/hex rows over binaries.
  - `flat_io.vs:146-200`: the writer is a growable byte array, sealed into a binary by copying. Category 1, optimize.
  - `region.vs:82` and `slab_io.vs:91`: byte-array reads. Category 1.

## Category 3 (legit text), counts only

`.charCodeAt` per file:

| Group | Files and counts |
|---|---|
| Source text | `src_api.vs` 52, `cst.vs` 43, `main/read.vs` 41, `main/java.vs` 19, `main/run.vs` 15, `jit_wasm.vs` 18, `cljs.vs` 17, `cljs/json.vs` 17, `main/build.vs` ~9, `reader.vs` 9, `wasm/recognize.vs` 9, `analyzer.vs` 8, `wasm/parse.vs` 7, `macros.vs` 6, `main/compose.vs` ~4, `vsfmt.vs` 5, `ir.vs` 5, `analyzer_scope.vs` 4 |
| Toolchain text | `toolchain/corpus.vs` 20 (source), `toolchain/manifest.vs` 24 and `mintplan.vs` 25 (mostly JSON/text) |
| REPL, term, HTTP | `src/repl/session.vs` 4, `src/repl/eval.vs` 4, `src/term/io.vs` 3, `http/url.vs` 3, `watcher.vs` 2, `nrepl/bencode.vs` 1 (byte lengths, lang namespace) |
| One each | `intern.vs`, `file.vs`, `browser_loader.vs`, `src_cmd.vs`, `src/repl/vocab.vs`, `src/repl/read.vs`, `src/repl/print.vs`, `src/term/lineedit.vs`, `main.vs`, `main/test.vs` |

## Summary

Counts are the entries in this report.

| Area | Files | Cat 1 | Cat 2 | Cat 4 |
|---|---|---|---|---|
| Kernel / compiler | 4 | ~14 | 2 | 0 |
| Core and host bridge | 6 | ~10 | ~9 | 2 (vs.bin, session HMAC) |
| Net stack | 16 | ~30 | ~8 | 0 |
| HTTP / Cloudflare | 8 | ~5 | ~7 | 2 (serve.vs, router) |
| Toolchain | 21 | ~20 | 2 | 0 |
| Tier / merkle / disk / meter / aegis | 5 | ~12 | ~6 | 0 |
| Tests | ~25 | ~23 | 1 | 1 (latent) |
| test-hosts / inspect / repl / scripts / hosts | ~14 | ~8 | ~12 | 3 (src/repl/host, blob_broker, launch) |
| Eve | ~20 | ~18 | ~8 | 0 (vs.bin's cause is eve.bin's type) |

**Recommended order:**
1. **Fix the category-4 sites now.** They are independent of everything else.
2. **Kernel rows.** Give `rt-crypto-*`, `rt-b64-*`, `rt-block-adopt!`, `rt-attest!` / `rt-root-stamp!` and `rt-slot-value` binary arms; add binary twins of `rt-block-text` / `rt-block-image` / `rt-child-image` / `rt-header-ext` / `rt-slot-text`; and stop `binary` building through byte strings. Everything else depends on this.
3. **The two libraries.** Make eve.bin's VS host bytes the B1 binary, fill eve.encoding's codec slots, and bring `vs.bin` up to `vs.net.bytes`'s surface. Add binary arms to `vs.crypto`.
4. **Leaf codecs.** `s3_sign`, `blob_crypto` (which should switch to the kernel AES row), `snapshot`, `eve_wire`, `graft`, `walk`, `meter/input`, `aegis/header`, `merkle`, `tier`, `eve_disk`'s mmap copies.
5. **Wire consumers.** `coordinator`, `blob_io`, `remote_atom`, `http/net`, `browser/serve`, `cf_sim`, `src/repl/host`, with one base64 → binary decode at the bridge edge (`vs.host` `:as :binary`). Then the eve adapters (`crypto`, `dom`, `http`, `http_server`) and network-atoms on eve's side.
6. **Tests move with each library.** Retire `vs.net.bytes` once it has no callers.
7. **Last: the toolchain and `byte`/`bytes` (B6).** These are lang namespaces and still correct. The corpus is pinned and the `bytes.vs`/`bake.vs` copy rule applies.
8. **Separately:** JSON frames keep base64. Removing it needs a binary payload in the frame format, which is a host-protocol decision across five wrappers.
## Done (2026-11-26, through 4:29 PM ET; VS `claude/epic-gauss-plitax`)

Each row: the site, the commit, and its named test and result. "After the mint" means the test reaches an eve facade,
which compiles eve from source until a served stream covers it. The landing lane's decision C mints only the four
roots' closure, so those tests wait on B.

| site | change | commit | test |
|---|---|---|---|
| kernel crypto + base64 rows | take the binary and answer in kind | `9bf8fe3593` (CP30) | u1b_crypto_binary_test PASS on CP30 |
| kernel block / slot rows | binary arms and `-bin` twins | `e79c734c7f` (CP30) | (with the above) |
| eve.encoding codec slots (eve) | kernel base64, hex table | `6ac10c72cf` | vs.bin probe |
| eve.crypto AES-CTR / GCM (eve) | the kernel's rows | `ae9d0837c4` (eve `747b22ec`) | NIST vectors, probe |
| eve.http / eve.http-server base64 (eve) | the kernel's rows | `47616d0509` (eve `ce3a4b95`) | rt-b64-encode probe vs Python |
| eve.dom bridge base64 (eve) | the kernel's rows | `a98b28983b` (eve `a5de6e24`) | binary base64 probe vs Python |
| vs.base.net.crypto AES | the kernel's row; byte join off `str` | `a6e4914f0d` | blob_enc_test: after the mint |
| vs.bin | covers vs.base.net.bytes's operations | `49709b0b53` | probe vs Python |
| src/inspect/launch.vs JSON | vs.cljs.json; the rt-byte reader deleted | `0f7ede74a0` | reader probe |
| vs.base.net.wire skeleton codec | in place (at, read-u32le, hex-at) | `b757a54ea4` | tl_02b, net_wire_dialect PASS |
| set-root XOR-0xEE key (walk, blobs, meter) | a digit-for-digit hex map | `ba7ce64574` | meter_input PASS; walk / blobs after the mint |
| **vs.base.net.blobs `(apply str (map byte v))`** (category 4: a text join dropped a leading 0x01) | `of-ints`; slots decoded in place | `6b707c5b18`, `d3831f7ede` | u1b_blobs_bytes_test: after the mint |
| vs.merkle slot → rt-slot-value; page CID | binary, no base64; in place | `d2f6fbb79b` | merkle_diff, struct_value_digest: after the mint |
| vs.base.net.snapshot | slot as binary; tail and SHA in place | `dfc33ba0a3`, `d3831f7ede` | net_snapshot_test PASS |
| vs.base.net.graft decode | each SHA by hex-at | `7933c66fda` | net_graft_test PASS |
| vs.base.net.walk header pieces | rt-ssub | `d3831f7ede` | after the mint |
| vs.meter.input slice | rt-ssub | `ca285a8b8b` | meter_input_test PASS |
| vs.aegis.header extension fields | rt-ssub | `9952c9aebc` + fix `6d91ce2eec` (a trailing comment had swallowed the parens) | attestation_test, attestation_branches_test PASS |
| vs.browser.serve unquote-path | a %-free path as itself; else ints joined once (of-ints) | `5d20f00be1` | probe: six paths equal to Python's unquote_to_bytes |

**Still open:**
- `vs.base.net.bytes/slice` itself (a one-byte join): it is an eve-closure source, so it waits for the full mint (B).
- The callers' move from vs.base.net.bytes to vs.bin (steps 5–6).
- tier.vs's base64 page contract (category 2: the kernel's page rows have no binary arm yet).
- The toolchain (step 7, last).

## Batch 2 — the bases onto the binary (`vs.base.bin`), 2026-11-26 evening (John: "get all those done all at once")

`vs.base.bin` (`src/vs/base/bin.vs`, no eve) holds the binary's operations under vs.base.net.bytes's names; a library
moves by its require and hands binaries where it handed byte strings. MEASURED (probe, bytes ≥ 0x80): equal to Python on
every operation. Two costs learned and fixed: the core's variadic `binary` copies the growing body per piece (join now
goes through the kernel's one-copy byte join: `c3c0adf3f1`, `9746ee19a8`), and there is no binary sub-range row, so a
slice copies its whole binary (`slice`'s docstring) — a reader that cuts many fields from one large binary reads through
one string view (vs.base.wire, vs.base.net.snapshot). **Open: a kernel `rt-bin-sub` row** (a landing item).

| group A file | commit | named test |
|---|---|---|
| vs.base.net.graft | `4e2724e1e0`, `a78b0d2dd9` (tracking's Bloom a binary) | net_graft_test PASS |
| vs.aegis.header | `4e2724e1e0` (rt-header-ext-bin; attest!/root-stamp! binary arms) | attestation_test, attestation_branches_test PASS |
| vs.meter.input | `a78b0d2dd9` | meter_input_test PASS |
| vs.base.wire (eve-wire codec) | `cda259f4ba`, `c39f5cb98b`, `c3c0adf3f1`, `9746ee19a8`, `caf0093760` | eve_wire_test PASS (the 64 MB pages map included) |
| vs.base.net.snapshot | `df8bc50f0a` | net_snapshot_test PASS |

| group B file (an agent) | commit | named test |
|---|---|---|
| vs.net.s3-sign | `efbc658db5` | s3_sign_test PASS |
| vs.merkle | `ee02da929c` | probe-equal; merkle_diff after the mint |
| vs.base.net.crypto | `f18ad3ecb5` | probe-equal; blob_enc after the mint |
| vs.base.net.blobs | `b04b97b709` | probe-equal; net_run after the mint |
| vs.base.net.walk | `99f3ed5545` | probe-equal; net_walk, merkle_sorted after the mint |
| vs.base.net.pages | `b2b41dc90f` | probe: root, page CIDs and lengths equal; old writer DEFECT below |
| vs.base.net.wire | `14b9c43a6a` | tl_02b, net_wire_dialect, tl_02c PASS |
| vs.bin (facade) | `c4935a4412` | u1_facades after the mint |

**Defect found, re-derived (the OLD vs.base.net.pages writer, before `b2b41dc90f`):** over an 829-block value, its
32-byte class page held 295 of 305 blocks whose bytes are not the slab's (INT32 boxes); the root, page CIDs and lengths
were right, the other pages exact; the new writer holds every block as the slab does (receipt:
scratchpad/pages-rederive/out.txt). The cause in the old code is not pinned (the code is replaced); data it wrote is
suspect.

**Left on byte strings, with the reason:**
- `src/inspect/cf_sim.vs`, `src/inspect/blob_broker.vs`: the host bridge's request and response bodies, which cross as text
  and base64 by design (category 2, a real boundary).
- The test-host programs (`test/hosts/progs/blob_io.vs`, `page_tier.vs`, `test/hosts/workerd/progs/blob_io_worker.vs`)
  and `scripts/gen-net-fixtures.vs`: they call group B's blob API, so they follow it once it is in.
- vs.base.net.bytes itself (an eve-closure source): it rides the next full eve mint.
