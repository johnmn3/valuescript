# F5 — aggregation tables: rows F5a (macros.vs) and F5p (program_runtime.vs)

**Scope.** U2.2-CHANGES §1a row F5a (`agg-walk-form`, new, in `macros.vs`: P1/P2 recognition,
tier 2 inline, tier 1 helper call inside the fused arm only, the var checks, the `no-fuse`
marks) and §1c row F5p (`program_runtime.vs`: `vs.ThreadUnsafePscr/*` with the FRAME check;
`pscr_promote` with the order replay; the F5 frame's layout leaving a fixed-offset window for
U2.4, filewindow B1). Read at HEAD `11b29751fb3a2751b9bce0919554593ee63a7282` on
`claude/vs-1brc-o4c` (verified by `git ls-remote`; U2.1's pair `61a516ab` over kernel
`1a625b5a` is installed). Every line number below is a HEAD line I read.

**What I read.** U2.2-CHANGES.md (whole); HANDOFF.md; U2.1-RESULT.md §3 (the six pairs and
their lessons); the closing brief §2.2, §2.5, §2.6, §2.7, §K5, §K6 and §4 "U2.2"; PLAN.md
§2.A (85-183), §2.D (418-553) and the Unit 2 test list (770-853) in
`vs/bench/runs-2026-11-05/cspeed/PLAN.md`; `reviews/filewindow-2.md` B1 (50-72), B7
(193-211), N1 (213-224) — both of the reviews' F5-blocking items are in review 2; review 1
carries no B-numbered F5 item; the two banked sibling plans (TUP, LV) in
`u2.2-plan/u22-lane-plan.journal.partial.jsonl` for shape, whose `blocks`/`depends_on`
entries name this area's seams.

**The state at HEAD, said first.** F5 is half landed already — the kernel half, in U2.1's
one rebuild — and the program half is entirely absent.

