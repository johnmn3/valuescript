# U2 step 4, 1d · THE TYPED CALL in the wext fn frame; the fn-literal gate; the uni frame names its def (2026-12-12, ET)

Unit 7 carrying unit 2's lane, on ts/unit-2 after `8561bc819` (piece 2). The pivot's order (1): "THE LINK's typed member
and w5-emit-typed-call". C, `out/u2.md` 2026-12-12: 5:14 AM ET ("1d with piece 2's frame edits: yes"); 5:35 AM ET ("Gating
the typed-call side on the same 'init is a fn literal' fact is right; name it in U2"; "until it lands, compile checks and
pins are the right measure; say so in each receipt").

Written (unbuilt; no probe pair, no link — out/all.md 3:56 and 5:14 AM ET):

- The gate (`src/vs/analyzer.vs`): `ty-fn-init-names`, noted per def in `vs-def-core` (`ty-fn-init-note!`, beside
  `def-init-fn`, by the same `fn-form?` of the init); `ty-typed-sigs` answers `[]` for a def not in it. A `(fn …)` init
  analyzes to an `'NFN '` node, the fact `def-module-for` and boot.vs's arm (1b) (`def_fn_name`) frame by, so the
  callee's instances and the caller's typed-calls read one fact. `jit_wasm.vs` `w5-typed-def-set!` throws, named, for a
  def whose init is not a fn literal and has signatures anyway.
- The uni frame names its def (`src/vs/jit/runtime_abi.vs` `wuni-module-for`): `w5-typed-def-set!` from 'WBUF' slot 49.
  Found while writing 1d, by reading boot.vs 655-720: under `link`, `session` and `pair` a fn def's first frame is arm
  (1b), the uni frame over the def's fn, which does not pass through `def-module-for` (arm (3), reached when (1b) gaps).
  Piece 2 named the def only in `def-module-for`, so on that path the def had no instances. Arm (1b) stamps slot 49 with
  the def's nameId (`def_fn_name`), as `def-module-for` does; a root's frame (arm (1)) has none, so the def is cleared.
  `w5-typed-def` now holds `[fn qn sigs]` for every fn def a frame frames, `sigs` possibly `[]`; `w5-typed-caller` reads
  its name for the def's own fn.
- THE TYPED CALL (`src/vs/jit_wasm.vs`, `runtime_abi.vs` `wext-module-for` / `wext-frame-open-x`), the boxed context in
  the wext fn frame:
  - `w5-typed-call-sigs`: a pre-scan of the def's own fn's body — every signature of every named callee's instances,
    without duplicates (`w5-typed-call-scan`); none for any other fn, none past eight.
  - `typed-call-fit`: of those, the ones whose typed-call functypes (n + 6 B) fit the frame's one-byte type section
    beside its table (`functypes-size`: 91 B, plus the instances'). `type-section-many` answers `:overflow` past 127 B
    after writing the section id, and no caller reads it; a signature past the fit is not imported, and its calls take
    `u.d<n>`.
  - `wext-frame-open-x` takes `cs`: one import `u.t:<sig>` each after the hold legs (`w5-typed-call-field`, the compact
    form), its functype after the instances' (`typed-call-functypes`); `$entry`, the self call, the export, the row's
    entries and the instances all move by their count.
  - `w5-typed-calls` (`w5-typed-calls-set!`, `w5-typed-calls-of`, `w5-typed-call-fi`): the frame table, `[mb fi0 sigs
    caller]`, set before the body is walked and cleared after it, read by the frame's identity.
  - `w5-typed-site` / `w5-emit-typed-call`, in the wext named-call arm ahead of the argument literal: the arguments raw at
    the signature's valtypes (`w5-emit-rung` for a long / double param, `w6-emit-host-operand` for an any one), the name
    leaf, `call u.t:<sig>`; the payload parked (`w5-sc-raw-park` of its valtype, which the wext fn frame always declares);
    tag 1 the handle (`i64.reinterpret_f64` for a double, `i32.wrap_i64`), tag 0 `w5-emit-box-local`; an any result the
    handle; the site noted (`w5-typed-call-note!`).
- `docs/type-system/U2-unboxing.md`: §2.2 (c) which def a frame frames, and the fn-literal gate (C 5:35); §2.2 (d) 1d as
  written; §4 row TS-U2.15.
- `test/xfail/type-system/u2/u2_typed_call_test.vs` (TS-U2.15): the import's field, the call functype, the fit, the frame
  table.

What 1d does not do, named in U2 §2.2 (d): the wext frame is not a rung frame — `w5-rung-mt` answers -1 outside one, and
only the uni frame sets the rung key (`-wuni-param-env-build`, `w5-rung-env`) — so a long or double param matches no
argument there, and only an all-`any`-param signature can be called typed from wext. The rung context (tag 0 continuing
raw) is the uni frame's, whose named calls (`w5-emit-uni-call`, and `backend.vs`'s DSL twin) keep `u.d<n>`.

