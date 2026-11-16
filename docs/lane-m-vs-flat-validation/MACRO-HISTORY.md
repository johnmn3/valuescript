# Why release/vs expands no user macro — the history, and the fixes that never landed (searched 2026-11-16, 9:30 PM ET)

## It is a regression, and it has a date

- Through late October, user macros worked: the analyzer INTERPRETED a macro's body (THE MACRO EVALUATOR, `mx-eval`).
  VS's own conformance test for it is test/vs/pkt_d2_defmacro_test.vs (UP1 packet D2: templates, rest args, `cons` in a
  body). MEASURED today on release/vs 1138a72d3, `bin/vs test pkt_d2_defmacro_test.vs`, fresh dir, wasmtime 45.0.1:
  `WALLED (compile rc 75: … the macro pkt-d2-defmacro-test/d2-add is not loaded …)`, `VS-TEST: files=1 pass=0 fail=0 walled=1`.
- 2026-10-31: the evaluator was deleted — atom.broker 533cb64da, "U2.5 step 3 THE DELETION … grep -c mx-eval analyzer.vs
  81 -> 0" (branch claude/mm-a3-u2.5-deletion), under directive D3-35 (model migration, "G3, ONE COMPILER").
  On release/vs today: `grep -c mx-eval src/vs/analyzer.vs` = 0.
- The replacement expands a macro by LOADING its fn into the running compiler (THE SESSION). The directive that approved
  the route stated its precondition (D3-37, 2026-10-31 13:19 ET, model-migration-act3-COORDINATOR.md): "mx-eval is
  deleted once the CLI verbs move onto the C embedder (U2.4) and boot.vs loads defmacros per form."
- The CLI verbs never moved. On release/vs the session compile is an opt-in (`VS_CLI_HOST=embed VS_CLI_COMPILE=session`,
  scripts/vs-wasm-leg:2033), it runs in the shipped `:direct` pair where a loaded macro's call traps, and the `:redef`
  image it needs is not shipped. So the default `vs run / compile / test` has had no macro expansion since that landing.

Why the suite still looks green: `deftest`, `is`, `when`, `->` and the rest are BUILT-IN macros compiled into the
builder (macros.vs). Only a program's own `defmacro` — and any library's — goes through the deleted path. 17 test files
under test/ and test-xfail/ define a macro.

## The fixes found — none is in release/vs

| when (ET) | where | what it fixed | in release/vs 1138a72d3? |
|---|---|---|---|
| 11-06/07 | atom.broker claude/brave-davinci-qpb4s4 (VS-on-cohost) | java.lang.Double/Float NaN without the `def-nan` macro; the session compile reads its own stage rows; `VS_JAVA_QUOTED=0`; 16 VS files | NO — Double.vs still has `(def-nan)` |
| 11-08/09 | atom.broker coord/cohost-vs-session-fix (8ead6b87b, 197e2c6e7) | "session compile works; break = dump-name contract": compile_session finds the newest d*.rec; session modules renumbered before the program link | NO — 0 matches in vs-wasm-leg |
| 11-14 | atom.broker lane-m/cohost-vs-standing (3a7ffe5f2, e0557d8a5) | bisected the `(defcore)` trap in eve.host; named the macro-var call defect; workaround: a prelude without eve.host | not a landing; findings only |
| 11-16 | valuescript lane-m/vs-session-macros 698bc7541 | the launcher's session compile uses the per-record loader (`--exec-load abi`) and a `:redef` image (`VS_CLI_SESSION_IMAGE`) | NO |
| 11-16 | valuescript claude/awesome-sagan-ri6xi7 5b8f41cd1 + 1cbe0ac7 | rest-args macros: the loader joins a split defn's rest arm into the name's arms | NO |
| 11-16 | valuescript claude/pensive-einstein-3n121g 85cfc483d | collates the 11-06/07 brave-davinci fixes onto valuescript ("never merged"; "Not landed yet") | NO |

Also found, the same wall re-measured by another session today: valuescript claude/nice-keller-r7n2fz 96fcce1c4 —
"both compile routes fail (plain: java.lang.Double/def-nan macro not loaded; session on the C em…".

## Why it keeps coming back

Each fix lives on its own branch and none was landed, so every new session starts from release/vs, meets the wall,
and fixes one layer of it again. And every one of them repairs the opt-in session route; none makes it what
`vs run` does by default — D3-37's precondition is still open.

Not searched: atom.broker has 2,597 branch heads; I read the ones whose names say macro / session / u2.4 / u2.5 /
cohost-vs / brave-davinci (about 30). Commit search over the rest was not run.
