# C-level speed for vanilla ValueScript: design and build plan

_Planned 2026-11-06 ET from HEAD `214c65acb4` (branch `claude/vs-1brc-o4c`). This was read-only work: nothing was edited, built or run, apart from a byte count on the data file. Tags: **[M]** measured, with its receipt. **[V]** verified by reading the code, here or by a reviewer. **[E]** estimate, with its basis._

_The input was incomplete. Designs A (persistent scratch) and B (typed door) arrived in full, each with two skeptic verdicts. Design C (compiler passes) stopped partway through F1, and the fourth design was missing. So the plans for F2–F6 below come from C's list of what exists, the F-table in REPORT.md §5, and code I read for this plan. **No skeptic has reviewed them.** Each is marked "unreviewed" and should get a review before its unit's change list is frozen._

---

## 1. Summary

**The architecture.** The compiler takes the vanilla fold and makes it one call-free loop (F1). It removes the per-row tuples (F2) and keeps every row operation as unboxed i64 (F3). It reads lines as byte windows into the input, so no strings are made per row (F4). The `transient {}` accumulator becomes a per-thread **persistent-scratch stats table** (F5). Its 64-byte entries hold each station's numbers as the exact body bytes of an eve struct block. A standard hint (`^Stats [t t t 1]`, or with no hint, an all-Long uniform tuple) fixes that body's layout **at the door**: where the value is made. At `persistent!`, each entry is "allocated and zipped into place": one struct allocation and one `memory.copy` of the body, with no reshaping. The fold is then split across workers by byte range (F6). Each worker has its own table, and main merges them in one more table loop.

**The speed path at 500k rows, 1 worker:**

| Stage     | Time                          | Basis                                              |
| --------- | ----------------------------- | -------------------------------------------------- |
| Today     | 27.39 s best, 33.23 s default | [M] u1m/RESULT.md                                  |
| After CL1 | ~19–25 s                      | [E] the fused variant of 2026-10-25                |
| After CL2 | unknown                       | [E] floor = CL0's measured slurp + split time      |
| After CL4 | ~0.2 s                        | [E] the target is the hand-tuned bench: [M] 201 ms |

**Proven.** On this runtime the hand-tuned loop runs at 55 ns a row marginal [M]. The rung (unboxed i64 code) costs 1 ns an iteration against 500 ns off it [M] (STATUS:832-835). Changing the program's shape alone bought 1.6–2× [M] (STATUS:818-824).

**Hoped.** That a compiler reaches the hand-tuned shape on its own, and that a scratch table costs what the hand-tuned foreign window costs.

**Not addressed by any design here.** Of the hand-tuned bench's 201 ms, 174 ms is start-up [M] (`marginal.txt`, 1k rows). C's whole run takes 11 ms. "C level" at 500k therefore needs a start-up unit that does not exist yet. The comparison this plan can win is ns per row, and 1B-row wall time.

---

## 2. Components

### 2.1 The persistent scratch (A, cut down to what F5 uses)

**Design.** A scratch region is one 1-MiB region, claimed the way `mm_reserve` claims a window (`program_runtime.vs:21472-21481` [V]). It is marked foreign, so every region walk, free path and tally path already treats it as not ours:

- `foreign_skip` skips it (`alloc.vs:1522-1527`);
- `tl_desc` returns 0 for it (`tally.vs:353-412`);
- `free_block_off` and `rt_emit` refuse it (`alloc.vs:3352-3420`, `retire.vs:236-251`).

A new bit set, `RFL_SCRATCH = 74000`, sits in the region-free-list region: 64 words, one bit per region slot. Bytes from 74,000 are unused [V, both verdicts]. `_rfl_root` initialises the set by copying the foreign loop at `alloc.vs:880-888`.

**Region header.** Every word is written first, and `FRGN` is stored last with an atomic store, in mm_reserve's order.

| Offset  | Field                                                                          |
| ------- | ------------------------------------------------------------------------------ |
| +0      | `FRGN` 1313296966                                                              |
| +4      | run count = 1 (always one region)                                              |
| +8      | `SCRT` 1414677331                                                              |
| +12     | kind = 1                                                                       |
| +16     | generation                                                                     |
| +20     | 15 (the class word `_slot_room_ok` reads; `eve.vs:4087-4093`)                  |
| +24     | limit                                                                          |
| +28     | top                                                                            |
| +32..43 | written 0                                                                      |
| +44     | owner allocator id, in the slot `read_page_owner` reads (`alloc.vs:2236-2241`) |
| +48..63 | written 0                                                                      |

The thread's head region also holds:

