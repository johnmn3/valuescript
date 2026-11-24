# L-SEQPORT pair-1 edit draft — program_runtime.vs kind-5 (LVp) arms

Drafted locally 2026-11-07 (no compiles locally, operator order). Applied on the
J residency via `vs src!` file-scoped edits. Line numbers = HEAD 9bae89c2ef79,
re-grepped at draft time; re-grep again on J before editing.

`LVWORD` = **-254797750** — MEASURED 2026-11-07 ~09:10 ET on the installed pair
via the port export `prog:vs.core/rt-type-word` on "vs.core/LineView"
(`vs -e '(prn (vs.core/rt-type-word "vs.core/LineView"))'` → -254797750).
Method validated in the same session: "vs.core/LineRange" → 478718277, exactly
the constant U2.1 banked in $lrp's comment.

## New defs — insert after `lrp` (:23414), before `lr_leaf`

```clojure
;; the LineView test ($lvp): a struct holding the word of "vs.core/LineView" over the same
;; shape as a LineRange (leaf:4 lo:1 hi:1 lim:1) — L-CORE's LV-1 constructor builds it
;; (shape sig vs.core/LineView|leaf:4|lo:1|hi:1|lim:1, type-byte 26 genus, LV-0 struct route).
;; The K4p walkers below ($lr_leaf/$lr_eol/$lr_tend/$lr_eqs/$lr_eq2/$wide_lr/$lr_items) read
;; fields 0-3 generically and serve the view unchanged; only the test differs from $lrp.
(wasm/defn- lvp [x]
  (wasm/let [sh 0]
    (wasm/when (wasm/<u x 65536) (wasm/return 0))
    (wasm/when (wasm/>u (wasm/+ x 264) (wasm/shl (wasm/memory-size) 16)) (wasm/return 0))
    (wasm/when (wasm/i32-load x) (wasm/return 0))
    (wasm/when (wasm/not= (wasm/i32-load x :offset 4) -254797750) (wasm/return 0))
    (wasm/when (wasm/not= (k7_tag x) 26) (wasm/return 0))
    (wasm/set! sh (kernel/struct_shape x))
    (wasm/when (wasm/<u sh 65536) (wasm/return 0))
    (wasm/when (wasm/>u (wasm/+ sh 329) (wasm/shl (wasm/memory-size) 16)) (wasm/return 0))
    (wasm/when (wasm/not= (k7_tag sh) 29) (wasm/return 0))
    (wasm/when (wasm/not= (kernel/shape_count sh) 4) (wasm/return 0))
    (wasm/bit-and (wasm/bit-and (wasm/= (kernel/shape_field_type sh 0) 4) (wasm/= (kernel/shape_field_type sh 1) 1))
                  (wasm/bit-and (wasm/= (kernel/shape_field_type sh 2) 1) (wasm/= (kernel/shape_field_type sh 3) 1)))))
;; the registry keys of L-CORE's LV hooks (installed at the first view build; no program spells them)
(wasm/defn- lv_line_key [] (scat (mklit (wasm/i64-const "0x656e696c2d737620") (wasm/i64-const "0x696c2d776569762d") 16) (mklit (wasm/i64-const "0x656e") 0 2)))   ;; " vs-line-view-line"
(wasm/defn- lv_count_key [] (scat (mklit (wasm/i64-const "0x656e696c2d737620") (wasm/i64-const "0x6f632d776569762d") 16) (mklit (wasm/i64-const "0x746e75") 0 3)))   ;; " vs-line-view-count"
;; a view's line count: core's count hook (the offsets scan; no string materialised), else the
;; native walk of $lr_eol over [lo, lim)
(wasm/defn- lv_count [x]
  (wasm/let [h 0 lf 0 p 0 hi 0 lim 0 n 0]
    (wasm/set! h (vars/vr-find-str (lv_count_key)))
    (wasm/when h (wasm/return (uzp (pcall1 h x))))
    (wasm/set! lf (lr_leaf x))
    (wasm/set! p (pg_struct_get x 1))
    (wasm/set! hi (pg_struct_get x 2))
    (wasm/set! lim (pg_struct_get x 3))
    (wasm/block d
      (wasm/loop l
        (wasm/br-if d (wasm/>= p lim))
        (wasm/set! p (wasm/+ (lr_eol lf p hi) 1))
        (wasm/set! n (wasm/+ n 1))
        (wasm/br l)))
    n))
;; line i of a view: core's line hook (the per-chunk cache — the SAME string object core's own
;; walkers answer, so identical? holds across walkers), else the line sliced natively
(wasm/defn- lv_at [x i]
  (wasm/let [h 0 lf 0 p 0 hi 0 lim 0 le 0 j 0]
    (wasm/set! h (vars/vr-find-str (lv_line_key)))
    (wasm/when h (wasm/return (pcall2 h x (cbox_i32 i))))
    (wasm/set! lf (lr_leaf x))
    (wasm/set! p (pg_struct_get x 1))
    (wasm/set! hi (pg_struct_get x 2))
    (wasm/set! lim (pg_struct_get x 3))
    (wasm/block d
      (wasm/loop l
        (wasm/br-if d (wasm/>= p lim))
        (wasm/set! le (lr_eol lf p hi))
        (wasm/when (wasm/= j i) (wasm/return (slice_str lf p (lr_tend lf p le hi))))
        (wasm/set! p (wasm/+ le 1))
        (wasm/set! j (wasm/+ j 1))
        (wasm/br l)))
    0))
;; a view's items as a fresh kernel vector of its lines (the promote; $lr_items' walk)
(wasm/defn- lv_items [x]
  (wasm/let [lf 0 p 0 hi 0 lim 0 le 0 v 0]
    (wasm/set! lf (lr_leaf x))
    (wasm/set! p (pg_struct_get x 1))
    (wasm/set! hi (pg_struct_get x 2))
    (wasm/set! lim (pg_struct_get x 3))
    (wasm/set! v (vec_create))
    (wasm/block d
      (wasm/loop l
        (wasm/br-if d (wasm/>= p lim))
        (wasm/set! le (lr_eol lf p hi))
        (wasm/set! v (vjl v (slice_str lf p (lr_tend lf p le hi))))
        (wasm/set! p (wasm/+ le 1))
        (wasm/br l)))
    v))
```

