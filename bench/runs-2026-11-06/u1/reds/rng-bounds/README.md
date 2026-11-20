# rng-bounds — the range proof's bounds under the compiler's 32-bit bit ops (c-speed Unit 1, relink 2026-11-06)

On the first relink (pair b0bb278c7f0c6ec0, `u1/relink/tests/rung_range.log`: 33 passed, 2 failed) two overflow checks were
removed where overflow is possible, both by F3r (`jit_wasm.vs` w5-rng-*) computing a 64-bit bound with VS's bit ops, which are
32-bit words (docs/semantics.md: the count modulo 32, the result the word read signed):

- `ushr32-sq`: `(unsigned-bit-shift-right -1 32)` in the compiler read -1, so `(ushr x 32)` of an unknown x was [0 -1],
  "within" 2^31, and `(* (ushr x 32) (ushr x 32))` lost its check: x = -1 answered -8589934591 instead of throwing.
- `rem-near-max`: the Long literal 9223372036854775800 was rebuilt from its two words with `bit-or` / `bit-shift-left`
  (32-bit), read as a small number, and `(+ (rem x 10) <it>)` was "proven" safe: x = 9 answered -9223372036854775807.

Both were measured by running `test/vs/rung_range_test.vs`'s helpers under try/catch on that pair (`probe.vs` here; the
`threw` / `val` lines are the probe's output on it). The fix: every bound by + - * and compares (w5-rng-pow2 by doublings,
the sound widening w5-rng-shr-widen for a shift of a proven interval, the literal by hi·2^32 + lo). Pinned by the test's
existing `ushr32-sq` / `rem-near-max` asserts and the new `shifted-bounds-stay-sound`.
