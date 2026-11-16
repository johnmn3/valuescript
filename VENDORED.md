# Vendored trees on vs-cohost

vs-cohost carries its dependencies in-tree (no git deps for these paths). Paths follow atom.broker's layout, so the
TeaVM/cohost scripts find them as `$REPO/multi-bodied` and `$REPO/eve`.

| Path | Source repo | Branch | Commit | Our patches on top |
|---|---|---|---|---|
| `multi-bodied/`, `docs/clojure-runtime/` | johnmn3/atom.broker | lane-m/teavm-u-repl-j6-pin25 | b4ff5be0a4d4dc9b3566750e55ebd3311d6dddf3 | (vs-cohost commits after the import) |
| `multi-bodied/route2-teavm/vendor/cohost/` (= `src/cohost`; COHOST-PIN) | johnmn3/cohost.cljc | main | 60c6c3a60ad87ca0738d21e247ad584d138e414a | `cohost/io.cljc`: Frame/TBox host split — a TeaVM AOT pushes the with-out-str `*out*` frame with `Var/pushThreadBindings` and reads the print-flag bindings with `Var/getThreadBindings` (public API, Frame opaque) instead of 0e8f556's hidden-class accessors to Var internals; a JVM keeps the direct path (COHOST-SURGICAL) |
| `eve/` (= repo root) | johnmn3/atom.broker | release/eve-0.9.3.2 | 420fbad0664c6666a5a4f9485f0c7330e2a81d77 | 1. TeaVM wasm-gc host seat (7 `adapters/*/teavm` + hosts.edn `:teavm`), replayed from c19cff0a4d4a, which the release removed in f0693941e; 2. TeavmHeap i32 ops by bit pattern (unsigned CAS), pin22's fix; 3. hosts.edn `:teavm` + `apps/network-atoms/src` and `adapters/crypto/portable/src` (0.9.3.2 moved `eve.net.*` there, as `:jvm`) |

Chosen 2026-11-16 by content and commit date. Candidates not taken:
- cohost.cljc release/cohost-on-eve-0932 at 25001c3833164b725bc89d76f8cc4dc23e57d961: older side line (2026-11-14).
- SeniorCareMarket/eve main at 4a921298168080c2af9f57fcfcdee2db570dec4c: 0.9.3.1 (2026-11-09).
