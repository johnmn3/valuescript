# W7 landing preview — composition and comparison (2026-11-30, ET)

Branch: bazel-grok/jolt-clj-body-w7-preview. Wave 6 is HELD (Toby, 4:15 AM ET: W6-A (2) live leg W6A-BAZEL-EXIT 1 —
canonical python.wasm + grant-patch stubbed 11 imports incl. environ; wasi-libc eager environ init in __wasm_call_ctors
trapped before main; re-file W6-A (2) with the narrowed python.wasm abf6f368…, W4-B-3). Not landed; W7G-1 held.
Supersedes bazel-grok/jolt-clj-body-w67-preview @ 91ce40e2bc (kept, not deleted).

| step | input | commit | conflicts |
|---|---|---|---|
| base | integration 9c8cd10153 (no `integration` ref on origin; SHA only) | 9c8cd10153 | — |
| 1 | claude/bazel-w6-gate @ b65b5d38d1 (w6-prep 92521fffab is its ancestor, via 5386e8327e — not merged separately) | fc67804c14 | none |
| 2 | claude/bazel-w7-gate @ b687ca58a0 (fresh fetch 4:25 AM ET: unchanged) | 67e18074eb | generated only: bazel/gen/gen.manifest, bazel/gen/keys.edn (held at ours) |
| regen | build-gen 548 · build-starlark 55 (stamp d562d0129e) · build-proof --tree 383 / 0 unknown | 875073c168 | — |

Code tree at 875073c168 is byte-identical to the w67 preview's code tip bbe0f4480d (git diff --quiet), so the
named-suite receipts from that tree (runs/suites-part{1,2}.txt, 31/31 PASS) apply unchanged; the cheap gates were re-run here.
claude/bazel-w67-landing-preview and claude/bazel-w7-landing-preview: absent on origin (ls-remote ~4:25 AM ET) — nothing to diff.

Not in this preview (catch-up only, bazel-grok/jolt-clj-body-consolidate @ ec283908c2): W4-D/W7-A consumer jar caps
(-w7 198f514371), W6B-1 job + toolchain/w6b-parse-bep.vs (a5b7f23ef3), basilisp-grant 5ae0e446e2, go-jank fixes
4f254cccd0 (e34ea028b4, 5339c11556), W3-C VS tagger c034a04be0, W4-D enforcer receipts e67dfc0fab (docs). In via the
gates: W6 enforcer 763c8892fb, W7-A jar caps d466e2883d / f1664e8705. Tree diff to consolidate: 103 files.
