# perf-worker c12 (strings) headroom census — bank

Branch: perf-worker/c12-census-z (cut from claude/zealous-lamport-t99phl tip e8f97c103c, 2026-11-25)
Builder (wasm sha16, first 16 hex): a1e26109de831770 — matches the catalog baseline builder.

## 2026-11-25 — measurement surface blocked at the current pin (DEFECT, UNVERIFIED-CONFIRMED at this pin)

Every `bin/vs` verb fails under the default PATH (`/bin/bash`, GNU bash 3.2.57(1)-release, arm64-apple-darwin25):

  bin/../scripts/vs-wasm-leg: line 3877: syntax error near unexpected token `;;'
  bin/../scripts/vs-wasm-leg: line 3877: `      case "$f" in "$VSROOT"|"$VSROOT"/*) continue ;; esac'

Re-derived (not a rumor): `bash -n scripts/vs-wasm-leg` → same line 3877 error. Line 3877 is in `test_kernel_modules` (inside the `for m in $( for f in "$@"; do ... done | sort -u )` loop, `case "$f" in "$VSROOT"|"$VSROOT"/*) continue ;; esac`). The same file parses cleanly under Homebrew bash 5.3.9 (`/opt/homebrew/bin/bash`), so the launcher uses syntax bash 3.2 cannot parse. `bin/vs --version` fails identically.

Provenance: tree e8f97c103c (integration tip, `git rev-parse HEAD` = e8f97c103cba40973145ff5fae03d49de000f279), wasm builder a1e26109de831770c263de17bf4e47630a07bf9255ae8e1d11581f6ad6e5e023 (matches catalog baseline), tool versions on the box's actual PATH: /bin/bash 3.2.57 (default), /opt/homebrew/bin/bash 5.3.9.

The catalog baseline (2026-11-24 2:15–3:04 PM ET, builder a1e26109, tree wt-sbv whose launcher differs from the tip only by naming VS_SBV in GUEST_SWITCHES) predates this pin; it is NOT a reproduction here.

## Census status

NOT RUN. No c12 probe ran on the current pin; no floors derivable. Holding for Toby's ruling: (a) producer (integration tip) lands a launcher bash 3.2 can parse, or (b) the box's bash is expected to be Homebrew's 5.3.9 (in which case I will run the census under it and bank it with that provenance).

## c12 catalog rows (unverified against the current pin — from specs/museum/README.md, 2026-11-24)

- str_join_build: s=182/unit, m=387/unit (refs: s e3b0c44298fc1c14, m c486fa1c80e97d4f)
- split_parse: s=71/unit, m=205/unit (refs: s e3b0c44298fc1c14, m 85a79ee1534810cc)
- format_pad: s=209/unit, m=558/unit (refs: s e3b0c44298fc1c14, m 85a79ee1534810cc)

Hash pins (refs.tsv, shape-museum-z branch): str_join_build s 6e539bf1d93a9da3, m ad92efac20d250aa; split_parse s 7d1318a7faf2157e, m 3e8ef638e4f4ccaa; format_pad s 803b1786b19857c2, m 77b19b6f7d924495.