- +64..191: an **out-of-band chain array** of 32 region bases, plus its count. No region carries a link word.
- +192..1215: a mark stack of 64 × 16 B, each entry `[region-index][top][gen][spare]`.
- Blocks start at +1216 in the head region and at +64 in the others, 16-aligned.

**Kernel functions** (alloc.vs, exported to programs as `rt-scr-*`):

- `scr_claim`
- `scr_alloc(size)`: bump allocation. No zeroing, no log note.
- `scr_mark() → depth`: when the stack is full it returns the sentinel −1, and the caller takes the generic path.
- `scr_release(depth)`: rewind the bump pointer and increment the generation.
- `scr_free_region`: write `SCRX` at the region base, clear the bit, then call `region_free_push(base, retire_min_safe_epoch()-2)`. This is EH1's stamp (`alloc.vs:2600-2602`).
- `scr_free_thread`: called from `alloc_release_thread_pages` (`alloc.vs:4049`).
- The dead-run walk (`alloc.vs:3544-3549`) learns `FRGN`+`SCRT` and frees such regions the way `eh1_take` does.

**What lives in scratch, and only this:** an F5 table, its index, and its key leaves.

- A key leaf is built by a builder split into allocate-then-write. `leaf_init_at(dst, src, len)` is factored out of `leaf_of_buf`, so the layout has one implementation and two sources of memory.
- No address in scratch ever becomes a value word. It lives only in i32 locals of the fused loop's frame (§2.6).
- So no door network is needed. Backstops trap if a scratch address reaches any of these:
  - `tally_hold` on its d=0 branch;
  - `tally_permanent`;
  - `eve_region_bind` (`closures.vs:445-447`).

**Lifetime.** F1 emits the extent as follows, in a frame separate from the rung loop:

```
(let [m (rt-scr-mark)]
  (if (neg? m) <generic>
      (try (rt-stab-persist! (<loop helper> …))
           (finally (rt-scr-release m)))))
```

So a throw releases the scratch through the existing try machinery. Neither the tally nor `tally_scope_toss` learns anything about scratch. Nested mesh tasks (`$vs_help` runs tasks inline, `transform.py:640-691`) take their own mark depth and release only to it (CL3).

**Rejected or changed by review:**

- **Dropped:**
  - the `alloc_block` allocation-target mode (A §1f) and the ~300-site census it needed;
  - extents for arbitrary values (A §5);
  - the door network (A §3);
  - FWD forwarding;
  - DIRTY reseal;
  - the 16-B block prefix;
  - ScratchLog (kind 2).
- **Why dropped.** Both verdicts on A were "unsound":
  - FWD returned freed copies.
  - Doors at a callee's entry miss words the caller has already stored (`transform.py:803-806`, `string.vs:184,203`).
  - Raw `memory.copy` of slots in hamt (79 sites), vec and rb bypasses `slot_store`.
  - Fresh per-row values grow scratch linearly: ~575–725 MB per worker per chunk.
  - ScratchLog had no consumer.
  - After F2 and F5, 1BRC has no per-row value that needs scratch. These pieces come back only when a measured program needs them.
- **Changed:**
  - The owner moves to +44.
  - Every run is one region, which removes the problem of reading interior regions as headers.
  - The chain array is kept out of band (rule 12: no intrusive free lists).
  - A full mark stack falls back to the generic path.
  - Release comes from try/finally, not a hook in `tally_scope_toss`, so the tally is untouched.
  - The nested-task release depth comes from verdict A1-4.
- **A ledger move with the change.** memory-model.md:137-144 and rule 12's allowance gain the Q1 reading, quoted from RULINGS-2026-11-05.md:13-17: blocks in eve shape, reachable only from the owner's frame locals, are inside the allowance.

### 2.2 The typed door (B)

**Field code 5, int64.** In sstruct.vs:

- add `SS_T_I64 5`;
- `ss_type_size` and `ss_type_align` return 8;
- add `struct_get_i64` and `struct_put_i64`.

Today sstruct.vs:11-12 has codes 1–4 only [V]. In program_runtime.vs, `sst_read`, `sst_get` and `sst_put` gain a t=5 arm: `mk_lng`, and a checked `num-long` on store. On the language side:

- `native-field-hints` (analyzer.vs:2636-2652) reads `:tag long` → int64 and `:tag double` → float64;
- `-leg-hint-code`, `-leg-size` and `-leg-coerce` (macros.vs:1916-1986) gain int64.

The tally reads only type-4 fields (`tally.vs:1040-1052` [V]), so code 5 is invisible to it. eve's FORMAT.md records code 5 in the same change.

**Two tuple forms.**

