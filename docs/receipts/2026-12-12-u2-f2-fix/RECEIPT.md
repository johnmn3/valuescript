# U2 · D10-19 F2 fix, the redefinition at eight params (2026-12-12, ET)

Ruling: out/u2.md 1:20 AM ET: the fix site is the defined-twice path's 8-param case in program_runtime.vs, a kernel
port, checked by the probe pair's kernel leg and u2_redef_f2_test.vs on that pair after the re-stamp.

Measured producer (pair 95a011effe3a3f6b, `bin/vs compile q8.vs --debug` and wasm2wat, 1:32 AM ET): with q7 and q8 each
defined twice in one unit, q7's two defs compiled as `$_hbq8/q7#43807872` and `$_hbq8/q7#43931264` (the rp: lift).
q8's compiled as `$q8/q8` and `$q8/q8.1`, with no lift, so every call linked to the first def. The cause: `$rp_name`
returns 0 for a fn with `$rp_wide`, which was "a fixed arm of eight or more params" (program_runtime.vs, before the edit
~14081-14101). So `$rp_count` never marked the name rp:, and `$hb_lift` / `$rd_mark` never ran for it.

Fix: `$rp_wide` uses `$ma_wide`'s rule through `$rp_wide_n` (new). An arm is wide at nine or more params, or at exactly
eight when its body mints a closure (`has_fn`). Both of those are re-framed six-plus-rest by `$wide_def` and stay excluded.
An arm of exactly eight with no closure keeps its frame and is now lifted like 3-7. Its call through the var packs eight
args (`$sv_callv`'s apply), and the value's packed arm serves that count (`$lk_pkarm`, counts 4..8).

Not verified: the dev image runs the pack's kernel, so the edit isn't visible there. The old comment's reason ("its call
through the var has no frame: NCAL at eight arguments") is retired by reading, not by a run. with-redefs on a ^:redef
callee answers right at 8 args on this pair, so an 8-arg call through a Var works there; the rd: path's own 8-arg call is
what the pair has to show.

Checks: TIER1 on push; paren balance 0. corpus-emit doesn't cover kernel ports (program_runtime.vs isn't in its roster),
and dsl-port-gate fails before the port in this box's toolchain (docs/receipts/2026-12-12-u2-ce/).
