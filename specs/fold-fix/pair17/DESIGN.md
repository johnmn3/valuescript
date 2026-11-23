# Pair 17 design — re-derived at the MERGED pin (1brc 3331e202, pair 572b9cd1/97316668)

Read from ~/workspace/1brc-pair13/root/vs/src/vs/analyzer.vs lines 6652–6704 (rd-tpl-0..22), 2026-11-17 ~00:30 ET.

## What the fold actually is now (post-merge)

Not a per-row assoc loop. The analyzer emits mmap-window templates:

- `__row-window`: reserves a window; slot table of 2^kb entries (kb=12, retry 16), 32 B/entry (hash, min, sum, max, count, name off/len); names + data regions after it.
- `__row-scan`: per-row inner loop in raw memory — SWAR parse of the temperature, name hash accumulated per byte (hk), slot probe by (bit-and hk mask), name-compare on probe hit, stats written in place.
- `__row-unit`: one worker's file range (mmap doorbell or pread fallback).
- `__row-merge`: merges one worker window into dst, slot by slot (probe + compare + stats merge).
- `__row-map`: materializes the result map from the window — once per distinct station (407), negligible.
- `__row-cget`/`__row-mapc`: R5 fold-store doorbell (GET before, PUT after).
- `__row-try`: thread-pmap over units, then a SEQUENTIAL merge loop over the k worker windows on the calling thread.

## What survives of the frozen pair-17 list (PROGRESS 2e5172e46)

1. "Slot-indexed chunk fold" — ALREADY LANDED by the race lineage (the window IS slot-indexed). Struck; do not rebuild it.
2. Stronger mix in the row key hash — SURVIVES, retargeted: the mix lives in __row-scan's hk accumulation (rd-tpl-11 region). The prefix-shared-name cliff (ST%06d files 2.3–7.5x) is a probe-distribution defect of that hash. Any change must keep the scan's parse arithmetic untouched (de-arming risk is in the SPECIMEN, not the templates — template edits are compiler-side and safe, but each build is a full pair build: measure twice).
3. Parallel finalize — SURVIVES, retargeted and concrete: __row-try's merge loop is serial over k windows. Change: pairwise tree merge via prog--thread-pmap-chunks--2 (merge rs[0..k/2) with rs[k/2..k) in parallel, recurse), or partition dst slot-range across workers. This is the Bar-2 v500k@4w cell (fold 14 vs 11) and part of the m5 4w gap. Owned form: analyzer rd-tpl-21 (__row-try) — inside this lane's COOP ownership (rt-row-map/__row-* helpers).

## Open measurements before minting (price on the merged pair, calm venue)

- Merge share of fold-ms at 4w (time __row-merge vs scan at m5/v500k) — if merge is small, item 3 dies and the scan loop is the only lever.
- Prefix-cliff repro on the merged pair — FIRST CHECK DONE locally 2026-11-17 ~00:35 ET (van17, VS_MESH_FOLD=0, 1w, 5M-row files): st5000 fold 5087 ms vs rand5000 6119 ms — the cliff does NOT reproduce at this pin/scale (local absolutes junk, ratio is the evidence). Item 2 is UNCONFIRMED at the merged pin; re-derive on a calm venue at both scales (500k + 5M rows) before minting anything.
- bench_stream comparison shape for Bar 2's last cell after the merge (RESULT #520 table, in flight).

## Addendum 2026-11-17 ~10:27 ET — __row-try re-read at the R8 pin (analyzer.vs 6707-6708, local tree)

