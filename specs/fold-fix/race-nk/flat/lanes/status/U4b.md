# U4b — ledger (append-only, newest at the tail)

## 2026-11-17 2:11–2:30 AM ET — STEP 1, MEASURED BEFORE ANY CHANGE: the record variant on R8 takes no ROW site (F1's purity gate refuses it) and runs the as-written fold — 30.4 s on v500k, 310.7 s on m5 (1w); answers = cfast's
Provenance: valuescript flat-u4b f9845254b (R8's sources); R8 installed at /home/user/valuescript (builder
8b8f14079a8fdafc, core ebc7432b8ba95e7e), wasmtime 45.0.1, wabt 1.0.39, `bin/vs` through the C embedder; inputs NK1
/home/user/w/bench/{v500k,m5}.txt; fresh compiles (VS_COMPILE_CACHE=0 for the traced ones). Box shared with U3/U4a and
the coordinator (load1 2.1–4.1 during these runs).
Specimen: flat/u4b/vanilla_record.vs = probes/vanilla_stream.vs with `(defrecord Stats [mn sm mx ct])`, the step's and
the merge's values `(->Stats …)`, every `(nth s J)` spelled `(:field s)` (diff: 6 lines, the header comment aside).
- TRACED COMPILE (the in-process compile prints the hook's lines: `VS_ROW_TRACE=1 VS_LINK_CORE=0 VS_COMPILE_CACHE=0 vs
  compile vanilla_record.vs -o …` — 6 s; the windowed compile filters them, the in-process one does not, so no leg edit
  is needed to trace): "ROW-OFF lines: F1 finds no reducible site in the def's init". With VS_RUNG=why added:
  `F1-OFF ? purity fold-chunk` (×7). The record's factory `(->Stats …)` is a unit defn whose body is the deftype
  expansion's `(Stats--vs-new …)` → `(vs.core/rt-typed-t {…} 1 <word>)`, and F1's gate has no verdict for
  vs.core/rt-typed-t, so add-row, fold-chunk and merge-stats infer "unknown" and F1 never offers the ROW plan the site.
  The same traced compile of vanilla_stream.vs (54 s): "VSF: stats is a flat def", "site: stats takes the streamed row
  fold over lines (20 helper forms)", "VSF: stats read by cursor sites, no force" ×2 — the discriminator is the record.
- RUNS (`vs mesh vanilla_record.vs --workers W -- <in> 250000 phases`, wall = fork..exit; hash = sha256 of the `{…}`
  and `stations=` lines, 16 hex):
  | row | wall | fold-ms | format-ms | hash |
  |---|---|---|---|---|
  | record v500k 1w | 30,397 ms | 30,295 | 51 | 9259dd6c5f124c92 = cfast |
  | record v500k 4w | 30,522 ms | 30,439 | 48 | 9259dd6c5f124c92 = cfast |
  | record m5 1w | 310,707 ms | 309,955 | 522 | 4ca733e3dfa80073 = cfast |
  | vanilla v500k 1w (same pair, a repeat: fold store hit) | 50 ms | 8 | 12 | 9259dd6c5f124c92 |
  | vanilla v500k 4w (repeat) | 46 ms | 7 | 10 | 9259dd6c5f124c92 |
  The record variant is correct and ~600x slower than vanilla's flat path: ~61 µs a row in the as-written transient
  fold of typed maps (no ROW, no fold store, no parallel arm — workers make no difference).
