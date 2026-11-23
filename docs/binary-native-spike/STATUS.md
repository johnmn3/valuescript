# binary-native spike — STATUS

- Branch: `spike/binary-native`, base: `6b3cda03e7d2bc451b248bdede1f92b09e81dd3b` (origin main, ls-remote-verified 2026-11-23).
- Clone: ~/workspace/binary-native-spike/vs. NOTE: direct SSH clones through the egress proxy failed
  repeatedly (connection closed mid-fetch; two attempts corrupted by racing background clones).
  Final clone built from the local syntax-lane clone's object store (--no-hardlinks), origin reset
  to git@github.com:johnmn3/valuescript.git, HEAD verified == ls-remote main tip, tree clean.
- Operator authorization for processing this clone (incl. execution-risk re-triggers):
  John Newman, 2026-11-23 11:06 AM ET, in chat.

## Log
- 2026-11-23 ~11:2x ET: STEP 0 done (clone rebuilt, branch created). Phase 1 census started.
- 2026-11-23 ~11:5x ET: Phase 1 banked — SPEC.md (census at base pin + 7 decisions, 5 forks named).
  Key facts: strings are flat-bytes leaves (typekey 0x9b9c9d32, len@+16, bytes@+24); BIGDEC/RATIO
  already ride that layout as own typekeys -> binary = new typekey 'byte' 0x62797465 (D1).
  bytes? is taken (byte-array kind 1) -> predicate is binary? (FORK 4). Prices named in SPEC §5.
  Next: Phase 2 kernel investigation (leaf construction path: kernel/string_create, leaf_seal).
- 2026-11-23 ~12:0x ET: Phase 1 pushed (remote spike/binary-native e4b4a35809, ls-remote-verified).
  Phase 2 investigation: leaf = 16B type-CID @0 (low i32 = typekey) + len @16 + index word @20 +
  bytes @24; string_create in src/vs/kernel/wasm/string.vs stamps STRING_LEAF_CID. Binary path:
  binary_create mirroring it with BINARY_LEAF_CID (low word 'byte' 0x62797465) + program_runtime
  exports rt-bin-of / rt-bin-str / rt-bin? + core.vs wiring. string_is_string compares CID ->
  binary automatically not-a-string. Next: base test subsets at the shipped pair, then implement.
- 2026-11-23 ~12:2x ET: Phase 2 implementation written (not yet built):
  * kernel string.vs: BINARY_LEAF_CID (low word 'byte' 0x62797465), binary_create, binary_is_binary.
  * program_runtime.vs: kernel/binary_create + binary_is_binary imports; exports rt-bin-of
    (f1013), rt-bin-str (f1015), rt-bin? (f1017), rt-bin-len (f1011), rt-bin-byte (f1021),
    rt-bin-slice (f1023); eq_raw binary arm (content eq between binaries; string<->binary
    never equal); byte_string bridges binary pieces; f900_in (spit) writes binary verbatim.
  * core.vs: bytes/byte answer binaries at all arities + apply path; byte-array piece copied
    out (prog-h-arr-bytes-str); binary?; slurp-bytes (wasi/path-read + rt-bin-of, slurp's
    error contract). kernel_collections.vs: typekey-bytes. kval.vs: fvk arm 21.
  * SPEC corrections banked: symbol-carrier layering (kernel CIDs vs JIT marker strings);
    .getBytes stays byte[] (Java shim contract) — (bytes s) is the binary spelling.
  * Local test execution WALLED: bin/vs test compile times out at 120 s under box load
    13.7 (5.9 s user CPU in 153 s wall) — base subsets cannot run locally now. Build + proofs
    + base/tip subsets go to J as ONE job-agent filing (driver modeled on bench j-smoke.sh).
- 2026-11-23 ~12:4x ET: proofs + driver committed (a9c3f90e1f, ls-remote verified).
  Job filed via the job agent (~/workspace/job-agent/inbox/binary-native-spike-j.json,
  consumed by the router): ONE heavy job to J running docs/binary-native-spike/run-on-j.sh —
  base subsets on the shipped pair -> kernel-rebuild + wat2wasm + runtime leg -> mint
  core.vs + kernel_collections.vs -> records check -> linkstream -> byform-link ->
  byform-land -> copy nine files -> check-unresolved-callees -> tip subsets + proofs +
  sha256 witness for proof (a). Results land in $HOME/binary-native-J/ on J
  (base-tests.log / build.log / tip-tests.log); DONE marker BINARY-NATIVE-JOB-DONE.
  SSH spot-checks to J are failing this hour ("Connection closed by UNKNOWN") — egress
  flakiness, the same that broke direct clones; the router files over its own route.
  NEXT (on job completion): collect the three logs, classify tip-vs-base deltas into
  CENSUS.md (Phase 3), bank proof outputs under proofs/, push, final report.
