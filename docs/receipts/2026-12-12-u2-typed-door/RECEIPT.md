# U2 step 5b · THE TYPED CALL AT A DOOR, both routes (2026-12-12, ET)

Unit 7 carrying unit 2's lane, on ts/unit-2 after `738805b46`. Step 5a gave the uni frame the typed call site in the boxed
context: the site answers the handle, and tag 0 is boxed once. Step 5b is the rung context, per C's ruling (out/u2.md
7:02 AM ET, on in/u2.md 6:51 AM ET), verbatim: "A call is never run twice. For a tag-1 answer in a rung: read the handle
as a long when it is one (raw scalar, INT32 box, LONG box); otherwise the enclosing loop's bail, or outside a loop the
door's slow path with the handle standing for the call's value. Amend U2 §2.2 (d) in the same commit. Its pin includes a
callee with a side effect (an atom it bumps) called once in a rung where the answer comes back tag 1, and asserts the
count is 1." Per C at 5:35 AM ET, until unit 1's type table lands, compile checks and pins are the right measure; no def
has signatures today, so nothing in this receipt ran as a typed program.

Written in `01a402f19` (unbuilt; no probe pair, no link: out/all.md 3:56 and 5:14 AM ET). It was committed and pushed at
7:26:06 AM ET with the compile check still running, as its message says; the check's result is below. The receipt commit
also carries the pin's measured red in its docstring and in U2, and one reflowed comment line in `jit_wasm.vs` between
two forms (no definition changes).

## What the rung context is, as written

In U2 and in the emitter, a door is the place a rung op takes an operand x that the rung does not class: x is evaluated
boxed into the derived i32 scratch t (`w5-mmap-scratch`), then t is tested. Three doors take a typed operand:

- T1's long door (`w5-emit-t1-door-l`) and T1's double door (`w5-emit-t1-door-d`): the accumulator feed `(+ acc x)` in a
  loop's rung copy. Their slow path is the node's own row (`+` / `-`) over the boxed carry and t, held into the bail
  value; the recur's `br_if` then leaves for THE BAIL ENTRY. That is the enclosing loop's bail.
- F3f's long door (`w5-emit-rung-long-door`, `(long x)`), in a loop or not. Its slow path is the `num-long` row over t,
  whose answer is read as the long. That is the door's slow path outside a loop.

The "node's own row" U2 §2.2 (d) named (the 6:51 question) is the consuming op's row, not the callee's. Neither slow path
calls x again, so the handle can stand for the call's value in both.

## Written

