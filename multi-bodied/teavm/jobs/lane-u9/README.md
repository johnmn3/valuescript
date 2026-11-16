# Lane U9 miniature — eve.mem/i32-pattern-bytes reflective RT.aset (heron #20 locus)

JVM seat, <=10 s (1.1 s measured). CP = classpath.txt joined with ':' (<eve> = an
atom.broker release/eve-0.9.3.2 worktree). Script: compile eve.mem under
*warn-on-reflection*, then print i32-pattern-bytes(2, v) for 11 boundary values.

- arm-base-74e4f9d3.out: mem.cljc blob 74e4f9d3 (#20's tree = c1/c10 pre-fix =
  release/eve c19cff0a): 4 warnings mem.cljc:261-264
  `aset ... (argument types: [B, int, unknown)`.
- arm-fixed-a5e9e75b.out: release/eve-0.9.3.2 @ a5e9e75b: 0 warnings;
  byte output identical to base (diff empty). eve.bulk-fill-test 108/108.

Discriminator: reflective vs static RT.aset at the frame #20 died in. The TeaVM
in-image measurement is the heron full-proof re-run.

Forward risk (census, same run, `(require 'eve.atom)` JVM adapters): eve.mem 0
warnings after the fix; eve/flat/chunk.cljc still carries 60 reflection warnings
(aset/aget/alength at 380, 827-829, 1108, 1681, 1960, 2253-2363; field refs and
method calls at 256-267, 561, 2986-3128). Whether the role reaches them in-image is
unmeasured; any one reached would fail the same way.
