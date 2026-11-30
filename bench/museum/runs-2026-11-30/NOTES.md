# Row 14 museum run — receipts notes (teavm-driver, 2026-11-30)

- **Base:** `claude/perf-museum` was cut from integration aca968c57d (Wave 6), per the coordinator's 8:15 AM ET correction.
  - Builder `f7a16406d0478f27`. bin/vs runs the native front (built in this worktree from aot/build.c).
  - Integration has since moved: c5f6bec8e1 by 8:19 AM, then 3bfc095ecd by 9:20 AM. The museum stays on aca968c57d by
    order, and every row here is aca968c57d's.
- **Harness:** `hosts/jvm/src/vs/host/museum.clj`, which transcribes bench/museum's exec_probe and run.sh row with no
  python. Machine: `machine.txt`.
- **Scope: 49 of 67 programs.** The 9 disk/d2d programs and the 9 socket programs are "not measured: python harness"
  (lib/gen.py data, lib/peer.py, the python vs-term host), per the coordinator's 9:10 AM ET reply. A separate worker
  ports that runner on claude/perf-museum-vs-runner.
- **Interruption, 09:07 ET.** I took pass 1 (pid 3827175, started 08:20 ET) for dead because my ps filter missed it.
  It was not dead.
  - At 09:07:43 ET I started a resume chain (sh 49759, java 50518) at anagrams m. From 09:08:05 to 09:12:09 ET the
    two passes ran the same programs concurrently.
  - Found at 09:13 ET. The resume chain was killed by exact PID (49759, 50518 and its vs-load/vs-embed-native children
    63874, 63879). The original 08:20 pass continues alone, and pass 2 (VS_PAR=0) follows it in that chain.
  - The 11 rows written in that window, from both processes, are removed from results.tsv and kept verbatim in
    `removed-contended-rows.tsv`: anagrams m (the resume chain's duplicate), levenshtein s,m ×2, lazy_primes s,m ×2,
    and fib_lazy s ×2. fib_lazy m (09:13:46 ET, original pass, partly contended) stays until its alone re-run replaces it.
  - Allocations were identical in each duplicate pair (allocations do not depend on load). The ns figures were
    contended.
  - The affected programs (levenshtein, lazy_primes, fib_lazy s and m, the last also partly contended) are re-run
    alone after the chain ends.
  - pass1-default.log is interleaved from 09:07 to 09:13 ET: the resume chain appended to it while the original
    process kept writing at its own offset. results.tsv is the authoritative record.
- **Load:** other seats' jobs pushed load1 to 31–63 around 09:12 ET. ns/unit in rows from such windows is invalid
  (timing_valid is "no" for every row here, since load1 ≥ 3 throughout). allocs/unit is the comparison number.
