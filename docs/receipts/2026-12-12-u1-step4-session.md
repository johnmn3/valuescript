# U1 step 4 — the inference, checked in the dev-image session (2026-12-12, ET)

What: step 4 of docs/type-system/U1-types-as-facts.md (§2.3, §2.7) — the HM engine with qualified predicates in
src/vs/analyzer.vs ("Step 4: the inference"), and the ty-env writer ty-infer-root! / ty-install! / ty-close! that
fills ty-summary and ty-slot-types. Also: ty-anode-shape prints a single-arity fn's params and body; the prelude has
vs.core/char-count (what count compiles to in a user ns); the Why printer escapes string fields.

How measured: the resident dev-image session (vs-embed --exec-load abi, valuescript-dev.wasm, `session exec lazy`),
the TYPE FACTS section loaded as plain session code, each u1 test file run with a scratch deftest/is stand-in
(clojure.test's report-pass! does not resolve on the session route, the known RUN-TRIP), results spit to a file.

| file | assertions passing | failing |
|---|---|---|
| u1_infer_test | 33 | 0 |
| u1_any_reasons_test | 36 | 0 |
| u1_type_table_test | 96 | 0 |
| u1_facts_only_test | 14 | 0 |
| u1_env_contract_test | 5 | 0 |

Instrument fixes in this change, claims unchanged:
- u1_infer_test's `result` reads the arity's result out of the scheme ty-of-src answers (the 10:50 PM ET 2026-12-11 ruling).
- u1_facts_only_test's `analyzed` re-threads the ns context at each ns form, as stage 2 does (boot.vs parse-ns-form).
  Before it, every def analyzed as user/…, so (ty-summary "t-on/a") could not hold.

Before the fixes: infer 32/33 (use-cnt compared the scheme to ":long"), facts_only 13/14 (t-on/a).

UNVERIFIED: the session compiles this code unmarked, not under the namespace's {:vs/lang true}; the probe pair
(the real image build and the xfail run on it) has not run. u1_pass_trace_test was not run in the session
(pass-trace-arm! is outside the loaded section). Steps 5-6 (boot.vs hooks, the types verb) are not started.
