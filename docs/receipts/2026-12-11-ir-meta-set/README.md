# A set in a def's metadata traps the compiler — fixed in `vs.ir/vs-emit-meta-val`

Measured 2026-12-11, 8:37–9:05 PM ET, on branch `ts/unit-4` after its merge of the landed pair `f4717ea8c7e38ecb`
(`83b5cb243`), in the type-system unit 4 lane's cloud container. Unit 4's declared ceiling is name metadata holding a
set (`^{:vs/caps #{"wasi:cli/stdout"}}`, `docs/type-system/U4-capabilities.md` §2.4), and the unit's red file
`test/xfail/type-system/u4/u4_redef_test.vs` walled at compile on one: `WALLED(compile rc 134)`.

## The defect

`vs.ir/vs-emit-meta-val` turns each value of a def's metadata map into an IR node. Its collection arm named
`form-list?`, `form-vector?` and `form-map?`. The intern table (`src/vs/intern.vs`) has no `form-set?`, so a set fell
to the last arm, the String(v) node, whose kernel row (`irlitother`) traps on a form. `ir.vs`'s own note recorded the
same trap on 2026-11-07 (`(defn ^{:x #{2}} w [] 1)`, stock core.clj's `:inline-arities #{2 3}`) and left it.

The fix tests `quote-array?` instead (intern `0x007a`: LIST, VEC, MAP or SET), which `vs-encode-quoted-form` already
dispatches on, so a set takes the quoted-datum path a vector takes. `c1e86d07f`.

## Before and after, same seven one-form files

Each file is `(ns …)`, one form, and one trivial deftest. They are not in the tree; their forms:

| file | form |
| --- | --- |
| p1 | `(def ^{:a #{1}} x 1)` |
| p2 | `(defn ^{:a [1]} f [y] y)` |
| p3 | `(defn ^{:a {:b 1}} f [y] y)` |
| p4 | `(defn ^{:a #{}} f [y] y)` |
| p5 | `(def x (with-meta [] {:a #{1}}))` |
| p6 | `(defn f {:a #{1}} [y] y)` |
| p7 | `(defn ^{:a #{1}} f [y] y)` |

Before, the installed pair `f4717ea8c7e38ecb`, 9:04 PM ET, `VS_TEST_DIR=<the seven> bin/vs test -v`:

```
  WALLED(compile rc 134) trap_p1_def_set_test.vs
  PASS    trap_p2_defn_vec_test.vs  (1 passed, 0 failed)
  PASS    trap_p3_defn_map_test.vs  (1 passed, 0 failed)
  WALLED(compile rc 134) trap_p4_defn_empty_set_test.vs
  PASS    trap_p5_expr_set_in_map_test.vs  (1 passed, 0 failed)
  WALLED(compile rc 134) trap_p6_defn_attr_map_set_test.vs
  WALLED(compile rc 134) trap_p7_defn_set_num_test.vs
VS-TEST: files=7 pass=3 fail=0 walled=4
```

After, the probe pair's builder `eacc848840fd7819` (`VALUESCRIPT_PATH=<work>/link/byform.wasm`, the installed core),
8:57 PM ET, the same command: `VS-TEST: files=7 pass=7 fail=0 walled=0`, every file `PASS (1 passed, 0 failed)`.

The unit's red file under the probe builder, 9:00 PM ET:

```
VS_TEST_DIR=$PWD/test/xfail/type-system/u4 VALUESCRIPT_PATH=<work>/link/byform.wasm bin/vs test -v u4_redef
  FAIL    u4_redef_test.vs  (9 passed, 19 failed)
```

It compiles now and fails on the assertions steps 6 and 7 turn green, which is the red a skeleton should show.

## The build

`bin/vs build --link <work>` on `c1e86d07f`, alone, with `<work>` in the session's scratch directory (no build output in
the tree). Change list: the one edit. 8:40:05–8:57:22 PM ET, 17m17s:

```
VS-BUILD stale set: 1 records in 1 files
  corpus src/vs/ir.vs 1
HARVEST: src/vs/ir.vs · minter f4717ea8c7e38ecb · stale 0
VS-BUILD RECORDS-CHECK: definitions 19434 · stale 0 · doubled 0 · layout value 13619 c
VS-BUILD linked <work>/link/byform.wasm eacc848840fd7819
```

The harvest's records are `7ae4e394f`:
- `vs-emit-meta-val`'s record, whose new leaf is `quote-array?`;
- `meta-val-of`'s, which inlines it (`inline vs.ir/vs-emit-meta-val`);
- the two callers' `built/` stamps;
- 103 records of `ir.vs` whose only change is the `minter … cutoff=f4717ea8…` line (procedure.md §1 step 5).

The shipped pair keeps the trap until a landing links these records.

## Why the fast loop could not show it

THE SESSION on the dev image (`valuescript-dev.wasm`, key `f4717ea8c7e38ecb-228f60faace7005a`) measured the defect
at this pin: `(defn ^{:a #{1}} f1 [y] y)` traps the image (`vs-embed: image trapped: wasm trap: wasm unreachable
instruction executed`), while `^{:b [1]}` answers `[1]`, and so do a quoted set (`(quote #{1 2})` → `#{2 1}`) and a set
inside a vector in a def's metadata (`^{:a [#{1}]}` → `[#{1}]`). The edited form loaded and answered its own call,
and the trap stayed. A sentinel body that throws for every value loaded too, and compiling a def with metadata never
reached it. The reason is `meta-val-of`'s record: it inlines `vs-emit-meta-val`, so the image's compiler runs the
inlined copy. That is procedure.md §1 step 3's "an inlined fn", which is not on the fast loop; the probe pair is
(step 7, "a proof over a pair").
