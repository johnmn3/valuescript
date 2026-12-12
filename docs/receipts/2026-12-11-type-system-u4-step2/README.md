# Type-system unit 4, step 2 — the ceiling algebra in `vs.cap`

Measured 2026-12-11, 6:52–6:59 PM ET, on branch `ts/unit-4`, in the lane's cloud container. Step 2 added the ceiling
functions to `src/vs/cap.vs` (`docs/type-system/U4-capabilities.md` §2.4, §3 step 2) and gave `*roots*` its `nil`.

## The tests

On `172b30f39`, a clean tree. `cap.vs` is a row of `src/vs/main/front.sources`, so the launcher printed
`vs: this tree's front sources are newer than the installed front; running the installed front (no compile)`; the test
session compiled `vs.cap` from the tree's source (the tests call functions only that source has).

```
bin/vs test test/vs/u4_constraints_test.vs test/vs/host_roots_test.vs test/vs/host_check_world_test.vs test/vs/w6_convergence_test.vs
VS-TEST: files=4 pass=4 fail=0 walled=0
```

Exit 0, wall 5m07s. The first file is this step's. The other three are the tree's tests that read `vs.cap/*roots*`
(each calls `(roots/bind-roots! nil)` before it asserts nil); they ran to show the `nil` init moved nothing they hold.

## `*roots*` at load

On `9c8e2c1ce`, before the fix (its `cap.vs` is main's):

```
bin/vs -e "(require 'vs.cap) (prn [:roots-is-string (string? vs.cap/*roots*) :roots-nil (nil? vs.cap/*roots*)])"
[:roots-is-string true :roots-nil false]
```

Exit 0, wall 51 s. The def was `(def ^:dynamic ^:vs/host-bound *roots* "<docstring>")`: three elements, so the
string is the value (`src/vs/analyzer.vs` takes a docstring only from a four-element `def`). `vs.host/startup!` with no
grant reads `(or r cap/*roots*)` and runs `check-world!` when that is not nil, so with no grant it compared the
manifest against a string where it was written to run `check-announced!`. That consequence is read from
`src/vs/host.vs` (`startup!`); the wrong branch itself was not run here.

After the fix, `nothing-is-in-force-until-the-host-says-so` reads `*roots*` and `*ceiling*` when the test namespace
loads and holds both nil; it is in the green run above. Not measured: the same `-e` line on the fixed source. `-e` is
answered by the installed evaluator, which is of main's sources until this branch has a pack.

## What this step does not do

- It reaches no compile and no runtime check. Nothing reads `*ceiling*` yet: steps 3–8 do, and they wait for unit 3's
  effect rows and unit 1's table.
- `cap.vs` is a front source. The step reaches main only with a front seed and the pinned hosts' packs
  (`toolchain/engine-prebuilt/check-pin.sh`), which are the coordinator's.
