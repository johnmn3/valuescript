# Landing #30: speed patches, in one compiler build

2026-12-31, 4 CPUs, 16 GB, `vm.max_map_count = 262144` (default 65,530). By operator's word the measured speed patches
of the performance lane go into this release before its packs are cut. The packs and their pins: the last part.

## Every source change since 73ffe85b3ac

One patch a commit, each on Tier 1 green. "k/" is `src/vs/kernel/wasm/`. The reasons are short; the commit messages
have the lane's own figures, made on its pairs and not on this one.

| commit | file | what and why | test |
| --- | --- | --- | --- |
| 7407a11242d | `src/vs/analyzer.vs` | a loop that takes its step's body in names the step in its record, so an edit of the step is seen (STALE-STEP-1) | `ksr_session_step_test` (the loop is taken apart); the name in the record was read, 10:50 PM |
| 5dcf29c976f | `src/vs/core.vs`, k/`program_runtime.vs` | `assoc` of a vector with a key that is no integer throws; a BigInt key is taken, as on the JVM | `vector_key_classes_test` |
| 3762b440e51 | k/`program_runtime.vs` | text or not is asked by two loads | `kernel_reads_edges_test` |
| ce7bba1d976 | k/`atom.vs` (in `kernel.wasm`) | two addresses are compared as three words, not 22 bytes | the same |
| 51a66d9bcf8 | k/`program_runtime.vs` | `zipmap` over a lazy side frees each replaced map; 200,000 items ended in `unreachable` | `zipmap_lazy_sides_test` |
| 55b0d572226 | `src/vs/analyzer.vs` | several updates in one `conj` or `assoc` go in place | `several_updates_in_place_test` |
| 16d022733fc | `src/vs/core.vs` | `binary` joins its pieces once (BINARY-SLOW-1) | `binary_join_linear_test` |
| c51b7443c58 | `src/vs/analyzer.vs` | a macro in a loop gets the names as written (LOOP-MACRO-1) | `macro_args_in_loops_test` |
| 6e5a4ed955e | k/`program_runtime.vs` | `assoc!` of a transient vector finds the index once | `vec_assoc_edges_test` |
| 097bc9ba8e9 | `src/java/nio/charset/Charset.vs` | `.getBytes` fills one builder | `utf8_decode_edges_test` |
| be27dbefc65, 3f6088d2c76 | k/`program_runtime.vs`, `Charset.vs` | a valid text is itself, uncopied; the kernel says where one stops being valid | `utf8_valid_end_test`, `utf8_decode_edges_test` |
| 426d83a2e5a | `src/java/lang/String.vs`, `Charset.vs`, new `arraybytes.vs`; `toolchain/eve-closure.txt`, `caps-ctor-src-files.txt` | `String.` of a byte array reads it by index | `utf8_decode_edges_test` |
| b32036ddf1e | `Charset.vs` | a charset name already the standard one is not looked up | the same |
| 0a8d35ce746, a7c0a8138b9 | `src/vs/interop.vs` | a constructor call reads the constructor only; `instance?` walks the parents by index | none came with it; `constructor_and_chain_reads_test`, written here |
| 3cf8a0b1a17 | k/`program_runtime.vs` | `join` renders each item once and joins as `str` does (STR-HALVES-1) | `text_join_test` |
| 1f7cd828d7a, 2d6af6e6535, dab2751d94d | `src/vs/core.vs` | `escape`, `with-out-str`, `join` without a separator and `(apply str …)`: one join | `text_join_test` |
| e9540d0f1d5 | `src/java/lang/Object.vs`, `String.vs` | a method call on an ASCII text reads it in place | `string_ascii_arms_test` |
| 0e14c4dbc6a | `src/vs/analyzer.vs` | `.toLowerCase` lowers every letter (STR-LOWER-1) | `string_ascii_arms_test` |
| 7952b55e204 | `src/vs/core.vs` | `format` prints longs below -2^53 right, and reads its pattern by bytes | `format_parse_edges_test`, `format_parse_fixed_test` |
| b745187e06d | `src/vs/core.vs` | `nth` of a transient vector has its own arm; of one already made persistent it throws, as on the JVM | `transient_nth_edges_test`, `transient_nth_spent_test` |
| a13cd594491, ee766705df3 | k/`program_runtime.vs` | text keys of maps and sets go straight to the look-up | `map_text_keys_test`, `set_and_call_test` |
| 33ea025e61b | k/`program_runtime.vs` | no box for the type numbers of a lazy item | `number_boxes_test` |
| a40eb5a9719, 410b6c6aa7a | `src/vs/analyzer.vs` | a loop started from an untyped local tests it once, for longs and for doubles | `loop_seed_test` |
| 431a93fa371 | `src/vs/jit_wasm.vs`, `src/vs/wasm/backend.vs` | `(double x)` of a value of unknown type is read raw behind a test | `loop_seed_test` |
| bc7ff8720f3 | `src/vs/repl/classes.vs` | the class list of `vs -e` follows `String.vs` and the new file | `repl_classes_test` |
| 48ad7cfc0a4 | k/`kernel.wasm` | built from the sources above, 277 s; `runtime.wasm` the same bytes | |
| e93dbc00592 | | the test of the two `interop.vs` commits | `constructor_and_chain_reads_test` |
| e0e62f7a694 | `src/vs/core.vs` | `frequencies`, `group-by`, `into`, `merge`, `select-keys`, `update-vals`, `update-keys` write their answer in place | `in_place_test` |
| 1dacd458c33 | `src/vs/core.vs` | `flatten` and `tree-seq` walk once | `flatten_test` |
| c0c8c22a985 | `src/vs/core.vs` | `group-by` keeps a group of one as a vector | `in_place_test` |
| 1c68ebf8f3d | `src/vs/core.vs` | each processor's slice of `frequencies` and `group-by` is written in place; up to 32 items keep the loop of before | `split_groups_test`, `group_by_lengths_test` |
| ede509e4a40 | `src/vs/analyzer.vs`, `src/vs/core.vs`; `src/repl/gen-vocab.py`, `src/vs/repl/vocab.vs` | an automatic split first times 64 items, and splits only where that pays | none came with it; `split_cost_test`, written here |
| 765a01df2cb | `src/vs/repl/vocab.vs` | the count in the docstring follows the table: 773 names | `hi_repl_vocab_current_test` |
| 4a505dfdda2 | `src/vs/analyzer.vs`, `src/vs/core.vs` | `(reduce conj INIT SRC)` runs as `(into INIT SRC)` | `conj_reduce_test` |
| 2a8deafc0a2 | | the tests of the two split commits | `split_cost_test`, `group_by_lengths_test` |
| d1eb3574bbd | | a check that asked a class VS does not know of a record (`docs/semantics.md`, two open faults) asks `map?` | `constructor_and_chain_reads_test` |
| 64735cb4428 | `docs/maintenance.md`, `docs/semantics.md` | the rows LOOP-MACRO-1, STR-HALVES-1 and STR-LOWER-1 leave | `loop_macro_core_name_test`, from `test/xfail` |
| edf57e155eb | `records/`, `release/caps/java/{lang,nio}.caps.edn`, `release/RELEASE.edn` | eve and the Java classes compiled by this pair; the capability tables name the new `arraybytes` namespace and the new number of `String`'s method table. No capability is added | Tier 1's `release-check-caps`, 24,394 records |
| 37f0c1914f8 | `src/vs/main/front.wasm`, `.names` | the front of the same 29 sources, built by this pair | compiled again by itself: the same file |

