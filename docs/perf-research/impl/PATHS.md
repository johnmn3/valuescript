# PATHS — the 23 path levers, implemented: status

PATHS agent, 2026-12-02. Operator order (John, 12-02, via the bench seat): "Generic paths replaced by direct ones,
per family … Have them impl each of the 53 levers." Branch `bench/levers-paths` (cut from bench/research 33ba6f44a5e =
main 9f7d6d5672 + the bench files). Levers and their skeptic verdicts: `/home/user/w/levers-paths.json`; the document
they came from: `docs/perf-research/GEOMEAN-LEVERS.md`. Progress is a row's ns/op moving on a probe pair with tests
green; every number below has its receipt under `bench/perfc/runs-2026-12-02/impl-paths/`.

How a number here was taken (the route, verified on the shipped pair before anything was built —
`impl-paths/00-route-validate.txt`): the program is compiled on the wasmtime leg with the pair under test and linked
over that pair's builder (`VS_LINK_CORE=0`), then run on the native engine with `vs-aot`, one op for 4 s, n 100000,
under the box's exclusive lock. BEFORE and AFTER go through the same route, on the same boot of the box: each receipt
records the CPU model and the boot time (the route check itself, `00-route-validate.txt`, is from the afternoon's
boot on the earlier host and is a route check only — none of its figures is a baseline).

## Status

| lever | stage | state | before → after (native ns/op) | tests | commit |
|---|---|---|---|---|---|
| deref-atom-first | A | planned (unit A) | | | |
| reset-direct-write | A | planned (unit A) | | | |
| get-door | A + B | (a) planned (unit A) · (b) the number key's scratch probe and (d) the one-row keyword read: kernel, Stage B · (c) the hash in the keyword block: NOT BUILT — a block layout change, needs a ruling | | | |
| nth-direct-leaf | A + B | (a) planned (unit A) · (b) O(1) position and count on an ASCII leaf: kernel, Stage B | | | |
| seq-entry-kind-first | A | (a) planned (unit A) · (c) planned (unit A) · (b) a list step without a seal: needs a ruling, switch only (Stage B, with seal-at-crossing) | | | |
| str-concat-once | B | moved to Stage B: the one-leaf build is `scat`'s (kernel); nothing in core.vs can do it | | | |
| vec-reduce-kernel | A | (a) on main already — to confirm by measurement · (b) planned (unit A): a prefilter of existing rows; the raw row is Stage B | | | |
| identical-inline | C | not started | | | |
| literal-eq-inline | C | not started | | | |
| vec-assoc-in-place | C | not started (transient rewrite: no ruling; in-place for a sole holder: switch only) | | | |
| protocol-direct-call | C | not started (cache half; raw-argument half: switch only) | | | |
| seq-loop-cursor | C | not started | | | |
| map-literal-no-temporaries | C | not started | | | |
| unshared-atom-loop | C | not started | | | |
| record-struct | C | not started (plan first) | | | |
| frame-aggregates-never-built | C | on main already — to confirm by measurement | | | |
| view-type-land | C | on main already — to confirm by measurement | | | |
| small-vector-tuple-default | C | measure first | | | |
| multimethod-exact-path | B | not started | | | |
| known-swap-fn-test | B | not started | | | |
| swap-known-arith-entry | B | not started | | | |
| seal-at-crossing | B | not started (switch only: needs John's ruling) | | | |
| vswap-plain-write | — | **REFUSED, not built**: a volatile is an ephemeral atom by standing ruling (core.vs "prog--vswap!--3 is prog--swap!--3"), and a plain write loses updates under the auto-parallel runtime | | | |

## Unit A — Stage A, core.vs entries (ONE harvest, ONE probe pair)

Written before building (2026-12-02 3:45 PM ET). The expected column is relative: it was derived from profile shares
and from timings taken that afternoon on another host (the VM was restarted at 7:10 PM ET onto a different CPU, Xeon
2.10 GHz → 2.30 GHz, every row 17–41 % faster), so no absolute figure from before the restart is kept here. Every
ns/op in the status table and in the results below is from the 7:10 PM ET boot, before and after alike.

**What the entries pay today, read from the emitted native C** (`$XDG_CACHE_HOME/vs/aot/*/c/module.n.vs_2ecore.*.c`):
a kernel tag test spelled `(= (type-byte c) 18)` is the tag inlined to a raw i32, then boxed, the literal boxed, and
`prog:values-equal` called. A hit is a pointer compare; a MISS runs generic equality's whole ladder (the gate
`eq-small-int`, a few hundred ns). Core's own helpers are built on such tests — `prog-h-struct?` (so `line-view?`,
`file-range?`, `flat-map?`, `prog-h-iface-method`, `prog-h-jview`), `-atom?` / `-volatile?`, `prog-h-lzchunked?`,
`prog-h-reduced?` — so an entry that asks them of a value that is none of those kinds pays one miss per question. The
direct test available in core.vs today is a kernel row that answers a boolean box, tested inline: `rt-kvec?`,
`rt-kroot?` + `rt-klist?` (a kernel list alone: `rt-klist?` is also true of a list VIEW), `rt-text?`, `rt-map?`,
`rt-set?`, `rt-kw?`, `rt-int32?`, `rt-tuple?`, `rt-lazy?`, `rt-num?`, `rt-nil?`. Unit A asks those first and reaches
the generic ladder only for values none of them claims. No kernel row is added (Stage B does that); no helper another
lane owns is edited.

