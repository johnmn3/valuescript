# Flat values in ValueScript — the verdict (2026-11-16, 7:40 PM ET)

**BLOCKED. Flat values do not work in VS through the vendored Eve: no program can load the Eve namespaces they live in.
The boundary is one line wide — VS's shipped compiler expands no user macro.** None of the five behaviours asked for
(construct outside an atom, deref delivering the flat form, swap! round-trip, freeze/thaw, equality against the plain
form) could be reached, so none is validated and none is refuted.

Provenance of every line below: tree lane-m/vs-flat-validation @ 6eac836f1 = release/vs 1138a72d3 + this lane's docs
(no compiler, record or launcher change); eve/ = atom.broker fcfe141f15d8, materialized by `python3 scripts/vendor.py`,
VERIFY PASS blob for blob (1,212 files), twice; wasmtime 45.0.1 (/usr/local/bin/wasmtime), python3 /usr/local/bin/python3;
the shipped CLI `bin/vs run`, each probe in its own fresh directory. Programs: probes/.

## The boundary, by program

| probe | result |
|---|---|
| `user_macro.vs` — ns, a three-token defmacro, one call | `X 2 … macroexpand: the macro pm.main/twice is not loaded — a user macro expands only through its own fn, loaded into the running compiler (THE SESSION; the CLI's session compile); this compile loaded none`, rc 75, 5 s |
| `require_eve_host.vs` | the same refusal at `eve.host/defcore`, rc 75, 8 s |
| `require_eve_deftype.vs` | the same refusal at `java.lang.Double/def-nan` — VS's OWN src/java/lang/Double.vs:23, reached before any Eve macro — rc 75, 116 s |
| `require_eve_flat_chunk.vs` | the same, `java.lang.Double/def-nan`, rc 75, 75 s |

Eve says the same of this seat in its own hosts.edn (the :vs row's comment, at the pin): "eve/deftype's expansion waits
on a builder carrying EM4's held half".

## Why this is not fixable at the vendoring surface

The refusal is the compiler's, for any user macro, with or without Eve (`user_macro.vs` names no Eve). The vendoring
delivers Eve correctly — the pin, verified. What is missing is under it: a compile that loads a macro's fn. On
release/vs that compile does not exist for the CLI: the launcher has no session-image switch
(`grep -c VS_CLI_SESSION_IMAGE scripts/vs-wasm-leg` = 0; the change is lane-m/vs-session-macros 698bc7541, not landed).
Fixing it is loader / toolchain work — the separate mission, by the operator's ruling.

## The blockers, in the order a program meets them

1. **No user macro expands on release/vs** (above). First wall; everything else is behind it.
2. **The session compile is not on release/vs** — 698bc7541 (lane-m/vs-session-macros) plus a `:redef` dev image.
3. **Rest-args macro publication** — fixed on claude/awesome-sagan-ri6xi7 (5b8f41cd source, 1cbe0ac7 record); NOT on
   release/vs (`grep -c "THE REST ARM" src/vs/kernel/wasm/program_runtime.vs` = 0). Repro: that branch's
   test-xfail/session-macros/rest_arg_macro.vs. Measured there, at 5815b56d + 698bc754; release/vs's compiler and
   records are unchanged since (`git diff --name-only 5815b56d 1138a72d3 -- records src term` = 0 files).
4. **`cons` in a loaded macro body spins** — open; repro test-xfail/session-macros/cons_in_macro_body.vs on that
   branch, same provenance as 3. eve.host's macros are built from `cons`; at the pin eve.host is byte-identical to the
   file measured (sha256 1d2f1ebf277c).

Not re-derived at this pin (they need the session compile, which the base lacks): 3 and 4.

## What lies past the macro wall — measured here, no Eve involved

Eve's flat handles are written for the JVM and ClojureScript; eve/src/eve/flat/chunk.cljc has no arm for VS (its text
at the pin is byte-identical to the copy read earlier, sha256 68b2ff60a11f), and VS reads .cljc with :clj features.
What that arm asks of the host, on the shipped CLI at this tree:

| probe | result |
|---|---|
| `definterface.vs` (chunk.cljc's writer, IBuf) | `Unable to resolve symbol: definterface`, rc 75 |
| `proxy_apersistentmap.vs` (the map / set / record handles) | `Unable to resolve symbol: proxy`, rc 75 |
| `deftype_collection_interfaces.vs` (the vector / list handles) | `count`, `seq`, `reduce`, `conj` throw; `get` nil; `=` false both ways; hash differs; `nth` and `(.count v)` answer — Eve's :vs row: "VS's core never reaches a deftype's interfaces" |

So once macros expand, `eve.flat.chunk` is the next boundary, and it IS at the vendoring surface: Eve's adapters give
bb, glojure and jank their own arms in that file, and VS has none. Not measured: whether chunk compiles at all on VS
past those three, and eve.flat.freeze / eve.atom at the pin (both differ from the retired copy).

## Corrections banked

- My earlier "verdict" (claude/awesome-sagan-ri6xi7, test-xfail/flat-on-vs) was measured over the retired vendor/eve
  at e31a0798 and a hand-edited scratch copy of it. Discriminator: wrong Eve copy and pin. Withdrawn as a verdict; its
  VS-only probes are re-run above at this pin and stand.
- "The resolve cannot run on this seat" (6:40 PM ET): true as measured, and closed — the machinery's transport is
  another seat's `dynamic_credentials` helper; a git-backed stand-in (seat/dynamic_credentials.py) supplies it, and the
  driver's own verification passes.