- `src/vs/jit_wasm.vs`:
  - `w5-door-typed` (an atom: `[x vt tp]`), `w5-door-begin!` / `w5-door-end!` (save the mark found, put it back),
    `w5-door-vt`, `w5-door-site!`, `w5-door-typed-fits?` (x is the marked node; a long result fits every door, a double
    result only the double door). `w5-typed-calls-set!` clears the mark: every frame table set or clear, so at every
    wext and uni frame start (runtime_abi.vs 802 and 1399, both unconditional) and after each body.
  - `w5-emit-typed-call-park`: the arguments raw, the name leaf, `call`, the payload parked (5a's first half, unchanged).
    `w5-emit-typed-call` calls it and adds door mode: `if (result vt)` on the tag, then the handle (`i32.wrap_i64`, after
    `i64.reinterpret_f64` for a double), and the site is written into the mark. The 5a boxed and `any` arms are
    unchanged. The site is still noted once, after.
  - `w5-emit-door-x`: marks x, evaluates it boxed (`w5-emit-as-boxed`), sets t, and answers the site's `[sig park]` or
    nil. `w5-emit-door-x-end`: for a typed x, `else`, the payload raw (`f64.convert_i64_s` for a long into the double
    door), `end`.
  - The three doors call them around their own test and arms, which are unchanged.
- `src/vs/wasm/backend.vs`:
  - `d-emit-typed-call`: in door mode, the handle is x's form, and the `(wasm/typed-call …)` is written into the mark.
  - `d-door-x`: `(wasm/do (wasm/set! t x) door)` as before; for a typed x,
    `(wasm/if :- vt <the call> (wasm/do (wasm/set! t <x's form>) door) <tag 0>)`.
  - `d-t1-door-l`, `d-t1-door-d`, `d-rung-long-door` build their door through it; `d-door-x` is added to the `declare`.
- `docs/type-system/U2-unboxing.md` §2.2 (d): the rung-context bullet rewritten with C's ruling; the 5a bullet that
  named 5b as waiting is replaced; the step 5b block; the §4 row for the new pin.
- `test/xfail/type-system/u2/u2_typed_door_test.vs` (TS-U2.15): the pin C asked for.

## Why the door marks its operand instead of asking `w5-typed-site`

The boxed evaluation of a call goes down `w5-emit-call`'s chain (self-call, intrinsics, the apply fold, kernel ops, ...)
before `w5-emit-uni-call`, and only that arm asks `w5-typed-site`. A door that asked `w5-typed-site` itself would emit a
typed call where the boxed path emits something else: a self-call would become an import call. With the mark, door mode
happens exactly where 5a's site would have been emitted for x itself. A typed call nested in x's arguments is not x, so
its site stays the 5a site.

A door inside x's arguments nests: the inner door saves the outer mark and puts it back, and the outer site reads its own
mode before its arguments and writes its result after them. A frame that traps mid-door leaves the mark set, but the
next frame's table set clears it before any typed site can be read (a site needs a table that matches the frame).
Reasoned from the source, not measured.

## What is the same and what differs between the routes

- With no typed callee, which is every frame today (`ty-typed-sigs` answers []), the mark is set and restored around x,
  x never reaches a typed site, and both routes' bytes are unchanged.
- With a typed x at a door, both routes emit: the arguments, the name leaf, `call fi`, `local.set park`, `if (result
  vt)`, the handle into t, the door's test and arms, `else`, the payload (converted for long → double), `end`. ENCODE
  parity is not measured (`toolchain/dsl-backend-parity` runs a pair's compiler; no pair carries this tree's emitter).

## Not written

The other doors (THE BIT DOOR, the memory arms' address door, THE SERVED SHAPE) keep 5a's site. Each is correct over the
handle, at one box on tag 0. The typed call gets no rung class (`w5-rung-mt` still answers -1), so no rung consumer
without a slow path takes it raw.

## Checks

- Tier 1: `scripts/check-tier1` GREEN on `01a402f19` (the pre-commit hook: 21 PASS lines, `check-dsl-backend-reuse`,
  `check-dsl-one-definition`, `check-member-arity` and `check-mesh-hooks` among them).
- Compile-only check: `timeout 1800 scripts/corpus-emit -j 1 --out <scratch>/ce-5b jit_wasm.vs wasm/backend.vs`, alone,
  7:23:10–7:26:55 AM ET (225 s), on pair `95a011effe3a3f6b`.
  - Judged from each file's `forms.tsv`: every form that is not a `declare` has bytes, none has a trip, and each new
    name is defined once.

    | file | forms | declares | new / edited forms (bytes) |
    | --- | --- | --- | --- |
    | jit_wasm | 1432/1492 | 60 | new: `w5-door-typed` 355, `w5-door-begin!` 406, `w5-door-end!` 549, `w5-door-vt` 526, `w5-door-site!` 382, `w5-door-typed-fits?` 825, `w5-emit-typed-call-park` 969, `w5-emit-door-x` 644, `w5-emit-door-x-end` 725; edited: `w5-typed-calls-set!` 717, `w5-emit-typed-call` 2612, `w5-emit-rung-long-door` 940, `w5-emit-t1-door-d` 3646, `w5-emit-t1-door-l` 3205 |
    | backend | 306/324 | 18 | new: `d-door-x` 1034; edited: `d-emit-typed-call` 1266, `d-rung-long-door` 1395, `d-t1-door-d` 1488, `d-t1-door-l` 1244 |

  - The tool's DIED verdict on each file (exit 1) is its known `declare` defect, not a form of this commit.
- The pin, on the shipped pair, alone:
  - `VS_TEST_DIR=test/xfail/type-system/u2 timeout 300 bin/vs test -v u2_typed_door`, 7:27:03–7:28:10 AM ET:
    `FAIL u2_typed_door_test.vs (1 passed, 7 failed)`, `VS-TEST: files=1 pass=0 fail=1 walled=0`.
  - `timeout 300 bin/vs run test/xfail/type-system/u2/u2_typed_door_test.vs`, 7:28:19–7:31:42 AM ET, for the values:

    ```
    FAIL: (= [0.5 1] [1 0])
    FAIL: (= java.lang.Double java.lang.Long)
    FAIL: (= [4.5 3] [6 0])
    FAIL: (= [5 1] [6 0])
    FAIL: (= [100 1] [1 0])
    FAIL: (= [303 3] [6 0])
    FAIL: (= [105 1] [6 0])
    1 passed, 7 failed
    ```

  - Each failing row is the OLD `dstep`'s answer with no bump. The generic path links `dsum`'s and `dlong`'s calls of
    the plain defn `dstep` directly, so `alter-var-root` reaches neither; only the typed member's Var route answers the
    new fn's value (as tag 1). So the pin is red for the reason the typed path exists, and it stays in `test/xfail/`.
    No pair carries this tree's emitter, and no call is typed before unit 1's `ty-env` writer, so its green cannot be
    measured here.
  - `git status` after the runs: only this receipt and the commit's edits.
- Not run: a probe pair or a link (both held), and the parity driver.

## Lost time and errors

- Shell leftovers that did nothing: two empty scratch files written by an empty heredoc and deleted, and a
  `python_free=0` assignment in one shell line. No Python was invoked and no tracked file changed.
- One `sleep 45` the harness refused; it ran nothing.
- The pin's first docstring said NOT VERIFIED about alter-var-root on a plain defn. It now carries the measurement
  above, in this receipt's commit.

## Addendum, 8:07-8:20 AM ET · tag 1 without a redefinition (C, out/u2.md 8:07 AM ET)

C's ruling, verbatim: "The door pin: neither of your two. An eval-unit redefinition is out: unit 4 measured at 8:03
(in/u4.md, docs/receipts/2026-12-12-eval-alter-var-root) that alter-var-root from eval does not move a var the file
defined at all, so that pin would test a separate defect. Instead, reach tag 1 with no redefinition. Use a callee whose
signature takes a long and whose answer is a Double for some inputs, so the instance answers tag 1 with the handle. It
bumps an atom on every call. Assert Clojure's value and a count of 1 per call, in a T1 loop and through (long x). Keep
u2_typed_door_test.vs's redefinition rows as generic-path rows (Clojure's answers). Name the new rows in U2 §4."

- Written in `u2_typed_door_test.vs`: `hstep` takes a long x, answers x below 5 and `(* 0.5 x)` from 5 on, and bumps
  `hits`. The bump keeps the body off the rung, so its instance answers tag 1 for every input (U2 §2.2 (c)).
- The rows, in `tag-1-without-a-redefinition-runs-the-callee-once`:
  - `hsum-l`, T1's long door: `[10 5]`, a Long, and `[27.5 10]`, a Double;
  - `hsum-d`, T1's double door: `[27.5 10]`;
  - `hlong`, F3f's `(long x)` door: `[4 1]` and `[5 1]`.
- The docstring and U2 (§2.2 (d), §4) say the dstep rows are generic-path rows and name the new rows.
- What it measures today: nothing is typed until unit 1's `ty-env` writer lands, so the hstep rows run the generic
  path. They pin Clojure's answers and counts now, and reach tag 1 only once hstep's calls are typed. Whether hstep's
  signature is long-in is unit 1's inference.
- The run on the shipped pair 95a011ef: `timeout 300 bin/vs run test/xfail/type-system/u2/u2_typed_door_test.vs`,
  alone, in the background with a log, 8:19:37-8:21:15 AM ET, exit 0. `1e3e069b4` was pushed at 8:20:42, before the run
  finished, at the Stop hook's request.
  - Result: 8 passed, 7 failed.
  - The seven FAILs are the dstep redefinition rows, the same values as at 7:27-7:31: `(= [0.5 1] [1 0])`, the
    Double class, `(= [4.5 3] [6 0])`, `(= [5 1] [6 0])`, `(= [100 1] [1 0])`, `(= [303 3] [6 0])`,
    `(= [105 1] [6 0])`.
  - The eight passes are `before-the-redefinition` and the seven new hstep assertions: Clojure's values and counts on
    the generic path, as expected.
