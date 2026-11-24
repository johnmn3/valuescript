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
  | row                                                                                                               | wall       | fold-ms | format-ms | hash                     |
  | ----------------------------------------------------------------------------------------------------------------- | ---------- | ------- | --------- | ------------------------ |
  | record v500k 1w                                                                                                   | 30,397 ms  | 30,295  | 51        | 9259dd6c5f124c92 = cfast |
  | record v500k 4w                                                                                                   | 30,522 ms  | 30,439  | 48        | 9259dd6c5f124c92 = cfast |
  | record m5 1w                                                                                                      | 310,707 ms | 309,955 | 522       | 4ca733e3dfa80073 = cfast |
  | vanilla v500k 1w (same pair, a repeat: fold store hit)                                                            | 50 ms      | 8       | 12        | 9259dd6c5f124c92         |
  | vanilla v500k 4w (repeat)                                                                                         | 46 ms      | 7       | 10        | 9259dd6c5f124c92         |
  | The record variant is correct and ~600x slower than vanilla's flat path: ~61 µs a row in the as-written transient |            |         |           |                          |
  | fold of typed maps (no ROW, no fold store, no parallel arm — workers make no difference).                         |            |         |           |                          |

## 2026-11-17 2:35 AM ET — THE CHANGE (45ce1f70c): a record row on the ROW plan, its type in the chunk, its rows read as the record

