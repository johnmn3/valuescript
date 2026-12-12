# U2 steps 2 and 6 · THE FRAME'S DEF: the uni frame names its def for the slot facts and the `^:unboxed` claim (2026-12-12, ET)

Unit 7 carrying unit 2's lane, on ts/unit-2 after `1aaf02b6b` (1d's checks). I found the defect while writing 1d and
reported it in the 6:08 AM ET check-in on in/u2.md ("the slot facts (step 2, w5-ty-def-set!) and the ^:unboxed claim
(step 6, w5-unboxed-set!) are also set only by def-module-for … The fix is the same slot-49 naming in wuni-module-for,
with a pin"). Per C, `out/u2.md` 5:35 AM ET: until unit 1's type table lands, compile checks and pins are the right
measure.

The defect, read from the source at `1aaf02b6b`:

- boot.vs (655-700): under `link`, `session` and `pair`, a fn def's first frame is arm (1b). That arm is the uni frame
  over the def's fn (`wuni-module-for`), which stamps the def's nameId into 'WBUF' slot 49. `def-module-for` is arm
  (3), reached only when (1b) gaps.
- Step 2's slot facts (`w5-ty-def-set!`) and step 6's `^:unboxed` claim (`w5-unboxed-set!`) were named only by
  `def-module-for`. So an arm (1b) frame read no slot-facts name and no claim.
- `w5-unboxed-def` was never cleared between defs. Take an `^:unboxed` def whose (1b) frame gaps, so `def-module-for`
  frames it: every later arm (1b) frame would then refuse its box sites under that def's name. That is a wrong
  compile error.
- `w5-ty-def-nid` does not leak: the first frame env built after it is set takes it and clears it
  (`w5-ty-long-mask`). It was simply missing on the (1b) path. Today `ty-slot-types` answers nil, so step 2 changes no
  byte either way.

Written (unbuilt; no probe pair, no link — out/all.md 3:56 and 5:14 AM ET):

- `src/vs/jit_wasm.vs` `w5-frame-def-set! [nid fn]`: one call names the def for all three facts:
  - `w5-ty-def-set!`: the nameId when fn is a fn literal, else 0;
  - `w5-unboxed-set!`: the nameId, so the claim is named while the var claims it, else nil;
  - `w5-typed-def-set!`.

  A nil or non-positive nid names no def and clears all three. The comments on THE SLOT FACTS and THE `^:unboxed` CLAIM
  now say "the frame names the def".
- `src/vs/jit/runtime_abi.vs`:
  - `def-module-for` calls `w5-frame-def-set!` with the IRDef's nameId and the init when it is an `'NFN '`. That is the
    same three facts as its three calls before.
  - `wuni-module-for` calls it with `uni-self-name-off` (slot 49) and its fn, replacing 1d's `w5-typed-def-set!` alone.
  - Arm (1)'s record over a root holds slot 49 at 0, because program-runtime `$wbnew` writes all 54 slots. So that
    frame clears.
  - No frame calls `wuni-module-for` from inside another frame: its only callers are boot.vs's arms (1) and (1b) and
    `def-module-for`'s uni route.
  - The backend builds the def's own frame env first (`backend.vs` 348, `wuni-param-env`, memoized per member), so the
    slot-facts name reaches the def's fn, as in the byte route.
- `docs/type-system/U2-unboxing.md`:
  - §2.2 (c): a bullet saying the same naming serves steps 2 and 6, with the two effects of the defect.
  - §2.2 (e): which def the claim is.
  - Step 2's ledger: amended.
  - §4: row TS-U2.16.
- `test/xfail/type-system/u2/u2_frame_def_test.vs` (TS-U2.16), `a-frame-over-a-def-names-it`:
  - a claimed def is named;
  - a frame over no def clears the claim, the slot-facts name and the instances;
  - an unclaimed def has no claim.

  It interns the names with `jw/wasm-intern-str`, as the green `test/vs/wasm/backend_uni_module_test.vs` does.

Checks:
