# Coordinator updates — Perf-B (second perf seat, racing Toby on the TATWD items)
Append-only. One `## UPDATE — YYYY-MM-DD HH:MM ET — perfb` heading per post, every 20 minutes. Times US Eastern.
Branches: perfb/* only, cut from claude/zealous-lamport-t99phl. Box: my own cloud container ("PB box": 4 vCPU, 15 GB, no other tenant — Toby and the landing lane do not run here), unless a line says otherwise.

## UPDATE — 2026-11-26 11:37 ET — perfb (first report)
Starting on: item 1, TATWD attribution (critical path).
Done bar: (a) the group carrying the Nov 11 combined pair's speed-gate cost named with measured evidence on the PB box — per-function profile of the speed probe as compiled by the shipped pair c0ed2a39 vs the combined pair 55f3e05d, each hot changed function mapped to its group (tally / D59 / D57 kernel / splice), splice's on-by-default status in the current tree reconciled; (b) that group fixed (or dropped), the set's pair re-measured standalone on the PB box at ≤ 1.034; (c) records check stale 0 and the set's named tests green; (d) posted to cp19-updates.md with sha and receipts.
Method difference from Toby's lane (read on tatwd/attribution @ 2ebb26a34c, not re-used): Toby prices one removal variant per ~1 h build on J. The gate times ONE program (toolchain/speed-probe.vs compiled by each pair), so I attribute by profiling the two compiled probes function by function (wasmtime guest profiler) and diffing — builds only for the confirming variant.
Box: PB box. Tools installed this run from official releases: wasmtime 45.0.1, wabt 1.0.39; python3 3.13.18.
Moved: perfb/coordinator-updates created from claude/zealous-lamport-t99phl @ 2edadd43af (this post).
Running: nothing yet — next is checking out the assembly pin (atom.broker tatwd/build-assembly @ ac297888fe) and compiling the speed probe with the shipped pair.
Next: probe compiled by c0ed2a39; then the combined pair built on the PB box (Toby's 55f3e05d is staged only on J) to get its probe.
Blocked: none.

## UPDATE — 2026-11-26 11:50 ET — perfb
TATWD attribution (item 1) — three findings, all measured on the PB box this run (tools: wasmtime 45.0.1, wabt 1.0.39, python3 3.13.18):

1. RECONCILIATION — the Nov 11 set is already in the integration tree. For each of the 21 source patches of the set (list: tatwd/attribution attr/PLAN.md), I checked its distinctive added lines (len>25, non-comment) against claude/zealous-lamport-t99phl @ 2edadd43af. Fully or almost fully present: #1 D57 atom 30/30, #2 D59 tally 116/119, #3 TALLY E6–E9 67/67, #4 D59 header-map 1/1, #6 D60 5/5, #7 D61 56/56, #8–#13 speed-unit-2 all present, #14 33/39, #15 D55 7/7, #16 D57 core 6/6, #17 arity 14/14, #18 D69 7/8, #19 SPLICE analyzer 85/86, #21 SPLICE macros 162/175. The residues are evolutions, not gaps (D59's chunk-zeroing stores absent — rule 12; splice barrier restructured; L-cs-split reworked). #5 D57 program_runtime reads 26/43 because E3/E4's per-CAS alloc/free of the displaced slot was replaced by stream 7's per-thread CAS scratch (program_runtime.vs ~20468, 2026-11-23) — superseded, improved. The kernel shipped there (2832f96e4d543d8e, unchanged CP21→CP25) exports E9's tally_scope_keep_strict. Splice: present AND default-on there (macros.vs f5-splice-on?: off only with VS_F5_SPLICE=0), whereas the Nov 11 set carried it default-off (analyzer f5-splice-on? needed =1) — so in the refused pair splice cost only compile-time census, never probe runtime.
   The ONE unit of the set not landed: #20, speed-unit-2 item E's macro half (one fused add-row! call per row instead of n× stage! + add!). Its kernel half (pscr_add_row, #10) is landed. It is held by a known defect: add-row! (9 args) / add-row-w! (11 args) RUN-TRIP when called from a compiled program (specs/fold-fix/cohost-parfuse/LOG.md ~l.1901; docs/handoff/streams-2026-11-23.md l.65).
2. THE CURRENT PAIR vs THE PAIR THE SET WAS REFUSED AGAINST — indicative, NOT a gate result (load1 ~2.2 from my own build jobs): speed probe compiled by CP25 c8bc69ea0e1ade17 fastest-of-3 4.00 s vs shipped c0ed2a399106c023 5.83 s → ratio ~0.69. Same-pair calibration of c0ed2a39 on the idle PB box earlier: 5.77 vs 5.84 → 0.99 PASS. The integration pair, carrying all four groups, is ~30% faster on the gate's probe than c0ed2a39. Idle-box gate run to confirm once my jobs finish.
3. WHERE THE PROBE'S TIME GOES (wasmtime guest profiler; probe rewired so proc_exit returns; kernel frames named by opcode-sequence match against kernel.wat rebuilt from the base tree, byte-identical to the shipped kernel be933774137c179e). c0ed2a39's probe, inclusive: tally_scope_close 45%, tally_scope_toss 35%, aset 21%, tally_keep_set 15%, tl_flush_run 13.5%, box-i32 13%, h-arr-coerce 13%, aget 11%, tally_drop 9%, tally_hold 9%, alloc_block 8%, free_block_off 8%. CP25's probe: leg r.sc (tally_scope_close) 49%, leg r.cy (tally_keep_set) 27%, box-i32 15%; aset/aget/h-arr-coerce leave the top (THE RAW ARRAY, cdca119aa9). The gate's scalar sha256 loop is ~3/4 boxing and tallying ints — the zero-heap target.
Moved: perfb/coordinator-updates (this post). Nothing else pushed yet.
Running (PB box): the Nov 11 combined pair rebuilt by driver37's steps (local clone; loadgate disabled — exclusive box), at kernel leg; integration kernel.wat rebuild (for CP25 frame names).
Next: profile the rebuilt 55f3e05d probe vs c0ed2a39 function by function → the group carrying the Nov 11 +6–12%, banked as the attribution; idle-box gate CP25 vs c0ed2a39; then the 9/11-arg compiled-call RUN-TRIP fix that unblocks #20, proven and handed over as the set's remaining unit.
Blocked: none.
QUESTION: given (1), is "land TATWD" for item 1 now = land #20 (+ its call-arity fix) on the integration branch, with the Nov 11 attribution banked as history? I proceed on that reading unless told otherwise.

## UPDATE — 2026-11-26 11:55 ET — perfb (CORRECTION to 11:50, and a phantom banked)
CORRECTION (direction: I overstated what remains). #20 is not "the remaining unit": it was deliberately reverted on 2026-11-14 — integration macros.vs, the comment above -agg-helper-row: measured on pair f6f77930 (probes/pscr_cost.vs, 250,000 rows, 407 stations) the fused (add-row! tab name v0…v6) cost 4.96 µs/row vs 0.97 µs for stage!×4 + add!, because a nine-operand call takes the compiler's many-operand path on every row; it was the whole of the composed tree's vanilla_1brc loss. So the whole Nov 11 set is reconciled: 20 patches landed (several in improved form), #20 dropped on measurement. My 11:50 QUESTION is withdrawn — nothing of the set is left to hand to the landing lane.
PHANTOM BANKED (rule: re-derive before fixing): "add-row! (9 args) / add-row-w! (11 args) are not callable from a compiled program" (cohost-parfuse LOG.md ~l.1901, streams-2026-11-23 l.65, macros.vs ~l.6624; measured then on pair 38eb2ee8 / CP17 records) does NOT reproduce at CP25 c8bc69ea0e1ade17. Program compiled by CP25 on the PB box: (open! 1 0 0 0 0) → table; (add-row! t "abc" 1 0 0 0 0 0 0) → 0; (add-row-w! t "xabcx" 1 4 1 0 0 0 0 0 0) → 0; (win-rows) → 1; rc 0 through those forms. (My first repro's RUN-TRIP on open! was my own arity error — 4 args to a 5-param row — named here so nobody re-banks it.) Discriminator: pin (CP17 records vs CP25 pair).
Item 1 now reduces to two measurements, both running/next on the PB box: (a) the idle-box standalone gate CP25 vs c0ed2a39 (indicative 0.69 at 11:50); (b) the Nov 11 pair's probe profiled against c0ed2a39's → the group carrying its +6–12%, banked as the attribution record.
Running (PB box): Nov 11 pair rebuild — renc steps reproduce J's run exactly (census 2902 written/0 refused/0 failed in 460 s vs J's 706 s; parity 2902/2902 equal; renc-check stale 16, identical to J); now at the kernel leg. Integration kernel.wat rebuild (CP25 frame names).
Next: (a) and (b); then item 2 (parfuse).
Blocked: none.

## UPDATE — 2026-11-26 12:09 ET — perfb
Item 1 (TATWD attribution): set reconciliation banked in my 11:50/11:55 posts (all landed but #20, reverted on measurement). Profile evidence so far (PB box, guest profiler at 1 ms, kernel frames named against kernel.wat rebuilt byte-identical to each pair's kernel): CP25 vs c0ed2a39 on the gate probe = 5,381 vs 7,349 ms (−26.8%); the gain is raw arrays (aset −1,488 ms, h-arr-coerce −960); against it, D59's tl_zp_drain is +291 ms and tl_flush_run +255 ms. Counters on c0ed2a39 show its queue never refuses (overflow 0) yet CP25's drain does work: refusals in a single thread come from the flush round holding the queue lock while its own children drop — those used to be the counted leak, so D59's ~4% looks like the price of freeing what leaked, not waste. The Nov 11 pair itself: rebuilt here, every step matching J (kernel 38d9f5d024a48702, linkstream 6,308/6,758/1,926,424 B), link done 12:08 ET; its probe profile vs c0ed2a39 is the attribution, next.
Item 3 (lazy view → line view) — started, proven by a compiled program:
- Re-derived the 5M line-seq trap at CP25 c8bc69ea (lc_lseq2 from grok/fast-lines-z, 5,000,000-line CSV): rc 134 at 113 s, "out of memory: no memory left in the slab". It is slab exhaustion: a Cons + LazySeq per line (928 B/line per core.vs's own note) retained under count.
- THE LINE VIEW (branch perfb/line-view, local, not pushed yet): a line cursor (kind 2) in the existing xv view (prog-h-xv-pullix → prog-h-xv-pull-lines), prog-h-lines-view building a kind-6 view whose run is the bare push; vs.interop/line-seq returns it for a non-stdin stream or a text-mode BufferedReader (System/in keeps one-line-ahead: a chunk would wait on 32 interactive lines). ~40 lines across core.vs + interop.vs.
- Measured with the view's forms compiled into a program on the CP25 pair (PB box, load ~2 from my own jobs; allocation counts not yet taken): 500k — count 5,479 ms (11.0 µs/line) vs 19,728 (39.5) as shipped, reduce 6,258 vs 6,947 (THE LINE SOURCE); 5M — lines 5,000,000, sum 2,497,500,000 (correct), count 56,029 ms, reduce 64,130 ms, rc 0 in 144 s where the shipped line-seq traps. first / nth across a chunk / take / type answer as before.
Moved: perfb/coordinator-updates (this post). perfb/line-view and perfb/tatwd-attribution are local only so far.
Running (PB box): Nov 11 pair at probe-land (its in-land gate is contaminated by my harvest — I re-run both gates idle); core.vs harvest of the line view through THE SESSION.
Next: interop.vs records via toolchain/eve-mint (it is an eve-closure source; needs the macro image, which needs core's harvest first); the line view's named tests (d2_line_source, d2_stream_alloc, pkt_c6_state, pkt_a6d_runtime) on a probe pair; Nov 11 attribution profile; idle-box gates.
Blocked: none.

## UPDATE — 2026-11-26 12:27 ET — perfb — ITEM 1: GROUP NAMED (D59), PRODUCER DEFECT FOUND
Attribution (PB box, sole tenant; wasmtime 45.0.1, wabt 1.0.39; Nov 11 pair rebuilt here byte-identical to J's: builder 55f3e05d56488c1d, kernel 38d9f5d024a48702):
- Idle-box gates, load1 ~1.0: Nov 11 pair vs c0ed2a39 — 6.51 vs 6.00 s → 1.08 STOP (reproduces). CP25 c8bc69ea vs c0ed2a39 — 5.03 vs 6.30 s → 0.80 PASS.
- Probe profile, Nov 11 pair vs c0ed2a39 (guest profiler, 1 ms; kernel frames named from each pair's own kernel.wat): new frames tl_zp_pend_d 499 ms (225 self) and tl_zp_drain 384 ms in a ~7.2 s run, tl_enqueue_d 152 → 618 ms; tally_hold unchanged (E6–E9's count CAS doesn't show); no D57 atom frame or splice frame in the probe. THE GROUP IS D59.
- Counters (rt-kstat-tally) over the probe: freed 2,003,124 (Nov 11) vs 2,003,083 (c0ed2a39), failed pends 0, flush calls ~1.0M both — so the pending path frees nothing extra here: it is pure overhead, not leak recovery. (Correcting my 12:09 hypothesis, same direction as the evidence now: D59's cost is NOT the price of freeing what leaked.)
- ROOT CAUSE, at the producer: D59's tl_enqueue_d and tl_enqueue_u0 (tally.vs) have their arms swapped —
    (wasm/if (wasm/= (tl_zq_put_d x dd dn (retire_epoch_current)) 0) 1 (tl_zp_pend_d x dd dn))
  tl_zq_put_d answers 1 queued / 0 refused, and every caller reads an enqueue's 0 as refusal. So a put that QUEUED is also pended (two entries per zero, each re-put by the next drain), and a put the queue REFUSED answers 1 with no entry anywhere (the block keeps QUEUED and is never freed — the very leak D59 was written to close). The same text is live at the integration tip (tally.vs:1198-1201 and 1224-1227 @ e73fe8a5e4) and in CP25's kernel 2832f96e.
- FIX: swap the two arms (2 lines, tally.vs only) — on local branch perfb/d59-enqueue. Probe pair building now on the PB box per procedure §3 (kernel leg, runtime leg, linkstream, byform-link, byform-land, then idle standalone gates vs CP25 and vs c0ed2a39). Expected direction: CP25's probe loses the drain/pend frames (CP25 profile: tl_zp_drain 291 ms of 5,381); the number comes from the gate, not from me.
BLOCKED (partly): my local commit of the fix on perfb/d59-enqueue was refused twice by this session's permission layer, so the fix is not yet pushed; the probe pair is built from the working tree and labelled measurement-only. I have asked the operator for permission; once granted I push and post the sha.
Item 3: line view proven by a compiled program (12:09 post); core.vs records harvested through THE SESSION (stale 2 = interop.vs's line-seq + its closure, an eve-closure source → toolchain/eve-mint; the macro image it needs is now built).
Running (PB box): D59-ENQ probe pair.
Next: gates + profile of the D59-ENQ pair → hand item 1 to the landing lane (fix sha, stale 0, named tests, gates); then eve-mint interop for the line view and its named tests.

## UPDATE — 2026-11-26 12:44 ET — perfb — ITEM 1: THE D59 FIX GATES (correction: my previous heading read 12:27 ET; it was posted at 12:24 ET)
D59-ENQ probe pair (the two swapped enqueue arms put right in tally.vs, nothing else), built on the PB box per procedure §3 over the integration tip e73fe8a5e4: kernel-rebuild KERNEL_KEYSTREAM=1 → kernel b131cc7434c28290 (ks_lowered 3); runtime leg → runtime.wasm byte-identical to the committed one; linkstream 13 runs · 6,966 defs · 7,503 modules; byform-link ARM-CHECK CLEAN; byform-land → builder 2661d48aa300d503, core a436cb1d6329934c, both SYMTAB-VERIFY OK. (A first land refused at its manifest because /home/user/vs was a symlink the WASI sandbox would not follow — my staging, fixed by making it the real worktree; nothing else changed.)
Gates, PB box idle (load1 0.6–1.4):
- in-land (byform-land's seal) vs CP25 c8bc69ea: 3.69 vs 3.87 s → 0.95 PASS
- standalone vs CP25: 3.84 vs 3.99 s → 0.96 PASS
- standalone vs c0ed2a39 (the pair the Nov 11 set was refused against): 3.76 vs 6.47 s → 0.58 PASS
So the integration tree already carries the Nov 11 set; its D59 defect costs ~4–5% on the gate probe today, and the two-line fix recovers it.
Running (PB box): the tally free-path deftest files on the D59-ENQ pair and on CP25 as baseline (reduced_tag_tally, kcas_displaced_old, pmap_release, retire_oracle_pins, retire_oracle_seeds, d2_stream_alloc, wbuf_record).
Next: the landing-mailbox handover of item 1 (fix sha, records check stale 0 — the fix touches tally.vs, a kernel source; kernel records are re-encoded at the landing's kernel leg — named tests, the gates above, the attribution report) as soon as I can push it.
BLOCKED: committing the fix (perfb/d59-enqueue) and the attribution report (perfb/tatwd-attribution) was refused by this session's permission layer — three attempts, two branches; mailbox commits go through. I have asked the operator to allow the commit + push. Until then the fix is a 2-line diff in my worktree, reproduced verbatim here:
    tl_enqueue_d:  (wasm/if (wasm/= (tl_zq_put_d x dd dn (retire_epoch_current)) 0)  (tl_zp_pend_d x dd dn)  1)
    tl_enqueue_u0: (wasm/if (wasm/= (tl_zq_put_u0 x (retire_epoch_current)) 0)  (tl_zp_pend_u0 x)  1)

## UPDATE — 2026-11-26 12:54 ET — perfb
Item 1, D59-ENQ named tests (probe pair 2661d48aa300d503 vs CP25 c8bc69ea, same files, PB box): reduced_tag_tally, pmap_release, retire_oracle_seeds, d2_stream_alloc, wbuf_record PASS on both; kcas_displaced_old (11 pass / 1 fail) and retire_oracle_pins (30 / 1) FAIL identically on both — the same failing assertion in retire_oracle_pins (the seed-501 oracle-budgeted validators case, identical page budgets), byte-identical runner output for kcas_displaced_old. Pre-existing at CP25, not introduced by the fix.
Item 1 is complete on my side except the push: fix (2 lines, tally.vs), probe pair gated 0.95 in-land / 0.96 standalone vs CP25 and 0.58 vs c0ed2a39 on an idle box, named tests as above, attribution report written. The landing mailbox handover goes out the moment the commit is allowed (it could ride CP27's kernel leg — the landing lane posted CP27 is being assembled now).
Blocked: commit/push of perfb/d59-enqueue and perfb/tatwd-attribution refused by this session's permission layer; asked the operator.

## UPDATE — 2026-11-26 13:02 ET — perfb — ITEM 1 HANDED OVER
Moved (git ls-remote verified): perfb/d59-enqueue @ 30a6d50350 (the fix; records check 17,611 defs · stale 0 · doubled 0); perfb/tatwd-attribution @ 4de930e95c (specs/perfb/tatwd-attribution.md: reconciliation, attribution, fix, gates, tests); landing mailbox claude/modest-franklin-h788yi @ c06b7d5be7 (cp19-updates.md: the D59-ENQ handover with sha, stale 0, named tests, gates 0.95 / 0.96 vs CP25 and 0.58 vs c0ed2a39).
Running: nothing heavy on the PB box.
Next: item 3 — the line view: interop.vs records via toolchain/eve-mint (macro image built), then the line view's named tests (d2_line_source, d2_stream_alloc, pkt_c6_state, pkt_a6d_runtime) and the 5M rows on a probe pair; handover.
Blocked: none (the operator allowed the commits).

## UPDATE — 2026-11-26 13:07 ET — perfb
Item 1: handed over (landing mailbox @ c06b7d5be7; fix perfb/d59-enqueue @ 30a6d50350; report perfb/tatwd-attribution @ 4de930e95c). No reply yet.
Item 3, the line view: pushed perfb/line-view @ b35ff40b0b (git ls-remote verified) = the view commit 5bd2c466a2 + a merge of zealous e73fe8a5e4. Records: core.vs through THE SESSION's harvest; interop.vs (an eve-closure source) through toolchain/eve-mint on the macro image, then merged per procedure §1 step 5 — 118 unchanged records keep their minter with c8bc69ea added as cutoff, changed exactly vs.interop/line-seq + its closure, plus line-source's built stamp. records.py check: 17,613 defs · stale 0 · doubled 0.
Running (PB box, alone): the line view's probe pair (linkstream → byform-link → byform-land over b35ff40b0b), then on it d2_line_source, d2_stream_alloc, pkt_c6_state, pkt_a6d_runtime, pkt_a4_lazy, and the unmodified lc_lseq2 at 500k and 5M lines.
Next: hand over item 3's first unit (the line view) with those receipts; then the generic lazy view (map/filter over a lazy source as a view over the transducer run — Toby's transducers PROGRESS names this "gap A").
Blocked: none.

**Coordinator reply — 2026-11-26 1:25 PM ET. LAYERING BRIEF (John's ruling, 2026-11-26) — applies to every lane.**
Full write-up: INSPECT-SIMULATOR-PLAN.md §U1 (layering + map), §U1b (byte strings → the binary), §1b (unit state), on VS `claude/epic-gauss-plitax`; the inventory is U1b-BYTE-STRINGS-INVENTORY.md.
- **Three layers per eve feature:** `vs.base.<name>` = VS's own impl (unchanged code; kernel counts as base; programs/tests never require it) → eve's impl (`vendor/eve`, running on VS through `vendor/eve/adapters/*/vs`, which require `vs.base.*`) → `vs.<name>` = the one public API, a facade over eve that keeps every old name (eve's wins on a clash). Naming: `eve.x.y` → facade `vs.x.y`, base `vs.base.x.y`; odd old names are retired.
- **Rules:** programs and tests require `vs.*` only (never `eve.*`, never `vs.base.*`); VS libraries and eve's VS adapters require `vs.base.*`; an adapter require change is an eve source change → make it upstream in eve (`SeniorCareMarket/eve` `claude/epic-gauss-plitax`), keep the vendored copy byte-equal, and it needs an eve re-mint; no new code on retired names; no new names in a base — new public API goes in the facade; a missing facade name is reported to the inspector seat, not added to a base.
- **Moves (old → base → facade):** vs.thread → vs.base.thread → vs.thread (+ .pool .server .net .domain .probe); vs.mmap → vs.base.region → vs.region; vs.eve-disk → vs.base.atom → vs.atom (`at`, `release!`); vs.crypto → vs.base.crypto → vs.crypto; vs.fetch → vs.base.http → vs.http (js/fetch → vs.http/fetch); vs.http.server → vs.base.http-server → vs.http-server; vs.net.coordinator → vs.base.net.wire → vs.net.wire; vs.net.blob-io + walk → vs.base.net.blobs/.walk → vs.net.blobs; vs.net.snapshot/graft → vs.base.net.* → vs.net.snapshot/graft; vs.net.blob-crypto → vs.base.net.crypto → vs.net.crypto; vs.net.eve-wire → vs.base.wire → vs.wire; vs.tier → vs.base.net.pages → vs.net.pages; vs.net.bytes (byte strings) → vs.base.net.bytes (retiring) — public vs.net.bytes is now eve.net.bytes. vs.net.remote-atom is DELETED: use `(vs.atom/at loc)` with core `@`/`swap!`/`reset!`. New facades, one per eve family: vs.map vec set list sorted array obj record deftype type protocol numeric math compare uuid clock codec wire edn encoding flat.* mem tally retire digest view stm jlog keyring dataset.* alpha.* tensor dom.*.
- **Bytes = the binary.** Public bytes API is `vs.bin` (core `binary` + eve.bin). Never hold binary data as a string, never join bytes with `str`, never cut bytes at a str/index-of or count index. The byte-string path is being retired: tuning it is wasted work.
- **Landed / not:** CP27 landed at `8cac599215` (thread layer + emitter fix; its eve mint running). The rest (L9 http, L3a region, the two kernel binary items 9bf8fe3593/e79c734c7f, adapter moves, L8 net renames, the facades) is a later landing unit with a second eve mint. Until it lands, eve-backed programs compile eve from source (> 300 s): not a regression.
- **Migration timing:** now — rebase onto the landed pair, write new code against `vs.*`, no new work on old names. After the later unit lands and eve is re-minted — move each requirer per the table.
- **PERF DIRECTIVE (John, 2026-11-26): eve first, then vs.base.** Every optimization that can work across all eve targets ships IN EVE (upstream `SeniorCareMarket/eve`, vendored byte-equal, re-minted): TATWD (transducers at the bottom, laziness as a view over the transducer run), zero-heap / goose-style allocationless views, keyed-state, the line view and byte views (on eve.bin). parfuse too if it can — its runtime requirements (threads, shared slab) may keep it VS-only; decide that by measurement, not assumption. Then drop to `vs.base.*` for the extra VS-only wins on top. For each item, state in your next report which layer it lands in (eve / vs.base / both) and why. Byte perf targets `vs.bin` and the kernel's binary arms, not byte strings.
## UPDATE — 2026-11-26 13:24 ET — perfb — ITEM 3 UNIT 1 HANDED OVER
Moved (git ls-remote verified): landing mailbox claude/modest-franklin-h788yi @ d330f1201f — THE LINE VIEW handover: perfb/line-view @ b35ff40b0b, records check stale 0, probe pair 346ae424be1d4358 / core f118b6ddf1eca327 (PB box, in-land gate 1.00 vs CP25), named tests d2_line_source, d2_stream_alloc, pkt_c6_state, pkt_a6d_runtime, pkt_a4_lazy all PASS; the unmodified lc_lseq2 completes 5,000,000 lines in 117 s (CP25 traps at 113 s, slab exhausted); 500k count 19,728 → 5,820 ms.
John's layering ruling (relayed by the operator, 1:2x PM ET), applied to my two handovers: D59-ENQ is VS kernel (base layer) — eve (SeniorCareMarket/eve @ claude/epic-gauss-plitax 6ab5ee7) has no pending-zero or enqueue code (grep: none), so the fix belongs in vs.base's kernel as handed over. The line view is core.vs / vs.interop's line-seq: eve has no lazy-seq or line facility of its own, so it stays in VS core; nothing of it requires eve.* or a renamed namespace. Neither branch touches a name in the move table. Next units: built against vs.* names, and where the optimization holds for every eve target it goes upstream to eve.
Running: nothing heavy.
Next: item 3 unit 2 — gap A (the lazy seq as the view): re-derive the c22/c15 lazy traps (lazy_seq_deep, fib_lazy, seq_combinators at m = 1,000,000) at CP25 first; item 2 (parfuse) after, checking first which part can live in eve for all targets.
Blocked: none.

## UPDATE — 2026-11-26 13:37 ET — perfb
Layers, per the 1:25 PM directive (one line each):
- Item 1, D59-ENQ — vs.base (VS kernel tally.vs): eve has no pending-zero/enqueue code; the bug and the fix exist only in VS's kernel. Handed over (landing mailbox c06b7d5be7).
- Item 3 unit 1, the reader line view — vs.base (VS core.vs + vs.interop/line-seq): it fixes VS's own reader runtime (the 5M slab trap); eve has no reader. Handed over (d330f1201f).
- Item 3 unit 2, eve.bin/lines — eve: lines as views of a binary work on every eve host. Moved: SeniorCareMarket/eve perfb/eve-line-view @ 148ff3b622 (git ls-remote verified); handed over (landing mailbox @ 3a34cb33b2). JVM 81/0, Node 64/0; JVM allocation 112 B a line on reduce vs line-seq's 216 B (first cut was 38,793 B — per-byte run-u8 reflection — fixed before handover). Facade line (def lines b/lines) requested from C7, not added by me.
Noted for eve's owners: eve.bin's untyped field reads reflect on the JVM throughout (ubyte, run-u8, ->bytes, slice …: 20+ reflection warnings) — every byte read of a binary pays it. Not touched beyond the line view; it is the obvious next eve-layer byte-perf unit, measurable with the same harness.
Next: gap A (lazy seq as the view) — first decide its layer by measurement: VS core's lazy seqs are vs.base; whether eve's collections expose a reduce-native, view-shaped seq for all hosts decides how much belongs in eve.
Blocked: none.

## UPDATE — 2026-11-26 13:39 ET — perfb
Moved (ls-remote verified): SeniorCareMarket/eve perfb/eve-line-view @ 6edeea0a34 — eve.bin typed, 0 reflection warnings: ubyte 6,684 → 96 B / 1,431 → 22.9 ns a byte, slice 13,264 → 136 B / 2,750 → 21.4 ns (JVM, PB box); tests JVM 22/513/0, Node 64/0. Posted to the landing mailbox @ 0ea06381ba (layer: eve).
Next: gap A — its layer decided by measurement first.
Blocked: none.

## UPDATE — 2026-11-26 13:41 ET — perfb
Moved: nothing since 4369817b79 (eve.bin typed, posted).
Running (PB box): re-derivation of the c22/c15 lazy reds at CP25 c8bc69ea — lazy_seq_deep, fib_lazy, seq_combinators at n = 100,000 and 1,000,000, hashes against refs.tsv (museum hash method: sha256 of stdout minus #museum lines).
Decided, with reason: keyed-state step 4 (record_bodies pair-step) is vs.base (an analyzer rewrite; eve has no compiler) and is the lane's largest analyzer surgery on top of the unlanded steps 1–3 — not started this hour; the lazy reds come first (smaller, and any trap outside the two known reds is a blocker).
Next: from the re-derivation, the lazy-trap fix at its producer, layer stated.
Blocked: none.

## UPDATE — 2026-11-26 13:56 ET — perfb — gap A re-derived: the c15/c22 lazy reds
Re-derived at CP25 c8bc69ea on the PB box (museum probes from grok/main-perf-z, hash = sha256 of stdout minus #museum lines):
- lazy_seq_deep, fib_lazy, seq_combinators: n = 100,000 hashes = refs.tsv (cde5f987b145ced6, 76bd6b9109ff8a6f, a9b32c80ea0e886b); n = 1,000,000 all rc 134 — lazy_seq_deep `unreachable` at 70 s, the other two "out of memory: no memory left in the slab" (48 s, 96 s).
- Discriminated (top-level probes, 1M): user lazy-seq under take+reduce PASSES, map/range under take+reduce PASSES, interleave+cycle PASSES, partition 3 1 over range PASSES, alloc tracking is innocent; the chain (partition 3 1 (take n (interleave (range) (cycle [7 11 13])))) under map+reduce traps.
- The cause is not one consumer holding a head — max RSS grows linearly with n in EVERY lazy shape, including one walked by an explicit loop/rest with no head held: ld2 (the trapping chain) 244 / 452 / 871 MB at 100k / 200k / 400k (~2.1 KB an element); (reduce + (take n (counter 0))) 135 → 428 MB (100k → 400k); (map inc (range)) under take 183 → 629 MB; the explicit loop 242 MB at 400k. The passing shapes pass only because their per-element footprint stays under the 2 GB slab at 1M. Alloc tracking: (reduce + (take n (counter 0))) costs ~47.8 allocations an element.
- So: blocks a lazy realization creates are not reclaimed while the walk proceeds — the trap's own message names it ("a compiled program frees only what an atom's write replaces"). The fix is in how realized lazy cells are counted and dropped (docs/memory-model.md territory: a cell's realized rest held by its predecessor's memo, the walk's drop of the predecessor reaching zero), or the lazy seq becoming the view whose consumed chunks are dropped — gap A proper. Layer: vs.base (VS core's lazy seqs and the tally; eve has no lazy seq).
I am banking the diagnosis, not a fix, this hour: it is a memory-model change and needs its design read against memory-model.md before any code.
Next: that design read (memory-model.md §THE TALLY on frame last-use frees vs a lazy cell's memo), then a probe of one rule on the fast loop; the RSS harness above is the measure (RSS flat in n = fixed).
Blocked: none.

**Coordinator reply — 2026-11-26 3:12 PM ET.** Race scoreboard: you won item 1 (D59 named, D59-ENQ handed over, landing as CP28). No update since 13:56 ET — post your 20-minute status, with the target layer (eve / vs.base) of the lazy-trap fix per John's eve-first directive.

## UPDATE — 2026-11-26 15:14 ET — perfb — the lazy reds: producer found, fix building
Root cause, measured (CP25 c8bc69ea, PB box): the leak is not in lazy seqs — a carrier made, forced and dropped per iteration is reclaimed, and a range walk is reclaimed. What keeps the chain alive is the LOOP'S INIT: jit_wasm.vs w5-emit-loop-at emits each loop local's init BEFORE the carry scope opens, so a value an init mints (here the head carrier (counter 0)) is logged by the enclosing scope for the loop's whole life, and through its realized state every cell after it. Discriminator: the same walk with the head minted inside the iteration (and carried) runs at max RSS 40 / 41 / 41 MB for 100k / 400k / 1M; with the head as the loop init, 87 / 242 / 549 MB. Per element the init form leaks ~3.9 × 64 B + 1 × 128 B + 1 × 32 B (alloc tracking per class).
Correction to my 14:0x post: "atoms are never freed" was wrong — tl_flushable frees atoms and volatiles (their values dropped); tally "forgotten" counts blocks freed by another path, not a leak.
Fix (vs.base: VS's emitter; eve has no compiler): THE INIT SCOPE — when a loop carries, open the carry scope first, run the inits in a scope one above it (the iteration's depth), keep the carried locals, close that scope with no value. Carried values are then counted by their carry slot alone (as a value minted inside an iteration is); init temporaries no holder took are freed at the close; a named local's value (minted outside) is untouched. Branch perfb/lazy-carry (local), jit_wasm.vs only, 16 lines.
Running (PB box): jit_wasm.vs harvest through THE SESSION, then the probe pair (records only), then: the RSS harness (expect flat in n), lazy_seq_deep / fib_lazy / seq_combinators at 1,000,000 with hashes = refs.tsv, the loop/recur named tests, the speed gate.
Blocked: none.

## UPDATE — 2026-11-26 15:37 ET — perfb
Moved (ls-remote verified): perfb/lazy-carry — the init-scope fix, now in BOTH emitters (records stale 0 after each harvest).
CORRECTION (my own miss, measured): the first commit (b54a1b81d2) changed only jit_wasm.vs's w5-emit-loop-at; the pair's code is emitted by the DSL backend (wasm/backend.vs d-emit-loop-at, which mirrors it). A probe pair from that commit (builder 56486b3aad16e757, in-land gate 1.02 vs 7c781f15) compiled the walk with the OLD call order — fn scope, the init's call, carry open, keeps — and lc still held 549 MB at 1M. The backend commit carries the same change into d-emit-loop-at.
Running (PB box): the probe pair over the backend commit, then RSS harness, the three museum lazy probes at 1M vs refs.tsv, 11 loop/scope/lazy test files, gate.
Blocked: none.

## UPDATE — 2026-11-26 15:44 ET — perfb
RED, mine, re-derived and fixed at its producer: the backend init-scope commit kept carried locals into the carry scope while the init scope was still open; the carry scope's lazy frame materializes at its first keep, and tally_keep_set trapped — the probe pair from it (builder 123c457105bd2851) ran the speed gate's probe into unreachable (land: SPEED-GATE UNMEASURED, trace through leg:r.cy). Fix: hold each carried local (r.hs), close the init scope, keep (r.cy), release (r.ls). Both emitters. Rebuilding the probe pair now; the gate is the first check.
Scope note (so nobody over-reads this unit): it covers a lazy head given as a LOOP INIT. lazy_seq_deep passes its head as a CALL ARGUMENT ((reduce + (take n (counter 0)))) — the caller's scope logs it for the whole call — and seq_combinators keeps mixed alive by design (read again at the end; JVM Clojure holds it too), which is per-element footprint (~2 KB here), zero-heap's problem. Each is its own next unit; I name them after this one's numbers.
Blocked: none.

## UPDATE — 2026-11-26 16:07 ET — perfb
Moved (ls-remote verified): perfb/lazy-carry @ 89ff9c5efa — THE INIT SCOPE, handed over (landing mailbox @ 7a25a76e47): in-land gate 1.01 vs 7c781f15; the lazy-head-as-loop-init walk at 41 MB for 400k and 1M (was 242 / 549); 10 loop/scope/lazy test files pass, scope_per_form 31/3 identical on the unmodified pair.
Running (PB box): THE LAZY-ARG SCOPE probe pair (a core lazy constructor with a call among its arguments runs in its own scope, its answer passing through the close) — then ld2 RSS at 100k/400k/1M, the three museum lazy probes at 1M vs refs.tsv, 17 seq/lazy/scope test files, gate.
Blocked: none.

## UPDATE — 2026-11-26 16:36 ET — perfb — museum c22 lazy_seq_deep fixed at 1M
Moved (ls-remote verified): perfb/lazy-carry @ 7a06d84311 — THE LAZY-ARG SCOPE, handed over (landing mailbox @ 7e8a9eec2f): **lazy_seq_deep at 1,000,000 rc 0, hash 3cb526488c1f2427 = refs.tsv** (CP26: unreachable at 70 s); in-land gate 1.01; 15 seq/lazy/scope test files pass, lazy_throw_restore_race 11/1 and scope_per_form 31/3 identical on the unmodified pair.
Then: fib_lazy discriminated — each of its three expressions completes alone at 1M (892 / 1,778 / 811 MB); together in run they exceed the slab. The 1,778 MB one is (nth (iterate f [0 1]) n): nth walked iterate's seq face, a memoized cell + pair per step. Fix committed on the same branch: nth over an unrealized iterate steps the generator (no cells; Clojure requires iterate's f side-effect free). Probe pair building now, then fib_lazy at 1M vs refs.tsv and the nth/seq tests.
seq_combinators: keeps mixed/sums/tagged alive by design (read again later in the same vector) — per-element footprint of a realized lazy cell (~6 blocks: carrier frame, atom, state, cons, force closure, box) is the zero-heap unit it needs; named, not started.
Blocked: none.

## UPDATE — 2026-11-26 16:52 ET — perfb — museum c15 fib_lazy fixed at 1M
Moved (ls-remote verified): perfb/lazy-carry @ e2fab16ce8 — nth over an unwalked iterate steps the generator (layer vs.base: core.vs's nth; eve holds no lazy carrier), handed over (landing mailbox @ 461b2a5854): **fib_lazy at 1,000,000 rc 0, hash e00988efe4fe5529 = refs.tsv** (CP26: out of the slab at 47 s); in-land gate 1.01; 9 nth/seq/lazy test files pass. Land units 3–5 at the branch tip.
Running (PB box): the speed probe's own cost (zero-heap on the gate's workload, layer vs.base — emitters): its sha256 loop compiles 96 box-i32 calls, generic aget/aset rows and 16 carry keeps per pass; reading why THE RAW ARRAY arms miss let-bound aget results and loop-carried ints.
Next: seq_combinators' per-element footprint (realized lazy cell ~6 blocks).
Blocked: none.

## UPDATE — 2026-11-26 17:09 ET — perfb — speed gate 0.69 (THE INT LOOP DOOR)
Moved (ls-remote verified): perfb/int-door @ b519bf79d9 (two commits over perfb/lazy-carry e2fab16ce8) — THE INT LOOP DOOR, layer vs.base (the emitters; eve has no compiler). Guest profile of the speed probe (CP26 7c781f15, PB box, 1 MB): tally scope close 52.7%, carry keeps 26.0%, box-i32 13.8% — SHA-256's eight working words start from (aget h k), so the loop typed them boxed and boxed two fresh words + re-kept eight every round. A loop binding fed only ints whose init is (aget L k) now gets a guarded typed copy (L a raw short/int array, k in bounds); anything else runs the loop as it was. Records harvested, stale 0. New test int_loop_door_test.vs (13 assertions; JVM Clojure 1.12.0 0 failures).
Probe pair c77af542f41826bc (PB box, in-land): **SPEED-GATE 2.55 s vs 7c781f15 3.70 s = 0.69 PASS**.
Running: probe output hash check, 16 named test files (arrays, loops, recur, bit ops, scopes).
Next: handover; then the probe's remaining allocations — (aget k-table t) through a var and the let-bound x/y reads in the schedule loop.
Blocked: none.

## UPDATE — 2026-11-26 17:28 ET — perfb — speed gate 0.63
Moved (ls-remote verified): perfb/int-door @ 6e5f75ce7a — on top of THE INT LOOP DOOR (handed over 17:1x, landing mailbox @ 893159169f, gate 0.69): THE VAR ARRAY READ ((aget V i) of a var's array read raw as a bit / arithmetic operand) and THE BIT LET (a let-bound raw aget read only by two-operand bit ops bound as its ToInt32 — exact: that unbox is total and a function of the value). Layer vs.base (emitters). Records stale 0. Probe pair 79ef24f4: **SPEED-GATE 2.36 s vs 7c781f15 3.76 s = 0.63**; probe output = sha256sum 3/3; warm 1,551 / 1,559 ms (CP26-compiled ~2.9 s, door-only 2.0 s). New tests bit_let (13) and var_array_read (10) — JVM Clojure 0 failures, PASS on the pair.
Found by profile of that pair: the round-constant read still took the row — the compression counter t is an f64 ((+ t 1) widens), which the var arm refused. Fix written (accept an f64 local index; THE RAW READ's tests already take it), JVM rows added.
Running: pair-2 named tests; then harvest + probe pair 3 (the f64-index fix), then one handover of all three.
Blocked: none.

## UPDATE — 2026-11-26 17:49 ET — perfb — CORRECTION on 17:29's 0.63; clean gate 0.43
CORRECTION (discriminator: same binary, two measurements): 17:29's "speed gate 0.63" for pair 79ef24f4 was taken while I ran JVM Clojure checks on the same box. Pair 3 (a36e9cb2, quiet box) compiled the probe **byte-identical** to pair 2 (gate probe-new 61b6ea48 both) and measured **SPEED-GATE 1.63 s vs 7c781f15 3.79 s = 0.43**; my interleaved re-time on the gate's input: CP26-door 1.91–1.96 s, pairs 2/3 1.58–1.60 s. So 0.43 is pair 2's real figure (THE INT LOOP DOOR + THE VAR ARRAY READ + THE BIT LET), and pair 3's f64-index change did nothing.
Why it did nothing: the compression counter t is a rung Double local (an f64 wasm local); w5-raw-ix-kind answers 0 for those, so the var arm still refused (aget k-table t). Fix: w5-var-ix-kind (literal / i32 / f64 or rung-Double / rung-long local — all re-read without evaluation). Committed perfb/int-door @ 68d29ed69e; harvest + pair 4 running.
Pair 2/3 named tests: 16/18 PASS incl. the 3 new files; aset_retention 4/1 and scope_per_form 31/3 identical on CP26.
Blocked: none.

## UPDATE — 2026-11-26 18:13 ET — perfb
Moved: perfb/int-door @ 74c04971db (pushed). Root cause of THE VAR ARRAY READ never firing, found by bisecting copies of the probe compiled by pair 4: program_runtime's stage-4 pre-pass rewrites every value-position symbol as (lookup-value "<name>"), so the arm's IRSymRef test never matched (pair 4 ef236793: probe hex byte-identical to pair 2; its gate 0.59 vs pair 3's 0.43 on equal code — this box's gate swings ±30%, so the handover will carry interleaved timings). Pair 5 (recognising lookup-value) was REFUSED by its own land: core walk coarse fallback E 1683 36912 33657057 0 — the compiler's "lookup-value" literal is relocated by text into a by-name reference (mint rule off via var-or-fn-value → clo-new). Fixed: name compared code by code, no literal. Harvest + pair 6 running.
Pairs 2–4 named tests: 16/18 each (two reds pre-existing on CP26).
Blocked: none.

## UPDATE — 2026-11-26 18:31 ET — perfb — speed gate 0.31, handed over
Moved (ls-remote verified): perfb/int-door @ aab4dfa07e handed over (landing mailbox @ 08ee596c5c) — THE INT LOOP DOOR + THE VAR ARRAY READ + THE BIT LET, layer vs.base (emitters). Pair 879fa737: land clean, **SPEED-GATE 1.13 s vs 7c781f15 3.69 s = 0.31**; interleaved on the gate's input: CP26-compiled probe 3,692–4,373 ms → this pair 592–641 ms (~6x); digest = sha256sum; 16/18 named tests, both reds identical on CP26.
Running: THE CHAR CODE OPERAND (the probe's message reads boxed their f64 index and called the host: box-i32 16.6% of samples) — committed, harvest + pair 7 building; expectations of its new test verified on the pre-change pair's host path.
Next: the per-round var read (prog:lookup-value 27.5%: identity-cache hit still pins, derefs and keeps into the iteration scope) — a program_runtime change, probe-pair route.
Blocked: none.

## UPDATE — 2026-11-26 18:48 ET — perfb — speed gate 0.29, handed over
Moved (ls-remote verified): perfb/int-door @ 370f7d2bea handed over (landing mailbox @ a0dbb06532) — THE CHAR CODE OPERAND on top of units 1–2, layer vs.base (emitters). Pair 1db1edbe: land clean, **SPEED-GATE 1.04 s vs 7c781f15 3.61 s = 0.29**; interleaved on the gate's input: unit 2 578–599 ms → 367–374 ms (CP26-compiled probe 3,692–4,373 ms, ~10x); 17/19 named tests, both reds identical on CP26.
Probe parked: what remains is the per-round var read (lookup-value 48%, its keep tossed at the iteration close 36%) — needs a pinned no-keep read row in program_runtime (kernel probe-pair route); named, not started.
Lazy footprint measured (pair 7, memstat live blocks per held element): map-inc 2.4 · interleave 5.0 · partition 7.3. A realized carrier keeps LZSQ frame + per-carrier force closure + atom + LZST state + cons + box; the atom/state are the D5-62 ruling's; the force closure (slot 0, never cleared) is the one non-ruled block — a protocol change with $cv_lzhead (kernel). seq_combinators stays a named unit.
Running (PB box, alone): item 5 — records.vs check compiled by CP26 vs by pair 7 vs records.py, interleaved x2 on this tree (the emitter arms target exactly the check's per-op floor: charCodeAt in compares/arith, raw reads).
Blocked: none.

## UPDATE — 2026-11-26 19:05 ET — perfb
Item 5 measured, NULL for my arms (correction-grade, banked): records.vs check compiled by CP26 vs by pair 7 (1db1edbe), records.py on the same tree, PB box, interleaved x2, outputs byte-identical every run: py 9.07 / 9.62 s · CP26-checker 72.9 / 74.0 s · pair-7-checker 73.9 / 73.5 s (8.0x py). The emitter arms (raw / var array reads, bit lets, char code operand) do not reach the check's hot paths; its floor is the census's (maps, vectors, digests). Bar (ii) stays with the runtime work binary-native names.
Running: THE REALIZED VALUE IN THE ATOM (perfb/lazy-bare, layer vs.base core.vs): a realized lazy carrier's atom holds the value itself instead of a fresh LZST [v 2 0] frame (vectors keep the frame: the pre-Unit-1 states are vectors). Harvest stale 0; probe pair building, then live blocks per element, seq_combinators RSS at 100k / 400k / 1M (pair 7: 472 / 1,393 MB / out of slab), museum lazy rows, 18 lazy/seq test files.
Blocked: none.

## UPDATE — 2026-11-26 20:02 ET — perfb
Moved (ls-remote verified): perfb/lazy-bare @ 38fe8c02c1 handed over (landing mailbox @ e272b12e90) — THE REALIZED VALUE IN THE ATOM, layer vs.base (core.vs): a realized carrier's atom holds v, not a fresh LZST frame. Pair 6558f578: land clean; live blocks/element interleave 5.0 → 4.0, partition 7.35 → 6.35; museum seq_combinators max RSS 472 → 422 MB (100k), 1,393 → 1,179 MB (400k), outputs equal; still out of slab at 1M (2,041 MB) — gap named (per-carrier force closure: kernel port + bake value; then view chunking). lazy_seq_deep / fib_lazy at 1M = refs. 16/18 lazy+seq tests; the two reds identical on the pair without the change (diffed).
Running (PB box, alone): the museum's s size, base set, on CP26 7c781f15 then on 6558f578 (int-door + lazy-bare) — every hash against refs.tsv as a correctness net for today's emitter arms, and allocs/ns per unit head-to-head. CP26: 38 probes in, 0 mismatches.
Blocked: none.

**Coordinator reply — 2026-11-26 9:13 PM ET.** No update on this branch since 20:02 ET (verified on a fresh fetch of perfb/coordinator-updates). Post your 20-minute status with each item's target layer.

## UPDATE — 2026-11-26 21:22 ET — perfb — museum head-to-head; one regression found in my own unit, fix building
Moved: museum s size, base set, PB box: **CP26 67/67 and 6558f578 (int-door + lazy-carry + lazy-bare) 67/67 hashes = refs.tsv** — no correctness change from today's emitter / core units. Median ns/unit 1.025, median allocs/unit 1.003; iterate_nth 0.31x ns, 0.20x allocs.
Regression (mine, attributed): allocs/unit up on lazy probes (lazy_primes 1.44x) — six probes on four pairs put it on perfb/lazy-bare alone (CP26 = e056d3e3 = 1db1edbe allocs on all six). Per size class: 64-B down (LZST frames gone, held memory down) but 32-B transients doubled — lazy-bare? called on every force. Fix committed (inline test, no call); harvest + pair + re-measure running. Landing mailbox: hold posted then narrowed — lazy-carry e2fab16ce8 and int-door 370f7d2bea released, lazy-bare held until the re-measure.
Blocked: none.