- **Typed:** `^T [e…]`, where T is a deftype with n fields. Its own shape signature `"[qname|…"` gives a distinct lid.
- **Uniform:** `"[Ln"`, n fields all of code 5.

Layout of a Stats tuple (296 B):

| Offset                 | Content                            |
| ---------------------- | ---------------------------------- |
| +0..255                | own header                         |
| +256                   | tag 0x1A                           |
| +257                   | flags: 0x40 typed, 0x80\|n uniform |
| +260                   | shape                              |
| +264, +272, +280, +288 | min, sum, max, count, as i64       |

**Folded amendments.** Both B verdicts said "sound with amendments".

1. **The hint never coerces.** A typed tuple is built only when every element already has its field's class. Otherwise the result is today's `with-meta` vector. In Clojure `(nth ^Stats [1.5 2 3 4] 0)` is 1.5, and so it stays here. The design's test `^Stats [1.5…] → 1` is deleted and replaced by its opposite.
2. **Kernel semantics, listed in CL2's frozen list.** Collection `=` and hash are decided in the kernel, not in core.vs (`eqv_m` program_runtime.vs:23375-23418; `wide_of` :13600-13630; `hc_kind` :13315 [V by verdict]). The list:
   - a new seqkind 4 (tuple), with `seqn` and `seqat` returning boxed fields;
   - arms in `eqv_m`, `wide_of` / `coll_hash` and `pitems`;
   - `hc_kind` returns 0, so a tuple's hash is never memoised;
   - `_seq_root_kind` returns 0;
   - `kvecp` (:9839-9841) and every `seqkind` consumer gets a tuple arm or promotes first.
3. **The content address (verdict B-1).** Tuples of 288 B or more take tier 1 in `_slot_image` (`eve.vs:4112-4181`) and copy their own SHA. No seal ever runs on a struct, so every tuple would carry the same all-zero digest. The consequences are lost atom CAS updates, double drops, and hmemo collisions. **Fix:** a T_SSTRUCT content seal taken at first image read, using the pending-vector pattern (`vec_seal_pending`). A table entry is sealed at promote, after its last in-place store.
4. **Flags written at construction.** `rt-struct-alloc-t` gains a flags operand, so a tuple built on the rung is never left with flags 0.
5. **Rung-class reads stay guarded.** A tuple read may be rung class only under a guard whose miss takes the boxed body. Otherwise `rt-long-of` (`program_runtime.vs:85807-85812`) throws on Doubles and nil, where `nth` would answer. **Loop locals are excluded** from the binding edge. A STRUCT-mask parameter keeps the existing rule against fn-level recur (`jit_wasm.vs:3778-3782`).
6. **The layout test is emitted inline.** It uses `w5-emit-rung-field`'s sequence (`jit_wasm.vs:4935-4958`), because `sst_lidp` is private.
7. **Shape ids are constants of the emitted code.** They are interned at `_start`, with one cell per uniform arity, written once by CAS. There is no registry lookup per construction.
8. **No runtime minting through `prog-h-type-note!`** (`core.vs:17121-17126`, check-then-set). Tuple arms do not depend on the struct hooks.

**Downstream shaping.** `(nth x i)`, `(get x i)` and destructuring lower to `rt-tnth` against the door table's candidates, plus the uniform arm. min and max become rung ops 70 and 71 (`i64.lt_s` + `select`). Today `analyzer.vs:7773-7774` lowers them to `num-min` and `num-max`, which are not rung ops [V].

**Rejected or changed by review:**

