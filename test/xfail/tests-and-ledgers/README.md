# test/xfail/tests-and-ledgers — red-first tests of work L16 (tests-and-ledgers)

Tests written before their producer reached a builder. Each asserts the contract (the standard's published vectors, VSv1's own
deftest bodies), never today's divergence. They are never in `vs/test/` (rule 5: nothing red by design in the discovered suite);
each moves to `vs/test/vs/` in the commit that shows it green. Run the directory with
`VS_TEST_DIR=$PWD/vs/test-xfail/tests-and-ledgers vs/bin/vs test -v` (no legs over a `VS_TEST_DIR` suite).

## The red, measured 2026-10-14 (US Eastern) on the committed builder, tree = bg-L16 after the `byte` fix

```
  WALLED(run: form 32 vs.core/rt-crypto-aead-seal) crypto_aead_kat_test.vs
  WALLED(run: form 259 vs.core/rt-crypto-sha256) crypto_kat_million_a_test.vs
  WALLED(run: form 261 vs.core/rt-crypto-sha256) crypto_kat_test.vs
  WALLED(run trap) tl_01e_blob_large_payload_test.vs
  WALLED(compile rc 75: X 2 0 3217 Unable to resolve symbol: auto>> in this context) tl_04e_auto_transducify_port_test.vs
VS-TEST: files=5 pass=0 fail=0 walled=5
```

| file                                   | gaps · constraints | red because                                                                             | first thing that needs the builder                                                                                                                                                                                | goes green when                                                                                                           |
| -------------------------------------- | ------------------ | --------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| `crypto_kat_test.vs`                   | TL-03 · L16/C6 C7  | the `vs.core/rt-crypto-sha256` row (program_runtime.vs) is not in the committed builder | the first deftest, `sha256-fips-abc`: `(crypto/sha256-hex (.getBytes "abc"))` calls `rt-crypto-sha256` (form 261). Everything before it (`hex->bytes`, `byte-string`, `bytes->hex`) runs on the committed builder | a builder carrying the four `rt-crypto-*` rows (the chain's cut)                                                          |
| `crypto_kat_million_a_test.vs`         | TL-03 · L16/C6     | same row                                                                                | the 10^6 x "a" digest (form 259)                                                                                                                                                                                  | same                                                                                                                      |
| `crypto_aead_kat_test.vs`              | TL-03 · L16/C7     | the `vs.core/rt-crypto-aead-seal` row                                                   | `aead-gcm-test-cases-13-16`, the first `crypto/aead-seal` (form 32)                                                                                                                                               | same                                                                                                                      |
| `tl_01e_blob_large_payload_test.vs`    | TL-01 · L16/C5     | `vs.net.s3-sign`'s pure-`.vs` SHA-256 traps (at 64 KB too)                              | the run traps with no form named (the README of test-ledger records the blob-io SHA path as the cause, measured at 64 KB)                                                                                         | blob-io hashes through `vs.crypto/sha256` (work doc §6, "Named unit for the owner of blob-io") on a builder with the rows |
| `tl_04e_auto_transducify_port_test.vs` | TL-04 · L16/C8     | `auto>>` and the other VSv1 auto-* macros do not resolve on the committed builder       | compile (L06's macros)                                                                                                                                                                                            | L06's auto-* macros on a builder; `vs/scripts/check-tl04-mapping --run` reads the 26 pending rows                         |

## tl_01e: the exact red (measured 2026-10-14 ~1:25-1:37 AM ET, committed builder, tree = bg-L16)

`VS_TEST_DIR=$PWD/vs/test-xfail/tests-and-ledgers vs/bin/vs test -v` -> `WALLED(run trap) tl_01e_blob_large_payload_test.vs`. The launcher names no form; the program
itself says (the file compiled with `vs compile` and run with `wasmtime run -W exceptions=y -W shared-memory=y -W threads=y`, at 65,536 elements instead of 16 MB):

    out of memory: no memory left in the slab, building a vector. A compiled program frees only what an atom's write replaces (vs/docs/architecture.md, Memory).
    ... wasm trap: wasm `unreachable` instruction executed

Bisected by six scratch programs that grow the test's body one call at a time (64 KB; every probe prints, so the last line printed is the last call that returned):
`prng-byte-string` (payload built, 63,070 bytes) OK -> the FIRST `(b/sha256Hex payload)` OK (`fff8ddcb…`) -> `b/loadBlobIntoSlab` OK -> `b/readBlockBytes` OK (`(= (seq payload) (seq back))`
true) -> `(apply str back)` OK -> the SECOND `(b/sha256Hex …)` over a string of the same size: the trap above. So the cause is cumulative, not one call: `vs.net.s3-sign`'s pure-`.vs`
SHA-256 (`-schedule` builds a 64-word vector per 64-byte block with `conj`, `-sha` a padded vector of the whole message; a compiled program has no collector) leaves
enough garbage that the second hash of 64 KB does not fit the slab; at 16 MB one hash cannot. The test body itself (`prng-byte-string`, the fake platform's one preallocated array) was
fixed in unit 1 and is not the cause. THE UNIT (owner of `vs.net.blob-io`, L14's file; precondition: a builder carrying the `rt-crypto-*` rows — the chain's cut after this work merges):
`vs/src/vs/net/blob_io.vs` `sha256-hex` (line 55) calls `vs.crypto/sha256-hex` instead of `s3/sha256Hex`, and `s3_sign.vs`'s own `-sha`/`-schedule`/`-compress`/`-pad` (a pure-`.vs`
hasher, rule 16: one hasher, the kernel's) are retired. Done bar: the command above reads `PASS` for `tl_01e`, then `git mv` it to `vs/test/vs/`; `vs test tl_01 tl_02` stays `pass`.

**The rows HAVE been executed (round 2), without a builder.** `vs/test/test-ledger/rows_direct_crypto.py` (tl-03g) links kernel.wasm +
runtime.wasm + the assembled `program-runtime.wat` on one shared memory and calls `prog:vs.core/rt-crypto-sha256 / -aes-ctr / -aead-seal /
-aead-open` with kernel-built strings: the FIPS 180-4 / SP 800-38A / GCM 13-16 vectors, tamper and shape cases all answer (see the work doc §8 for
the run). What it cannot execute is the `.vs` half — `vs.crypto`'s own code (hex->bytes, the byte table, argument checks) and these three files —
because the committed builder carries no row; that is what the WALLED lines above are.

**History, so the diagnosis is not repeated.** At 80fe158ef the three crypto files walled one step EARLIER, on
`vs.core/byte` (`WALLED(run: form 32 vs.core/byte) crypto_aead_kat_test.vs`, `form 259 … crypto_kat_million_a_test.vs`,
`form 261 … crypto_kat_test.vs`; the audit's measurement): `crypto.vs` spelled the one-byte string with the USER-namespace name in a
language-marked namespace (the marker leaves at UN N.6), where it is the bare `(byte n)` (vs/docs/abi.md §Bytes; analyzer.vs `num-full-name`). That was a
producer defect in `vs.crypto`, not an absent row; fixed in the next commit. The vectors themselves are verified kernel-direct by
`vs/test/test-ledger/kernel_direct_crypto.py` (tl-03f) — the rows have still never been called from a `.vs` program.
