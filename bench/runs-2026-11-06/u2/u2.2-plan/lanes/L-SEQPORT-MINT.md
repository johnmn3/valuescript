# L-SEQPORT-MINT — addendum: the PARALLEL mint attempt for program_runtime.vs (PORT-MINT follow-up lane)

Lane: PORT-MINT follow-up to L-SEQPORT · branch `claude/vs-1brc-o4c-lseqport` ·
worktree `~/workspace/wt/vs-1brc-lseqport` (L-SEQPORT's own, by coordinator
exception — the mint staging lives only in its `vs/.work/`).
Base state verified before touching anything: worktree tip =
**14a42c64f414** (L-SEQPORT's report commit), tree clean, builder =
shipped pair `valuescript.wasm` sha256 **61a516ab…** (same builder as the
serial attempt). Source minted = the branch's banked tree (contains
7b90f7fb41b2, the kind-5 port edit). No source file was edited by this lane.

## Route used

`python3 vs/toolchain/mint-records vs/.work/mint vs/.work/records-copy
--into-existing src/vs/kernel/wasm/program_runtime.vs=src/vs/kernel/wasm/program_runtime.vs`
— the default PARALLEL route (pmint2, jobs 4), only program_runtime.vs,
into L-SEQPORT's staged work dir + verified records copy. Log:
`vs/.work/mint-parallel.log` (worktree). Started 2026-11-07 ~12:51 ET.

## Result: FAILED — died in the parallel route's serial-reference stage, at the same form

Printed, verbatim:

```
MINT-RECORDS: builder …/valuescript.wasm sha256 61a516abcfb7… · 1 file(s) · jobs 4 · mode parallel
SERIAL src/vs/kernel/wasm/program_runtime.vs: rc 0 · wall 208.3s · E rows 1
serial session failed for src/vs/kernel/wasm/program_runtime.vs
```

The fresh reference dump's E row (`vs/.work/mint/serial/program_runtime/ses.out`)
is byte-identical in substance to the serial attempt's:

```
E 1 0 1 0 2689 0 EOF while reading, expected ) (line 87676, col 1)
```

## Sharpened diagnosis (what the parallel route changed, where it died)

- **What the parallel route changed: nothing got to run in parallel.**
  pmint2 derives its worker schedule (plan2) from a SERIAL REFERENCE DUMP
  (a whole-file serial session per file: ses.out + p.rec). The staged work
  dir held no reusable reference — no `files.json`, no `serial-rows.json`,
  no `root-serial/` — because L-SEQPORT's serial attempt failed before it
  could bank one. So `mint-records` took its documented COLD path: mint
  the serial reference in full first, ship that tree, and let the parallel
  path take over from the NEXT mint in the work dir.
- **Where it died:** inside that cold serial-reference session — the same
  whole-file session protocol, the same shipped-pair builder (61a516ab),
  the same cumulative-state reader defect L-SEQPORT bisected: the reader
  completes 2,689 forms and dies inside the final form `(def leg-names …)`,
  error at the edited file's EOF (line 87,676; the unedited base control
  died identically at its own EOF, line 87,567). No plan2, run2, merge2 or
  verify stage was ever reached; no worker session ever started.
- **Consequence:** the parallel mint is NOT an independent route around
  this defect for a file with no banked reference dump — its first stage
  IS the blocked serial session. Parallelism can only help program_runtime.vs
  once a reference dump for it exists, and producing one requires the very
  session that dies. (Any lane minting program_runtime.vs records — including
  L-PORTPASS's tree, same file — hits this same reference-stage wall until
  the reader defect clears.)
- **No records were produced or changed:** the staged records copy and
  `vs/records/` are untouched (git status clean after the run). Step 2's
  bar (`records.py check`: stale 0 · doubled 0 over the newly minted
  records) is therefore UNMET — there is no mint result to check; running
  check over the pre-existing tree would only re-read the old records
  against the edited source, so it was not run as if it were the result.
- **Price discipline:** the leg stopped on failure at 208.3 s of session
  wall, under the [price:mint-file] row (234.5 s) and well under its 2×
  stop (469 s). This is a failure stop, not a price-guard stop.

## Two-attempt rule — disposition

Serial (L-SEQPORT, 180.4 s, E rows 1) and parallel (this lane, 208.3 s,
E rows 1) have now BOTH died at the same form/place. No third route is
tried blind.

NEXT: the build-box (J) slot run as the untried fallback — claim a slot
for u22-lseqport on j.slaa.us per the heavy queue and run this same
parallel `mint-records` command in the J residency (different box/load
profile; J's root disk read 100% full earlier today per L-SEQPORT-STATUS,
so disk headroom is the slot claim's precondition). If the J run also
dies at form 2,689, the defect is box-independent and the fix belongs to
L-TOOL (the session reader's cumulative-state failure inside leg-names
after ~2,689 forms / ~6.3 MB), not to any further mint route.
