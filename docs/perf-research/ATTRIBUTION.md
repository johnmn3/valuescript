# Where the nanoseconds go — attribution

RESEARCH-PLAN.md Q1 and Q6. Three seats write this file. Sections owned by Perf-C (Q1, the wasmtime side) and by
1brc (Q1, the native side; Q2) go above or below; this section is the bench seat's.

---

## B. The bench seat's section — Q6, and a native matrix for every row

Bench seat, 2026-12-02. Tree: main 82d7f54737 (before the views landed) with the rows as fixed; box `vm`, 4-core Xeon
2.1 GHz; engine: native, warm, one thread. Times are the fixed-rows baseline's (3 processes; BENCH-VALIDITY.md §4);
shares are from `perf` (499 Hz, DWARF call graphs, 2,000–4,300 samples an op, every frame named). A share is the
fraction of the row's samples with that function on the stack; shares overlap. Each mechanism claim below was read at
the cited line by an analyst and re-read by a skeptic, who also re-ran the share (GEOMEAN-LEVERS.md §1). Receipts:
`bench/perfc/runs-2026-12-02/prof/` (the matrix; the per-op reports and stacks at `bench/research@3a213986aca`),
`q6-gates/`, `h-gates/`.

### B.1 The mechanisms these rows add to M1–M8

PLAN.md's M1–M8 explain part of each row. Six more mechanisms carry the rest; they are named here so the impl plan
can cite them.

| # | mechanism | where | seen in |
|---|---|---|---|
| **M9** | **Every kernel data load is a call.** `ks_load8/32/64` loads, tests the global `KS_ON_G`, returns the raw word when encryption is off; `ks_load64` is two `ks_load32` calls. A real cross-file call on native (no link-time optimization). | ks.vs:360–382; vs-aot.c:891 | 10–35 % of 18 rows; 28 % SELF time in char-scan |
| **M10** | **Generic equality on two small integers.** `=` in test position becomes `values-equal` → `eqv_m`, which runs the collection ladder (`lzfam_p`, `arr_kind`, `seqkind`, `mapp`, each twice) before any scalar test. Core's own tag tests and 0/1 answers pay it: `(= (type-byte c) 18)`, `(= 1 (js/kr.runtime_atom_p x))`, `(= (lazy-tag x) 1145259090)`. | program_runtime.vs `sv_fix_test` 13343, `eqv_m`; core.vs:5307, 3523, 7397 | 13–36 % of 8 rows; 48 % of `.charAt` at index 0; 53 % of `(first l)` |
| **M11** | **One untyped call un-types the loop.** A loop local is a raw i64 only while every operand of its fold is a kind the rung knows; one call of unknown result kind boxes the accumulator, and each iteration then makes a number block, keeps it, and frees the last one at the scope close. | jit_wasm.vs `w5-rung-fold-mt` 3598–3603, `w5-rung-call-mt` 3604–3631 | vec-nth, kw-lookup, record-field, the protocol rows, map-get-int: 14–40 % |
| **M12** | **A seq step builds.** `(next s)` on a list allocates a fresh list root and SHA-seals it; `(seq v)` builds a chunk of up to 32 cells, each a 4-slot frame with two tallied stores. | list.vs:235–254; core.vs:6378 `prog-h-lzixc` | list-walk, vec-seq-walk |
| **M13** | **Work by name, per call.** A fn proved to be `+` by seven byte-at-a-time compares of its name; a core fn or a protocol table read by name each iteration; a class name compared as a string per element; a var re-found by name on every `reset!`. | program_runtime.vs `f_ksw` / `ksw_is16`; `prog:lookup-value`; core.vs:6378, 11210 | atom-swap 29 % + 9 %; the protocol rows 13–14 % |
| **M14** | **A string position is a walk from byte 0.** `str_upos` walks any string of 10,216 bytes or fewer from its start, 8 bytes a step. | program_runtime.vs `str_upos`, `str_uwalk` | char-scan 23 %; 34 % at index 999 |

And one that is not a row cost: on a cold cache `vs run` executes interpreted (E1; `INTERPRETER-TIER.md`).

