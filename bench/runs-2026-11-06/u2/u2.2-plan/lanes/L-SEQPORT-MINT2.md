# L-SEQPORT-MINT2 — the mint, completed by the READERDEFECT lane (kernel fold route)

Lane: READER-DEFECT (follow-up to L-SEQPORT / PORT-MINT) · branch
`claude/vs-1brc-o4c-lseqport` · worktree `~/workspace/wt/vs-1brc-lseqport`
(tip verified **1b58188c960c** before starting; staged records copy in
`vs/.work/` used as the mint base, as sanctioned). Source minted = the
branch's banked tree (contains 7b90f7fb41b2, the kind-5 port edit).
**No source file was edited anywhere by this lane.**

## Why the session mints could never work — the defect is in the source file, not the reader

Serial (180.4 s) and parallel-cold (208.3 s) session mints both died with
`EOF while reading, expected )` at the edited file's EOF. The READERDEFECT
lane's firsthand diagnosis (READERDEFECT-STATUS.md / -REPORT.md on
`claude/vs-1brc-o4c-readerdefect`):

- `program_runtime.vs` has 5 top-level forms; `(def module-form
  '(wasm/module …))` (lines 77–~87038) is **missing its closing paren**.
  Strict bracket scan of the base file: depth 2 at every one of the 2,819
  wat-port plan defn span ends; the module tail holds exactly one `)`
  (closes `wasm/module` only); ground-rows / ground-guards / leg-names
  are balanced but parse as body forms of the never-closed def; **final
  depth at EOF = 1**. The edited file scans identically (depth 1).
  Every other file in `src/vs/kernel/wasm/*.vs` scans to depth 0 —
  program_runtime.vs is the only unbalanced one.
- Discriminating probe: the base file + that single `)` inserted after
  the module close (byte 6,272,129) loads in the same session protocol /
  shipped builder (61a516ab) with **E rows 0** (2,689 forms, load+dump
  rc 0, wall 475 s). The reader was correctly reporting an unbalanced
  file; leg-names was never the culprit (it is a 4,348 B form that loads
  solo, as L-SEQPORT found).
- The DSL toolchain never whole-file-reads the port (wat-port plan works
  from spans; kernel-records' data defs are text searches), which is why
  the port gate EMITTED from the same bytes. Any session route
  (mint-records serial/parallel, session-start harvest) stays blocked
  until a future landing adds the one paren — a source fix this lane was
  forbidden to land, banked here and in READERDEFECT-REPORT for that
  landing: insert `)` immediately after module-form's module close.

## Route used — the kernel fold (the records' own production route)

Precedent: `docs/port-gap-closure/coordination/data/model-migration/
act0-a/renc-a.sh` (re-encoded this same port this way; its bar was also
check stale 0). All steps in this worktree, builder = the tree's shipped
pair `valuescript.wasm` sha256 **61a516abcfb768a3…** (the records' minter):

1. `bin/vs compile toolchain/kernel-encode.vs` → `.work/mint2/
   kernel-encode.wasm` (rc 0, wall 187 s). wat-port.wasm reused from
   L-SEQPORT's gate dir (same tree/pair).
2. `KERNEL_CENSUS_CHUNK=256 bash toolchain/kernel-census
   src/vs/kernel/wasm/program_runtime.vs k1 .work/mint2/kernel-encode.wasm
   .work/mint2/census` → **KERNEL-CENSUS: defns 2825 · written 2825 ·
   refused 0 · failed 0** (wall 2,597 s under fleet load ~12–15; the
   renc quiet-box receipt for this port is 615 s at chunk 16 — attempt 1
   at chunk 16 projected ~65 min at the day's contention and was
   restarted at chunk 256, a parameter change, not a blind retry).
   Full-port census, not only the 18 changed/new defns, because bodies
   are written in the port's whole index space (the check's own stale
   message for module-form says so verbatim) — the 6 inserted lv_*
   defns shift every later index.
3. `kernel-encode-parity` against L-SEQPORT's gate K1 emit
   (`.work/dsl-port-gate/program-runtime/dsl.wasm`, sha 8bcde0f8):
   **KERNEL-ENCODE-PARITY: 2825/2825 equal · 0 refused · 0 differ**
   (wabt code entries 2826) — the encoded bodies byte-match the emitted
   module the port gate already proved.
4. `kernel-records … vs.kernel.wasm.program-runtime … $MINTER
   .work/mint2/out` → **KERNEL-RECORDS: 2825 defns + context**.
5. The ns directory was replaced whole in the staged records copy
   (`.work/records-copy/`) and mirrored into `vs/records/`
   (3,612 files changed in the commit: every record's minter line, the
   shifted/changed bodies, +6 new defn dirs lv_at, lv_count,
   lv_count_key, lv_items, lv_line_key, lvp).

## Result — the bar, as printed

Before (staged copy, this lane's run): `stale 13 · doubled 0` — the 12
edited defns + module-form (`.work/mint2/check-before.log`).

After (over `vs/records/`, `.work/mint2/check-after.log`):

```
RECORDS-CHECK-KERNEL: 3324 kernel-port records · layout kernel · minter 3261508d85821993 440 61a516abcfb768a3 2826 e91d30315ce9f4b9 58
RECORDS-CHECK: definitions 9350 · stale 0 · doubled 0 · layout value 4350 collection 87 none 1676 · untagged 0 · unpriced 0
rc=0
```

The staged records copy (`.work/records-copy`, `.work/mint2/
check-copy-after.log`) reads identically: **stale 0 · doubled 0**,
definitions 9350, rc=0.

**stale 0 · doubled 0** — definitions 9,344 → 9,350 (+6, the lv_* defns);
program-runtime defns = 2,826 (2,825 + context), matching the port
gate's count. The two-attempt rule was honoured: no third session route
was tried; the fold is a different mechanism (per-defn processes over
plan spans — it never whole-file-reads the port).

## What remains

- The one-paren source fix (above) for a future landing — until it
  lands, session-minting this port stays blocked; the fold route above
  is the reusable workaround (L-PORTPASS's tree needs the same route
  for this same file).
- Pair-1 assembly + on-pair tests remain the coordinator's, as in
  L-SEQPORT-REPORT.