| lever | forms changed | the direct arm | rows | expected | basis (share on main, `q.py`) |
|---|---|---|---|---|---|
| nth-direct-leaf (a) | `prog--nth--2`, `prog--nth--3` | INT32 index: `rt-kvec?` → `vector-nth2`; `rt-text?` → `rt-str-char-at`; `rt-tuple?` → `tuple-nth`; else the ladder as it was | char-at-0 | about −50 % | values-equal 47.9 % of the row (two tag misses) + the skipped index and receiver tests 5.7 % |
| | | | char-scan | about −30 % | 29.2 % + about 3 %; the walk from byte 0 (23 %) stays until Stage B |
| | | | vec-nth | about 0 | the vector arm was first and a hit already |
| get-door (a) | `prog--get--2`, `prog--get--3`, `-c2-get3` | INT32 key over a kernel hash map that is no set and no deftype's map → `rt-hm-get3`; `-c2-get3`: a kernel map first, `prog-h-ident-key?` not asked of a keyword or an INT32 | map-get-int | about −40 % | iface-method 4.1 + line-view? 8.6 + tuple? 3.5 + ident-key? 26.6 = 42.8 %, less the door's four rows |
| | | | kw-lookup | about 0 | the keyword door is unchanged |
| seq-entry-kind-first (a) | `prog--first`, `prog--next`, `prog--rest`, `prog--seq`, `vs-first` | a kernel LIST root → `list-peek-arm` / `rt-seq-from`; a kernel VEC root → its element 0; a delayed seq skips the java.util / Seqable probe | list-first-only | about −85 % | `prog--first` 96.8 % of the gate; the arm keeps two rows, `lpeek` 3.5 % and its scope |
| | | | list-next-only | about −39 % | lzchunked? 25.2 + iface-method 9.1 + values-equal 5.1; `list_rest` and its seal (27 %) stay (P5 ruling) |
| | | | list-walk | about −48 % | first: 29.5 of its 31.8 points; next: 19.2 of its 46.1 |
| | | | vec-seq-walk | −5 to −15 % | iface-method under first / next of a cell; unknown until measured |
| seq-entry-kind-first (c) | `prog-h-lzixc` | the class-name compare once per chunk | vec-seq-walk | −4.9 % | values-equal on the class name under lzixc |
| deref-atom-first | `deref` | the atom / volatile test before the future test | atom-deref | about −7.5 % | `prog-h-vfuture?` 7.53 % |
| | | | multimethod-call | −0.9 % | 0.87 % |
| reset-direct-write | `prog--reset!--2` | an atom or volatile with no aux map: peek, write, retire, mark inline under the pin — no closure found by name, no guarded region | atom-reset, atom-reset-small (gates) | −17 to −25 % | GEOMEAN-LEVERS §4.2 P8 (the 82d7 profile): `rt-var-find` 12–17 % + the wrapper 5.6–7.6 points; no profile on main — unknown until measured |
| vec-reduce-kernel (b) | `prog-h-reduced?`, `prog--reduce--3`, `prog--reduce--2` | a number, nil and a kernel root are no Reduced (three boolean rows before the boxed-constant compare); a kernel VEC root reaches the items loop without the struct-family probes | reduce-fn (gate) | about −30 % | `prog-h-reduced?` 37.1 % of the generic path (82d7 profile) |

**The behaviours each direct arm must keep** (pinned in `test/vs/paths_direct_entries_test.vs`, and checked before
the build by `bench/perfc/paths_hand.clj check`, which runs each arm written by hand against the shipped entry over
64 receivers × 21 keys — **6,191 checks · 0 mismatches** on the shipped pair, receipt `impl-paths/02-hand-check.txt`): nil; an index out of range (a string: StringIndexOutOfBoundsException; a vector:
IndexOutOfBoundsException); a non-ASCII string and a surrogate pair; a non-integer and a non-number index or key; an
identity key (a fn, an atom, a deftype instance) over a map; a set and a sorted map; a list view, a lazy seq, a
chunked seq; a validator, a watch and a non-atom under `reset!`.

**Thread safety**: every arm is a read of immutable blocks through rows that exist; `reset!`'s direct write is the
general path's own sequence (pin, peek, kernel write, retire, mark, unpin) without its guarded region, taken only
when the atom's aux word is empty — a validator or watch installed by another thread while the write is in flight is
or is not applied to that one write, as on the general path (which reads the validator before the write).

**Moved to Stage B (each needs a kernel row or a kernel edit)**: `str-concat-once`; the O(1) position and the count of
an ASCII leaf; the number key's probe from the thread key scratch; a raw `reduced?` row.

**A defect the hand check found on the SHIPPED pair** (builder ff7d2555465f66ff, tree 33ba6f44a5e; not made by this
unit): `(get "abc" ##NaN)` TRAPS the instance — wasm `invalid conversion to integer` inside the kernel row
`str-char-at`, which truncates its key with a trapping conversion; a key past the i32 range (1e300) is the same
conversion. The JVM answers `\a` for NaN (`Number.intValue` of NaN is 0) and nil past the range. Repro:
`wasmtime run … /home/user/w/work-paths/hand/paths_hand.wasm nan 0 0` — the last announced receiver is `get2 str`
(receipt `impl-paths/02-hand-check.txt`). The producer is the kernel row's own conversion: it is fixed in Stage B's
kernel pair, with its pin, alongside the O(1) position work on the same row. `nth` of a string, and `get` / `nth` of
nil, a number and a boxed number with a NaN key, do not trap (same receipt).