### B.2 char-scan — 1,136 ns a character, ×842

`(if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)`

- **Emitted.** `.charAt` is lowered to core `nth` behind a receiver test (analyzer.vs:17461); `(= c \a)` becomes
  `num-equals/2`.
- **Where it goes.** `prog--nth--2` is 75.5 % of the row:
  - its two `(= (type-byte c) N)` tests through `values-equal`: 29 % (M10) — 48 % at index 0;
  - the walk from byte 0, `str_uwalk`, 8 bytes a step through `ks_load64` → 2 × `ks_load32`: 23 % (M14, M9) —
    0.6 % at index 0, 34 % at index 999;
  - `rt-str-char-at` itself: 6 %. Making the char is one table load (`ch_intern`), no allocation.
  - `(= c \a)` → `num-equals/2` → `jdt_p` × 2 → `eqv_m`: 20 % (M10).
  - The load shim over the whole row: 35 % (M9), 28 % of it self time.
- **Gates.** `.charAt` at index 0: 778 ns; at index 999: 1,377–1,485 (0.6–0.7 ns a character of index); `(nth s i)`
  with no receiver test: 1,100; `(= c \a)` alone: 201–233; JVM 1.3.
- **Maps to** M10 + M14 + M9. PLAN.md's M3 (the reader's guard) is 4 % here.
- **Bound.** With the tag tests raw, the position O(1) and the char compare inline, what is left of the row is
  `prog--nth--2`'s remaining ladder and `rt-str-char-at`: unknown until measured; no typed path for a string byte
  exists to hand-write a gate against.

### B.3 kw-eq — 20.0 ns, ×19 (the row as fixed: the keyword an argument)

`(if (= k :a) (inc acc) acc)`

- **Emitted, per iteration:** `leg:r.so`, `box-i32` × 3, `rt-lng-bits`, `num-inc/1`, `prog:identical?`, `leg:r.sc`.
  `=` of a keyword literal is lowered to `identical?` (analyzer.vs `kw-eq-form`), and `identical?` is a call: the
  emitter has no arm for it.
- **Where it goes.** `prog:identical?` 47 % (`ident_raw` runs `numk` on both operands before the pointer compare;
  the load shim is 13 % self); the scope legs 34 % (a call makes the iteration impure, so it opens and closes a scope
  that holds nothing); the loop itself 19 %.
- **Gates.** The same loop shape with no call (`bool-branch`): 1.7 ns. `(identical? k :a)`: 20.6. JVM 1.14.
- **Maps to** M5 (a call where the JVM has a compare) + M1 (an empty scope) + M9.
- **Bound.** `identical?` inline and the empty scope gone leave the loop: 1.7 ns measured, ×1.5 of the JVM.

### B.4 list-walk — 5,619 ns an element, ×685

`(loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))` — the time is PER ELEMENT (RESEARCH-PLAN Q6's
"per 1,000-element walk" was corrected on 12-02).

- **`(first l)`** (gate 1,714 ns). `prog--first` (core.vs:5024) is dispatch: an interface-method probe 15 %,
  lazy / map / text / keyword / char / number / boolean probes, `prog-h-ea?` 15 %, then `vs-first` 56 %
  (core.vs:1954), which probes brand fields by string key and compares type bytes with generic `=`. `values-equal`
  is 53 % of the gate; the read itself (`lpeek`) is 4 %. Nothing is allocated.
- **`(next s)`** (gate 3,222 ns). `prog--next` (core.vs:5061) → `rt-seq-from` → `list_rest` (list.vs:235), which
  allocates a fresh list root, writes count − 1 and the head, and SHA-seals it (list.vs:251): `list_rest` 28 % of the
  gate, the seal 21 %, `prog-h-lzchunked?` 24 %, `values-equal` 30 %.
- **The row.** The seq path 79 %; `values-equal` 35.5 %; the seal 14 %; the load shim 15 %; scope legs about 21 %; two
  keep-sets an iteration (the seq and the sum).
