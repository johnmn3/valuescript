## Checker result: what the plan drops, contradicts or leaves without a basis

I checked all 51 blocking items in the eight verdicts (A-1: 10, A-2: 5, B-1: 6, B-2: 6, C-1: 8, C-2: 5, D-1: 6, D-2: 4), and their "missed" lists, against the plan.

- **41 blocking items are carried correctly**, either folded in or rejected with a reason.
- **10 are only partly carried** (items 1–10 below): the plan's tables say "adopted", but the fix in the design text or the test list is incomplete.
- **10 items come from the reviewers' "missed" lists or from internal inconsistencies** (items 11–20).
- **Items 21–34** are numbers without a tag or basis, and build-cost problems.

### Blocking items carried only in part

1. **A-2.1 (peak scratch)**
   - **Miss:** the done bar says "peak scratch regions per worker", but no bound is stated. Nothing in Unit 2's frozen list produces that count (the reviewer asked for an `rt-scr-stats` style counter).
   - **Fix:** add a `vs.pscr/stats` row (regions claimed, peak TOP) to Unit 2's frozen list. State the bound in the done bar, measured at 500k and 5M on 4 workers.

2. **A-2.4 / D-1.5 (no reshaping)**
   - **Miss:** §1 item 1 says each entry "is copied into a real map with no reshaping (operator ruling Q1)". That contradicts D-1.5, which the plan itself adopts in §2.D. The map's nodes are built by a counting sort, the probe index is never promoted, and the vector arm is a reshape.
   - **Fix:** reword §1 item 1. Key records and tuple bodies are copied verbatim. The HAMT nodes are built once from them. The probe index is a per-thread worklist that is thrown away. The vector arm is the reported rule-26 gap.

3. **B-1.1 (kernel census in the frozen list)**
   - **Miss:** the fix says to enumerate every `seqkind` / `kvecp` / `k7_tag … 18` consumer in the frozen list. The plan only says "from the grep census, each one listed" and lists none. That breaks rule 22: an unlisted site found after the kernel-rebuild means a second rebuild.
   - **Fix:** run the grep now (it is read-only) and put every site, file:line, into Unit 2's kernel-port list. Otherwise make "census written" an explicit step before the freeze, with its output file named.

4. **B-1.2 (operand order before stores)**
   - **Miss:** F5 adopts "compute every operand into locals before the first store". But the requested deftest with a permuted operand order (for example `[(nth s 1) (nth s 0) …]`) is not in `pscr_agg_test`.
   - **Fix:** add a permuted-operand UPD fixture to `pscr_agg_test`, alongside the overflow fixture.

5. **B-1.3 (liveness of the key text)**
   - **Miss:** slot +4 is "absolute address of the key text", and the plan never says that address points at the arena copy. If it points into the input leaf, liveness is unspecified, which is the B-1.3 hole. The long-key case is also missing. `str_key_long` (program_runtime.vs:21944-21953) keys texts over 8,192 B by content, so the arena format `0x01 [0x03] text` does not cover them. The plan has a "≥ 8,192 B" fixture but no rule for it.
   - **Fix:**
     - State that +4 names the arena record's text, never the input.
     - State that a key for which `str_key_long` answers 1 makes the reserve step answer 2 (deopt).

6. **B-2.2 (calls left per row)**
   - **Miss:** the reviewer asked that the done bar count the `num-min` / `num-add` / `num-max` calls left per row. Unit 1's done bar only prints `VS_RUNG=why`.
   - **Fix:** add a static count of the remaining `num-*` calls in the arm-2/3 frame and in `add-row` to Unit 1's done bar.

7. **B-2.3 (cost per construction)**
   - **Miss:** "State the per-construction instruction count in the done bar" is dropped.
   - **Fix:** add that count for a tuple's construction (one constant shape id, no var read) to Unit 2's done bar, using Unit 0's door microbench as the before figure.

8. **C-2.2 (LineRange layout)**
   - **Miss:** the fix asks for the LineRange byte layout (header, then field offsets) in the change list. The plan gives field names only.
   - **Fix:** state the offsets in Unit 1's core.vs line.

9. **D-2.3 (which site spelling)**
   - **Miss:** Unit 0 times both site spellings, but nothing says the result decides Unit 2's tier-1 spelling.
   - **Fix:** Unit 2's frozen list names the tier-1 spelling chosen by Unit 0's measurement.

10. **D-1, missed item 5 (deopt then generic writes)**
    - **Miss:** the reviewer's fixture is "deopt after 413 keys, then 100 generic `assoc!` touching promoted nodes, flush, `=`". The plan's fixture is "a result without `persistent!`, then 100 `assoc!`", a different path.
    - **Fix:** add the deopt-at-413 variant.

### Reviewer "missed" items dropped or contradicted, and internal inconsistencies

