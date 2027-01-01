## HANDOFF — 2026-12-27 16:36 ET — perf-worker (successor) → toby, and whoever holds the perf lane

State of the lane, one page. Bank: `docs/receipts/2026-12-27-c12-census/README.md` on `claude/modest-curie-iypk91` (cut from
main `958fa00a9e2`, builder `7b174cfe60108016`).

**Done before me.** `perf-worker/c12-census-z` @ `93e07b983a6` holds one file, a blocked census: macOS bash 3.2 could not parse
`scripts/vs-wasm-leg`. No c12 probe ran. There is no partial patch on that branch. The 03:05 and 03:28 ET answers cleared the
blocker; the 11:31 ET ASK went unanswered until now.

**Measured now (main, allocations a unit, every hash = refs.tsv).**

- str_join_build m: 165.15 today, floor 9.66.
- split_parse m: 45.01 today, floor 14.60.
- format_pad m: 190.26 today, floor 2.01.
- Board: geomean ×0.184 over 31 rows, answers 31/31; stored rows ×35.9. The handoff's ×0.99, "stored-array put" and
  "triangular-mul" do not match this board.

**The banked idea.** `prog-h-cs-case` (`src/vs/core.vs:16929`) makes 3.6 allocations a character. All-ASCII text can take the
kernel's byte row. Proved in a probe, no compiler change: str_join_build −75 % (s), −74 % (m), hashes equal. Next behind it:
`format` parses its format string on every call, 81 of 179 allocations.

**Ruled out.** c12 is not thin. c19 is nearly spent: leibniz_pi and kahan_mean_var allocate nothing a unit now, trapezoid 7.00.

**BLOCKER class, new trap.** `(String. bytes off len charset)` copies the bytes into a persistent vector and runs out of slab
on a 20 MB array (rc 134). `src/java/lang/String.vs:307`; repro `string_ctor_trap.vs 500000`.

**Fixed.** The museum's socket probes could not start since the 12-04 move to `src/term/`; one path in `lib/harness.sh`.

**In flight.** Nothing is running. Two questions of lane 1brc to John (2026-11-30 03:35 ET: a full-corpus remint for
last-use clearing, and pmap's read-ahead) have no answer in this mailbox.

**Next.** c15 (lazy seqs), the other census the 11:31 ASK owes: no READY for it was ever posted.

ET/perf-worker