The messages of 0a8d35ce746, a7c0a8138b9 and ede509e4a40 say "the draft's test runs on the next pair". Those three
drafts have no test of their own. The two named above were written for them afterwards; their general values hold on
Clojure 1.12.0 (27 of 27 and 188 of 188).

One case is a little slower by the lane's own figures: `group-by` of 33 to 48 items whose keys all differ, 0.97 to
0.99 of the speed before (1.00 inside the spread). 33 items in 8 groups are at 2.2.

## Two answers that change

- `nth` of a transient that was already made persistent raises `IllegalAccessError`; it answered an element.
- `assoc` and `assoc!` of a vector with a key that is no integer throw `IllegalArgumentException` "Key must be
  integer", as on the JVM; a double ended the program before.

## The build, measured

Times are of the box above, US Eastern, 2026-12-31, one heavy job at a time.

| step | result | wall |
| --- | --- | --- |
| `kernel.wasm` from its sources (48ad7cfc0a4) | ae6fec6a791dd847; `runtime.wasm` the bytes before | 277 s |
| first harvest, by a6564d81a53a08e6 (0ee70fc7a41) | 4,596 records, 0 refused, 0 failed; KERNEL-ENCODE-PARITY 3,341 of 3,341 | 2,318 s |
| second harvest, for the last six patches (087d96d0417) | 110 records | 1,194 s |
| first link | 136aeedb2fe1b072, ARM-CHECK and UNRESOLVED-CALLEES clean | 945 s, 87 of them building the link program |
| the first pair compiles the 18 corpus files (a74ae29645c) | 9,037 definitions: 7,847 as a6564d81a53a08e6 made them, 1,190 not | 782 s |
| second link | 4f507b7cbcde4f69 | 403 s |
| the second pair compiles the 18 files | 9,037 of 9,037 equal to the records it was linked from | 740 s |
| speed gate, install (ea22e1c8336) | 11.93 s against 12.50 s, ratio 0.95 | 505 s |
| `region_slots_test` at the install | 17 passed, 0 failed on wasmtime; 30 passed, 0 failed under a host that maps files | 436 s |
| dev image | key and image of the pair | 601 s |
| `kernel.wasm` built again, by 4f507b7cbcde4f69 | ae6fec6a791dd847, the committed bytes | 241 s, beside eve's compile |
| eve's 155 files, compiled by 4f507b7cbcde4f69 in two sessions side by side | 4,285 and 4,468 requests, 0 errors | 4,866 s, tests beside it until 7:30 PM |
| their records written, the whole tree checked | RECORDS-CHECK: 24,394 definitions, stale 0, doubled 0, untagged 0, unpriced 0 | 747 s |
| front seed (29 sources, unchanged) | fc2d8ba25d72fa26; compiled again by itself, cache off: the same file | 520 s, both compiles |