- **Maps to** M10 + M12 + M2 (the seal) + M1 / M4 (M11 for the boxed sum).
- **Bound.** A cursor in locals replaces the path (ceiling 79 %); what a step then costs — a nil test, a kind
  switch, a node read — is unknown until built. For scale, an index loop over a typed array costs 8.77 ns an element on native (gate `walk-array`, JVM 4.9).

### B.5 vec-seq-walk — 4,266 ns an element, ×255

- **`(seq v)`** (gate 64,123 ns a call on a 1,000-vector). `prog--seq` → `prog-h-lzixc` (core.vs:6378) builds ONE
  chunk of at most 32 cells, back to front, plus a thunk for the tail. Each cell: a 4-slot frame, two tallied stores,
  boxed indexes, `rt-hof-at`, and a string compare of a class name per element. About 32 cells at about 2 µs.
  (Not O(n): this seat's first reading of the gate was wrong.)
- **The row.** The cell build 37 %; `prog--next` 61 %; 36 % runs under `rt-try` through `vs.core/lazy-run`.
- **Gate.** `next` over the seq, counting only: 3,216 ns.
- **Maps to** M12 + M13 (the per-element string compare) + M10 + M1 / M4 / M8.
- **Bound.** As list-walk: a cursor (ceiling 71 %).

### B.6 atom-swap — 5,298 ns, ×222

`(swap! a + i)`

- **One swap, % of the row:**
  - `+` read by name in the row itself: 9 % (an identity-cache miss, then a by-string scan) — M13;
  - `rt-known-swap-fn?`: 29 % — the fn's name is 15 bytes, so seven 16-bit compares run unconditionally, each
    reading a byte at a time through a guarded wrapper — M13;
  - the commit loop 53 %: applying `+` 13.5 %; generic equality 11 % (three string compares of the closure's name,
    and `(= 1 (cas …))`) — M10; the CAS 8 %; retire 7 %; the tail 4 %; scope close 4 %; pin and unpin 1.5 %;
  - number blocks for sums past 65,535: 12 % (M4) — the gate with a small operand is 3,783 ns against 5,229.
- **Nothing is sealed on a swap** (SHA 1–2 % of the row).
- **A bare `@a`** (gate 826–915 ns): the kernel read is 8 %; the test chain before it 19 % (a future test first,
  then `-atom-or-volatile?`, whose `-atom?` is `(= 1 …)` through generic equality); scope close 46 %; the keep-set
  21 %; the boxed add 14 %. Two thirds of a deref is not the deref.
- **A volatile is an atom**: `prog--vswap!--3` is `prog--swap!--3` (core.vs:11646) — an ephemeral atom by ruling —
  so `vswap!` costs what `swap!` does (5,189 ns).
- **Gates.** `reset!`: 1,771 ns (1,178 with a small value); `swap!` with 0: 3,874.
- **Maps to** M13 + M10 + M4 + M1.
- **Bound.** A dedicated entry for a known arithmetic fn removes about 45 points of the row and the 9 % lookup; the
  CAS, the pin and the retire (17.5 %) stay. A frame-local atom as a loop local would take the row to a typed loop —
  and would make it a row that does no atom work (GEOMEAN-LEVERS.md §8).

### B.7 The native matrix, every slow row

`bench/perfc/runs-2026-12-02/prof/matrix.tsv` holds all 50 operations; the slow scoreboard rows are tabled in
GEOMEAN-LEVERS.md §3. Offered to the Q1 seats as the native side of the 31-row attribution: the columns are
inclusive shares for scope open / close / keep-set, the tally, the allocator, boxing, generic arithmetic, sealing,
the load shim, the guarded wrappers, equality, and the HAMT / vector / list code, plus the row's own loop.

One correction to carry: an earlier cut of that matrix had a "SHA/seal" column that matched the guarded row wrappers
(an unnamed range whose label contains `pm_defer_seal`). Real sealing is vec-assoc 55 %, record-new 29 %, alloc-map2
28 %, list-walk 14 %, map-assoc 5.5 %, atom-swap under 2 %.
