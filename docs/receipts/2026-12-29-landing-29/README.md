# Landing #29: private functions are named by their form, not by an address

2026-12-29, 4 CPUs, 16 GB. The compiler's private function names (a `letfn`'s functions, a hoisted body) come from the
form they stand in: the number inside the form, a digest of the form's text and the content's hash (e1ddfa31f8d, by
operator's word the source of 181be57c94f, whose handoff is
[here](../2026-12-28-private-names/HANDOFF.md)). Before, they came from an address in the compiler's memory, and a
program edited between two launches could answer with another function's body, exit 0.

Only `boot.vs` and `program_runtime.vs` changed for this pair. No pack and no pin is cut here.

## The build, measured

From the logs' own lines. Jobs that ran beside each other are named, since they shared the four CPUs.

| step | ET | wall |
| --- | --- | --- |
| the two kernel files compiled again by `dd42ecf8ac897359`, with the whole records check | 8:54:02 to 9:13:07 AM | 1,146 s |
| the link of `a6564d81a53a08e6`, 25,026,788 B | 9:41:47 to 9:48:54 AM | 427 s |
| self-check: its mint of the 18 corpus files, 8,985 of 8,985 records equal (beside eve's recompile and `main_test`) | 9:48:55 to 10:13:12 AM | 1,457 s |
| speed gate 12.66 s against 12.57 s (1.01 of 1.036 allowed), install, `region_slots_test` 17/0 and 30/0, callees | 10:13:15 to 10:21:47 AM | 512 s |
| dev image (beside the front and eve's recompile) | 10:21:47 to 10:50:10 AM | 1,703 s |
| the front by the new pair (beside the dev image and eve's recompile) | 10:21:19 to 10:40:04 AM | 1,125 s |
| eve, first: the 127 files the three vendor edits touch, by `dd42ecf8ac897359`, 3,532 requests, 0 errors; its write 735 s | 9:05:20 to 10:50:35, 11:06 to 11:18 AM | 6,315 s |
| eve, as committed: all 155 files by the installed `a6564d81a53a08e6`, two sessions side by side | 11:28:27 AM to 1:13:41 PM; its write 1:14:19 to 1:32:00 PM | 6,283 s (3,687 s and 6,277 s), 7,542 requests, 0 errors; 1,061 s |

## The records' maker lines: two things to know

- **The corpus.** The pair's own mint gave all 8,985 records back equal, and wrote its own name over each record's maker.
  The records' rule keeps the old maker of an equal record and adds the new pair to `cutoff=`. A script outside the tree
  put the 8,985 lines so (landing commit 6e959af0ec0); it touched a record only when that line was its one difference.
  The mint's line: "records 8985 of 18 sources, lifted closures 0 | equal 8985 | different 0 | not in the second 0 | only
  in the second 0". Afterwards the records tool's own rule (`carry-provenance!`, `src/vs/toolchain/records.vs`), run in a
  scratch copy over the same records with the pair's name as their maker, wrote the committed records: 8,985 equal, 0
  different (11:54 AM ET). The build should have taken that way itself; that it did not is an open gap.
- **eve.** The first recompile, by `dd42ecf8ac897359`, gave 8,560 of 8,665 records back equal; 105 carry the three edits.
  The check called those 105 stale, 18 of them marked `diverged=`: an inner function's record names nothing of what it
  copies in, so an edit there reads as two compilers that differ. No mark was taken off by hand. The installed pair
  compiled the whole of eve instead: 11,318 records: 11,220 with the same code as before the
  edits (the new pair added to their maker line; 79 of them name a changed callee by its new hash), 91 changed, 7 new; 7 gone; "RECORDS-CHECK: definitions 24301 · stale 0 · doubled 0 · minter a6564d81a53a08e6 20303".
  - Gone: `clo-2c05038d0611e876`, `clo-85e234efc737a849`, `clo-9351f687d24638a8`, `clo-a4acc39362ead110`, `clo-e7fc127d20f6ebe9`, `clo-f6dfe0991519691f` (`flat/chunk.cljc`),
    `clo-dad4fc4d3131d736` (`jlog.cljc`). New: `clo-67ac58309c10112d`, `clo-7cebc4b1003c60ad`, `clo-9e3ccfdea224af49`, `clo-bed668933673a8f5`, `clo-e326fd6dd9189387`, `clo-ffecc9dbaec96d02`
    (`flat/chunk.cljc`), `clo-56c447164f294f0e` (`jlog.cljc`). No record names a gone one, and no record names an inner
    function that has neither a record nor a module.
  - This write marked 17 records `diverged=` and they stay so. `dd42ecf8ac897359`, compiling the same edited sources, gave
    the same bytes for all 17, so the edit changed them and not the compiler: the gap named above.
  - "EVE-PAR XCHECK: 5379 non-owned copies compared with their owners' · 9 differ": helpers that both sessions compiled.
    The nine differ in the name of an inner function alone, which each session numbers for itself; the code is the same,
    and the tree holds the owner's.

## The naming tests, on this pair and front `03d401231f01b6a0`

By [HANDOFF.md](../2026-12-28-private-names/HANDOFF.md)'s route, `vs compile`, then `vs-aot --host --inherit-env --dir /::/`, from the root
of the tree. The files are 3c8e703afd9's, with the one path of `session.vs` line 95. Up to five other jobs ran beside them.

| test | result | ET | compile, run |
| --- | --- | --- | --- |
| `private-names/session.vs` | 17 of 17 | 11:43:02 AM | |
| `private-names/replaced.vs` | 12 of 12; 4 of the 12 fail on `main` | 11:56:13 AM | 164 s, 627 s |
| `private-names/letfn.vs` | 5 of 5 | 12:21:04 PM | 179 s, 279 s |
| `private-names/twice.vs` | 5 of 5 | 12:27:40 PM | 140 s, 256 s |
| `private-names/driver.vs`, first run | 14 ok, 2 FAIL | 12:13:26 PM | |
| the same, the whole file again | 15 ok, 1 FAIL | 12:42:04 PM | 2 s, 130 s |
| `closure-names/mixing.vs` | 8 of 8 | 12:35:38 PM | 158 s, 319 s |
| `closure-names/driver.vs` | 4 ok, 2 FAIL | 12:39:52 PM | 94 s, 160 s |

**The reds, by the handoff's list.** All three were red on `main` too, and none gives a wrong answer:

- `driver.vs`, `it changes no name below it`: `#{}, then #{}`.
- `closure-names/driver.vs`, `the same function in two files is one closure`: `0, not 1`.
- `closure-names/driver.vs`, `two outer functions and two inner ones`: `0, not 4`.

The first run of `driver.vs` failed a second check, `three files`: old object files were deleted from the machine's build cache while it
linked. The second run is the whole file with nothing deleted beside it.

**`vs -e`**, the evaluator made by this pair and front (`vs-unit pack`), laid into the tree as a pack lays it: two functions in one
line, each with a `letfn` of the same shape. `bin/vs -e` answers `[:a1 :b1]`, and `[:b1 :a1]` with the two turned round (12:50 PM); landing
#28's source gave `[:b1 :b1]`. PRIVATE-NAME-1 is closed. Of 19 such lines put to the evaluator 15 are right, 3 are the open defect
BRANCH-DEFN-1, and one names a Java class the evaluator does not carry and goes to the whole-program compile (not run).

## The other named tests, on this pair and front

From the logs' own lines, one at a time or two side by side, beside eve's recompile.

| test | result | ET |
| --- | --- | --- |
| `test_host_marker_test`, its fixture as committed in 63108504f38 | 9 / 0 | 11:37 AM |
| `hi_repl_methods_test` | 36 / 0 | 11:55 AM |
| `hi_repl_vocab_current_test` | 70 / 0 | 12:06 PM |
| `clojure_string_test` | 458 / 0 | 12:22 PM |
| `string_case_ascii_test`, `string_of_bytes_test`, `inlined_closure_scope_test` | 25 / 0, 31 / 0, 12 / 0 | by 12:18 PM |
| `k6_letfn_multi_arity_test`, `letfn_hoisted_capture_test`, `letfn_outer_capture_test`, `t8_hoist_test` | 3 / 0, 5 / 0, 6 / 0, 10 / 0 | by 12:18 PM |
| `string_ctor_trap.vs`, 50,000 and 500,000 | exit 0, exit 0 | 12:30, 12:31 PM |
| `pkt_a6b_charset_url_test` | 48 / 0 | 12:32 PM |
| `main_test` | 300 / 0 | 12:46 PM |
| `low_regions_test`; `test/hosts/session/low_regions_const.vs` | 33 / 0; 4 / 0 | 12:48, 12:50 PM |
| `pending_write_test`, alone. On `dd42ecf8ac897359`, in one program with nine other files, 33 / 1: 2,000 stored records left 79 more live blocks, where the test allows 64. They are finished blocks that still wait in the queue, no memory held ([2026-12-30](../2026-12-30-interop-views/README.md)) | 34 / 0 | 12:48 PM |
| `eve_facade_macros_test` | **23 / 6**, known gap EVE-TYPE-1. 22 / 7 before a wrong call in the test was corrected, `(t/submit p add-tax 5)` to `[5]`: eve on Clojure 1.12.0 throws on the first and answers 12 for the second | 3:37 PM; before it 3:24 PM |
| `eve_libraries_test` | **ended by an exception at its fifth step**, `reset: not an atom`, known gap LOOP-MACRO-1, found with this test and in 958fa00a9e2 alike. Its steps run one by one: a value packed and opened is not `=` to the plain one standing first (HI-JCOLL-2), an array committed to an atom cannot be read (EVE-ATOM-1), a dataset and a tensor stop at LOOP-MACRO-1 | 4:08 PM |
| `eve_list_atom_test` | **ended by an exception at its first value**, `conj: not a collection: object`, known gap EVE-ATOM-1. All its expected answers are what eve 068d85e gives on Clojure 1.12.0 | 3:37 PM |
| `eve_open_checked_test` | **5 / 17**, known gaps HI-JCOLL-2 (13) and FLAT-EQ-1 (4) | 1:49 PM |
| `eve_atom_values_test` | **ended by an exception at its first value**, known gap EVE-ATOM-1 | 2:32 PM |
| `eve_stored_equality_test` | **ended by an exception at its first value**, known gap EVE-ATOM-1 | 2:43 PM |
| `vs_crypto_kdf_test`, alone, machine code | **36 / 0** | 3:45 PM |

`e_new_function_test`, `unit_check_test` and `eval_snap_pages_test` need a finished pack (without one the first compiles the whole compiler
again into an empty cache) and were not run; they belong to the pack's checks.

The three probes of `test/perf/museum/c12-strings`, interpreter tier off (`VS_F6=0`), 12:55 to 12:58 PM: the printed answer against
`test/perf/museum/refs.tsv`, blocks allocated a unit against landing #28's pair. No speed is quoted: other work ran beside them.

| probe | units | exit | answer | blocks a unit | on `dd42ecf8ac897359` |
| --- | --- | --- | --- | --- | --- |
| `str_join_build` | 50,000 | 0 | equal | 35.27 | 35.27 |
| `str_join_build` | 500,000 | 0 | equal | 42.90 | 42.90 |
| `split_parse` | 50,000 | 0 | equal | 42.91 | 42.91 |
| `split_parse` | 500,000 | 0 | equal | 45.01 | 45.01 |
| `format_pad` | 20,000 | 0 | equal | 185.39 | 185.39 |
| `format_pad` | 200,000 | 0 | equal | 190.26 | 190.26 |

## Every source change of this release step that is not the naming fix

The pair holds none of them: its sources differ from landing #28's in `boot.vs` and `program_runtime.vs` alone.

| file | what and why | since | test | result |
| --- | --- | --- | --- | --- |
| `src/vs/repl/eval.vs` | `absent-method?` calls none of a string's own served methods absent. `(.substring "abc")` is the program's mistake, a catchable `IllegalArgumentException`; since a2476a809d4 it ended the program as a lack of the evaluator | our own change, never released | `hi_repl_methods_test`, `hi_repl_vocab_current_test` | 36 passed, 0 failed (30 and 6 before); 70 passed, 0 failed |
| `src/vs/main/test.vs` | `vs test` tells a file without a host of the `;; vs-test-host: native` line although `is` caught the refusal: `refused-ops`, `checks-verdict`. WALLED only when no check passed and every failed one is a refused op; else FAIL with each failed check printed, and the line under them. Both exit 1 | the hint came with 63108504f38, never released, and never reached a call inside `is` | `main_test`, `test_host_marker_test`, its fixture as it was | `main_test` 300/0 on `dd42ecf8ac897359`; `test_host_marker_test` 9/0 on this pair and front |
| `src/js/Error.vs` | each error class is registered by a line that spells its name, for the compiler finds a `js/X`'s file by that text. A program that names `js/ReferenceError` and not `js/Error` did not get the file: "ReferenceError is not defined" | old, 958fa00a9e2 has the same lines | `dom_no_page_test`, unchanged | 1 passed, 1 failed before; 2 passed, 0 failed (2:07 PM ET, 210 s) |
| `vendor/eve/src/eve/deftype_proto/alloc.cljc` | `node-bytes`, `node-u8`, `node-i32` read a slab that is no `JvmSlabCtx` through `eve.slab-io`. On ValueScript a domain's slab I/O is a number, which the protocol call refused. It does not open eve's atoms to ValueScript programs: they stop one step later now, EVE-ATOM-1 | old, 958fa00a9e2 stops at the same place | `eve_atom_values_test`, `eve_stored_equality_test`, `eve_libraries_test`, `eve_list_atom_test` | each ended by an exception: `eve_atom_values_test` (2:32 PM ET), `eve_stored_equality_test` (2:43 PM) and `eve_list_atom_test` (3:37 PM) at EVE-ATOM-1, `eve_libraries_test` (4:08 PM) at LOOP-MACRO-1. Before the edit, on `dd42ecf8ac897359`, that last file stopped in the same step at `-sio-read-i32` of a number, the call this edit repairs |
| `vendor/eve/adapters/encoding/vs/src/eve/encoding.vs` | `arraycopy` reads a binary with `nth`: `aget` of one throws since this release's array rule | with our array rule, never released | `eve_open_checked_test`, `eve_facade_macros_test` | `eve_open_checked_test` 5 passed, 17 failed (1:49 PM ET, 1,016 s): 13 HI-JCOLL-2, 4 FLAT-EQ-1; `eve_facade_macros_test` **23 / 6**, known gap EVE-TYPE-1. 22 / 7 before a wrong call in the test was corrected, `(t/submit p add-tax 5)` to `[5]`: eve on Clojure 1.12.0 throws on the first and answers 12 for the second |
| `vendor/eve/src/eve/flat/chunk.cljc` | `byte-len` asks `eve.flat-io/chunk-len` for host bytes that are no byte array, for `alength` as above | the same | the same two | `eve_open_checked_test` 5 passed, 17 failed (1:49 PM ET, 1,016 s): 13 HI-JCOLL-2, 4 FLAT-EQ-1; `eve_facade_macros_test` **23 / 6**, known gap EVE-TYPE-1. 22 / 7 before a wrong call in the test was corrected, `(t/submit p add-tax 5)` to `[5]`: eve on Clojure 1.12.0 throws on the first and answers 12 for the second |

What stays shut after them, each a row of `docs/maintenance.md`, its tests unchanged: EVE-ATOM-1 (a map, a vector, a set or a
list cannot be read back from one of eve's own atoms), HI-JCOLL-2 and FLAT-EQ-1 (`=` of a packed value), EVE-TYPE-1 (an instance of an eve type made outside a `swap!`),
LOOP-MACRO-1 (a fault of the compiler that eve's `keep-owned!` runs into: inside a function's `loop` a macro is handed `keep__h8` for `keep`). Repairs for EVE-ATOM-1 and for `=` were weighed and not
applied: they are for after this release (coordinator's rulings, 2026-12-29).

The three `vendor/eve` files are LOCAL VENDOR EDITS, named in `vendor/eve/PIN`. For eve's owner they are
[eve-0014.patch](eve-0014.patch), made for eve 068d85e, to which it applies; nothing was sent there. **eve's own suites (JVM, babashka, nbb) were
not run on them.**

### Changes to tests only

| file | what and why | result |
| --- | --- | --- |
| `test/vs/eve_list_atom_test.vs` | its lists are built inside a `swap!`, the only place eve builds them; the seven counts are the same | red here, EVE-ATOM-1 (3:37 PM ET); eve 068d85e on Clojure 1.12.0 answers the seven counts and everything else the file asks for |
| `test/vs/eve_facade_macros_test.vs` | `(t/submit p add-tax 5)` is `(t/submit p add-tax [5])`: `submit` takes a collection of arguments; the expected 12 stays | the line passes; the file 23 / 6, EVE-TYPE-1 (3:37 PM ET) |
| `test/cljs/dom_test.cljs` | the `stopPropagation` check stands in `test/xfail/host-interop/dom_stop_propagation_test.cljs`: known gap DOM-STOP-1 | 29 passed, 0 failed (1:57 PM ET, 295 s); the moved check fails there, `(= [:button] [:button :box])` (2:03 PM ET, 313 s) |
| `test/hosts/session/low_regions_const.vs` | was `test/vs/low_regions_const_test.vs`, written with `eval`, which links nothing in a program: a session check now | 4 of 4 on this pair's dev image |
| `test/hosts/private-names/session.vs`, line 95 | one path from the tree's root, as its other paths since 3c8e703afd9 | 17 of 17; without the naming fix 12 of the 17 fail |
