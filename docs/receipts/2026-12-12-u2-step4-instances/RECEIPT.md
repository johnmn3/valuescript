# U2 step 4, piece 2 · THE INSTANCES in the frame builders (2026-12-12, ET)

Unit 7 carrying unit 2's lane (ts/mailbox `out/u7.md` 4:30 AM ET), on ts/unit-2 after `e11f84dcf`. The pivot's order
(2): "the instances in def-module-for (the five frame builders) with their backend.vs twins". C, `out/u2.md` 5:14 AM ET:
"1d with piece 2's frame edits: yes" — 1d (w5-emit-typed-call) is the next commit, not this one.

Written (unbuilt; no probe pair, no link — out/all.md 3:56 and 5:14 AM ET):

- `src/vs/jit_wasm.vs`
  - `w5-typed-def` / `w5-typed-def-set!` / `w5-typed-def-sigs` / `w5-typed-def-qn`: the def `def-module-for` frames,
    `[fn qn sigs]`, read by the frame builders by the fn's identity, so a root or a fn framed after the def never reads
    its signatures. More than two signatures, or one whose param count is not the fn's, or more than eight params, is
    thrown, named — a caller's typed-call of a dropped instance would be refused at the link (exit 84).
  - `w5-emit-box-local` split: `w5-emit-box-local-raw` is the box itself; `w5-emit-box-local` is it under the
    `^:unboxed` refusal, as before.
  - `w5-emit-typed-instance`: an instance's code entry, the BOXING ADAPTER — `i32.const 1`, each param boxed at its
    valtype (`w5-emit-box-local-raw`, a long 0xF2, a double 0xF3; an any param as it is), `call $entry`, the handle
    widened to the result's valtype (`i64.extend_i32_u`, then `f64.reinterpret_i64` for a double; an any result as it
    is). No locals.
- `src/vs/jit/runtime_abi.vs`, THE INSTANCES: `typed-vt`, `typed-functypes`, `typed-ft-size`, `typed-ft!`, `typed-fidx`,
  `typed-export-section`, `typed-bodies` — one set of writers every frame uses: the functypes after the frame's type
  table, the functions after its own (the row's four entries too), the exports `fn$t<k>` after its own, the bodies
  after its own with the code section's count byte and size re-patched, each instance noted as the record's typed row
  (`w5-typed-note!`).
  - wext: `wext-frame-open-x` takes `ts`; `invoke-func-section` / `invoke-export-section` take `ts` (the old export
    body is `invoke-export-section-own`); `wext-module-for` writes the bodies after `invoke-bodies`.
  - wxc: the same, in `wxc-module-for`.
  - uni, bytes: `wuni-type-section-t` (the old `wuni-type-section` is it with `[]`); `wuni-module-for-bytes` writes
    the types, functions, export and bodies.
  - `def-module-for`: sets the def (`w5-typed-def-set!`, nil for an init that is not a fn literal); a multi-arity def
    with signatures traps, named (`emit-gap`: `ty-typed-sigs` answers none for one, so it is a defect); wretclo's
    admission refuses a def with signatures (it imports no boxer), which then takes the uni frame.
- `src/vs/wasm/backend.vs` `uni-module`: a trailing `(wasm/typed sigs)` part when the def has signatures.
  `src/vs/wasm/encode.vs` `write-uni-module!`: takes the part off the module and writes it with the same writers.
- `docs/type-system/U2-unboxing.md` §2.2 (c): the instances as written, the boxing adapter; §4 row TS-U2.14.
- `test/xfail/type-system/u2/u2_instances_test.vs` (TS-U2.14): the writers' bytes — the functypes, the function
  section, the export section (without and with the row's entries), each instance body (any, long, double).

A module with no signature is the bytes it was: every writer takes `[]` to its old path (`typed-functypes base []` is
`base`; `typed-fidx own _ []` is `own`; `typed-bodies … []` writes nothing; `invoke-export-section … []` is the old body).

Checks:
- `timeout 1500 scripts/corpus-emit -j 1 --out <scratch>/ce-p2 jit_wasm.vs jit/runtime_abi.vs wasm/backend.vs
  wasm/encode.vs`, alone, 5:39:41–5:44:18 AM ET, the shipped pair `valuescript.wasm` sha 95a011effe3a3f6b. Judged
  from each file's forms table — every form that is not a `declare` reported, 0 trips:
  - `jit_wasm.vs` 1401/1459 forms (169 s): the 58 unreported are 58 `declare`s; 0 trips. At `4fef9dc4a`: 1395/1453,
    58 unreported — the +6 are this commit's six forms, each reported (`w5-typed-def` 355 B, `w5-typed-def-set!`
    2137 B, `w5-typed-def-sigs` 574 B, `w5-typed-def-qn` 526 B, `w5-emit-box-local-raw` 902 B,
    `w5-emit-typed-instance` 1354 B).
  - `jit/runtime_abi.vs` 187/192 (11 s): the 5 unreported are 5 `declare`s (one new, `invoke-export-section-own`);
    0 trips. `def-module-for` 4479 B, `wext-module-for` 4733 B, `wxc-module-for` 6629 B, `wuni-module-for-bytes`
    21235 B, the seven writers 537–1668 B.
  - `wasm/backend.vs` 301/319 (65 s): 18 `declare`s; 0 trips; `uni-module` 23573 B.
  - `wasm/encode.vs` 171/175 (32 s): 4 `declare`s; 0 trips; `write-uni-module!` 6856 B.
  - The tool's DIED verdict on each file is its known `declare` defect (C, earlier rounds), not a form of this commit.
- The test's red, on the shipped pair: `VS_TEST_DIR=test/xfail/type-system/u2 timeout 300 bin/vs test -v
  u2_instances`, alone, 5:44:44–5:45:16 AM ET: `WALLED(run: form 105 vs.jit.runtime-abi/typed-functypes)`, `VS-TEST:
  files=1 pass=0 fail=0 walled=1`, "unresolved callees: 22 in 1 file(s)". `timeout 120 bin/vs compile
  test/xfail/type-system/u2/u2_instances_test.vs -o <scratch>/inst.wasm` lists the 22: `typed-functypes` 6,
  `typed-ft-size` 4, `typed-ft!` 1, `typed-fidx` 6, `typed-export-section` 2, `w5-emit-typed-instance` 3 — this
  commit's writers, none in the pair. Green needs a pair carrying them; the file stays in `test/xfail/` until one
  does.

The measure (C, `out/u2.md` 5:35 AM ET): until unit 1's writer of `ty-env` lands, these compile checks and the pins
are the measure; nothing here has run.

Not verified:
- Nothing executes these writers on a shipped build: `ty-env` has no writer, so `ty-typed-sigs` answers `[]` for every
  def and every frame takes its old path. The test pins the writers' bytes; a module with instances has not been
  assembled or validated by wasmtime.
- The DSL route and the byte route write the instances through the same writers, so their bytes agree by
  construction; no DSL-vs-bytes parity run was made on a def with signatures.
- wretclo's refusal sends a def with signatures to the uni frame on the reading that the uni frame's
  `w5-body-has-valuefn` takes a returned fn; not run.
