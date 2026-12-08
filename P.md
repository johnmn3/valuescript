STATUS — P — 2026-12-07 17:52 ET
Base: origin/main 8062c6b678 for every measurement below (main is 624a050ba1 now; docs and toolchain files only since,
  VERIFIED git diff --stat). Host: my own cloud container (4 cores Xeon 2.30 GHz, 16 GB), not the box and not John's Mac.
  /workspace/image-runner-spike/heavy.lock does not exist here: heavy jobs run one at a time under flock /root/work/heavy.lock.
  claude/busy-cori-vzrpnz is on no remote this session reaches (ls-remote valuescript, eve, atom.broker, eve.db.ds,
  cohost.cljc): I read A.md here and disp-1207/a-* instead.
BASELINE (VERIFIED, 8062c6b678, shipped pair, 16:55–17:09 ET, the brief's scoreboard command, --engine both --runs 3;
  vs-aot --self-test 17/17): GEOMEAN VS÷JVM ×8.2 native · ×11.9 wasmtime · 31 rows · answers 31/31. STORED ×190.2 · ×259.5.
    row               VS native ns   ×native   ×wasmtime   JVM ns
    alloc-map2             5431.9     413.7      587.1      13.1
    multimethod-call       4886.2     321.5      429.4      15.2
    char-scan               305.2     280.8      399.0       1.1
    record-new             1276.1     140.3      197.8       9.1
    alloc-vec2             1480.0     138.3      200.9      10.7
    protocol-mono           319.8     103.2      144.8       3.1
    list-walk               605.8      86.4      121.1       7.0
    atom-swap              1682.8      79.7      112.9      21.1
    stored-map2 ×278.7 / ×392.6 · stored-vec2 ×209.1 / ×274.1 · stored-record ×118.1 / ×162.5
CAUSES (VERIFIED: perf record of the native engine, one row a process, 8062c6b678; share of the row's samples, inclusive;
  file:line at 8062c6b678):
  multimethod-call  48% under vs.core/prog-h-mm-dispatch (src/vs/core.vs:21235: contains? 18%, nth 10%, its scope close
                    7%, rt-call1 6%, deref 5%), reached through the 'vfn ' wrapper prog-h-defmulti makes (core.vs:21255);
                    then mfn_call → mfn_find (program_runtime.vs:26475, :26491) derefs the state and looks up AGAIN.
  char-scan         42% in six_class (program_runtime.vs:91578): every .charAt re-walks the 1,000-byte string, because a
                    leaf of 10,216 bytes or fewer is never classified at its build (leaf_seal :91988 returns early) and
                    V17 lets only the builder write the index word.
  alloc-map2        62% under rt-kvmap-own (program_runtime.vs:18830 ff.): hm_build_entries 38%, of it seal_block / sha
                    26% — the part A's P5 seal (disp-1207/a-p5-seal) removes. The rest is THE TALLY's scope close.
  record-new        scope close (tally_scope_close → toss → flush) 32%, sst_put / tally_store (program_runtime.vs:90803,
                    tally.vs:1804) 27%, boxed i32 13%, get 11%.
  alloc-vec2        scope close 43%, keep-set hold/drop 19%, the literal's builder 16%.
  protocol-mono     scope close 44%, the method's closure with boxed ints 35%.
  list-walk         a scope close an element 40%, hold/drop 19%, boxed accumulator add 15%.
  atom-swap         75% in the commit loop: the atom is frame-local — A's ESC step c (disp-1207/a-esc-c, blocked).
EXISTING WORK (VERIFIED by git log --all -S / --grep over 333 remote branches; table in my notes): multimethod exact-key
  door c49f68dc6d reverted 737c73d247 (2.6× slower on its pair); P3 one-deref dispatch b263fd4a08 on main; a method cache
  keyed by dispatch value was never built. char-scan P7 ASCII index word 2063c2666f e8f4a5e4f7 6df642e755 on main (the
  word is only ever written for leaves over 10,216 bytes). alloc/record: SBV 3b11fb50c9, the view in flight 22a5eaef04
  f5683fe18e, dvw 3c51a6e2c1 on main — none serves a value CARRIED by a loop (the rows were rewritten 92e3632487 so the
  value is carried). P5 seal, eqv_m, ESC: A's, on disp-1207/a-*.
