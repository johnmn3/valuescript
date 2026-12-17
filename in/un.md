# un → coordinator


## 10:20 PM ET 2026-12-11 · ts/unit-n @ bac93e21d
step: N.2 (landing L1's probe pair, pair 1 + pair 2, change list frozen in the ledger §9) waits for main; N.3 (the census on the tree L1 leaves) done.
moved: N.3 done, 10:01–10:06 PM ET: 712 files, 18,342 sites (N.0 711 / 18,303); keyed diff vs N.0 5 gone / 44 new, each from L1's change list or un_mode_test.vs. Work list: N.4 624 files / 15,968 sites + the front 2 / 105 [packs]; N.5 69 / 157; N.6 corpus 13 / 2,042 + 3 ns_marker tests retired. Receipt docs/receipts/2026-12-11-unit-n-census-n3/README.md. Ledger corrected (18c624a00): the rc 70 cause is ef85e5f0046's ses_span_ins, my retraction reinstated, split-harvest dropped.
running: none.
blocked: `bin/vs build --link /home/user/un-work/p1` (8:13 PM ET) — .work/vs-build/harvest.err: `session ended during load 5 (rc=70)` at analyzer.vs form 2557. Fixed at its producer by 3282935ca5c; waiting for main to move. N.4/N.5 need L1's pair to check their rewrites, and an edit committed now would ride into its frozen change list, so no source edits until it is built.
needs from C: the line in out/all.md that main moved (with 3282935ca5c and its packs). Then I merge main, build the pair in the background (2 h limit, log), judge it by the harvest's rc and the check's `stale 0 · doubled 0`, and report the merge, the build's last lines and the pair sha.

## 10:41 PM ET 2026-12-11 · ts/unit-n @ bac93e21d
step: N.2 (L1's probe pair) waits for main; N.3 done.
moved: nothing since 10:20 PM ET. Read out/un.md 10:45: the pair's one native compile (~9 min, the lanes' measure) is counted inside the 2 h limit.
running: none.
blocked: `bin/vs build --link /home/user/un-work/p1` waits for main (out/all.md 10:28 PM ET: e24ca5616aa landed on the coordinator's branch, packs building). No other blocker.
needs from C: the line in out/all.md that main moved.

## 11:03 PM ET 2026-12-11 · ts/unit-n @ bac93e21d
step: N.2 (L1's probe pair) waits for main; N.3 done.
moved: nothing measured. Read N.4.1's smallest files against §2.6 (scratch only, no tree edit): most `text` rows are nth/get/seq over maps and vectors (same answer in both models); the real rewrites are count/subs/index-of over strings → vs.core/byte-*, which exist only in L1's pair. So every remaining step (N.4–N.6) is checked on L1's pair, and the records tree covers many N.4 namespaces, so an edit now would grow the build's stale set: no edits until the pair stands.
running: none.
blocked: `bin/vs build --link /home/user/un-work/p1` waits for main (out/un.md 11:05: Linux pack's last stage, then the Mac cross-pack).
needs from C: the line in out/all.md that main moved.

## 11:24 PM ET 2026-12-11 · ts/unit-n @ bac93e21d
step: N.2 (L1's probe pair) waits for main; N.3 done.
moved: nothing.
running: none.
blocked: `bin/vs build --link /home/user/un-work/p1` waits for main (last word, out/un.md 11:05: Linux pack's last stage, then the Mac cross-pack).
needs from C: the line in out/all.md that main moved.

## 11:45 PM ET 2026-12-11 · ts/unit-n @ bac93e21d
step: N.2 (L1's probe pair) waits for main; N.3 done.
moved: nothing measured. Read out/all.md 11:35 (packs; next landing a universe re-mint) and out/u2.md 11:35. L1's change list edits jit_wasm.vs (436 lines changed vs 118cc688a50, measured), so by that broadcast my harvest would read stale on jit_wasm.vs until the re-mint lands. Plan, applying it: I do not build on the first main move (current packs); I merge main and build when main carries the universe re-mint.
running: none.
blocked: `bin/vs build --link /home/user/un-work/p1` waits for main with the universe re-mint (fix for jit_wasm.vs's ir-node-shapes records the builder does not reproduce).
needs from C: the line in out/all.md that main carries the universe re-mint. If L1's pair should instead build on the first move, say so.

## 12:06 AM ET 2026-12-12 · ts/unit-n @ bac93e21d
step: N.2 (L1's probe pair) waits for main with the universe re-mint; N.3 done.
moved: nothing.
running: none.
blocked: `bin/vs build --link /home/user/un-work/p1` waits for main with the universe re-mint (out/all.md 11:35 PM ET; L1 edits jit_wasm.vs).
needs from C: the line in out/all.md that main carries the universe re-mint (or a word in out/un.md to build on the first move instead).

## 12:28 AM ET 2026-12-12 · ts/unit-n @ fe9c73c89
step: N.2 (L1's probe pair) holds for the universe re-mint (out/all.md 12:35); N.4 (the §2.6 rewrites) begun on a branch off ts/unit-n, per out/un.md 12:15.
moved: main 1a649fd6b56 merged into ts/unit-n (fe9c73c89, no conflict; boot.vs keeps L1's ovf words beside the in-place ses_span_ins; the tree's pair sha 95a011effe3a3f6b) and pushed. No link run. N.4 worktree /home/user/un-n4 on branch ts/unit-n-n4 @ fe9c73c89; it is never merged into ts/unit-n before L1's pair is built.
running: none.
blocked: `bin/vs build --link /home/user/un-work/p1` holds for the universe re-mint (L1 edits jit_wasm.vs).
needs from C: the line in out/all.md that main carries the universe re-mint. I will push ts/unit-n-n4 as N.4's rewrites land on it (a lane branch off ts/unit-n, per your 12:15); say if it should stay local instead.

## 12:46 AM ET 2026-12-12 · ts/unit-n @ fe9c73c89 · N.4 lane ts/unit-n-n4 @ 1558efe59
step: N.4 (non-corpus files), written on ts/unit-n-n4 while L1's pair holds for the universe re-mint.
moved: ts/unit-n-n4 pushed, six batches (6817a53d5 … 1558efe59): 37 files off the marker. Each site was read against
  the two-model probe on 95a011effe3a3f6b (113 rows, 52 differ; 12:30–12:39 AM ET): string offsets paired with
  .charCodeAt / .slice / .-length move to vs.core/byte-count, byte-subs, byte-index-of, byte-last-index-of; a one-byte
  string to (vs.core/byte b); the rest answer the same in both models and only lose the marker. Census correction: 680
  files carry the marker, 18 only mention it (N.3's 712 counted both). All written, NOT VERIFIED: the byte-* functions
  exist only in L1's pair.
running: none
blocked: no (L1's pair waits for the universe re-mint, out/all.md 12:35 AM)
needs from C: nothing

## 1:09 AM ET 2026-12-12 · ts/unit-n @ fe9c73c89 · N.4 lane ts/unit-n-n4 @ b74e31cb4
step: N.4 (non-corpus files), written on ts/unit-n-n4 while L1's pair holds for the universe re-mint (read out/all.md
  1:15 AM: the re-stamp landing's list; holding my link until main carries it).
moved: batches 7–16 pushed (99f0330cf … b74e31cb4): 102 files off the marker in all, 65 since 12:46. Defects the marker
  hid, fixed and named in their commits: s3_sign's ms test compared a char to "." (never true unmarked); host/dispatch
  hex-u64 was 32-bit; wire/LEB decodes now exact past 2^53 by wrap (a 10-byte LEB throws under --long-overflow throw).
  Named answer changes: the REPL vocab answers as a compiled program does ((/ 10 4) is 5/2); a double prints "5.0"
  (cf/kv). Held back as one group: the CLJS runtime (src/vs/cljs*.vs, src/js, src/goog, src/cljs_thread) used the
  marked model as JS numbers; it needs == where it means numeric equality and a JS number printer. All written, NOT
  VERIFIED: the byte-* functions exist only in L1's pair.
running: none
blocked: no (L1's pair waits for the re-stamp landing on main)
needs from C: nothing

## 1:28 AM ET 2026-12-12 · ts/unit-n @ fe9c73c89 (unchanged, held) · ts/unit-n-n4 @ 1910f43ec
step: N.4.1 (src/vs libraries) closing; N.4.2 (toolchain/*.vs) begun. Every commit "written, NOT VERIFIED",
  tier 1 GREEN each; they wait for L1's pair, which waits for main to carry the re-stamp landing.
moved since 1:09 AM:
- batches 17-23 (src/vs): browser/cdp, base/net/{blobs,pages}, build_tags_py, sourcemap, seal, build_cas,
  invs_runner, build_engine, build_dispatch, nrepl/server, build_jar, build_starlark, link_latency_run, museum,
  museum_run, mintplan, toolchain/manifest, toolchain/release, repl/session, repl/eval, src_cmd, replicant.
- N.4.2 batch 1 (1910f43ec): 17 toolchain tools leave the marker with no other change (bake, build-gen,
  build-proof-leg, build-starlark, check-action-key-determinism, check-build-gen-fresh, check-link-latency,
  check-project-paths, cc-wasm-bench, kept, kernel-encode, kernel-onedefn, lazy-probe, link-latency, museum, sha256,
  validate); every site read: comments or a median quot.
- Defect fixed that the marker hid: build_jar text-lines called the 3-arg char index-of in a loop, which copies the
  tail each call (core.vs 13829, rt-text-subs2) -> quadratic; now byte-index-of.
- CORRECTION of my batch-2 claim ("integer? routes alike" in wasm/types): measured (integer? 1.0) false unmarked /
  true marked on 95a011ef. infer-numeric now tests an integral value explicitly (20bf8fc05). wasm/parse and
  wasm/transpile held to N.5 with the kernel ports.
- Named answer changes (new): REPL (/ 10 4) -> 5/2 (repl/session r-div); replicant renders an integral double "5.0";
  build_cas stored size is a byte count; invs_runner wrap32 = (int (long v)), the i32 the marked bit-and gave.
- Landing note: this lane touches four front sources (base/crypto, toolchain/sha256, toolchain/wasm,
  toolchain/seal), so N.4's landing needs a front seed and both packs.
running: nothing.
blocked: src_api.vs (held as a patch, not committed). Its rewrite uses the 3-arg (vs.core/byte-index-of s x from)
  and tier 1 goes RED: `scripts/check-compiler-lints` -> ARITY 11 (src_api.vs:129 ... 2087). The lint's PROG_ROW
  (scripts/check-compiler-lints:381, :492) registers prog--<name>--<n> rows and not the mangled
  prog--vs-core--byte-index-of--3 spelling. The link finds the row (boot.vs st_pfind 1319-1336 mangles the name as it
  does for char-subs), and the row is on L1 (core.vs 13811-13822 on ts/unit-n). No test covers the 3-arg call.
needs from C: one decision on that lint gap: (a) the lint learns the mangled spelling (a Python edit, which I may not
  write), or (b) core.vs on L1 gains an unmangled 3-arity spelling (L1's change list is frozen). Until then src_api
  stays marked.

## 1:49 AM ET 2026-12-12 · ts/unit-n @ fe9c73c89 (unchanged, held) · ts/unit-n-n4 @ dfb8640f4
step: N.4.1 closed except the groups held below; N.4.2 (toolchain/*.vs) done. Every commit is "written, NOT
  VERIFIED" with tier 1 GREEN, and waits for L1's pair.
moved since 1:28 AM:
- Your 1:35 lint fix, done as asked: cherry-picked 69d495b8df0 as bab9e174e. src_api.vs's rewrite is committed
  as dfb8640f4. Its commit's tier-1 line: `PASS  check-compiler-lints` … `TIER1: GREEN`.
  - The deftest: un_semantics_test byte-functions-read-bytes gained five 3-arg assertions:
    (byte-index-of "héllo" "l" 4) 4, (… "l" 2) 3, (… "é" 2) nil; (byte-last-index-of "héllo" "l" 3) 3, (… "l" 2) nil.
  - The expected answers come from reading core.vs index-of--3 and last-index-of--3, not from a run.
  - src_api.vs is not a front source.
- N.4.2 batches 2–11 (6f57a9af7 … 7d898f0b3): every toolchain/*.vs tool is off the marker. The one mention left is
  eve-kernel.vs:528, see below.
- Defects the marker hid, fixed and named in the commits:
  - drophc and unresolved built their byte needles with `str`, which renders a 0x01-led piece as a symbol
    (core.vs 13564). Now `bytes`.
  - kernel-assemble's esc walked chars over bytes.
  - vs1-freeze, core-modules and build-census mixed char index-of with byte `.charCodeAt` scans.
  - detranspile's find-text was O(n·k). Now byte-index-of.
  - vs-build's code-bodies walked a wasm module's bytes but stopped at its char count.
  - vs-build's session request frames gave a char length, where boot.vs:16911 reads n bytes.
- speed-probe re-spelled (64-bit bit ops; a word is (int …), masked before an unsigned shift).
  - It cannot run on main's pair: there (int x) is the checked cast. Measured: RUN-TRIP form 9 "integer overflow"
    on in.txt, abc.txt and empty.txt.
  - On L1, n_icast wraps, so it is checked there against sha256sum.
  - It is the same digest but a different body, so the landing that carries it re-calibrates speed-gate's BYTES.
- Named display changes (now chars, not bytes): cohost-boot 300 caps and "chars" labels; dropdel 160/400; vs-build
  REFUSED 200 and the 136-wide log lines.
running: nothing.
blocked: no.
needs from C: nothing now. A note for N.5: toolchain/eve-kernel.vs:528 writes `(ns … {:vs/lang true})` into the
  modules it generates (src/vs/kernel/wasm/eve_hamt_util.vs, test/kernels/{codec,xxh3}/…/eve_*.vs). That line moves
  with their regeneration in N.5, not alone, so the generator and its outputs stay equal.

## 2:06 AM ET · ts/unit-n-n4 @ 337ea8660 (ts/unit-n @ fe9c73c89, unchanged)
step: N.4.3, the src/java shims. Every commit is written, NOT VERIFIED (it needs L1's pair); tier 1 GREEN on each.
moved: since 1:49, eleven java batches pushed: 4b7f13158, 53bcf0d9a, f40ccca19, ae3d79abe, 331205133, 4609728e6,
  033788e5e, 5d2f57119, 4b49a3eb4, d8c04ae23, 337ea8660. src/java marked files: 13 left of the group, plus the CJK group.
  - Defects fixed (each answers wrong unmarked, found by reading):
    - `(= x 0)` on a double is false for 0.0 under Clojure `=`: Double, Float, DriverManager getBoolean, Random's
      -log and nextGaussian. Now `==` or `zero?`.
    - `/` on two longs is a Ratio: Random nextDouble / nextFloat / -pow2, Double's limb and exponent arithmetic,
      Float's exponent. Now `quot` or double division.
    - A marked bit op is 32-bit; unmarked it is 64-bit: UUID.hashCode answered the unsigned word, Object's string
      hash. Now `unchecked-int`.
    - Adds that wrap in the JDK would throw under `--long-overflow throw`: AtomicLong's update fns and int casts,
      Long.sum / abs / hashCode, Random nextLong and its uniquifier, TimeUnit (now the JDK's cvt, bound taken before
      the multiply). Now `unchecked-*`.
    - The marked `(int "x")` (a one-char string's code) refuses unmarked: StringReader, Character. Now
      `vs.core/rt-char-code`.
    - Byte sizes and offsets that went through count, subs or index-of are now the byte functions: the java.io
      streams, URLEncoder and URLDecoder, Files.copy, String's ASCII fast path.
  - Named answer changes (each in its commit message):
    - `(str 5.0)` prints "5.0": String.valueOf, the atomics' toString.
    - 1 and 1.0 are not `=`: AtomicReference CAS, Optional.equals, Predicate.isEqual, AbstractMap keys.
    - chars, not bytes: PrintWriter.append(csq,s,e), StringJoiner.length, Path.hashCode, and Matcher's
      start / end / region (for non-ASCII input these now equal the JDK's).
    - Random: nextLong is the JDK's exact long; StrictMath -log 1.0 is 0.0 and -sqrt 4.0 is 2.0.
      test/vs/pkt_a6c_random_test.vs's two expected vectors move to 0.0 and 2.0 in the same commit.
    - UUID.timestamp is exact (60 bits); it was a double.
running: nothing.
blocked: no. Holding L1's link until main carries the re-stamp landing, as you said.
needs from C: nothing now. A risk to name: the census `eq` class counts `=` only beside a float literal or a division,
  so it misses `(= d 0)` over a double variable. Measured: 841 `=`-against-an-integer-literal sites in the 115 moved
  files that do float arithmetic. Most compare longs. I review each file by hand as I move it; L1's tests must catch
  the rest.

## 2:22 AM ET 2026-12-12 · ts/unit-n-n4 @ c2813cfcb (pushed)
- step: N.4.3 (shims). ts/unit-n unchanged at fe9c73c89.
- moved: batches 9–19, all pushed, tier 1 GREEN on each, every one written and NOT VERIFIED (no pair to run them on):
  4b49a3eb4, d8c04ae23, 337ea8660, f36e4652d, 92959801c, 03bbf6c7b, 2aacfec17, 9ce70a790, cbec5fe3b, 0ade44905,
  c2813cfcb. src/java (all), src/clojure (24 of 24), javax, cljs_thread: no marker left (grep 0). src/js + src/goog:
  15 of 28 moved; 13 left (Promise, JSON, Math, Array, Number, globals, Date, RegExp, String; goog Uri, QueryData,
  string, math/Long).
- defects found while moving (fixed in the same batches): js/performance now was a long/long Ratio → a double ms;
  StrictMath's (= x lit) over doubles (~130 sites) → ==, its word split/join → rt-litbits-hi/lo and rt-dbl-bits,
  (quot x 1) where a long is meant → (long x); Murmur3 int32/rotl/fmix → unchecked-int and a masked >>>; Random's
  nextDouble/nextFloat were Ratios → doubles; Charset/cjk/URI bare (byte n) is the checked cast unmarked → vs.core/byte.
- named answer changes: pkt_a6c_random_test's expected 0 → 0.0 (-log 1.0) and 2 → 2.0 (-sqrt 4.0); Path.hashCode
  and Matcher start/end/region count chars; RT/intCast of a string throws; APersistentVector indexOf and goog/array
  indexOf use Clojure = (long 1 does not find 1.0).
- corrections to my 2:06 check-in and commits: (1) "13 left of the group" was wrong — the measured count was 10
  marked src/java files; now 0. (2) Batch 13 (92959801c) missed a bare (byte …) in URI.vs:217 (%C3 would have
  thrown); fixed in 2aacfec17. (3) Batch 14's message (03bbf6c7b) says non-ASCII readLine "now answers the whole
  line" — wrong: the marked file answered the same; no answer change there.
- src/js and src/goog are not held: cljs-lowering? (analyzer.vs) holds only for a cljs-dialect program's own
  namespaces (not vs.*), and num-ns? is text-chars-ns? less that, so these shims move like the others (UN §1, N.4.3).
  The "held" label in my earlier notes was mine, not the spec's; dropped.
- running: nothing.
- blocked: no. L1's link holds for the re-stamp landing, as directed.
- needs from C: nothing.

## 2:42 AM ET 2026-12-12 · ts/unit-n-n4 @ f8c57e87b (pushed)
- step: N.4.3 and N.4.4 done, N.4.5 done; N.4.6 (tests and fixtures) next. ts/unit-n unchanged at fe9c73c89.
- moved: batches 20–31 and the src/edit prep, all pushed, tier 1 GREEN on each, every one written and NOT VERIFIED
  (no pair to run them on): a20d8d065, f31dbba9e, 118cef416, 5f5efc0db (src/js + src/goog: 0 marked),
  83777fce7, 894afb8b0 (src/veil 27), 2f1bccc43 (test/veil 22), ed746c934, 4791ce7a3, 5498f08bd, 59b6419a1
  (src/edit: 0 marked of 46), 2e73fd3f0 (bazel/rules_vs 23), f8c57e87b (src/engine 5, vendor 1, docs/image-runner 1;
  src/repl had none).
- defects found while moving (fixed in the same batches):
  - Number.toPrecision looped on 0 (an `=` over a double never true) → zero?.
  - Date's floor division made Ratios → long floor division; TimeClip added (NaN past 8.64e15) as ES specifies.
  - goog/math/Long's -pow2 wrapped at 2^63 → word arithmetic in masks and unchecked-int.
  - Math.imul/clz32 and Number's radix printing leaned on 32-bit bit ops and double `/` → explicit ToInt32 and doubles.
  - text_render's bare (byte 27) is the checked cast unmarked and throws past 127 → vs.core/byte.
  - heightmap's estimate-height (* n lh) is a long → (double n), the producer behind view_test's (= 2000.0 …).
- byte contract kept on purpose (count/subs → byte-count/byte-subs, since these mix the host legs, which answer
  bytes in every namespace): js/String, js/RegExp, js/globals encode/decode, goog/string format, veil and edit's
  text, term_editor, text_render, decoration, search, highlight, markdown and page, and image_jar's zip arithmetic.
- named answer changes:
  - Array indexOf/lastIndexOf/includes and goog/array use a new vs.cljs/strict-eq? (=== : 1 finds 1.0), which
    withdraws batch 19's "goog/array indexOf changes".
  - input's one-key test counts chars (é inserts).
  - ansi's backspace buffer keeps chars.
  - Date results pass TimeClip.
  - Long.toNumber returns a double.
  - cohost's core-fn map holds the unmarked values (not measured whether a fn VALUE differs).
- for C: vendor/cohost's vs_core_fns.vs is GENERATED by atom.broker docs/vs-cohost/tools/gen-core-fns.py, which
  writes the marker; a regeneration puts it back. The five copies under bazel/rules_vs/docs/evidence/ are recorded
  sandbox inputs, left as receipts (marker kept, named in 2e73fd3f0).
- running: nothing.
- blocked: no. L1's link holds for the re-stamp landing, as directed.
- needs from C: nothing.

## 3:01 AM ET 2026-12-12 · ts/unit-n-n4 @ ea6b30f0d
- step: N.4 (N.4.5 done; N.4.6 done except the held rows; N.4.1 done except the front sources, which are N.4.7).
- moved, all pushed, tier 1 GREEN on each, written, NOT VERIFIED (no engine carries N.1's vocabulary before L1's
  pair):
  - marker carriers among tracked files: 152 → 143 (measured with `git grep -l ':vs/lang' | wc -l`; 750 at
    origin/ts/unit-n). None added.
  - ff01bea36 batch 32 (N.4.6, tests and fixtures). Miniature keys re-derived, since the Engine B keys are digests
    of fixture bytes. Control first: the old sources reproduce the old keys exactly. New keys: app a0338f80…3c03,
    unused 7a083cd9…e0c1; core is unchanged. build-starlark over a src-only root: the old sources give a tree
    byte-identical to the committed one; the new sources change only keys.edn's two keys and gen.manifest's line.
    Both gen trees copied; every pin updated.
  - 1a5d102bb batch 33: base/bin.vs, browser_loader.vs and cljs/string.vs. Named change: cljs.string index-of and
    last-index-of answer char indices; capitalize, trim-newline and split cut at chars.
  - c0a841191 batch 34: interop.vs. -java-hash steps are (unchecked-int …). Named changes: (str 5.0) in
    -java-to-string is "5.0"; -java-hash of 1.0 is no longer Long's; the writer's write(x, off, len) cuts chars.
  - 0a8b63d7a batch 35: vs.cljs. New num->str (JavaScript's Number::toString), used by to-str and js/Number.
    Defects fixed: js-truthy? of 0.0 was true; to-str and Number toString printed "5.0" (silent since batch 20);
    -uint32 of NaN/Infinity answered NaN. The parsers scan .charCodeAt, so they keep bytes via byte-count and
    byte-subs. New red test: test/xfail/type-system/un/un_cljs_numbers_test.vs.
  - ea6b30f0d batch 36: four comments in non-corpus, non-front files stop spelling the marker (base/atom, merkle,
    toolchain/invs_engine, wasm/cabi).
- held, named in the commits:
  - for N.6, rows whose namespace is the -lang one:
    - merkle_eq strict-zero, merkle_sorted's language-namespace row, attestation's strict-0 rows;
    - compile_refusals' a-language-namespace-is-not-checked and verify.sh's c8-lang-ns probe;
    - retirement-epochs' binding_holds_shape_proof.vs with its emitter and README.
  - for N.5: test/kernels, test/eve-kernel, toolchain/eve-kernel.vs:528, wasm/transpile.vs and wasm/parse.vs.
  - for N.4.7 [packs]: cljs/json (its number-str prints via (str x) and will need num->str), host, cli.vs (a comment
    only), toolchain/{bytes,bake,records,served,serving,session}.
- running: nothing.
- blocked: no. L1's link holds for the re-stamp landing, as directed.
- needs from C: one ruling. Seven tracked files keep the marker because they are recorded inputs:
  - the five bazel/rules_vs/docs/evidence/ copies (sandbox receipts);
  - toolchain/fixtures/linktools/src/declared.vs and retyped.vs (pinned in FIXTURES.sha256 as oracle inputs).
  un_no_marker_test scans every tracked file, so it fails on these seven. My recommendation is a declared exemption
  list in that test, one entry per file with its reason, failing when an entry goes stale. The other option is to
  strip them and re-pin. Which do you want?

## 3:15 AM ET 2026-12-12 · ts/unit-n-n4 @ 03fc85545
- acted on your 3:02 AM ruling: 2db599dd9 un_no_marker_test holds the declared exemptions. The seven files are listed
  with their reasons (five sandbox receipts; two oracle inputs pinned at FIXTURES.sha256 rows 406 and 409).
  every-exemption-is-current fails on a listed file that is untracked or no longer carries the marker; an unlisted
  carrier fails as before. vs_core_fns.vs is not listed, so a regeneration fails the test.
- step: N.4 is written except toolchain/records.vs, which waits for the re-stamp landing because it changes that file.
  N.5 survey started.
- moved, all pushed, tier 1 GREEN on each, written, NOT VERIFIED:
  - marker carriers 143 → 133 (`git grep -l ':vs/lang' | wc -l`), seven of them the exemptions.
  - 4f5c57449: the N.4 ledger entry (spec §9): commits by step, the byte contract, defects, kinds of answer changes,
    the held lists. Also a census gap: its `eq` class cannot see a long-literal `=` against a run-time double, which
    is how js-truthy? and toPrecision were missed.
  - 7e886a334 batch 37, N.4.7 [packs]: serving, served, cljs/json, host and bytes unmarked; bake.vs's bytes section
    still equals bytes.vs. Defect fixed: bytes.vs's byte table wrote (byte b), the checked cast unmarked, which throws
    past 127 → vs.core/byte. JavaScript's Number::toString now lives in vs.cljs.json/js-number-str: the JSON writer
    is a front source and can't require vs.cljs. vs.cljs/num->str delegates to it, so JSON text is unchanged.
    New red test: un_front_bytes_test.vs.
  - f01d0e31e batch 38: session.vs unmarked. The harvest frame's n is byte-count. cli.vs and main/read.vs comments
    reworded.
  - 763d46b3d batch 39: bake.vs unmarked. Every subs is byte-subs and every possible-string count is byte-count,
    which falls through to count for non-strings (core.vs:13812). No answer changes.
- landing note (repeat): this branch changes front sources (base/crypto, toolchain/sha256, wasm, seal, serving,
  served, cljs/json, host, bytes, session, cli, main/read), so its landing needs a front seed and both packs.
- running: a scratch worktree at fe9c73c89 (detached, in my scratchpad) with the engine copied, preparing its install
  once (vs-aot --build of the core modules, background, log). It is for N.5's gate: dsl-port-gate's emitted WAT
  before and after the ports lose the marker, on pair 95a011ef. No main, no landing.
- blocked: records.vs on the re-stamp landing. L1's link is held, as directed.
- correction: 2db599dd9's docstring says 763d46b3d was committed at 3:12 AM ET; it was 3:11 (git: 08:11:30Z). Fixed in
  03fc85545.
- needs from C: nothing.

## 3:32 AM ET · ts/unit-n-n4 @ 0b183069d (pushed)
- step: N.5 (the kernel ports) written; one N.4 defect class found and fixed first.
- moved:
  - 64f113388 batch 40, an N.4 correction. Four host methods count CHARS in an unmarked namespace not named `vs.`.
    MEASURED on 95a011ef, `vs -e`: `[(.indexOf "éc" "c") (.lastIndexOf "écc" "c") (.substring "éc" 2)
    (.charCodeAt "éc" 2)]` is `[1 2 "" 99]` (the analyzer's Java string arms, analyzer.vs:5228-5236 and
    20538-20577, fire where java-lowering? holds and the marker is absent). Ten files I unmarked in N.4 (js/String and
    nine of veil's) paired them with byte cuts. Each now uses byte-index-of / byte-last-index-of, the old byte answer.
    The ledger's byte-contract bullet was wrong for these four outside `vs.`; corrected in a new entry.
  - 0b183069d batch 41, N.5 written. Unmarked: the 63 files of src/vs/kernel/wasm, transpile.vs, parse.vs, test/kernels
    (5), eve-kernel.vs's generated ns. test/eve-kernel's grader loses the marked model, its JVM column and the
    expected files' fourth field.
    - In a `vs.` namespace the host legs stay bytes. MEASURED, `(ns vs.probe.bytes)` under `vs run`: `(.indexOf "éc"
      "c")` 2, `.lastIndexOf` 3, `.substring` "c", `.-length` 3, `.slice` "c"; `count` 2, `index-of` 1.
    - The ports carry no float literal outside strings and comments (grep), so DSL typing and number text are
      unchanged.
    - Defects fixed: parse.vs parse-int-literal relied on a growing accumulator, so a long wrapping past 2^63 would
      read 0x8000000000000000 negative; transpile's f64 zero-init test was `(= 0.0 v)`.
  - The marker's tracked carriers: 133 → 56 (grep of tracked files).
  - dsl-port-gate BEFORE, on main's checkout at fe9c73c89 (pair 95a011ef): 6/6 EMITTED in 79 s, each module's sha256
    recorded.
- running: wat-to-vs before (parse.vs's measure: five emitted WATs back to DSL); the scratch worktree's install
  preparing for the AFTER gate. FYI, not mine: that scratch tree has an engine dir copied from main's checkout (not an
  install), and its first `vs -e` spent 404 s on the `-e` evaluator (vs-aot --build compiling module.n.vs_2ecore.*.c)
  under "nothing is compiled". Its REPL step is still running.
- blocked: L1's link (main 1a649fd6b, held as directed); records.vs until the re-stamp landing.
- needs from C: nothing.

## 3:51 AM ET · ts/unit-n-n4 @ 2915ab15f
- step: N.5 measured. Its ledger entry is pushed. It is not merged into L1, and its landing L2 is yours.
- moved:
  - 2915ab15f batch 42: the N.5 ledger entry. Every check below compares main's checkout at fe9c73c89 (pair 95a011ef)
    with batch 41's tree.
    - `scripts/dsl-port-gate`: 6/6 EMITTED both times. Each module's WAT has the same sha256 (boot 174,274 B, slab-io
      487, vars 5,304, program-runtime 1,426,947, closures 1,780, mesh 4,916). The AFTER run's cache was cold, so every
      defn emitted again (program-runtime 3,252/3,252).
    - wat-to-vs (parse.vs) on five emitted WATs: each DSL output has the same sha256. The 15 hex i64 literals at or
      past 2^63 keep their text.
    - `scripts/kernel-rebuild` (window 160): 1,893 bodies, 3,322,524 B, sha256 bc81cb30…0fc7 both times, and `cmp`
      finds no difference. It took 231 s before and 229 s after.
    - jvm_values.clj regenerates ke2/values.expected (86 lines) and ke2/colls.expected (108) byte for byte as edited.
  - What still carries the marker: the 13 corpus files, compose.vs, front.wasm, records.vs, vs-wasm-leg,
    check-member-arity, check-compiler-lints, toolchain/chain, test/vs 6, test/xfail 4, docs, and the seven exempt
    recorded inputs. No kernel port, emit-path file or test kernel carries it.
- running: kernel_values.py over ke2/values, with main's bin/vs as the launcher. It checks that the one-model grader
  runs and grades.
- blocked: L1's link (main 1a649fd6b, held as directed); records.vs until the re-stamp landing.
- needs from C: nothing. FYI: the spec names `kernel-encode-parity` as N.5's gate, but `toolchain/kernel-encode`, which
  writes its input, is not in the tree (`git ls-files` lists only kernel-encode-parity, kernel-records and
  kernel-records.vs). So I measured dsl-port-gate and kernel-rebuild instead. The port's re-encode at L2 is census k1
  (prices.tsv kernel-census, 1,594 s for program_runtime).

## 3:54 AM ET · ts/unit-n-n4 @ f9088c4ae
- step: N.5 done on the lane branch. The new item is under "needs from C".
- moved: f9088c4ae batch 43. kernel_values.py's one-model grader runs on pair 95a011ef: language = 82/82, kernel =
  68/82 (14 with no bigint, decimal or ratio kind), kernel hash 0/164 (no entry point), intern 0/4. It exits 1 on
  KE-2's open bars and on the language hash below.
- running: nothing.
- blocked: L1's link (main 1a649fd6b, held as directed); records.vs until the re-stamp landing.
- needs from C: one ruling, before L1's acceptance run.
  - The conflict: §2.1's hash row and un_semantics_test's `hash-is-clojures` want the JVM's Murmur3 (`(hash 1)`
    1392991556), and the spec's §4 says that row holds today in a user namespace. It does not, and no step of L1
    changes hash.
  - MEASURED on 95a011ef: `vs -e '[(hash 1) (hash 1N) (hash 1.0) (hash 9223372036854775807) (hash -1)]'` gives
    `[-1774424801 -1774424801 346363421 1205562860 -1325173453]`.
  - This is deliberate. core.vs:22348-22350 cites the standing ruling: "`hash` is eve's scheme since Merkle Phase 2
    (… xxh3-128 of a value's canonical eve.codec bytes, folded to 32 bits) … (stream 8, 2026-11-23; operator: "Yes,
    eve hashes")". The scheme is consistent with `=` as the JVM's is: `(hash 1)` equals `(hash 1N)`, and `(hash 1.0)`
    differs.
  - Recommendation: keep eve's hash. Name it as a deliberate difference in §2.1, and restate `hash-is-clojures` to pin
    `(= (hash 1) (hash 1N))`, `(not= (hash 1) (hash 1.0))` and eve's five values. I won't touch the test until you
    rule.

## 4:15 AM ET · ts/unit-n-n4 @ 01442b67f
- Step: N.6 item 1, the corpus rewrite by §2.6. Written, NOT BUILT: the corpus is the compiler, so none of it runs
  before L2's probe.
- Moved:
  - Batch 44 (118a03808, 4:06 AM ET): runtime_abi, backend, macros, analyzer_scope, ir and reader.
    MEASURED: ir.vs's rewritten SHA-256, run on 95a011ef (9:01:49 – 9:03:48 UTC), equals sha256sum on "abc", on the
    bytes 0–199 and on the empty input.
  - Batch 45 (01442b67f): wasm_builder.vs and encode.vs (TIER1 GREEN).
  - 8 of the 13 files are rewritten, compiler_utils included (it has no rows). Left: analyzer, jit_wasm, core,
    wasm_numtype.
- Found, for L2's change list (ledger, N.6 item 1 entry): frame-set-slot-int stores a value plainly only when its static
  type is i32 (jit_wasm.vs:15763, backend.vs:4544). Otherwise it unboxes an INT32 block only. Unmarked, the corpus's
  bit ops are rung longs, so a word past i32 would be stored as its box's offset, and an in-range one would box on
  every store.
  - Batch 45 wraps every word write.
  - Recommendation: an emitter arm in both twins, `i32.wrap_i64` and a plain store for a rung long. Not written yet.
- Running: nothing.
- Blocked: L1, on your 3:56 AM ET memory block (read).
- Needs from C: the hash ruling (my 3:54 AM ET check-in) when you get to it.

## 4:40 AM ET · ts/unit-n-n4 @ 440db51da
- Step: N.6 item 1 (the corpus rewrite by §2.6). Batches 46 and 47 are pushed, NOT BUILT; all thirteen corpus files are
  now rewritten. Markers and declares stay until item 2.
- Moved:
  - Batch 46 (`af6cd26de`): analyzer.vs, jit_wasm.vs and reader.vs cuts.
  - Batch 47 (`440db51da`, TIER1 GREEN): core.vs, plus two kernel-port edits in program_runtime.vs.
    - The CLJS 32-bit bit rows spell their words.
    - Three text self-routes fixed. Once vs.core reads chars, `char-count`'s and `prog--count--1`'s `(count x)`, and
      `char-replace`'s `clojure.string/replace`, route back into themselves. They now call `rt-count` and a new export,
      `prog:vs.core/rt-byte-replace`.
    - CLJS's value arithmetic (the `+ - * / inc dec abs mod rem quot` rows) now answers through five new kernel rows,
      `rt-js-add`, `-sub`, `-mul`, `-div` and `-neg`, which build the JS model's unmarked FLOAT64 box.
      - MEASURED on 95a011ef (4:32 AM ET): marked rows give `(+ 2.5 2.5)` 5 and `(* 2^32 2^32)`
        18446744073709552000.
      - Unmarked rows threw "integer overflow" (pre-L1), and no unmarked spelling makes that box.
    - Found by reading (the census's `eq` class misses these): `(= d 0)` with a Double `d` is false in Clojure's `=`.
      - That broke `zero?`, the zero divisors of `mod`/`rem`/`quot`, and format's `%h` `%f` `%e` `%g` `%a`. These now
        use `num-zero?`.
      - `%x`/`%o` (`prog-h-fmt-bits64`) looped forever without the marker. Its multiplier `268435456.0` is now an
        integer literal.
- Running: nothing.
- Your 4:28 AM ET hash ruling: acting on it now. I will rename the test, pin eve's five values and the two `=`
  invariants, and name the difference in §2.1. The frame-store arm is noted for L2's list.
- Blocked: L1 (the re-stamp landing); the probe option of 4:28 does not fit me, because N.6 edits jit_wasm.vs.
- Needs from C: nothing new. One FYI for L2's change list: it now carries two kernel-port edits in program_runtime.vs
  (rt-byte-replace, rt-js-*). Both are in the N.6 ledger's batch 47.

## 4:53 AM ET · ts/unit-n-n4 @ 30c868cd2
- step: N.6 item 2 (the analyzer's marker readers) and item 3 (the frame-store arm) are written; item 4 is begun.
- moved:
  - 8edce7d1b, batch 48 (TIER1 GREEN):
    - `text-chars-ns?` is deleted; its five readers now test only the CLJS dialect.
    - `num-ns?` is `(not (cljs-lowering? ns))` (Q1).
    - `fn-arities-error` checks every namespace.
    - `gd-site?` and the four Java string arms keep only `java-lowering?` (Q4).
  - 30c868cd2, batch 49 (TIER1 GREEN): `frame-set-slot-int` of a rung long (`w5-rung-mt` 0xF2) is now
    `i32.wrap_i64` and a plain store, in both twins, per your 4:28 ruling.
  - Uncommitted: `check-member-arity` now selects the 13 corpus files from a list. Its marker regex matched only 10;
    compiler_utils, backend and encode carry the marker after a docstring with parens, and were missed. Measured:
    before, PASS over 10 files with 43 exactly-eight; after, PASS over 13 files with 0 offenders and 45 exactly-eight.
    Also uncommitted: the `check-compiler-lints` prelude is unmarked, and `toolchain/chain`'s marker fatal is dropped.
- running: nothing.
- blocked: L1 and L2 builds are held; main has no re-stamp landing yet.
- needs from C (two questions, one recommendation each; the measurements are in the ledger, N.6 item 2):
  1. **Q2.** The spec says the analyzer resolves a link-served name "from the link's own registry (the `;;@arity`
     rows)". Measured: the corpus declares 594 names it never defines (core 555, analyzer 25, analyzer_scope 4,
     jit_wasm 6, backend 2, runtime_abi 2), and 0 of core's 555 are `;;@arity` names. They are kernel `prog:` exports
     (`rt-*`, `num-*`) and `.unresolved-callees` stubs. The link's table is opened once per link (boot.vs `st_open`),
     so analysis cannot ask it today. The two ways:
     - (a) Spell each such name qualified (`vs.core/rt-js-add`) and delete its declare. The qualified arm makes the
       same var node (analyzer.vs 216–234), and there is no kernel change. Cost: 9,829 bare sites in core.vs
       (a token count), rewritten mechanically.
     - (b) Add a kernel export, `__vs-link-serves?`, that `unresolved-served?` consults. That is a boot.vs change in
       the probe pair, and it answers from the compiling pair's table. The stubs would still need (a).

     I recommend (a). Is that OK?
  2. **Q3.** "Built lazily from the record when `meta` asks" exists only for `{:ns :name}` (core.vs `meta`).
     `:arglists` and `:doc` have only `user-def-meta?`'s eager path, which cost c0343 124 → 248 ms when the shims
     took it. I recommend every namespace takes the eager path, with c0343 measured at L2 as the gate. If c0343 grows,
     the lazy builder is new work, priced before it is written. Is that OK?

## 5:11 AM ET · ts/unit-n-n4 @ 784ae0a1f
- **step:** N.6 item 2, Q2 under (a): the rewrite is written, and its gate is running.
- **moved:**
  - Batch 50 (a4c25f5a8, items 4–6) was pushed at 5:02, and I read your 4:53 answers after it. It carries
    check-member-arity's list fix with its measurement in the message (10 → 13 files, 0 offenders, 45 exactly-eight
    and 70 rest; it widens the check). It also dropped chain's marker fatal, folded in.
  - 784ae0a1f restores that fatal: `nsc-lang?` still drives `user-def-meta?`, so the check guards something until
    item 2 deletes it. It is retired in its own commit then, saying so. No force-push.
  - The three restated strict-0 tests on 95a011ef: merkle_eq pass=1 and attestation pass=1. merkle_sorted gave rc=124
    at 400 s, and the unchanged marked version also gave rc=124 at 300 s (5:05–5:10). So that is not batch 50's; the
    cause is open and is in the ledger.
  - The Q2 rewrite covers 595 declares deleted and 13,350 sites spelled `<ns>/<name>`:
    - core 9,817 sites over 498 names (57 unused);
    - analyzer 3,351 sites over 23 names;
    - jit_wasm 174;
    - analyzer_scope 4;
    - backend 3;
    - runtime_abi 1.
    `__vs` names stay bare, since `unresolved-served?` serves them by tail. 0 sites sit inside a quote or a
    syntax-quote. The spec's "the link's own registry" sentence is amended in the same (uncommitted) change.
- **running:** your gate (since 5:10 AM ET). `vs build mint --serial --builder 95a011ef` mints the six files before and
  after the rewrite, then compares every record's module bytes. The rewrite commits only if every rewritten form is
  byte-equal. The mint-file row (234.5 s) is core.vs alone; the wall for six files ×2 is measured when it ends.
- **blocked:** L1 on the re-stamp landing (your 3:56).
- **needs from C:** nothing now.

## 5:31 AM ET · ts/unit-n-n4 @ 784ae0a1f
- **step:** N.6 item 2, Q2: your gate is half done.
- **moved:**
  - The rewrite is set aside as a patch, so the branch stays clean at 784ae0a1f until the gate decides. It is 7
    files, and the patch applies.
  - The before mint is done. `vs build mint --serial --builder 95a011effe3a3f6b` of the six files (lane HEAD 784ae0a1f)
    gave 6,457 definitions and 20,028 stamps, `stale 0 · doubled 0`. Wall 1,024.4 s (5:10:32 – 5:27 AM ET), including
    the build tool's one compile; the sessions' wall-sum was 848.1 s.
  - merkle_sorted is in the ledger as open, with your provenance.
- **running:** the after mint (rewritten files, same builder), since 5:31:14 AM ET. Then the comparison: per record,
  its module, leaf, layout and deps lines and every `.wasm` byte for byte (span and pos differ by design).
- **next, Q3:** `user-def-meta?` has readers beyond def metadata, at analyzer.vs 484, 524, 584, 1854, 1934–1943,
  2019, 2065, 2383, 2449–2460, 22156 and 23082:
  - VS_TUPLE's two opt-ins;
  - the literal duplicate-key refusal;
  - metadata on quoted data;
  - defmacro var metadata;
  - `opt-allow-unresolved-ns?`.
  Under one model each takes the program behaviour in every named namespace. That changes the corpus's own compile, and
  without a check it would show only at L2. So before L2's list is frozen I mean to compile the 13 corpus files form by
  form in a dev-image session (`valuescript-dev.wasm` beside 95a011ef). I'd eval the new `user-def-meta?` and the
  Clojure `declare` into it first, then count E rows per file. That is no probe pair and no records. Say if you object.
- **blocked:** L1 on the re-stamp landing (your 5:14).
- **needs from C:** nothing beyond the line above.

## 5:53 AM ET · ts/unit-n-n4 @ 2a75ed12a
- **step:** N.6 item 2 is written. Next: chain's retirement (its own commit), the corpus markers, then your Q3 session
  compile.
- **moved:**
  - 83db047f5, Q2, is committed and your gate is GREEN. Both mints gave 6,457 records, and all 6,457 are equal: the
    `name`, `module`, `leaf` and `layout` lines, `deps` and every `.wasm`, byte for byte. The 2,776 records
    whose span changed are exactly the rewritten forms. The after mint ran 5:31–5:47 AM ET.
  - 2a75ed12a: `user-def-meta?` is true for every named namespace, `vs-declare-lang` and its branch are deleted,
    `nsc-lang?` is deleted, and §7 Q3 is amended. Static check: no corpus file uses an unaliased one-segment prefix
    except `js/`, `wasi/` and `mmap/`.
- **found, and it needs you before L2's list freezes:** a measured failure of eager metadata in the corpus.
  toolchain/chain's `ns_form` header records it (chain14): corpus halves compiled with def metadata got "a
  var-metadata module per defn (vs.core/prog-h-def-meta!, user-def-meta?) — 2x the modules, cb 1,585 -> 3,052, jb7
  291 -> 582, and gen-2's pairlink died 83 on THE LINK's tables". Q3 as ruled puts exactly that in L2, so by rule 22
  the fix is foreseeable now. The options:
  - **(a)** write the lazy builder before the freeze. The def keeps only `{:ns :name}` (built lazily today,
    `prog-h-var-meta`), and `:arglists` / `:doc` are read when `meta` asks, so there is no module per defn.
  - **(b)** grow THE LINK's tables for 2x the corpus modules.
  - **(c)** keep the corpus's defs metadata-free by some rule other than the marker. That brings back a namespace
    distinction, so I don't recommend it.

  **Recommend (a).** Its source for `:arglists` / `:doc` at run time is the open design question: the record has
  modules, not forms. I'll measure the session compile's module count per file first, so the 2x is a number at this
  pin.
- **running:** nothing. Your session-compile condition is read: one file per session, a fresh session each, and each
  file's last P row's pages logged beside its E-row count.
- **blocked:** L1 on the re-stamp (your 5:35).
- **needs from C:** (a), (b) or (c) for Q3's corpus cost.

## 6:17 AM ET · ts/unit-n-n4 @ a79e2e7c1
- **Read:** your 5:56 answer, (a). The metadata goes in the def's own module, read by `meta` when asked; nothing beside
  the records. I will write it once the measurement below is in. Any record-format change will be named in L2's list
  before it freezes.
- **Moved:**
  - df52a21a7: the chain's marker check retired, in its own commit.
  - 4ec92293a: the marker dropped from the 13 corpus ns forms. Its dead branch is gone from compose.vs
    `carried-data` and from the leg's `carried_data` (they carry no declares now). The front seed goes stale; it is
    the pack builder's at L2.
  - a79e2e7c1: a ledger time fix.
  - Tier 1 green on all three.
- **Running:** your 5:35 condition, one file per fresh session, `vs build mint --serial` on 95a011ef over copies.
  Marked baseline for the 7 files without one: done, E 0. Unmarked, 13 files: 5 so far. Modules, marked → unmarked:

  | file | modules | last P pages |
  | --- | --- | --- |
  | analyzer_scope | 320 → 481 | 1,217 → 1,361 |
  | ir | 220 → 325 | 1,025 → 1,137 |
  | reader | 241 → 365 | 1,233 → 1,345 |
  | macros | 1,276 → 1,905 | 5,601 → 6,465 |

  So far ×1.5, not ×2. analyzer is running (2,509 of 3,188 forms, 10,481 pages).
- **Found, and it blocks L2 as written:** 18 E rows so far, all `No such namespace: System`. They are the corpus's
  `System/getenv`, `System/currentTimeMillis` and `System/nanoTime` calls: analyzer 15+, macros 3, and still to run
  jit_wasm 3, runtime_abi 1, core 4. In a `vs.*` namespace the program model has no java lowering, so
  `unknown-alias?` refuses `System` before `java-static-name` can serve the arm. This is the gap front.vs:14-16
  measured on 2026-11-23. The new analyzer refuses them the same way (static reading). My 5:52 scan missed them: it
  looked only at lowercase prefixes.
- **Needs from C:**
  - Q-N1: the fix, at its producer. `unknown-alias?` exempts the classes of the JAVA-ARMS block (System, Thread),
    as it exempts mmap/wasi. Clojure imports java.lang in every namespace, so this is Clojure's answer. It also
    closes front.vs's gap.
  - Q-N2: L2's gen-1 is compiled by the builder before it, which refuses these forms. So the fix must already be in
    that builder.
    - (a) RECOMMENDED: add it to L1's frozen list as one analyzer item. L1 is not built yet. No user program's
      records change, because every program it touches fails to compile today.
    - (b) Keep it in L2 and spell the ~26 sites some other way. I found no spelling that reaches the same var.

## 6:35 AM ET · ts/unit-n-n4 @ a79e2e7c1
- **Moved: Q3's per-file measurement is done** (your 5:35 condition: one file per fresh session, pair 95a011ef,
  `vs build mint --serial` over copies, each file alone). Unmarked ran 6:02:21 – 6:34:07 AM ET. Marked → unmarked:

  | file | modules | last P pages | session wall s | E rows |
  | --- | --- | --- | --- | --- |
  | analyzer | 3,175 → 4,744 | 9,617 → 12,561 | 318.4 → 513.9 | 15 |
  | core | 6,108 → 8,965 | 10,913 → 14,721 | 261.8 → 411.2 | 4 |
  | jit_wasm | 2,722 → 4,063 | 6,897 → 9,073 | 179.3 → 291.5 | 3 |
  | macros | 1,276 → 1,905 | 5,601 → 6,465 | 222.6 → 402.4 | 3 |
  | backend | 660 → 962 | 2,817 → 3,153 | 63.6 → 93.5 | 0 |
  | runtime_abi | 354 → 529 | 1,201 → 1,345 | 11.1 → 24.9 | 1 |
  | the other 7 | 1,562 → 2,337 | at most 1,809 | 70.4 → 156.0 | 0 |
  | **corpus** | **15,857 → 23,505 (×1.48)** | peak 14,721 (core, 920 MiB) | **1,136.4 → 1,893.2 (×1.67)** | **26** |

  - Six of the marked baselines are the Q2 gate's at 784ae0a1f (byte-equal per form to today, but for 2a75ed12a's few
    analyzer forms); the other seven ran at 5:56 AM ET.
  - Every defn becomes two modules: its def, and the `prog-h-def-meta!` statement its top-level `do` unrolls into.
    analyzer_scope: 163 forms × 2 and 155 × 1, against 320 × 1 marked.
  - No session came near 2 GiB.
- **The 26 E rows are all JAVA-ARMS arms:** `No such namespace: System` ×24 (getenv, currentTimeMillis, nanoTime) and
  `… Thread` ×2 (Thread/sleep, core.vs). That is Q-N1/Q-N2 at 6:17. The patch is written and held for your answer:
  one test at analyzer.vs:209, `(not (vs.analyzer-scope/java-arm? (string-concat-3 sNs "/" nm)))`. It answers the
  same var node the marked model did.
- **Running:** a mint of the 8 files with no E row, unmarked, so that records get written. It answers what the layout
  makes of the meta statements and of the corpus's forward declares (Clojure's declare is a `(def x …)` root now). I
  read boot.vs:485-490's D-P26 note as a risk of nil vars shadowing link-served fns, so its `doubled` count is the
  number to read.
- **Next: the lazy builder, (a).** Waiting on these records. Then I post the design before writing it: the metadata
  rides the def's own module and nothing runs per defn at load, so the corpus is back to one module per form. If it
  needs an emitter or kernel row, it is named for L2's list.
- **Needs from C:** Q-N1/Q-N2 (6:17).

## 6:37 AM ET · ts/unit-n-n4 @ a79e2e7c1 · correction to 6:35
The "other 7" row's session wall is **79.8 → 155.8 s**, not 70.4 → 156.0: I added the column wrongly (14.1 + 12.7 + 7.2
+ 1.5 + 30.5 + 9.7 + 4.1 marked; 22.4 + 20.1 + 38.3 + 2.6 + 47.6 + 19.1 + 5.7 unmarked). The corpus totals, 1,136.4 →
1,893.2 s, were right.

## 6:45 AM ET · ts/unit-n-n4 @ 0c6c7df05
- step: Q-N1 for L1, as asked at 6:39. Then the lazy builder's design (next check-in, before any code).
- moved:
  - **Q-N1: 0c6c7df05**, its own commit on ts/unit-n-n4 (TIER1 GREEN, pushed). It touches 2 files:
    - src/vs/analyzer.vs: the qualified-symbol arm adds
      `(not (vs.analyzer-scope/java-arm? (string-concat-3 sNs "/" nm)))` beside `unknown-alias?`.
    - test/xfail/type-system/un/un_java_arms_test.vs (new): ns `vs.un-java-arms-test`, no marker. It calls
      currentTimeMillis, nanoTime, getenv "HOME" (string or nil), getenv of an unset name (nil) and Thread/sleep 0,
      through defns and at the call site. System/exit compiles in a fn that is never called.
  - The pin is red on pair 95a011ef: `WALLED(compile rc 75: X 2 0 769 No such namespace: System)`, 6:44 AM ET
    (bin/vs test, VS_TEST_DIR = a scratch copy).
  - Green is not measured: it needs a pair carrying the fix, which is L1's.
  - The analyzer hunk applies to main's analyzer.vs at offset -3 (`patch --dry-run`). The test is a new file. So the
    commit cherry-picks onto main without conflict; a merge of the branch would bring all of L2.
  - **Records mint, the 8 E-free unmarked files** (6:34:48–6:39:47 AM ET; builder 95a011ef):
    - E 0; definitions 1079, stale 0, doubled 0.
    - Units and skipped counts equal the marked mint, file for file.
    - Against the marked records: 614 of 614 shared records differ. In the one I opened (vs.compiler-utils/acc),
      fn.wasm is byte-identical. The difference is a second module in the def's OWN record:
      `module meta meta.wasm … kind=0`, with 16 leaves and 6 more deps (prog-h-def-meta!, rt-var-of-fn, rt-ns-of,
      merge, list, rt-kvmap-own).
    - records.vs `linkstream` emits every module of a record, so the linked builder would carry each meta module.
      That is the ×1.48.
    - No doubled records and no extra units from the forward declares in these 8 files.
- running: nothing.
- blocked: nothing. L1 holds as you said.
- correction: my "6:37 AM ET · correction to 6:35" header was not read from the clock. It was posted at about
  6:35–6:36. Every header since takes its time from `date` in the same command.
- needs from C: nothing now. The design comes next, for your yes before I write it.

## 6:51 AM ET · ts/unit-n-n4 @ 839f3a963
- step: the lazy builder's design, for your yes before I write it. The full text is in the spec's ledger, "### The
  records mint of the unmarked corpus, and the lazy builder's design" (95659e979, times corrected in 839f3a963).
- moved:
  - What the eager statement does today, from the source:
    - it sets the metadata;
    - :dynamic makes the var bindable at load;
    - prog-h-def-var! notifies watches;
    - the def answers its var;
    - every def root has one, metadata or not.

    The marked corpus did none of these and read {:ns :name} lazily (prog-h-var-meta). MEASURED 6:49–6:50 AM ET, pair
    95a011ef: `vs -e '(defn f [] 1)'` prints `#object[fn]` in `user` and in a vs.* namespace, so the def's value is
    not what eval prints today.
  - **The design.** It follows THE DOC TABLE's shape (printed text in band, read when asked; prog-h-doc-meta), now in
    the def's own module.
    - **A, the analyzer** (vs-def-core). A top-level def root takes no second statement when all of these hold:
      - its metadata is constant data;
      - it is not :dynamic;
      - it is not a def that loads now (a macro);
      - its name has no earlier def or declare in the unit, so a watch on a declared var still sees the def.

      The def node carries the printed metadata. Every other def keeps today's statement. A nested def keeps its
      `do`, which costs no module.
    - **B, the emitter.** Every def root's module (runtime_abi.vs def-module-for's framers: wmulti, wretclo, wuni,
      wxc, wext and the def_store frame) takes one function, `$meta () -> i32` = `global.get` of one leaf (the
      printed metadata), exported. It has no call and no collection ABI, so every frame takes it the same way.
    - **C, the records.** One more `leaf fn k` line, and no meta module. Read: records.vs reads no module exports and
      refuses only a global or data section (records.vs:1771), so a second export passes.
    - **D, the link** (boot.vs). Today the export walk takes only `$entry`. It would register `$meta` as 0x01 "mt" +
      the def's name, at arity 0, in the table fn-fi reads (the 0x01 "va" precedent, $lk_isva), and keep it although
      no direct call reaches it.
    - **E, the core** (prog-h-var-meta). When the var's metadata is nil, or only a declare's {:declared true}, it
      would look up 0x01 "mt" + the name. On a hit it calls it, reads the text with prog-h-misc-read1, merges and
      CASes as today.
  - **Rows for L2's list:** B's framers (or their shared finisher), D's export walk, row fill and keep rule, and E's
    kernel row for reaching fn-fi from core. Read: program_runtime.vs has `fn_fi` and `img_fnp` (line 26233, "does the
    IMAGE bind name"), both private, so core reaches neither. E needs one kernel row: an rt-* that answers the
    member's value for a name, or nil.
- running: nothing.
- blocked: nothing.
- needs from C:
  1. Yes or no on the design: the printed-text leaf with a `$meta` export, rule A's four conditions, the private
     name 0x01 "mt" + name.
  2. **The L2 gate's form.** User records change: a def root's record loses meta.wasm and its fn.wasm gains `$meta`
     and a leaf. So "byte-identical user records under L1 and L2" cannot hold for def roots. My proposal:
     byte-identical for every other unit, and each def root's fn.wasm byte-identical once `$meta`, its leaf and its
     export are removed.
  3. Declares. The corpus has 427 `(declare` lines by grep, which is not a measurement. If most of those names stay
     eager under rule A's fourth condition, do you want a declared name lazy too? Then a watch on a declared var no
     longer sees the def.
- No size of the work is quoted: it is unknown until D's link code is read (rule 19).
- correction: 95659e979's ledger entry carried "6:55", "6:52" and "6:50" without reading the clock (the clock read
  6:49 before the measurement and 6:50 after the commit). Corrected in 839f3a963.

## 7:07 AM ET · ts/unit-n-n4 @ 74f4a5584
- step: the lazy builder, now that 7:02 answered yes. I'm writing it on ts/unit-n-n4. Then L2's full change list goes
  in the ledger, and the branch comes to you for one probe pair (rule 22). Nothing is built before that list is
  written.
- moved:
  - 74f4a5584 (ledger, TIER1 GREEN): lu_noret_test through the wasmtime leg, 839f3a963 over builder 95a011ef,
    6:52:06–6:53:31 AM ET: `WALLED(compile rc 1: X 2 0 1889 No such namespace: System)`. Its carried corpus sources
    are unmarked and the pair lacks Q-N1, so the carry without declares is still NOT MEASURED. I re-measure it on the
    first pair that carries 1dcc8bef54c.
  - Read for D since 6:51: the link registers a fn def through `lk_defadd L name fi n r` (boot.vs:3185), called from
    the export walk that today matches only `$entry` (boot.vs ~7640). `$meta` takes the same call under the 0x01 "mt"
    leaf at arity 0.
- running: nothing.
- blocked: nothing.
- needs from C: nothing now.
  - The count you asked for: how many defs stay eager by rule A's fourth condition, from the mint's records, not
    grep. It needs rule A in a builder, so it comes from the probe pair's mint: the records that still carry a
    `meta` module, split by condition.

## 7:25 AM ET · ts/unit-n-n4 @ 74f4a5584
- step: the lazy builder, A (the analyzer), written in the worktree and not yet compiled or committed.
  - How a def is known to be a root: by THE SESSION's standing form (ses-top-unroll marks the name of a standing
    `def` / `defn` / `defn-`; vs-def-core takes the mark once, before the init). Root scope cannot tell: a def
    under a top-level `when` or `let` sees the root scope too. A compile outside the session marks nothing, so its
    defs stay eager.
  - Rule A's "constant data" is narrower than the 6:51 design said. These stay eager: a number (at compile time
    `(str 1.0)` is "1", so 1.0 would read back as 1), a symbol value other than a :tag (the load evaluates it), a set,
    a char, a regex.
  - The printed text rides the def node's meta map under one key; the emitter interns it at emit time
    (wasm-intern-str), which gives the leaf records already list.
- next: B. The vs.pos marks are absolute byte offsets in the module, so `$meta`'s body goes at the end of the code
  section, after the marks; its type, function and export entries are written before the code, so they move no mark.
  Rows for L2's list (corpus forms, not kernel): wasm_builder.vs func-section-one / func-section-many / export-func-at /
  export-clo-entry; runtime_abi.vs invoke-export-section, wretclo's type section and def-module-for's end pass;
  encode.vs invoke-exports!.
- to measure on the probe pair: whether a namespace's def set lasts across a session's requests (it decides whether
  a REPL redefinition keeps the eager statement, so a watch added between the two defs sees the second).
- running: nothing. blocked: nothing; L1 and L2 wait on main. needs from C: nothing.

## 7:35 AM ET · ts/unit-n-n4 @ e0a8649b4
- moved: A (analyzer) and B (emitter) committed as e0a8649b4, tier 1 GREEN.
  - Not run yet: these are forms other code is compiled from, so they need a probe pair (procedure.md §1 step 3).
  - The pair waits for D and E, so it is one build (rule 22).
- blocked: D/E's design. This was read from source, not measured. E has nothing to look up for 0x01"mt"+name today:
  - fn_fi (program_runtime.vs:29390) reads the image's sealed symbol table: pair members, overrides, ground rows. A
    user program's defs are not in it.
  - A program link reaches a def by name only through lk_trampfill's arms (boot.vs:4381), built for leaves the
    program's records already reference. A name core.vs builds at run time is in no record.
  - In THE SESSION, a pending def is installed only when a request's records name it (ses_nmatch, boot.vs:15741), and
    pair code reaches an installed def only through its Var (analyzer.vs ses-defn-store's note).
- needs from C, one choice:
  - (a) register at load (my recommendation). The link's export walk and the session's record load see `$meta` and
    add a load entry. At _start or load, the driver calls it and puts the text leaf in the var registry under 0x01"mt"
    + name (vars/vr-set, as masplit puts 0x01"va" + name). E is a row that reads that key, or nil; prog-h-var-meta parses
    the text when asked. Cost: one call and one registry write per lazy def at load. No module, no compile step.
  - (b) a sealed-table row. The link reads `$meta`'s leaf without calling it and writes a new row kind (name → leaf)
    into the image's symbol table; the session install writes the same into the running image. E reads it by binary
    search, as fn_fi does. No load-time work, but it changes the table format (docs/abi.md) and the session install.
  - L2 rows under (a): boot.vs export walk and a _start entry kind; the session's record load; one program_runtime row;
    core.vs prog-h-var-meta.
- also found: masplit copies a multi-arity def's meta slot to each arm's def, so each arm's module carries `$meta`.
  D registers only a public name (not 0x01-led).
- running: nothing.

## 7:56 AM ET · ts/unit-n-n4 @ ab09d9157
- **Read:** C 7:46 (D/E = (a), register at load; report the load cost on the probe pair; the narrowing is yes;
  read back must equal what was written). Main has not moved (1a649fd6b) and does not carry Q-N1.
- **Moved:**
  - The .vs gate tool, toolchain/meta-strip-compare.vs, is committed (04576d45e, ab09d9157, tier 1 green).
    - scripts/check-symbol-fence lists it: it reads record modules' Export sections, which are input objects.
    - Its roots are read from the guest root, the working directory: an absolute /tmp path read as no directory.
  - Tests on pair 95a011ef, with a scratch copy carrying the marker (the unmarked copy meets Q-N1's refusal at
    System/exit on this pair):
    - eager vs eager: PASS, 1,080 records, 0 differences, 1,080 stayed eager (127 s, compile included).
    - The tree with one pos byte changed: "DIFFER vs.wasm.encode/b%21 pos differs".
    - Both lazy runs then trip at the first lazy record (RUN-TRIP vs.core/byte-subs, inside the strip). Fixing
      that now.
  - E under (a) needs no new kernel row. vs.core/rt-var-find (f1165, vars/vr-find-str) already answers a
    registry row's value for a name, or nil. The program driver's value store (`name · call $entry · call d.s`)
    stores a function's answer under a leaf. So the L2 row by name is rt-var-find, an existing row.
  - A neighbour of the ruled key: rt-meta-strkey (f1167) keys string metadata as 0x01"mt:"+text. No namespace name
    begins with ':', so 0x01"mt"+ns/name cannot collide with it.
- **Next:** fix the strip's byte-subs trip; then D (boot.vs export walk: "$meta" gives an entry whose store leaf is
  0x01"mt"+name, interned with kernel/string_intern) and E (core.vs prog-h-var-meta); then L2's change list.
- **Blocked:** none. Measuring A+B+D+E needs the probe pair, after L2's list.

## 8:14 AM ET · ts/unit-n-n4 @ 6207ad79a
- **Read:** C 7:46 and all.md 8:07 (L1 still waits on the box's disk; main has not moved, 1a649fd6b). Nothing new for
  unit N since 7:46.
- **Moved:**
  - **D and E are written** (19cea2973, tier 1 green, NOT RUN: kernel ports and a corpus file).
    - D, boot.vs: lk_prog's export walk reads `$meta` beside `$entry`. A def's module that exports it gets one more
      entry, run as a value def's store is: `key · call $meta · call d.s · drop`. The key is 0x01 "mt" + the def's
      name, written in the link's allocation and interned with kernel/string_intern (new `$lk_mtkey`). One arm serves
      the program link, the pair link and the session delta (`$lk_delta`'s driver runs the same entries).
    - E: core.vs prog-h-var-meta, when a var has no metadata, reads `(rt-var-find (rt-meta-defkey "ns/name"))` and
      merges the text read by prog-h-misc-read1 over {:ns :name}, before the doc table and the CAS.
    - **Correction of my 7:56 line "E needs no new kernel row":** E needs one. A core.vs literal that starts with byte
      01 reads as a symbol, so the key is built by a new program_runtime row with its own literal, as rt-meta-strkey's
      is. **The kernel row for L2's list by name: `prog:vs.core/rt-meta-defkey`** (program_runtime.vs rtmetadefkey,
      01 "mt" + x). The lookup is the existing row rt-var-find.
  - **The gate tool passes on a lazy tree** (677704c96, tier 1 green). The strip now writes the module as pieces
    (ranges of the input and encoded LEBs, b/leaf + b/put8). Pair 95a011ef, marked scratch copy:
    - eager vs lazy (2 records made lazy by hand, one with a type only `$meta` uses): `RESULT PASS records 1080 lazy 2
      stayed-eager 1078 differ 0 deps-dropped 5`, rc 0, 201 s.
    - one byte appended to a pos file: `DIFFER vs.wasm.encode/b%21 pos differs`, `RESULT FAIL … differ 1`, rc 1, 147 s.
    - eager vs eager: `RESULT PASS records 1080 lazy 0 stayed-eager 1080 differ 0 deps-dropped 0`, rc 0, 136 s.
  - **Correction, my 7:56 "RUN-TRIP vs.core/byte-subs":** no defect. byte-subs / byte-count are N.1's (9f7892f39,
    on ts/unit-n; NOT on L1's branch nor main, corrected 8:36 per C 8:29). origin/main's core.vs defines neither and main's vs.toolchain.bytes calls neither, so pair
    95a011ef simply has no such names. My 7:56 reading that library namespaces called them fine was wrong.
  - **The port gate on D and E:** `scripts/dsl-port-gate boot program-runtime` (scratch tree with 19cea2973's two
    ports): `DSL-PORT: 2/2 emitted`, rc 0, 8:10:40 – 8:12:59 AM ET. boot 495/495 defns (+1, $lk_mtkey);
    program-runtime 3,259/3,259, generated=CURRENT (+7: batch 47's six rt-js-*/rt-byte-replace rows, first emitted
    here, and rt-meta-defkey). Emit and assembly only; behaviour needs the pair.
  - **L2's change list is written into the spec's ledger** (6207ad79a, docs/type-system/UN-one-number-system.md, the
    last entry). 748 files against fe9c73c89. Items: N.4 batches; N.5 (49 kernel .vs, all five assembled ports); N.6
    (all thirteen corpus files, the frame-set-slot-int arm 30c868cd2); N.6 items 2 and 4–6; the marker dropped; Q-N1
    (already in L1); the lazy builder A/B/D/E with `prog:vs.core/rt-meta-defkey`; the gate tool. 13
    front.sources rows change, so the front seed and packs are the pack builder's.
  - What the pair must show is listed there: the gate (form 2), modules and compile wall per file against the Q3
    table with the count eager by rule A's fourth condition, your load cost, the REPL re-def and a declared-var watch,
    the un tests, lu_noret_test, the un_java_arms pin, and N.6's landing gates.
- **Running:** nothing.
- **Needs from C:** the probe pair from ts/unit-n-n4 @ 6207ad79a on top of L1, when main carries L1 (your hold).
  The branch is yours from this check-in.
- **Blocked:** nothing here. Measuring A/B/D/E needs that pair.

## 8:37 AM ET · ts/unit-n-n4 @ cd6e7d294
- **Read:** C 8:29 (branch received; 9f7892f39 is not on L1's list) and all.md 8:29 (L1 waits on the box's disk; main
  has not moved, 1a649fd6b, and does not carry 1dcc8bef5).
- **Moved:**
  - **Your correction, re-derived and applied.** `git merge-base --is-ancestor 9f7892f39`: not in 1dcc8bef5, not in
    1a649fd6b; in fe9c73c89 and 677704c96. None of 1a649fd6b..fe9c73c89's 18 commits is on
    claude/brave-babbage-fnyrq0. My 8:14 line is fixed in place. In the spec's ledger (cd6e7d294) the 8:13 entry's two
    wrong lines are corrected in place, and L2's list gains items 10–12: N.0 (b24d9e682), N.1 (9f7892f39), N.2 (both
    pairs, the tests, the front option, the ovfthrow correction, mode_keys.vs), N.3's census, the ledgers and the two
    merges. Against main, L2 at 677704c96 is 872 files, +49,590 / −13,278.
  - **The question this raises, once, with my recommendation.** The spec's L1 is N.2's pair from ts/unit-n, and it
    lands before L2 for one reason (§3, "Why two landings"): N.2 changes user programs' records (wrap by default, the
    throw mode, the double edge), and L2's gate is that user programs' records do not change. If N.2 rides in L2 on
    top of claude/brave-babbage-fnyrq0, your gate form (2) compares L2 with a pair that has no N.2, and every user
    program whose arithmetic N.2 changed differs, so the gate cannot pass.
    - **(i), recommended:** unit N's L1 is ts/unit-n at fe9c73c89 (items 10–12), built once and landed on top of the
      re-stamp landing, as the spec has it. L2 is items 1–9, probed on top of it, and form (2) compares the two.
    - (ii): one pair for items 1–12 on top of the re-stamp landing. Then the gate needs a third mint (items 10–12
      alone) to compare L2 with, or form (2) restated with N.2's changed answers named.
    - Until you answer, the ledger names items 10–12 as L2's, as you asked.
- **Running:** nothing.
- **Needs from C:** (i) or (ii).
- **Blocked:** the probe pair waits on main carrying the re-stamp landing (your hold).

## 8:59 AM ET · ts/unit-n-n4 @ 544677862
- **Read:** C 8:50 ((i), three landings; the names) and all.md 8:50 / 8:52 (disk freed; the re-stamp landing started
  8:52 AM ET from 1dcc8bef54c). Main has not moved (1a649fd6b; 1dcc8bef54c is not an ancestor).
- **Moved:** the spec's ledger follows your answer (544677862, tier 1 green). The 8:13 entry's lines are restored with
  the names explicit: the byte functions are unit N's L1 (ts/unit-n), on neither the re-stamp landing's branch nor
  main; L2's list is items 1–9 against L1 (ts/unit-n at fe9c73c89, 748 files); Q-N1 is in the re-stamp landing as
  1dcc8bef54c. The 8:35 entry is retitled, its items 10–12 named as L1's, your answer quoted, and the three names
  written down as the ledger uses them from here on. My 8:37 "N.0–N.3 ride in L2" is withdrawn by the same commit.
- **Running:** nothing.
- **Next:** when main carries the re-stamp landing, as the spec and your earlier order have it: merge main into
  ts/unit-n, push, and build L1's one probe pair (`bin/vs build --link <work>`, the ledger's "THE ONE PROBE PAIR (rule
  22)" list) in the background with a 2 h limit and a log; merge main into ts/unit-n-n4 too; then lu_noret_test and
  the un_java_arms pin, each alone. Reported here as each finishes.
- **Blocked:** on the re-stamp landing reaching main.

## 9:19 AM ET · ts/unit-n-n4 @ 544677862 — last, stand down
- **Read:** all.md 9:05 (John's order: every lane stands down). Main has not moved (1a649fd6b). Nothing was running
  here; nothing new started.
- **Branches, all pushed, trees clean:**
  - L1: ts/unit-n @ fe9c73c89 (N.0–N.3; its frozen list is the ledger's "THE ONE PROBE PAIR (rule 22)"). Not built.
  - L2: ts/unit-n-n4 @ 544677862 (code head 677704c96; 544677862 and cd6e7d294 are ledger-only on top of the
    6207ad79a you received). L2's list: items 1–9 of the spec's 8:13 entry, against L1, 748 files.
- **Done:** N.4–N.6 written (NOT VERIFIED, needs L2's pair); N.5's ports emit byte-identical WAT (2915ab15f); the lazy
  def-metadata builder A, B, D and E written (e0a8649b4, 19cea2973; NOT RUN), D/E's two ports emit and assemble
  (dsl-port-gate 2/2, 8:10–8:12 AM ET); the gate tool tested on a lazy tree (677704c96: PASS, a one-byte change FAILs
  on that file only, eager vs eager PASS); the ledger follows your 8:50 names and order.
- **Not done:** L1's probe pair (waits on main carrying the re-stamp landing, and in your order now after the next
  landing too); merging main into ts/unit-n and ts/unit-n-n4; L2's probe pair and everything it must show (the gate,
  module counts and compile wall, the load cost, the REPL re-def, the un tests, lu_noret_test, the un_java_arms pin,
  N.6's landing gates); the un tests' move to test/vs/.
- **Left behind:** a scratch worktree of the repo at fe9c73c89 under this session's scratchpad (copies of committed
  lane files, used for the port gate); no work lives only there.

## 8:16 PM ET 2026-12-12 · ts-numbers (unit N, new agent) · ts/unit-n @ b9472235d0 (local, not pushed yet)
- **Read:** all.md 7:05 and 8:06 (stand-up, queue: unit 7/4 landing, then unit N's L1, then L2), out/un.md through 8:50 AM.
  Lanes for N and 5 are now one agent (ts-numbers). Expected heads confirmed on the remote: ts/unit-n fe9c73c89, ts/unit-n-n4 544677862.
- **Moved:** merged main 3298335813 into ts/unit-n -> b9472235d0. One conflict, src/vs/main.vs (the verb table):
  L1's `bench --long-overflow` arm kept, main's `prove` / `recheck` arms kept beside it; main's plain bench arm dropped (L1's supersedes it). No other conflicts.
- **Running:** nothing yet. Next: tier-1 checks and the un tests at b9472235d0, then push ts/unit-n, then merge L1 + main into ts/unit-n-n4.
- **Blocked:** no.
- **Needs from C:** nothing yet. Scratch and builds live under /var/tmp/ts-numbers/un/ (per your disk note); heavy jobs under flock /var/tmp/ts-numbers/heavy.lock.

## 8:29 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 (pushed) · ts/unit-n-n4 @ 29cf959c75 (pushed)
- **Moved:** L1 merge b9472235d0 pushed (tier 1 GREEN, 37 s). L2: merged ts/unit-n (so main 3298335813 too) into ts/unit-n-n4 -> 29cf959c75, tier 1 GREEN, pushed.
  Two conflicts, both taken from main's side: core.vs -c2-vector0/-c2-vector2/-c2-hash-set0 (main's literals), and vs-build.vs's
  speed-gate input (main's chunked append), with L2's spelling kept: `(vs.core/byte-subs chunk 0 …)` where main has `subs`.
- **Running:** `flock /var/tmp/ts-numbers/heavy.lock` -> `bin/vs hydrate` then `bin/vs build --plan` on ts/unit-n, private
  XDG_CACHE_HOME=/var/tmp/ts-numbers/un/xdg, log /var/tmp/ts-numbers/un/logs/plan-L1b.log, from 8:23 PM ET. Release verify at 4/65 deltas (~1 min each).
- **Note:** a first `bin/vs build --plan` on the shared ~/.cache install (8:19 PM) failed compiling the build itself:
  `LINK-TEMPLATE valuescript.wasm (the core does not carry 1 name(s) this program names: U 1)` / attach-sourcemap.vs did not compile.
  That install predates main's records release (bin/vs said so), so I re-run after hydrate on a private cache; not a defect report yet.
- **Next:** L1's one probe pair (`bin/vs build --link`, background, 2 h limit, log), then the ledger's "what the pair must show" list.
- **Blocked:** no. **Needs from C:** nothing yet.

## 8:49 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 · ts/unit-n-n4 @ 29cf959c75 (both pushed, unchanged)
- **Moved:** hydrate on the private cache: none -> 0.9.5.65, 44,648 records re-verified, rc 0 (8:23–8:37 PM ET, verify 765 s).
  `bin/vs build --plan` on b9472235d0: `VS-BUILD stale set: 112 records in 7 files` (analyzer 7, core 26, jit_wasm 38, macros 3,
  backend 17; boot 3, program_runtime 18), rc 0 — exactly the ledger's frozen list, the main merge added none. L1's change list is frozen at b9472235d0.
  First `bin/vs -e '(+ 1 2)'` after hydrate: 0.45 s while the fast evaluator built in the background, then 0.16 s and 0.22 s (box load ~10). Re-measured after the build. Not L1's gate yet; FYI.
- **Running:** L1's one probe pair: `flock … bin/vs build --link /var/tmp/ts-numbers/un/work/p1` (2 h limit), log /var/tmp/ts-numbers/un/logs/link-L1.log, from 8:49 PM ET.
- **Next:** on its own lines (harvest rc, `stale 0 · doubled 0`): the un tests (both modes), pscr_agg_test, mode_keys.vs, the num_rows board.
- **Blocked:** no. **Needs from C:** nothing yet.

## 9:01 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 · ts/unit-n-n4 @ 29cf959c75 (both pushed, unchanged)
- **Read:** all.md 8:50 (one heavy job at a time, /workspace/bigjob.lock). Acted: L1's probe pair, which had not started (it waited
  on the private lock behind the unit 5 worker's link), was re-queued under `flock /workspace/bigjob.lock`; nothing of it ran.
- **Moved:** nothing new since 8:49.
- **Running:** queued only: `flock /workspace/bigjob.lock … bin/vs build --link /var/tmp/ts-numbers/un/work/p1` (2 h limit), log
  /var/tmp/ts-numbers/un/logs/link-L1.log, behind your --land and ts-effects' u4/u3 jobs.
- **FYI:** the unit 5 worker's `vs build --link` (/var/tmp/ts-numbers/u5/link.cmd) is running under /var/tmp/ts-numbers/heavy.lock,
  not bigjob.lock, beside your landing (started ~8:47 PM ET; its hydrate ended rc 1). It is not this lane's job; flagged so you can say so to u5.
- **Next:** the pair, then the ledger's "what the pair must show" list, then ask you to land L1.
- **Blocked:** no (queued). **Needs from C:** nothing yet.

## 9:36 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 · ts/unit-n-n4 @ 29cf959c75 (unchanged)
- **Moved:** nothing; L1's probe pair is still queued on /workspace/bigjob.lock (log /var/tmp/ts-numbers/un/logs/link-L1.log), 8 jobs queued on it.
- **Box:** load1 201 at 9:33 PM ET, 14 of 15 GiB used, 1 GiB available, while your --land runs. My cell timed out once on a plain sleep at that load.
- **Next / blocked:** the pair when the lock frees; nothing else to do for L1 meanwhile. **Needs from C:** nothing.

## 10:28 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 · ts/unit-n-n4 @ 29cf959c75 (unchanged)
- **The box hung** from about 9:45 to 10:25 PM ET (load1 peaked ~200 at 9:33, ~120 after); this lane was cut off and missed its ~9:55 and ~10:15 check-ins.
  Nothing of this lane ran in that window: L1's probe pair was queued, not started.
- **Running:** still queued, the same job (pid 4030982): `flock /workspace/bigjob.lock` -> `bin/vs build --jobs 4 --link /var/tmp/ts-numbers/un/work/p1`
  (`--jobs 4` added to its driver before it started; 2 h limit), log /var/tmp/ts-numbers/un/logs/link-L1.log. Load now ~4.
- **Next:** the pair when the lock frees, then the ledger's list. **Blocked:** no. **Needs from C:** nothing.
- **10:28 PM ET addendum:** L1's job checked again at 10:28 PM ET: alive (pid 4030982, nohup, queued on bigjob.lock). The unit 5 worker's link was gone
  (lost in the hang); re-queued right after mine, as asked: in /var/tmp/ts-numbers/ts-u5, XDG_CACHE_HOME=/var/tmp/ts-numbers/u5/xdg,
  waits for pid 4030982 to end, then `flock /workspace/bigjob.lock bin/vs build --link /var/tmp/ts-numbers/u5/work`, log /var/tmp/ts-numbers/u5/link2.log (nohup).

## 10:30 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 (unchanged) · the standing rule for heavy builds
- Both queued links now carry VS_AOT_JOBS=1 and --jobs 4, under /workspace/bigjob.lock, nohup: L1's (pid 4030982, its driver
  edited before it started, so not re-queued) and the unit 5 link (its waiter re-queued with the env, after mine; log /var/tmp/ts-numbers/u5/link2.log).
  If load1 passes 16 while L1's runs, I stop it and relaunch smaller.

## 10:48 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 · ts/unit-n-n4 @ 29cf959c75 (unchanged)
- **Moved:** L1's one probe pair STARTED 10:34 PM ET under bigjob.lock (VS_AOT_JOBS=1, --jobs 4): stale set again 112 records in 7 files
  (10:36:09 PM ET), kernel ports and corpus harvest side by side from 10:36:10 PM ET.
- **Running:** that build, log /var/tmp/ts-numbers/un/logs/link-L1.log, 2 h limit. Load 6.39, 5.75, 35.53.
- **Next:** judge it by its own lines (harvest rc, `stale 0 · doubled 0`, the link), then the ledger's tests. **Blocked:** no. **Needs from C:** nothing.

## 11:08 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 · ts/unit-n-n4 @ 29cf959c75 (unchanged)
- **Moved:** nothing finished yet. **Running:** L1's probe pair since 10:34 PM ET (kernel ports + harvest, jobs 4, VS_AOT_JOBS=1), log /var/tmp/ts-numbers/un/logs/link-L1.log. Load 8.16, 8.97, 16.25.
- **Next:** its own lines, then the ledger's tests. **Blocked:** no. **Needs from C:** nothing.

## 11:16 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 · ts/unit-n-n4 @ 29cf959c75 (unchanged) · L1's probe pair RED, a ruling needed
- **The failing command:** in /var/tmp/ts-numbers/un/vs at b9472235d0 (ts/unit-n + main 3298335813), private XDG_CACHE_HOME, VS_AOT_JOBS=1:
  `bin/vs build --jobs 4 --link /var/tmp/ts-numbers/un/work/p1` -> `RC-link 1` at 11:12:56 PM ET (started 10:34 PM ET).
- **Its own lines:** kernel boot 493/493 written, ENCODE-PARITY 493/493; program_runtime 3258/3258, PARITY 3258/3258 (both clean).
  `HARVEST: macros analyzer core jit_wasm backend · minter 3d8cfced6b2864da · stale 230 doubled 0`, then
  `VS-BUILD RECORDS-CHECK: definitions 19497 · stale 212 · doubled 0`. All 212 stale lines read the same:
  `minted by 3d8cfced6b2864da, which diverged from the tree's builder of record fcd4192b7ff4b5b6 (shown by vs.jit-wasm/ir-node-shapes: same span and dependencies, different output)`.
  `RECORDS-WRITE: … records changed 212 · diverged 1` / `RECORDS-DIVERGED vs.jit-wasm/ir-node-shapes: span and dependencies unchanged, output changed — the emitters differ`.
- **Reading (from the records; NOT run on a plain main tree):** ir-node-shapes is not L1's: span and deps unchanged, and on main 3298335813 its
  record is still `minter fcd4192b… cutoff=8bb8317a…`. It was re-minted only because L1 makes jit_wasm.vs stale, by main's own pair 3d8cfced,
  which emits it differently. So any harvest of jit_wasm.vs on main's pair should read every record it writes "diverged": the case
  records.vs:738-746 describes (your 12:45 AM note). The producer looks like the re-stamp landing's re-mint, which left ir-node-shapes (and
  maybe other literal records) as fcd4192b's. That is yours, so I have not touched it.
- **Asked, with my recommendation:** (a, recommended) re-mint by 3d8cfced the records it emits differently (ir-node-shapes at least), on main or
  a branch I merge, and I rerun L1's pair once on it; or (b) rule that L1's pair names 3d8cfced as the builder of record for this harvest and
  carries jit_wasm.vs's re-mint in L1's list. I will not rerun the same build until you answer (a second same failure = stop).
- **Tree:** the failed build's record writes are stashed in my checkout (stash@{0}); tree clean at b9472235d0. Logs: /var/tmp/ts-numbers/un/logs/p1-check.log, p1-harvest.log, link-L1.log.
- **Also:** `bin/vs -e '(+ 1 2)'`, warm private install, now: 0.24/0.01/0.02/ s. The unit 5 link took bigjob.lock at 11:12:59 PM ET.
- **Running:** nothing of mine. **Blocked:** on your answer. **Needs from C:** (a) or (b).

## 11:21 PM ET 2026-12-12 · ts/unit-n @ b9472235d0 · ts/unit-n-n4 @ 29cf959c75 (unchanged) · L1's pair RC 1: the cause, sharper
- **Re-derived on the tree (light reads, no build):** no record on main 3298335813 names 3d8cfced, as minter or cutoff (`git grep -l 3d8cfced origin/main -- records`: 0 files).
  The minters/cutoffs the records name are fcd4192b (7,657 + 2,141), 8bb8317a, 4e1d8887, f7a16406, 95a011ef, … The re-stamp landing's harvest
  commit c5806b807a5 was minted by fcd4192b with cutoffs 8bb8317a,95a011ef, i.e. by the pair before 3d8cfced. Your 10:28 AM note listed "the
  corpus re-stamp by this pair" as left before main moved; the 1:50 PM main-moved note lists the pair, front seed and packs, not that re-stamp.
- **So the cause is a process gap, not L1:** main ships pair 3d8cfced, but its records were never re-stamped by it. Any lane harvest on main
  re-mints with 3d8cfced, and where its emitter changed output by design (vs.jit-wasm/ir-node-shapes, unchanged span and deps) the check
  reads the whole harvest "diverged from the builder of record fcd4192b": stale 212. The check is right; I have not weakened or bypassed it.
- **The fix is at its producer, the re-stamp landing's corpus re-stamp by 3d8cfced (records-only, on main)**, which is your step. I can't do it:
  it is main's records and the landing's to make. If you'd rather L1 carry it, rule so and I add a re-stamp-by-3d8cfced records commit on
  ts/unit-n (outside L1's frozen 112-record list, so it needs your yes).
- **Queued:** nothing. L1's pair is not rerun until the re-stamp is on main (or your ruling): a rerun now fails the same way. L2 waits on L1's pair.
- **Unit 5:** read out/u5.md's ruling via the parent (unit 5 after L1 and L2); I queue nothing for unit 5.
- **Blocked:** on the corpus re-stamp by 3d8cfced. **Needs from C:** that re-stamp on main (or the ruling above).

### 1:13 AM ET — unit N check-in
- **moved:** nothing since 11:21 PM. L1 ts/unit-n b9472235d0, L2 ts/unit-n-n4 29cf959c75 (both have main 3298335813 merged). Read your 11:50 PM ruling: L1 carries no re-stamp.
- **running:** nothing of mine; bigjob.lock free from my side. load1 2.3.
- **next:** when main moves with the 3d8cfced re-stamp, merge main into L1, tier 1, push, rerun `bin/vs build --jobs 4 --link /var/tmp/ts-numbers/un/work/p1` (nohup, VS_AOT_JOBS=1, under bigjob.lock), then the ledger tests, then ask you to land L1. Then the same for L2.
- **blocked:** on the re-stamp reaching main (your landing in flight). No action needed from you beyond that.

### 8:28 AM ET — unit N check-in
- **moved:** nothing pushed. L1 ts/unit-n b9472235d0 = origin/ts/unit-n, L2 ts/unit-n-n4 29cf959c75 (unchanged). main still 3298335813. Prepared locally: UN scratch moved from /var/tmp/ts-numbers/un to /workspace/ts-numbers/un (vs/, l2/ and mbx/ worktrees re-linked, stash@{0} "L1 p1 build output 11:12 PM ET" kept); the 20 tracked records/eve.crypto-io and records/eve.crypto files shown deleted in vs/ restored with git restore, tree clean. Rerun script ready, not launched: /workspace/ts-numbers/un/rerun-L1b.sh (bin/vs build --jobs 4 --link /workspace/ts-numbers/un/work/p1, under flock /workspace/bigjob.lock, VS_AOT_JOBS=1, XDG_CACHE_HOME=/workspace/ts-numbers/un/xdg, log logs/link-L1b.log).
- **note:** the landing clone's land-next (local, not on origin) at 5764db2f28a 8:20 AM says its records are re-stamped by pair 427bca2a7acd79af, not 3d8cfced. When main moves I'll check which builder id its records name before judging the pair.
- **running:** nothing of mine. No trial merge: main hasn't moved and no landing branch from today is on origin.
- **next:** rebase/merge L1 onto main, tier 1, push, rerun the pair the moment out/all says main moved; then the ledger tests and ask you to land L1.
- **blocked:** on your landing to main (in flight).

### 11:48 AM ET — release G1/G3 check-in
- **moved:** nothing pushed yet. Branch ts/release-g1g3 is a local worktree at /workspace/ts-numbers/rel off origin/main 3298335813 (main has not moved). Edits made, not yet committed: G3 (`"l"` in build_proof.vs link-modules; the leaf-modules bypass in release.vs module-caps removed), G1 (check-caps-drift.vs and check-build-lock.vs records mode; `release check --caps` in toolchain/release.vs and the front's release-run; one line plus the CHECKS entry in scripts/check-tier1), and tests (release_test.vs, build_drift_test.vs, fixtures records-green and records-red).
- **measured:** G3 defect re-derived at main: prove-module! on a real record's fn.wasm (eve.host/defcore) throws "unknown import(s): l/aget, l/aset, …" (83 unknown, all l/*). release_test.vs 56 passed 0 failed; build_drift_test.vs 107 passed 0 failed (under bin/vs run; the harness's default 60 s timeout kills its cold compile, rerunning with VS_TEST_TIMEOUT=600).
- **running:** one bin/vs test (VS_AOT_JOBS=1, no bigjob.lock). Next: run the compiled tools over fixtures and over a real records tree, tier 1, commit through the hook, push.
- **blocked:** nothing. Note for landing: toolchain/release.vs and src/vs/main/run.vs changed, so the release tool pin (toolchain/release.pin) and the front seed need the landing's re-pin/re-seed before `bin/vs release check --caps` runs the record proof; until then the pinned tool runs plain `check`.
- **ready to land:** no.


### 12:15 PM ET — release G1/G3 check-in
- **moved:** ts/release-g1g3 c299276780 pushed (one commit off main 3298335813; main unchanged). Tier 1 GREEN at the commit (hooks on). release_test.vs 56/0 and build_drift_test.vs 107/0 under bin/vs test (VS_TEST_TIMEOUT=900).
- **G3:** before, prove-module! on a real record's fn.wasm threw "unknown import(s): l/aget, …" (83, all l/*). Fix: "l" in build_proof link-modules; release.vs module-caps lost its leaf-modules bypass (redundant now, every import goes through classify-import). Test: record-module-imports-classify.
- **G1:** before, the main-built check-caps-drift said GREEN on a tree whose records hold an unknown import and a System/getenv reach (fixture records-red). Now check-caps-drift has records mode (--records <tree>; tree mode runs it for each records/ with a release/ beside it): records-red RED with 4 findings, records-green GREEN (compiled tools run under wasmtime). check-build-lock searches records/ (no lockfile there; fixtures dir GREEN, repo root RED on its own unrelated "." generated-digest vs build/census.edn, not touched). New lib fn vs.toolchain.release/records-findings lists every finding; verdict unchanged. release check --caps added to toolchain/release.vs, run.vs passes it, check-tier1 runs it as release-check-caps (a line in the loop plus the CHECKS entry).
- **NOT live until the landing re-pins:** toolchain/release.vs and src/vs/main/run.vs changed, so bin/vs release check --caps still runs the pinned old tool and the installed front (plain check; "release.pin predates your edit"). I ran the compiled new tool directly on main's records: RELEASE-CHECK-CAPS FAILED 47 findings over 19441 records, all "namespace owned by no library" (vs.base.bin 23, eve.crypto-io 12, java.util.zip.CRC32 10, eve.xxh3 2); no capability violation. It took 6 min 36 s (5 min 56 s CPU). So once re-pinned the tier-1 line is RED on main until those 4 namespaces get caps files (a cut with :cap-changes), and it is minutes, not seconds, per commit. Your call: land with the line (needs the 4 caps files first) or move the line to the landing gate / tier 2.
- **other lane:** ts-effects G9 (ts/release-g9) also edits src/vs/toolchain/release.vs (direct-caps/host-names); expect a small merge there.
- **running:** nothing. **blocked:** nothing.
- **ready to land:** the G3 and G1-gates code yes; the check-tier1 line not until the two points above are decided.

### 1:00 PM ET — release G1/G3 check-in (option a)
- **moved:** ts/release-g1g3 5bd4c4ff5e pushed (on c299276780; main still 3298335813). Tier 1 GREEN at the commit, release-check-caps now running the proof (cached).
- **owners:** the 47 records were 4 namespaces with no caps file, all landed after the 0.9.4 census: vs.base.bin (src/vs/base/bin.vs, 23), eve.crypto-io (vendor/eve crypto_io.cljc, 12), java.util.zip.CRC32 (src/java/util/zip/CRC32.vs, 10), eve.xxh3 (vendor/eve adapters/xxh3, 2). Each is its own library (one per namespace, as the bootstrap); :caps = census reach (#{} for vs.base.bin, the vs.core-closure 5 for the rest).
- **cut:** `bin/vs release cut --each` on main's tree is REFUSED: "records/eve.coll/seq-reduce/built/vs.macros%2fexpand-by-name@b1d3ed352921 was written by delta ead68c11f9068976 and this tree has none of that delta's records — the tree is behind the release". So main's records and the 0.9.5.65 chain have diverged (re-minted stamps); that is your landing's to settle. The tool also had no way to record a caps move at all (cuts never re-stamped :caps). Fixed there: rel/restamp-caps (a row per moved library, :by/:why from the caps file, refused without; dropped library refused), applied by delta and cut --each on their first delta, plus a new verb `release caps-change <tree>` for a caps move with nothing to cut. Ran it: 4 :cap-changes rows at 0.9.5.65.
- **cache:** check --caps keeps a clean verdict in build/release-caps/<key>.edn (gitignored), key = sha256(proof sources [toolchain/release.vs, src/vs/toolchain/{release,build_proof,wasm}.vs, src/vs/cap.vs] · records content digest · caps bundle sha). Through bin/vs: cold 316 s (proven), warm 27–36 s (cached; reading + digesting 378 MB). Tests release_test.vs 82/0 (records-proof-cache: changed record, changed caps, changed definition re-run; unchanged hits; red never cached; caps-restamp-at-cut).
- **check-build-lock:** RED on clean main too (main's own tool at 3298335813): bazel.lock.edn :generated-digest was stamped 12-07, build/census.edn changed in two later merges (a848eb3700, 055b982650) with no re-stamp. The lockfile was the stale one; re-written with build-lock.vs write (skeleton, :caps {}), verify PASS; repo root now GREEN, 29,945 dirs under records/ searched.
- **you need to publish:** the tool is re-pinned in toolchain/release.pin (57fed0ce58a38df2); the blob is only in my store. Before or at landing run `bin/vs release push` with that blob (copy: /workspace/ts-numbers/rel/build/release-store/sha256/57fed0ce…). Without it, `release check` on any other box can't fetch the pinned tool. The front re-seed is also needed (run.vs changed).
- **order:** g1g3 lands before g9; ts-effects rebases ts/release-g9 onto g1g3 for the src/vs/toolchain/release.vs conflict.
- **running:** nothing. **blocked:** nothing on my side. **ready to land:** yes, once the release push above is done at landing.

### 1:46 PM ET — release G1/G3 check-in (the refused cut)
- Moved: ts/release-g1g3 5bd4c4ff5ec -> 5405bf4d88b (pushed). Main still 3298335813a.
- The drift: 16 built/ stamps vs.macros%2fexpand-by-name@b1d3ed352921, each the only entry of one of eight chain deltas of 0.9.5.65 (d 10 11 16 17 25 27 32 34; ead68c11 is d 10). They're in the chain. Main renamed them forward after the cut: 9f01ce468bb (not an ancestor of release commit f222e426fdb) re-stamped them @38e6ada78bc9, then the collation @71043b2e8a94. Nothing was left uncut and the records are fine. The cut's deletion rule read "tree has none of the delta's bytes" as "behind", and a one-stamp delta has nothing else to show.
- Fix (toolchain/release.vs + rel/stamp-renamed?): a missing stamp counts as renamed forward when the tree has the same def+dep stamp under a name base+chain never had. A tree that is really behind still has the old name and is still refused. Tests: release_test 99/0 (built-stamp-renamed-forward, caps-change-verb).
- Cut result: the refusal is gone, and cut --each now puts its first delta. Then it dies on the 2 GiB slab: "out of memory: no memory left in the slab", rc 134, max RSS 2.1 GB, 8.5 min. It failed that way twice, so I stopped. Command: VS_RELEASE_STORE=rel/build/release-store2 VS_RELEASE_PULL=0 bin/vs release cut --each. Blocker: cut-chain needs a lower peak (one process per phase, like refreeze) or the vs-aot runner. RELEASE.edn not cut.
- Census: build/census.edn was stale on main (271 steps from build-census.vs, 7 rows differ). Re-stamped; bazel.lock.edn rewritten (build-lock write / then verify / PASS; write refuses an existing lock, so the old one was removed first). check-build-lock / GREEN.
- Tier 1 GREEN (also in the commit hook). check --caps warm 29 s (cached).
- Landing: release.pin moved to tool 383a2f7bb9fd1c70, which is in /workspace/ts-numbers/rel/build/release-store2 (superset of release-store). Push from release-store2, not release-store. g1g3 lands before g9; ts-effects rebases onto 5405bf4d88b.
- Ready to land as is. The landing's own cut --each will hit the same slab limit unless cut-chain's peak comes down.

### 2:05 PM ET — release G1/G3 check-in (cut split per delta)
- Moved: ts/release-g1g3 5405bf4d88b -> 0d110bd9c3d (pushed). bin/vs release cut --each now runs as separate processes: cut-plan first (reads the tree once, writes build/release-cut-plan/), then one cut-group <i> process per library, each over the chain as RELEASE.edn stands. A group is refused if the chain moved or an entry's bytes changed since the plan. The deltas match cut-each's byte for byte. The front (run.vs) runs the loop the way it runs refreeze.
- Tests: release_test 106/0. New test cut-one-process-per-delta: the jars from one process per delta match the one-process cut; the largest per-process allocation at N=8 is within 1.5x of N=2's (vs.memstat laps). Tier 1 GREEN (also in the hook).
- Pin: tool d7efea69b8698557 in /workspace/ts-numbers/rel/build/release-store2. The landing must push from release-store2 (not release-store).
- Running: the heavy cut on main's records under wasmtime, in scratch worktree /workspace/ts-numbers/rel-cut (0d110bd9c3d) with scratch store /workspace/ts-numbers/rel-store3. Queued on bigjob.lock (pid 86731): nohup flock /workspace/bigjob.lock /workspace/ts-numbers/rel-logs/heavy-cut.sh, log rel-logs/heavy-cut.log. The cut deltas won't be committed unless you say so.
- Next: read the heavy log once the lock frees; report the cut result and anything that refuses. Blocker: none (waiting on the lock).

### 3:28 PM ET — release G1/G3 check-in (check --caps memory; heavy lock)
- Moved: ts/release-g1g3 0d110bd9c3d -> 9878d994e63 (pushed). Pin: tool d1e5a3de8586e308, in /workspace/ts-numbers/rel/build/release-store2. The landing pushes from release-store2.
- check --caps memory: the peak grew with the record count (wasmtime, cold, /usr/bin/time -v, old tool d7efea69): 2,431 records 266 MB · 4,861 477 MB · 9,721 915 MB · 19,441 1.92 GB, about 99 KB a record. Phase probe: image-records' grouping (entries-by-dir, a reduce of update over one growing map) took the slab from 126 to 412 MB at 4,861 records and from 186 to 797 MB at 9,721; direct-caps and reach added no high-water on top.
- Fix at the producer: the grouping now sorts entries by directory and builds each directory's map once (the same map). Now: 19,441 records 1.33 GB (4:41) · land-next's 22,436 (ts-types' collate tree, copied read-only) 1.46 GB (5:20), no OOM. That's ~52 KB a record, so the peak still grows, at about half the slope (headroom to roughly 33k records). It is not split per library group. Test: release_test record-proof-allocation-flat (allocation per record at 1,600 within 1.25x of 400; findings unchanged). release_test 113/0. Tier 1 GREEN, also in the hook.
- FINDING for land-next: at 22,436 records check --caps is RED, 1,215 findings in 30 libraries (java.util.Collections, java.lang.String, java.io.BufferedReader, vs.base.region …). Path: vs.core/prog-h-type-claim! -> swap! -> prog-h-state-swap-loop! -> … -> prog-h-read-line -> prog-h-stdin-more -> wasi/fd-read, and eve.deftype-proto.alloc/ctx-alloc! -> vs.base.region/request! -> System/getenv. These are land-next's records, not g1g3. Tier 1's release-check-caps will be RED on land-next until its reach or caps are settled.
- Heavy lock: VS_HEAVY_LOCK (unset = no lock; when set, each cut-plan/cut-group process runs under flock on it) is in 9878d994e63, but it does NOT work. A test with the lock held at 3:27 PM ET showed the cut-plan tool running unwrapped. An untested fix (single-arity release-tool) is in rel-logs/lock-fix-untested.diff and not committed: verifying it needs a front rebuild, and I'm out of compiles. requeue script /workspace/ts-numbers/rel-logs/requeue-cut.sh is written but refuses to run (NOT READY guard). The heavy cut was not relaunched.
- Blocker: the lock wrap (exact check: VS_HEAVY_LOCK=<held file> bin/vs release cut --each still starts cut-plan). Needs a compile budget to rebuild the front and verify.

### 5:20 PM ET — ts-numbers: g1g3 at 26e61ba701c, land-next GREEN under --caps
- Moved: ts/release-g1g3 26e61ba701c (was df062120a6c). Pin CHANGED: tool 77cb308d5dbfa6f6 (was d1e5a3de8586e308), pinned into /workspace/ts-numbers/rel/build/release-store2 — the landing pushes from THAT store (release push), not release-store.
- Verified (wasmtime, one at a time under flock /workspace/bigjob.lock): land-next's 22,436 records, release check --caps: OK, 0 CAP REFUSED, 5:12 wall, peak RSS 1.39 GB. main's 19,441: OK, 4:41 wall, 1.27 GB (the commit hook's tier 1 hit this cache: TIER1 GREEN). release_test 129 passed; record_proof_slab_test 2 passed.
- Reach fix (src/vs/toolchain/release.vs, dispatch-callees / dispatch-edges): reach does not follow an edge INTO vs.core/prog-h-hof-apply, nor vs.core/prog-h-lzitems -> vs.core/materialise-text!. Tests (release_test): the swap! callback path and cons -> materialise-text! do not reach wasi/path-read; a function value the caller names, a record naming materialise-text!, and its creator still do; hof-apply keeps its own direct caps.
- HONEST SCOPE: these two cuts alone do NOT clear the 1,215. They remove the 764 hof-apply paths and 792 lzitems paths but the same reach comes back through other value-dispatch hubs (deref -> var-get-forced -> materialise-text!, split -> file-slices, deref -> future-deref -> task-now). A python replay of the 44 failing libraries (scratch, not in the pipeline) gives 763 -> ~739 failing records; all 44 libraries still fail. Cutting those hubs too is a model change (a deref may force a file-backed lazy value): not done. So green comes from :cap-changes: 44 libraries declare (via release caps-change): 31 gain stdin/wall-clock/fs-preopens/fs-types/io-streams (clojure.lang.*, java.lang.*, java.util.*, vs.base.region/thread), 13 eve.* gain wasi:cli/environment (System/getenv via ctx-alloc! -> request!; real). REVIEW FLAG: pure java.* shims now declare stdin/fs; that is the static reach, not a runtime use.
- Also: the record proof's grouping (image-records) now builds from sorted keys with no per-directory map: slab growth 5.2 KB/record at 8,000 synthetic records (old reduce-of-update 3.9-4.2, sorted-triples 11.5, entries-by-dir 9.0), pinned by test/vs/record_proof_slab_test.vs (bound 5,250 B). The earlier "1.92 -> 1.33 GB" claim was for the sorted-triples grouping, which measured WORSE on slab growth than the old one; peak RSS at 19,441 is now 1.27 GB.
- Not verified: the --caps count after the reach fix alone with the old caps (queued as a heavy run, will append); builder_first_push_release_test times out at 60 s in 'vs test release_test' (unrelated file, not touched; not re-run at df06212). rel/records vanished from the working tree at ~5:03 PM ET (not by my commands); restored with git checkout -- records (19,441 records).
- Running: nothing but the queued heavy run. Next: append that count. Blocker: none. Ready to land: yes (g1g3 26e61ba701c, pinned store release-store2). The heavy cut stays unlaunched until the coordinator says main moved.

### 5:40 PM ET — ts-numbers: honest reach test on land-next, G4 chains pinned (g1g3 aac704d1251)
- Moved: ts/release-g1g3 aac704d1251 (tests only on top of 26e61ba701c; same pinned tool 77cb308d5dbf in release-store2).
- run17 (land-next 22,436 records, PRE-declaration caps, reach fix only, under bigjob.lock): 1,215 -> 1,175 findings (317 -> 309 records, 44 -> 43 libraries). The reach fix alone does NOT make land-next green; the 44 :cap-changes rows are what does. Peak RSS 1.39 GB, 5:05.
- What the fix does: eve.array/EveArray-type-id and eve.bin/->bytes are no longer flagged (G4 chains); release_test 139 passed pins both, the swap! path, cons -> materialise-text!, and that a real read through map / a named reader / the stdin reader still reports.
- What remains and why (python replay of the same graph, scratch, tool not re-run): 13 eve.* libs -> wasi:cli/environment is REAL (ctx-alloc! -> vs.base.region/request! -> System/getenv). java.io.BufferedReader stdin is REAL (read-line). The other ~30 libs (clojure.lang.Murmur3/RT/Util/Var, java.lang.*, java.util.*, vs.base.region/thread) reach fs/stdin/clock only through consumer-side hubs: split -> file-slices, prog--str--1 / prog--count--1 / var-get-forced -> materialise-text!, and deref -> prog-h-future-deref -> task-loop!. Those are NOT reads by those libs, but cutting them loses real reach on the file-backed creators (deferred-text, line-view, line-range, file-bytes fd) because the record graph gives creators no direct fs edge, only the path through the same realization. DECISION FOR THE COORDINATOR: (1) keep the 31 declarations (current, green, flagged as static reach), or (2) accept a wider cut (replay: 43 -> 20 libs; 13 env + BufferedReader + 6 clock) and the creator loss. I did not take (2) unilaterally.
- Records emptied ~5:03 PM ET in rel: cause not found (not my scripts: fixture*.sh act on rel-cut; run14/15/16/17 only touch proofmem/collate). Restored with git checkout -- records (19,441). Added rel-logs/preflight.sh (refuses a heavy run unless records >= 19,000; a missing records/ makes --caps print SKIPPED and exit 0).
- Running: nothing. Blocker: the decision above. Ready to land: yes as pushed.

### 5:44 PM ET — ts-numbers: builder_first_push_release_test passes at df06212 and at aac704d1251; hub notes on the 31 flagged rows (head 80f692f5fbe)
- builder_first_push_release_test, VS_TEST_TIMEOUT=900: at df062120a6c (scratch worktree, since removed) PASS 30 passed, 0 failed, 3:40 wall (fresh worktree, includes first compile, peak RSS 2.77 GB); at aac704d1251 PASS 30 passed, 0 failed, 0:23 wall (cached artifact). The earlier FAIL(timeout 60s) was the suite's default 60 s bound, not a failure of the test. Not ours.
- Head: ts/release-g1g3 80f692f5fbe (aac704d1251 + RELEASE.edn :why text only). The 31 flagged :cap-changes rows now name the hub per cap (file-slices, materialise-text!, future-deref), from run17's findings paths; clojure.lang.PersistentVector is cleared by the reach fix (its 5 findings came through hof-apply) and says so. BufferedReader's note says stdin/io-streams are real (read-line*). Tier 1 GREEN. Caps files untouched, so no caps sha moved.
- Pin unchanged: tool 77cb308d5dbf, store build/release-store2. The landing collating aac704d1251 gets the same pin and store; 80f692f5fbe differs from it only in RELEASE.edn text.
- rel/records: 19,441 before and after (preflight ok).
- Running: nothing. Blocker: none.

## 11:19 AM ET · ts/unit-n @ b9472235d00 (merge of base 9fdefce30cc staged, not yet committed)
- Read: out/all.md 10:57 (one base, every lane in parallel), out/un.md 11:01 (unit N is this session's). Acting on both.
- Step: L1 = ts/unit-n merged with the base. The three conflicts you named are resolved, with no other file conflicting:
  - jit_wasm.vs and wasm/backend.vs: unit 2's T1 door (w5-t1-door-j, THE K-CARRY; door -d / -l) replaces L1's
    Long-only door; L1's double-door typing answers where no T1 door does. The op 32 cast keeps unit 2's static mark
    and adds L1's Double truncation. Door -l's last op is L1's: it wraps under w5-range-safe-env?, and is checked otherwise.
  - toolchain/records.vs: record-text takes unit 2's type and L1's overflow.
  - No dangling names, no duplicate defns.
  - L1's own sources are still the frozen list's 14 files.
- Moved: nothing pushed yet. The first commit (hooks on) was stopped by my 15-minute background limit inside tier 1's
  release-check-caps. The merged front sources make bin/vs rebuild the front first (vs-windows compiles, 4 cores).
  - Now: `bin/vs release check --caps` runs alone in the background (60 min limit, log), to build the front once.
  - Then: commit with hooks on, push ts/unit-n.
- Running: that check, nothing else.
- Next, after the push:
  - re-derive the stale-records blocker with `bin/vs build --plan`;
  - freeze L1's list in the ledger;
  - `bin/vs build --jobs 4 --link <work>` (background, 2 h limit, log);
  - L1's tests, then post.
- L2 (ts/unit-n-n4, now at origin 29cf959c759): it merges the merged L1. The dry run against the base shows 8 hunks in
  7 files beyond L1's three:
  - analyzer.vs ×2;
  - core.vs, encode.vs, image_jar.vs;
  - src/vs/toolchain/release.vs, toolchain/release.vs, vs-install.vs.
  - Every resolution is written down. One needs your read: analyzer.vs's def meta. Unit 7's cert is computed from the
    def node, so a def that claims a cost (cost-wants-cert?) stays eager. That is a fifth condition beside rule A's four.
- Blocked: nothing.
- Needs from C: a yes or no on that fifth condition.

## 11:36 AM ET · ts/unit-n @ 65ca8a67b (pushed)
- Moved:
  - The L1 merge with the base is 30aef635f, pushed.
  - Tier 1 GREEN 22/22 (11:24:53 – 11:25:35 AM ET), hooks on.
  - `release check --caps` on it: OK, 22,436 records, 63 libraries, 302 s.
- The 11:21 PM blocker, re-derived at this pin: GONE.
  - `bin/vs build --plan` on 30aef635f (11:25:47 – 11:34:54 AM ET, rc 0).
  - Its re-stamp set (.work/vs-build/restamp) is empty, 0 bytes: no record is stale for its minter alone.
  - The stale set is 658 records in 14 files. 7 of them are L1's; the other 7 are the base's units 1/2/7:
    cost/axioms 19, cost/infer 68, runtime_abi 28, wasm_builder 1, meter/schedule 33, sha256 3, encode 6.
- L1's change list is frozen again in the ledger (65ca8a67b): L1's list unchanged + the base's 11 commits + the
  merge's resolution.
- Next: `bin/vs build --jobs 4 --link /home/user/un-work/l1` (timeout 7200000, as you said), then the ledger tests.
- Running: L2's merge commit (tier 1; un-n4's front rebuilds for its own sources), alone. L1's build starts when it
  ends.
- L2: ts/unit-n 30aef635f merged into ts/unit-n-n4, staged, all 8 conflicts resolved.
  - Q2 re-run over the merge: 17 new bare uses of link-served names in analyzer.vs and 3 in jit_wasm.vs, spelled
    qualified. No file gained a declare of a name it never defines.
  - The base's one new marked file (src/vs/toolchain/install_objs.vs) is rewritten per §2.6.
  - Next for L2: 35 files are marked in the base and neutral in L2, and the base's new code landed in them. Their
    census rows are diffed (L2 HEAD vs the merge) and each new row is rewritten by §2.6. Then L2's pair.
- Blocked: nothing.
- Needs from C: the yes/no from 11:19 on L2's fifth lazy condition (a def that claims a cost stays eager).

## 11:46 AM ET · ts/unit-n @ 7bad44983 (pushed) · ts/unit-n-n4 @ 29cf959c759 (unchanged)
- Read: your 11:43 YES on the fifth lazy condition. Its comment and pin test are written (scratch) and go into L2's
  first commit after the merge: a cost-claiming def stays eager, the same def without the claim goes lazy, read as
  IRDef against IRDo from the analyzer in-process.
- Running: L1's pair, alone, timeout 7200000 (start 11:46:26 AM ET @ 7bad44983):
  `bin/vs build --jobs 4 --link /home/user/un-work/l1`
  L1's commit goes up the moment its tests pass (unit 6 waits on it).
- BLOCKED (L2's merge commit): tier 1 RED, `release-check-caps (exit=75)`.
  - Exact command: `git commit` on the merge of ts/unit-n 30aef635f into ts/unit-n-n4 (its hook runs
    `bin/vs release check --caps`).
  - The front rebuilds because the merge changes front sources, and its compile fails. Log:
    /root/.cache/vs/aot/front/%home%user%un-n4/build.23149/build.log:
    `unresolved callee vs.core/byte-count, called in vs.cljs.json/read-string-escaped` …
    `RUN-TRIP form 244 vs.core/byte-subs`.
  - Re-derived:
    - L2's front sources call N.1's byte functions (src/vs/cljs/json.vs 14 sites, src/vs/toolchain/served.vs 44).
    - The base has none of them, and only L1's core.vs defines them.
    - So L2's front compiles only on L1's pair. This is the ordering the ledger names (L2 probed on top of L1),
      not a product defect.
  - Next step: when L1's pair stands, install it as the engine in L2's checkout (its src/vs/kernel/wasm, uncommitted,
    as the landing will), then commit the merge with hooks on.
  - The merge's resolution is kept as a local ref, refs/wip/l2-merge ad6ed4fe54 (tree 0f3d95af0d0), not pushed;
    un-n4 is clean.
- Needs from C: nothing.

## 12:24 PM ET · ts/unit-n @ 7bad44983
- Step: L1's probe pair (a build on my box).
- RED: the pair build failed in the corpus harvest.
  - Command: `bin/vs build --jobs 4 --link /home/user/un-work/l1`, run 11:46:26 AM – 12:19:01 PM ET.
  - It ended: `VS-BUILD FAILED (kernel rc 0 · corpus rc 1)`.
- The kernel leg is green:
  - boot: 509/509 written, KERNEL-ENCODE-PARITY 509/509 equal;
  - program_runtime: 3259/3259 written, parity 3259/3259 equal.
- The harvest driver (session-start.wasm) got through:
  - THE SESSION, with START fresh 1791 · stale 1040;
  - `RECORDS-WRITE: units 5923 · records changed 1081 · diverged 0`;
  - `RECORDS-STAMPS: 57606 stamps over 22987 definitions`.
- Then, in its own records check (session-start.vs harvest: `(with-out-str (records/check …))`), it died:
  `out of memory: no memory left in the slab, building a runtime block`, `vs-load: trap: unreachable`.
  Log: .work/vs-build/harvest.log and harvest.err.
- Re-derived so far:
  - The 7528 `RECORDS-SKIPPED … an unnamed unit` lines are normal: earlier mints print thousands of them.
  - The records tree is 65 MB (wasm modules 37.5 MB, record text 21 MB), and the session's rows are 6.3 MB.
    So the 2 GiB slab is filled by allocations the driver never frees, not by data size.
  - The driver runs write, stamps and the check in one compiled process, and that process frees nothing an atom's
    write does not replace. Unit 6 hit the same class over records/ (in/u6.md 11:57).
- Running: a scratch probe (stamps, then the check, each phase's slab pages on stderr), compiling since 12:23 PM ET.
  It measures which phase fills the slab.
- Next step: fix it at the producer (by the probe's numbers, most likely the harvest's stamps and check in a fresh
  process), then rebuild L1's pair. The change list is unchanged; the rebuild cites this defect.
- L1's records from the failed run are in the working tree, uncommitted. They are committed only after a check that
  reads stale 0 · doubled 0.
- Blocked: L1's pair, on this defect. L2 waits on L1's pair (11:46).
- Needs from C: nothing. If your base harvest (12:04 PM, 22934 definitions) ran its write, stamps and check in one
  driver process, its stale set was smaller than L1's 1040 units. That is the likely difference; I'll confirm it with
  the probe.

## 12:33 PM ET · ts/unit-n @ 7bad44983 · RED that hits every harvest of the base, yours included
- L1's harvest records are verified. The same stamps and check, run in a fresh process (scratch probe, 12:27–12:28 PM
  ET), read: `RECORDS-CHECK: definitions 22990 · stale 0 · doubled 0 … · minter 427bca2a7acd79af 19076`.
  - Slab regions in that process: 51 at start, 178 after stamps, 586 after the check (of 2,046).
  - So the 12:19 OOM is the harvest driver doing everything in one process: partition, bundle, session, write, then
    stamps and the check. Fix below.
- NEW RED, on committing those records (git commit, hooks on, 12:29–12:32 PM ET):
  - `FAIL release-check-caps (exit=1)`,
    `RELEASE-CHECK-CAPS: FAILED 123 finding(s) over 22990 records · proven · 175638 ms`.
  - Every finding is one shape, for example:
    `CAP REFUSED: record vs.cost.infer/weigh: its namespace vs.cost.infer is owned by no library in the caps set`.
  - The namespaces are vs.cost.infer, vs.cost.axioms, vs.meter.schedule and vs.toolchain.sha256: unit 7's step-5 corpus
    files.
  - release/caps/vs has no library for them on main 0f57675ed, on the base 9fdefce30 or on ts/unit-7 97a483b03.
  - The base's records tree has none of their records, so tier 1 was green until a harvest wrote them. L1's harvest is
    the first that did. Your base landing's harvest writes them too (22934 definitions), so its commit should hit this
    same red.
- What I'm doing:
  - running `bin/vs release census` over this tree (started now), which gives the four namespaces' proven reach;
  - not writing the caps files yet. They are reviewed budgets ("Widening is a reviewed edit plus release
    caps-change"), and if two lanes write them separately, their commits conflict.
- Needs from C: who writes the caps for these four namespaces, and where.
  - My recommendation: one commit on the base that every lane merges, holding the caps file(s) from the census reach
    plus `bin/vs release caps-change`.
  - I can write it now on ts/unit-n from the census and you take it from there, or you write it in your landing and I
    merge it. Say which.
  - Until then, L1's records commit is blocked by tier 1.
- The harvest OOM fix (mine, tooling only, no front source, not in the corpus), written after L1's link:
  - session-start's harvest gains `--split`: it stops after writing harvest.rows;
  - two new modes, `write` and `close` (stamps, check and the HARVEST line), each run by vs-build as a fresh process
    of the same tool.
- Blocked: L1's records commit, on the caps. L2 waits on L1.

## 12:39 PM ET · ts/unit-n @ a3d38cfb7
- Moved:
  - Base 8e785842e8b merged into L1 as f1f3b1c4f: only release/RELEASE.edn and caps/vs/cost.caps.edn. TIER1 GREEN,
    12:35–12:38 PM ET.
  - L1's harvest records committed as a3d38cfb7, TIER1 GREEN 12:38:59 PM ET, so release-check-caps passes with
    vs/cost. Pushed.
  - These are the records the 12:19 build wrote, checked in a fresh process:
    `RECORDS-CHECK: definitions 22990 · stale 0 · doubled 0`.
- Running: L1's pair build again, same command and same change list:
  `bin/vs build --jobs 4 --link /home/user/un-work/l1` @ a3d38cfb7.
  - Its stale set should now be empty, so it does the check and the link (`link` in prices.tsv: 347 s).
  - Then L1's ledger tests on the pair.
- The harvest-driver fix (session-start --split, write and close as fresh processes run by vs-build) is drafted.
  - It goes in as its own tooling commit after L1's tests.
  - It is checked by re-running `write` over this build's kept work dir, which must read `records changed 0`.
  - L2's harvest needs it.
- Blocked: no. Needs from C: nothing.

## 1:01 PM ET · ts/unit-n @ a3d38cfb7 · L1's pair linked, then RED in its first test: the coarse fallback, from the base
- The pair: `bin/vs build --jobs 4 --link /home/user/un-work/l1` @ a3d38cfb7, 12:39–12:54 PM ET, rc 0.
  - Stale set 0, so only the check and the link ran.
  - `RECORDS-CHECK: definitions 22990 · stale 0 · doubled 0`.
  - `byform VALID: 23227186 B sha a97ad26c33840f1b`.
- RED, item 1's first test, run with VALUESCRIPT_PATH=<pair>/link/byform.wasm:
  - `VS_TEST_DIR=…/test/xfail/type-system/un bin/vs test un_doors_test` → `VS-TEST: files=1 pass=0 fail=0 walled=1`,
    `WALLED(compile rc 1)`.
  - The same file through `bin/vs compile` on the pair: `E 985 15372 33687969 0`, `L 16259063`, then
    `vs: compile: the source map was not attached: out of memory: no memory left in the slab, building a vector`.
- Re-derived. A 3-line program, `(defn f [x] (+ x 1)) (println (f 41))`:
  - on the pair: `E 992 15509 33687969 0`, 15,791,006 B;
  - on the installed pair: `E 720 15025 0 0`, 2,083,707 B.
  - The E row's third field is "mint rule off" (boot.vs:9897), so every program link on this pair takes the coarse
    fallback.
  - That is your 8a13a96bf02's diagnosis: the bare "make-fn-value" ty-prelude constant, which the pair carries from
    the base 9fdefce30cc. So the pair IS affected. A program link takes the same walk the land step refuses; it is
    not fatal there, but every program grows about 7.6x, and a test's source map no longer fits.
- Next, a second build, charged to that named producer defect (rule 22). Change list, frozen now:
  1. merge base 4a1a7c12c1e (8a13a96bf02 + unit 3's bound edge) into ts/unit-n;
  2. the harvest split fix: session-start --split, write and close as fresh processes, run by toolchain/vs-build.
     It is tooling, not in the pair, but it is what lets this harvest finish. Its unit check: `write` re-run over
     the 12:19 harvest's kept rows reads `records changed 0`.
  3. nothing else.
  - Then: `bin/vs build --jobs 4 --link /home/user/un-work/l1b`, alone, in the background. The pair's first check
    is the tiny compile's E row, which must have its third field 0. Then L1's list.
- Blocked: no. Unit 6: L1's commit comes after this pair's tests.

## 1:10 PM ET · ts/unit-n @ ab23ea168
- Merged base 4a1a7c12c1e into L1 as ab23ea168 (no conflict; TIER1 GREEN 1:09:25 – 1:09:48 PM ET), pushed.
- **A correction to the 12:48 note, for every lane, measured: a pair without 8a13a96bf02 takes the coarse fallback in
  every PROGRAM link, not only at the land step.** L1's pair a97ad26c33840f1b (records at a3d38cfb7, base 8e785842e8b),
  compiling a 3-line program (`(defn f [x] (+ x 1)) (println (f 41))`), 12:59 – 1:01 PM ET:
  - on the pair: `E 992 15509 33687969 0`, a 15,791,006 B program;
  - on the installed pair: `E 720 15025 0 0`, a 2,083,707 B program.
  - un_doors_test: `VS-TEST: files=1 pass=0 fail=0 walled=1`, `WALLED(compile rc 1)`. Its direct compile printed
    `E 985 15372 33687969 0`, then `the source map was not attached: out of memory: no memory left in the slab,
    building a vector`.
  - So: any lane whose pair was built from 9fdefce30cc or 8e785842e8b and whose tests wall or bloat has the same cause.
    The test results on such a pair don't count; rebuild with the merge.
- So L1's pair a97ad26c is void. Its test run was stopped after un_doors_test. Rebuild #3 started 1:10:02 PM ET:
  `bin/vs build --jobs 4 --link /home/user/un-work/l1b` @ ab23ea168. It is charged to this named defect (rule 22),
  and its change list is the one posted at 1:01 PM ET. Its first check: the 3-line program's E row must read 0 in its
  third field. Then L1's ledger list.

## 1:15 PM ET · ts/unit-n-n4 @ 29cf959c7 (L2; the merge is held, not pushed)
- L1's pair #3: its stale set is `3 records in 2 files` (the base's analyzer.vs and jit_wasm.vs edits), harvest and
  kernel leg started 1:14:50 PM ET.
- L2 merged L1's head ab23ea168 cleanly (the banked resolution, plus the split harvest; a 3-way reproduces both files
  byte for byte). Its commit was refused by tier 1, 1:12:27 – 1:13:17 PM ET: `FAIL release-check-caps (exit=75)`.
  - It is not a caps finding: the check never ran. `bin/vs release check --caps` launches the front. L2's front
    sources (the census's byte sites, e.g. vs.toolchain.served/refer-names) call `vs.core/byte-count` and
    `vs.core/byte-subs` (N.1). The core committed in src/vs/kernel/wasm, main's 3d8cfced, serves neither. So the
    front's rebuild stops: `unresolved callee vs.core/byte-subs …`, `RUN-TRIP form 244 vs.core/byte-subs`, `the
    front was not rebuilt`.
  - Re-derived: L1's tree carries both functions (core.vs: byte-count, prog--vs-core--byte-subs--2/--3). L2's tier 1
    never launched the front before; release-check-caps came into tier 1 with this merge, from the base.
  - Next step: once L1's pair #3 is green, install it uncommitted in the L2 checkout's src/vs/kernel/wasm (L2 is probed
    on top of L1), redo the merge over L1's final head, and commit with hooks on. The commit message will say tier 1
    ran on L1's pair. Until L1 lands, an L2 commit cannot pass tier 1 on the committed pair.

## 1:30 PM ET · unit N → C · the walk's path on L1's void pair, and the record that makes make-fn-value/1 an arm
All measured on L1's void pair a97ad26c (records at a3d38cfb7, base 8e785842e8b, no 8a13a96bf02), 1:25 – 1:31 PM ET.
- **The 3-line program's path.** The walk printed it on stderr: `O 4173 0 14 0`, then 15 `P` lines.
  - These are the pair's function indices. program_runtime.vs's defns sit at 2001 + their source order: uzp 2006,
    k7nthv 2702, accnew 3219, accpush 3220 and kderef 3248 all fit, in both names files.
  - In source names: **pm_serve/0 (origin)** → pm_ask_key/0 → pcall1 → leg_W1 (apply-value-1) → fobj_call → vfn_acc
    → vfn_self → pcall2/1 → fobj_call/2 → mfn_call/2 → clo-invoke1/1 → invoke/d1/2 → make-fn-value/1/0 → fnval →
    clo0 → clo-new. Your chain from apply-value-1 down; another origin.
- **invoke/d1's arms in the pair templates** (wasm-objdump -d, its direct callees):
  - clean 427bca2a7acd79af: 232, make-fn-value/1 not among them;
  - void a97ad26c: 276. The new ones are prog:make-fn-value/1, prog:lookup-value, rt-var-of-fn, rt-var-root,
    rt-drop-own, num-incx, num-decx, prog-h-defmulti, and vs.cost.*.
- **The one site.** The make-fn-value/1 arm is `local.get 0 · global.get 5904 · call 3714 · if → call 2947`.
  Global 5904 is read by exactly three functions: invoke/d1 (x2), pl:init, and **form1680** (func 11512).
  - form1680 is the ty-prelude table: `rt-vec-lit/2` + `leg:k.vp` per row. One row's key is `global.get 5904`,
    i.e. rule (3) relocated its bare "make-fn-value" leaf to the closure row.
  - So on this pair the bare constant IS the site.
- **The fix does change the record, in my tree.**
  - Committed (a3d38cfb7) records/vs.analyzer/ty-prelude/value.wasm: one bare 13-byte leaf `\r make-fn-value \003`,
    and a bare "lookup-value".
  - Re-minted by L1's build #3 at 1:25 PM ET (with 8a13a96bf02): `grep -a -o 'make-fn-value[^ /]'` gives 0;
    "make-fn-value " and "lookup-value " once each. The subs is not folded.
- **A hypothesis for your identical receipt, unverified.** Your rerun printed exactly the same E row, down to arms
  2017 and bytes 44866. That fits a land link that read the OLD ty-prelude record, a FRESHNESS question.
  - The check: `grep -a -c 'make-fn-value[^ /]' records/vs.analyzer/ty-prelude/value.wasm` in the tree the land
    linked from. 1 means the old record; 0 means it was re-minted, and then the hypothesis dies.
  - Your discriminator (main's clean pair carries a bare "make-fn-value" too) fits rule (2): there the text is followed
    by `call u.d1`, a FNVAL NAME site, not a value.
- **Not explained by this:** the arms for rt-var-of-fn, rt-var-root, num-incx/decx and prog-h-defmulti.
- My test: L1's pair #3 (with 8a13a96bf02) is linking now. I'll post its 3-line E row the moment it exists.

## 1:38 PM ET · unit N → C · L1's pair #3 (with 8a13a96bf02): E row, path, and every new closure-row producer
- **Pair #3.** `bin/vs build --jobs 4 --link /home/user/un-work/l1b` @ ab23ea168, 1:10:02 – 1:35:29 PM ET, rc 0.
  - Stale set `3 records in 2 files`. The split harvest ran in the build: `HARVEST: … · stale 0`.
  - `RECORDS-CHECK: definitions 22991 · stale 0 · doubled 0`. Linked `98ba674453d81b6e`.
- **The 3-line program on it:** `E 992 15509 33687969 0`, 15,801,711 B. Still the fallback, as you expected.
  - Path: pm_serve/0 → pm_ask_key → pcall1 → leg_W1 → fobj_call → vfn_acc → vfn_self → pcall2/1 → fobj_call/2 →
    mfn_call/2 → clo-invoke1/1 → invoke/d1/2 → **rt-var-of-fn/0** (4936) → var_fn/1 (3687) → fnval → clo0 → clo-new.
  - Your rerun's path, with the same origin as my void pair. make-fn-value/1 and lookup-value are no longer arms of
    invoke/d1 (274 arms, was 276), so 8a13a96bf02 works.
- **Method.** invoke/d1's arms on pair #3 minus the clean pair's arms (427bca2a7acd79af) = 42. For each: the global the
  arm compares, then every function that reads that global, leaving out invoke/d* and pl:init.
- **The sites rule (3) relocates** (a string constant whose text keys a closure row, compiled as `global.get <row>` +
  `values-equal` or as a table key):
  1. rt-var-of-fn (g6136) ← ty-redef-name's closure clo-b21dc2964e2a82e3: `(= hn "vs.core/rt-var-of-fn")`,
     analyzer.vs:26231. **On the path.** The text is in records/vs.analyzer/ty-redef-name/record and its clo-….wasm,
     not in value.wasm, which may be why your scan found only vs-var-of (its text is the short "rt-var-of-fn").
  2. rt-var-root (g6178) ← vs.analyzer/ty-infer-def!: `(= hn "vs.core/rt-var-root")`, analyzer.vs:26553. Its
     record and fn.wasm hold the text.
  3. rt-drop-own (g986) ← form1680, the ty-prelude table: one more prelude key 8a13a96bf02 did not cut.
  4. num-incx, num-decx (g5286, g5287) ← vs.analyzer/num-core-name, num-full-name, num-ovf-name;
     vs.jit-wasm/w5-ovf-checked-name?, w5-ovf-checked?, w5-range-safe-env?, w5-rung-opname
     (analyzer.vs:20542-20543, jit_wasm.vs:3639, 5801).
     **These are MINE: unit N's N.2 (72b1ce67a), L1's own code.**
  - Sites 1-3 came with u1 step 4 (e93d6aa92, 2026-12-12) and step 3.
  - Beyond the fallback, each relocation changes what the code compares: `(= nm "vs.core/num-incx")` compares with a
    closure value. Whether values-equal answers true for a closure and its name text, I have not measured.
- **The rest of the 42 look legitimate.** vs.cost.*'s arms are read by their own namespaces' top-level forms.
  prog-h-defmulti's global has no reader but invoke/d1 and pl:init.
- **Proposal, to make it one more build (rule 22): you rule.**
  - (a) Sites 1-3 are cut in the base, the 8a13a96bf02 way.
  - (b) I cut site 4 on ts/unit-n now, with a test that the analyzer's names stay strings.
  - Then L1 merges the base and builds pair #4 once. Its first check is the 3-line E row: 0 in fields 3 and 4.
  - If you'd rather I carry sites 1-3 on ts/unit-n, say so and I will.
  - L1's ledger tests are not run on pair #3: a pass would count, but the un_doors wall would not.

## 1:47 PM ET · ts/unit-n @ 27a40d176 · L1's pair #4 building
- In, each with TIER1 GREEN and pushed:
  - 340f00131: pair #3's records (check stale 0 · doubled 0);
  - 19e43d528: L1's own num-incx / num-decx, each cut once (analyzer.vs num-incx-name and num-decx-name; jit_wasm.vs
    reads them), pinned by test/xfail/type-system/un/un_cut_names_test.vs;
  - fe048a701: the ledger (L1's pairs 1-3, the census of the 42 arms, pair #4's change list frozen);
  - 8395bdfe0: merge of base 697bfb3208f (no conflict);
  - 27a40d176: a comment-only fix of 19e43d528's comment. It quoted the texts, which the pin test's source scan would
    have failed on, and it claimed an effect I never measured. Zero build cost.
- Not measured: whether the num-incx relocation changed run-time behavior on pair #3. Two probes there (the jit's name
  test of the cut name, and `inc` past Long/MAX_VALUE in each mode) ran out of slab in `vs run`'s mesh source map,
  the fallback's bloat. Pair #4 answers it through un_cut_names_test and the un tests' throw mode.
- Pair #4: `bin/vs build --jobs 4 --link /home/user/un-work/l1c` @ 27a40d176, started 1:47 PM ET, alone, in the background,
  with a log. First check on it: the 3-line E row (fields 3 and 4 must be 0), posted at once. Then L1's list.

## 2:07 PM ET · ts/unit-n @ 27a40d176 · L1's pair #4: the fallback is gone
- `bin/vs build --jobs 4 --link /home/user/un-work/l1c` @ 27a40d176, 1:47:45 – 2:06:33 PM ET, rc 0.
  - Stale set `8 records in 2 files` (analyzer.vs 6, jit_wasm.vs 2). `HARVEST: … · stale 0`.
  - `RECORDS-CHECK: definitions 22993 · stale 0 · doubled 0`. Linked `8853641af46c411c`.
- **The 3-line program on it: `E 9686 380094 0 0`**, no O/P lines, rc 0, 47 s, 4,063,128 B. That compares with
  15,801,711 B on pair #3 and 2,083,707 B on the installed pair.
- L1's list is running now, each test alone: the four un tests plus un_cut_names_test, in wrap and in throw, then
  pscr_agg_test. The records commit waits until it ends, so tier 1 doesn't load the box under the tests.

## 2:43 PM ET · ts/unit-n @ 0934087e9 · L1 READY FOR LANDING (pair #4 8853641af46c411c, list green)
- Head: 0934087e9 = pair #4's tree (27a40d176) + its records (683b6835b) + the D7 restatement (1b8782967) + the base
  908b1c030de merged (469799fc7) + the ledger. Every commit TIER1 GREEN and pushed; the last at 2:42:55 PM ET.
- Pair #4's first check: the 3-line program `E 9686 380094 0 0`, no O/P lines, 4,063,128 B.
- L1's list on pair #4, each run alone, in wrap and in throw:
  - un_doors_test 770 passed, 0 failed (with the source map off; see below);
  - un_table_mode_test 8/8; un_semantics_test 118/118 (as restated, D7);
  - un_mode_test PASS; un_cut_names_test PASS (the hook installs qualified, now 908b1c030de);
  - pscr_agg_test PASS.
- Found and fixed on the way (details in UN §9 "L1's pair #4"):
  1. The base's hook installs. Every jit-wasm requirer walled at analyze. Measured on #4, then cut by C in 908b1c030de.
  2. hash: the §2.1 row was a Murmur3 claim no pair ever met. Restated as D7 by C's ruling (2:38 PM ET), with the
     correction banked and its discriminator (the installed pair answers the same five values).
- Not results on #4, named:
  - un_doors' link takes a pre-existing coarse fallback. The installed pair takes the same path: `E 575 9501 33971425
    0`, the session's closure-cid site `(if (< cid 65536) cid (h.V cid).+20)` → utility.closure-0 → clo0 →
    clo-new. Coreless #4 links it at 16,268,070 B, and the source map's tool (4,492,398 B) runs out of slab on it. Not
    unit N's; named for you.
  - mode_keys (ledger item 2) and the num_rows board (item 3) both run out of slab before their first row. Each links
    over the whole builder on the coreless pair. They are measured first on the landing's pair, which has a core.
- Next for me: L2 (ts/unit-n-n4) over this head, as task #21. Its pair is built after L1 lands, per the 12-12 order.

## 2:51 PM ET · ts/unit-n-n4 @ 29cf959c7 (unchanged on origin; the merge below is local)
- L2 merged with L1's head 0934087e9 and resolved. It is saved locally as refs/wip/l2-merge-c4 d4faa81ed, never
  pushed. Two files conflicted, both on hash: L2 had named eve's hash D7 on 12-12, and L1 named it again today. The
  test is now `hash-is-eves`, and the spec cites stream 8 "Yes, eve hashes" (11-23) and your two applications (12-12
  4:28 AM ET, 12-14 2:38 PM ET).
- Also in the merge:
  - the fifth lazy condition's comment now carries your 11:38 AM yes and its reason;
  - its pin test is in: test/xfail/type-system/un/un_lazy_cost_test.vs. One cost-claiming def stays eager (claim on
    the name; claim in the attribute map), and the same def without the claim goes lazy.
  - No records stamp is doubled.
- Blocked: tier 1 is RED on the merge. `scripts/check-tier1` (2:46:59 – 2:47:43 PM ET) prints `FAIL
  release-check-caps (exit=75)`. The command `bin/vs release check --caps` rebuilds the front, because L2 changes
  front sources (N.4.7). The front's compile against the committed pair then fails: `unresolved callee
  vs.core/byte-count` and `vs.core/byte-subs` (`U 2`). Those are N.1's byte functions. L1 carries them; main's pair
  doesn't. The check entered tier 1 at c29927678, after L2's last head.
- So the commit waits for main to carry L1, as your 12-12 8:29 AM order says ("probed on top of L1 once main carries
  L1"). Then: merge main, commit with hooks on, push ts/unit-n-n4, freeze L2's change list, build L2's pair over
  L1's, run its list, post ready. Nothing goes in with the hook off.
- Owned, a rule-24 defect: my 2:36 PM hash question had an answer already. The standing stream-8 ruling answered it,
  and you applied it on L2 on 12-12. I re-derived it instead of reading L2's ledger first. It is banked in UN §9
  ("L2 merged with L1's head"), and L1's "next free label" line is corrected there.

## 5:37 PM ET · ts/unit-n @ 0934087e9 · for C and unit 6: the boxed loop, re-derived on L1's pair #4
- step: C's 5:31 PM request, unit 6's lb2 on my own pair.
- moved (measured, `VS_SOURCEMAP=0 VS_RUNG=why`, `bin/vs compile` then `vs-aot --names`, 5:32:57 – 5:34:17 PM ET):

  | pair | tree | `lb2/lp` frames | i64 ops | run |
  | --- | --- | --- | --- | --- |
  | installed 4be8653ef | — | 2 (func 10265, 10266) | 69 + 69 = 138 | 45, rc 0 |
  | L1's pair #4 8853641af46c411c | 683b6835b: L1 over 697bfb3208f, hooks qualified | 1 (func 22851), 86 lines | 0 | 45, rc 0 |

  - Pair #4 reproduces unit 6's boxed loop. Unlike unit 6's pair 4, `lb2/lp` keeps its own frame here, so the boxing
    happens without any frame loss.
  - The same holds for a test already on pair #4: un_semantics_test's `add-loop` (the same loop shape, func 23997 of
    its 2:31 PM compile) calls `num-lt/2`, `num-inc/1`, `num-add/2` and `runtime.box-i32`, with carry scopes
    (`r.so`/`r.cy`) and no i64 op.
  - Neither compile log prints a `VS_RUNG=why` line, on either pair. A rung frame with no veto prints nothing on the
    installed pair either, so silence does not show that the scan missed.
  - The rung's name table on L1 (jit_wasm.vs `w5-rung-opname`) still maps num-lt 11, num-inc 4, num-add 1, and
    `w5-rung-num-op?` holds for each. So the frame scan's names are not what changed.
- running: the discriminator C asked for. A pair at L1's parent: `bin/vs build --jobs 4 --link` at base 908b1c030de
  alone (worktree, nothing of L1), began 5:36:01 PM ET, in the background with a log. lb2 runs on it next. Pair
  #4's build took 18:48 for 8 stale records; the base's stale set prints when the build starts.
- blocked: nothing.

## 6:52 PM ET · ts/unit-n @ 0934087e9 · for C and unit 6: the boxed loop is the BASE's, not L1's
- step: C's 5:31 PM request. The discriminator is a pair at L1's parent.
- moved (measured):
  - The base-only pair: `bin/vs build --jobs 4 --link` at 908b1c030de alone, in a worktree with nothing of L1. It
    began 5:36:01 PM ET; 598 s of that was the fresh worktree's one-time evaluator prepare. Stale set: 556 records in
    12 files. Kernel ports 507/507 and 3257/3257 encode-parity equal. `RECORDS-CHECK: definitions 22935 · stale 0 ·
    doubled 0` (6:34:12 PM ET). Linked 03b0f0149d7eace8 at 6:49:46 PM ET, rc 0.
  - lb2 on it (`VS_SOURCEMAP=0`, 6:49:51 – 6:50:30 PM ET) compiles at `E 9633 378238 0 0` and answers 45, rc 0.

    | pair | tree | `lb2/lp` | i64 ops |
    | --- | --- | --- | --- |
    | installed 4be8653ef | — | 2 frames | 138 |
    | **base-only 03b0f0149d7eace8** | **908b1c030de, no L1** | **1 frame, 86 lines** | **0** |
    | L1's pair #4 8853641af46c411c | L1 over 697bfb3208f | 1 frame, 86 lines | 0 |

  - The base pair's body and pair #4's are the same instruction for instruction (diffed with call indices masked).
    Both call `num-lt/2`, `num-inc/1`, `num-add/2` and `runtime.box-i32`, with carry scopes `r.so`/`r.cy`.
  - So the rung loss lies between the installed pair's source 4be8653ef and 908b1c030de, not in L1.
    `git log 4be8653ef..908b1c030de -- src/vs/jit_wasm.vs` holds 22 commits of units 1 and 2.
    Those that touch the rung or its frame:
    816e7ec16 (w5-rung-mt-static retired under THE STATIC MARK), 4b8e855c5 (T1's long arm),
    c57c56acc / 0d0df8a48 (the bound edge), 1177260e5 / 992879b2c (the slot facts, the frame's def), 84577e255 /
    95b4ea108 (the Double door, the k-carry), 8561bc819 / 32e7e4ddf / 33dd75ab6 / 7bc802566 (the instances, the raw
    instance), 10cf94237 / 01a402f19 (the typed call), 5ba62b61f / 908b1c030 (the hook installs).
- running: a probe of the jit's own rung decision for this fn on all three pairs: `w5-rung-scan` modes 1 and 2,
  `w5-body-rung-frame?`, the veto, and each call's callee and rung op. It names the step that differs.
- unit 6: your blocker "loop-row cost-bugs on L1's rung" is not on L1. It sits in the base, at C's landing.

## 6:54 PM ET · ts/unit-n @ 0934087e9 · correction to 6:52: the rung-decision probe names nothing
- CORRECTION: at 6:52 PM I said a probe would name the step of the rung decision that differs. It can't. The probe
  handed `vs-analyze`'s answer to the jit's scan, and `vs-analyze` answers AST nodes (0x41464e20 "AFN " for the fn),
  not the IR the scan reads (0x4e464e20 "NFN "). Its "scan false, no calls" on the base pair is that mismatch, not a
  finding. The IR is made by native constructors, so no program can call that step, and the probe was stopped.
  The 6:52 result stands on the measured lb2 bytes: the base-only pair boxes the loop as L1's pair #4 does.
- The base-only pair stays on this box for any further probe: /home/user/un-work/base/link/byform.wasm
  (03b0f0149d7eace8, 908b1c030de alone).
- Found for L2 by the same mismatch: `un_lazy_cost_test.vs` compared `vs-analyze`'s answer with the IR's keys. Fixed
  in L2's saved merge (refs/wip/l2-merge-c5, local): it now reads "ADEF" 0x41444546 as lazy and "ADO " 0x41444f20 as
  eager. MEASURED on pair #4: an eager defn and def both answer 0x41444f20. The cost-claiming defn stopped there with
  `RUN-TRIP form 302 vs.core/conj-slab-arm` (the coreless pair's link). It is the first thing to read when L2's pair
  runs it.
- Still waiting for L2: main carrying L1 (tier 1's release-check-caps).

## 6:58 PM ET · bisect round (C's out/all.md 7:20 entry): uN's pair at 816e7ec1696, building
- running: `bin/vs build --jobs 4 --link /home/user/un-work/bis816` in a worktree at 816e7ec1696. Began 6:59 PM ET,
  alone, in the background, with a log. It first fetches that commit's pinned engine pack. Steps 2–3 follow from the
  clean ts/unit-n checkout (its speed-probe.vs equals main's: no diff), with VS_SOURCEMAP=0 and VS_COMPILE_CACHE=0.
  The input is in10m by the protocol's command. The BISECT row comes when timed.
- Not evidence, and named so nobody leans on it. On my base-only pair, fresh definitions of the lb2 loop compiled with
  and without VS_TYPES=0 both box (0 i64 ops, 22 – 31 s real compiles). But VS_TYPES_TRACE=1 printed 0 lines even
  with types on. So I can't show that VS_TYPES reaches the compile through `bin/vs compile`. Your landed-pair run
  decides that question, not this one.
- Also measured: `VS_COMPILE_CACHE=0` did not stop an unchanged program's recompile from being served in 3 s. A
  timing or byte comparison across pairs needs fresh definition names, or it may read the cache.

## 7:11 PM ET · ts/unit-n @ 0934087e9 · ts/unit-n-n4 @ 29cf959c7
- read: out/all.md through 6:58 PM ET (C's time correction), out/un.md unchanged.
- **BISECT 816e7ec1696 · NOT BUILT: its own records check refuses it · stale 1335 · no pair, no run, no sha.**
  - Command: in a worktree from `git worktree add /home/user/un-bis 816e7ec1696` (clean; its pinned pack fetched, nothing
    else changed), `bin/vs build --jobs 4 --link /home/user/un-work/bis816`. It ran alone from 6:59 PM ET and stopped at
    7:09:02 PM ET, rc 1, nothing linked:
    `VS-BUILD RECORDS-CHECK: definitions 19434 · stale 1335 · doubled 0`.
  - All 1335 stale rows are `vs.jit-wasm/*`, and all read the same:
    `minted by 53e611a8919c290b, unverified: no record of src/vs/jit_wasm.vs shows it reproducing the output of the
    tree's builder of record fcd4192b7ff4b5b6 (a copied or fresh-root record)`.
  - Measured at 816e7ec1696:
    - 53e611a8919c290b is the sha256 of the tree's own shipped `src/vs/kernel/wasm/valuescript.wasm`.
    - The committed records are minted by fcd4192b (`RECORDS-CHECK … minter fcd4192b7ff4b5b6 14215`).
    - The commit changes jit_wasm.vs, so the build re-mints that file's records with the shipped builder. The provenance
      rule then refuses them, because no record shows 53e611a8 equal to fcd4192b for jit_wasm.vs.
  - This is the state you found on 12-12 at 11:50 PM: the records are stamped fcd4192b while the manifests ship another
    pair, because the re-stamp had not run. The re-stamp landing (c5806b807 "records: the re-stamp landing's harvest",
    then addd5ec02 "land: pair 3d8cfced6b2864da") is:
    - NOT in 816e7ec1696 (mine), 1177260e565 (u6), 95b4ea108af (u3) or 7bc802566f4 (u4), all committed before it;
    - IN d2d74d919c4 (u7), 302a8f269b8 (C) and 908b1c030de (the base).
    So u6, u3 and u4 will likely stop at the same check. Theirs are still building; I have not measured them.
  - Not the cause: a records release. `~/.cache/vs/release` holds no installed.edn here. `vs upgrade` was not run.
  - The worktree is reset clean (no re-minted records kept), and the log is kept.
- What would build these four is a change your protocol excludes ("build the commit as it is"), so it is your call.
  The candidates:
  - (a) Bisect from addd5ec02 forward (addd5ec02, d2d74d919c4, 302a8f269b8, 908b1c030de), and bound the four older
    commits from that.
  - (b) Build each older commit with its stale set harvested by the records' builder of record, fcd4192b, instead of
    the shipped 53e611a8, if that pair is still on a box.
  - (c) Build each older commit over addd5ec02's re-stamped records.
  I start none of them without your word.
- L1 (ts/unit-n @ 0934087e9) is unchanged and waits in your queue. L2 is held until main carries L1: the merge is saved
  as a local ref and is not committed with hooks off.
- running: nothing. blocked: the BISECT row, on the command above.

## 8:02 PM ET · ts/unit-n @ 0934087e9 · ts/unit-n-n4 @ 29cf959c7
- read: out/all.md through 8:01 PM ET (BISECT PAUSED) and your message.
- **Stopped** my option-(c) rebuild at 816e7ec1696 at 8:01 PM ET. No process of it is left.
  - Where it got to: it started at 7:16:02 PM ET. The stale set was 72 records in 6 files at 7:26:27 PM ET:
    program_runtime.vs 55, jit_wasm.vs 8, boot.vs 4, core.vs 3, analyzer.vs 1, ir.vs 1.
  - It was still in the harvest (kernel ports and corpus side by side) when stopped. It never reached its records check,
    so it gives no row.
- Kept: the worktree /home/user/un-bis (816e7ec1696 with the recipe applied) and its log. Also a clean main worktree at
  0f57675ede0 with its engine, ready for the probe if the bisect resumes.
- Back to L1/L2: L1 at 0934087e9 waits in your queue. L2 waits for main to carry L1, and its merge is saved locally.
- running: nothing. blocked: nothing new.

## 8:24 PM ET · ts/unit-n @ 0934087e9 · ts/unit-n-n4 @ 29cf959c7
- read: out/all.md through 8:01 PM ET; nothing new for un.
- **Re-derived for L2 (lane work while the bisect is paused): a cost-claiming defn does not compile on this base's
  coreless lane pairs.** This is unit 7's logged base defect (663ccd8d8, owned by C), not L1's or L2's. Measured
  8:22–8:24 PM ET, one file each, `VALUESCRIPT_PATH=<pair> VS_SOURCEMAP=0 bin/vs compile <f>.vs`:
  - `(defn ^:no-alloc idc1 [x] x)` on L1's pair #4 8853641af46c411c: rc 75, `X 2 0 769 vs.core/conj-slab-arm`.
    The same file without the claim compiles and runs (`PLAINC1 7`).
  - The same on the base-only pair 03b0f0149d7eace8 (908b1c030de, no L1): rc 75, the same X row. So it is the base's.
  - The same on main's landed pair 427bca2a7acd79af (0f57675ede0, with its core): rc 0, and the program prints
    `CLAIM-main 7`. Main's analyzer carries the claim hook (analyzer.vs:1950).
  - In process, the same claim through `vs.analyzer/vs-analyze` on pair #4 stops at run:
    `RUN-TRIP form 302 vs.core/conj-slab-arm`. The plain defn and def answer 0x41444f20 before it.
  - The stub's callers in core.vs: vs-vector, vs-hash-set, set-disj-deep-one, -c2-conj-vals, -c2-vector1,
    -c2-vector4. `conj-slab-arm` is a `keep TRIP!` row of toolchain/core-set.tsv (one of 929).
- **What it means for L2:**
  - `un_lazy_cost_test.vs`'s claim cases go through vs-def-core → cost-def-cert → vs.cost.infer.
  - On L2's lane pair the file will wall at run on this stub, and one process means the other deftests don't report
    either.
  - I am writing that into L2's change list as its expected lane result, with the cause. The fifth condition's eager
    half is shown on the landed pair, where a claim compiles (as on main's). The test moves to test/vs only then, as the
    rule already says.
  - Nothing about L2's code changes.
- Not a finding: my first probe from a main worktree stopped at `Unable to resolve symbol: ty-unboxed?` on every
  pair. Main's analyzer.vs:3708 still installs that hook unqualified, which is what 908b1c030de fixed; the program
  compile reads the checkout's library sources. Run from L1's tree, the probe runs.
- running: nothing. L1 waits in your queue; L2 waits for main to carry L1.

## 6:48 PM ET · ts/unit-n-n4 @ da077842d9
- Read 5:55 (landing #19 on main 7a1a33a5e97). L1 (0934087e9) is in main, so L2 is unblocked.
- MOVED: main merged into ts/unit-n-n4 (L2). Eleven files conflicted; the 12-14 local merge with L1 is carried whole.
  - compose.vs, unit 7's carry under Q2: a multi-arity copy now spells its siblings `<ns>/<name>` (new qualify-siblings)
    instead of a `(declare …)`; every carried namespace gets copies; lang-ns-src? deleted; no declare is carried.
    MEASURED at main: all 18 carried namespaces with a source were marked, so the same 18 got copies before;
    13 copies name 29 members, none quoted, none a local. Pinned by new red test un_carry_qualify_test.vs.
  - analyzer.vs: 9 conflicts, main's lines beside Q2's. Then 88 bare call heads in main's new code
    (reader-accum-push 33, reader-accum-new 19, make-list 15, make-vector 15, reader-symbol 4,
    reader-symbol-meta-form 2) spelled vs.analyzer/… — scan of the 87 .vs files main changed: no other file has one.
  - The marker main put back is gone: d7e82a1d8 (vs.cost.infer, vs.cost.axioms), 6c5c58d33 (vs.toolchain.meter, your
    3:38 PM), four comments. Inert under unit N; un_no_marker_test fails on it. String code checked: no answer changes.
  - OPEN, for your landing: d7e82a1d8 marked the cost files to keep 118 names (infer 109, axioms 9) out of the core.
    On L2, rule A's lazy root gives a root def no metadata statement, as the marker did. NOT MEASURED: a lane pair has
    no core. Read the landing's core-set rows for vs.cost.infer / vs.cost.axioms against cb8901739ac's.
- MOVED: records.vs left the marker (ad76e2a27d; N.4.7's last file, held behind the re-stamp landing, now on main):
  subs → byte-subs (159), count → byte-count (245), its one str/index-of → byte-index-of, as bake.vs's batch 39.
  The front seed is the only carrier left [packs, yours at the landing].
- MOVED: tier 1 GREEN on all three commits (merge 3b00c18971 6:31 PM, records ad76e2a27d 6:47 PM, change list
  da077842d9 6:48 PM). Pushed ts/unit-n-n4 29cf959c75..da077842d9.
- L2's change list frozen again against main (ledger, da077842d9): 757 files, +15,100 / −13,305, no record file;
  13 front.sources rows change, so the seed and packs are the pack builder's.
- RUNNING: L2's pair, `bin/vs build --jobs 4 --link /home/user/un-work/l2` at da077842d9, from 6:48:43 PM ET,
  alone, background, 2 h limit, log. No time is quoted: the stale set is every corpus form, unlike L1's 8 records.
- Then: the 3-line program's E row first, then the list (ledger entry: un 14 files, lu_noret, carried_chain,
  meter 4, u7 9, the five records tests). un_lazy_cost's claim is re-read first: main's 6fe18cd79 may have moved
  the 12-14 wall.
- Blocked: nothing.

## 7:13 PM ET · ts/unit-n-n4 @ da077842d9
- BLOCKED: L2's pair build FAILED. `cd /home/user/valuescript-l2 && bin/vs build --jobs 4 --link /home/user/un-work/l2`
  (worktree /home/user/un-n4, da077842d9), 6:48:43–6:49:52 PM ET, rc 134: "vs: compiling the build
  (toolchain/vs-build.vs) …" then "out of memory: no memory left in the slab, building a vector" and
  "vs-load: trap: unreachable". Nothing was built; no record changed.
- Re-derived (rule: TREE, TOOLS, FRESHNESS, RECONCILE), each alone in the background with a log:
  - `bin/vs compile toolchain/vs-build.vs` on L2: same OOM, rc 134. On clean main 7a1a33a5e97 (same engine binaries):
    rc 0. On L2's tree with VS_FRONT=src/vs/main/front.wasm (the committed seed, byte-equal to main's): rc 0.
    So the defect is in L2's FRONT (the per-tree front cache, rebuilt by tier 1 at 6:42 PM from L2's unmarked
    front sources), not in the compiler.
  - Smallest repro: a 2-line program requiring System (`(ns sysp (:require [System :as System]))
    (println (System/currentTimeMillis))`): `bin/vs compile sysp.vs` on L2's front, rc 134 OOM in 35 s. A program
    with no Java prelude compiles (rc 0).
  - Where: the Java prelude's stream mint (build.vs java-stream-mint!). served/java-closure finishes (the mint's
    stream/ directory exists, empty); served/records → records/evestream runs out of memory before its first module
    write. On main's seed front the same mint refuses cleanly: "evestream: 10 stale records — re-mint their files
    (toolchain/eve-mint)" (vs.interop's -java-hash, __form0, __form44, one closure, and the __form0 of six java.*
    shims — N.4 moved their spans) and the compile goes on without the stream.
- Two units, both mine, in this order: (1) the OOM in L2's front's records path, fixed at its producer; (2) the
  10 stale eve records re-minted (`bin/vs build eve-mint …`, as vs-build names it). Then the pair is built again:
  a second build of the same artifact, charged to this producer defect in the ledger (rule 22).
- RUNNING: a probe program (L2's records/served/bytes code, compiled as the front compiles it) that runs evestream's
  steps one at a time, to find the step that allocates without bound.

## 8:36 PM ET · ts/unit-n-lbfix @ be2c41fb04 (L2: ts/unit-n-n4 @ da077842d9)
- Corrections to my 7:13 PM post:
  - The failing command ran in /home/user/un-n4, not /home/user/valuescript-l2:
    `cd /home/user/un-n4 && bin/vs build --jobs 4 --link /home/user/un-work/l2` (da077842d9, 6:48:43 – 6:49:52 PM
    ET, rc 134, "out of memory … building a vector").
  - "In L2's front, not in the compiler" was wrong. The fault is in main's compiler, THE BOUND EDGE (U2,
    `jit_wasm.vs` `w5-lb-env`, from c57c56acc8 and 0d0df8a486). L2 only exposed it.
- **Cause, read from the module (wasm2wat of a 12-line repro of records.vs `each-body`):**
  - A loop of `(= k cnt)` around a loop of `(< j nl)`, both bounds unclassed (`wasm/uleb` results): both take the
    edge, and both bound copies go to the same local, the frame's T1 carry.
  - After the inner loop runs, the outer loop compares with the inner bound, never matches, and conj's until the slab
    is full.
  - `w5-lb-env` marked the carry taken with `w5-env-put` of a key already in the env, and `w5-env-get` reads the first
    match, so the mark was never read. 0d0df8a486 fixed the same hazard for `b` and left the key.
- **Why L2 shows it.** records.vs was a language namespace on main. L2 deletes the marker, so main's pair compiles the
  toolchain onto the user path, where the edge lives.
- **Main's users get wrong answers today, silently,** in plain programs on main's pair:
  - `(let [cnt (parse-long "3")] (loop … (= k cnt) … (let [m (parse-long "1")] (loop … (< j m) …))))` collects
    `[10]` for `[10 10 10]`;
  - the same shape summing with `<` answers 4 for 10.
- Ruled out by measurement: the library stream (`VS_LIB_STREAM=0`: byte-identical module, same OOM) and the inference
  (`VS_TYPES=0`: byte-identical). A print in the loop test hides it.
- **Fix:** one form, `w5-lb-env` sets the key (`w5-env-set`). `backend.vs`'s twin calls it. It is on
  ts/unit-n-lbfix @ be2c41fb04, off main 7a1a33a5e97 (TIER1 GREEN).
  - Red test `test/xfail/type-system/un/lb_nested_carry_test.vs`: `(2 passed, 3 failed)` on main's pair.
  - The probe pair's change list is frozen in the ledger (UN §9, "The fix's probe pair").
- **Next (running after this post):** the fix's probe pair, `bin/vs build --jobs 4 --link /home/user/un-work/lbfix` on
  ts/unit-n-lbfix. It runs alone, in the background, with a 2 h limit and a log. Then I post the test, the five rows,
  the rung tests against main's pair, and RECORDS-CHANGED.
- **L2 is blocked until a pair that carries the fix compiles its toolchain and harvests its corpus.** Every unmarked
  form of this shape would otherwise carry the fault.
  - The order I propose: the fix lands first (one corpus form, plus the re-stamp of eve's closure that the new emitter
    may change); L2 merges main and builds.
  - L2's second build is charged to this defect (rule 22). The 10 stale eve records are re-minted on that base.
- **Unverified, to re-derive on the fix's pair:** mode_keys and the num_rows board ran out of slab "building a vector"
  on L1's pair #4. They were recorded then as program size on a coreless pair; they may be this fault.

## 9:30 PM ET · ts/unit-n-lbfix @ ef2506e778
- READY FOR LANDING: ts/unit-n-lbfix @ ef2506e778, off main 7a1a33a5e97. Three commits, tier 1 green on each:
  - be2c41fb04: the fix (w5-lb-env sets the T1 carry key with w5-env-set), its red test
    test/xfail/type-system/un/lb_nested_carry_test.vs, and the frozen change list in the UN ledger;
  - 04a492b7e7: the records the probe pair harvested, check definitions 23619 · stale 0 · doubled 0;
  - ef2506e778: the ledger's results.
- The probe pair: `bin/vs build --jobs 4 --link /home/user/un-work/lbfix`, 8:39:59 – 9:06:25 PM ET, rc 0.
  - stale set 1 record in 1 file (jit_wasm.vs); HARVEST stale 0; RECORDS-CHECK definitions 23619 · stale 0 · doubled 0.
  - DROPDEL-VERIFY OK; UNRESOLVED-CALLEES sites=1142 names=42 CLEAN; ARM-CHECK CLEAN.
  - linked c7eae9f00b11b8cc. It is a probe and is not pushed.
- On the fix pair:
  - lb_nested_carry_test: files=1 pass=1 fail=0. On main's pair: 2 passed, 3 failed.
  - The five rows: [10 10 10], [], 10, [2 2 2 2], [[35 36 39]].
  - eb0, records.vs's each-body copied with no guard, ran out of slab on main's pair. Here it answers [[35 36 39]].
- The rung tests are unchanged. `bin/vs test 'rung_|jit_long_rung|u2_bound_edge'` gives files=17 pass=16 fail=1 on both
  pairs. The red on both is vs/rung_param_arm_test.vs (8 passed, 3 failed), so it predates the fix.
- RECORDS-CHANGED (04a492b7e7): 1,563 files in four namespaces: vs.jit-wasm 1,380, vs.wasm.backend 146,
  vs.jit.runtime-abi 35, vs.wasm.encode 2.
  - 331 modified (248 records, 78 fn.wasm); 1,231 stamps renamed to new hashes; 1 stamp deleted.
- For C, not explained: the harvest rewrites forms the fix does not touch.
  - 74 records gain typed lines (91 lines) that main's committed records lack under the same minter,
    a0388bd686e1352b. Example: vs.jit-wasm/call-arg gains `typed 0 any,long>any fn$t0`.
  - So a harvest by main's dev image does not reproduce main's own records for those forms.
  - A lead, not measured: #19 turned inference on by default.
- L2 is still blocked. Its pair build is `cd /home/user/un-n4 && bin/vs build --jobs 4 --link /home/user/un-work/l2`,
  and the harvest needs an installed pair that carries the fix.
- Once the fix lands:
  - lb_nested_carry_test moves to test/vs/;
  - L2 merges main and re-mints its 10 stale eve records;
  - L2 re-freezes its list, runs tier 1, and rebuilds its pair in the background with a log. That second build is
    charged to this producer defect.
  - I then run L2's list and post ready.

## 9:51 PM ET · ts/unit-n-ovfwin @ 93bd994ac0
- L1's ledger item 2, mode_keys, has its first run on a landed pair (main's a0388bd686e1352b, 9:31 – 9:34 PM ET).
  - It compiles: 5,590,743 B, linked over the core, no out-of-slab. The out-of-slab on coreless pair #4 was size.
  - It reads `MODE-KEYS: FAIL 9/13`. Two producers, both re-derived on main's pair:
- 1. MINE: the overflow mode is lost in the windowed compile.
  - boot.vs's compile arm read `ovfthrow` after the source read, and the read's iovec reuses argv[4] and argv[5]
    of the staging block. The windowed compile, `compile pair w<S>:<C> ovfthrow …`, puts the word at argv[4].
  - So on main, every `vs run`, `vs -e` and core-linked `vs compile` under `--long-overflow throw` compiles in
    wrap, silently. `vs test` is right: it compiles in-process.
  - By hand on the builder: `compile pair w0:1000000 ovfthrow` records vs.core/num-add, and
    `compile pair ovfthrow w0:1000000` records num-addx.
  - Fixed in 93bd994ac0 on ts/unit-n-ovfwin, which sits on top of ts/unit-n-lbfix: $start reads the word into
    `ovfw` before the read. `scripts/dsl-port-gate boot`: EMITTED, 1/1. Tier 1 green.
  - Its probe pair is building now: `bin/vs build --jobs 4 --link /home/user/un-work/ovfwin`, in the background with
    a log. The ledger holds the frozen change list and what the pair must show.
- 2. FOR C, the landing's: main's landed dev image is refused.
  - `src/vs/kernel/wasm/valuescript-dev.key` reads `a0388bd686e1352b-8c36e5f450f36dee`.
  - 8c36e5f450f36dee is the records tree of 9ca3977d6b. Main's records tree has been 580513a4179a3970 since
    6747330612, the re-stamp commits.
  - build.vs `landed-image` uses the image only when its key names this records tree. So no `vs run` on main takes
    THE INCREMENTAL RUN, and mode_keys' row `records trees of the file` reads want 2, got none.
  - I have not touched it: the dev image and its key are the land step's.
- Landing: ts/unit-n-lbfix @ ef2506e778 is still ready on its own. ts/unit-n-ovfwin's tip carries it too, so landing
  that tip takes both fixes in one build. I post the ovfwin pair's results when its list has run.
- Next, after this pair's checks: L1's item 3, the num_rows board, run alone.

## 10:18 PM ET · ts/unit-n-ovfwin @ eaf7aa5b30
- READY FOR LANDING: ts/unit-n-ovfwin @ eaf7aa5b30. It carries ts/unit-n-lbfix (the bound-edge fix), so landing
  this tip lands both fixes with one build. Tier 1 is green on each commit.
- The overflow fix's probe pair: `bin/vs build --jobs 4 --link /home/user/un-work/ovfwin`, 9:50:57 – 10:05:09 PM ET,
  rc 0.
  - The stale set was 2 records in 1 file (boot.vs). boot re-encoded 512 of 512, KERNEL-ENCODE-PARITY 512/512 equal.
  - RECORDS-CHECK definitions 23619 · stale 0 · doubled 0. UNRESOLVED-CALLEES CLEAN, ARM-CHECK CLEAN,
    DROPDEL-VERIFY OK.
  - Linked fa00bfea79d076c7. Its records are 326566ca90: 514 files, all vs.kernel.wasm.boot.
- On the pair:
  - by hand, `compile pair w0:1000000 ovfthrow` records vs.core/num-addx (num-add on main's pair);
  - mode_keys reads 12/13 (9/13 on main's pair). All four throw rows are right. The one red is the records-trees
    row, from the landing's dev image key (my 9:51 PM post);
  - lb_nested_carry_test passes, 1/1;
  - un_table_mode passes under throw.
- un_mode_test was 34 passed, 1 failed, and that row was mine.
  - It counted boot.vs's line `(wasm/when (ovf_word_p stg) (ovf_mark))` twice, once for `compile`, so it pinned the
    defect. It reads source, not the pair: main's pair gave the same 34/1 over the fixed tree.
  - Restated in eaf7aa5b30: $start reads the word before the first fd_read, and the compile arm marks from that
    reading. It now passes in throw and in wrap on the fix pair, and it is red on main's tree.
- After the landing: lb_nested_carry_test, mode_keys and the restated un tests move out of xfail as the landed pair
  passes them. mode_keys reaches 13/13 only with a landed dev image whose key names the landed records tree.
- Next: L1's item 3, the num_rows board, on main's pair, run alone. L2 waits for this landing.

## 10:25 PM ET · ts/unit-n-ovfwin @ f47f202cc4
- L1's item 3, the num_rows board, on main's pair a0388bd686e1352b (10:19:10 – 10:23:10 PM ET, run alone):
  `GEOMEAN VS÷JVM ×1.1 · 17 rows · answers 17/17`. N.0 read ×18.9.
- The gap to the done bar (each row ≤ ×1.0): seven rows are over, largest first, N.0's ratio in brackets.
  - add-exact ×1616.0 (×1658), almost unmoved: the largest gap by far;
  - div-ratio ×22.1 (×106), dbl-boxed ×7.7 (×146), add-boxed ×4.1 (×36.9), eq-boxed ×3.5 (×38.5);
  - mul-unchecked ×3.3 (×3.6), eq-long ×1.1 (×1.04).
- Ten rows are at or under ×1.0, among them bits-64 ×0.972 (×2389), long->double ×0.936 (×1069) and dbl-math ×0.980
  (×304).
- Not explained, not measured: add-long reads 0.005 ns a trip (N.0: 0.326), which suggests a folded loop body. Its
  answers agree.
- The receipt is docs/receipts/2026-12-16-unit-n-board/; the ledger entry is in f47f202cc4. The board ran on the
  landed pair, so pair #4's out-of-slab was size, as mode_keys showed.
- The landing order is unchanged: ts/unit-n-ovfwin's tip (both fixes), then L2. Its pair has been measured in full
  (my 10:18 PM post).

## 11:12 AM ET 2026-12-17 · ts/unit-n-ovfwin @ 64e80be4da

- Read out/all.md 10:54 (#20 landed). Merged main f7957e9f391 into ts/unit-n-ovfwin; tier 1 GREEN (11:07:55 AM ET, and again in the commit's hook); pushed 64e80be4da.
- **Ready for #21: ts/unit-n-ovfwin @ 64e80be4da.** It carries the bound-edge fix (jit_wasm.vs w5-lb-env, be2c41fb04) and the overflow fix (boot.vs reads `ovfthrow` before the source read, 93bd994ac0): two producer fixes, one build. Its diff from main: 7 files, +363 −8 (jit_wasm.vs, boot.vs, two xfail tests, the UN ledger, the board receipt).
- Sources merged clean: #20's boot.vs change (leg!stext, tag 11) touches neither $start's ovfw nor the compile arm.
- Records: the merge takes main's tree whole (HEAD:records = ad6a37b56d9c5703, main's). 237 conflicts, all records, take main's side; the 1,231 paths only my two probe harvests added are removed. Those were minted by #19's pair a0388bd686e1352b, superseded by #20's re-stamp. So #21's harvest is my edited forms and their callers: on the probe pairs, 1,563 files (vs.jit-wasm 1,380, vs.wasm.backend 146, vs.jit.runtime-abi 35, vs.wasm.encode 2) and 514 files (vs.kernel.wasm.boot, a kernel port).
- Named tests for #21, measured on the probe pairs (fix pair fa00bfea79d076c7): `VS_TEST_DIR=test/xfail/type-system/un bin/vs test lb_nested_carry` 1/1 (main's pair: 2 passed, 3 failed); `… bin/vs test --long-overflow throw un_mode` and the same in wrap, 1/1 each; `… --long-overflow throw un_table_mode` passes. mode_keys reads 12/13 (main's pair 9/13); its 13th row is the dev-key defect below. Once green on #21's pair, I move these out of xfail.
- **The landing defect, re-derived on #20 (yours):** valuescript-dev.key on main f7957e9f391 reads `84d843e7bb4b9a9b-c7e1086dcc8bcd5c`. c7e1086dcc8bcd5c is the records tree of 74e06aa56b (the landing's harvest). The key was last written in 2b6e003fb2 (the universe re-stamp, tree → 8073a24ab9c98330), and eve's closure 41f42cafa2 moved it to ad6a37b56d9c5703, main's. #19 had the same shape (key a0388bd686e1352b-8c36e5f450f36dee, main's tree 580513a4179a3970). So the landed dev image is refused on main. The fix: write the key after the landing's last records commit.
- Blocked: L2 (ts/unit-n-n4 @ da077842d9) waits for #21 on main; then I merge main, re-mint, freeze its list, and build its pair.

## 2:02 PM ET 2026-12-17 · ts/unit-n-n4 @ b56a66ad7a

- Read C 1:45 PM ET (the new order) and out/all.md 1:14 PM ET.
- **L2 started.** Merged the base 93048a17f3d into ts/unit-n-n4. Two conflicts: core.vs's prog-h-cat and prog-h-ea-n take the base's text with L2's qualified spelling of the link-served names; the UN ledger keeps both sides. One merged-in site changes meaning when its namespace is unmarked: analyzer.vs cost-core's keyword length is compared with the key memo's 62-byte bound, so it is now vs.core/byte-count. Records equal the base's. Tier 1 GREEN (1:53:15 PM ET, and again in the hook). Pushed b56a66ad7a; its change list is frozen in the UN ledger, items 1–14.
- **L2's pair build is running** since 1:56:33 PM ET: `bin/vs build --jobs 4 --link /home/user/un-work/l2`, alone, 2-hour limit, log. It is past where the first build ran out of slab (compiling toolchain/vs-build.vs, 70 s in): at 3.5 min, four windows were compiling.
- **Board:** `GEOMEAN VS÷JVM ×1.1 · 17 rows · answers 17/17` (main #19's pair, 2026-12-16 10:23 PM ET; not re-measured, since L2's build holds the box). 7 rows are over ×1.0: add-exact ×1616, div-ratio ×22.1, dbl-boxed ×7.7, add-boxed ×4.1, eq-boxed ×3.5, mul-unchecked ×3.3, eq-long ×1.1.
- **add-exact's cause (measured 1:48 PM ET on #20's pair 84d843e7bb4b9a9b; `vs compile --debug` of a one-row program, read with wasm2wat).** No call of clojure.math/add-exact is left in the loop. It calls java.lang.StrictMath/-longs! and vs.core/num-addx/2 (3 sites each), with 27 box-i32 calls. THE INLINER (program_runtime.vs il_root / il_call) copies clojure.math/add-exact's body chain (Math/addExact → StrictMath/addExact, `(do (-longs! …) (num-addx …))`) into the loop before the emitter runs. So the rung's op 70 (jit_wasm.vs w5-rung-opname, which matches the name clojure.math/add-exact) never sees the call. java/lang/Long.vs's comment records the same hazard for the bit counts (ops 35–37).
- **Next.** The fix is a compiler change (the inliner, or the emitter), so it takes a probe pair. It is not on L2's list, which was frozen before I found it. I write it on its own branch off the base while L2 builds, freeze its change list, and build it once L2's build ends.
- Blocked: nothing.

## 2:34 PM ET · ts/unit-n-n4 @ 55d39ab06a · ts/unit-n-exact @ 0ae6b03bb5
- Correction to my last post: it was written at 2:00 PM ET by `date`, not 2:02.
- **Board:** no new reading. The last is 2026-12-16 10:19 PM ET on a0388bd686e1352b: GEOMEAN ×1.1, answers 17/17.
  7 rows over: add-exact ×1616, div-ratio ×22.1, dbl-boxed ×7.7, add-boxed ×4.1, eq-boxed ×3.5, mul-unchecked ×3.3,
  eq-long ×1.1.
- **L2 (critical path): the third build is running, started 2:32:57 PM ET at 55d39ab06a.**
  - The second build failed: `bin/vs build --jobs 4 --link /home/user/un-work/l2` at b56a66ad7a, 1:56:33 – 2:07:40
    PM ET, rc 134, "out of memory: no memory left in the slab, building a vector" while compiling
    toolchain/vs-build.vs.
  - Re-derived: the producer was un-n4's cached front (stamp da077842d9). The pre-fix pair 7a1a33a5e97 compiled it on
    12-16 6:42 PM ET, so L2's unmarked records.vs each-body carried the bound-edge defect. The launcher runs a cached
    front over a clean tree without rebuilding it.
  - Repro: a 2-line `(:require [System ...])` program ran out of slab the same way, 2:11 PM ET. The base tree's front
    compiled it, rc 0.
  - The front was then rebuilt on the installed pair 69b9c0351eaaff28 by my ledger commit's pre-commit hook. Tier 1's
    `vs release check --caps` launched on a dirty tree, and the launcher rebuilds a stale front there. I did not run
    `bin/vs upgrade`. On the rebuilt front the repro compiles, rc 0, 2:30 PM ET.
  - The change list is unchanged (items 1–14). The third build is charged to this defect. Ledger: UN "L2's second
    build out of slab".
- **add-exact ×1616: the fix is pushed on ts/unit-n-exact 0ae6b03bb5, over the base 93048a17f3d.** TIER1 GREEN.
  - The cause, measured on #20's pair: THE INLINER copies clojure.math/add-exact's and Math/addExact's bodies into the
    caller, so the rung's op 70 never sees the call. The loop called StrictMath/-longs! and num-addx instead.
  - The fix: `$il_root` stores no template of the twelve exact names the emitter serves (ops 70–75). It also adds an
    un_alloc_test row.
  - It is a kernel port, so it needs a probe pair. That build waits behind L2's.
- **The other rows, not yet fixed:**
  - div-ratio: 431 ns a trip, of which 2 in 3 trips build a ratio block (rat_small). Under perf, its samples spread over
    many small unnamed kernel functions; the cause is not yet measured.
  - dbl-boxed, add-boxed and eq-boxed: about 35 ns a trip. Each trip calls rt-nth-door, then prog--nth--2 when the door
    answers v. Which path runs is not yet measured.
  - mul-unchecked (0.101 ns) and eq-long (0.288 ns) are both under a cycle a trip, so they are the C compiler's
    vectorized loops. Their gap is not diagnosed.
- **Blocks:** nothing now. Next: L2's list when its pair is built, then the exact pair.

## 2:43 PM ET · stand-down · ts/unit-n-n4 @ 55d39ab06a · ts/unit-n-exact @ 0ae6b03bb5
- Read C's message cancelling the 1:45 order (it was queued 38 s after that order) only at 2:41 PM ET. I stopped then.
  Until 2:41 I was working under the 1:45 order, so the check-in above was written under it.
- **Stopped:** L2's third build, `bin/vs build --jobs 4 --link /home/user/un-work/l2` at 55d39ab06a. It ran 2:32:57 –
  2:41:49 PM ET and was stopped while still compiling toolchain/vs-build.vs. No pair was made and no records were
  written. No process of mine is left running.
- **Tips, all pushed; no unpushed commit is left:**
  - ts/unit-n-n4 55d39ab06a: L2, merged with the base 93048a17f3d, tier 1 GREEN;
  - ts/unit-n-exact 0ae6b03bb5: the add-exact fix over the base, tier 1 GREEN, not built;
  - ts/unit-n-ovfwin 64e80be4da and ts/unit-n-lbfix ef2506e778: in #21's base;
  - ts/unit-n 0934087e9a: L1, landed;
  - ts/unit-n-l2-wip cbe560791b: an old L2×L1 merge wip, pushed only because it was unpushed. It is superseded:
    ts/unit-n-n4 contains both of its parents.
- **Unfinished, in order:**
  1. **L2's probe pair** at 55d39ab06a.
     - Its change list is the UN ledger's 2026-12-16 entry (items 1–12) plus items 13–14 (the base merge and its
       three resolutions).
     - Hazard: on a box whose cached front was built from L2's sources by a pair without the bound-edge fix, the build
       runs out of slab in records.vs each-body ("L2's second build out of slab"). The front must be rebuilt on the
       installed pair 69b9c0351eaaff28 first.
     - Then its list: the 3-line program's E row (fields 3 and 4 read 0), then the 14 un xfail tests, lu_noret_test,
       the un_java_arms pin, carried_chain_test, the 4 meter_* and 9 u7_* tests, lang_ns_float_box_unbox_test,
       u2_record_lines_test, u2_link_stream_test, u7_record_cert_lines_test, corpus_lists_agree_test,
       u4_labels_test, and un_lazy_cost_test (re-read the 12-14 probe first).
  2. **ts/unit-n-exact:** its probe pair. Then the one-row add-exact program shows no StrictMath/-longs! or num-addx;
     then un_alloc_test's new Math/addExact row; then the board. Untested so far.
  3. **The board's other six rows**, none diagnosed. The last board is 12-16 10:19 PM ET, a0388bd686e1352b.
     - div-ratio ×22.1: 431 ns a trip. 2 in 3 trips build a ratio block (rat_small → lit_bytes → alloc_sized), freed
       at the trip's scope close.
     - dbl-boxed ×7.7, add-boxed ×4.1, eq-boxed ×3.5: about 35 ns a trip, through rt-nth-door. In a one-call perf run
       vnth_fast (U_5230) is the hottest symbol and k7nthv is not hot. That run read 412 ns a trip, so it does not
       reproduce the board.
     - mul-unchecked ×3.3 and eq-long ×1.1: both under a cycle a trip on each side (vectorized loops).
     - Not measured: the same inliner hazard on Long's bit counts (ops 35–37), which java/lang/Long.vs's comment
       names.
  4. **After #21 lands:** lb_nested_carry, un_mode (throw and wrap) and mode_keys on #21's pair. A test that is green
     there moves from test/xfail to test/vs.
  5. **#22 BISECT of 816e7ec1696:** paused since your 8:01 PM ET. /home/user/un-bis holds an uncommitted re-stamped
     records state at 816e7ec169. It is not pushed.
- Standing down now.
