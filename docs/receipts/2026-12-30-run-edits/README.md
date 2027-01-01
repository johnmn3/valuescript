# `vs run` after an edit, 2026-12-30

`vs run` keeps a file's compiled definitions and compiles only what an edit changed. The compiler copies a loop's or a
`reduce`'s step function into its caller (`src/vs/analyzer.vs`, the keyed-state pass) and the caller's record keeps no stamp of
it. So after an edit of the step alone the caller was taken as current, and the program printed the old answer, exit 0. Found
by the performance lane; the same on released main `958fa00a9e2`.

The repair is in the front, `src/vs/main/run.vs`. When a launch has something to compile, every definition of the file that
names a changed one, itself or through others, is compiled with it (`with-callers`). Names are read from the text, so a name in
a string or a comment counts too: that can only compile more. A launch without an edit does nothing new. A run that is ended
while it writes its records leaves a file `writing` that names them, and the next launch compiles those again. The pair stays
`a6564d81a53a08e6`.

`test/hosts/run-edits/driver.vs` starts `vs run` after each edit: a step in a loop, in a `reduce`, through another function,
through a macro, with a quote in its name; a record whose fields change places; a core name the file now defines itself; a run
ended while it wrote; and an edit that must leave an untouched definition's record alone.

| front | driver | |
| --- | --- | --- |
| `03d401231f01b6a0`, before | 16 of 36 checks fail | 2:29 to 2:35 PM ET |
| `9e8a9ea1156677a7`, after | all 36 right | 2:51 to 2:56 PM ET |

## What an edited launch costs

A file of 40 and of 200 small functions, half of them naming `small`, half naming `big`; the constant in one definition changed
before each launch, the two fronts one after the other with nothing beside them, 2:08 to 2:23 PM ET, 4 cores. Seconds of the
whole launch, compile and run:

| edited | 20 callers, before | 20 callers, after | 100 callers, before | 100 callers, after |
| --- | --- | --- | --- | --- |
| nothing | 3.2, 3.2 | 3.4, 3.1 | 6.9, 7.3 | 7.4, 7.4 |
| `lone`, which nobody names | 12.4, 12.5, 12.7 | 12.2, 12.5, 12.5 | 24.5, 22.6 | 25.2, 24.7 |
| `small`, copied into its callers | 15.9, 16.3, 15.5 | 15.5, 15.8, 15.4 | 38.8, 38.3 | 39.7, 41.0 |
| `big`, called and not copied | 14.9, 17.3, 15.1 | 15.6, 15.4, 15.6 | 34.0, 35.2 | 36.3, 36.6 |

Before the repair too an edit of `small` wrote the records of all its callers again (101 of 203 with 100 callers), so most of
the work was there already; what is new is a caller whose record says nothing of the edited function.

## Not taken

The pass switched off for `vs run` (`VS_KSR=0`) answers right in every case tried and needs no change of the plan, but the
speed of such loops goes: 100,000 steps, three rounds, 12:41 to 12:43 PM ET, a loop with a named step 0.070 ms and about 300
ms without the pass, a `reduce` 187 to 194 ms and 362 to 380 ms.

A stamp in the caller's record is the whole repair. It is a change of the compiler and needs a new pair:
`docs/maintenance.md`, STALE-STEP-1.
