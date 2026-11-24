# test-ledger — executable tests for docs/test-plans/test-ledger-test-plan.md

33 tests (24 correctness · 1 perf · 8 missing) plus the shared fixtures,
implementing the test-ledger test plan of 2026-10-11. Run everything with:

    vs/test/test-ledger/run [test-id ...]

`run` prints one `TL-RESULT: <id> <PASS|FAIL|BLOCKED|ERROR> <msg>` line per
test and a `TL-SUMMARY`. Exit 0 iff every non-blocked test passes. Run with
`nice` on a quiet box; the vs suite timed out at 25 min under agent load
before — note the load in any report.

## Layout

- `run` — master runner (script tests + the `.vs` ledger tests).
- `lib.sh` — shared helpers (paths, `TL-RESULT` printer).
- `tl-*.sh` — script tests (compile probes, ledger audits, env checks,
  the `--jobs` benchmark). Each is standalone: `./tl-07a-*.sh`.
- `kernel-whitebox-audit.tsv` — tl-06a's machine-readable supersession
  audit (73 VSv1 `test/kernel_*` files @ `1b37d45e` → VSv2 disposition).
- `mjs-supersession-ledger.tsv` — tl-10a's ledger (19 `.mjs` files).
- `kernel_direct_crypto.py` — tl-03f's driver (RETIRES when `crypto_kat_test.vs`, `crypto_kat_million_a_test.vs` and `crypto_aead_kat_test.vs` are green on a landed builder — master plan §2 rule 1: the language's contract is held by `.vs` tests; delete it and tl-03f in that commit; it reads `test/aegis/fixtures`, so it runs from a full checkout only): the kernel's SHA-256 / AES-256 (and, with the AEAD module built, AES-GCM) held to FIPS / NIST vectors, python `wasmtime` over kernel.wasm.
- `rows_direct_crypto.py` — tl-03g's driver (same RETIREMENT CONDITION as `kernel_direct_crypto.py`): the four `vs.crypto` ROWS (`program_runtime.vs` rt-crypto-sha256 / -aes-ctr / -aead-seal / -aead-open, as assembled in `program-runtime.wat`) EXECUTED over kernel.wasm + runtime.wasm — the only place the rows run before a builder carries them (the chain's cut after this work merges). Strings are built by the kernel's `string_create` (a leaf, ≤ 10,000 B) and `string_concat` (a rope, any size), read back by `string_byte_at`; both arms of the sha256 row run (a leaf hashed in place — including a 100,000-byte leaf the aes-ctr row answers — and a rope staged through `put_str`).
- `tl-04-mapping.tsv` — L16 C8: the 32 VSv1 `auto_transducify_test.vs` deftests → the VSv2 deftest that carries each (checked by `vs/scripts/check-tl04-mapping`).
- `tl-07c`, `tl-12c` — hermetic pins of `vs test --rebank` and of the two legs in `vs test`'s summary (a scratch suite, a scratch receipt, the legs stubbed).
- `tl-08a-results.txt` — the last banked benchmark measurement (a run writes to `/tmp/test-ledger-out/`; `TL_08A_BANK=1` replaces this file).
- UP1 per-run scratch goes to `/tmp/test-ledger-out/` (never under `vs/test/`: `vs test` discovers every `*.vs` with no exclusions, so UP1 case dumps must not live in the test tree).

The `.vs` ledger tests live in the repo's test layout, `vs/test/vs/tl_*.vs`
(`tl_fixtures.vs` carries the shared F7 deterministic payloads):