eve's records against the ones before: 11,355 files for 11,321; 10,751 hold the same code, 52 the same code of another
source line, 25 a renamed inner function, 623 other code, 184 are new and 146 gone. No record names an inner function
that the tree lacks. 7,843 definitions were compiled by both sessions: 7,821 are the same, 22 differ in the names of
inner functions only.

The first commit of these records was refused by `release-check-caps` (7 findings): `java.nio.charset.arraybytes` was
in no library of `release/caps`, and String's method table had moved from `__form43` to `__form47`. Both are named
there now, with no capability added.

## The tests on this pair

The patches' test files, each alone with `bin/vs test` on pair 4f507b7cbcde4f69: 30 of 30 green (6:41:54 to 7:28:35
PM; the runner prints no count for a green file). Two were run twice. `constructor_and_chain_reads_test` had one red
check, the test's own (d1eb3574bbd). `macro_args_in_loops_test` met the runner's 600 s compile limit while two tests
ran beside eve's two compile sessions on 4 processors; alone it takes 68 s. No limit was raised.

`split_cost_test` was looked at for emptiness: in its compiled program the test's own functions ask
`prog-h-split-pays?`.

The known gaps, by their own lines (`docs/maintenance.md`):

| gap | before | on this pair |
| --- | --- | --- |
| LOOP-MACRO-1 | 3 passed, 2 failed | the file passes |
| STR-HALVES-1 | `(join "" (seq "😀"))` prints six broken bytes | equal to `"😀"`, printed right |
| STR-LOWER-1 | `(.toLowerCase "É")` answers `"É"` | `"é"` |
| BINARY-SLOW-1 | out of memory over 983,040 B; four times the time for twice the bytes | 4,194,304 B in 3.6 s, 1,048,576 B in 0.8 to 0.9 s, zeros and bytes of 200 alike |
| STALE-STEP-1 | the record of a loop that holds a copy of its step does not name the step | it does: the code of `run` calls no `step`, its `deps` names it. (5.0, 20.0 and 40.0 from `vs run` are no proof of this: since d13b6a1feeb it compiles the callers of an edited definition along) |