- Structure confirmed: units parallel via prog--thread-pmap-chunks--2; the merge is a SEQUENTIAL loop in rd-tpl-21 merging windows 1..k-1 into window 0, one thread. __row-merge (rd-tpl-16 tail) walks the SOURCE window's distinct-entry index, probing dst slots: cost ~ distinct-per-window, not rows.
- Re-pricing of item 3 (parallel merge): at 4w (k=4) = 3 sequential merges; est. 6-12 ms of the ~58 ms 4w fold (10-20%) IF distinct ~40k. At 1w k=1: NO merge exists — Bar 3's 1w cell (1.87x) is untouched by this item. The 1w lever remains the scan loop (name path ~2.3 ns/byte, convicted pair-16 era, re-derive at R8 pin).
- Consequence: mint order flips — price the scan/name path FIRST at the R8 pin (calm venue, input differentials as before); parallel merge is the second item, sized by a merge-share measurement (time __row-try's merge loop via a doorbell-free local build or fold-ms delta k=1 vs k=4 at fixed rows).

## Pair-17 change spec v1 (2026-11-17 ~12:50 ET) — HASH AT THE DELIMITER

Anatomy correction from reading rd-tpl-9/10 in full: the scan fast path (no delimiter in word) already resets idx/temp/namelen per word — the temp parse happens inline in the delimiter branch (tpl-10/11), NOT in a phase loop. So "split the phases" as claimed is wrong about the structure. The real per-word cost chain: load + ';' SWAR find (~5 ops) + '\n' SWAR find (~5 ops) + hash step h=(h^wd)*kmul. The differential (~21 ns per extra name word, local) is ~4x the op count — the chain is LATENCY-bound: the multiply-mix is serial across words (h depends on h), and the two finds are serial dependency chains.
THE CHANGE (rd-tpl-9 + rd-tpl-10 only, as claimed):

- tpl-9 fast path: drop the per-word hash update AND the '\n' find. Scan loop per word = load + ';' find + zero-test (~7 ops, no serial multiply).
- tpl-10 (';' found at pos): recompute h over the name's full words from lstart to p (small loop inside the let, words still in L1), then the existing partial-word mix -> hk BIT-IDENTICAL to today (same words, same order, same mask, same kmul/m32) -> identical slots, identical output.
- Malformed-input behavior preserved: the recompute loop checks each name word's '\n' mask; a newline before ';' still returns -1, now at per-row cost instead of per-word.
  Expected: name words drop from ~21 ns to ~8-10 ns; at real names ~6-8 ns/row off the ~30 ns/row cold fold (Bar 3 1w lever). Risks: tpl-10's let gains a loop (fragment must stay a pure expression chain); the h local's role in tpl-9's other branches (probe continuations in tpl-4..8 read h? — full tpl-2..11 read required before writing the diff); initial h seed per row must be identified (tpl-11's row-complete recur).

## Spec v1.1 (2026-11-17 ~12:55 ET) — narrowed after the full tpl-2..11 read

h lifecycle traced: seeded 0 at each row start (tpl-8's row-transition recur passes h=0); accumulated ONLY in tpl-9's fast path; at the delimiter tpl-10 mixes the partial word and tpl-11's recur installs hk as h for the probe continuations (tpl-4..8 carry h through, compare uses memory).
V1 CHANGE (minimal, semantics byte-identical):

- tpl-9 fast-path recur: pass h UNCHANGED instead of (unchecked-multiply (bit-xor h wd) kmul). Both SWAR finds stay — every check remains exactly in place.
- tpl-10: insert one binding BEFORE hw: h := (loop [q lstart hh 0] (if (< q p) (recur (+ q 8) (unchecked-multiply (bit-xor hh (mmap/i64 (+ b q))) kmul)) hh)) — recomputes today's accumulated h over the name's full words; hw/hk then compute exactly as today.
  Win model: removes the serial multiply from the scan's per-word critical path (the latency chain); the multiplies move to once-per-row at the delimiter, overlapped with temp parse + probe. If the venue build says the finds dominate instead, v2 drops the '\n' find from the fast path with an nbad binding consumed by tpl-11's existing bad check (needs a claim extension to tpl-11 — post before minting).

## Correction (2026-11-17 ~13:05 ET) — the van20 compile was NOT a proof

Compiling vanilla with the edited tree analyzer produced a byte-identical module to van19 (sha256 84a8375e both): probe compiles use the BAKED pair; the tree's analyzer.vs is source for the next pair build only. So the edit's syntax/semantics are UNPROVEN until a pair build compiles the analyzer (the build's own gates + NK1 hash proof are the proof). Local tree's analyzer restored to pristine R8 (d7c0c902). The edit lives in edit_pair17.py (count-checked, deterministic) and goes to heron as the build dispatch's payload.