- coercion by the hint (removed);
- `vector-of :long` as a tuple (left out: Clojure's `vector-of` stays primitive across `conj`);
- R1 (§2.8) now depends on hint-free tuples, because an untagged program misses only on plain vectors and learns nothing (verdict B2-5).

### 2.3 F1, the fused fold loop, and F2, scalar replacement (unreviewed past C's F1 opening)

**F1.** The arm `auto-walk-fold` is added to `auto-walk-list` (macros.vs:2886), and `auto-walk-has?` (analyzer.vs:3824) fires on these shapes as well as on `->>`:

- `(reduce F INIT CHAIN)`, with CHAIN made of `map`, `filter`, `remove` and `keep` over one collection;
- the same chain spelled through `transduce`.

The emitted loop has three arms, chosen at run time by a door test, as in C's text:

1. a line range (F4/F6);
2. an indexed collection, with its count hoisted;
3. Clojure's seq walk, in exact order.

F and g stay symbols, so THE INLINER (`program_runtime.vs:15502-16000`, ≤256 nodes, def roots) inlines them. A `reduced?` result exits the loop.

F1 is also emitted as **a separate top-level helper defn** for the loop. This keeps the try/finally and the scratch mark out of the rung frame.

Port from branch `claude/upbeat-dijkstra-yu8lmo`, per form (the branch is 2,114 commits behind; no merge):

- `auto-walk-reduce`;
- THE LENGTH READ (`count` in the rung, 831 → 64 ns [M]);
- THE SERVED SHAPE (`.charCodeAt`);
- THE BAILOUT (a depth-tracked `br` from the rung body to the boxed body).

These come from STATUS:969-1392.

**F2.** A kernel IR pass in `clobox` runs after `(il_root root)` (`program_runtime.vs:15997`) and before `sv_walk`. It recognises an IR let whose value is a fixed-arity vector literal (n ≤ 8) and whose every use is `(nth v const)`, destructuring `nth`, or `count`. It replaces the vector with n locals and drops the L21 last-use frees (`analyzer.vs:10217-10300`) that named it. Any other use leaves the vector as it is. This removes `[name t]` (~1,830 ns a row [M], STATUS:828).

### 2.4 F3, rung typing through the fused loop (unreviewed)

Every item is emitter-only: `jit_wasm.vs` plus its `wasm/backend.vs` twin, "form for form" (`backend.vs:773-778`).

- **min and max** as rung ops 70 and 71 (shared with B; owned here, shipped once, in CL1).
- **THE LONG BINDING EDGE.** A let local bound from a host-class value is tested once (is it a Long?) and unboxed into an i64 local. On a miss the frame takes the boxed alternative. This is verdict B2-3's fix (a), and it puts `t` on the rung even before F4.
- **The hold rule learns memory arms.** `w5-hold-scalar-node?` (C cites :15999) learns that a let of a bare `mmap/*` read is scalar. This retires the hand idiom `(bit-or (mmap/i64 …) 0)` (perf-1brc-stream-2026-10-25.md:66-67).
- **Scope elision for memory loops.** `w5-sc-pure?` (:9395) treats a memory arm over rung operands as pure. C verified that even the hand-tuned artifact calls `r.so` and `r.sc` (funcs 2973 and 2974) on every state-machine step [V]. This is a lever beyond the hand-tuned bench. Its size is unmeasured.
- **Unchecked arithmetic by range proof.** In a loop that consumes at least one input byte per iteration, the iteration count is at most the input length, which is below 2^48. A parsed tenths value lies in [−9999, 9999] by the parse's digit bound, so |sum| ≤ 9999·2^48 < 2^63. The checked add then becomes `i64.add`. Without the proof, the existing exact overflow flag stays (`jit_wasm.vs:4456-4498`).
- **THE FALL-OFF DIAGNOSTIC, `VS_RUNG=why`.** `w5-guard-try` drops a frame silently today (`jit_wasm.vs:3786-3796`). The diagnostic prints each frame that falls off, with its reason. Every later done-bar needs it.

### 2.5 F4, byte-window strings (unreviewed)

A kernel IR pass after F2. A line local `s` becomes three i64 rung locals `(base, lo, hi)` when the door test finds a STRING_LEAF. Its bytes start at +24 and its length is at +16 (`string.vs:10-17` [V]). A rope or any other value takes the generic arm.

| Source op              | Lowered to                                           | Condition                                                                                                                                                                                                                                  |
| ---------------------- | ---------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `(str/index-of s ";")` | a byte scan (SWAR in CL4) answering byte offset − lo | Its result feeds only `subs` / `inc` on the same s. UTF-8 is self-synchronising and `;` is ASCII, so the split point is the same in any encoding. Otherwise only when the leaf's INDEX WORD says ASCII (`program_runtime.vs:86199-86300`). |
| `(subs s a b)`         | a narrower window                                    |                                                                                                                                                                                                                                            |
| `(= (first s) \-)`     | first byte = 0x2D (UTF-8 lead bytes are ≥ 0xC0)      |                                                                                                                                                                                                                                            |
| `(parse-long w)`       | a rung parse                                         | Must answer exactly what the row at `program_runtime.vs:20466` answers. Any non-numeric window bails.                                                                                                                                      |
| a window as a map key  | handed to F5                                         | a leaf is minted only when the key is inserted                                                                                                                                                                                             |

**Bail.** A window the rung cannot answer (no `;`, an empty line, a bad number) triggers THE BAILOUT at a row boundary. The leaf is materialised and the generic code runs that row, so it throws exactly the exception vanilla throws. Every row operand is evaluated into a rung local before the first store (verdict B obligation 6).

The 1BRC data here is ASCII (0 bytes ≥ 0x80 in `v500k.txt`, checked here). Real 1BRC names include UTF-8, which is why the encoding-independent rule above matters.

### 2.6 F5, the stats table, where A and B meet (unreviewed; the fourth design was missing)

**Recognised.** In one fused frame, after inlining, F2 and F4:

```
acc  born by (transient {})
     (if-let [s (get acc K)]
       (assoc! acc K T1)
       (assoc! acc K T0))
     … (persistent! acc)
```

Conditions:

- acc is used only by `get`, `assoc!`, `persistent!` and `count`;
- s is used only by `nth`, field reads, or destructuring;
- T0 and T1 are vector literals or `^T` literals whose operands are all rung long or double (scalar codes only; verdict B4-1).

The `let`/`if` spelling and `(assoc! acc K (if s T1 T0))` are recognised too. Anything else leaves the transient as it is.

**The table** (`ThreadUnsafeStatsTable`, in scratch, at base T):

| Offset  | Field                                            |
| ------- | ------------------------------------------------ |
| +0      | `STBL`                                           |
| +4      | capacity C, a power of 2, starting at 4096       |
| +8      | count                                            |
| +12     | shape id                                         |
| +16     | lid                                              |
| +20     | type word                                        |
| +24     | n fields                                         |
| +28     | field codes, 4 bits each                         |
| +32     | flags                                            |
| +36..63 | written 0                                        |
| +64     | index: C × i32 entry numbers, 0 = empty          |
| +64+4C  | entries, 64 B each, appended in first-seen order |

The builder writes every index word once at creation. That is the builder initialising its fields, not zeroing reused memory (memory-model.md:244-248).

**An entry** (one cache line):

| Offset  | Field                                                                                |
| ------- | ------------------------------------------------------------------------------------ |
| +0      | h32                                                                                  |
| +4      | key byte length                                                                      |
| +8      | key STRING_LEAF offset in scratch                                                    |
| +12     | written 0                                                                            |
| +16..63 | the struct body: +16 tag 0x1A, +17 flags, +18 pad, +20 shape, then field i at +24+8i |

The body matches B's tuple layout byte for byte, from +256 of the struct block. That fits 1–5 i64 fields; larger shapes use stride 128.

**The row**, emitted on the rung (ops 73–76: `rt-stab-probe`, `rt-stab-ld`, `rt-stab-st!`, `rt-stab-insert`):

1. h is a multiply hash taken during the `;` scan, as bench_mmap.vs:118-134 does. The index is private, so this hash never needs to equal eve's.
2. `i = h & (C−1)`; read the entry number. 0 means insert.
3. Compare h, then the length, then the bytes: a **full key compare**, SWAR 8 bytes at a time. bench_mmap.vs and VSv1 compare only the hash and length (REPORT §3, defect 3).
4. On a hit: f0 = select-min, f1 += t, f2 = select-max, f3 += 1, written as i64 stores at entry+24…+48.
5. On a miss: build the key leaf with `leaf_init_at` and write the entry. When count > C/2, rehash into a new index. The old index is forgotten until the extent ends. If the region chain fills, bail.

**Promotion.** `rt-stab-persist!` walks the entries **in first-seen order**. That reproduces the source program's first-assoc order, which fixes collision-node order. For each entry:

- copy the key leaf into a slab leaf of the same class;
- run `struct_alloc` with flags;
- `memory.copy(b+264, e+24, 8n)`;
- seal the body;
- `hm_assoc` the pair into a fresh map.

`rt-stab-bail!` does the same into a transient and enters the boxed body at the current row.

**The A/B switch.** `VS_STAB_VEC=1` promotes each entry to a real 4-vector instead of a tuple. Correctness then does not depend on the tuple arms.

**Thread safety (rule 11).** One table per extent per thread. Its address lives only in i32 locals and never crosses `_closureSlots` or a mailbox. What crosses threads is the promoted slab map.

### 2.7 F6, the parallel fold (unreviewed; the port is allowed by Q4)

**Recognised.** `(reduce m init (pmap f (partition-all n LINES)))`, where LINES is `(str/split-lines TEXT)` and TEXT is `(slurp file)`, directly or through top-level defs. For the defs, whole-program analysis must show they have no other reference (vanilla_1brc.vs:53-57).

**Two emissions:**

1. **No hint: exact boundaries.**
   - Main slurps the file as today.
   - Main runs one SWAR newline-counting scan to find the byte offset of every n-th line.
   - It posts `thread-future (f over line-range lo hi)` per chunk.
   - It reduces m over the results in order.
   - The chunks are identical to vanilla's, so no associativity is assumed.
   - At 500k rows with chunk-lines = 250k there are only 2 chunks, so at most 2 workers are busy.
2. **`^{:combiner m}` on the reduce (allowed by Q2): range split.**
   - The file is cut into P newline-aligned byte ranges.
   - Each worker reads its own range with `pread!` or MAP-RANGE into a window reserved on main (the bench_mmap pattern, `bench_mmap.vs:60-64`).
   - The slurp is skipped when TEXT has no other use.
   - Each worker builds an F5 table; main merges them.

**Merge.** When m's body matches F5's pattern with persistent `assoc` (merge-stats does, vanilla_1brc.vs:37-42), F6 merges all P results into one main-thread table, promoted once.

**Port.** VSv1's `_emitFoldReduce`/`_recognizeFoldReducer` (`afec2d19d2:src/vs/macros.js:2849-2881, 3046-3234`) is ported in `.vs` onto `thread-future` (thread.vs:115-174). The 3-arity `pmap-sync`'s ignored combiner (core.vs:7422-7425) gets used.

### 2.8 Profiling, R1 and R2

**R1, across runs (B4).** Profiled slow arms (`rt-tnth-p`, `rt-tuple-l-p`) exist only under `VS_DOOR_PROFILE`, so guard hits cost nothing.

- A `ThreadUnsafeDoorProfile` table of 4,096 B is allocated with `alloc_sized` and released with `free_sized`.
- It is merged **when each task completes**, not at thread end, because mesh workers outlive main (verdict B1).
- It is written at exit through WASI.
- `vs compile --door-profile <path>` (bash in vs-wasm-leg) feeds the dominant shapes back.

**Changed by review:** R1 depends on hint-free uniform tuples (B5).

**R2, inside one run (B6).** Not scheduled. It needs:

- the `vs.load` wiring;
- the session-copy image;
- the active-segment fix (dynamic-link ABI §10);
- the RUN-KEPT drop.

It also runs only under vs-embed, not vs-mesh. Its compile cost of 110–164 ms per defn [M] (ABI §8) is ≥55% of the 201 ms target, and 1BRC's types are all visible statically.

---

## 3. The build sequence

Each feature in a landing sits behind its own switch, so one pair measures each piece leave-one-out, as u1m did (d896b7465f). Output is checked with `check2.py` and must classify as IDENTICAL against cfast. Times are medians of 3, using the run recipe CL0 fixes. "Marginal" means (5M − 500k) / 4.5M per row.

| Unit                                   | Kind                   | Price (prices.tsv)                                                                                                              | Expected delta (rule 18)                                          |
| -------------------------------------- | ---------------------- | ------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------- |
| CL0 measure                            | program only           | no row; one compile 17.3 s [M] `compile_mmap.log`; vanilla runs ~30 s each                                                      | 0: it sets the baselines                                          |
| CL1 fused loop + rung rules            | records landing        | landing-records 786 s, plus up to mint-universe 469 s                                                                           | [E] vanilla −10…−30%                                              |
| CL2 door + table + windows + F2        | kernel landing         | kernel-rebuild 1,236 + probe-pair 360 over the same kernel + linkstream 4 + link 347 + land 435 = **2,382 s**, plus up to 469 s | [E] fold phase near rung cost; total floored by CL0's main phases |
| CL3 mesh tooling                       | program-only transform | no row                                                                                                                          | 0 on speed; makes 4-worker runs of CL2 safe                       |
| CL4 parallel fold + SWAR + auto tuples | records landing        | 786 s, plus up to 469 s                                                                                                         | [E] 500k/1w ≈ 0.2 s; 5M/4w ≈ 0.28 s                               |
| CL5 door profile                       | kernel landing         | landing-kernel 2,022 s                                                                                                          | [E] hint-free = hinted                                            |

The up-to-469 s re-mint is the lane re-minting records that the change emits differently (procedure.md:67-70). It applies only if `records.py family` cannot name them.

**CL0: re-measure on today's pair (6dfaae21), make the target measurable.**

- **Change list (all `.vs` programs, under `vs/bench/runs-2026-11-06/cl0/`):**
  1. Re-create the three variants from STATUS:814-824's descriptions:
     - `vanilla_fused_1brc.vs`;
     - `vanilla_rung_1brc.vs`;
     - `vanilla_inplace_1brc.vs`.
  2. B0's door programs: a `^:int32` deftype Stats; a construction and read microbench.
  3. `bench_mmap.vs` and `bench_stream.vs`: the top-level `(def entries …)` at :290 / :280 becomes the `print-out` defn. This is the diff of `bench_mmap_p.vs`, which ran byte-identical [M].
  4. A full name compare in the hand-tuned probe, so the target is like for like.
  5. A diagnosis of the 1k-row, 4-worker NUL names (cause: don't know).
  6. The emit gap: `V 71 0 1505 vs.jit-wasm/emit-gap` (`compile_mmap.log:75`) is reduced with `VS_UNI_FRAME=why` to a minimal reproducer. Its producer fix goes on CL1's list, with the original `def` form as the test.
  7. The run recipe: an A/B of `-W max-wasm-stack` against the unexplained 5.3 s gap (REPORT §1).
  8. Vanilla run with `phases`, to split slurp, split, fold and format time.
- **Done-bar** (one table, every row measured): vanilla with phases; each variant; B0's three numbers; bench_mmap at 1k / 500k / 5M on 1 and 4 workers, with and without the name compare.

**CL1: the fused loop and the rung's remaining hand rules (records only).**

- **Changes:**
  - macros.vs and analyzer.vs: F1, with its helper-defn emission;
  - ports of `auto-walk-reduce`, THE LENGTH READ, THE SERVED SHAPE and THE BAILOUT;
  - jit_wasm.vs and backend.vs: min/max ops 70/71, THE LONG BINDING EDGE, the memory-arm hold rule, scope elision for memory loops, range-proof unchecked arithmetic, `VS_RUNG=why`, and the form-71 emit-gap fix;
  - switches `VS_FUSE`, `VS_RUNG_MINMAX`, `VS_SC_MEM`, `VS_RANGE_UNCHECKED`.
- **Tests:**
  - deftests for fold order, `reduced?`, filter/keep chains and a non-symbol F;
  - `rungsem.vs` re-answered byte for byte;
  - original `bench_mmap.vs` compiles and runs identical.
- **Done-bar:**
  - vanilla 500k/1w median against CL0;
  - `VS_RUNG=why` on vanilla printed and banked;
  - bench_mmap marginal ns/row against CL0 (the scope-elision delta; size unknown);
  - dsl-port-gate IDENTICAL; UNI-GAP lines 0.

**CL2: the door, the table, the windows, F2 (one kernel build, frozen list).**

- **Kernel:**
  - sstruct code 5;
  - tuple rows and the flags-taking allocator;
  - seqkind 4 and the `eqv_m` / hash / `hc_kind` / `pitems` / `kvecp` arms;
  - the T_SSTRUCT pending seal;
  - the F2 and F4 IR passes and the F5 recogniser in `clobox`;
  - the byte `parse-long` row;
  - scratch (§2.1) and the table rows `rt-stab-*`;
  - backstop traps;
  - `leaf_init_at` and `struct_init_at` factored out;
  - WAT mirrors re-mirrored.
- **Corpus:**
  - B1's macros, analyzer and core edits, plus the binding edge;
  - F4 and F5 rung ops 65–76 in both emitters;
  - switches `VS_F2`, `VS_F4`, `VS_STAB`, `VS_STAB_VEC`.
- **Ledgers:** FORMAT.md (code 5, seqkind 4); memory-model.md (the Q1 reading).
- **Tests:** §4's list.
- **Done-bar:**
  - vanilla 500k/1w and 5M/1w identical;
  - `VS_TALLY_STATS` shows table blocks: 0 tally ops; live blocks after the run = the switch-off arm's count;
  - fold phase ns/row (from phases);
  - `VS_RUNG=why`: 0 fall-offs in the fold frame;
  - leave-one-out medians per switch.
- Rule 22: the kernel built for the probe pair is the one the landing uses. There is no second kernel-rebuild.

**CL3: mesh tooling (`transform.py`, Python).**

- **Changes:**
  - `$vs_run_task` takes a scratch mark depth at task start and releases to it at task end, so nested `$vs_help` tasks are safe;
  - trims kept regions only at the bottom of the stack;
  - an `image_globals` refusal of `ThreadUnsafe_SCR_*`, as defence in depth.
- **Tests (run.py):** `@(future @(future <table fold>))` on one worker; 4 workers × 50 tasks.
- **Done-bar:**
  - ≤ 4 kept regions per worker after 200 tasks;
  - joined results = serial;
  - vanilla 5M on 4 workers identical, wall time against CL0.

**CL4: the parallel fold, SWAR, hint-free tuples (records only).**

- **Changes:**
  - F6, both emissions, plus the table merge;
  - SWAR lowering of F4's byte scans and the key compare;
  - B5 (`VS_AUTO_TUPLE`, then on by default once green);
  - the B2 STRUCT parameter mask, emitted inline.
- **Tests:**
  - the vector deftests rerun with auto tuples forced on, including map-key and set-member cases;
  - F6 deftests: order of results, an exception in one chunk rethrown by `thread-join`, files of 0 rows, 1 row and no trailing newline, `\r\n`.
- **Done-bar:**
  - vanilla (no hint) and vanilla+`^{:combiner merge-stats}` at 500k/1w, 500k/4w, 5M/1w and 5M/4w, all identical;
  - marginal ns/row against the hand-tuned 55 / 18 ns and C's 16 / 5 ns, all on CL0's recipe.

**CL5: R1, the cross-run door profile (kernel).**

- **Changes:** B4's kernel and corpus list, with the verdict amendments.
- **Done-bar:**
  - untagged vanilla, profiled then recompiled, is within run spread of the `^Stats` build;
  - the profiled run is within spread of the unprofiled run.

**Not scheduled, named:**

- **R2.**
- **A start-up unit.** 174 ms of the hand-tuned 201 ms [M]; no design exists.
- **The ~55 → 16 ns per-row tail.** Its levers are scope elision, measured in CL1, and instruction count: 136.7 against C's 127.3 per row on an old builder, `cachegrind-per-row.txt` [M].
- **The batched-flush default.** u1m's unexplained 1.9 M fewer frees, which is a defect to explain.

---

## 4. Risks and correctness guards

**Risks**

| Risk                                   | Guard                                                                                                                                                                                                                  |
| -------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| A scratch address becomes a value word | Static rule: no use of acc or s outside the pattern. Backstop traps in `tally_hold` (d=0), `tally_permanent` and `eve_region_bind`. `VS_SCRATCH_CHECK=1` validates the owner and generation at every `rt-stab-*` call. |
| A tuple is observable as not a vector  | B5's forced-tuple rerun of every vector deftest; `VS_STAB_VEC=1` as the A/B arm.                                                                                                                                       |
| Equal digests across tuples            | A two-thread `swap!` deftest on one atom holding tuples: no lost update, balanced drops. A hash-map-of-tuples deftest.                                                                                                 |
| A rung frame drops silently            | `VS_RUNG=why` = 0 is a done-bar line from CL1 on.                                                                                                                                                                      |
| The two emitters diverge               | dsl-port-gate IDENTICAL; UNI-GAP lines 0.                                                                                                                                                                              |
| A bail leaves a row half-written       | Every operand is evaluated before the first store. A deftest permutes operand order. A deftest throws an overflowing operand inside `try`.                                                                             |
| Collision order differs from vanilla   | Promotion walks entries in first-seen order. A deftest with two keys that collide under the HAMT hash.                                                                                                                 |
| F6 changes chunk boundaries            | Without a hint, boundaries are exact. With the hint, the programmer has declared the combiner (VSv1's contract).                                                                                                       |
| Baselines are noisy                    | CL0 fixes the recipe before any delta is credited.                                                                                                                                                                     |
| Scope of the B-arms census             | A grep of every `k7_tag … 18` and `seqkind` consumer; every row listed in CL2's frozen list before the build.                                                                                                          |

**Deoptimisation tests** (`vs/test/vs/stab_test.vs`, plus data files run through vanilla against cfast):

- a line with no `;`;
- an empty line;
- `\r\n` line endings;
- a UTF-8 name;
- a name longer than 44 B, so its leaf is class 5;
- `+5.0`, `5.00` and `abc` as temperatures;
- more than C/2 stations, which forces a rehash;
- more stations than one region holds, which forces a bail;
- a top-level extent;
- a throw inside an extent: scratch is released, with no use after free under `VS_SCRATCH_CHECK`;
- the nested mesh task;
- a `^long` field at `Long/MAX_VALUE` plus `inc`, which must throw exactly as Clojure does.

**Ratchets:** `check-wasm-ratchet` stays at zero. No `.js`, no `__vs_*` bridge, no `-js` seam.

---

## 5. Open questions for the operator

None. Each candidate was checked against the rulings and the conduct rules:

- **"Is building a HAMT from the table at `persistent!` a reshape?"** The values and keys are copied as eve blocks with no reshaping, and the map nodes are built over them. That is Q1's "allocated and zipped into place". Applied.
- **"Does a `^Stats` hint coerce?"** No. Q2 says standard hints are allowed, and a standard hint does not change answers. Applied as the verdict amendment.
- **"May the combiner hint and the fold emitter be used?"** Yes, by Q2 and Q4.
- **"Is R2 or F7 a priority?"** Q3, "C level speed", ranks them below CL0–CL4. R2 is off the path by its measured cost.
- **"Does the start-up gap need a decision?"** No. It is work, named in §3, and a design for it is the next thing to plan.
- **"Should rule 12's text carry the Q1 reading?"** That is a ledger move in CL2's commit, quoting RULINGS-2026-11-05.md:13-17 (rules 13 and 14).