The whole suite on `37f0c1914f8`, 1,068 files with a result:

| result | files |
| --- | --- |
| same as released main, or as the changed test says | 1,008 |
| not green | 27 |
| no check in the file (programs and fixtures) | 20 |
| green, run in part | 7 |
| green here, red or stopped on main | 5 |
| green, new file | 1 |

Not green (passed / failed). Each was looked at; where released main is green the last column says why this one is not:

| file | here | released main | where it is written down |
| --- | --- | --- | --- |
| `test/cljs/test_check_test.cljs` | 15 / 2 | 15/2 | one row for the three |
| `test/vs-e-new/new-expr.vs` | - / - | FAIL(rc 2)  | a benchmark that wants arguments, not a test |
| `test/vs/def_elision_world_test.vs` | 8 / 1 | 8/1 | its own row |
| `test/vs/eve_atom_values_test.vs` | stops | not in its run  | EVE-ATOM-1 |
| `test/vs/eve_facade_macros_test.vs` | 23 / 6 | not in its run  | EVE-TYPE-1 |
| `test/vs/eve_libraries_test.vs` | stops | not in its run  | EVE-ATOM-1 |
| `test/vs/eve_list_atom_test.vs` | stops | not in its run  | EVE-ATOM-1 |
| `test/vs/eve_open_checked_test.vs` | 5 / 17 | not in its run  | HI-JCOLL-2, FLAT-EQ-1 |
| `test/vs/eve_stored_equality_test.vs` | stops | not in its run  | EVE-ATOM-1 |
| `test/vs/fold_fusion_test.vs` | 157 / 6 | 157/6 | docs/semantics.md, "Open" |
| `test/vs/k6_cohost_refer_macro_test.vs` | stops | stops | one row for the three |
| `test/vs/k6_macro_resolve_fn_test.vs` | stops | stops | one row for the three |
| `test/vs/lazy_throw_restore_race_test.vs` | 11 / 1 | 11/1 | its own row |
| `test/vs/pkt_a2_numbers_test.vs` | 242 / 1 | stops | docs/semantics.md |
| `test/vs/pkt_a6b_fs_arms_test.vs` | 20 / 1 | green 0/0 | DIR-WRITE-1 |
| `test/vs/record_proof_slab_test.vs` | 1 / 1 | 1/1 | its own row |
| `test/vs/rung_param_arm_test.vs` | 8 / 3 | 8/3 | its own row |
| `test/vs/splice_real_site_test.vs` | 2 / 1 | 2/1 | its own row |
| `test/vs/tier_write_slots_test.vs` | 76 / 3 | not in its run  | WIRE-SET-1 |
| `test/vs/u2_unroll_ns_test.vs` | 4 / 1 | 4/1 | its own row |
| `test/vs/up1_ns_reflection_test.vs` | stops | stops | its own row |
| `test/vs/var_call_arity_test.vs` | 9 / 2 | 9/2 | its own row |
| `test/vs/view_door_test.vs` | 46 / 8 | 46/8 | its own row |
| `test/vs/vs_crypto_kdf_test.vs` | 35 / 1 | green 28/0 | its time bar, on the interpreter; 36 / 0 as machine code, below |
| `test/vs/vsm_recheck_test.vs` | 1234 / 1 | 1234/1 | the one check wants the file a `vs recheck` run writes (Lean, downloaded); none was made on this box |
| `test/vs/wasm/phase_w4_roundtrip_test.vs` | 195 / 2 | 195/2 | its own row |
| `test/vs/with_redefs_caller_test.vs` | 4 / 2 | 4/2 | its own row |

Green here, not on released main:

| file | here | released main |
| --- | --- | --- |
| `test/vs/fin_u5_records_test.vs` | 69 / 0 | stops |
| `test/vs/jit_perf_gate_test.vs` | 15 / 0 | FAIL(rc 69)  |
| `test/vs/seal_miss_test.vs` | 8 / 0 | 6/2 |
| `test/vs/src_eval_test.vs` | 50 / 0 | 49/1 |
| `test/vs/up1_compiler_macro_test.vs` | 16 / 0 | 14/2 |

Run in part in the suite:

| file | checks that ran |
| --- | --- |
| `test/vs/d2_line_source_test.vs` | 27 of 30 |
| `test/vs/d2_stream_alloc_test.vs` | 30 of 54 |
| `test/vs/eve_disk_block_test.vs` | 5 of 51 |
| `test/vs/eve_disk_jlog_test.vs` | 1 of 30 |
| `test/vs/eve_disk_test.vs` | 288 of 292 |
| `test/vs/region_slots_test.vs` | 17 of 30 |
| `test/vs/w6_lpy_rehearsal_test.vs` | 39 of 42 |

Run alone beside the suite, where its clock or its host does not do, all green:

| file | passed | seconds, compiling included | how |
| --- | --- | --- | --- |
| `test/vs/net_tree_test.vs` | 15 | 2,861 | machine code |
| `test/vs/vs_crypto_kdf_test.vs` | 36 | 675 | machine code |
| `test/vs/net_block_root_test.vs` | 15 | 1,975 | machine code |
| `test/vs/kept_digest_test.vs` | 45 | 198 | machine code |
| `test/vs/hydrate_prepare_test.vs` | 5 | 103 | machine code |
| `test/vs/region_slots_test.vs` | 30 | 16 | under `vs-eve-host` |
| `test/vs/eve_disk_block_test.vs` | 47 | 94 | under `vs-eve-host` |
| `test/vs/eve_disk_jlog_test.vs` | 29 | 56 | under `vs-eve-host` |
| `test/vs/eve_disk_test.vs` | 292 | 1,078 | under `vs-eve-host` |
| `test/vs/l07_c7_compare_and_set_test.vs` | 4 | 4 | under `vs-eve-host` |

## Checks outside the suite, on the same tree

| check | result |
| --- | --- |
| `scripts/host-smoke` | 12 of 12 drivers, 143 checks |
| `scripts/gate-battery` | 19 of 21 gates, freshness FRESH. `check-core-minimal` is red, on released main alike: the hello program has 2,242,902 B, its bound is 797,000 B. `check-crypto-smoke` wants eve's repository beside the tree: on bb 1.13.226 with eve `068d85e` it ends WALLED at its own 900 s bound in `eve.aegis.rsabssa-test`, as at the landings before (a row of `docs/maintenance.md`). The ten other namespaces of its set: 49 tests, 687 assertions, 0 failures, in 307 s. It reads no byte of this repository's build. Eve `3721395` cannot run it: its `bb.edn` leaves out `apps/aegis/src`. bb 1.13.232 does not load eve at all |
| `test/up1-conformance/run --smoke` | 23 of 23, every verdict as in `receipts/finish-11a577fe.tsv`; released main the same |
| `test/eval-parity/run` | all 167 cases both ways, 334 answers: 256 as the bank has them, 78 a divergence its list names, 0 other. 34 of them carried the launcher's notice "compiling this line" as well, which was taken out for the comparison: this tree still held the released pack's evaluator, which hands such lines to the compiler. Run in five parts |
| four files that the interpreter cannot run to the end, as machine code | `wasm_interop_test` 179/0 (136 s), as on released main; `retire_parity_test` 67/1 (643 s), the same check red on released main (its own row in `docs/maintenance.md`); `d59-pend-probe` ends with rc 0 (265 s; it holds no check); `reitit_test.cljs` 10/0 (106 s), where released main traps |

`up1-smoke` ended with rc 4 inside the suite's last step: on that busy box its helper `extract.vs` met the check's own
60 s compile limit. No limit was raised. Compiled without a limit, one run each on the same box, it takes 173.9 s on
this tree and 243.1 s on released main `958fa00a9e2`, so the limit stops both there. Those two runs left the helper in
the compile cache, and the run in the table, under the script's own limits, found it there; each of the 23 cases was
compiled and run inside 60 s and 30 s.

## Speed against released main

One program of 25 operations, compiled by each version on this box (clang 18), run five times each in turns, three
passes a run, 1:41 AM ET on 2027-01-01, nothing else running.