| test                                                                          | today (measured 2026-10-14, committed builder, integration tip 14a2dffdc2)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| ----------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| tl-01b–d (blob round-trip, SHA index, miss error)                             | PASS (L14 C1 made `vs.net.blob-io` load)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| tl-01e (16 MB)                                                                | RED, in `vs/test-xf*/tests-and-ledgers/`: WALLED(run trap) — at 64 KB too, where one hash returns and the second runs the slab out of memory (`out of memory: no memory left in the slab, building a vector`; bisected, see that directory's README): `vs.net.s3-sign`'s pure-`.vs` SHA-256 (blob-io's); the fix is blob-io hashing through the kernel's SHA-256 (`vs.crypto`)                                                                                                                                                                                                            |
| tl-02b–d (coordinator lifecycle, CAS, reader lease + credentials)             | PASS against `tl-fixtures/stub-broker`, an in-memory broker for the client's `:fetch` seam — no network, no host (rewritten: the first versions called a `js/fetch` stub that does not exist and a mutual-exclusion lease the wire never had). The live-broker half is L14 G6                                                                                                                                                                                                                                                                                                             |
| tl-03a/b (digest FIPS vectors, determinism)                                   | PASS (`vs.ir/ir-sha-hex`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| tl-03 kernel half (`vs.crypto`: SHA-256, AES-256-CTR, AES-GCM)                | `crypto_kat_test.vs`, `crypto_kat_million_a_test.vs`, `crypto_aead_kat_test.vs` RED in `vs/test-xf*/tests-and-ledgers/` (the `program_runtime.vs` rows are in source; a builder carries them only after the chain's cut); tl-03f runs the same vectors kernel-direct on kernel.wasm (sha256, aes, and — since gcm.vs is spliced into kernel.vs — AES-GCM) and PASSes; tl-03g runs the four ROWS themselves over kernel.wasm + runtime.wasm + the assembled program-runtime.wat and PASSes (the `.vs` half — `vs.crypto`'s own code and the three KAT files — still needs the chain's cut) |
| tl-04a–d (transducify classification, fusion≡unfused, mixed fallback, nested) | PASS; tl-04d now compares against the plain `->>` pipeline. tl-04e (the 26 VSv1 deftests no VSv2 test carries) RED in `vs/test-xf*/tests-and-ledgers/`: `auto>>` unresolved on the committed builder                                                                                                                                                                                                                                                                                                                                                                                      |

## Red-first receipts (L16 round 2, measured 2026-10-14 01:19-01:26 AM ET)

Each new or changed test run against the BASE tree (``origin/``bg-integration``14a2dffdc2,``git worktree add --detach <dir> 14a2dffdc2``) with only the
test files copied over it (``vs/test/test-ledger/``, ``vs/scripts/check-tl04-mapping``, the changed ``vs/test/vs/tl_*.vs``, ``vs/test-xf*/tests-and-ledgers/`):
what it said with no producer, and what it says on the work tree. A test that passes on the base is a pin of something already right: stated, not
dressed as red-first.

| test                                                                              | on the base tree                                                                                                                                                                                       | on the work tree                                                                                                                                                      |
| --------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| tl-03c (sha + aes, executed)                                                      | FAIL no vs/src/vs/crypto.vs                                                                                                                                                                            | PASS 12 known answers on kernel.wasm                                                                                                                                  |
| tl-03d (CTR iv/key contract, executed)                                            | FAIL no vs/src/vs/crypto.vs                                                                                                                                                                            | PASS 5                                                                                                                                                                |
| tl-03e (GCM + tamper, executed)                                                   | FAIL no vs.crypto/aead-seal + aead-open; and with crypto.vs present over the BASE kernel (`TL_KERNEL_WASM=<base kernel.wasm>`): FAIL kernel exports aes_gcm_init/encrypt/decrypt (no aes_gcm_* export) | PASS 13                                                                                                                                                               |
| tl-03f (whole kernel-direct driver)                                               | PASS (17 on kernel.wasm + 13 on aead.wasm): the kernel's SHA-256 and AES were already right — a new pin, not a red-first                                                                               | PASS                                                                                                                                                                  |
| tl-03g (the four rows, executed)                                                  | FAIL program-runtime.wat carries no rt-crypto row                                                                                                                                                      | PASS                                                                                                                                                                  |
| tl-04f (check-tl04-mapping + its self-test)                                       | PASS: a new gate over rows whose pending half is red in the xf* directory (tl_04e: WALLED `Unable to resolve symbol: auto>>` on the base builder)                                                      | PASS (`ok=0 pending=32 accounted=32 missing=0`; `ok=6 pending=26` before L06 landed and moved its six files to its xf* directory)                                     |
| tl-07b / tl-07c (`--rebank` documented / behaviour)                               | FAIL no documented single-command re-bank / `testing.md` does not document --rebank                                                                                                                    | PASS                                                                                                                                                                  |
| tl-12a / tl-12b / tl-12c (the legs)                                               | FAIL no UP1-smoke leg / no eval-parity leg / `no-pattern run: rc 0, summary [VS-TEST: files=2 pass=2 fail=0 walled=0]`                                                                                 | PASS                                                                                                                                                                  |
| tl-07a (receipt freshness)                                                        | FAIL stale                                                                                                                                                                                             | FAIL stale until a full green `--rebank` on the landed builder (L17)                                                                                                  |
| tl-01a / tl-02a / tl-09a                                                          | PASS (the ns compile; wasmtime is on this box's login PATH)                                                                                                                                            | PASS                                                                                                                                                                  |
| tl_02b/c/d, tl_03a/b, tl_04d (`vs test`, the rewritten files on the base builder) | PASS `files=6 pass=6`: rewritten against `fx/stub-broker` and plain `->>`; their red was the OLD versions (the audit's §1 measurement), which no longer exist to run                                   | PASS                                                                                                                                                                  |
| `crypto_kat_test.vs`, `crypto_kat_million_a_test.vs`, `crypto_aead_kat_test.vs`   | WALLED(compile rc 75: Could not locate vs/crypto.vs … no source for namespace vs.crypto)                                                                                                               | WALLED(run: form 261 / 259 / 32 `vs.core/rt-crypto-sha256` / `-sha256` / `-aead-seal`): `crypto.vs` compiles and runs up to the first row the committed builder lacks |
| `tl_01e_blob_large_payload_test.vs`                                               | WALLED(run trap)                                                                                                                                                                                       | WALLED(run trap): the blob-io unit below                                                                                                                              |
| `tl_04e_auto_transducify_port_test.vs`                                            | WALLED(compile rc 75: `Unable to resolve symbol: auto>>`)                                                                                                                                              | same — L06's macros                                                                                                                                                   |

## Key findings pinned by these tests

- **NF-2** (history, 2026-10-11): `vs.net.blob-io` compiled but tripped at load and `vs.net.coordinator` did not compile. Both
  load and run since L14 C1/C2 (tl-01a, tl-02a PASS from a run, 2026-10-14).
- **NF-3**: the receipt is `vs/.vs-test-receipt.json` (not
  `.vs-test-receipt.json`); tl-07a tests the real path.
- **TL-03**: `vs.crypto` (vs/src/vs/crypto.vs) is the `.vs` surface over the
  kernel's own SHA-256, AES-256-CTR and AES-256-GCM (four `program_runtime.vs`
  rows, `rt-crypto-sha256` / `-aes-ctr` / `-aead-seal` / `-aead-open`, calling
  the kernel exports; gcm.vs is spliced into kernel.vs for the GCM pair);
  tl-03c/d/e are EXECUTED checks (round 2): each runs `kernel_direct_crypto.py --only <group>` over the committed kernel.wasm — the exports the rows call — and passes only when the published vectors / the IV contract / the GCM tamper contract answer (tl-03c sha+aes: FIPS 180-4, FIPS 197, SP 800-38A; tl-03d ctr-iv; tl-03e gcm: NIST cases 13-16 and four tamper cases, FAIL on a kernel without `aes_gcm_*`), plus a source clause (`vs.crypto` defines the names); tl-03f is the whole driver; the `.vs` half is the `crypto_*_kat_test.vs` files, which no builder can run until the chain's cut carries the rows. tl-03a/b still pin `vs.ir/ir-sha-hex`, a separate
  native hasher.
- **CT-1** (host stdlib s1 areas, retired by the Oct 3 "retire JS" ruling)
  is recorded as retired-by-ruling in the ledgers, never as missing.

## Conventions

- `vs test` runs from the repo root (`./vs/bin/vs test`) or from `vs/`
  (`./bin/vs test`) alike. A `:require-wasm` / `:require-wit` fixture is
  named relative to the requiring test file (e.g. `wasm/vectors/counter.wasm`
  from `vs/test/vs/`): the compile and THE LINK read it from the file's own
  directory before the working directory (`vs-wasm-leg` foreign_dirs). A
  test that opens a fixture while it runs sees the working directory alone,
  so it probes it once (`wasm_interop_test.vs` vectors-dir). Until
  2026-10-25 those paths were repo-relative and the ten wasm interop /
  polyglot files walled from `vs/` (`cannot read "vs/test/vs/wasm/…"`).
  The ledger runner and all script tests run from the repo root.

## Ledger currency (plan §6)

New `.vs` test files change the `vs test` file count — re-run tl-07a after
every add/remove. The audit ledgers (tl-06a, tl-10a) are re-run quarterly or
after any subsystem merge touching test inventory.
