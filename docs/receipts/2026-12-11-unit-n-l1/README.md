# Unit N, step N.2: what was read and checked before L1's probe pair (2026-12-11)

Tree `2dd3e544d` + the N.2 edits (branch `ts/unit-n`), dev image `57f9a2af668a8459`, builder `53e611a8919c290b`, this
box (4 cores, 15 GB). The change list these files stand behind is `docs/type-system/UN-one-number-system.md` §9 N.2.

No probe pair was built here: the edited emitter has not run. What ran is below, and what each run can and cannot show.

| file | what ran | what it shows |
| --- | --- | --- |
| `shipped-emitter-wrap-probes.txt` | the SHIPPED emitter (the dev image's `vs.wasm.backend`, driven by `toolchain/dsl-backend.vs`'s own `roots` / `frame-input` forms in a session) over eleven small loops | today `+`, `inc`, `*` of longs are the checked sequence (flag test, a slow arm that boxes and calls the row, `unreachable`); `(- x)` boxes the constant 0, not x, into the one-operand row (`p-neg`: `(wasm/set-all! [l4 l5] 0 x)` … `(u/d1 BOX(l4) …)`) |
| `shipped-emitter-rows.txt` | the same driver over the `perfc.num-rows` bodies | why each slow row is slow today: `bits-64` (a three-operand `bit-xor` leaves the rung, `u/d3` and a scope an iteration; the same step as two nested calls, `r-bits2`, is typed), `eqeq-mixed` (`==` a row call over a box and a Double literal rebuilt each iteration), `dbl-math` (`/` a row call, so the accumulator is a box), `long->double` (`double` a row call), `double->long` (the f64 product boxed for the long door), `quot-long` (typed, but `r/so` / `r/sc` every iteration) |
| `session-mode-check.txt` | the throw mode's `core.vs` and `analyzer.vs` forms loaded in a non-lazy dev session, then called | the folds answer (`[6 5 24 0 1 -5 3.5 6 -5 24 42 42 :wrap :throw]`), the five throws say "long overflow", the analyzer routes the five names and `long-overflow-mode` under the mode and restores them after it, session-compiled user functions throw on `+ inc * dec` and still wrap on `unchecked-add`; a `vs.` namespace is never routed |
| `emitter-load-check.txt` | the changed and new forms of `jit_wasm.vs` and `backend.vs` loaded in dev sessions; the op table asked | every form loads; `w5-rung-opname` answers 77 78 76 77 32 32 33 33 1 63 75 for `double` `==` `num-div` `num-double` `num-long` `num-ulong` `num-int` `num-uint` `num-addx` `num-quot` `negate-exact`. The first session ended after 15 forms with no error row (cause: don't know); the rest loaded in a second one |
| `library-cast-check.txt` | `prog-h-long-cast`, `prog-h-int-cast` (core.vs) and the two `unchecked-multiply-int` arms (`w5-emit-rung-int-long`, `d-rung-int-long`) loaded in a dev session; the cast called | every form loads; `[5 2 -7 "Value out of range for long: 1.0E30" "… Infinity" "… -Infinity" "integer overflow" 0 "integer overflow" [0] "… Infinity" "… 1.0E30"]` for an int parameter of 5, 2.5, -7, 1e30, ##Inf, ##-Inf, 1e10, ##NaN, 3000000000, `(subvec [0 1 2] 0.5 1.33)`, `(subvec [0 1 2] 0 ##Inf)`, `(drop 1e30 [1 2])`. The image's kernel is the old one, whose `num-long` refuses too: this shows the helper's refusal and message, not the saturating row behind it |
| `kernel-port-gate.txt` | `DSL_PORT_WORK=.work/n2/dsl-port-gate bash scripts/dsl-port-gate program-runtime` on the edited port | the port emits and assembles: 1,426,743 B, 1,360 exports, `generated=CURRENT`, rc 0 (2 min 35 s) |
| `tier1.txt` | `bash scripts/check-tier1` on the tree | `TIER1: GREEN` |

**What none of this shows.** The edited emitter forms were never run: a session-compiled form cannot call an image
member with four or more arguments by name (`(vs.wasm.backend/d-rung-fold nil nil nil 1)` answers "Wrong number of
args (4) passed to a fn"), and every emitter form does. The kernel rows were assembled, not executed. `bin/vs build`
cannot bank records on this box (§9 N.0 b: `stale 2840`), so no local pair exists. The probe pair is the first run of
all of it.