Notes: `pcall1/pcall2` exist (:19117-19118, leg_W1/leg_W2 wrappers — closures
invoke). `uzp` on the count hook's boxed answer mirrors $fcr's callers.
`vars/vr-find-str` is the port's registry read (:540 import; a miss answers 0).
If the hook's count answer is a raw Long (>i32) uzp handles the box; counts of
lines fit i32 by the view's own i32 bounds.

## Arms in existing forms

seqkind (:23599) — before the final `0)`:

```clojure
(wasm/when (lvp x) (wasm/return 5))
```

seqn (:23606) — first arm:

```clojure
(wasm/when (wasm/= k 5) (wasm/return (lv_count x)))
```

seqat (:23609) — first arm:

```clojure
(wasm/when (wasm/= k 5) (wasm/return (lv_at x i)))
```

eqv_m (:23638) — inside the `(wasm/when (wasm/bit-or ka kb) ...)` block, after the
zero-kind LineRange arm and before the two-vector seal arm:

```clojure
;; a line view (kind 5): its lines against the other side's items, walked NATIVELY over the
;; leaf ($lr_eqs/$lr_eq2) — never through $seqat, which would cache every line for one =
(wasm/when (wasm/= ka 5) (wasm/return (wasm/if (wasm/= kb 5) (lr_eq2 a b) (lr_eqs a b kb))))
(wasm/when (wasm/= kb 5) (wasm/return (lr_eqs b a ka)))
```

wide_of (:13542) — immediately before `(wasm/set! k (seqkind x))`:

```clojure
(wasm/when (lvp x) (wasm/return (wide_lr x out)))   ;; a line view: the fold over its lines, walked in place
```

coll_hash (:13604) — the wide call becomes:

```clojure
(wasm/drop (wasm/if (wasm/bit-or (lrp it) (lvp it)) (wide_lr it s) (wide_seq it k s)))
```

cnt (:8845) — immediately before the `(wasm/when (wasm/= (k7tb0 x) 26) (pthrow_nocount_t x))` arm:

```clojure
;; a line view (a struct block, type byte 26) IS counted: its line count (the offsets scan)
(wasm/when (lvp x) (wasm/return (cbox_i32 (seqn x 5))))
```

kcanon (:9981) — right after `(wasm/set! k (seqkind x))`:

```clojure
;; a view as a key promotes to the vector of its lines (census :9983: a map key is stored by
;; its canonical seal image; the view's image is its lines' vector)
(wasm/when (wasm/= k 5) (wasm/return (lv_items x)))
```

cmp_class (:19189) — before the `(wasm/when (kvecp x) (wasm/return 6))` arm:

```clojure
(wasm/when (lvp x) (wasm/return 6))   ;; a line view orders as a vector
```

pcompare (:19319) — before `(wasm/set! n (kernel/vec_count a))` (the class-6 tail):

```clojure
;; a line view on either side (class 6, kind 5): counts and elements through $seqn/$seqat —
;; the view has no kernel vec_count; the other side is a vector (kind 1) or a view (kind 5)
(wasm/when (wasm/bit-or (wasm/= (seqkind a) 5) (wasm/= (seqkind b) 5))
  (wasm/set! n (seqn a (seqkind a)))
  (wasm/set! m (seqn b (seqkind b)))
  (wasm/when (wasm/not= n m) (wasm/return (wasm/select -1 1 (wasm/< n m))))
  (wasm/block d
    (wasm/loop l
      (wasm/br-if d (wasm/>= i n))
      (wasm/set! c (pcompare (seqat a (seqkind a) i) (seqat b (seqkind b) i)))
      (wasm/when c (wasm/return c))
      (wasm/set! i (wasm/+ i 1))
      (wasm/br l)))
  (wasm/return 0))
```

nclass (:3565) — beside the `(wasm/when (kvecp x) ...)` arm, same answer:

```clojure
(wasm/when (lvp x)
  (wasm/return (scat (mklit (wasm/i64-const "0x2e6572756a6f6c63") (wasm/i64-const "0x7265502e676e616c") 16)
                     (mklit (wasm/i64-const "0x56746e6574736973") (wasm/i64-const "0x726f746365") 13))))   ;; clojure.lang.PersistentVector
```

leg_ifnp (:24338) — first arm:

```clojure
(wasm/when (lvp f) (wasm/return 1))   ;; a line view is a fn of one arg: (lines i) — the call rides $vs1_get3 into core's -c2-get3 kind-5 arm
```

## Verify-on-J list

- litkind/leg_collp: answered by construction locally (bake/other) — re-confirm
  in the src session by reading the def, no edit expected.
- `pcall2`'s exact defn shape (:19118) — confirm it is `(leg_W2 f a b)`-style
  before using; `pcall1` confirmed a leg_W1 wrapper at :19117.
- dsl-port-gate must print EMITTED (never IDENTICAL, LV-9(a)).
- check-import-dag green before the mint.
