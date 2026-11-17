# ONBOARDING + IMPL PLAN — user macros in ValueScript, once and for all

Written 2026-11-17 ~12:55 AM ET by the race-nk lane (johnmn3/valuescript branch `1brc-race-nice-keller`), from
measurements made on this box tonight. Every claim below carries its provenance; re-derive each at your pin before
designing on it (CLAUDE.md "Phantom defects").

## The goal

A program or library that defines and uses its own macros (`defmacro`, and macro-defining macros such as eve's
`eve.host/defcore` and `eve-deftype`) compiles and runs with the ordinary `vs compile` / `vs run`, with no
environment knobs and no hand-linked image. Acceptance is concrete:

1. `s1.vs` — `(def a (atom 1))`, `(def q (quot 7 2))`, a `defmacro` used by a `def`, a `defn`, `(def k (f 2))` —
   compiles with plain `bin/vs compile` and prints `S1 1 3 5 3`.
2. eve's flat probe `flat1.vs` (`(:require [eve.flat.chunk :as fc])`, 407 string keys → `[min sum max count]`,
   `fc/pack`, `count` / `get` / seq walk, `(= flat persistent)` → true) compiles and runs.
3. eve's own VS row flips: `test/eve/flat/host_suite.cljc:180` in atom.broker `release/eve-0.9.3.2` today reads
   `{:vs "Wave 3 (plan §4): ValueScript does not expand eve-deftype at this pin"}`; eve's `bb test:vs` passes with
   the flat suites included.
4. No regression: the shipped pair's land SPEED-GATE passes; the language's own `vs test` suites that touched the
   compile route stay green.

Probe sources are banked on valuescript `1brc-race-nice-keller` at `specs/fold-fix/race-nk/eve/`
(`s1.vs`, `flat1.vs`, `lk1.vs`); the lane log `specs/fold-fix/race-nk/LOG.md` (entries 2026-11-16 ~6:10 PM ET
onward) holds the runs.

## What is measured (2026-11-16/17, R4 pair: builder e818d4d4, core 49fd72fe, kernel 533eb891; eve 86bf95cb8)

- **Plain compile** cannot expand a user macro at all: `X … macroexpand: the macro s1/twice is not loaded — a user
  macro expands only through its own fn, loaded into the running compiler (THE SESSION; the CLI's session compile);
  this compile loaded none` (rc 75). The first eve spike also stopped here on `java.lang.Double/def-nan`.
- **The session compile on the shipped `:direct` builder** (`VS_CLI_HOST=embed VS_CLI_COMPILE=session`) loads macros
  but every VALUE def throws: `s1.vs` → `E … vs.core/rt-var-of`, `atom`, `vs.core/num-quot` (a by-name call the
  builder's dispatcher has no arm for: core lib members are left out of the builder per `toolchain/core-set.tsv`, and
  runtime functions called by name are not dispatcher arms although the symtab has kind-3 rows for them, e.g.
  rt-var-of f4635). RECONCILED identical on pair 13 (b35b5bb0): pre-existing, not the 1BRC pairs'.
- **The same session in THE DEV IMAGE** — the `:redef` link of the landing's records, as `docs/procedure.md` §1
  steps 1–2 prescribe (`BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 vs/toolchain/byform-link <work> <stream>`, ~6 min;
  then `VALUESCRIPT_PATH=<work>/byform.wasm`): `s1.vs` compiles in 4 s and runs `S1 1 3 5 3`. Routing needed a
  workaround: with the dev image as `$ARTIFACT`, `core_usable` is false (the core manifest names the shipped builder),
  so a small file took the in-process compile (no session); `VS_COMPILE_WINDOW_BYTES=1` forces the windowed route
  that enters `compile_session`.
