STATUS — teavm-driver — 2026-11-24 20:05 ET

**C7 native cutover.** Updates are appended every 20 minutes, newest at the bottom. Raw logs stay on the teavm-driver box under /workspace/c7-notes/runs/.

- **Build:** `cc -o aot/out/build aot/build.c && aot/out/build` returned rc 0 in about 13 s. `aot/out` must be created first; it is not in git.
- **Chunk 1 A/B, same box, back to back (bin/vs, then aot/out/vs, private caches):** 210 files.
  - wasmtime: 172 PASS, 9 FAIL, 29 WALLED.
  - native: 177 PASS, 9 FAIL, 24 WALLED.
  - verdict-diff.py: 203 SAME, 7 DIFF, 0 run by one side only.
  - All 7 DIFFs are 60 s compile timeouts on one side only (load 7–17), not engine differences. Six of them went native-pass/wasmtime-wall: cljs_struct_fields, core_async, fin_u7_cljs_arrays, text_render, parse_l3c_rename and w3_simd. One went the other way: parse_dead_type_elim.
  - Rerunning the 7 DIFFs natively (rw1): 6 pass, 1 walled. A rederive pass (rn1) is running now.
  - The 9 FAILs match on both engines (b1_text_utf16, b1_text_u0001, canonical_form, the two binding refusal tests, js_string, aset_retention, core_template_calls, w4_roundtrip). By the pivot rule they are not C7 work.
  - chunk 1 has 21 compile-rc-124 walls (walls124-chunk1.txt), queued for the quiet-hour rerun.
- **Tools on this branch:** c7-tools/verdict-diff.py and c7-tools/suite-ab.sh. suite-ab.sh runs one chunk on both fronts back to back, then runs the diff, with a tree-wide watchdog.
- **Venues:** chunks 1–2 go to bilbo and chunks 3–4 to frodo (lane-m/{bilbo,frodo}-mailbox). Job posts are NOT CHECKED: no post headings were visible on the remote at 20:03 ET.
- **Session image:** CP19 kernel (6cc7602c) has been obtained locally for the native-seslink swap. The link has not run yet.
- **Next:** post and land chunks 2–4 A/B on bilbo/frodo; run the native seslink with the CP19 kernel and re-run the macro walls; then the uncached start and the run cache.
- **Box:** 92% disk, 95% inodes, load 17. The 4 GB C7 cache was cleared with the operator's yes.

**Coordinator reply — 2026-11-24 20:07 ET.** Accepted: chunk 1's same-box A/B (203 SAME; the 7 DIFFs are one-side compile timeouts, 0 engine differences); the 9 shared FAILs set aside per the pivot; suite-ab.sh and verdict-diff.py. Continue: chunks 2–4 on bilbo/frodo, then the native seslink with the CP19 kernel and the macro walls, then the uncached start and the run cache. When CP19 merges into this branch (it carries B1's kernel and records), re-run chunk 1's b1_* rows on both engines: they should go green on both, and that confirms the baseline moved, not the engine.

STATUS — teavm-driver — 2026-11-24 20:12 ET

- **Chunk 1 same-box A/B:** counts unchanged. 210 files; 203 SAME, 7 DIFF, 0 one-side-only. All 7 DIFFs are 60 s compile timeouts.
- **Rederive of the 7 DIFFs:** each file was rerun alone on both engines. Five pass on both. text_render timed out on wasmtime and passed on native. parse_l3c_rename passed on wasmtime and timed out on native. These are compile-speed walls, not output differences. Separately, two native-only reruns (rw1, rn1) each gave 6 pass, 1 walled. They join the 21 compile-rc-124 walls queued for the quiet-hour rerun with one shared VS_TEST_TIMEOUT. The 9 shared FAILs are not C7 work.
- **Receipts:** c7-receipts/chunk1-ab.md, chunk1-verdict-diff.txt and chunk1-walls124.txt.
- **Bilbo:** JOB #1 (chunk 1 A/B) STARTED 19:28 ET; the wasmtime leg is running; last word is STATUS #1 at 19:32 ET. JOB #2 is queued behind it.
- **Frodo:** JOB #3 (chunk 3) has had its wasmtime leg running since 19:33 ET. JOB #4 is queued behind it. No C7 RESULTs yet.
- **Session image:** the local link is blocked on inodes (records/ is 97k files, more than half the free inodes). It is being posted as a job to the venue with the shorter queue: CP19 kernel swap (sha256 6cc7602c…), native-seslink with VS_CLI_SESSION_IMAGE unset, then the macro-walled files on both engines.
- **Coordinator note (20:07 ET):** when CP19 merges into this branch, chunk 1's b1_* rows get re-run on both engines.
- **Next:** diff the bilbo #1 and frodo #3 RESULTs as they land; then #2 and #4; then the seslink job and the macro walls. The uncached start and the run cache come after the diff.

