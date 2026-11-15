# Reader / analyzer / macros — expected-fail tests

Lane `L11`. Each file asserts the VSv1 / Clojure contract its header
names and fails or walls on a builder that does not carry the work's corpus change; none is skipped, weakened or retargeted.
They move to `vs/test/vs/` (fixtures with them, keeping their relative paths) when green on a landed builder.

```
VS_TEST_DIR=test-xfail/reader-analyzer VS_TEST_TIMEOUT=240 bin/vs test -v                          # from vs/
VALUESCRIPT_PATH=<generation>.wasm VS_TEST_DIR=test-xfail/reader-analyzer bin/vs test -v           # a builder carrying the corpus change
```

| file | constraint | on the chain10 builder (committed), measured | green when |
|---|---|---|---|
| `own_dir_require_test.vs` (+ `ra/fixture/util.clj`, `deep.cljc`) | C14, C16, C17 | PASS 2/2 (launcher change; no bake) | — |
| `carried_name_test.vs` (+ `a.clj`) | C15 | PASS (launcher) | — |
| `git_dep_require_test.vs`, `git_dep_sha_opt_test.vs` (+ `ra/fixture/gitlib.git`) | C19, C21 | PASS (launcher) | — |
| `repl_load_file_test.vs` (+ `ra/fixture/util.clj`) | C18 | PASS (launcher preopen + `repl/session.vs`, composed from source) | — |
| `repl_find_source_cljs_test.vs` (+ `ra/fixture-cljs/`, `ra/fixture-multi/`) | C16 (REPL leg) | PASS 2/2 (`repl/session.vs`) | — |
| `js_module_require_refused_test.vs` | C20 (REPL leg) | see the commit body | — |
| `macro_table_test.vs` | C1 | WALLED `vs.macros/builtin-macro-names` | a builder carrying `macros.vs` / `analyzer.vs` — MEASURED (post-read-cost) on the committed builder with the two members linked (`member-check`): WALLED `Don't know how to create ISeq from: clojure.lang.PersistentVector` (its `doseq` over the compiler's vector) |
| `macro_table_index_test.vs` | C1 (by index; post-read-cost) | WALLED (the committed builder has no `builtin-macro-names`) | a builder carrying `macros.vs` / `analyzer.vs` — MEASURED PASS 6/6 with the two members linked (`member-check`) |
| `auto_macros_reachable_test.vs` | C2 | WALLED `Unable to resolve symbol: auto>>` | same |
| `auto_walk_hook_test.vs` | C3 | FAIL 3 passed 1 failed (`top-level-forms-are-auto-walked`) | same, plus L06's `core.vs:6820` fix for the walked value |
| `deflayout_alias_test.vs` | C22 | WALLED `Unable to resolve symbol: L2` | same |
| `nested_definitions_test.vs` | C23 | WALLED `vs.jit-wasm/emit-gap` | same |
| `mutable_fields_test.vs`, `mutable_field_access_test.vs`, `mutable_fields_cljs_test.cljs` | C6-C10, C8 | WALLED `RUN-TRIP … vs.core/js-obj` (the cljs file, with this tree's cljs.vs: `vs.core/prog-h-field-cell`) | same |
| `fixed_layout_deftype_test.vs` | C11-C13 | FAIL 2 passed 3 failed | C11 with `macros.vs`/`analyzer.vs` (constructor narrowing); C12 with a builder carrying `sstruct.vs`' kernel.wasm, `program_runtime.vs`' rows and `macros.vs`/`analyzer.vs`/`core.vs` (the fixed-layout block); C13 is not implemented (commit body) |
| `fixed_layout_struct_test.vs` | C12 | see the commit body (FAIL on the committed builder: the block does not exist there) | the same builder as C12 |
| `threading_qualified_heads_test.vs` | a threading step headed by another namespace's fn is called, not fused as the core transducer of the same last segment (`libs/eve-text/doc/REPORT.md` §6) | WALLED `run: … ArityException "Wrong number of args (2) passed to a fn"` on the builder of main 1da8aaa33 (2026-10-16 ET, measured); a scratch gen-1 of main 5d4b07619 carries the fixed members yet still fuses the step, and this file does not link there (`L 0 0 0 16`, 92 unresolved callees) (2026-10-17 ET, measured; REPORT §6). Cause: `macros.vs` `is-transducible?` / `-step-head-name` handed `-core-head-name` the symbol's NAME only (`"replace"`), so the fix never saw `str/`. PASS 4/0 on L20's unit-4 scratch gen-2 `0c9c0474` (`fc09b7d`: the full `ns/name` handed), where the program prints `B bbc` | a builder whose compiled programs run `(-> "abc" (str/replace "a" "b"))` as `"bbc"` |
| `cond_unselected_tag_test.vs` | a tagged literal in a reader-conditional branch the reader does not select is not applied (`#?(:cljs #js [1 2] :default [1 2])`; Clojure binds `*suppress-read*` there — <eve-on-vs>/README.md`) | WALLED `compile rc 75: X 1 0 … #js is not supported (no JavaScript host on this runtime)` on the builder of main a4d410914 (2026-10-17 ET, measured); JVM Clojure 1.12.0: 3/3 | a builder whose `reader.vs` reads an unselected branch with its tags suppressed (`vs-cond-result` reads every branch with tags live, then `vs-cond-select` picks) RAM-11, owned by L20 (the L20 plan C9). **PASS 3/0 on L20's scratch builders** (gen-1 `0acfc4d8`, gen-2 `e4ce3634` / `ea79082e`, 2026-10-17 ET; `reader.vs` `vs-cond-read-select`); it moves to `vs/test/vs/` with the landing that carries it |

`ra/fixture-cljs/…/util.cljs` and `ra/fixture-multi/…/util.cljs` are fixtures: `vs test` discovers every `*.cljs` and lists them as trivial PASS rows.

**Moved (EM0 landing A, 2026-10-19 ET).** `cond_unselected_tag_test.vs` and `threading_qualified_heads_test.vs` now live in `vs/test/vs/`: they PASS on the builder landing A lands (fixed point `60ae551b`, chain from `a5e3038b8`; read on its candidate gen-2 `f8c470d8`: 3/0, 4/0). The table below is their history.

## core.vs compile receipt (follow-up unit, 2026-10-13 08:38 AM ET)

The work's whole-file compile of `vs/src/vs/core.vs` timed out (rc 124 at 1500 s, load average 12). Measured again with the chain's own
windowed posture, two `compile pair` windows of 1182 forms, one process at a time, load average 0.6:

```
$ python3 vs/scripts/corpus-emit --posture pair --window 1182 -j 1 --timeout 3000 core.vs
  core.vs  1156881 B  WHOLE forms=2363/2363 peak=25185 wall=131s windows=2x1182
CORPUS-EMIT: posture=pair windows=1182 … corpus-emit=1/1 forms=2363/2363 whole=1 gaps=0 wall=0 died=0 x=0 time=0
```

Half 1 (`w0:1182`) rc 0, 1182 `V` rows, 0 gap rows; half 2 (`w1182:1182`) rc 0, 1181 `V` rows, 0 gap rows (`vs count core.vs` = 2363).

## C12 (follow-up unit, 2026-10-13): the fixed-layout block, and what the census can observe

Source: `kernel/wasm/sstruct.vs` (struct_alloc writes the header only; struct_get / struct_get_f64 / struct_put / struct_put_f64),
`kernel/wasm/program_runtime.vs` (rt-shape-register, rt-struct-alloc, rt-struct-shape, rt-struct-index, rt-struct-get,
rt-struct-set-mut), `macros.vs` (`-leg-slab?`: kind 2, every field hinted, none `^:mutable`), `core.vs` (FIXED-LAYOUT DEFTYPES:
`prog-h-type-shape!`, the three hook vars, `struct-get-arm`), `analyzer.vs` (`prog-h-fieldable?`). On the committed builder, which carries
none of it: `fixed_layout_deftype_test.vs` FAIL (2 passed, 3 failed), `fixed_layout_struct_test.vs` WALLED (run: form 20 set-property).

MEASURED on the committed builder (`vs run`, deterministic across two runs), the numbers that bound what any census test can assert:

```
(get-slab-census) called twice in a row                                    ~770 blocks between the two calls (16 row maps, never freed)
(vec (for [i (range 1000)] i))                                              4,160 - 4,190 blocks (after the int boxes 0..999 exist; 5,172 the first time)
the same loop over 1,000 map instances (deftype M2 [x y])                   29,158  → 24,971 more than the int loop: 25 blocks per instance
```

So `fixed_layout_deftype_test.vs` `instance-is-one-fixed-layout-block`, `(<= 1000 (- b1 b0) 1100)` over a `for` / `vec` loop, cannot be
met by any representation: 1,000 one-block instances plus the census's own ~770 exceed 1,100 before the loop's 4,160 are added. The
file is left as the plan wrote it (the unit's instruction); `fixed_layout_struct_test.vs` `census-grows-by-one-block-per-instance` is the
differential that can pass (an unmeasured warm-up loop mints the int boxes, then the instance loop's delta less the int loop's delta
is `(<= 1000 d 1100)` and ten times smaller than the same difference over an un-hinted type). The retarget of the absolute assertion is
the coordinator's to rule.

RULED (coordinator, 2026-10-13, INTEGRATION commit "L11 C12 ruling"): the one-block assertion measures the contract differentially;
`fixed_layout_deftype_test.vs` `instance-is-one-fixed-layout-block` now asserts `(<= 1000 d 1100)` on the instance loop's delta less the
same loop's delta over plain ints, exactly as `fixed_layout_struct_test.vs` does. The C13 deftests are untouched.

Compile receipts of the edited corpus (committed builder, `corpus-emit --posture pair --window 1200`, 2026-10-13 09:02 AM ET):
macros.vs WHOLE 372/372 · analyzer.vs WHOLE 728/728 · core.vs WHOLE 2377/2377 (2 windows), 0 gap rows, rc 0 each.