- **eve's prelude in the dev-image session** (`flat1.vs`, 720 KB prelude, 69 namespaces, 1,633 top-level forms):
  746 forms load (the shipped builder trapped at 744), 4 E rows `vs.core/cons-cell` (a name in neither the builder's
  nor the core's `.names`), then the image's `unreachable` trap while compiling form 749 — `eve.host/lock-slot`
  (`adapters/core/vs/src/eve/host.vs:67`) — which compiles ALONE in 4 s (session) and 41 s (plain). State-dependent,
  undiagnosed. The old per-compile closure-table cap (`die 122`) is NOT it: the chained closure table is already in
  this line's `boot.vs` (only its comment remains).
- **The member core** — what code running inside the compiler image can call — is tabled in
  `docs/compiler-members.md` (measured 2026-10-05 on builder 16a239cd): `rest cons concat into mapv map apply empty?
  subvec seq?`, `assoc zipmap symbol namespace keyword? string? quot integer? NaN? gensym`, any `try` / `ex-info`
  TRIP; `number?`, `swap!`, `conj` onto a list CRASH. A macro body is exactly this kind of code. The table has not
  been re-measured on the dev image.

## Prior art — read before designing (none of it is the whole fix)

- valuescript `claude/pensive-einstein-3n121g`: 85cfc483d collates the VS-on-cohost lane's never-merged VS fixes
  (atom.broker `claude/brave-davinci-qpb4s4`, 2026-11-06/07): Double/Float preludes without the `def-nan` macro;
  vs.repl.eval / session / vocab (one registry, session defs in the program's ns table, `(var x)` / def rows answering
  the program's Var, find-ns / intern / ns-publics / all-ns, refer of core names); vs-wasm-leg `VS_JAVA_QUOTED=0` (a
  prelude whose quoted class names composed ~50 java.* namespaces) and the session compile reading its own stage
  rows; analyzer / core / ir / jit_wasm / backend fixes; kernel boot.vs + alloc.vs. 65db26d8e lands a pair with them
  (builder 6b17a632, kernel 3e0c1ae9). Also on that branch: the cohost sister binding (`src/cohost/bodies_client.vs`)
  — an ESCALATION of unshimmed JAVA INTEROP to the TeaVM `:clj` body, inert until the bodies port lands. It is not a
  macro mechanism, though the sister's `cohost.boot/eval-str` (Tier-B form eval) is a conceivable fallback expander.
- atom.broker kernel commits 1d07f6e12 (D9-58 option (a): a session value def's record publishes itself) and
  abc71a5fd (D9-48 (a), WIP: session multi-arity arms) — the same problem family, 2026-11-03.
- atom.broker `claude/upbeat-fermi-4xc6x4`: "7a-R quoted-constant fault narrowed to compiler-image quoted lists",
  "quote-as-text type confusion, not reclaim" — compiler-image constant handling; read if a macro's quoted output
  misbehaves.
- The teavm-driver handoff (atom.broker `lane-m/coord-mailbox`, `teavm-driver/`) for the `:clj` sister context;
  Lane O (`lane-o/vs-shell-parity`) for REPL / session routing.
- `docs/procedure.md` §1 (THE FAST LOOP, the dev image), `docs/dynamic-link-abi.md` (§3–§4 the ABI load; §10a the
  session value-def publication history), `toolchain/fast-loop`, `toolchain/member-check`.
- valuescript `claude/nice-keller-r7n2fz` e8cfd5ee2: `VS_SESSION_KEEP=1` keeps a failed session compile's scratch dir
  (rows, embedder stderr, p.rec) — the stock path deletes the evidence.

## The plan (stages; each ends in a measured done-bar and a bank)

**S0 — re-derive at your pin (no fix before this).** Build the C embedder (`term/hosts/c/build`), link the dev image
from your landing's records, and run: `s1.vs` plain / shipped-session / dev-image-session; `lk1.vs`; `flat1.vs` with
eve materialized at the release tip (vendoring: `deps.edn` eve/eve + cohost/cohost; `scripts/vs-wasm-leg`
`eve_vs_roots` reads `eve/hosts.edn` `:vs`). Re-measure `docs/compiler-members.md`'s table on the dev image
(`toolchain/member-check`). Bank the table and every row's provenance. Expected: most of the table flips to
"works" in the dev image; the residue is the work.

**S1 — choose the macro-execution image, write it down.** Two candidates: (a) ship THE DEV IMAGE as a landed
artifact (built at every landing by the same records; e.g. `valuescript-dev.wasm` + its symtab beside the pair) and
run every macro-bearing compile's session in it; (b) make the shipped builder's own member core complete (every core
function a macro may call kept in the template, `core-set.tsv`, with its dispatcher arm). Measure both prices
(landing time per `toolchain/prices.tsv`, artifact size, speed gate) before choosing; (a) reuses what already works
(s1 passes today) and leaves the shipped pair untouched.

**S2 — close the residue in the chosen image, at the producer.** Each failing member-table row and each E row
(starting with `vs.core/cons-cell`: find which lowering emits a by-name call to a function no image row serves, and
fix the emitter or give the function its row) is a unit with its own probe. No stubs, no shims — rule 26, no
out-of-band stand-ins.

**S3 — the form-749 trap.** Reproduce with `VS_SESSION_KEEP=1`; bisect by prelude length (the same prelude cut at
N forms) to find the resource or state that runs out; fix it at its source.

**S4 — routing, no knobs.** `vs compile` / `vs run` take the macro route automatically when the composed source
defines or calls a user macro (or always, if S1 measures it cheap): the leg finds the macro image, `core_usable`
understands it, and the `VALUESCRIPT_PATH` / `VS_COMPILE_WINDOW_BYTES=1` workarounds disappear. The session's dump
links into an ordinary standalone module exactly as today.

**S5 — acceptance (the four items under The goal) + eve's host suite.** File the eve-side change (the `:vs` row in
`host_suite.cljc`, any `:vs` reader branches eve then needs) on an atom.broker branch off `release/eve-0.9.3.2`,
never on the release branch itself.

## Rules (bind this lane)

- `CLAUDE.md` (atom.broker root) and `vs/CLAUDE.md` are the conduct authority; `vs/docs/procedure.md` is the only
  build procedure; prices only from `vs/toolchain/prices.tsv`.
- Product code is `.vs` or WAT; tooling is bash or Python; write no JavaScript.
- Read the plan docs yourself; do not fan out agents to re-map the campaign (rule 21). Measure, then speak (rule 8):
  every claim tagged verified-here / per-source / unknown.
- One build per unit with its change list frozen first (rule 22). Long jobs run harness-tracked in the background with
  one log; nothing detached. Commit and push per unit; a unit is banked when its commit is pushed.
- Defects are measurements: re-derive TREE / TOOLS / FRESHNESS / RECONCILE first; every report carries its provenance
  line (tree, tool versions, fresh-repro result).
- Bugs are the work (rule 25): a measured defect is fixed at its producer, not relayed.
- All times America/New_York.
- Branches: develop on your own branch in johnmn3/valuescript (VS) and atom.broker (eve); never push to `release/vs`,
  `release/eve-0.9.3.2`, `1brc` or main without the operator's word.
- Report landings, numbers first: the acceptance items' pass/fail, then what moved.
