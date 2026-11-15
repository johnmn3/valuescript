(ns vs.compiler-utils
  "vs.compiler-utils — the sequence kit a compiler namespace builds with. A namespace the builder carries (a compiler
   MEMBER) runs on the builder's own core functions, not on a linked program's: there the sequence family — rest, cons,
   concat, map, mapv, into, apply, empty?, subvec — walks the Cons carrier and trips (vs.core/cons-cell,
   vs.core/is-empty, host.construct-0), `assoc`, `symbol`, `gensym`, `quot`, `integer?`, `NaN?` and `try` trip, a
   variadic defn called with arguments trips (vs.core/strict-equal?), and `number?`, `swap!` and `conj` onto a list
   crash. MEASURED 2026-10-05 against the committed builder 16a239cd (toolchain/member-check: each case compiled as a
   member and linked into the builder, then the same case as program code; vs/docs/compiler-members.md has the table).

   Every function here is written in what a member runs, and answers the same as program code: loop/recur, closures,
   a def-literal atom read with deref and written with reset!, vs.reader-host/sym, and the form accumulator the macro
   expander builds its expansions through (vs.kernel-collections/reader_accum_new / reader_accum_push, sealed by
   vs.form-runtime/makeList or makeVector — macros.vs's -make-list / -make-vector).

   WHAT A MEMBER'S SEQUENCE COSTS. A compile frees nothing (vs/docs/architecture.md, \"Memory\"), so what a member
   allocates per node is what a compile can hold. MEASURED in a member, bytes of slab per operation: a list form built
   through the accumulator ~15 a element (six elements ~90); a vector ~2,000 a element (`[]` ~800, each `conj` ~2,000,
   `[a b]` ~2,200); a map literal of three entries ~13,000, a keyword lookup in one ~260; `nth` or `first` of a list form
   ~300, but vs.form-runtime/formNth and formCount (the kernel's own reads, on a list form, a vector form or a vector)
   nothing. So a member's sequences are list forms, read with form-nth / form-count: the DSL's forms, an emitter's
   (form mt) pair, an argument list, a table of rows. A vector the DSL spells as a vector (a parameter list, a let's
   declarations) is a VECTOR FORM (acc-vec, vec-form): read the same way, vs.form-runtime/isVector (vec-form?) true of
   it — `vector?` of one is false in a member and true in a program (MEASURED)." {:vs/lang true})

;; ══ the accumulator ══════════════════════════════════════════════════════════════════════════════════════════════

(defn acc "a fresh form accumulator: push onto it with acc+, seal it with acc-list or acc-vec" []
  (vs.kernel-collections/reader_accum_new))
(defn acc+ "push x onto the accumulator a -> a" [a x] (vs.kernel-collections/reader_accum_push a x))
(defn acc-list "the accumulator's elements as a list form" [a] (vs.form-runtime/makeList a))
(defn acc-vec "the accumulator's elements as a vector form" [a] (vs.form-runtime/makeVector a))

;; ══ list forms ═══════════════════════════════════════════════════════════════════════════════════════════════════

(defn dsl-list0
  "the empty list form ()"
  []
  (vs.core/rt-flist0))
(defn dsl-list1
  "the list form (a) — `list`; dsl-list0 … dsl-list6 are the fixed-arity siblings (a variadic or a
   multi-arity member host-calls at every call site, macros.vs's note on its own -list1 … -list6; called from a program it
   trips, MEASURED), and a wider form is dsl-list* or form-concat. Each is the kernel's rt-flist<n>: the list FORM the
   accumulator's seal answers, made at its size in one call — through the accumulator a form left its 32-B handle behind
   and took a 64-B block for one or two elements (MEASURED: 110 handles in the last 661 allocations of a tiny defn's frame)"
  [a]
  (vs.core/rt-flist1 a))
(defn dsl-list2
  "the list form (a b)"
  [a b]
  (vs.core/rt-flist2 a b))
(defn dsl-list3
  "the list form (a b c)"
  [a b c]
  (vs.core/rt-flist3 a b c))
(defn dsl-list4
  "the list form (a b c d)"
  [a b c d]
  (vs.core/rt-flist4 a b c d))
(defn dsl-list5
  "the list form (a b c d e)"
  [a b c d e]
  (vs.core/rt-flist5 a b c d e))
(defn dsl-list6
  "the list form (a b c d e f)"
  [a b c d e f]
  (vs.core/rt-flist6 a b c d e f))

(defn form-nth
  "element i of a list form, a vector form or a vector — vs.form-runtime/formNth, which allocates nothing where `nth`
   and `first` of a list form cost ~300 B a read (MEASURED). Not past the end (form-nth-or), and not of a core list
   (formNth answers garbage there; nothing here builds one)"
  [f i]
  (vs.form-runtime/formNth f i))

(defn form-count "the element count of a list form, a vector form or a vector (vs.form-runtime/formCount)" [f]
  (vs.form-runtime/formCount f))

(defn form-nth-or "element i of f, dflt past its end (`(nth form i nil)` throws past a list form's end, MEASURED)"
  [f i dflt]
  (if (< i (form-count f)) (form-nth f i) dflt))

(defn dsl-list*
  "the list form of head followed by the elements of items (a list form, a vector form or a vector) — `(apply list
   head items)`"
  [head items]
  (let [n (form-count items)]
    (loop [i 0 a (acc+ (acc) head)]
      (if (< i n) (recur (inc i) (acc+ a (form-nth items i))) (acc-list a)))))

(defn dsl-form?
  "x is a list form dsl-list / dsl-list* built (or the reader or the macro expander did) — `list?` answers false for
   one, in a member and in a program alike"
  [x]
  (vs.form-runtime/isList x))

(defn vec-form? "x is a vector form or a vector (`vector?` of a vector form is false in a member, true in a program)" [x]
  (or (vector? x) (if (vs.form-runtime/isVector x) true false)))

;; ══ sequences as list forms ══════════════════════════════════════════════════════════════════════════════════════

(defn form-range "the list form ((f 0) (f 1) … (f (- n 1))) — `(map f (range n))`" [n f]
  (loop [i 0 a (acc)] (if (< i n) (recur (inc i) (acc+ a (f i))) (acc-list a))))

(defn form-range-from "the list form ((f a) (f (+ a 1)) … (f (- b 1))) — `(map f (range a b))`" [a b f]
  (loop [i a ac (acc)] (if (< i b) (recur (inc i) (acc+ ac (f i))) (acc-list ac))))

(defn form-map "the list form of (f x) over the elements of xs — `(map f xs)`" [f xs]
  (let [n (form-count xs)] (loop [i 0 a (acc)] (if (< i n) (recur (inc i) (acc+ a (f (form-nth xs i)))) (acc-list a)))))

(defn form-concat "the elements of a, then those of b, as one list form — `(concat a b)`" [a b]
  (let [na (form-count a) nb (form-count b)
        ac (loop [i 0 ac (acc)] (if (< i na) (recur (inc i) (acc+ ac (form-nth a i))) ac))]
    (loop [i 0 ac ac] (if (< i nb) (recur (inc i) (acc+ ac (form-nth b i))) (acc-list ac)))))

(defn form-conj "the elements of xs, then x, as one list form — `(concat xs [x])`" [xs x]
  (let [n (form-count xs)] (loop [i 0 a (acc)] (if (< i n) (recur (inc i) (acc+ a (form-nth xs i))) (acc-list (acc+ a x))))))

(defn form-repeat "the list form of n x's — `(repeat n x)`" [n x]
  (loop [i 0 a (acc)] (if (< i n) (recur (inc i) (acc+ a x)) (acc-list a))))

(defn form-some "the first truthy (pred x) over the elements of xs in order, else nil — `(some pred xs)`" [pred xs]
  (let [n (form-count xs)]
    (loop [i 0] (if (< i n) (let [r (pred (form-nth xs i))] (if r r (recur (inc i)))) nil))))

(defn form-every? "true when (pred x) is truthy for every element of xs — `(every? pred xs)`" [pred xs]
  (let [n (form-count xs)]
    (loop [i 0] (if (< i n) (if (pred (form-nth xs i)) (recur (inc i)) false) true))))

(defn form-index-of
  "the index of the first element of xs equal to x, -1 when none — the lookup a member makes in place of a map built
   key by key (`assoc` and `zipmap` trip there, and a map's keyword lookup costs ~260 B): keys in one list form, values
   at the same index in another"
  [xs x]
  (let [n (form-count xs)]
    (loop [i 0] (if (< i n) (if (= (form-nth xs i) x) i (recur (inc i))) -1))))

(defn vec-form "the elements of xs (a list form, a vector form or a vector) as a vector form" [xs]
  (let [n (form-count xs)] (loop [i 0 a (acc)] (if (< i n) (recur (inc i) (acc+ a (form-nth xs i))) (acc-vec a)))))

;; ══ pairs ════════════════════════════════════════════════════════════════════════════════════════════════════════

(defn pair
  "an emitter's answer, its form and the form's machine type, as the two-element list form (form mt): ~0.1 KB of slab,
   where the vector [form mt] costs a member ~2.2 KB (MEASURED) and a compile frees neither"
  [form mt]
  (dsl-list2 form mt))
(defn pair-form "the form of the pair p" [p] (form-nth p 0))
(defn pair-mt "the machine type of the pair p" [p] (form-nth p 1))

;; ══ labels ═══════════════════════════════════════════════════════════════════════════════════════════════════════

;; process-wide by contract, as macros.vs's m-gensym-counter: a literal atom (bake.vs def-literal-forms installs it in
;; the builder), read with deref and written with reset! (swap! crashes in a member)
(def label-counter (atom 0))

(defn fresh-label
  "a fresh symbol, prefix then the counter — `gensym` for a member"
  [prefix]
  (let [n (deref label-counter)]
    (reset! label-counter (+ n 1))
    (vs.reader-host/sym (str prefix n) nil)))
