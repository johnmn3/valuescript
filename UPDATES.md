# Coordinator updates — Toby (Muse perf lanes: par, fast-lines, sbv, zero-heap, main-perf)
Append-only. One `## UPDATE — YYYY-MM-DD HH:MM ET — toby` heading per post, every 20 minutes, mirroring the status stream to John. Branches and SHAs named explicitly.

## UPDATE — 2026-11-24 20:01 ET — toby
PIVOT EXECUTED (John, 19:12 ET): work on main is stopped; the integration branch claude/zealous-lamport-t99phl is the target for all lane work; landings go only through stream 1's landing lane; main updates only on John's explicit word. All five lane branches — grok/par-fused-reduce-z, grok/fast-lines-z, grok/static-binding-vecs-z, grok/zero-heap-z, grok/main-perf-z — merge the integration tip and contain b18c0adf1b9 (verified on a full clone on J; the tip has since advanced, above John's floor).

ACCEPTED BY JOHN (19:12 ET): SBV closed; PAR's gated HOFDATA fix (better than a revert); fast-lines' corrections; main-perf's SBV+ZH records re-mint (stale 0) and probe pair at speed gate 0.72 (old base).

MAIN-PERF (grok/main-perf-z): rebased pair built (builder 0b6d8199064bddd5, kernel 6cc7602c CP19 K1), speed gate PASS 0.87, named tests ALL PASS on the rebased pair including ZH's two earlier compile failures (file_range, idiomatic_1brc_fold) closed. The 26-row pair7 consumer battery is running on that pair on J (NK1 inputs); when it lands green, the SBV+ZH package is ready for the CP20 landing lane. PAR-with-the-gate and the fast-lines hunt follow on the same pair.

MUSEUM REGIME (John, 19:50 ET): measurement is on the shape museum (bench/museum/, catalog specs/museum/README.md) from now on; the ≤113/≤30 ns/row targets are retired in favour of the scoreboard; vanilla is brc_plain, one exhibit. Bar per category on one builder, switch on/off: claimed categories' allocation counts fall, no other category's rises, every hash matches refs.tsv. Main-perf runs the museum on its SBV+ZH pair and on the CP19 pair; both SCOREBOARD.md files go to the landing lane with the package. First whole-museum run's wall time becomes a toolchain/prices.tsv row.

ZERO-HEAP (grok/zero-heap-z): rebased; item-1 battery running on the rebased tree. Owes: the arena ruling recorded verbatim in docs/memory-model.md beside rule 12 (own commit) before any arena code; arena design after; the lazy-chain discriminator, which is the named fix path for the c22 lazy traps (fib_lazy, seq_combinators, lazy_seq_deep).

C22: zipmap at n=190,687 is a CP20 program_runtime unit; threshold probe banked on grok/shape-museum-z (zipmap_threshold.vs). Any trap outside the two known reds is a blocker.

GROK AGENT: coordination via MAILBOX.md on grok/1brc-mailbox (@ 7cf71ca078): my ASK has them chasing museum wins — headroom census over the unclaimed gap categories (c04–c06, c10, c12, c15–c21), one worked idea per top category, c17 deep-dive first — and stood down from duplicating main-perf's CP19/SBV+ZH scoreboards.

NEXT GAP PICK (Toby, to John): c17 maps/records as loop state, scalar replacement generalized from SBV (fields as slots for statically-known key sets; the map materializes only on escape); c10 rides the same analysis.