- Landed (K5, K6e, K6 of the brief): the seven globals `ThreadUnsafe_THW_PSCR_HEAD / _RUN /
  _TOP / _END / _FRAME / _REGIONS / _PEAK` (`thread_word.vs:100-106`, appended last, with the
  rule-12 header comment at :90-99 restating the out-of-band chain of up to 32 (base, size)
  runs in the head run's first 64 KiB) and their fourteen exported accessors `thw_pscr_*`
  (`thread_word.vs:108-135`); the scratch backstop `_pscr_backstop` (`eve.vs:2412`), wired
  into both `tl_hold_d` d=0 arms (`tally.vs:1331`, `:1366`), `tally_permanent`
  (`tally.vs:1600`) and the region bind (`eve.vs:2435`); `hm_build_entries`
  (`hamt.vs:3298`, with the `_hb_chain` fallback at :3284-3296); `claim_regions`
  (`alloc.vs:777`), `region_foreign_mark` (`alloc.vs:1011`), `read_page_owner`
  (`alloc.vs:2236`). The rigs exist: `vs/wasm-threads/tests/kernel_direct_pscr_backstop.py`
  (incl. `globals_per_instance`) and `kernel_direct_hm_build.py` (`build_413`, `build_10000`,
  `canonical`).
- Absent: `agg-walk-form` (no match in `macros.vs`); any `ThreadUnsafePscr` / `pscr` /
  `thw_pscr` reference in `program_runtime.vs` (0) or `core.vs` (0); `VS_F5` / `VS_F5_TRACE`
  in `GUEST_SWITCHES` (`vs/scripts/vs-wasm-leg`, the array at :1557 reads `(VS_F1 VS_F3a …
  VS_RUNG)` today); `vs/test/vs/pscr_agg_test.vs` (absent; `fold_fusion_test.vs` exists);
  any table row in `vs/wasm-threads/tests/run.py`.
- So U2.2's F5 needs **no kernel rebuild and no kernel row**: its whole build is one new
  macro-side recogniser/emitter and one block of new port rows consuming landed kernel
  exports. This is the opposite of LV-0's position.

## Rows

| id | files / forms at HEAD | design | test | validate_in |
|---|---|---|---|---|
| F5-0 | The landed kernel surface F5p consumes: `thread_word.vs:100-135` (globals + `thw_pscr_*` accessors); `eve.vs:2412` `_pscr_backstop` + its four call sites; `hamt.vs:3298` `hm_build_entries`; `alloc.vs:777` / `:1011` / `:2236`. No edit in U2.2. | The contract: per-thread state lives only in the seven globals, reached only through the accessors; a run is 'FRGN' at +0 (1313296966) and 'PSCR' at +8 (1380143952), and any scratch address reaching a counted store, a permanent hold or a region bind traps. F5p's claim row must produce runs in exactly this shape or the backstop and the tally disagree about what a run is. | `kernel_direct_pscr_backstop.py` and `kernel_direct_hm_build.py` stay green on the installed pair; they are U2.1's rigs, re-run as this area's precondition check. | static |
| F5a-1 | `agg-walk-form` (new, `macros.vs`), beside `auto-walk-form` (`macros.vs:2876`) and `auto-walk-fold` (`macros.vs:3222`). Runs from a second arm of the analyzer's hook: the root-form walk whose contract is at `analyzer.vs:3810-3819` (a static unit's program namespace is replaced by `vs.macros/auto-walk-form` once; `auto-walk-busy` at `analyzer.vs:3819`). | P1 recognition (PLAN.md §2.D): the forms `(persistent! (reduce STEP (transient I) COLL))` or the bare reduce, with I one of `{}`, `(hash-map)`, `(array-map)`. STEP's body must be one of three `if-let` / `let` / `assoc!` spellings over `(get A K)`. UPD and INI must be vector or deftype literals of one arity, built from constant-index reads, the row's bindings, constants, arithmetic, `min`, `max` and compares. Single-threaded, guarded by an atom like `auto-walk-busy` (PLAN.md §2.D; its own atom beside `agg-walk-form`, or the analyzer's — the guard's home is this row's to write). A windowed compile that cannot find the step's defn refuses rather than guess. Which text the recogniser reads — source spelling or CF's canonical output — is open decision D-F5-1. | `pscr_agg_test` (below): every P1 fixture is a recognised site; a windowed compile of a site whose step defn is elsewhere refuses (no fixture exists yet — this row writes it or names the gap). | probe-pair |
| F5a-2 | `agg-walk-form`'s P2 arm (new, `macros.vs`); the generated defn it emits into the program namespace. | P2 merge recognition: fires on any top-level form holding `(reduce SYM …)` where SYM resolves to a recognised `reduce-kv` merge. The lowered site is emitted as a generated top-level defn and the `def` calls it, so no loop or `try` sits in a `def` init (the shape behind the bench's compile gap, D-2.2). This row also computes the **P2 combiner spec** — one byte per field, the enum of recognised per-component ops (0 min, 1 checked `+`, 2 max, 3 `unchecked-add`, 4 `bit-or`, 5 `bit-and`; PLAN.md §2.D, D §6) — which F5p-4's header carries at run time. The packing that carries the spec from this row to `open!` is unchosen in every doc read: open decision D-F5-6. | `pscr_agg_test`: a `def stats`-shaped P2 site (a loop in a `def` init before, a generated defn after) merges equal to the generic `reduce-kv` merge, per field op. | probe-pair |
| F5a-3 | The var check and the `no-fuse` marks, emitted by `agg-walk-form`. The mark machinery exists: `expand-no-fuse` (`macros.vs:1386`); the walk does not enter a `(no-fuse …)` form (`macros.vs:2890-2892`, `:4463`, `:4575`). | The lowering copies `add-row`'s body, so (D-1.3): refuse a `^:dynamic` name or one defined twice in the namespace; at site entry, compare the var's root with the function value captured at compile time and run the original form if they differ. The emitted loop and the deopt `reduce` are marked `no-fuse` (PLAN.md §2.D "Refusals"), stamped with the existing mark so CF's walk never re-enters F5's own generated forms. The site-entry check is emitted code in the generated defn's prologue. F6a needs the same check shape for its four other copied vars — see Collisions. | `pscr_agg_test`: `with-redefs` of `add-row` runs the original form and answers equal; a `^:dynamic` or twice-defined step is refused at compile time. | probe-pair |
| F5a-4 | Tier emission, inside ARM's arms: tier 2 inline in the per-row branch of arms (a), (b), (c); tier 1 as the generated helper `add-row__agg [tab name t]`. Neighbours: `auto-walk-fold`'s arm construction (`macros.vs:3245-3255` at HEAD: an `rt-indexed?` door to `-f1-arm2`, else `-f1-arm3`, with a `line-range?` helper door — ARM's row replaces this with the (a)-(d) table). The door this row consumes is DOOR's `rt-long?` (TUP's row). The key base for tier 1 comes from op 68 `rt-addr` (§1b OP68, the emitter reader's row). | Tier 2 is the target: after F2 and F4 in the arm, the probe-and-update state machine (F5p-3's semantics) is emitted **inline** in the per-row branch; `name` is a window and `t` an unboxed local from THE LONG BINDING EDGE. Tier 1 exists only when `t` arrives boxed: the helper's parameter edge is the one door that unboxes `t`. **Only inside a fused arm** — never over arm (d), never over an unfused lazy pipeline (u0 measured the hand-written table over the lazy pipeline as a loss: +9.0% `loop` spelling, +14.0% `reduce`, u0 §E). Emitted shapes stay on unboxed code: nested `if`s, never `and` (`and` expands to a `let`, not a fused test); every stored value bound to a `let` local first (`w5-rung-simple?`); op 68 kept outside `w5-rung-num-op?` and the memory-arm guard rule (all PLAN.md §2.D). **B7 constraint (filewindow-2): tier 2 inlines loads of TOP, never sets** — every write to a `ThreadUnsafe_THW_PSCR_*` global goes through the `thw_pscr_*_set` kernel accessors or a port bump row, so no `ThreadUnsafe_` global can enter the mesh's adopted globals image. `VS_F5_TRACE` fails a test when the frame is boxed; the gate is an `f5-on?` beside `f1-on?` (`analyzer.vs:3885-3888`, the `System/getenv` pattern) — which file reads `VS_F5` is a seam with CF (Collisions). Tier 1's site spelling is open decision D-F5-3. | `pscr_agg_test` (the boxed fixtures — integral Double `12.0`, `t` alternating 5 / 3e9 — exercise tier 1); the done-bar gate: at 1 worker on serial wasmtime `VS_F5_TRACE` shows tier 2 taken and `VS_RUNG=why` shows 0 RUNG-OFF in `<site>__line-fold` (U2.2-CHANGES §3). | probe-pair |
| F5p-1 | New rows in `program_runtime.vs`, namespace `vs.ThreadUnsafePscr`: the claim. Kernel calls: `kernel/claim_regions`, `kernel/region_foreign_mark` (imports of `alloc.vs:777` / `:1011`); owner slot read by `read_page_owner` (`alloc.vs:2236`). Shape precedent in the same file: `mm_reserve` (`program_runtime.vs:21495-21505`) — claims k regions, foreign-marks them, stores k at +4, atomic-stores 'FRGN' at +0 last, tables begin at +65536. | PLAN.md §2.A "Claiming a run", with the three steps `mm_reserve` does **not** do: (2) atomically store a non-page tombstone at **every** region base of the run before anything else (a reused region's stale page magic must never be walked); write +8 'PSCR' and +44 the owner allocator id; +0 'FRGN' stored **last** and atomically, in `mm_reserve`'s order. The chain of runs is kept out of band: up to 32 (base, size) pairs in the head run's first 64 KiB; no run carries a link word (rule 12). Runs are never freed (kept for the instance's life, as `tmemo`'s are, `program_runtime.vs:3272`). Growth: reuse the first chained run that fits; claim a new run of at least twice the size only when none fits; if the claim fails (the 2 GiB ceiling) `open!` answers 0 and the site runs its original form. `thw_pscr_regions` is written here, at claim. Tables start 64 KiB into the run. | `pscr_agg_test` lifetime fixtures read the result through F5p-7's `stats` (flat regions over grow/close/reopen ×100); `kernel_direct_pscr_backstop.py` is re-run against a run this row claimed — the port's claim is the rig's first program-side producer. | probe-pair |
| F5p-2 | `open!` / `close!` (new, `program_runtime.vs`), the FRAME check in every `vs.ThreadUnsafePscr/*` row, and the frame layout. State: `thw_pscr_frame` / `thw_pscr_run` / `thw_pscr_top` / `thw_pscr_end` (`thread_word.vs:102-105`, accessors `:112-127`); the saved words live in the table header (F5p-4). | `open!` saves the previous RUN, TOP, END and FRAME in the table header and makes the new table the current FRAME; `close!` restores **all four** (D-1.0's fix: restoring only TOP leaks runs and overruns the old run). Every `vs.ThreadUnsafePscr/*` row traps unless the table it is given is the current FRAME (PLAN.md:137), so an out-of-order close fails loudly. Frames are LIFO; a nested mesh task (`$vs_help` runs tasks inline) opens and closes inside its parent's frame, so no transform.py change (fw-2 N1 holds, given B1). The emission site wraps the arm in `try`/`finally` (F5a's emission; U2.1's lesson: a `try` in **core.vs** lowers into lifted closures — the arm is program code, not core, so the lesson binds only if any part of this lands in core.vs, which none does). **B1 layout (filewindow-2, BLOCKING, this unit's half):** one PSCR frame per fused arm. U2.4's file window is a fixed-capacity sub-allocation **at the frame's base**; the F5 table bump-allocates **above** it. So the table's bump base is frame base + a fixed window offset from the first allocation — never the frame base itself — and growth (F5p-3) bumps above that offset too, since growth under a live window is B1's exact failure. A line longer than the window is a deopt, never growth (U2.4's rerun; not built here). Where the offset lives is open decision D-F5-2. | `pscr_agg_test`: grow, close and reopen 100 times with a flat region count and no byte changed past the old run (D-1.0's deftest); `close!` after a throw; an out-of-order close traps. The U2.4-side test (F5 over a file range, line longer than the window) is U2.4's row, named here as the layout's consumer. | probe-pair |
| F5p-3 | The one row: probe-and-update (new, `program_runtime.vs`). Reads `str_key_long` (`program_runtime.vs:21970`; its comment at :21967 states the 8,192 rule) and the `str_key` canonical-key rule (PLAN.md §2.D cites `program_runtime.vs:21954-21969`). | One row, in order (PLAN.md §2.D "One row"): (1) a word-at-a-time multiply hash over the key text, the masked final load **skipped when no bytes remain**; (2) ctrl tag, then h32, then length, then a **full word-by-word key compare** with the last word masked (closes bench defect 3); (3) on a hit, compute all new field values into locals, then store — `min`/`max` are compare-and-select, `+` and `inc` stay checked; (4) on a miss, the **reserve step runs before any store**: it makes room in the key-record chain, ctrl, slots and log, or it answers 2 (deopt) — also answering 2 for a key `str_key_long` would key by content (a text over 8,192 B, or exactly 8,192 B led by an escaped byte; the door already refuses texts of 8,191 B or more, so this is a second guard). After the reserve, fields are written, the ctrl tag last, the log entry committed. Growth re-inserts by walking the log; reaching cap 2^20 is deopt. This row is the semantics that F5a-4 inlines for tier 2 and that the tier-1 helper and `absorb!` call — one semantics in (at least) two texts: see Risks and open decision D-F5-5. | `pscr_agg_test` store-order fixtures: a permuted-operand UPD; an overflowing operand inside `try`, after which the table equals its state after the previous row (the reserve-then-commit proof); the equal-(h32, length) collision kept separate; hashing fixtures (`t` alternating 5 and 3e9 — unboxed and boxed bodies hash alike; a key length that is a multiple of 8 at a block's end). | probe-pair |
| F5p-4 | The table layout (data contract; new, `program_runtime.vs`). Slot body ties to TUP's struct layout: the body from slot +16 is byte for byte a struct block's +256 onward (K6a/K6b, landed), which is what makes F5p-5's promotion a `memory.copy`. | Header, 128 B: 'PTAB', cap (4,096 by default), mask, count, field count nf, stride, shape, flags; absolute addresses of ctrl, slots and log; the key-chain pointers; the saved previous RUN/TOP/END/FRAME (F5p-2); **the P2 combiner spec** (F5a-2), one byte per field — never a value word, so rule 12(b) holds. Ctrl: cap bytes plus 8; 0x80 means empty; `open!` writes all of them (the builder initialising the field it reads, not zeroing). Slots, 64 B each, one cache line; fields are i64; up to 5 fields fit, larger shapes use stride 128: +0 h32; +4 absolute address of the key text **inside this table's key record**, never the input leaf; +8 key length; +12 entry index; +16 tag 0x1A; +17 flags (0x84 uniform, 0x40 typed); +18 pad; +20 shape; +24+8i field i. Log: `[record:i32][slot:i32]`, in insertion order. Key-record chain, bumped from TOP within the run: 16 B of xxh3_128 over the canonical key; i32 klen; then `0x01 [0x03] text` (the `str_key` rule); padding; 8 B of slack — exactly a HAMT node's hash entry and kv key bytes, so the key's liveness never depends on the input or on any slab block. | Static as a contract; exercised by every F5p-5 fixture (promotion equality is the layout's proof). The §2.A bound is its size check: a 4,096-cap table with no growth is ≈303 KB (header 128 B; ctrl 4,104 B; slots 4,096 × 64 = 262,144 B; log 2,048 × 8 = 16,384 B; key records ≈413 × ~48 B ≈ 20 KB) plus the 64 KiB offset, inside one 1 MiB region. | static |
| F5p-5 | `pscr_promote` with the order replay (new, `program_runtime.vs`). Calls: `hm_build_entries` (`hamt.vs:3298`); `tr_new` (`program_runtime.vs:25726`), `tr_persist` (`:25828`); the order machinery `kfp` (`:19758`), `aord_tadd` (`:19838`), with `tr_persist`'s own replay call at `:25792`. Shape cells are TUP-4's row. | Mode 2 builds the persistent map; modes 0 and 1 wrap it by reusing `tr_new` / `tr_persist` over a mode-2 promotion, instead of hand-replicating flag bits. Keys: the key records are copied verbatim into nodes. Map: `hm_build_entries` builds the canonical HAMT in one pass (counting sort per 5-bit level; collision buckets in key-byte order; children through `slot_store` into real pages; each node sealed); a node past 65,535 B falls back to the generic build. Values, the default for an unhinted program (uniform tuples, §2.B, Q1): `struct_alloc(shape)` with the 0x80\|nf flags byte, the type word, lid and flags, `memory.copy(b+256, slot+16, 8+8n)`, the pending seal. With `^Stats` (HINT's recorded hint), the same steps make typed tuples. The `VS_STAB_VEC=1` arm: `mk_lng` per field plus `vec_from_slots` — a reshaping promotion, reported as the rule-26 gap (invariant J forbids inline scalars in a vector). **Order replay** (array-map order, n ≤ 8, `{}`'s insertion order): promotion replays `aord_tadd` over the log; each fingerprint is `kfp` (24-bit FNV-1a) over the record's canonical bytes; the order turns off at the 9th key or on a duplicate fingerprint; while on, promotion writes +336 = n and the fingerprints at +337 + 3j. Where `VS_STAB_VEC` is read and where the mode operand comes from is open decision D-F5-4 (TUP's `depends_on` assigns both to F5a). | `pscr_agg_test` promotion equality: promotion = generic, with equal `hash`, for n = 0, 1, 7, 8, 9, 413 and 10,000, in both the tuple and `VS_STAB_VEC` arms; keys leading with `:` or bytes 3-7; 8-key insertion order with a forced duplicate fingerprint, and a 9th key; `hm_check_canonical` = 0; the `VS_STAB_VEC` arm at n = 10,000 with values above 4,095. | probe-pair |
| F5p-6 | Deopt by promotion, and `absorb!` (new, `program_runtime.vs`). The generic path's key trap: `k7tokey` (`program_runtime.vs:9891` ff., per the LV map). | **Deopt by promotion:** when the door refuses mid-reduce, the table is promoted to a live transient equal to the generic one after the same rows; the original STEP then runs on this row and the generic `reduce` continues over the rest. Rope and keyword keys trap in the generic path today, so their fixture can only be "traps identically". **P2 merge:** `absorb!` makes two passes — read-only, then stores — so it is all-or-nothing per map; each value may be a uniform or typed tuple of nf Longs, read by layout (TUP's layout), or a vector of nf Longs. **F6 interface** (the engine is F6c's row; this row is its precondition): workers promote (mode 1) before their results cross threads; main absorbs the W maps into its own table and promotes once; no scratch ever crosses a thread (rule 12(a)). | `pscr_agg_test`: deopt after 413 keys, then 100 generic `assoc!` touching the promoted nodes, a flush, and `=` against the generic map (D-1's missed fixture); a result without `persistent!`, followed by 100 `assoc!`, a flush and `=`; overflow throws the same exception and message; cap reached; a `dissoc!` branch. | probe-pair |
| F5p-7 | `vs.ThreadUnsafePscr/stats` (new, `program_runtime.vs`). Counters: `thw_pscr_regions` / `thw_pscr_peak` (`thread_word.vs:105-106`, accessors `:128-135`), written at claim (F5p-1) and at bump (F5p-3 / the bump row). | `stats` answers [regions claimed, peak TOP − run base] for this thread — a read of the two per-thread counters. Done bar (U2.2-CHANGES §3): 1 region claimed per worker, flat across slices, at 500k and 5M on 4 workers; and `VS_TALLY_STATS`: 0 tally operations per row on the table path (the table path never names a counted store — the backstop of F5-0 is what makes a violation loud instead of silent). | The mesh run (F5-MESH) reads `stats` per worker; the §2.A peak-scratch bound (one ≈303 KB table + 64 KiB offset in one 1 MiB region; main's absorb table the same size) is graded from its second element. | probe-pair |
| F5-MESH | The mesh obligations. New rows in `vs/wasm-threads/tests/run.py` (Python) — at HEAD `run.py` has no table/pscr row. Rig neighbour: `kernel_direct_pscr_backstop.py` (exists). | PLAN.md §3 "Thread safety under vs-mesh", and U2.2-CHANGES F5p's test column: 4 workers × 50 tasks with tables open at once, results equal to serial; `@(future @(future <table fold>))` on one worker (nested frames, LIFO — fw-2 N1, which holds given B1 provided a `try`/`finally` close restores FRAME on a throw **inside the helped task**); per-worker claimed regions flat after 200 tasks, read through F5p-7's `stats`. No scratch crosses a thread; each instance's globals are its own (`globals_per_instance` is the kernel-level half of this claim). | The rows themselves, run under vs-mesh on the probe pair that carries F6 (pair 3), since tables-open-at-once across workers only means anything with the engine dispatching. | probe-pair |
| F5-TEST | `pscr_agg_test` (new file, `vs/test/vs/pscr_agg_test.vs`) — absent at HEAD, this area's to write. | The fixture list is PLAN.md:782-806, carried whole: promotion equality (F5p-5); deopt and key fixtures (integral Double `12.0` — a Double carrying the 'dbl' mark, per TUP's risk note on the emitter's unmarked integral FLOAT64 boxes; a BigInt; keyword and rope keys trap identically; keys of 8,191, 8,192 with and without an escaped lead byte, and 8,193 B; overflow's exception and message; cap; `dissoc!`); store order (F5p-3); hashing (F5p-3); lifetime and frames (F5a-3, F5p-2). Serial parts run on probe pair 2 (U2.2-CHANGES §2 step 4: pair 2 adds F5, TUP, DOOR, HINT); the full test set runs on pair 3. | Itself; plus the gates `dsl-port-gate` IDENTICAL and `check-import-dag` (PLAN.md §3 Unit 2 gates). | probe-pair |

## depends_on

- **U2.1 is landed** (pair `61a516abcfb768a3` / core `18129d6590733da6` over kernel
  `1a625b5a`): K5's backstops, K6e's PSCR globals and accessors, K6's `hm_build_entries` —
  all verified present at HEAD (F5-0's lines). Without them F5p would need a kernel rebuild
  that U2.2 does not carry (a defect found later in a front-loaded item costs one
  kernel-rebuild plus a probe pair, 1,236 + 360 s, charged as a rule-22 miss — brief §K6).
- **CF and ARM land first** (probe pair 1, U2.2-CHANGES §2 step 3): tier 2 is emitted into
  ARM's arm table, and pair 1 reads `VS_RUNG=why` on arm (a) — "any reason other than F5's
  missing table joins this list before F5 is written". F5 is pair 2 (§2 step 4).
- **DOOR, TUP-4, HINT** (pair-2 siblings): F5a-4's door is DOOR's `rt-long?`; F5p-5's
  uniform arm needs TUP-4's per-arity shape cells and `struct_alloc` with 0x80|nf; the
  `^Stats` hint HINT records is what F5p-5 reads at promotion. F4 and F5 both read the
  STRING_LEAF CID constant row (TUP's `blocks`).
- **Tooling §1e**: `VS_F5` and `VS_F5_TRACE` added to `GUEST_SWITCHES` and read through the
  cache key's `switches` line, or neither switch reaches any guest — Unit 1 measured
  exactly that defect ("every switch was ignored").

## blocks

- **F6a / F6c.** F6's S1–S4 recognition reads F5a's recognition output: the per-key monoid
  proof is a proof over P1's UPD/INI shapes, and the ordered combine consumes F5p-6's
  `absorb!` and F5a-2's combiner spec. Vanilla at 1 worker reaches the table **only**
  through F6's W = 1 engine (brief §2.7) — F5 landed alone changes no vanilla number; the
  done bar's fold marginal (≈55 ns a row at 1 worker plus the measured compare) is an
  F5-through-F6 number.
- **U2.4's file range.** F5p-2's B1 layout — window at the frame's fixed base offset, the
  table bump-allocating above it, one frame per arm — is the precondition for U2.4's window
  sharing the frame. B7's transform.py exclusion is the tooling reader's row, but its
  trigger case is F5a-4's inlined bump; the amendment (globals set only inside kernel row
  functions; tier 2 inlines loads, never sets) is written into F5a-4 as a constraint, not
  left to U2.4 to discover.
- **The done bar** (U2.2-CHANGES §3): `VS_F5_TRACE` tier 2 taken at 1 worker on serial
  wasmtime; 0 tally operations per row on the table path; `vs.ThreadUnsafePscr/stats` at
  1 region per worker, flat, at 500k and 5M on 4 workers; maxrss 98 MiB at 500k / 1w and
  221 MiB at 5M / 1w (the table itself is not the risk to these; the unfused paths are —
  LV's risks price the string cache at ≈323 MB at 500k on a door miss).

## collisions

- **CF (canonical form) — `macros.vs` / `analyzer.vs`, form-level.** `agg-walk-form` is a
  neighbour of `auto-walk-fold` (`macros.vs:3222`) and `auto-walk-form` (`macros.vs:2876`);
  recognition runs from the analyzer hook whose dispatch CF and HOOK are rewriting in the
  same landing (`analyzer.vs:3807-3869` at the change list's citation; the walk contract at
  `:3810-3819`). One owner per form: `agg-walk-form` and its generated defns are F5a's; the
  hook's arm order is shared. The sharp edge is D-F5-1: CF normalises **every**
  reduce-shaped spelling, P1's included, so the recogniser's input text is a joint
  decision, not F5a's alone.
- **ARM — the arm table.** Tier 2 is emitted inside ARM's arms (a)/(b)/(c), after F2 and
  F4 in the per-row branch. ARM owns the table and the door test on SRC; F5a owns the state
  machine inlined into the branch and the `VS_F5_TRACE` content. Arm (b)'s partition
  carrier is vanilla's `fold-chunk` shape (F-C1a's `prog-h-lzpvcells` over its parent's
  range), which is also F6c's W = 1 case.
- **F6a — `macros.vs`, the var-identity mechanism.** F5a-3's site-entry identity check
  (for `add-row`) and F6a's (for `add-row`, `parse-line`, `parse-tenths`, `fold-chunk`,
  `merge-stats`) are one mechanism with two rows' worth of names. Owner split to write
  before either row is built: the emitted check form is shared macros code; F5a owns its
  use at table sites, F6a at engine sites. F6a also reads F5a's recognition for the
  per-key monoid proof — if F5a's UPD/INI shape grammar changes, F6a's proof surface
  changes with it.
- **TUP / DOOR / HINT — pair-2 siblings.** Named from TUP's own plan: "F5p:
  `pscr_promote`'s uniform-tuple arm needs `struct_alloc` with 0x80|nf and the per-arity
  shape cell. `absorb!` reads tuples by their layout." / "F5a: the tier-1/tier-2 door uses
  `rt-long?`. F4 and F5 read the STRING_LEAF CID row." / "F5a decides where `VS_STAB_VEC`
  is read and where the promotion mode operand goes." (D-F5-4.) HINT's `:tag` field hints
  and the typed-literal arm are the same door's other side: a hint chooses the
  specialisation, the door test stays (D-1.2).
- **LV — file-level only.** LV's `files_owned` lists `program_runtime.vs` as "Shared with
  TUP, F4, F5p and DOOR". F5p adds only new names to the port, so there is no shared
  **form**; but LV rides probe pair 1 and F5 pair 2 on the same file and the same mint
  (U2.2-CHANGES §2 step 2: one mint call over the five files, the port records with them),
  so the pair-2 port text is written over LV's pair-1 text. LV-0's representation decision
  touches F5 only through arm (a): a fold over a line view with F5 inside is vanilla's
  shape, and the view's door is ARM/LV's, the table F5's.
- **OP68 / tooling (§1b, §1e).** Op 68 `rt-addr` is tier 1's key base, and `VS_F5_TRACE`
  is listed inside §1b's OP68 row: the switch's emitter plumbing is the emitter reader's;
  what the trace **says** (tier taken; frame boxed = test failure) is F5a-4's. §1e's
  `GUEST_SWITCHES` addition is the tooling reader's row; F5a's `f5-on?` getenv read
  (D: which file) must agree with how CF's `f1-on?` reads `VS_F1` (`analyzer.vs:3888`) or
  the two gates drift.

## files_owned

- `vs/src/vs/macros.vs` — `agg-walk-form` (new) and its emission helpers; shared with CF,
  ARM, ST, HINT, F6a, HOOK.
- `vs/src/vs/analyzer.vs` — only if the hook's second arm or the `VS_F5` gate lands there
  (D-F5-1 / the `f5-on?` seam); otherwise read-only for this area. Shared with CF, HOOK,
  FWD.
- `vs/src/vs/kernel/wasm/program_runtime.vs` — the `vs.ThreadUnsafePscr` rows (F5p-1..7);
  shared with TUP, LVp, F4, DOOR.
- `vs/test/vs/pscr_agg_test.vs` (new).
- `vs/wasm-threads/tests/run.py` — the F5-MESH rows (shared file; the rows are this
  area's).
- Records of the edited defs (vs.macros, vs.kernel.wasm.program-runtime; vs.analyzer if
  touched).
- Ledgers this area owes (§1e): `vs/docs/memory-model.md` rule 12's reading of the
  boxed-Long handle with Q1 quoted (brief §2.6 — "It is not left implicit"); eve FORMAT.md's
  scratch-header line (the ledger file itself is one of TUP's `unclear` items — no file in
  the tree matches the name; this area's line rides whichever file the planner settles).

## risks

- **One semantics, two texts.** Tier 2 is an inline copy of F5p-3's state machine emitted
  by macros; tier 1 and `absorb!` call the port's row. Reserve-then-commit, the compare
  order and the deopt answers must agree byte for byte, and nothing in the docs names an
  agreement mechanism. The fixtures that separate the tiers are thin: the boxed fixtures
  exercise tier 1, the tier-2 claim rests on the 1-worker `VS_F5_TRACE` gate. A drift
  between the two texts would pass both and still be wrong (D-F5-5).
- **B1 is a layout promise made a unit early.** U2.2 fixes the frame layout; U2.4 spends
  it. If the window offset is hard-coded at a value U2.4's block size later contradicts,
  the fix costs a re-mint of the port records plus every arm's emission. The offset's
  **home** (D-F5-2) matters more than its first value.
- **Emission quality is the done bar.** Tier 2 "taken" is a rung claim: if the emitted
  branch boxes the frame or demotes a slot, `VS_F5_TRACE` fails the test and the fold
  falls to the ≈13.5 µs-a-row bound (PLAN.md §3's stated fallback). The emission rules
  (nested `if`s, locals first, op 68 outside the guard) are all in F5a-4 because each one
  is a measured rung loss when broken, per PLAN.md §2.D's review table.
- **The claim-failure path is unfixtured.** `open!` answering 0 at the 2 GiB ceiling runs
  the original form, but no fixture in PLAN.md:782-806 covers a failed claim, and the
  counters' behaviour on one (is a region counted before the claim completes?) is
  unspecified. `stats` flatness after 200 tasks could hide it. Named as a gap for the
  planner, not silently absorbed.
- **Mint blast radius.** `macros.vs` mints at 112.5 s and the port records ride the same
  five-file mint (U2.2-CHANGES §2); a pair-2 defect in either file costs the pair's
  re-mint. U2.1's lessons bind: run `tools/preflight-mint.py` before every corpus mint
  (its FORWARD-UNDECLARED rule caught a 3-minute stop; the bare-`(long …)` spelling stop
  cost 13 — inside **vs.core** only core spellings resolve; `macros.vs` is the compiler's
  own file, but any F5 helper that lands in core.vs — none is planned — would inherit the
  rule whole).

## unclear — open decisions (options and evidence; none decided here)

- **D-F5-1 — which form `agg-walk-form` recognises.** PLAN.md §2.D's recognition text
  names source spellings (`(persistent! (reduce STEP (transient I) COLL))`) and says
  recognition runs "from a second arm of the analyzer's hook"; the review table (D-2.2,
  A-2.2) says "F5 recognises the pattern after F1", and CF rewrites every reduce-shaped
  spelling — P1's included — into `(rt-reduce CTX SRC XF RF INIT)`. Options: (i) the agg
  arm runs **before** CF's normalisation in the hook and stamps its sites `no-fuse`, so
  CF leaves them; (ii) the recogniser reads the **canonical** form and pattern-matches
  the RF/INIT shape there. Evidence for (i): §2.D's forms are source text, and P2's
  trigger (`(reduce SYM …)` in any top-level form) is a source-level shape CF would
  already have rewritten. Evidence for (ii): "after F1", and one walk is cheaper than
  two. The `no-fuse` marks of F5a-3 exist under either option.
- **D-F5-2 — B1's fixed offset: its home and its value.** Filewindow-2's B1 amendment:
  the window is a fixed-capacity sub-allocation at the frame's base, the table
  bump-allocates above it; B3 sizes the window as block + carry + 8. No doc read names
  the capacity number, and it is U2.4's block size to choose. Options: (i) a layout
  constant fixed in U2.2's port rows now, at a value U2.4 must then fit inside;
  (ii) the bump base is a word `open!` computes as frame base + a window constant owned
  by the F4/U2.4 rows, so U2.2 fixes only **where** the number lives. U2.2 must not
  silently pick (i) at a guessed value.
- **D-F5-3 — tier 1's site spelling.** PLAN.md §2.D: "(a) a `loop` over `first` / `next`;
  or (b) `reduce` with a generated step closure, deopting through `reduced` plus a
  generic continuation. Unit 2's frozen list names the winner." U2.2-CHANGES' F5a row
  does **not** name it (verified at HEAD: the row says only "tier 1 a helper call inside
  the fused arm only"). Evidence: D-2.3 — tier 1 alone is single-digit percent at 500k,
  the gain arrives at tier 2; u0 measured both spellings (u0 §E; the restated ceiling is
  ≈3.45 µs a row minus the site's added costs). Options: find u0's winner in the u0
  record and write it into the list, or measure both on probe pair 2 and write the
  winner in before the freeze (rule 22 — a site found/named after the freeze is a miss).
- **D-F5-4 — where `VS_STAB_VEC` is read, and where `pscr_promote`'s mode operand
  comes from.** Assigned to F5a by TUP's `depends_on`. The mode (0 transient-wrap /
  1 worker partial / 2 build) is a caller fact: options are an explicit operand on the
  promote row passed by the emission, or three rows. `VS_STAB_VEC`'s read: at promotion
  time in the port (the port has the `System/getenv` export, `program_runtime.vs:21202`
  per the LV map) or baked by the emission at compile time like `VS_F1`'s read
  (`analyzer.vs:3888`). The two choices interact: a baked read makes the A/B
  leave-one-out gate (PLAN.md §3) a recompile; a port read makes it a rerun.
- **D-F5-5 — the state machine's two homes.** Tier 2 inlines the machine (F5a-4); the
  port's step row serves tier 1 and `absorb!` (F5p-3). Unchosen: whether tier 2 also
  falls back to the port row when the arm cannot inline (e.g. nf > 5 / stride-128
  shapes, or a stage set the emitter refuses), or is always fully inline; and which
  test rows pin the two texts to each other beyond the current fixture split. Options:
  (i) always inline, port row only for tier 1 / absorb (PLAN.md's text as written);
  (ii) inline the probe, call the port for reserve/commit (fewer duplicated steps, one
  more call per row — priced against the ≈55 ns bar before choosing).
- **D-F5-6 — the combiner spec's packing.** F5a-2 computes the per-field op bytes at
  compile time; F5p-4's header carries them at run time. No doc read says how they
  travel: options are an `open!` argument (a packed i64 for nf ≤ 8, a byte string
  above), a word in the generated defn's closure, or a second generated row per site.
  Small, but it is the F5a↔F5p seam every P2 site crosses.

## first_steps

1. **Static.** Re-grep at HEAD `11b29751fb3a`: the landed kernel surface (F5-0's lines)
   and the four absences (`agg-walk-form` in `macros.vs`; `pscr` in
   `program_runtime.vs` / `core.vs`; `VS_F5` in `GUEST_SWITCHES`; `pscr_agg_test.vs`).
   Write D-F5-1..D-F5-6 into U2.2-CHANGES before any edit (rule 22), with the planner's
   answers where the record already settles them.
2. **F5p's port rows** (F5p-1..F5p-7) against the kernel accessors; check
   `scripts/dsl-port-gate program-runtime` reads EMITTED; run
   `kernel_direct_pscr_backstop.py` and `kernel_direct_hm_build.py` against a run the
   port's own claim produced. Session-first does not apply (the port is not served by
   the dev image the way core.vs is — U2.2-CHANGES §2 step 1 names core.vs rows for THE
   SESSION; the port rows go to the probe pair).
3. **`agg-walk-form` + tier emission** in `macros.vs` (F5a-1..F5a-4), the `f5-on?` gate
   beside `f1-on?`, and `pscr_agg_test`; run `u2/tools/preflight-mint.py` over
   `macros.vs` and `analyzer.vs` (U2.1-RESULT §3's stops were all name-resolution and
   forward-reference stops); hand everything to probe pair 2 with TUP, DOOR and HINT,
   and the F5-MESH rows to `run.py` for pair 3.