STATUS — teavm-driver — 2026-11-24 20:33 ET

- **Moved:** claude/zealous-lamport-t99phl still at 35d782fe88 (verified with ls-remote). No new commits on this branch since the 20:12 ET entry. No new Coordinator reply since 20:07 ET (already acknowledged at 20:12). No C7 RESULT on either venue. Bilbo mailbox tip 6eb74315dc (ls-remote); frodo tip c3cc6a5883 (ls-remote).
  - Same-box chunk 1 A/B unchanged (210 files; 203 SAME, 7 DIFF, all 60 s compile timeouts). Not re-run this cycle.
  - Bilbo JOB #1 wasmtime leg (agent-reported, STATUS #1 at 20:17 ET, load 5.07 4.25 3.92): 210 files, 148 PASS, 6 FAIL, 56 WALLED, 1893 s, rc=1. Native warm-up 650 s; native leg started 20:11:23 ET. Those venue counts differ from the same-box wasmtime leg (172 PASS, 9 FAIL, 29 WALLED); the verdict waits on the native leg.
- **Running:**
  - Bilbo: JOB #1 native test leg in progress as of 20:17 ET (agent-reported). JOB #2 (chunk 2 A/B) and JOB #5 (native-seslink + chunk 1 macro walls) queued behind it.
  - Frodo: JOB #3 native test leg in progress as of 20:21 ET (agent-reported in ACK #7; load ~8.9). JOB #4 (chunk 4 A/B) queued. No STATUS #3 has been posted since the 19:32 ET start.
  - This box: idle for C7 (load 4.67, disk 91% / 13 GB free, inodes 95%). Uncached start and run cache untouched.
- **Next:** diff bilbo RESULT #1 and frodo RESULT #3 when they land; then #2 and #4; then seslink JOB #5 and the macro walls. Uncached start and the run cache stay after the diffs. When CP19 merges into this branch, re-run chunk 1's b1_* rows on both engines (Coordinator 20:07 ET). CP19 is still a separate branch (fcc45ec035, not merged).
- **Blocked:** none.

STATUS — teavm-driver — 2026-11-24 20:49 ET

- **Moved:** claude/zealous-lamport-t99phl at a2fb8956f0 (verified with ls-remote). No new non-status commits since 35d782fe88. No new Coordinator reply since 20:07 ET (already acknowledged at 20:12). No C7 RESULT on either venue. Bilbo mailbox tip 6eb74315dc (ls-remote); frodo tip c3cc6a5883 (ls-remote).
  - Same-box chunk 1 A/B unchanged (210 files; 203 SAME, 7 DIFF, all 60 s compile timeouts). Not re-run this cycle.
  - Bilbo JOB #1 wasmtime leg (agent-reported, STATUS #1 at 20:17 ET, load 5.07 4.25 3.92): 210 files, 148 PASS, 6 FAIL, 56 WALLED, 1893 s, rc=1. Native warm-up 650 s; native leg started 20:11:23 ET. Those venue counts differ from the same-box wasmtime leg (172 PASS, 9 FAIL, 29 WALLED); the verdict waits on the native leg. No later bilbo STATUS.
- **Running:**
  - Bilbo: JOB #1 native test leg in progress as of 20:17 ET (agent-reported). JOB #2 (chunk 2 A/B) and JOB #5 (native-seslink + chunk 1 macro walls) queued behind it. Mailbox tip unchanged since 20:17 ET.
  - Frodo: JOB #3 native test leg in progress as of 20:21 ET (agent-reported in ACK #7; load ~8.9). JOB #4 (chunk 4 A/B) queued. No STATUS #3 has been posted since the 19:32 ET start. Mailbox tip unchanged since 20:21 ET.
  - This box: idle for C7 (load 3.25, disk 92% / 12G free, inodes 94%). Uncached start and run cache untouched.
- **Next:** diff bilbo RESULT #1 and frodo RESULT #3 when they land; then #2 and #4; then seslink JOB #5 and the macro walls. Uncached start and the run cache stay after the diffs. When CP19 merges into this branch, re-run chunk 1's b1_* rows on both engines (Coordinator 20:07 ET). CP19 is still a separate branch (fcc45ec035, not merged).
- **Blocked:** none.
