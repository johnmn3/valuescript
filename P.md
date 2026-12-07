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