Checks (the commit `32e7e4ddf` was pushed before they finished, to bank the work; this section is the next commit's):
- `timeout 1800 scripts/corpus-emit -j 1 --out <scratch>/ce-1d analyzer.vs jit_wasm.vs jit/runtime_abi.vs`, alone,
  5:56:30–6:05:01 AM ET, the shipped pair `valuescript.wasm` sha 95a011effe3a3f6b. Judged from each file's forms table —
  every form that is not a `declare` reported, 0 trips:
  - `analyzer.vs` 1691/1763 (301 s): the 72 unreported are 72 `declare`s (one new, `ty-fn-init-note!`); 0 trips.
    `ty-fn-init-names` 362 B, `ty-fn-init-note!` 548 B, `vs-def-core` 3684 B, `ty-typed-sigs` 2728 B.
  - `jit_wasm.vs` 1414/1473 (196 s): 59 `declare`s (one new, `w5-typed-site w5-emit-typed-call`); 0 trips. Against
    piece 2's 1401/1459, +13 reported: `w5-typed-caller` 590 B, `w5-typed-letter` 537, `w5-typed-call-field` 1036,
    `w5-typed-sig-in?` 608, `w5-typed-call-scan` 1815, `w5-typed-call-sigs` 808, `w5-typed-calls` 355,
    `w5-typed-calls-set!` 692, `w5-typed-calls-of` 579, `w5-typed-call-fi` 1108, `w5-typed-park` 1141, `w5-typed-site`
    1137, `w5-emit-typed-call` 2263; `w5-typed-def-set!` 2493 B (edited).
  - `jit/runtime_abi.vs` 190/195 (13 s): 5 `declare`s; 0 trips. +3: `typed-call-functypes` 1284 B, `functypes-size`
    664, `typed-call-fit` 843; edited `wext-frame-open-x` 3321 B, `wext-module-for` 5585, `wuni-module-for` 997.
  - The tool's DIED verdict on each file is its known `declare` defect, not a form of this commit.
- The pin's red, on the shipped pair: `VS_TEST_DIR=test/xfail/type-system/u2 timeout 300 bin/vs test -v u2_typed_call`,
  alone, 6:05:17–6:05:50 AM ET: `WALLED(run: form 98 vs.jit-wasm/w5-typed-call-field)`, "unresolved callees: 46 in 1
  file(s)", `VS-TEST: files=1 pass=0 fail=0 walled=1` — 1d's functions, none in the pair. It stays in `test/xfail/`
  until a pair carries them.
- Piece 3's pin, `timeout 300 bin/vs test -v u2_record_lines` (test/vs), alone, 6:05:50–6:08:34 AM ET: `PASS
  vs/u2_record_lines_test.vs (8 passed, 0 failed)`, `VS-TEST: files=1 pass=1 fail=0 walled=0`. The code it pins is grok's
  `c0b8053e6` (an ancestor of `4fef9dc4a`): boot.vs's session arms the typed rows before each form's stage 2 and prints
  them as X rows; records.vs splits them (`typed-row-entry`), writes them into the named record after its inline lines,
  reads them back (`typed-lines`) and names typed-call callees in the record's deps (`typed-call-callees`). The test is
  green on its first run: it pins that code, it moves nothing; my 5:32 AM ET check-in's "nothing arms w5-typed-rows" was
  wrong and is corrected in the mailbox (6:08 AM ET).

The measure (C, `out/u2.md` 5:35 AM ET): until unit 1's writer of `ty-env` lands, `ty-typed-sigs` answers `[]` for every
def, so nothing here runs; these compile checks and the pins are the measure.
