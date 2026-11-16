# Vendored dependencies

Eve and cohost are vendored through cohost's vendoring (cohost.cljc `tools/vendoring.py` over the re-vendor driver
`tools/revendor.py`). `deps.edn` is the only place a pin is written.

| Vendored root | Declared as | Source | What VS carries on top |
|---|---|---|---|
| `eve/` | `eve/eve` | johnmn3/atom.broker, the `release/eve-0.9.3.2` working line (tree = Eve's repository root) | nothing |
| `vendor/cohost/` (= cohost's `src/cohost`) | `cohost/cohost` | johnmn3/cohost.cljc | nothing |

`multi-bodied/route2-teavm/vendor/cohost` is a link to `vendor/cohost`, so the TeaVM/cohost scripts keep their classpath
root `multi-bodied/route2-teavm/vendor`. The recorded pins are `eve/EVE-PIN` and `vendor/cohost/COHOST-PIN`, written by
the resolve.

## Resolving

```bash
python3 scripts/vendor.py
```

It fetches cohost's two tools at blob hashes pinned in `scripts/vendor.py`, reads `deps.edn`, and materializes both roots:
census (the current copy against its recorded pin), write, verify (every file equal to pin + overlay by blob hash). The
roots are in `.gitignore`. A seat without the API credential helper reads the source repositories over plain git
(`COHOST_VENDOR_TRANSPORT=git` forces it; `COHOST_VENDOR_GIT_REMOTES="owner/repo=<url or path>"` names another remote).

Exit codes are the driver's: 0 current, 2 a pin does not resolve, 3 usage or I/O, 4 a local edit inside a vendored root
(named), 5 verify failed.

## VS's seats in Eve

`eve/hosts.edn` carries `:vs` and `:teavm` (the TeaVM wasm-gc `:clj` sister body: seven adapters under
`eve/adapters/*/teavm`). Both are Eve's files. Everything under `eve/` and `vendor/cohost/` is upstream's bytes: to
change it, change it upstream (Eve on atom.broker's `release/eve-0.9.3.2` line, cohost on cohost.cljc) and bump the pin
in `deps.edn`. cohost's vendoring can also carry a consumer-side overlay (`:cohost.vendor/overlay`); VS uses none.

## Imported from atom.broker

`multi-bodied/` and `docs/clojure-runtime/` were imported from johnmn3/atom.broker `lane-m/teavm-u-repl-j6-pin25` at
b4ff5be0a4d4dc9b3566750e55ebd3311d6dddf3 and are developed here since.