11. **C-2, missed item 8 (LineRange as a seq)**
    - **Miss:** the plan's table says "all adopted". But the reviewer said the worker-built-vector fallback should be the default until a deftest proves LineRange as a full seq (`first` / `next` / `=` / `hash` / `seq`). The plan makes LineRange the seq directly, and its test covers only `split-lines` edge cases.
    - **Fix:** either default F6 to the vector fallback until a `line_range_seq_test` (`first`, `next`, `=`, `hash`, `count`, `seq` against a vector of the same lines) passes, or add that test to Unit 1 as a gate on enabling arm 1.

12. **C-1, missed item 6 (draining after a throw)**
    - **Miss:** "inherits pmap's draining of the joins after a throw" carries no tag. No reviewer verified it, and no test pins it.
    - **Fix:** tag it "unverified". Add a `fold_par_test` case: throw in range 0, then run a second fold in the same process, which must not fail with "every mesh slot holds a task".

13. **D's own design: array-map order replay**
    - **Miss:** D's design promotes small maps by replaying `aord_tadd`, including its 9th-key and duplicate-fingerprint switches. §4's risk table relies on "the array-map order replay". But §2.D's promotion text and Unit 2's frozen `pscr_promote` line do not carry it. Only `hm_build_entries` is listed.
    - **Fix:** add the array-map path (n ≤ 8) to §2.D and to the frozen list.

14. **Rule 12(b): the header's "P2 combiner spec"**
    - **Miss:** if this field holds a fn value (`merge-stats`), scratch holds a value word, which breaks rule 12(b) as the plan itself states it.
    - **Fix:** say it is a constant code (an enum of the recognised per-component ops), never a value word.

15. **Rule 12, naming**
    - **Miss:** the plan's §2.D uses the word "Arena" (rule 12: "No arenas"). The `vs.pscr/*` rows and the table handle are backed by thread-local memory but are not named `ThreadUnsafe…`.
    - **Fix:** rename "arena" (for example to "key record chain"). Prefix the namespace or rows per rule 12 (for example `ThreadUnsafe-pscr/…`).

16. **Tuple ops have no op numbers**
    - **Miss:** B used rung ops 65–72 for tuple reads, construction and THE REUSE. The plan's op table drops all of them and assigns 65–68 to other ops. Yet §2.B still describes guarded tuple field reads in unboxed code and construction in unboxed code (B-1.5 row).
    - **Fix:** either assign op numbers (69+) in the table, with the unit they land in, or state that in this plan tuple reads and construction are host-class (non-unboxed) calls, so B-1.5 and B-2.0 apply only to that path.

17. **Uniform tuples by default contradict "B5 not scheduled"**
    - **Miss:** vanilla has no hint. Yet §2.D's default promotion (the "Q1 path") produces uniform `[Ln` tuples for vanilla's untyped `[t t t 1]` literals, which is B5's semantics. B5 is listed as not scheduled, and B-2's blocking item 5 says `[t t t 1]` fails B5's static eligibility.
    - **Fix:** say which arm is the default for an unhinted program. Either `VS_STAB_VEC` (vectors, a reported reshape gap), or uniform tuples for F5-promoted values only, scheduled explicitly in Unit 2 with the B5 eligibility rule restated for F5's door-proven Longs.

18. **F6 with `VS_F6_FWD` off has no defined seed**
    - **Miss:** design C's emission builds LineRanges from the forwarded seed string (`s__ <forwarded seed string, e.g. text>`). With forwarding off, S1's seed is `lines`, a vector of strings. Unit 2 does not say how F6 gets a leaf. If it splits the vector instead, arm 1, F4 and tier 2 never run on vanilla, and Unit 2's 44–55 ns expected delta does not apply.
    - **Fix:** specify the forwarding-off path. One option is C-1.6's alternative: F6 follows `lines`'s init back to `(str/split-lines text)`, uses `text`'s leaf, and still builds `lines` (records edges to both defs, whole-file compile only). Or restate Unit 2's expected delta for the vector-split path.

19. **Unit 1 cannot exercise arm 1 on vanilla**
    - **Miss:** LineRange is made only by F6, which is in Unit 2. In Unit 1, fold-chunk's argument is a `partition-all` chunk, so only arms 2 and 3 run on vanilla. The rationale "Unit 2's frozen list depends on Unit 1's measured `VS_RUNG=why` output for the arm-1 frame" therefore has no measurement behind it.
    - **Fix:** add to Unit 1 a probe program that seeds the fold with `(line-range-of text)` and runs `parse-line` / `add-row`. Its `VS_RUNG=why` output for `<site>__line-fold` (no `not-numeric-frame`) becomes Unit 1's done-bar line.

20. **Unit 1 arm 1 relies on a Unit 2 op**
    - **Miss:** arm 1 computes `base = (+ (rt-addr leaf) 24)`, but `rt-addr` as op 68 lands in Unit 2.
    - **Fix:** state that Unit 1 calls the existing `rt-addr` row once at loop entry, wrapped in `(long …)` (F3f) to get an unboxed local. Otherwise move op 68 to Unit 1.

### Numbers without a tag or basis, or with a wrong basis

21. **Unit 1's expected delta "−10…−14%" [E]**
    - The basis variant (fused, 2,222 → 1,954) included F2's scalar replacement of `[name t]`. Design C says "F1+F2 together are the −12…−14%", and F2 is in Unit 2 here. The figure is therefore **over-stated** for Unit 1.
    - The "−10" lower bound has no basis.
    - **Fix:** restate it as fusion without F2. The basis is Build 2's reduce+fn fusion, 2,530 → 2,183 ms (−13.7%, STATUS:1004), which also included the lazy cells. Mark −12% as including F2, and drop "−10".

22. **Unit 2 "5M/4w ≈ 0.28 s" and §1 item 2 "lands near its 201 ms"**
    - **Miss:** these leave out slurp, main's split-lines (which still runs while `VS_F6_FWD` is off), and the compare cost. Only the 500k/1w line has those qualifiers.
    - **Fix:** apply the same qualifiers to 5M/4w and to §1 item 2. Express the result as fold-phase ns per row, with slurp and split taken from Unit 0's phases.

23. **"from ~55 µs to 44–55 ns a row"**
    - **Miss:** 55 µs is the whole run per row (27.39 s ÷ 500k), not the fold phase. 44–50 ns is the worker's own timer, and 55 ns is the marginal wall time, so two metrics are mixed.
    - **Fix:** the before figure is the fold phase from Unit 0. Grade against one metric (marginal ns per row).

24. **"at least 55% of the 201 ms target"**
    - 110 ÷ 201 = 54.7%. Say "about 55%".

25. **Figures with no tag**
    - "C runs this in 11 ms" (§1 item 2) → [M] `marginal.txt`.
    - "575–725 MB per worker per chunk" (§2.A) → [E] A-2 reviewer's arithmetic.
    - "79 sites in hamt.vs" → [V reviewer].
    - "2,114 commits behind" (F3h) → design C's figure, re-count or tag.
    - "~1.2 µs" (A-2.4 row) → [M] STATUS:827.
    - "A node past 65,535 B" → basis needed.
    - "Tier 1 alone is single-digit percent" (D-2.3 row) → [E] D-2 reviewer.

26. **Two behaviour claims with no tag**
    - "costs nothing on the counted path" for the FRGN/PSCR backstop test in `tally_permanent`.
    - "inherits pmap's draining".
    - **Fix:** tag both "unverified", or price the backstop with an opcost microbench, as A-2's missed item 5 asked.

27. **Unit 0's "up to ~16%" [E]**
    - The basis applies C's instruction share (20 of 127) to VS's per-row time.
    - **Fix:** say it is an analogy, or replace it with Unit 0's own measurement once available (that is the done bar anyway).

### Build costs and procedure

28. **Universe re-mint planned as a step**
    - **Miss:** "re-mint up to [price:mint-universe] 469" sits in both units' builds. Root CLAUDE.md says a universe mint is "NOT landing steps. Run them only when the operator asks by name", and procedure.md:163 says a universe records mint is "Not procedure … never on a landing's path without the operator's word". procedure.md:67-70 asks for one only when the affected family is unknown.
    - **Fix:** name the layout family that will be re-minted (`records.py family`). Charge a universe mint only with that conflict stated, as was done for the whole-file mint conflict.

29. **Whole-file mints of the compiler files**
    - **Miss:** design C's L-A build line says "jit_wasm.vs, macros.vs and analyzer.vs are never whole-file minted". The plan mints them (following procedure.md §1 step 5, which allows it at line 49) but records the reversal only in a build note, not in the review tables.
    - **Fix:** list it as "changed from C's L-A: procedure.md:45-49 governs".

30. **No price for the jit_wasm.vs and backend.vs mints**
    - **Miss:** Unit 1 has no prices.tsv row for minting jit_wasm.vs or backend.vs. The plan says so, but gives no Unit 1 total.
    - **Fix:** state Unit 1's priced subtotal (360 + 786, plus 234.5 for core.vs; the 173.9 and 112.5 analyzer/macros figures come from the mint-file row's note), plus "jit_wasm.vs and backend.vs mints: unknown until measured".

31. **The probe-pair row may be stale**
    - **Miss:** the probe-pair row (360 s, 2026-10-28) is defined "over an existing cut". The cut step was removed by U4.4 (i), and the landing-records row says the link builds its own template. The row's precondition may no longer hold.
    - **Fix:** note that the row predates the cut removal. Treat its price as the cited 2026-10-28 figure, and its applicability as "unverified", until a probe pair runs.

32. **Unit 2's "landing reuses that kernel"**
    - The arithmetic is right: 1,236 + 360 + 786 = 2,382 s, from rows kernel-rebuild, probe-pair and landing-records.
    - **Miss:** procedure.md §3 has no named step for reusing a kernel-rebuild across a probe pair and a landing.
    - **Fix:** cite the procedure line that allows it, or state it as D-2.1's fix applied, so a reader does not price it as landing-kernel (2,022 s) plus a second rebuild.

33. **Census step has no price**
    - "A census of the K1 kernel" has no price. That is acceptable, since it is a read, but mark it "no row".

34. **Unit 0 compile time**
    - "One compile was observed at 17.3 s" is correctly marked as an observation, not a price. No change needed.
