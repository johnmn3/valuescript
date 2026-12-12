# U2 step 4, piece 1 · THE LINK's typed calls (1a–1c); 1d not written (2026-12-12, ET)

Unit 7 carrying unit 2's lane (ts/mailbox `out/u7.md` 4:30 AM ET), from ts/unit-2 at `4fef9dc4a3e`. C's rulings: ts/mailbox
`out/u2.md` 2026-12-12 3:45 AM ET (bind by callee name and signature; `u.t<k>`'s k indexes the link's signature table; an
unmatched typed-call is refused, named) and 4:52 AM ET (THE DELTA refuses a typed site, exit 84, naming callee, sig and
caller; change list 1a–1d as written; the link stays held).

Written (unbuilt; no probe pair, no link — out/all.md 3:56 AM ET):

1a · the typed lines in the link stream
- `src/vs/toolchain/stream.vs`: tag 12, a record's typed entry — `uleb 12 · uleb len · name · uleb n · (uleb i · uleb len
  sig · sig · uleb len export · export)*`. `entry-end` reads past it (it answered -1, so `read-stream` reported
  `{:bad-tag 12}`); `typed-entries` (new) answers `[[name [[i sig export] …]] …]`. A typed entry is no record:
  `m<k>.wasm` numbering is unchanged.
- `src/vs/toolchain/records.vs`: `typed-stream-entry` (new) writes the entry from a record's `typed` lines, nil when it
  has none, and dies on a `typed` line that is not three fields. `linkstream` and `evestream` append it after the
  record's modules.
- `toolchain/merge2.vs`: keeps a tag-12 entry as it keeps the others.
- `src/vs/kernel/wasm/boot.vs` `pairlink`: a tag-12 entry interns the name, each signature and export; it finds the
  record by name in the rec table (`die 85` when none) and, for a PMOD record, hangs the list at the module block's +48
  (the block grows 48 → 52 B, +48 = 0 otherwise). `link` sets L+964 to the module's list around `lk_prog`.

1b · typed sites
- `lk_prog`: an import of module `u`, field `t:<compact sig>`, is a typed site — its signature row (`lk_tsig`, checked
  against the import's type: `(a0 … an-1, name i32) → (i32, payload)`) marks it `fmap -(258+k)`, so `lk_dsite` records
  arity 256+k. An export `fn$t<i>` enters the instance table (`lk_tinst`: the def, its compact signature, the
  function).
- `lk_dpatch` sends n ≥ 256 to `lk_tres`: the instance by compact signature and callee name; none → the callee is a
  stream definition: refused (`lk_tref`, exit 84, `X 5 0 0 <callee>: cannot link: typed-call <sig> in <caller>: no typed
  line of that signature`); in THE DELTA always refused; a template definition or a pair override → the boxed generic
  call (`lk_tbox` over `lk_dres`, the result widened to `(1, handle)`); an instance of another type → exit 86; a
  `:redef` link or a `^:dynamic` / `^:redef` callee → the Var adapter (`lk_tredef`); else `call <instance>`.
- `lk_tboxers`: the boxers the adapters call (r.bi / r.bd / r.bn), one F block at L+984.

1c · the member `u.t<k>`
- `lk_tmember`, one per signature row: the Var route as `lk_dredef`, one arm per instance of that signature (callee
  by `leafeq`), then the image's `u.d<n>` member over the boxed args. `link` writes the members after the nine
  `u.d0`–`u.d8`. `st_succ` adds the symtab row `u.t:<sig>` (kind 5) for a member with no template row, and rebinds a
  template row of that key to the member (`lk_tmemfi`).
- `docs/type-system/U2-unboxing.md` §2.2 THE LINK (old line 224) amended: k is the signature's index in the link's
  table; the callee's instance is found by signature; the compact import name and why (the embedders' 31-byte leg key,
  `vs-embed-native.c` `leg_t`, which the long form of four doubles passes); the refusals; §4 gains the TS-U2.12 row.
- The members cover the signatures this link's typed-call imports name (signature rows come only from the import scan),
  as the 3:45 ruling has it. Asked of C (in/u2.md): whether a member per instance signature is wanted too, so a record
  loaded later can call a signature no record of the link names.

Exit codes: 84 a typed site refused (named) · 85 a tag-12 entry names no record of the run · 86 a malformed signature or
import type, an instance of another type, more than 8 params, or a table full.

Checks:
- `VS_TEST_DIR=test/xfail/type-system/u2 timeout 300 bin/vs test -v u2_link_stream`, 5:04:47–5:08:37 AM ET:
  `PASS u2_link_stream_test.vs (10 passed, 0 failed)`, `VS-TEST: files=1 pass=1 fail=0 walled=0`. Moved to
  `test/vs/u2_link_stream_test.vs` in this commit. Its red before is by reading, not measured: `entry-end` answered -1
  for tag 12 and `typed-stream-entry` did not exist.
- `boot.vs`, static: every top-level form at the same depth (505 forms, 491 at the base, +14 new: `lk_tvt lk_tcv
  lk_tsigty lk_tl2c lk_tword lk_tsig lk_tinst lk_tref lk_tres lk_tbox lk_tboxers lk_tredef lk_tmember lk_tmemfi`); no
  `set!` of an undeclared local (0 at the base, 0 now).
- `timeout 1500 scripts/dsl-port-gate boot` (default work dir `.work/dsl-port-gate`), alone, 5:10:22–5:12:06 AM ET:
  `DSL-PORT boot EMITTED 180977 B sha256=7945d69347126dbc879857b40d1110076cb1836061dafba067f3e639b2ecd525 exports=4
  declared=2 port=1236806B windows=19 defns=506/506 ops=0 secs=19`, `DSL-PORT: 1/1 emitted`, rc=0; wabt's log and the
  emit's error file empty. wat2wasm validates the module, so the new forms type-check. Re-encode and
  KERNEL-ENCODE-PARITY (U2 §3 step 4) ride the probe pair, which is held.
- corpus-emit: none of the files touched is a corpus file (stream.vs, records.vs, merge2.vs are toolchain; boot.vs is a
  kernel port, checked by the port gate above).
- tier 1: the pre-commit hook.

Not verified: no THE TYPED CALLS path has run. It runs only in a link, and no record writes a typed or typed-call line
until piece 2 and 1d. `lk_tmember` notes its instances (`lk_note`) after `lk_dpatch`; the leaf relocation runs after the
members, so they should be covered, unchecked until a probe pair.

Not written:
- 1d: `w5-emit-typed-call` (jit_wasm.vs) and the frames' `u.t:<sig>` import blocks — the frame builders are piece 2's
  files, so they land together. U2 §2.2 (d) is amended with them.
- Piece 2 (the instances in `def-module-for`, five frame builders, with their backend.vs twins) and piece 3 (the record
  lines' check).
- The delta test (C 4:52: a typed site fed to THE DELTA answers 84 with the three names): written in the second
  commit (below); green needs a probe pair.

## The members' signatures and the delta pin (the second commit)

Written:
- `boot.vs` `lk_tsigrow` (C, `out/u2.md` 2026-12-12 5:14 AM ET: "members for every instance's signature, not only the
  ones this link's typed-call imports name"): `lk_tinst` gives every instance's signature its row in the signature
  table, with its own functype — `(the params' valtypes, i32 the name) -> (i32 the tag, the result's valtype)`, built
  from the compact signature and checked by `lk_tsigty` as an import's is — so `lk_tmember` makes its member and
  `st_succ` its `u.t:<sig>` leg row whether or not an import of the link names it. U2 §2.2 (c)'s THE LINK line amended.
- `test/xfail/type-system/u2/u2_delta_typed.vs` (TS-U2.13, C 4:52 AM ET's pin), §4 gains its row. A host driver, not a
  deftest file. Measured: `VS_TEST_DIR=test/xfail/type-system/u2 bin/vs test -v u2_delta_typed`, 5:17:21–5:19:40 AM ET,
  `VS-TEST: files=1 pass=0 fail=0 walled=1` ("no host serves op family :proc"); `bin/vs run` of a two-line probe that
  calls `vs.host/proc-run`, 5:20:20–5:22:45 AM ET, RUN-TRIP form 294, the same message. So it runs as
  `test/hosts/session/rest_flavor.vs` runs, under `vs-aot --host`.

Checks:
- The red, the driver's own bytes by hand (`printf`, a WAT module through wat2wasm) on the shipped pair
  (`valuescript.wasm` 95a011ef), `wasmtime run … valuescript.wasm pairlink valuescript.wasm program delta 0 0 d0.rec`,
  5:28:41 AM ET: a plain record (no typed import) exits 0 and writes d0.wasm; the typed record exits 0, prints `X 1 0 0 0`
  (the typed import an unresolved callee) and writes d0.wasm. The old link links the typed site rather than refuse it.
- The driver's first run (5:27:49 AM ET) exited 92 at the stream's first entry: every LEB128 byte of its stream was 0
  (measured: the same parts built by a compiled probe, `od`, 5:29:48 AM ET), because `vs.toolchain.bytes`' `put8` writes
  nothing until `init-bytes!` has run. The driver's defect, fixed by calling it; not a compiler defect.
- The driver after the fix, compiled and run on the shipped pair, 5:30:18–5:32:02 AM ET: `U2-DELTA-TYPED: 1/4` — exit 0,
  `X 1 0 0 0`, d0.wasm written: the red the hand bytes showed.
- `timeout 1500 scripts/dsl-port-gate boot`, alone, 5:32:11–5:32:27 AM ET: `DSL-PORT boot EMITTED 181384 B
  sha256=ecfbfa640bb07b0f7a7cf38874f80c6cba01008ff3939756634ba2a0070c4828 exports=4 declared=2 port=1239858B windows=19
  defns=507/507 ops=0 secs=13`, `DSL-PORT: 1/1 emitted`, rc 0 (one form more: `lk_tsigrow`).
- tier 1: `scripts/check-tier1`, TIER1: GREEN.

Not verified: `lk_tsigrow` has not run (no link has a typed line yet); a member made for an instance-only signature is
typed by `lk_typeidx` over the functype bytes `lk_tsigrow` builds, unchecked until a probe pair.
