# STATUS — lane M: Eve flat objects in the VS language model (analysis only)

## Provenance (measured 2026-11-15 10:56 PM ET / 2026-11-16 03:56 UTC, by `git ls-remote origin` from this box)

| repo | role | main tip on remote | local checkout |
|---|---|---|---|
| johnmn3/valuescript | analysis base | `e62199fceb2da3d3bcd923637da617f4faf4091e` | same (shallow, depth 1) |
| johnmn3/atom.broker | Eve dev home (flat docs + `src/eve/flat`) | `e8b087ce309398d566d45e438706c292167aee0b` | same |
| johnmn3/cohost.cljc | stock Clojure on clj* hosts | `508d0e71862d5c4d536222e7a74f711b92252f7a` | same |
| SeniorCareMarket/eve | public releases, read-only | `4a921298168080c2af9f57fcfcdee2db570dec4c` | same |
| johnmn3/eve.db.ds | context only | `c4f4b41b0a8b9a529ad3e01fff7389383c949a4c` (HEAD) | not cloned |

Tools on the actual PATH: git 2.43.0 · node v24.22.1 · openjdk 21.0.12.1 · Clojure CLI 1.12.0.1530 ·
babashka 1.13.229 · wasmtime 45.0.1 · wat2wasm present · python3 present.

## Log

Clock note (correction): the first four entries below were stamped with guessed times. The box clock read 10:58:30 PM ET
(`TZ=America/New_York date`) AFTER all four; they all happened between 10:56 and 10:58 PM ET. Entries from here on carry the
measured clock.


- 10:56 PM — provenance recorded; branch `lane-m/vs-flat-analysis` cut from main `e62199fce`.
- 11:05 PM — read FLAT.md (atom.broker/doc/flat, NOT in public eve tree), VS architecture.md, abi.md, extcid-v3-format.md. Next: REFREEZE-REPORT, contention-domains, kernel sources, deftype path, wire, 1BRC.
- 11:15 PM — CORRECTION 1 (prompt claim dies): "compile.vs lowers to 32-byte slab blocks, eval_ir tree-walks it" names the
  kernel interpreter, DELETED 2026-10-31 (.vs-retired-surfaces:46-50; files absent). The one compiler's IR is src/vs/ir.vs.
  "z3d": zero hits in tree. CORRECTION 2: docs/REFREEZE-REPORT.md is about the frozen builder pair, unrelated to flat refreeze.
  FOUND: VS already has a fixed-layout struct genus (kernel sstruct.vs, ported from eve slab_struct.js) and deftype lowers to it
  (macros.vs:1914-1935). Reading that path next.
- 11:25 PM — found prior art: atom.broker doc/flat/census/VS-KERNEL{,-2}.md (pin 163cb656c, 2026-11-11), FORMAT-V1 §7/§9 kernel rows, IMPL-PLAN §3.5 Wave 3. Treating every claim as UNVERIFIED; re-deriving at valuescript e62199fce now.
- 11:00 PM ET (measured clock) — SMOKE 1 MEASURED: `bin/vs run s.vs` (3 forms: arithmetic, mapv, a hinted deftype field read)
  printed `3 10` / `3`, exit 0, 55.0 s wall (compile + link + run) on this box. Re-derived at e62199fce: struct blocks are
  never sealed (0 `seal_block` in sstruct.vs); page writer refuses class 15 (tier.vs:327) and lays unknown blocks out as
  `{:kind :value :slots []}` (tier.vs:248); atom CAS refuses a foreign-page value with -2 (tally.vs:1721-1723); largest bitmap
  class 10,240 B (alloc.vs:548); `EVS1` / `eve.flat`: zero hits in the valuescript tree. Running: memory-cost probe, then four
  suite files (fixed_layout_deftype, fixed_layout_struct, eve_wire, deftype_equals).
- 11:03 PM ET (measured clock; later entries likewise) — MEASURED on this box at valuescript e62199fce, wasmtime 45.0.1,
  fresh scratch dir each run (probe sources reproduced in REPORT appendix):
  - memory kept per element, 10,000 elements in a vector: longs 125 B · 4-key maps 1,568 B (21,449 B allocated per record
    while building) · hinted deftype (int32, float64, boolean) 391 B · unhinted 4-field deftype 730 B.
  - read time per element (nth + field read + float add, 200,000 reads): map keyword read 7,030 ns · struct field 2,064 ns.
  - DEFECT (measured, fresh repro): `(get {[(P. 1 2)] :hit} [(P. 1 3)])` answers `:hit` while `(= [(P. 1 2)] [(P. 1 3)])`
    answers false — a struct contributes nothing to its holder's digest, so the map-key canon collides. hash of the two
    holders is equal too.
  - MINIATURE SUITE: `vs test` over 4 files: eve_wire 105/0 PASS, fixed_layout_deftype 6/0 PASS, fixed_layout_struct 31/0
    PASS, deftype_equals 3/1 FAIL (reproduced twice; the test's own docstring says it is banked failing; not in the receipt's
    117 files). Not a new defect — a known open item, and relevant (declared equals is not consulted by `=`).
  - CORRECTIONS 3-4: "TeaVM lives inside VS" — at this pin TeaVM is three comment lines in scripts/vs-wasm-leg, no tree.
    "VS runs stock Clojure through cohost" — cohost appears only as a README dependency pin (33002018…, not cohost main 508d0e7).
- running: Eve's own `pack` on the JVM over the same 10,000 records (same box) for a like-for-like size and read figure.
- 11:08 PM ET — MEASURED, same box: Eve `eve.flat/pack` on the JVM (atom.broker e8b087ce, OpenJDK 21) over the same 10,000
  records: 101,440 B = 10.1 B/record; `=` to plain: true; read per element: heap 70 ns, flat row handles 1,877 ns (27x) —
  FLAT.md's asymmetry confirmed in shape. First attempt threw (`pack` answers a FlatBatch handle, not the byte array its
  docstring says) — banked as a doc/code disagreement. VS decomposition: bare loop 10 ns · inline byte read 15 ns · byte
  read behind one helper call 1,072 ns · struct f64 field 1,498 ns · nth long 1,679 ns · nth double 2,039 ns · struct
  int32 field 5,375 ns · map keyword 6,034 ns.
- 11:10 PM ET — REPORT.md written (six answers, six ranked opportunities, eight rejections, sequence, appendix). STATUS: COMPLETE
  pending push and remote read-back.