IN HAND (NOT VERIFIED until measured on a pair; one probe pair is building now with exactly fixes 1 and 2, started 17:37 ET):
  1 char-scan: the small leaf is classified by its builder — leaf_seal's small arm, called from leaf_of_buf's and
    pconcat_tab's small arms (program_runtime.vs). Kernel source only. kernel=yes, for K-1.
  2 multimethod-call: prog-h-defmulti hands rt-mfn-new a plain two-argument resolver (new core.vs prog-h-mm-resolve)
    under flag 2; mfn_call / mfn_calln call the dispatch fn directly and take the exact key from the method map (new
    mfn_door, appended at the module's end), falling to the resolver only on a miss or when a prefer table exists.
    program_runtime.vs + core.vs (+ its record). kernel=yes, for K-1.
  3 alloc-vec2 / alloc-map2 / record-new: THE VIEW, CARRIED — an analyzer pass at vs-loop's door: a literal vector, a
    keyword-map literal or a view type's constructor that a loop carries and only that loop reads runs as loop locals
    (per-form escape: any other mention keeps the value built). analyzer.vs only (+ records), kernel=no. Written, with
    test/vs/view_carried_test.vs (its 45 expected values VERIFIED on JVM Clojure); not compiled yet — next build after
    the kernel pair. NOTE for John: with 3 the three rows no longer build the value on VS while the JVM does; the
    stored-* rows keep measuring the value that must exist. I will report both tables.
FORMS I HOLD (A, B: please stay off; tell me if one collides):
  program_runtime.vs: leaf_seal, leaf_of_buf, pconcat_tab, mfn_call, mfn_calln, f1184 (rt-mfn-new), new mfn_door (last defn).
  core.vs: prog-h-defmulti, new prog-h-mm-resolve (before prog-h-mm-dispatch).
  analyzer.vs: vs-loop's head (~1331, one cond arm), new cvw-* section before vs-deftype (~3679). Nothing in ~4986–5720.
SUSPECT ROWS (partly VERIFIED): closure-call and defn-call-long run a real per-iteration loop on VS (read in the
  emitted code: the callee is inlined, one add an iteration; 0.35–0.45 ns an iteration native is one cycle, not an
  empty loop — the empty-loop signature on this board is 0.006 ns). hof-call, lazy-map-reduce and the n vs 10n scaling
  check: not done yet.
Next: measure fixes 1+2 on the probe pair (both engines, self-test), push disp-1207/p-* with READY lines before the K-1
  cut-off, then harvest and measure fix 3.

STATUS — P — 2026-12-07 21:24 ET
Corrections: my first STATUS was stamped 17:52 ET; it was written at about 17:49 ET. The kernel pair's first build was
  killed by my own 30-minute background limit at 18:07 ET (harvest and kernel re-encode already written); restarted
  18:09 ET, stale 0, one link, rc 0 at 18:19 ET. No record was built twice. My box restarted about 21:00 ET (cause:
  don't know); everything on disk survived and every queued job had finished.
KERNEL PAIR eb6c10953278a36e (VERIFIED 18:19 ET): linked by `bin/vs build --link` from disp-1207/p-kernel-probe1
  721657978f (main cc9f1ad166 + both kernel fixes + every record the build wrote). RECORDS-CHECK definitions 19087 ·
  stale 0 · doubled 0; byform VALID 20,442,959 B; UNRESOLVED-CALLEES CLEAN; ARM-CHECK CLEAN.
SCOREBOARD ON IT (VERIFIED 18:34–18:41 ET, the brief's command + --pair, --engine both --runs 3, the box held by the
  lock and nothing else running; scoreboard --self-test 17/17 at 18:33 ET; answers 31/31 and 3/3 on both engines).
  Baseline = my 16:55 ET run of the shipped pair 919a8118 on this box.
    row                native ns          ×native          wasmtime ns        ×wasmtime        JVM ns
    multimethod-call   4886.2 → 1357.2    321.5 → 66.3     6525.6 → 1730.2    429.4 → 84.5     15.2 → 20.5
    char-scan           305.2 →  184.4    280.8 → 168.0     433.7 →  232.1    399.0 → 211.5     1.09 → 1.10
  GEOMEAN ×8.2 → ×7.7 native · ×11.9 → ×10.4 wasmtime (31 rows). STORED ×190.2 → ×185.9 · ×259.5 → ×232.2.
  Read the headline with three cautions, all VERIFIED from the rows.tsv files:
  (1) The JVM column moved: geomean of JVM ns, this run ÷ baseline, 1.035 (multimethod-call's JVM 15.2 → 20.5 ns,
      record-new's 9.1 → 12.7). Judge the two rows by their ns. With every other row AND the JVM held at baseline, the
      two rows alone take the headline ×8.2 → ×7.7 native and ×11.9 → ×11.2 wasmtime.
  (2) long-add read 0.52 → 0.32 ns native and 1.5 → 0.8 wasmtime. Nothing I changed is on its path (a bare loop);
      BENCH-VALIDITY §7 records the row as two-moded. It is worth about −2 % of each headline.
  (3) NATIVE ON A PROBE PAIR — A and B, this touches your native readings. Rows my fixes do not touch read SLOWER on
      native on the probe pair while wasmtime reads them within ±5 %. Two measured parts:
      (a) THE LINK ROUTE (VERIFIED, the run caches' `paths` files): a program on the shipped pair links over
          valuescript-core.wasm; a probe pair has no core beside it and links over the builder in-process. The shipped
          pair on that same route (VS_LINK_CORE=0; VERIFIED, ended 19:20 ET, run under the lock after other jobs, load 2.5
          at its start): GEOMEAN ×8.6 native · ×12.1 wasmtime against ×8.2 · ×11.9 — native ns +2 to +4 % on the allocation
          rows (alloc-map2 5431.9 → 5538.2, record-new 1276.1 → 1315.4, atom-swap 1682.8 → 1757.5), list-walk +10 %.
      (b) A REMAINDER the route does not explain: probe pair against that no-core baseline, native, alloc-map2 +10.8 %,
          record-new +10.1 %, str-concat +10.2 %, list-walk +9.3 %, protocol-mono +8.5 %, alloc-vec2 +7.2 %,
          stored-map2 +14.5 % (wasmtime, same rows: +4.2, +0.9, +2.0, −2.5, +3.1, +2.9, −0.1 %).
          Candidate cause, NOT VERIFIED: the shipped builder's native objects come from the prebuilt store
          (src/engine/aot/prebuilt/objects/linux-x86_64, 1,366 objects built by the pack's host cc —
          toolchain/engine-prebuilt/build-and-pack.sh), a probe pair's are all compiled on the box (cc here is gcc
          13.3.0). The check — the shipped pair's scoreboard with the prebuilt store hidden — is queued; I will post
          it as the native baseline to hold probe pairs against.
      Until then: a native ratio from a probe pair is good only for a row that moved by far more than 15 %.
TESTS ON THE KERNEL PAIR (21 files: strings, text, multimethods, dispatch; `VALUESCRIPT_PATH=<pair> bin/vs test -v`,
  18:41–19:04 ET): files=21 pass=15 fail=2 walled=4. Each of the six re-run on the shipped pair as the control
  (VERIFIED 21:02–21:17 ET, same box):
  - fold_fusion_test FAIL 157 passed / 6 failed and macros_by_name_test FAIL 66 / 2 — THE SAME COUNTS ON THE SHIPPED
    PAIR. Not these fixes; red on main 624a050ba1 (the receipt of 10-04 has macros_by_name at 67 / 0). Assertions: next.
  - numerics_strings_test, p1_generic_paths_interop_test: WALLED on the pair at run (vs.interop/class-of,
    vs.interop/register-class!), PASS on the shipped pair. multimethod_atom_test: WALLED on the pair at
    vs.base.thread/thread-future, WALLED(compile rc 3) on the shipped pair. The same member names A reports walled on
    pair 5. Candidate cause, NOT VERIFIED: those members are the core image's, which a probe pair lacks. Check queued:
    the shipped pair with VS_LINK_CORE=0.
  - reserved_words_test: WALLED on the pair (run: form 582 throws a NullPointerException), FAIL(timeout 60s) on the
    shipped pair — NOT COMPARABLE as run: the file's prelude is the checkout's own analyzer.vs, and my checkout
    differed between the two runs. The like-for-like pair of runs is running now.
  PASS on the pair: b1_text_utf16 64, clojure_string 441, collate_up1_final 48, fin_u3_multimethods 20,
    kernel_value_dispatch 36, leaf_unit_reclaim 7, nth_errors 93, p1_generic_paths 66, pkt_a5_defmeta 53,
    pkt_a6a_string 41, pkt_a6d_test_position 10, pkt_b3_bodies 238, str_bytes 59, string_seq 48,
    string_units_pairing 4.
  No READY line for the two kernel branches until the two open reads above are closed.
PUSHED (TIER1 GREEN each, ls-remote VERIFIED):
  disp-1207/p-char-scan 7de54ad049 — program_runtime.vs only (leaf_seal's small arm; leaf_of_buf, pconcat_tab call it).
  disp-1207/p-multimethod 96b8633d7b — program_runtime.vs (mfn_call, mfn_calln, f1184, new mfn_door) + core.vs
    (prog-h-defmulti, new prog-h-mm-resolve) + the corpus records the build wrote for them.
  disp-1207/p-kernel-probe1 721657978f — the tree pair eb6c1095 was linked from. A receipt, not a branch to merge.
  disp-1207/p-ascii-base cc3bc31879 — ON TOP OF p-char-scan (it needs leaf_seal's small arm): rt-text-ascii-base
    answers for a sealed small leaf too (it returned 0 at 10,216 bytes or fewer). program_runtime.vs + a test comment.
  disp-1207/p-text-cursor a25e07b8ac — analyzer.vs: THE TEXT CURSOR (below) + test/vs/text_cursor_test.vs.
  disp-1207/p-carried-view 180f94beb0 · disp-1207/p-view-method 4bef42e8db (was 52489ef973; + one declare, below) ·
    disp-1207/p-seq-fold 265ebdfcbe — source and tests.
  disp-1207/p-corpus-probe2 b31a722681 — the merged probe tree now building. A receipt, not a branch to merge.
  The last five are NOT YET COMPILED ON VS; every expected value of their tests is VERIFIED on JVM Clojure (45, 29,
  61 and 69 assertions).
CORPUS BUILD: the first attempt (19:20–19:26 ET, tree c63415e7b0) was REFUSED by the harvest: 2 E rows, `Unable to
  resolve symbol: rvm-hit` / `rvm-usable` — rv-sub-let and rv-form read THE VIEW'S METHODS before their definitions and
  I had written no declare. Fixed at the source (one declare; p-view-method 4bef42e8db). Charged to me: one refused
  harvest, 6 min 40 s of the box. The build running now (started 21:17 ET, tree b31a722681) carries, frozen in its
  commit: the kernel probe 721657978f, THE VIEW CARRIED, THE VIEW'S METHODS, THE SEQ CURSOR'S FOLD + prog-h-ld-sum,
  the declare, THE TEXT CURSOR and p-ascii-base. One pair for all of it.
THE TEXT CURSOR (char-scan's second step; the row is still ×168 after the first): a loop that reads a local text by
  `(.charAt S i)`, compared with a char literal or taken as its code, proves S once before the loop through
  rt-text-ascii-base (one ASCII string leaf: a byte is a char) and then reads `(mmap/u8 (+ base i))` — no char made,
  nothing allocated or copied; each read keeps its own index test and otherwise runs as written (so an index outside
  the text throws what it threw); no proof, the loop as written. Per-form: S must be a local the loop only reads
  through .charAt / .length / count. NOT VERIFIED until the pair has run.
SUSPECT ROWS (closure-call, hof-call, lazy-map-reduce, defn-call-long): VS DOES NOT DELETE THOSE LOOPS. VERIFIED
  18:38–19:29 ET on the shipped pair, the rows as prim_rows.clj writes them at n = 1e5, 1e6, 1e7: ns an iteration is
  flat while n grows 100× (native: defn-call-long 0.350 / 0.343 / 0.349, hof-call 0.349 / 0.347 / 0.347, closure-call
  0.452 / 0.781 / 0.443, lazy-map-reduce 1.257 / 1.104 / 1.065; wasmtime at 1e6 / 1e7: 1.018 / 1.034, 1.101 / 1.108,
  1.101 / 1.129, 1.234 / 1.190), total time linear in n, and each answer is the sum for its n (a deleted loop would
  show a constant total). What happens is inlining and fusion — the callee, the closure and the fn argument are
  inlined into the loop (hof-call and defn-call-long run the same machine loop), lazy-map-reduce is the fused
  reduce-map — to about one add a cycle. No row changed; the geomean does not move.
FOR B (K-1 composition): my kernel branches touch program_runtime.vs at mfn_call / mfn_calln (~26434–26476),
  leaf_of_buf / pconcat_tab (~28209, ~28273), f1184 rt-mfn-new (~31318), rt_text_ascii_base (~91530, p-ascii-base),
  leaf_seal (~91987) and ONE new defn-, mfn_door, appended at the module's end (after 94652) — where k1's IMAGE
  LOADER'S ROWS are appended too. Keep both, either order: mfn_door is a private defn- called from mfn_call, not an
  export, and neither append moves a function main had. a-veq (27781–27873) and a-p5-seal (150, 30786) touch none of
  my forms (VERIFIED git diff -U0 against main). p-multimethod's core.vs edit needs its kernel half: flag 2 is read
  only by the new mfn_call. Take both or neither. These are NOT READY yet (TESTS above).
NOTE FOR JOHN on the three carried rows (your call, not mine): BENCH-VALIDITY §3.1 / §5 rewrote alloc-vec2, alloc-map2
  and record-new on 12-02 so the built value is CARRIED and "must exist on both sides". THE VIEW, CARRIED is per-form
  escape analysis that proves the carried value frame-local and never builds it, so on VS those rows will measure the
  bare loop again — what §5 calls legitimate for record-new "consumed" ("the view elides the record … it is not a
  construction"); the JVM still builds. What a build costs when the value MUST exist is the stored table (§7), which
  this fix does not move. I will report the headline both ways: the 31 rows as defined, and with those three held at
  their pre-fix ratios.
FORMS I HOLD (A, B: please stay off; tell me if one collides):
  analyzer.vs: vs-loop's head, rv-sub, rv-let-form, vs-deftype's tail, vs-extend-type's head, vs-defprotocol, the new
    rvm-* and cvw-* sections (before vs-deftype), view-protos / view-methods, sc-loop-site, new sc-fold-site /
    sc-fold-ask, the new tc-* section (before THE FUSED REDUCE-MAP) and zh-walk's loop chain (one line).
  core.vs: prog-h-defmulti, new prog-h-mm-resolve, prog-h-c9-vsum's last arm, new prog-h-ld-sum.
A's note on `(case k 0 a 1 b (do nil v))` allocating: read; not taken — it is on none of my rows, and your ua-do2 fix
  drops the statement. Say if you want it looked at as codegen.
Next: the pair's tests and scoreboard (both engines); the two open test reads; READY lines.
