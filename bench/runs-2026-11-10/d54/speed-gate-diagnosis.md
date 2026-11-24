# The speed gate's STOP on the D54 landing (2026-11-10, 1:39 AM ET) — diagnosed as the box's spread

**The red.** `byform-land` over the D54 link (pair candidate `756da5f952c5649d`, built from coord/integration
`2eaff926335c5`): `SPEED-GATE: new 756da5f952c5649d 7.58 s · previous ef1da003b0a1aefe 7.04 s · ratio 1.08 (tolerance
1.034) -> STOP`. The gate's three runs each: new 7.86 / 7.58 / 7.62, previous 8.09 / 7.57 / 7.04 — overlapping ranges, run
2 a tie (7.58 / 7.57); the STOP is the previous pair's one fast run.

**What the two probes are.** `wasm2wat` of the gate's `speed/probe-new.wasm` and `speed/probe-previous.wasm` (the sha256
loop, `toolchain/speed-probe.vs`, compiled by each pair), call / global / type indices normalised: 4 differing lines of
475,508 — `local.get 1 · i32.const 0 · call · drop`, the one `tally_release v 0` the D54 change removes from vars.vs
`vr_intern`'s LOST registry-CAS path. The probe's sha256 loop never runs that path; the code the gate times is the same.

**The re-measurement** (`speed-remeasure.txt`: 7 alternating rounds of each probe, the gate's own command line, every
digest the input's known sha256):

| probe                     | n | min     | median | max   |
| ------------------------- | - | ------- | ------ | ----- |
| new 756da5f952c5649d      | 7 | 7.151 s | 7.445  | 7.506 |
| previous ef1da003b0a1aefe | 7 | 7.530 s | 7.653  | 8.100 |

ratio of the fastest new/previous **0.950**; of the medians **0.973**. Same finding as the 2026-11-06 diagnosis
(`../../runs-2026-11-06/u1/relink2/speed-gate-diagnosis.md`): this box's same-pair fastest-of-3 spread (1.042 measured
there) exceeds the gate's 1.034, which was measured on another box.

**Disposition (as on 2026-11-06).** The land is re-run once, over the unchanged link work, with this diagnosis beside it;
no bound is raised. A tolerance measured on this box (a same-pair fastest-of-3 across several gates, receipted) is the
operator's toolchain call, not this landing's.