| operation, ns, median of 15 | `958fa00a9e2` | this tree | times faster |
| --- | ---: | ---: | ---: |
| loop from an untyped local, 200 steps | 16340 | 997 | 16.39 |
| loop from (double x), 200 steps | 45855 | 976 | 46.98 |
| assoc of two pairs in a loop, a pair | 10432 | 3483 | 3.00 |
| nth of a transient vector | 1620 | 299 | 5.42 |
| (get m \a) | 614 | 99 | 6.20 |
| (get m string), 1000 keys | 368 | 119 | 3.09 |
| lazy-seq of one's own, an item | 5135 | 3855 | 1.33 |
| map over a vector, an item | 22 | 23 | 0.96 |
| into {}, 1000, an item | 5317 | 2380 | 2.23 |
| frequencies, 1000 in 8, an item | 3061 | 1430 | 2.14 |
| group-by, 1000 in 8, an item | 4062 | 436 | 9.32 |
| group-by, 3 items, an item | 3161 | 3300 | 0.96 |
| flatten, 250 nested, a leaf | 69523 | 13705 | 5.07 |
| reduce conj [] (map inc v), an item | 2285 | 199 | 11.48 |
| reduce conj [] v, 30, an item | 2445 | 1050 | 2.33 |
| join of 1000 strings, an item | 131 | 73 | 1.79 |
| join of 1000 numbers, an item | 227 | 124 | 1.83 |
| .length, 25 characters | 54143 | 1501 | 36.07 |
| .trim, 25 characters | 58751 | 4246 | 13.84 |
| .contains, 25 characters | 84544 | 2492 | 33.93 |
| (format "%60s" s) | 28123 | 10229 | 2.75 |
| (format "%d" n) | 10720 | 5969 | 1.80 |
| .getBytes, 10000, a character | 1648 | 71 | 23.21 |
| (String. bytes), 10000, a character | 2103 | 38 | 55.34 |
| (apply binary parts), 400 pieces, a piece | 12738 | 6319 | 2.02 |

Two rows are a little slower here, 0.96, and were in the two runs before (0.91 and 0.95). `map` over a vector executes
291 instructions an item against 264. 20 of them are the general addition: the C compiler folded two small helpers into
it there and calls them here. 10 are `nth` by index, which now also asks whether the slot's region holds a page. In a
loop of its own, where the sequence is made item by item, the same `map` takes 1.12 us an item against 1.38 (one run
each, 5,000,000 items). `group-by` of three items: in this program a call executes 68,994 instructions against 57,908.
In a program of its own it is level, 3,128 ns an item against 3,164 (median of 45, in turns), and a turn with its
clean-up executes 97,629 instructions against 101,595.

## The linux-x86_64 pack, and two repairs it made necessary

The first finished pack of this tree (da4e047a537, cut 2027-01-01 5:16 AM ET, never published) was held back: a program over
eve compiled for 19 minutes and then did not link. Two faults, both in C files of the engine, both repaired in 5d9930210ec:

- **The linker's line was cut at 1 MB.** `cc-wasm-boot` read the line that `clang -###` prints into a buffer of that size. A
  program over `vs.atom` has 8,207 objects, and their names are longer in the pack's folder than in the cache's: with the home
  `/root` 984,840 bytes from the cache, 1,047,840 with the 5,250 that come from the pack. So it is this release's pack that
  went over, by carrying eve's machine code. The line is read at any length now, and a long one reaches lld as a response file.
- **A failed build took the pack apart.** `vs-aot` removes what a failed build leaves behind, and counted the pack's own
  objects among it: 5,250 of 10,411 files were gone after that one link. Old: 958fa00a9e2 does the same.

