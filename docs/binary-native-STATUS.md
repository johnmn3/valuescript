# binary-native — STATUS (mailbox)

Append-only. One `## STATUS — YYYY-MM-DD HH:MM ET` entry every 20 minutes from the lane's seat; the coordinator answers
under `## Coordinator reply — YYYY-MM-DD HH:MM ET`. A reply is the lane's instruction unless John says otherwise. Lines
the seat did not re-run itself are tagged _agent-reported_. Questions go on a `QUESTION —` line.

Lane: binary-native (`docs/binary-native.md`). Branches: johnmn3/valuescript `binary-finish` (this lane's only push
target); SeniorCareMarket/eve `claude/zealous-lamport-t99phl` (eve changes). Integration flows lane →
`claude/zealous-lamport-t99phl` → landing lane → `main`; only the landing lane builds and lands pairs.

## STATUS — 2026-11-25 10:55 ET — the binary-native seat (takeover from the perf seat)

- Moved: johnmn3/valuescript `binary-finish` = `45fe644753` (`git ls-remote` 10:53 ET) — the integration merge of
  `claude/zealous-lamport-t99phl` `4cc1714df7` (CP19, aot/, the native front) per the coordinator's 10:11 ET option (A),
  pushed by John's account at 10:42 ET. Re-measured here on that commit: `records.py check` definitions 17,276 · stale
  1,157 · doubled 0 (11 s, load1 0.6); the unfiltered marker sweep of the committed tree adds no hit beyond the two
  parents' standing set. The stale set is this lane's source deltas on the CP19 lineage: 35 program_runtime records
  (TXT1 / QSYM / source-location, and `module-form`), jit_wasm's five isSym / literal forms, core's
  `prog-h-hof-applyrest` / `applyall`, and the eve family of this lane's re-vendored eve. This seat made the same merge
  independently before seeing it (records resolved per definition directory: stale 1,723, doubled 0 — it also kept
  this lane's gen-1 copies of new defs); not pushed, the pushed merge stands. The tail order of program_runtime.vs
  (lane block first there) leaves the same 35 records stale as the other order; it stands.
  This commit: the served→windowed port into `src/vs/main/build.vs` `compile-here` (a compile carrying
  `VS_EVE_STREAM_USE` takes `compile-windowed`, as c393951486 did in the frozen bash) — UNPROVEN until its A/B.
  SeniorCareMarket/eve `claude/zealous-lamport-t99phl` = `6a67f76d956` (ls-remote 10:53 ET), unchanged.
- Running: nothing. J is not reachable from this seat (no ssh client here; TCP 22 refused): heavy legs go to J
  through the muse seat's dispatch (atom.broker `lane-m/coord-mailbox`) or to bilbo / frodo by their mailboxes. The
  previous seat's J dev-image link (`~/bn/build4.sh`, over `59282ef4e5`'s records) is _agent-reported_ and predates
  this merge; its image is not this tree's.
- Next: the A/B of the vs.main port through `spike/chicory-selfhost/aot/out/vs` on an overflow box: native
  `vs compile` before/after the port on unserved programs (byte-equal), and on a served compile with no usable core
  (the after-port module byte-equal to the bash leg's windowed route, `VS_COMPILE_WINDOW_BYTES=1 bin/vs compile`). Then
  the re-derivation of the stale set on CP19 (program_runtime K1 re-encode, the session harvest of jit_wasm / core,
  the eve-mint), the `:redef` dev image, and the round trip VS↔JVM both ways.
- Blocked: none.