Design read from the code first: a defrecord's instance is a TYPED MAP, `(vs.core/rt-typed-t {:vs-type "<ns>/T" :f f …}
1 <word>)` (macros.vs expand-deftype-leg-kh*, kind 1), its fields registered in order under " vs-record <ns>/T"
(defrecord-core); `(->T …)` is the unit defn `(defn ->T [f…] (T--vs-new f…))`. The ROW kernel keeps [min sum max count]
per key; the record's declared fields, in declaration order, are the tuple's columns (the brief's plan).
analyzer.vs (source; the coordinator mints):

- F1's gate: f1-qverdict reads vs.core/rt-typed-t "pure" — the measured refusal (F1-OFF ? purity fold-chunk).
- rd-row-type: (->T a b c d) is a record row when ->T is that unit defn of a defrecord of this namespace (its
  --vs-record/T mark); rt = [qname fields ctor]. rd-row-get? reads slot k as (:f s) / (.-f s) / (get s :f), f the k-th
  field (as (nth s k) for the vector); rd-row-val? / rd-row-slot the value form. f6-row-slot? / -sum? / -assoc? / -seed?
  / -step?, rd-nth-pair? / rd-merge-assoc? / rd-merge-fn? / rd-merge? take rt; rd-step-rt reads it off STEP's seed. Both
  plans end in rt (chunk plan 7 elements, per-row plan 8; rd-site-form dispatches on 8 — it read 7 before); the record's
  factory joins the C-9 vars and the no-shift check (rd-row-vars); rd-row-trace! prints "U4b: the fold's value is the
  record …".
- The helpers get a prelude (rd-row-prelude via rd-helper-forms rt): (def __row-tk "<ns>/T") (def __row-mk ->T), or for
  the vector (def __row-tk nil) (def __row-mk (fn [a b c d] [a b c d])); rd-names-free? names the two.
- The flat def's entry carries rt ([nm "flat" ns rt], rd-record-e!); rd-fc-aware sets rd-fc-rt per def; rd-fc-loads reads
  a record row's field read as the row's load at its column (rd-fc-fcol), guarded by nt__fc — the tuple width when the
  chunk's type key is the site's record, else 0 (rd-fc-geo, one compare a site); (nth v J) of a record row is left as
  written (a record answers no nth); rd-fc-pure? takes (:k x) / (.-f x) as pure (MAIN rows' #(:ct %)).
- HELPER TEXT (FORMS TO POST, below): rd-tpl-vsf — __row-flat writes the record's type key into the chunk's TYPE TABLE,
  eve FORMAT-V1 §6's bytes (flags bit 2, the table's offset @28: [1][key length varint][key][fingerprint i64 = 0][0
  fields]), after the root; rd-tpl-19/20 — __row-map's HAMT path builds each row with (__row-mk …) and skips
  rt-row-map (vectors only) for a record.
  core.vs: flat-map-type-key (the type table's key, nil without one); flat-map-geom answers [b n ko kb vo ow ob nc tk fs
  tw] (the record's key, its registered field keywords, its word — nil ×3 for the vector); flat-map-rec builds
  {:vs-type key f0 v0 …} in declaration order and marks it a record of the word (rt-typed-t m 1 w) — what ->T builds;
  flat-map-row-g answers it for a typed chunk. Every FlatMap read (U1's arms, the force) reaches rows through row-g.
  No program_runtime change, no kernel change.

## 2026-11-17 2:33 AM ET — THE PROBE (rec): the record fold on the flat path answers cfast's on v500k and m5; every row reads as the record the as-written fold builds; the twins agree

Provenance: flat-u4b 45ce1f70c (the probe generated from its analyzer.vs / core.vs), R8 installed (builder
8b8f14079a8fdafc, core ebc7432b8ba95e7e), wasmtime 45.0.1, wabt 1.0.39, `vs mesh --workers 1` (C embedder), a fresh
compile of the generated program (2.5 min), load1 3.6–4.6 (three lanes running).
Route (U1 brief "How to test without a landing", r7/gen_r7probe.py's): flat/u4b/gen_u4bprobe.py rec <src/vs> builds ONE
program — the ROW helpers as rd-helper-forms emits them for a record site (rd-row-prelude: (def __row-tk
"u4bprobe/Stats") (def __row-mk ->Stats), then rd-tpl-vsf + rd-tpl-0..22, let-bound as the R7 gate did), core's FlatMap
section as edited (28 forms) as program defns x-<name>, vanilla_record's format form and MAIN rows' reduce instantiated
from rd-fc-tpl-mapv / rd-fc-tpl-reduce under rd-fc-geo with every (:f s) the load rd-fc-loads writes.
Command: `python3 gen_u4bprobe.py rec src/vs > u4brec.vs; vs mesh u4brec.vs --workers 1 -- <input> [ref|twins|-]`.

- v500k: answer hash 9259dd6c5f124c92 = cfast's; U4BCHECK flat? true, type "u4bprobe/Stats" [:mn :sm :mx :ct] (read
  back from the chunk's type table + the registry), width 4, count 407, order= true (cursor order = the HAMT's), gets=
  true (407), miss= true, nonstr= true, rows 500000 = 500000; a row prints #u4bprobe.Stats{:mn -32, :sm 331586, :mx 657,
  :ct 1263}, class u4bprobe.Stats. Probe phases on a repeat: fold-ms 4, fmt-ms 8.
- m5: hash 4ca733e3dfa80073 = cfast's (wall 288 ms).
- REF (the record HAMT the as-written fold builds — vanilla_record.vs's defns, in the same program — against the flat
  answer's rows; 21 checks a row: =, hash, class, pr-str, str, seq, keys, vals, (:mn r), (.-mn r), (get r :ct), record?,
  instance? Stats, map?, count, assoc, into {}, meta, dissoc, type, (= (->Stats …) r)): v500k 407 rows all pass, map=
  hash= pr-str= true (ref fold 31.6 s); sem50 50 rows all pass; sem3000 3000 rows all pass.
- TWINS (flatsem's lines: T = the cursor sites as the analyzer reads them + the replicas, F = the same expressions over
  (x-flat-map->map M) through the pair's own ops): sem50 7 of 7 lines SAME, sem3000 7 of 7 SAME (A1–A8, B, C — B prints
  the whole map, C first / find / contains? / items). sem50's A1 / A2 hash / A3 / A4 equal the vector flatsem's
  (r7/sem/r72-flatsem-50.out): the same fold, the same order.
- sem5 (5 stations): the answer printed right (n <= 8: __row-flat answers nil and __row-map builds the HAMT of records
  through __row-mk, the format site's guard reads it as written), then the PROBE'S OWN CHECK trapped (rc 134, out of
  bounds): it called x-flat-map-geom on that HAMT. The probe's defect, not the product's (core's arms ask flat-map? first);
  gen_u4bprobe.py now guards its checks and twins by flat-map? as core does. Rerun below.

## 2026-11-17 2:35–2:41 AM ET — THE PROBE, the rest: sem5 (a HAMT answer) and the VECTOR path unchanged

Provenance: as the 2:33 entry (flat-u4b 34f7df850's gen_u4bprobe.py, the probe guarding its checks by flat-map?), R8,
wasmtime 45.0.1, `vs mesh --workers 1`, fresh compiles (load1 4.3–5.8).

- rec sem5 (5 stations, n <= 8): flat? false (__row-flat answers nil; __row-map builds the HAMT through __row-mk = ->Stats),
  answer printed by the format site's as-written arm; U4BREF 5 rows, all 21 checks pass, map= hash= pr-str= true; twins
  7 of 7 SAME.
- rec sem3000 twins (rerun on the guarded probe): 7 of 7 SAME.
- VEC (gen_u4bprobe.py vec: the helpers with the vector prelude — (def __row-tk nil) (def __row-mk (fn [a b c d] [a b c
  d])) — i.e. vanilla's path through this change's helper text and core): v500k hash 9259dd6c5f124c92 = cfast's, m5
  4ca733e3dfa80073 = cfast's; U4BCHECK flat? true, type nil nil (no type table), width 4, order/gets/miss/nonstr true,
  rows 500000 / 5000000; twins sem50 7/7, sem3000 7/7, sem5 7/7 SAME; sem50's lines equal the record run's but for the
  rows' printing (vectors) — A1–A5, A7, A8, B's hashes identical.

## 2026-11-17 2:41–2:43 AM ET (runs) · 9:55 AM ET (read) — CORRECTION: flatsem-rec's twins "differed" on R8 — my twin's defect (its namespace), not the product's

The R8 baselines (r8base: `vs mesh sem/flatsem-rec{,-forced}.vs --workers 1 -- r7/sem/semN.txt 250000`, 9 lines each,
complete) differed on every input — only in the lines that print or hash a record (A6, B, D, E): #flatsem_rec.Stats vs
#flatsem_rec_forced.Stats. Discriminator: a record's type key is "<ns>/Stats", and the forced twin had its own namespace
(flatsem-rec-forced, copied from r7/sem's vector twins, where the namespace changes no value). Fixed at the twin: both
programs are (ns flatsem-rec); the forced twin's R8 baselines re-run (the session's usage pause, 2:43 → 9:53 AM ET,
killed nothing of mine: every output file was complete).
Re-run (9:55–9:57 AM ET, R8, the twin in flatsem-rec's namespace): r8-flatsem-rec-forced-{5,50,3000}.out byte-equal to
r8-flatsem-rec-{5,50,3000}.out (9 lines each). These six files are the "HAMT program" baselines u4b-after.sh holds the
landed flat path to: R8 runs the as-written fold (a HAMT of records), so after the landing flatsem-rec (raw flat def)
and its forced twin must each print these bytes — order, rows as records, hashes and printing included.

## 2026-11-17 10:00 AM ET — THE TYPED CHUNK, read as eve's header door reads it: accepted

Provenance: flat-u4b 68f41bb56 (gen_u4bprobe.py rec with its dump mode), R8, `vs mesh u4brec3.vs --workers 1 --
v500k.txt dump <file>` (fresh compile 182 s, load1 ~4), then `python3 flat/u4b/chunkcheck.py <file>`.
The chunk the record fold builds (flat/u4b/rec-v500k.chunk, committed): 22,008 bytes = its header's length (the vector
chunk of the VSF probe: 21,976 — the type table and its pad are the 32 bytes more); version 1, kind 0, flags 0x4 (TYPES,
no WIDE, no required-feature bits), root 21969 (tag 0x27, KMAP), symtab / shapetab 0, typetab 21976:
`type 0: key 'u4bprobe/Stats' fingerprint 0 fields []`, the table ending at 22001 inside the chunk → ACCEPTED.
chunkcheck.py is eve's header-ctx / parse-typetab (chunk.cljc at eve 036644a5c8) restated in Python, not eve's reader:
eve's JVM reader over this file (r7-era xp/vsfread.clj) is NOT run here — eve is not this lane's repo (U4a's); the file
is committed for it. Expected there: the chunk opens (TYPES is an optional bit, the table is offset-addressed), the map
reads as before, and its rows read as VECTORS — the rows are i64 COL tuples, not typed MAP nodes; eve answers records
only for typed nodes (FORMAT-V1 §6). Named, not built: rows as eve-typed nodes (see NOT DONE).

## 2026-11-17 10:05 AM ET — TIMING round 1 (probes WITH their checks): the answer's phases equal, the wall is the checks'

Provenance: R8, flat-u4b b1ee24f8f's probes u4brec.vs / u4bvec.vs (cached compiles), `VS_MESH_FOLD=<1|0> vs mesh
<probe> --workers W -- <in> -`, 3 interleaved rounds, load1 1.75–1.85 (quiet for this box). Every hash = cfast's.
Best of 3 (ms): wall · fold-ms · fmt-ms (the probe's own phases, as vanilla's MAIN line times them)

| row                                                                                                                      | rec           | vec           |
| ------------------------------------------------------------------------------------------------------------------------ | ------------- | ------------- |
| v500k 1w repeat                                                                                                          | 222 · 5 · 15  | 125 · 4 · 8   |
| v500k 1w cold                                                                                                            | 201 · 20 · 12 | 135 · 19 · 8  |
| v500k 4w repeat                                                                                                          | 178 · 4 · 8   | 122 · 4 · 8   |
| v500k 4w cold                                                                                                            | 247 · 17 · 8  | 175 · 18 · 9  |
| m5 1w repeat                                                                                                             | 192 · 4 · 9   | 144 · 5 · 9   |
| m5 1w cold                                                                                                               | 311 · 134 · 8 | 266 · 136 · 9 |
| m5 4w repeat                                                                                                             | 208 · 4 · 9   | 127 · 5 · 9   |
| m5 4w cold                                                                                                               | 281 · 72 · 8  | 191 · 65 · 10 |
| fold and format equal within a millisecond (v500k 1w's format aside: 12–15 vs 8, re-measured below); the wall's 50–80 ms |               |               |
| is the probe's CHECK section, which in rec mode builds a record per get / per forced row (x-flat-map->map, 407 gets each |               |               |
| with its geometry) — not the answer path. So round 2 measures the answer alone (lean) and the load itself (micro).       |               |               |

## 2026-11-17 10:10–10:30 AM ET — TIMING round 2: the record field read on a cursor row costs what (nth v J) costs; the answer path rec = vec within the spread

Provenance: R8 (builder 8b8f14079a8fdafc, core ebc7432b8ba95e7e), flat-u4b 7e0904cf6's gen_u4bprobe.py (rec / vec, modes
micro and lean: no checks), wasmtime 45.0.1, `vs mesh` (C embedder), load1 1.0–1.9. Raw lines: flat/u4b/results/
bars-lean-micro.log (round 1: bars-with-checks.log; the probe runs' outputs beside them).
MICRO — `vs mesh u4b{rec,vec}4.vs --workers 1 -- v500k.txt micro 4000`: the cursor reduce rd-fc-tpl-reduce writes for
(reduce + 0 (map #(+ (+ (+ (:mn %) (:sm %)) (:mx %)) (:ct %)) (vals stats))) — four loads a row (rd-fc-loads; vec:
(nth % J)) — 4000 times over 407 rows, against the same expression over the forced HAMT through the pair's own ops;
3 runs each, sums equal (356035676000):

|                                                                                                                            | cursor ns/row         | HAMT ns/row              |
| -------------------------------------------------------------------------------------------------------------------------- | --------------------- | ------------------------ |
| record rows                                                                                                                | 4,800 · 4,891 · 5,064 | 23,804 · 25,871 · 24,567 |
| vector rows                                                                                                                | 4,860 · 4,908 · 5,083 | 8,617 · 8,821 · 8,808    |
| The record row's field read on the cursor = the vector row's (nth v J): the same load (the record's guard nt__fc is one    |                       |                          |
| compare a site). Through the HAMT a record field read is ~2.8x a vector's; the cursor is ~5x the record HAMT.              |                       |                          |
| LEAN — the answer path alone (`… -- <in> lean`, VS_MESH_FOLD=1 repeat / 0 cold), 5 interleaved rounds; ms best · median ·  |                       |                          |
| (fold-ms, fmt-ms best); every hash = cfast's:                                                                              |                       |                          |
| row                                                                                                                        | rec                   | vec                      | best ratio |
| ---                                                                                                                        | ---                   | ---                      | --- |
| v500k 1w repeat                                                                                                            | 62 · 71 (3, 9)        | 68 · 70 (4, 10)          | 0.91 |
| v500k 1w cold                                                                                                              | 86 · 97 (19, 9)       | 78 · 87 (17, 9)          | 1.10 |
| v500k 4w repeat                                                                                                            | 64 · 72 (4, 8)        | 63 · 80 (4, 8)           | 1.02 |
| v500k 4w cold                                                                                                              | 80 · 86 (16, 9)       | 81 · 88 (16, 8)          | 0.99 |
| m5 1w repeat                                                                                                               | 72 · 91 (4, 8)        | 83 · 92 (5, 9)           | 0.87 |
| m5 1w cold                                                                                                                 | 200 · 221 (132, 9)    | 193 · 215 (134, 9)       | 1.04 |
| m5 4w repeat                                                                                                               | 69 · 78 (4, 9)        | 72 · 77 (4, 9)           | 0.96 |
| m5 4w cold                                                                                                                 | 136 · 146 (61, 9)     | 127 · 135 (58, 9)        | 1.07 |
| ns/row (best wall / rows): m5 1w cold 40.0 rec vs 38.6 vec, m5 4w cold 27.2 vs 25.4; v500k 1w cold 172 vs 156. Format      |                       |                          |
| phases equal (8–9 ms both); fold phases within 3 ms. Seven of eight rows within 10 % on the best wall; v500k 1w cold reads |                       |                          |
| 1.10 best / 1.11 median, where the five runs of EITHER program spread 9–11 ms (best → median) — the size of the            |                       |                          |
| difference. This is the probe (vanilla_record's sites as the analyzer writes them, core forms as program defns); the       |                       |                          |
| done bar's own number is vanilla_record.vs against vanilla_stream.vs on the landed pair (u4b-after.sh step 2).             |                       |                          |

## 2026-11-17 10:35 AM ET — STATE AT HANDBACK (flat-u4b f59b84448 and the ledger commit after it)

Commits on f9845254b (R8's sources): 45ce1f70c (the change: analyzer.vs, core.vs; specimen, probe), 34f7df850 (probe
results, guarded checks, u4b-after.sh, flatsem-rec twins), a868116ad (dump mode, chunkcheck.py), 68f41bb56 (twins in one
namespace, R8 baselines), b1ee24f8f (the typed chunk + its check), 7e0904cf6 (lean / micro modes, timing round 1),
f59b84448 (timing round 2, result logs). All forms balanced (flat/u1/formcheck.py over analyzer.vs and the probes).

### FORMS TO POST (COOP rule 2 — the ROW helper text and its neighbours are the other race lane's; post before minting)

- analyzer.vs `rd-tpl-vsf` — __row-flat: `tt` / `tkl` / `len` bindings (room for the type table), the header's flags
  (bit 2 when __row-tk) and @28 (the table's offset), and the type-table write after the root's zero-fill.
- analyzer.vs `rd-tpl-19` — __row-map: `(if (nil? f) (if (nil? __row-tk) (vs.core/rt-row-map w) nil) f)`; the row
  built by `(__row-mk …)` instead of the vector literal.
- analyzer.vs `rd-tpl-20` — the closing `]` of that vector literal becomes `)`.
- analyzer.vs `rd-helper-forms` (now [rt]) and the new `rd-row-prelude` — the helper text is read after the two prelude
  defs (__row-tk, __row-mk).
- analyzer.vs `rd-names-free?` — names __row-tk and __row-mk (and __row-pool / __row-map again, rd-ok4?'s four-name form).
  (rt-row-map and the other rd-tpl-* are unchanged.)

### WHAT THE COORDINATOR MINTS

src/vs/analyzer.vs and src/vs/core.vs (serial mint, both). No program_runtime.vs re-encode, no kernel source change
(FlatMap's shape is unchanged — still two ref fields, so U1's $fmp holds; the row type rides in the chunk). Then link,
land, and `bash specs/fold-fix/race-nk/flat/u4b/u4b-after.sh` (log: flat/u4b/after/after.log) — the tests this change
names: the traced compiles (record site + cursor sites; vanilla unchanged), vanilla_record vs vanilla_stream on v500k / m5
× 1w / 4w × repeat / cold (hashes, the 10 % bar), flatsem-rec twins vs R8's HAMT-program baselines, r7/sem flatsem twins
vs R6 (the vector path), and the fold + record test files (`vs test`).
Changed analyzer forms (all mine besides the five above): f1-qverdict; f6-row-slot? / -sum? / -assoc? / -seed? / -step?;
rd-nth-pair? / rd-merge-assoc? / rd-merge-fn? / rd-merge?; rd-site-plan2, rd-site-plan-row, rd-site-form,
rd-site-form-row, rd-site-form-chunk; rd-record!, rd-fc-record!, rd-fc-aware, rd-fc-loads, rd-fc-pure?, rd-fc-tpl-mapv,
rd-fc-tpl-reduce; new: rd-row-type, rd-row-kw?, rd-row-get?, rd-row-val?, rd-row-slot, rd-step-rt, rd-row-vars,
rd-row-trace!, rd-row-prelude, rd-record-e! (declared), rd-fc-rt, rd-fc-fcol, rd-fc-geo. core: flat-map-geom,
flat-map-row-g; new flat-map-type-key, flat-map-rec; (declare rt-typed-t).

### DONE (evidence above)

- Step 1 on R8: the record variant takes no ROW site (F1-OFF ? purity fold-chunk), 30.4 s v500k / 310.7 s m5 1w (314.3
  4w), answers = cfast's.
- Steps 2–3 as source; step 4 through the probe: answers = cfast's on v500k and m5; every row (407 / 50 / 3000 / 5)
  reads as the record the as-written fold builds (21 checks a row: =, hash, class, pr-str, …); twins 7/7 SAME on sem5 /
  sem50 / sem3000; the vector path through the changed helpers unchanged (hashes, twins); the typed chunk accepted by a
  restatement of eve's header door; the field load on a record row = the vector's nth load (micro), the answer path rec
  = vec within the spread (lean).

### NOT DONE, and why

- The traced compile showing the record site and its cursor sites, and vanilla_record.vs's own ns/row beside vanilla's:
  both need the analyzer in a builder — a mint + link + land, which a lane does not do (README rule 3). Until then the
  analyzer's REWRITE is untested by execution (R7's gate gap): the probe runs the shapes it emits, not its recognition.
  The specific risk named: rd-row-type, F1's verdict for ->Stats and f6-row-no-shift? all read the deftype expansion's
  defns (->T, T--vs-new) out of agg-defs / the census; if those are not noted there, the trace names the refusal ("STEP's
  shape is refused" / "F1-OFF ? purity" / "a meaning shift … (or the record's factory)"). u4b-after.sh step 1 reads it in
  6 s (`VS_ROW_TRACE=1 VS_LINK_CORE=0 VS_COMPILE_CACHE=0 vs compile` — the in-process compile prints the hook's lines).
- U1's arms over a TYPED FlatMap on a pair (count / get / seq / keys / vals / = / hash / str over raw M): their rows come
  through core's flat-map-row-g, changed here, so they ran only as replicas (x-flat-map-*) in the probe; flatsem-rec on
  the landed pair is their test (u4b-after.sh step 3).
- Eve: the rows are i64 COL tuples under a type table whose fingerprint is 0 and whose field list is empty, so eve's
  reader (U4a's) will read the chunk's rows as VECTORS, not records — eve answers records only for typed MAP nodes /
  BATCH rows (FORMAT-V1 §6). Writing the rows as eve-typed nodes (and eve's fingerprint) is a format change to the
  builder, the geometry and the cursor's load address, not done here; flat/u4b/rec-v500k.chunk is committed for eve's
  reader to confirm the open. Not run here: eve is not this lane's repo.
- A record of other than four fields, a record built by (T. …) or map->T, or fields read by destructuring
  ({:keys [mn]}) take no ROW site (rd-row-type and rd-row-get? read exactly the 1BRC shape); they run as written.
- Not measured: flat-map-geom's cost on a typed chunk per call (a registry find and the type word on each get through
  U1's arms) — the cursor sites pay it once a site.
  CORRECTION (10:11 AM ET): the heading above says 10:35 AM ET; it was written at 10:10 AM ET (`TZ=America/New_York date`).