The same objects, side by side: before, the link fails after 9 s and 5,161 pack objects are left; after, linked in 3.0 s and
all 10,411 are left. `src/engine/aot/test/aot-retry.c` holds both (2 of its 9 checks are red without the repair), and
`cc_big_library_test` links 8,207 objects. The engine cases pass, 184 of 184. The suite above ran before this change of the two
files. They are part of the engine key and of the source key (the commit's own text says the source key stays; it does not).

The pack of this tree: source key `5c87f6dca50a9b14`, engine key `a4215f6164dea6f6`, built by `toolchain/engine-prebuilt/build-and-pack.sh` from
2b1d203c918, 2027-01-01. Raw 2,147,809,280 B, zst 306,434,763 B in 4 parts, gz 523,103,856 B in 6; the pack of 958fa00a9e2 is
1,471,119,360 B raw and 203,754,940 B as zst. It carries 42 modules, 10,411 object files (591 MB) against 2,834 (277 MB),
eve's stream, and the evaluator's files.

`toolchain/engine-prebuilt/gate-fresh-clone.sh` on it, 2,802 s:

| row | result |
| --- | --- |
| the first `vs -e '(+ 1 2 3)'` on an empty home (limit 50 ms) | 24 ms, starts no build |
| `gate.sh`, compiles forbidden | 31 of 32 paths; `detranspile` exits 69 (known) |
| `snap-verify`, `repl-verify`, `snap-of`, `no-java`, `session-native`, modules by content | pass (six forms; the REPL; `snap-of` 0 failed; 16 of 16; 3 of 3; 46 of 46) |
| `define-e`, a function no pack has seen | 14 of 14; the machine's first new function 34.7 s, the C compiler's preparation in it, the next 0.5 to 0.7 s |
| `e_line_answers` | 667 passed, 0 failed |
| `upgrade-e`, from 958fa00a9e2 | 7 of 7: `vs upgrade` 74 s, the next `vs -e '(+ 1 2 3)'` 26 ms (limit 50), nothing built and nothing said. In the gate's own run the machine's disk was full in this row (6 red); run again alone, with room, the same day |
| `eve-first` | red, below |

**`eve-first`** runs a program over `vs.atom` that no pack has seen and allows it 900 s and 64 C files. It stays red, and nothing
of it is loosened. The same program without the time limit, at the default 65,530 memory maps: 1,206 s for the first start, 939 s for the second, 1,093 s for another program after them; at most 79 memory maps, each compiled, linked and run, each ended at its first read of the atom's map (2027-01-01, 9:06 to 10:00 AM ET). Of its 8,207 C files 5,250 are in the pack and 2,957 are
not: a C file holds positions in the module's tables as plain numbers, and they move with the number of a program's
definitions (one function: `0x17ae` in the pack's own program, `0x17a4` in this one). And it
ends at its first read by EVE-ATOM-1 (docs/maintenance.md), as the pack's own program `gate/eve.vs` does, both times the
pack runs it (the pack's GAPS file has the two lines).

**The same program from 958fa00a9e2's published pack has never run.** Three things stop it, one after the other (measured on a
second machine, 2027-01-01):

| what stops it | measured on 958fa00a9e2 | this pack |
| --- | --- | --- |
| memory maps, Linux's default limit 65,530 | rc 1 after 4,662 s and, started again, after 264 s, at 65,437 maps; needs 80,078 | 79 at most |
| the link line, cut at 1,048,576 characters | cut when the cache's path is long (48 characters before `/vs`), not with `/root/.cache` | read at any length |
| the linked module, 170 MB in one write | "IO failure on output stream: Out of memory" | linked |

With all three taken away by hand (limit 262,144, a short path, more room for the write) it compiles and links in 1,145 and
1,133 s, and ends at the same place, its first read, with other words: `mmap-atom: unknown root value type-id`, 237.

The first is not a repair made for this: 958fa00a9e2's installed engine makes machine code of every definition a compile
runs, some 16,400, and keeps each one loaded, because its fast tier needs a JVM's translator. Since 24b4772e7bf a definition runs
from its IR (20,574 of them are in the cache after the two programs, beside five modules of machine code, none of them a single definition's). The two engines
have different toolchain ids, so this one never loads what the other left in a user's cache.

Three test files need a finished pack. `unit_check_test` passed. Two stopped by faults of their own, and the gate's row
`upgrade-e` by a third; all three are corrected in the tests only, 2b1d203c918:

- `e_new_function_test`: a loop named its second value `answer`, which hid the helper `answer` it then called; and one line still
  wanted the quotes e5080dda966 took out of a printed answer. Now it passes.
- `eval_snap_pages_test` holds a line of `vs.c` as text; 21a00af3e1a added `&& !mixed` to it. Now it passes.
- `upgrade-e` wanted exactly one kept start image and found three: the last release's, this commit's, and one that `vs hydrate`
  prepares inside `vs upgrade` under a name no later start looks for. That one is a leftover of 73 MB an upgrade; the code of
  958fa00a9e2 does the same. The row now takes every image of another commit or evaluator away and starts once more.

Three files of 40, 60 and 200 forms loaded by `vs -e`: no error.

`eval-parity` with the pack's evaluator, its `vs -e` half, 167 lines: 126 as the bank, 38 listed, 3 differ, none a wrong answer:

- `(def f (fn [x] …))` has the whole program compiled, where `defn` has the function alone (664 ms): the answer is right, and a
  notice stands before it. `vs-unit.c` knows a definition for a function by the word `defn`. 958fa00a9e2 compiles the whole
  program for both. Open, for the landing after this one; in the release notes as a known gap.
- `#js {:a 1}`: the same error and exit code, with one notice line more.
- `(def t #inst "2020-01-01")` prints `#'user/t`, as Clojure does; the list has an empty answer.

`toolchain/up1-smoke` alone on the box: 23 of 23. The `new-expr` benchmark, lines no cache has seen: 16 to 20 ms, a new `defn`
with its call 523 ms. 

The same launches from both packs, each install with an empty home and cache, a second box of 4 CPUs with nothing else running,
`vm.max_map_count` 65,530, 2027-01-01 1:25 to 1:39 PM ET. In this order, ms:

| line | 958fa00a9e2 | this release |
| --- | ---: | ---: |
| `-e '(+ 1 2 3)'`, with the download and unpacking | 16,495 | 27,107 |
| `-e` with `(defn fib …) (fib 27)`, the first new function; the same line again | 156,468; 58 | 28,744; 114 |
| `-e`, another new function; `(fib 26)` | 68,221; 131 | 428; 109 |
| `run` of a small program, first and second | 7,107; 1,314 | 4,722; 1,351 |
| `eval` of a small file, first and second | 28,715; 4,569 | 21,683; 3,214 |
| `run` of a program over `java.util.HashMap`, first and second | 116,842; 6,589 | 102,323; 5,962 |

Then nine rounds, the order turned each round, medians (lowest to highest), ms:

| line | 958fa00a9e2 | this release |
| --- | ---: | ---: |
| `run` of the `java.util.HashMap` program | 4,686 (4,492 to 5,332) | **5,982 (5,719 to 6,411)** |
| `run` of the small program | 1,319 (1,294 to 1,621) | 1,341 (1,292 to 1,794) |
| `eval` of the small file | 3,728 (3,685 to 4,044) | 3,098 (3,073 to 3,636) |
| `-e '(+ 1 2 3)'` | 13 (12 to 15) | 19 (18 to 29) |

SLOWER: a program that uses a Java class, when it is run again. The front looks for class files in every folder under `src/`
but `vs/`, and the pack, unpacked under `src/engine`, now brings 10,411 object files and 16,982 files of eve's stream. With these
two folders moved away it took 4,891 ms. It answers 14 of its 14 lines right, 958fa00a9e2 3 of them. Row SHIM-SCAN-1 of
docs/maintenance.md. The coordinator of this release decided on 2027-01-01 that it lands with this written down; the repair is the
first change of the next landing, with its front and packs. Also slower, inside its bound of 50 ms, the cause not looked for: `-e '(+ 1 2 3)'`.

## The darwin-aarch64 pack

Cross-built on Linux from the same commit and the Linux pack's own C (PIN.md, THE MAC PACK IS CROSS-BUILT ON LINUX), keys
`5c87f6dca50a9b14` / `a4215f6164dea6f6`: 42 of 42 modules and 10,411 of 10,411 packed objects, the same names as in the Linux
pack, each of them Mach-O arm64 by its first bytes. 1,947,156,480 B raw; 276,093,794 B as zst in 3 parts, 484,831,859 B as gz in
6. Published to `r8-artifacts/engine-native` 083eb15a1c6; every part read back from GitHub with the digest of `pin.h`.

The C of one program, `gate/eve.vs`, was generated a second time for it, the first text having been cleared away: all 7,530 objects
it was needed for have the names of the Linux pack's, and a name is the digest of the C, its header and the flags.

NOT RUN: nothing of this pack has run on a Mac. Its gate is the first `vs upgrade` there.
