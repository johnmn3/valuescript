(ns vs.wasm.encode
  "vs.wasm.encode — the IR → wasm-DSL backend's UNI-frame module (vs.wasm.backend/uni-module, a `(wasm/module …)`
   form) written as wasm bytes into a 'WBUF' record. The parity driver (toolchain/dsl-backend-parity) reads the
   backend's form through vs.wasm.transpile/vs-to-wat and wabt; a compile has neither — the builder runs no assembler —
   so this namespace is that step as code a module runs: the writer the UNI frame (vs.jit.runtime-abi/wuni-module-for)
   writes the backend's form with, and the parity driver holds this writer to the byte emitter's module
   (wuni-module-for-bytes), root by root.

   THE CONTRACT. (write-uni-module! mb form) writes the module vs-to-wat's text assembled by wabt is: every instruction
   vs-to-wat lowers each form to, in its order, with its immediates (vs-to-wat's typing rules: a bare literal takes its
   context's type, a binop or comparison its concrete operand's, a `do` drops a non-final value, a let elides a zero
   init) — in the byte layout the UNI frame's byte emitter (vs.jit.runtime-abi/wuni-module-for-bytes) writes: its
   fixed 9- or 11-entry type section (runtime_abi.vs wuni-functypes), the 5-byte import, code and body sizes, one
   local group per run of a type (jit_wasm.vs w5-emit-local-decls), minimal LEBs everywhere else. So over a root the
   backend frames, this module and the byte emitter's are the same bytes; toolchain/dsl-backend-parity reads that
   (its ENCODE column) beside the canonical comparison with wabt's (its PARITY column).

   THE SURFACE is the backend's and nothing past it: the module form (the memory import, the function imports, one
   exported `entry`), a `wasm/let` of zero-initialized locals around the body, and in the body the literals, the
   locals (`l<index>`), the calls of an import or of `entry`, wasm/if (typed, or `:- :none`) · when · do · block ·
   loop · br · br-if · set! · set-all! · local-tee · drop · unreachable, the numeric binops and comparisons, zero?,
   the loads, i32-store, memory-size, f64-const, and the conversions and float ops the backend writes. A form outside
   it is refused by name (`vs.wasm.encode: …`), never written approximately.

   A MEMBER, as the backend is (vs/docs/compiler-members.md): no try, no ex-info, no sequence function, and no vector
   or map built per root or per instruction (a member's vector costs ~2 KB of slab an element, a map's keyword lookup
   ~260 B, and a compile frees nothing — vs.compiler-utils, MEASURED). A form is a list form, its vectors vector forms,
   read in place by index with cu/form-nth / cu/form-count — a `do`'s, a block's, a call's operands from an index on,
   never sliced; the locals and the callees are looked up in list forms (cu/form-index-of: a map built key by key is
   `assoc`, which trips); the enclosing labels are a list form, innermost last.
   A refusal follows vs.wasm.backend/gap-mode: in the builder (0) the frame's own gap (vs.jit-wasm/emit-gap), for a
   program (1, 2) a thrown {:encode why}." {:vs/lang true}
  (:require [vs.compiler-utils :as cu]
            [vs.jit-wasm :as jw]
            [vs.jit.runtime-abi :as ra]
            [vs.jit.wasm-builder :as wb]
            [vs.reader :as rd]
            [vs.wasm.backend :as be]))

(defn- refuse!
  "the form is outside the surface: the frame's gap in the builder, a thrown {:encode why} for a program"
  [why]
  (if (= (deref be/gap-mode) 0)
    (do (when (be/gap-why?) (println "UNI-GAP vs.wasm.encode:" why))   ;; VS_UNI_FRAME=why (vs.wasm.backend gap!)
        (jw/emit-gap))
    (throw {:encode (str "vs.wasm.encode: " why)})))

;; ══ REGION types ═════════════════════════════════════════════════════════════════════════════════════════════════

(defn- vt-byte "a value type keyword as its type byte" [t]
  (cond (= t :i32) 0x7f (= t :f64) 0x7c (= t :i64) 0x7e (= t :f32) 0x7d (= t :v128) 0x7b :else (refuse! (str "value type " t))))

(defn- bt-byte "a block type: a value type's byte, or 0x40 for none" [t] (if (nil? t) 0x40 (vt-byte t)))

(defn- widen "vs.wasm.types/widen-numeric: the shared type of two operands, nil on a mismatch" [a b]
  (cond (nil? a) b (nil? b) a (= a b) a :else nil))

;; ══ REGION the module's names ════════════════════════════════════════════════════════════════════════════════════

(defn- name!
  "a name (the module's names are ASCII letters and digits) as wasm writes one, its length and then its bytes — written
   in place, as wb/wasm-buffer-name writes a byte vector: a member's vector costs ~2 KB of slab an element. Each byte is
   read from the string by the kernel row (vs.core/rt-str-byte-at: a box-table number, no block) and checked a letter or
   a digit; a one-character `subs` a byte (MEASURED: a STRING_LEAF and its staging block each, ~120 a module) is gone.
   Not `.charCodeAt`: a member of a namespace the builder carries makes no interop call — the chain drops a member whose
   module calls one (toolchain/drophc.vs) for the template's copy, and the template has no copy of this namespace's"
  [mb s]
  (let [n (count s)]
    (wb/wasm-buffer-uleb mb n)
    (loop [i 0]
      (when (< i n)
        (let [b (vs.core/rt-str-byte-at s i)]
          (when (not (or (and (>= b 0x30) (<= b 0x39))
                         (and (>= b 0x41) (<= b 0x5a))
                         (and (>= b 0x61) (<= b 0x7a))))
            (refuse! (str "a name character " (pr-str (subs s i (inc i))))))
          (wb/wasm-buffer-byte mb b))
        (recur (inc i))))))

;; st, a list form (st-mb st-lt st-ln st-fs st-fr): the record · the local types by index · the local names by index ·
;; the callee symbols · each callee's (funcidx params ret), at its symbol's index — every one a list form, read with
;; cu/form-nth. The writer runs on every root a compile frames, and a compile frees nothing (docs/architecture.md,
;; "Memory"): its per-instruction path builds nothing but a label scope's list — the opcode tables below answer
;; scalars, a form's parts are read in place with cu/form-nth (a member's `nth` / `first` of a list form costs ~300 B,
;; a keyword lookup in a map ~260 B, MEASURED)

(defn- st-mb [st] (cu/form-nth st 0))
(defn- st-lt [st] (cu/form-nth st 1))
(defn- st-ln [st] (cu/form-nth st 2))
(defn- st-fs [st] (cu/form-nth st 3))
(defn- st-fr [st] (cu/form-nth st 4))

(defn- local-index
  "the wasm index of a local the module declares — its params, then its let's locals, numbered in that order as
   vs-to-wat numbers them (the writer reads the declarations into st's :ln; a name is never parsed for digits)"
  [st sym]
  (let [i (cu/form-index-of (st-ln st) sym)] (if (< i 0) (refuse! (str "local " sym)) i)))

(defn- local-type [st sym]
  (let [i (local-index st sym) lt (st-lt st)]
    (if (< i (cu/form-count lt)) (cu/form-nth lt i) (refuse! (str "local " sym " past the frame's " (cu/form-count lt) " locals")))))

(defn- st-ret "a kernel fn's return type (`wasm/return`'s hint), nil for :none or a frame" [st] (cu/form-nth-or st 5 nil))
(defn- st-tags "a kernel fn's module's tags, by name in tag-index order (`wasm/throw`)" [st] (cu/form-nth-or st 6 (cu/dsl-list0)))
(defn- st-tagps "each tag's param types, at its index" [st] (cu/form-nth-or st 7 (cu/dsl-list0)))
(defn- st-ks? "K1: this kernel fn's plain data-memory ops go through the ks.vs shims (transpile.vs ks-lower?)" [st]
  (if (cu/form-nth-or st 8 nil) true false))

(defn- st-mx "a kernel fn's module context (U4.4-S2): ((globals: (name type) …) (declared types: (name typeidx params
   ret) …) (tables by name, in table-index order) tags tagps); empty for a frame or a port with none" [st]
  (cu/form-nth-or st 9 (cu/dsl-list3 (cu/dsl-list0) (cu/dsl-list0) (cu/dsl-list0))))

(defn- mx-row "the row named sym of the context's part k (0 globals, 1 types) with its index, refused when none" [st k sym what]
  (let [rs (cu/form-nth (st-mx st) k)
        i (loop [i 0] (cond (>= i (cu/form-count rs)) -1 (= (cu/form-nth (cu/form-nth rs i) 0) sym) i :else (recur (inc i))))]
    (if (< i 0) (refuse! (str what " " sym)) (cu/dsl-list2 i (cu/form-nth rs i)))))

(defn- fn-row "the (funcidx params ret) row of a callee symbol, nil when the module has none" [st sym]
  (let [i (cu/form-index-of (st-fs st) sym)] (if (< i 0) nil (cu/form-nth (st-fr st) i))))

;; ══ REGION heads ═════════════════════════════════════════════════════════════════════════════════════════════════

(defn- head? [form h] (and (cu/dsl-form? form) (> (cu/form-count form) 0) (= (cu/form-nth form 0) h)))

(defn- number-form?
  "a literal — tested by exclusion over the surface's atoms: `number?` crashes in a member, so a form that is no list,
   symbol, vector (or vector form), map, string or keyword (js-string? holds of the last two) and not nil is the number"
  [x]
  (not (or (nil? x) (symbol? x) (cu/dsl-form? x) (cu/vec-form? x) (map? x) (js-string? x))))

;; vs-to-wat's no-fall-through ops (transpile.vs no-fall-through-ops): a `do`'s, a let's and a loop's result type is its
;; last form's that is not one of these
(defn- no-fall-through? [form]
  (and (cu/dsl-form? form)
       (let [h (cu/form-nth form 0)]
         (or (= h 'wasm/br) (= h 'wasm/br-if) (= h 'wasm/br-table) (= h 'wasm/return) (= h 'wasm/unreachable)
             (= h 'wasm/set!) (= h 'wasm/set-all!) (= h 'wasm/drop) (= h 'wasm/nop) (= h 'wasm/throw)
             (= h 'wasm/i32-store) (= h 'wasm/i64-store) (= h 'wasm/f32-store) (= h 'wasm/f64-store)
             (= h 'wasm/i32-store8) (= h 'wasm/i32-store16) (= h 'wasm/i64-store32) (= h 'wasm/atomic-store) (= h 'wasm/v128-store)
             (= h 'wasm/i64-store8) (= h 'wasm/i64-store16)
             (= h 'wasm/global-set)))))

(defn- typed? "the form carries a `:- T` annotation after its `skip` leading args" [form skip]
  (= (cu/form-nth-or form (+ 1 skip) nil) :-))

(defn- typed-type "the annotation's type, nil for :none" [form skip]
  (let [t (cu/form-nth form (+ 2 skip))] (if (= t :none) nil t)))

(defn- body-start "the index of the first form after the leading args and the annotation, if any" [form skip]
  (if (typed? form skip) (+ 3 skip) (+ 1 skip)))

(declare ftype)

(defn- fall-through-type
  "transpile.vs body-fall-through-type over form's elements from index start: the type of the last one that falls
   through, dflt when there is none"
  [st form start hint dflt]
  (if (<= (cu/form-count form) start)
    dflt
    (loop [i (- (cu/form-count form) 1)]
      (cond (< i start) nil
            (no-fall-through? (cu/form-nth form i)) (recur (dec i))
            :else (ftype st (cu/form-nth form i) hint)))))

(defn- if-type
  "an untyped (wasm/if c a b)'s type as transpile.vs parse-if-inferred gives it: a bare-literal arm takes the other
   arm's type; an arm that never falls through does not type the if when the other does; else the arms' shared type"
  [st form hint]
  (if (= (cu/form-count form) 3)
    nil                          ;; (wasm/if c t): parse-if-inferred's `nil` else, a void if (MEASURED 2026-12-08: read past
                                 ;; the form, kernel rb_assoc's one-armed if trapped the encoder, unreachable)
  (let [a (cu/form-nth form 2) b (cu/form-nth form 3)
        ta (if (and (number-form? a) (not (number-form? b))) (ftype st a (or (ftype st b hint) hint)) (ftype st a hint))
        tb (if (and (number-form? b) (not (number-form? a))) (ftype st b (or ta hint)) (ftype st b hint))
        pa (no-fall-through? a) pb (no-fall-through? b)]
    (cond (and pa (not pb)) tb
          (and pb (not pa)) ta
          :else (let [w (widen ta tb)] (if (and (nil? w) (not (and (nil? ta) (nil? tb)))) (refuse! "wasm/if: arm types disagree") w))))))

(defn- cond-if
  "(wasm/cond t1 e1 … :else e) as the right-nested (wasm/if t1 e1 (wasm/if …)) transpile.vs parse-cond builds (U4.4-S2)"
  [form]
  (let [nc (- (cu/form-count form) 1)]
    (when (not (= (cu/form-nth form (- nc 1)) :else)) (refuse! "wasm/cond: the last clause is not :else"))
    (loop [i (- nc 4) built (cu/form-nth form nc)]
      (if (< i 0)
        built
        (recur (- i 2) (cu/dsl-list4 'wasm/if (cu/form-nth form (+ i 1)) (cu/form-nth form (+ i 2)) built))))))

(defn- tt-skip "a wasm/try-table's leading args: 1 with its own label, else 0" [form] (if (symbol? (cu/form-nth form 1)) 1 0))

(defn- void?
  "transpile.vs void?: the form pushes no value (a statement, an untyped block / if / loop, a do or let ending in one)"
  [st form hint]
  (if (not (cu/dsl-form? form))
    false
    (let [h (cu/form-nth form 0) n (cu/form-count form)]
      (cond
        (no-fall-through? form) true
        (= h 'wasm/block) (not (typed? form 1))
        (= h 'wasm/when) true
        (= h 'wasm/if) (if (typed? form 0) (nil? (typed-type form 0)) (nil? (if-type st form hint)))
        (= h 'wasm/loop) (if (typed? form 1) (nil? (typed-type form 1)) (nil? (fall-through-type st form 2 hint nil)))
        (= h 'wasm/do) (if (= n 1) true (void? st (cu/form-nth form (- n 1)) hint))
        (= h 'wasm/let) (void? st (cu/form-nth form (- n 1)) hint)
        (or (= h 'wasm/memory-fill) (= h 'wasm/memory-copy)) true   ;; U4.4-S1: the kernel's bulk-memory statements
        (= h 'wasm/atomic-fence) true                                  ;; the kernel's fence (tally.vs, mesh.vs)
        (= h 'wasm/cond) (void? st (cond-if form) hint)               ;; U4.4-S2
        (= h 'wasm/try-table) (let [k (tt-skip form)] (if (typed? form k) (nil? (typed-type form k)) true))
        :else (let [r (fn-row st h)] (and (not (nil? r)) (nil? (cu/form-nth r 2))))))))   ;; a call of a :none fn

;; the opcode tables answer one scalar each: (by-type t i32 i64 f32 f64) picks an op's opcode at a type, 0 where the
;; type has no such instruction
(defn- by-type [t a b c d]
  (cond (= t :i32) a (= t :i64) b (= t :f32) c (= t :f64) d :else 0))

(defn- binop? "transpile.vs bin-arith-ops, bin-signed-ops, bin-unsigned-ops" [h]
  (or (= h 'wasm/+) (= h 'wasm/-) (= h 'wasm/*) (= h 'wasm/div) (= h 'wasm/div-u) (= h 'wasm/rem) (= h 'wasm/rem-u)
      (= h 'wasm/bit-and) (= h 'wasm/bit-or) (= h 'wasm/bit-xor) (= h 'wasm/shl) (= h 'wasm/shr) (= h 'wasm/shr-u)
      (= h 'wasm/and) (= h 'wasm/or) (= h 'wasm/rotl) (= h 'wasm/rotr)))   ;; U4.4-S2: transpile.vs's `and` / `or` are i32.and / i32.or

(defn- binop-opcode [h t]
  (cond (= h 'wasm/+) (by-type t 0x6a 0x7c 0x92 0xa0) (= h 'wasm/-) (by-type t 0x6b 0x7d 0x93 0xa1)
        (= h 'wasm/*) (by-type t 0x6c 0x7e 0x94 0xa2) (= h 'wasm/div) (by-type t 0x6d 0x7f 0x95 0xa3)
        (= h 'wasm/div-u) (by-type t 0x6e 0x80 0 0) (= h 'wasm/rem) (by-type t 0x6f 0x81 0 0)
        (= h 'wasm/rem-u) (by-type t 0x70 0x82 0 0) (= h 'wasm/bit-and) (by-type t 0x71 0x83 0 0)
        (= h 'wasm/bit-or) (by-type t 0x72 0x84 0 0) (= h 'wasm/bit-xor) (by-type t 0x73 0x85 0 0)
        (= h 'wasm/shl) (by-type t 0x74 0x86 0 0) (= h 'wasm/shr) (by-type t 0x75 0x87 0 0)
        (= h 'wasm/shr-u) (by-type t 0x76 0x88 0 0)
        (= h 'wasm/and) (by-type t 0x71 0x83 0 0) (= h 'wasm/or) (by-type t 0x72 0x84 0 0)
        (= h 'wasm/rotl) (by-type t 0x77 0x89 0 0)
        (= h 'wasm/rotr) (by-type t 0x78 0x8a 0 0)
        :else 0))

(defn- cmp? "transpile.vs cmp-ops, cmp-unsigned-ops" [h]
  (or (= h 'wasm/=) (= h 'wasm/not=) (= h 'wasm/<) (= h 'wasm/>) (= h 'wasm/<=) (= h 'wasm/>=)
      (= h 'wasm/<u) (= h 'wasm/>u) (= h 'wasm/<=u) (= h 'wasm/>=u)))

(defn- cmp-opcode [h t]
  (cond (= h 'wasm/=) (by-type t 0x46 0x51 0x5b 0x61) (= h 'wasm/not=) (by-type t 0x47 0x52 0x5c 0x62)
        (= h 'wasm/<) (by-type t 0x48 0x53 0x5d 0x63) (= h 'wasm/>) (by-type t 0x4a 0x55 0x5e 0x64)
        (= h 'wasm/<=) (by-type t 0x4c 0x57 0x5f 0x65) (= h 'wasm/>=) (by-type t 0x4e 0x59 0x60 0x66)
        (= h 'wasm/<u) (by-type t 0x49 0x54 0 0) (= h 'wasm/>u) (by-type t 0x4b 0x56 0 0)
        (= h 'wasm/<=u) (by-type t 0x4d 0x58 0 0) (= h 'wasm/>=u) (by-type t 0x4f 0x5a 0 0)
        :else 0))

(defn- op! "the opcode op at type t, refused when the type has none" [st op t]
  (if (= op 0) (refuse! (str "no instruction for this op at type " t)) (wb/wasm-buffer-byte (st-mb st) op)))

;; the one-operand ops the backend writes (vs.wasm.types/numeric-unary-ops and transpile.vs's conversion parsers):
;; the operand's type, the result's, the opcode (a 0xfc-prefixed one as 0xfc00 + its index)
(defn- unary-in [h]
  (cond (or (= h 'wasm/f64-convert-i32) (= h 'wasm/i64-extend-i32-s) (= h 'wasm/i64-extend-i32-u)
            (= h 'wasm/f64-convert-i32-u) (= h 'wasm/i32-ctz)
            (= h 'wasm/i32-clz) (= h 'wasm/i32-popcnt) (= h 'wasm/i32-extend8-s) (= h 'wasm/f32-reinterpret-i32)) :i32
        (or (= h 'wasm/i32-wrap-i64) (= h 'wasm/f64-convert-i64) (= h 'wasm/f64-reinterpret-i64)
            (= h 'wasm/i64-ctz) (= h 'wasm/i64-popcnt) (= h 'wasm/i64-clz) (= h 'wasm/f64-convert-i64-u)) :i64
        (or (= h 'wasm/i32-trunc-f64-s) (= h 'wasm/i32-trunc-sat-f64-s) (= h 'wasm/i64-trunc-sat-f64-s) (= h 'wasm/f64-trunc)
            (= h 'wasm/f64-neg) (= h 'wasm/f64-abs) (= h 'wasm/f64-floor) (= h 'wasm/f64-ceil) (= h 'wasm/f64-sqrt)
            (= h 'wasm/f64-nearest) (= h 'wasm/f32-demote-f64) (= h 'wasm/i64-reinterpret-f64) (= h 'wasm/i64-trunc-f64)
            (= h 'wasm/i64-trunc-f64-u)) :f64
        (or (= h 'wasm/f64-promote-f32) (= h 'wasm/i32-reinterpret-f32)) :f32
        :else nil))

(defn- unary-out [h]
  (cond (or (= h 'wasm/f64-convert-i32) (= h 'wasm/f64-trunc) (= h 'wasm/f64-neg) (= h 'wasm/f64-abs)
            (= h 'wasm/f64-floor) (= h 'wasm/f64-ceil) (= h 'wasm/f64-sqrt)
            (= h 'wasm/f64-convert-i64) (= h 'wasm/f64-reinterpret-i64)
            (= h 'wasm/f64-convert-i32-u) (= h 'wasm/f64-convert-i64-u) (= h 'wasm/f64-nearest) (= h 'wasm/f64-promote-f32)) :f64
        (or (= h 'wasm/i64-trunc-sat-f64-s) (= h 'wasm/i64-extend-i32-s) (= h 'wasm/i64-extend-i32-u)
            (= h 'wasm/i64-ctz) (= h 'wasm/i64-popcnt) (= h 'wasm/i64-clz)
            (= h 'wasm/i64-reinterpret-f64) (= h 'wasm/i64-trunc-f64) (= h 'wasm/i64-trunc-f64-u)) :i64
        (or (= h 'wasm/f32-demote-f64) (= h 'wasm/f32-reinterpret-i32)) :f32
        :else :i32))

(defn- unary-opcode [h]
  (cond (= h 'wasm/f64-convert-i32) 0xb7 (= h 'wasm/i32-trunc-f64-s) 0xaa (= h 'wasm/i32-trunc-sat-f64-s) 0xfc02
        (= h 'wasm/i64-trunc-sat-f64-s) 0xfc06 (= h 'wasm/i32-wrap-i64) 0xa7 (= h 'wasm/f64-trunc) 0x9d
        (= h 'wasm/f64-neg) 0x9a (= h 'wasm/f64-abs) 0x99 (= h 'wasm/f64-floor) 0x9c (= h 'wasm/f64-ceil) 0x9b
        (= h 'wasm/i64-extend-i32-s) 0xac (= h 'wasm/i64-extend-i32-u) 0xad     ;; THE UNBOXED RUNG (jit_wasm.vs): the long conversions
        (= h 'wasm/f64-convert-i64) 0xb9 (= h 'wasm/f64-reinterpret-i64) 0xbf
        (= h 'wasm/i64-ctz) 0x7a (= h 'wasm/i64-popcnt) 0x7b (= h 'wasm/i64-clz) 0x79   ;; the bit counts (jit_wasm.vs, E4)
        (= h 'wasm/i32-ctz) 0x68   ;; W9 Phase F: the scan16 twins' mask position (i32.ctz; 0x67 is clz — round-trip caught it)
        (= h 'wasm/i32-clz) 0x67 (= h 'wasm/i32-popcnt) 0x69 (= h 'wasm/i32-extend8-s) 0xc0   ;; the kernel's (vs.wasm.types numeric-unary-ops)
        ;; U4.4-S2, the kernel's (vs.wasm.types numeric-unary-ops; transpile.vs parse-i64-trunc-f64 is i64.trunc_f64_s)
        (= h 'wasm/f64-convert-i32-u) 0xb8 (= h 'wasm/f64-convert-i64-u) 0xba (= h 'wasm/f64-nearest) 0x9e
        (= h 'wasm/f32-demote-f64) 0xb6 (= h 'wasm/f64-promote-f32) 0xbb (= h 'wasm/i64-reinterpret-f64) 0xbd
        (= h 'wasm/i64-trunc-f64) 0xb0 (= h 'wasm/i64-trunc-f64-u) 0xb1
        (= h 'wasm/i32-reinterpret-f32) 0xbc (= h 'wasm/f32-reinterpret-i32) 0xbe   ;; vs.wasm.types: ks_load_f32 / ks_store_f32
        :else 0x9f))                                       ;; f64-sqrt

;; the SIMD family (prefix 0xfd; W9 Phase F). The sub-opcodes are the §4.0 probe's measured
;; bytes (wabt 1.0.39 objdump of the assembled forms; LANDING-F probes/PROBE-40.md) — two of
;; the design's from-memory values were wrong (v128.or is 80 not 81; i8x16.bitmask is 100
;; not 96), which is why the probe ran first.
(defn- simd-in [h]
  (cond (= h 'wasm/i8x16-splat) :i32
        (= h 'wasm/i8x16-bitmask) :v128
        :else nil))
(defn- simd-out [h]
  (cond (= h 'wasm/i8x16-splat) :v128
        (= h 'wasm/i8x16-bitmask) :i32
        :else nil))
(defn- simd-subop [h]
  (cond (= h 'wasm/i8x16-splat) 15
        (= h 'wasm/i8x16-bitmask) 100
        :else 0))
(defn- simd-binop-subop [h]
  (cond (= h 'wasm/i8x16-eq) 35
        (= h 'wasm/v128-or) 80
        :else 0))

(defn- float-binop [h]                                  ;; vs.wasm.types/numeric-binary-ops at f64
  (cond (= h 'wasm/f64-max) 0xa5 (= h 'wasm/f64-min) 0xa4 :else 0))

;; the loads and stores (transpile.vs load-store-specs): the value's type, the opcode (0 for neither), its natural
;; alignment's log2
(defn- load-opcode [h]
  (cond (= h 'wasm/i32-load) 0x28 (= h 'wasm/i32-load8-u) 0x2d (= h 'wasm/f64-load) 0x2b (= h 'wasm/i32-load8-s) 0x2c
        (= h 'wasm/i32-load16-u) 0x2f (= h 'wasm/i32-load16-s) 0x2e
        (= h 'wasm/i64-load) 0x29                           ;; L20 C5: the memory arms inline (backend.vs d-mmap-op)
        (= h 'wasm/f32-load) 0x2a (= h 'wasm/i64-load32-u) 0x35   ;; U4.4-S2 (transpile.vs load-store-specs)
        ;; the i64 narrow loads (P, 2026-12-09): the kernel's ed25519.vs reads bytes and halves into i64s, and K-1's WAT-free
        ;; census refused its five users by these heads (`R 1866 ed_fe_unpack vs.wasm.encode: head wasm/i64-load16-u`)
        (= h 'wasm/i64-load8-s) 0x30 (= h 'wasm/i64-load8-u) 0x31 (= h 'wasm/i64-load16-s) 0x32 (= h 'wasm/i64-load16-u) 0x33
        (= h 'wasm/i64-load32-s) 0x34
        :else 0))

(defn- store-opcode [h]
  (cond (= h 'wasm/i32-store) 0x36 (= h 'wasm/f64-store) 0x39 (= h 'wasm/i32-store8) 0x3a (= h 'wasm/i32-store16) 0x3b
        (= h 'wasm/i64-store) 0x37 (= h 'wasm/i64-store32) 0x3e                          ;; L20 C5 (backend.vs d-mmap-store-op)
        (= h 'wasm/f32-store) 0x38                          ;; U4.4-S2
        (= h 'wasm/i64-store8) 0x3c (= h 'wasm/i64-store16) 0x3d   ;; the i64 narrow stores (ed25519.vs; load-opcode above)
        :else 0))

(defn- mem-type [op]
  (cond (or (= op 0x2b) (= op 0x39)) :f64
        (or (= op 0x29) (= op 0x37) (and (>= op 0x30) (<= op 0x35)) (= op 0x3c) (= op 0x3d) (= op 0x3e)) :i64
        (or (= op 0x2a) (= op 0x38)) :f32 :else :i32))

(defn- mem-align [op]
  (cond (or (= op 0x28) (= op 0x36) (= op 0x2a) (= op 0x34) (= op 0x35) (= op 0x38) (= op 0x3e)) 2 (or (= op 0x2b) (= op 0x39) (= op 0x29) (= op 0x37)) 3
        (or (= op 0x2f) (= op 0x2e) (= op 0x3b) (= op 0x32) (= op 0x33) (= op 0x3d)) 1 :else 0))

(defn- mem-opt
  "a load's / store's option k (:offset or :align) among the keyword pairs after its n operands, in either order
   (transpile.vs extract-kw-opts), nil when absent; any other option refused"
  [form n k]
  (let [c (cu/form-count form)]
    (loop [i (+ 1 n)]
      (if (>= i c)
        nil
        (let [x (cu/form-nth form i)]
          (cond (= x k) (cu/form-nth form (inc i))
                (or (= x :offset) (= x :align)) (recur (+ i 2))
                ;; `:memory <name>` names the module's one memory (kernel-assemble writes one memory import): memory 0,
                ;; whose memarg carries no index (wabt 1.0.39 writes it, flag 0x40, only when it is not 0); the kernel
                ;; spells it 2,772 times, `:memory data` (MEASURED 2026-12-08)
                (and (= x :memory) (symbol? (cu/form-nth-or form (inc i) nil))) (recur (+ i 2))
                :else (refuse! (str "memory op option " x))))))))

(defn- mem-offset "a load's / store's :offset after its n operands, 0 when none" [form n]
  (let [o (mem-opt form n :offset)] (if (nil? o) 0 o)))

(defn- mem-align-of
  "a load's / store's alignment immediate: log2 of its :align bytes (U4.4-S2: the kernel's `:align 1`), else the op's
   natural one"
  [form n op]
  (let [a (mem-opt form n :align)]
    (if (nil? a) (mem-align op) (loop [k 0 v 1] (if (>= v a) k (recur (inc k) (* v 2)))))))

;; ══ REGION types of forms (vs-to-wat's :type, for the hint a literal takes before it is written) ═════════════════════

(defn- lit-type [n hint]                                 ;; vs.wasm.types/infer-numeric over a number
  (if (nil? hint) (if (= n (bit-or n 0)) :i32 :f64) hint))   ;; integral: `integer?` trips in a member

(defn ftype
  "the type vs-to-wat gives form under hint (nil for a form that pushes nothing)"
  [st form hint]
  (cond
    (symbol? form) (local-type st form)
    (not (cu/dsl-form? form)) (if (number-form? form) (lit-type form hint) (refuse! (str "form " (pr-str form))))
    :else
    (let [h (cu/form-nth form 0)]
      (cond
        (no-fall-through? form) nil
        (or (cmp? h) (= h 'wasm/zero?)) :i32
        (binop? h) (let [a (cu/form-nth form 1) b (cu/form-nth form 2)]
                     (if (and (number-form? a) (not (number-form? b)))
                       (let [tb (ftype st b hint)] (widen (ftype st a tb) tb))
                       (let [ta (ftype st a hint)] (widen ta (ftype st b ta)))))
        (not (nil? (unary-in h))) (unary-out h)
        (> (float-binop h) 0) :f64
        (> (load-opcode h) 0) (mem-type (load-opcode h))
        (= h 'wasm/atomic-load) (cu/form-nth form 1)          ;; L20 C5: (wasm/atomic-load :i32|:i64 addr)
        (or (= h 'wasm/atomic-rmw-cas) (= h 'wasm/atomic-rmw-add) (= h 'wasm/atomic-rmw-sub)
            (= h 'wasm/atomic-rmw-and) (= h 'wasm/atomic-rmw-or) (= h 'wasm/atomic-rmw-xchg)) (cu/form-nth form 1)
        (= h 'wasm/f64-const) :f64
        (= h 'wasm/memory-size) :i32
        (= h 'wasm/global-get) (cu/form-nth (cu/form-nth (mx-row st 0 (cu/form-nth form 1) "global") 1) 1)   ;; U4.4-S2
        (= h 'wasm/i64-const) :i64
        (or (= h 'wasm/memory-grow) (= h 'wasm/atomic-wait) (= h 'wasm/atomic-notify)) :i32
        (= h 'wasm/cond) (ftype st (cond-if form) hint)
        (= h 'wasm/try-table) (let [k (tt-skip form)] (if (typed? form k) (typed-type form k) nil))
        (= h 'wasm/call-indirect) (cu/form-nth (cu/form-nth (mx-row st 1 (cu/form-nth form 2) "type") 1) 3)
        (= h 'wasm/typed-call) :i32                                       ;; U2 step 5a: the tag (enc-form!)
        (= h 'wasm/select) (ftype st (cu/form-nth form 1) hint)         ;; U4.4-S1: the kernel arms
        (or (= h 'wasm/memory-fill) (= h 'wasm/memory-copy) (= h 'wasm/atomic-fence)) nil
        (= h 'wasm/local-tee) (local-type st (cu/form-nth form 1))
        (= h 'wasm/if) (if (typed? form 0) (typed-type form 0) (if-type st form hint))
        (= h 'wasm/when) nil
        (= h 'wasm/block) (if (typed? form 1) (typed-type form 1) nil)
        (= h 'wasm/loop) (if (typed? form 1) (typed-type form 1) (fall-through-type st form 2 hint nil))
        (= h 'wasm/do) (fall-through-type st form 1 hint :i32)
        (= h 'wasm/let) (fall-through-type st form 2 hint :i32)
        :else (let [r (fn-row st h)] (if (nil? r) (refuse! (str "head " h)) (cu/form-nth r 2)))))))

;; ══ REGION the instructions ══════════════════════════════════════════════════════════════════════════════════════

(defn- b! [st x] (wb/wasm-buffer-byte (st-mb st) x))
(defn- uleb! [st n] (wb/wasm-buffer-uleb (st-mb st) n))
;; a PREFIXED opcode: the prefix byte, then the sub-opcode as a uleb (one byte for every
;; sub-opcode in use — all are < 128). The one emitter for the 0xfc rows (the saturating
;; truncations, held in the tables as 0xfc00 + index) and the 0xfd SIMD family.
(defn- pfx! [st pfx sub] (b! st pfx) (uleb! st sub))

(defn- label-depth "the br depth of label lbl: its distance from the end of the enclosing labels, innermost 0" [labels lbl]
  (let [top (- (cu/form-count labels) 1)]
    (loop [i top]
      (cond (< i 0) (refuse! (str "label " lbl " is not in scope"))
            (= (cu/form-nth labels i) lbl) (- top i)
            :else (recur (dec i))))))

(defn- hexf-of-text
  "a hex float's text `0x<hex digits>p<signed decimal>` as wabt reads it: the digits' integer times 2^exponent (U4.4-S2:
   program_runtime's `0x1p63`; exact while the digits fit 53 bits)"
  [v]
  (let [n (count v)
        pe (loop [i 2] (if (or (>= i n) (= (vs.core/rt-str-byte-at v i) 112)) i (recur (inc i))))
        m (loop [i 2 m 0.0] (if (>= i pe) m
                                (let [c (vs.core/rt-str-byte-at v i)]
                                  (recur (inc i) (+ (* m 16.0) (if (<= c 57) (- c 48) (if (<= c 70) (- c 55) (- c 87))))))))
        neg (and (< (inc pe) n) (= (vs.core/rt-str-byte-at v (inc pe)) 45))
        e (loop [i (if (and (< (inc pe) n) (or neg (= (vs.core/rt-str-byte-at v (inc pe)) 43))) (+ pe 2) (inc pe)) e 0]
            (if (>= i n) e (recur (inc i) (+ (* e 10) (- (vs.core/rt-str-byte-at v i) 48)))))]
    (when (>= pe n) (refuse! (str "f64 text " v)))
    (* m (wb/wasm-buffer-pow2 (if neg (- 0 e) e)))))

(defn- f64-of-text
  "the double wabt reads an f64.const's text as: nan, inf, -inf, or a decimal (vs.reader/vs-parse-float, correctly
   rounded); a number is itself"
  [v]
  (if (not (js-string? v))
    v
    (let [inf (wb/wasm-buffer-pow2 1024)]                ;; 2^1024 is +Infinity (wasm_builder.vs)
      (cond (= v "nan") (- inf inf)
            (= v "inf") inf
            (= v "-inf") (* -1.0 inf)
            (and (> (count v) 1) (= (subs v 0 1) "-")) (* -1.0 (f64-of-text (subs v 1)))   ;; -0 keeps its sign
            (and (> (count v) 2) (= (vs.core/rt-str-byte-at v 1) 120)) (hexf-of-text v)       ;; "0x1p63" (U4.4-S2)
            :else (rd/vs-parse-float v)))))

(defn- dec-limbs
  ;; the bytes read through the runtime's byte row, never `.charCodeAt` — an interop method call lowers to an h.c
  ;; import and DROP_HC drops the member, which as a new member has no template body (jit_wasm.vs:14450-14452)
  "the magnitude of the decimal integer text s (an optional leading -) as a list form of base-10,000 limbs, most
   significant first"
  [s]
  ;; the digits end at the first byte that is none: `str` of a BigInt keeps its `N` (MEASURED in the builder: 0N
  ;; wrote 30, 1N 40, 32N 350 — the N read as a digit of value 30)
  (let [a (if (= (vs.core/rt-str-byte-at s 0) 45) 1 0)
        n (loop [i a] (if (and (< i (count s)) (let [c (vs.core/rt-str-byte-at s i)] (and (>= c 48) (<= c 57)))) (recur (inc i)) i))
        w (- n a) h (- w (* 4 (bit-or (/ w 4) 0)))]
    (loop [i a lim (if (= h 0) (+ a 4) (+ a h)) v 0 ac (cu/acc)]
      (cond (>= i n) (cu/acc-list (cu/acc+ ac v))
            (= i lim) (recur i (+ lim 4) 0 (cu/acc+ ac v))
            :else (recur (inc i) lim (+ (* v 10) (- (vs.core/rt-str-byte-at s i) 48)) ac)))))

(defn- limbs-divmod
  "the limbs of a magnitude divided by 128 -> (quotient-limbs remainder)"
  [ls]
  (let [n (cu/form-count ls)]
    (loop [i 0 r 0 ac (cu/acc)]
      (if (>= i n)
        (cu/dsl-list2 (cu/acc-list ac) r)
        (let [x (+ (* r 10000) (cu/form-nth ls i)) q (bit-or (/ x 128) 0)]
          (recur (inc i) (- x (* q 128)) (cu/acc+ ac q)))))))

(defn- limbs-zero? [ls] (cu/form-every? (fn [x] (= x 0)) ls))
(defn- limbs-one? [ls] (let [n (cu/form-count ls)] (and (= (cu/form-nth ls (- n 1)) 1) (limbs-zero? (cu/form-range (- n 1) (fn [i] (cu/form-nth ls i)))))))
(defn- limbs-inc [ls]
  (let [n (cu/form-count ls)]
    (loop [i (- n 1) c 1 out (cu/dsl-list0)]
      (if (< i 0)
        (if (= c 0) out (cu/form-concat (cu/dsl-list1 c) out))
        (let [x (+ (cu/form-nth ls i) c)]
          (recur (dec i) (if (>= x 10000) 1 0) (cu/form-concat (cu/dsl-list1 (if (>= x 10000) (- x 10000) x)) out)))))))

(defn- sleb-dec!
  "the signed LEB128 of the integer whose decimal text is s — exact for any i64 (THE KERNEL ARMS: a BigInt literal,
   `0N`, is written by vs-to-wat as its decimal text). The value is (neg, magnitude m); a step writes v mod 128 (floor)
   and goes on with floor(v / 128): for v = -m that is -(ceil m/128), its byte (128 - m mod 128) mod 128"
  [st s]
  (loop [neg (= (vs.core/rt-str-byte-at s 0) 45) m (dec-limbs s)]
    (let [dm (limbs-divmod m) q (cu/form-nth dm 0) r (cu/form-nth dm 1)
          up (and neg (> r 0))
          b (if up (- 128 r) r)
          q (if up (limbs-inc q) q)
          sign (not (= (bit-and b 0x40) 0))
          qz (limbs-zero? q)]
      (if (or (and qz (not sign)) (and neg sign (limbs-one? q)))
        (b! st b)
        (do (b! st (bit-or b 0x80)) (recur (and neg (not qz)) q))))))

(defn- hex-bit
  "bit i of the 64-bit value whose hex text is s (`0x` and n digits, as wabt reads an i64.const: two's complement),
   bit 63 standing for every bit past it"
  [s n i]
  (let [i (if (> i 63) 63 i) d (- (- n 1) (bit-shift-right i 2))]
    (if (< d 0)
      0
      (let [c (vs.core/rt-str-byte-at s (+ 2 d)) v (if (<= c 57) (- c 48) (if (<= c 70) (- c 55) (- c 87)))]
        (bit-and (bit-shift-right v (bit-and i 3)) 1)))))

(defn- sleb-hex!
  "the signed LEB128 of the i64 whose hex text is s (U4.4-S2: `(wasm/i64-const \"0x…\")`), seven bits at a time from
   bit 0, ending at the first group past which every bit equals the group's top bit"
  [st s]
  (let [n (- (count s) 2)]
    (loop [i 0]
      (let [b (loop [j 0 b 0] (if (< j 7) (recur (inc j) (bit-or b (bit-shift-left (hex-bit s n (+ i j)) j))) b))
            sg (hex-bit s n (+ i 6))
            done (loop [j (+ i 7)] (cond (> j 63) true (not (= (hex-bit s n j) sg)) false :else (recur (inc j))))]
        (if done (b! st b) (do (b! st (bit-or b 0x80)) (recur (+ i 7))))))))

(defn- const! "a literal n at type t" [st n t]
  (cond (= t :i32) (wb/i32-const (st-mb st) n)
        (= t :f64) (wb/f64-const (st-mb st) (* n 1.0))
        (= t :i64) (do (b! st 0x42) (sleb-dec! st (str n)))
        :else (refuse! (str "a literal at type " t))))

(declare enc!)
(declare klet-rows)

(defn- seq!
  "form's elements from index start, one after another, as vs-to-wat writes a block's or a loop's body: each as it is,
   nothing dropped"
  [st form start hint labels]
  (let [n (cu/form-count form)]
    (loop [i start] (when (< i n) (enc! st (cu/form-nth form i) hint labels) (recur (inc i))))))

(defn- do!
  "form's elements from index start as vs-to-wat writes a `do`: a non-final one that pushes a value is dropped -> the
   do's type"
  [st form start hint labels]
  (let [n (cu/form-count form)]
    (loop [i start]
      (when (< i n)
        (let [f (cu/form-nth form i)]
          (enc! st f hint labels)
          (when (and (< i (- n 1)) (not (void? st f hint))) (b! st 0x1a))
          (recur (inc i)))))
    (fall-through-type st form start hint :i32)))

(defn- binop! [st form hint labels]
  (let [a (cu/form-nth form 1) b (cu/form-nth form 2)
        t (if (and (number-form? a) (not (number-form? b)))
            (let [tb (ftype st b hint)]                          ;; the literal takes the concrete side's type
              (enc! st a tb labels)
              (widen tb (enc! st b hint labels)))
            (let [ta (enc! st a hint labels)]
              (widen ta (enc! st b ta labels))))]
    (when (nil? t) (refuse! (str (cu/form-nth form 0) ": operand types disagree")))
    (op! st (binop-opcode (cu/form-nth form 0) t) t)
    t))

(defn- cmp! [st form labels]
  (let [a (cu/form-nth form 1) b (cu/form-nth form 2)
        t (if (and (number-form? a) (not (number-form? b)))   ;; parse-cmp-operands: no outer hint
            (let [tb (ftype st b nil)]
              (enc! st a tb labels)
              (widen tb (enc! st b nil labels)))
            (let [ta (enc! st a nil labels)]
              (widen ta (enc! st b ta labels))))]
    (when (nil? t) (refuse! (str (cu/form-nth form 0) ": operand types disagree")))
    (op! st (cmp-opcode (cu/form-nth form 0) t) t)
    :i32))

(defn- call! [st form labels]
  (let [r (fn-row st (cu/form-nth form 0))]
    (when (nil? r) (refuse! (str "head " (cu/form-nth form 0))))
    (let [ps (cu/form-nth r 1) na (- (cu/form-count form) 1)]
      (when (not (= na (cu/form-count ps))) (refuse! (str (cu/form-nth form 0) ": arity " na)))
      (loop [i 0] (when (< i na) (enc! st (cu/form-nth form (inc i)) (cu/form-nth ps i) labels) (recur (inc i))))
      (b! st 0x10)
      (uleb! st (cu/form-nth r 0))
      (cu/form-nth r 2))))

(defn- ks-call!
  "a call of the K1 shim named sym (a kernel import the module binds by that local name)"
  [st sym]
  (let [r (fn-row st sym)]
    (when (nil? r) (refuse! (str "K1: the module binds no " sym)))
    (b! st 0x10) (uleb! st (cu/form-nth r 0))))

(defn- ks-load-call!
  "a lowered load's shim call over the address on the stack (transpile.vs ks-load-call): the narrow and signed shapes
   extend the i32 shim's answer"
  [st op h]
  (cond (= op 0x28) (ks-call! st 'ks_load32)
        (= op 0x2d) (ks-call! st 'ks_load8)
        (= op 0x2c) (do (ks-call! st 'ks_load8) (b! st 0xc0))
        (= op 0x2f) (ks-call! st 'ks_load16)
        (= op 0x2e) (do (ks-call! st 'ks_load16) (b! st 0xc1))
        (= op 0x29) (ks-call! st 'ks_load64)
        (= op 0x2b) (ks-call! st 'ks_load_f64)
        (= op 0x2a) (ks-call! st 'ks_load_f32)
        (= op 0x35) (do (ks-call! st 'ks_load32) (b! st 0xad))   ;; $ks_load64:32u: the i32 shim, i64.extend_i32_u
        (= op 0x31) (do (ks-call! st 'ks_load8) (b! st 0xad))    ;; transpile.vs $ks_load64:8u / :16u / :8s / :16s / :32s
        (= op 0x33) (do (ks-call! st 'ks_load16) (b! st 0xad))
        (= op 0x30) (do (ks-call! st 'ks_load8) (b! st 0xc0) (b! st 0xac))
        (= op 0x32) (do (ks-call! st 'ks_load16) (b! st 0xc1) (b! st 0xac))
        (= op 0x34) (do (ks-call! st 'ks_load32) (b! st 0xac))
        :else (refuse! (str "K1: load " h))))

(defn- ks-store-call!
  "a lowered store's shim call over the address and value on the stack (transpile.vs ks-store-call)"
  [st op h]
  (cond (= op 0x36) (ks-call! st 'ks_store32)
        (= op 0x3a) (ks-call! st 'ks_store8)
        (= op 0x3b) (ks-call! st 'ks_store16)
        (= op 0x37) (ks-call! st 'ks_store64)
        (= op 0x3e) (do (b! st 0xa7) (ks-call! st 'ks_store32))   ;; transpile.vs $ks_store64:32: the i32 shim over the wrapped value
        (= op 0x3c) (do (b! st 0xa7) (ks-call! st 'ks_store8))    ;; transpile.vs $ks_store64:8 / :16
        (= op 0x3d) (do (b! st 0xa7) (ks-call! st 'ks_store16))
        (= op 0x39) (ks-call! st 'ks_store_f64)
        (= op 0x38) (ks-call! st 'ks_store_f32)
        :else (refuse! (str "K1: store " h))))

;; K1 INLINE (transpile.vs emit :mem-load / :mem-store, 2026-10-29): in a module that defines KS_ON_G (the kernel) a
;; lowered access reads the flag inline — off, the plain access over the folded address; on, the shim. MEASURED without
;; it (2026-12-08, the K-1 probe pair 0194eab351deda84 against 358502397c1a0ff0, speed probe under callgrind): every
;; kernel access called its shim — ks_load32 alone 8.9M calls from one row — and THE SPEED GATE read 1.13-1.22.
;; ki: nil, or (the stores' ordinal cell, their temporaries' names in registration order)
(defn- st-ki [st] (cu/form-nth-or st 10 nil))

(defn- ks-on! "global.get KS_ON_G" [st]
  (let [r (mx-row st 0 'KS_ON_G "global")] (b! st 0x23) (uleb! st (cu/form-nth r 0))))

(defn- ks-ptr!
  "a K1 shim's address: the pointer, the :offset folded in with i32.add (transpile.vs ks-ptr-str)"
  [st form n labels]
  (enc! st (cu/form-nth form 1) :i32 labels)
  (let [o (mem-opt form n :offset)]                    ;; present, even `:offset 0`, is folded (transpile.vs: a truthy 0)
    (when (not (nil? o))
      (b! st 0x41) (wb/wasm-buffer-sleb (st-mb st) o) (b! st 0x6a))))

(defn- enc-form!
  "write form's instructions under hint (the type its context expects) and labels (the enclosing labels, innermost
   last; nil for an if's or a when's scope) -> its type"
  [st form hint labels]
  (cond
    (symbol? form) (do (b! st 0x20) (uleb! st (local-index st form)) (local-type st form))
    (not (cu/dsl-form? form))
    (if (number-form? form) (let [t (lit-type form hint)] (const! st form t) t) (refuse! (str "form " (pr-str form))))
    :else
    (let [h (cu/form-nth form 0)]
      (cond
        (= h 'wasm/if)                                   ;; (wasm/if :- T c t e) · (wasm/if c t e), its type inferred
        (let [typed (typed? form 0)
              k (if typed 3 1)
              t (if typed (typed-type form 0) (if-type st form hint))
              ls (cu/form-conj labels nil)]
          (cond
            ;; (wasm/if c t): transpile.vs's void if with no (else …) — wasm/when's bytes
            (and (not typed) (= (cu/form-count form) 3))
            (do (enc! st (cu/form-nth form 1) :i32 labels)
                (b! st 0x04) (b! st 0x40)
                (enc! st (cu/form-nth form 2) hint ls)
                (b! st 0x0b)
                nil)
            (not (= (cu/form-count form) (+ k 3))) (refuse! "wasm/if takes a test and two arms")
            :else
            (do (enc! st (cu/form-nth form k) :i32 labels)
                (b! st 0x04) (b! st (bt-byte t))
                (enc! st (cu/form-nth form (+ k 1)) t ls)
                (b! st 0x05)
                (enc! st (cu/form-nth form (+ k 2)) t ls)
                (b! st 0x0b)
                t)))
        (and (> (load-opcode h) 0) (st-ks? st))    ;; K1: transpile.vs ks-load-shim, op for op
        (let [op (load-opcode h) t (mem-type op)]
          (if (nil? (st-ki st))
            ;; THE PORT'S INLINE TEST (P, 2026-12-08; transpile.vs ks-port-flag, emit :mem-load): a lowered module that
            ;; does not define KS_ON_G (the five kernel ports). `block (result T)`, the address into the fn's `__ksp`, the
            ;; shared enable word (header slot 480) read raw, and `if (result T)` the shim call over `__ksp` `else` the
            ;; plain load over it (its :offset folded, so none of its own). The address is written inside the block, so
            ;; its labels gain that block (a `br` in it keeps its depth)
            (let [k (local-index st '__ksp)]
              (b! st 0x02) (b! st (bt-byte t))
              (ks-ptr! st form 1 (cu/form-conj labels nil))
              (b! st 0x21) (uleb! st k)
              (b! st 0x41) (b! st 0x00) (b! st 0x28) (uleb! st 2) (uleb! st 480)
              (b! st 0x04) (b! st (bt-byte t))
              (b! st 0x20) (uleb! st k)
              (cond (= op 0x28) (ks-call! st 'ks_load32)
                    (= op 0x2d) (ks-call! st 'ks_load8)
                    (= op 0x2c) (do (ks-call! st 'ks_load8) (b! st 0xc0))
                    (= op 0x2f) (ks-call! st 'ks_load16)
                    (= op 0x2e) (do (ks-call! st 'ks_load16) (b! st 0xc1))
                    (= op 0x29) (ks-call! st 'ks_load64)
                    (= op 0x2b) (ks-call! st 'ks_load_f64)
                    (= op 0x2a) (ks-call! st 'ks_load_f32)
                    (= op 0x35) (do (ks-call! st 'ks_load32) (b! st 0xad))   ;; $ks_load64:32u: the i32 shim, i64.extend_i32_u
                    (= op 0x31) (do (ks-call! st 'ks_load8) (b! st 0xad))    ;; transpile.vs $ks_load64:8u / :16u / :8s / :16s / :32s
                    (= op 0x33) (do (ks-call! st 'ks_load16) (b! st 0xad))
                    (= op 0x30) (do (ks-call! st 'ks_load8) (b! st 0xc0) (b! st 0xac))
                    (= op 0x32) (do (ks-call! st 'ks_load16) (b! st 0xc1) (b! st 0xac))
                    (= op 0x34) (do (ks-call! st 'ks_load32) (b! st 0xac))
                    :else (refuse! (str "K1: load " h)))
              (b! st 0x05)
              (b! st 0x20) (uleb! st k)
              (b! st op) (uleb! st (mem-align-of form 1 op)) (uleb! st 0)
              (b! st 0x0b) (b! st 0x0b))
            ;; K1 INLINE (a module that defines KS_ON_G, the kernel): block (result t) · local.set $__ksp <address> ·
            ;; global.get KS_ON_G · if (result t) the shim over $__ksp else the plain load over $__ksp (its alignment,
            ;; offset 0: folded) · end · end
            (let [ti (local-index st "__ksp") ls (cu/form-conj labels nil)]
              (b! st 0x02) (b! st (bt-byte t))
              (ks-ptr! st form 1 ls)
              (b! st 0x21) (uleb! st ti)
              (ks-on! st)
              (b! st 0x04) (b! st (bt-byte t))
              (b! st 0x20) (uleb! st ti) (ks-load-call! st op h)
              (b! st 0x05)
              (b! st 0x20) (uleb! st ti) (b! st op) (uleb! st (mem-align-of form 1 op)) (uleb! st 0)
              (b! st 0x0b) (b! st 0x0b)))
          t)
        (> (load-opcode h) 0)
        (let [op (load-opcode h)]
          (enc! st (cu/form-nth form 1) :i32 labels)
          (b! st op) (uleb! st (mem-align-of form 1 op)) (uleb! st (mem-offset form 1))
          (mem-type op))
        ;; L20 C5: the seq-cst atomic loads — i32.atomic.load (0xfe 0x10, align 2) and i64.atomic.load (0xfe 0x11, align 3), natural
        ;; alignment as an atomic's immediate must be (backend.vs d-mmap-op, jit_wasm.vs w5-emit-mmap-op)
        (= h 'wasm/atomic-load)
        (let [t (cu/form-nth form 1)]
          (enc! st (cu/form-nth form 2) :i32 labels)
          (b! st 0xfe)
          (if (= t :i64) (do (b! st 0x11) (uleb! st 3)) (do (b! st 0x10) (uleb! st 2)))
          (uleb! st (mem-offset form 2))
          t)
        ;; L20 C5: the seq-cst stores and read-modify-writes the store / cas / add arms make — i32.atomic.store 0xfe 0x17, i64.atomic.store
        ;; 0xfe 0x18, i32.atomic.rmw.cmpxchg 0xfe 0x48, i32.atomic.rmw.add 0xfe 0x1e — each at its natural alignment
        (= h 'wasm/atomic-store)
        (let [t (cu/form-nth form 1)]
          (enc! st (cu/form-nth form 2) :i32 labels)
          (enc! st (cu/form-nth form 3) t labels)
          (b! st 0xfe)
          (if (= t :i64) (do (b! st 0x18) (uleb! st 3)) (do (b! st 0x17) (uleb! st 2)))
          (uleb! st (mem-offset form 3))
          nil)
        (= h 'wasm/atomic-rmw-cas)                   ;; i32 0xfe 0x48 · i64 0xfe 0x49 (THE KERNEL ARMS)
        (let [t (cu/form-nth form 1) w? (= t :i64)]
          (enc! st (cu/form-nth form 2) :i32 labels)
          (enc! st (cu/form-nth form 3) t labels)
          (enc! st (cu/form-nth form 4) t labels)
          (b! st 0xfe) (b! st (if w? 0x49 0x48)) (uleb! st (if w? 3 2)) (uleb! st (mem-offset form 4))
          t)
        (= h 'wasm/atomic-rmw-add)                   ;; i32 0xfe 0x1e · i64 0xfe 0x1f
        (let [t (cu/form-nth form 1) w? (= t :i64)]
          (enc! st (cu/form-nth form 2) :i32 labels)
          (enc! st (cu/form-nth form 3) t labels)
          (b! st 0xfe) (b! st (if w? 0x1f 0x1e)) (uleb! st (if w? 3 2)) (uleb! st (mem-offset form 3))
          t)
        (= h 'wasm/atomic-rmw-sub)                   ;; i32 0xfe 0x25 · i64 0xfe 0x26 (mesh.vs vs_worker_loop)
        (let [t (cu/form-nth form 1) w? (= t :i64)]
          (enc! st (cu/form-nth form 2) :i32 labels)
          (enc! st (cu/form-nth form 3) t labels)
          (b! st 0xfe) (b! st (if w? 0x26 0x25)) (uleb! st (if w? 3 2)) (uleb! st (mem-offset form 3))
          t)
        ;; the kernel's other read-modify-writes (tally.vs, eve.vs): i32/i64.atomic.rmw.and 0xfe 0x2c/0x2d, .or 0x33/0x34,
        ;; .xchg 0x41/0x42 — transpile.vs parse-atomic-rmw's (type ptr value, no option: offset 0), natural alignment
        (or (= h 'wasm/atomic-rmw-and) (= h 'wasm/atomic-rmw-or) (= h 'wasm/atomic-rmw-xchg))
        (let [t (cu/form-nth form 1) w? (= t :i64)]
          (enc! st (cu/form-nth form 2) :i32 labels)
          (enc! st (cu/form-nth form 3) t labels)
          (b! st 0xfe)
          (b! st (cond (= h 'wasm/atomic-rmw-and) (if w? 0x2d 0x2c) (= h 'wasm/atomic-rmw-or) (if w? 0x34 0x33) :else (if w? 0x42 0x41)))
          (uleb! st (if w? 3 2)) (uleb! st (mem-offset form 3))
          t)
        (= h 'wasm/atomic-fence) (do (b! st 0xfe) (b! st 0x03) (b! st 0x00) nil)   ;; atomic.fence 0xfe 0x03 0x00
        (cmp? h) (cmp! st form labels)
        (binop? h) (binop! st form hint labels)
        (= h 'wasm/zero?)
        (let [t (enc! st (cu/form-nth form 1) hint labels)]
          (b! st (cond (= t :i32) 0x45 (= t :i64) 0x50 :else (refuse! (str "wasm/zero? at type " t))))
          :i32)
        (= h 'wasm/do) (do! st form 1 hint labels)
        (= h 'wasm/set!)
        (let [x (cu/form-nth form 1)]
          (enc! st (cu/form-nth form 2) (local-type st x) labels)
          (b! st 0x21) (uleb! st (local-index st x))
          nil)
        (= h 'wasm/local-tee)
        (let [x (cu/form-nth form 1) t (local-type st x)]
          (enc! st (cu/form-nth form 2) t labels)
          (b! st 0x22) (uleb! st (local-index st x))
          t)
        (= h 'wasm/f64-const) (do (wb/f64-const (st-mb st) (f64-of-text (cu/form-nth form 1))) :f64)
        (= h 'wasm/unreachable) (do (b! st 0x00) nil)
        (= h 'wasm/drop) (do (enc! st (cu/form-nth form 1) hint labels) (b! st 0x1a) nil)
        (= h 'wasm/br) (do (b! st 0x0c) (uleb! st (label-depth labels (cu/form-nth form 1))) nil)
        (= h 'wasm/br-if)
        (do (enc! st (cu/form-nth form 2) :i32 labels)
            (b! st 0x0d) (uleb! st (label-depth labels (cu/form-nth form 1)))
            nil)
        (= h 'wasm/when)                                 ;; (wasm/when c body…)
        (let [ls (cu/form-conj labels nil)]
          (enc! st (cu/form-nth form 1) :i32 labels)
          (b! st 0x04) (b! st 0x40)
          (if (= (cu/form-count form) 3) (enc! st (cu/form-nth form 2) hint ls) (do! st form 2 hint ls))
          (b! st 0x0b)
          nil)
        (= h 'wasm/block)
        (let [lbl (cu/form-nth form 1) t (if (typed? form 1) (typed-type form 1) nil)]
          (b! st 0x02) (b! st (bt-byte t))
          (seq! st form (body-start form 1) hint (cu/form-conj labels lbl))
          (b! st 0x0b)
          t)
        (= h 'wasm/loop)
        (let [lbl (cu/form-nth form 1) s (body-start form 1)
              t (if (typed? form 1) (typed-type form 1) (fall-through-type st form s hint nil))]
          (b! st 0x03) (b! st (bt-byte t))
          (seq! st form s hint (cu/form-conj labels lbl))
          (b! st 0x0b)
          t)
        (= h 'wasm/set-all!)                             ;; (wasm/set-all! [x…] e…)
        (let [xs (cu/form-nth form 1) n (cu/form-count xs)]
          (when (not (= n (- (cu/form-count form) 2))) (refuse! "wasm/set-all!: as many values as locals"))
          (loop [i 0] (when (< i n) (enc! st (cu/form-nth form (+ 2 i)) (local-type st (cu/form-nth xs i)) labels) (recur (inc i))))
          (loop [i (- n 1)] (when (>= i 0) (b! st 0x21) (uleb! st (local-index st (cu/form-nth xs i))) (recur (dec i))))
          nil)
        (and (> (store-opcode h) 0) (st-ks? st))   ;; K1: transpile.vs ks-store-shim
        (let [op (store-opcode h) ki (st-ki st)]
          (if (nil? ki)
            (do (ks-ptr! st form 2 labels)
                (enc! st (cu/form-nth form 2) (mem-type op) labels)
                (ks-store-call! st op h))
            ;; K1 INLINE: this store's own $__ksp<k> / $__ksv<k> (the k-th it registered, before its operands', as
            ;; transpile.vs emit :mem-store does) · block · set both · global.get KS_ON_G · if the shim else the plain
            ;; store (its alignment, offset 0: folded) · end · end
            (let [oc (cu/form-nth ki 0) j (deref oc) pr (nth (cu/form-nth ki 1) j)
                  tp (local-index st (nth pr 0)) tv (local-index st (nth pr 1)) ls (cu/form-conj labels nil)]
              (reset! oc (inc j))
              (b! st 0x02) (b! st 0x40)
              (ks-ptr! st form 2 ls)
              (b! st 0x21) (uleb! st tp)
              (enc! st (cu/form-nth form 2) (mem-type op) ls)
              (b! st 0x21) (uleb! st tv)
              (ks-on! st)
              (b! st 0x04) (b! st 0x40)
              (b! st 0x20) (uleb! st tp) (b! st 0x20) (uleb! st tv) (ks-store-call! st op h)
              (b! st 0x05)
              (b! st 0x20) (uleb! st tp) (b! st 0x20) (uleb! st tv) (b! st op) (uleb! st (mem-align-of form 2 op)) (uleb! st 0)
              (b! st 0x0b) (b! st 0x0b)))
          nil)
        (> (store-opcode h) 0)
        (let [op (store-opcode h)]
          (enc! st (cu/form-nth form 1) :i32 labels)
          (enc! st (cu/form-nth form 2) (mem-type op) labels)
          (b! st op) (uleb! st (mem-align-of form 2 op)) (uleb! st (mem-offset form 2))
          nil)
        ;; ── the SIMD family (prefix 0xfd; W9 Phase F). v128.load / v128.store are memarg
        ;;    forms like load / store (align 0; a mem-opt :align N overrides, log2 as
        ;;    elsewhere). No ks_ row exists for a v128 access: under K1 the arms refuse
        ;;    rather than emit an unkeyed plain row.
        (= h 'wasm/v128-load)
        (if (st-ks? st)
          (refuse! "encode: wasm/v128-load has no keystream row (K1)")
          (do (enc! st (cu/form-nth form 1) :i32 labels)
              (pfx! st 0xfd 0) (uleb! st (if (nil? (mem-opt form 1 :align)) 4 (mem-align-of form 1 0))) (uleb! st (mem-offset form 1))
              :v128))
        (= h 'wasm/v128-store)
        (if (st-ks? st)
          (refuse! "encode: wasm/v128-store has no keystream row (K1)")
          (do (enc! st (cu/form-nth form 1) :i32 labels)
              (enc! st (cu/form-nth form 2) :v128 labels)
              (pfx! st 0xfd 11) (uleb! st (if (nil? (mem-opt form 2 :align)) 4 (mem-align-of form 2 0))) (uleb! st (mem-offset form 2))
              nil))
        ;; (wasm/v128-const b0 … b15): the 16 immediate bytes verbatim after the sub-opcode.
        (= h 'wasm/v128-const)
        (if (= (cu/form-count form) 17)
          (do (pfx! st 0xfd 12)
              (loop [i 1] (when (< i 17) (b! st (cu/form-nth form i)) (recur (inc i))))
              :v128)
          (refuse! "encode: wasm/v128-const takes exactly 16 byte operands"))
        (not (nil? (simd-in h)))
        (do (enc! st (cu/form-nth form 1) (simd-in h) labels)
            (pfx! st 0xfd (simd-subop h))
            (simd-out h))
        (> (simd-binop-subop h) 0)
        (do (enc! st (cu/form-nth form 1) :v128 labels)
            (enc! st (cu/form-nth form 2) :v128 labels)
            (pfx! st 0xfd (simd-binop-subop h))
            :v128)
        (= h 'wasm/memory-size) (do (b! st 0x3f) (b! st 0x00) :i32)
        (not (nil? (unary-in h)))
        (let [op (unary-opcode h)]
          (enc! st (cu/form-nth form 1) (unary-in h) labels)
          (if (> op 0xff) (pfx! st (bit-shift-right op 8) (bit-and op 0xff)) (b! st op))
          (unary-out h))
        (> (float-binop h) 0)
        (do (enc! st (cu/form-nth form 1) :f64 labels) (enc! st (cu/form-nth form 2) :f64 labels) (b! st (float-binop h)) :f64)
        (= h 'wasm/let)                                  ;; a let inside the body (U4.4-S2): its locals are the header's
        (let [rows (klet-rows (cu/form-nth form 1))     ;; (klet-collect); its non-zero sets, then its body, the whole one
              nr (cu/form-count rows)                    ;; `block (result T)` when it has a set and a value (emit :let)
              nz? (loop [i 0] (cond (>= i nr) false
                                    (let [v (cu/form-nth (cu/form-nth rows i) 2)] (not (and (number-form? v) (= v 0)))) true
                                    :else (recur (inc i))))
              wt (if nz? (ftype st form hint) nil)
              lb (if (nil? wt) labels (cu/form-conj labels nil))
              n (cu/form-count form)]
          (when (not (nil? wt)) (b! st 0x02) (b! st (bt-byte wt)))
          (loop [i 0]
            (when (< i nr)
              (let [r (cu/form-nth rows i) v (cu/form-nth r 2)]
                (when (not (and (number-form? v) (= v 0)))
                  (enc! st v (cu/form-nth r 1) lb)
                  (b! st 0x21) (uleb! st (local-index st (cu/form-nth r 0)))))
              (recur (inc i))))
          (let [t (loop [i 2 t nil]
                    (if (>= i n)
                      t
                      (let [f (cu/form-nth form i) last? (= i (- n 1))]
                        (if last?
                          (recur (inc i) (enc! st f (if (nil? wt) hint wt) lb))
                          (do (enc! st f nil lb) (when (not (void? st f nil)) (b! st 0x1a)) (recur (inc i) nil))))))]
            (if (nil? wt) t (do (b! st 0x0b) wt))))
        ;; THE KERNEL ARMS (U4.4-S1): what a kernel port's defns write and the backend never does — vs-to-wat's lowering
        ;; of each (transpile.vs), opcode for opcode
        (= h 'wasm/return)                               ;; (wasm/return) · (wasm/return x): x under the fn's return type
        (do (when (> (cu/form-count form) 1) (enc! st (cu/form-nth form 1) (st-ret st) labels))
            (b! st 0x0f)
            nil)
        (= h 'wasm/throw)                                ;; (wasm/throw tag x…): the operands under the tag's params
        (let [i (cu/form-index-of (st-tags st) (cu/form-nth form 1))
              ps (if (< i 0) (refuse! (str "tag " (cu/form-nth form 1))) (cu/form-nth (st-tagps st) i))
              n (- (cu/form-count form) 2)]
          (loop [k 0] (when (< k n) (enc! st (cu/form-nth form (+ 2 k)) (cu/form-nth-or ps k :i32) labels) (recur (inc k))))
          (b! st 0x08) (uleb! st i)
          nil)
        (= h 'wasm/select)                               ;; (wasm/select a b c): a, b under the hint, c an i32
        (let [t (enc! st (cu/form-nth form 1) hint labels)]
          (enc! st (cu/form-nth form 2) t labels)
          (enc! st (cu/form-nth form 3) :i32 labels)
          (b! st 0x1b)
          t)
        (= h 'wasm/memory-fill)                          ;; memory.fill 0 (0xfc 0x0b 0x00)
        (do (enc! st (cu/form-nth form 1) :i32 labels) (enc! st (cu/form-nth form 2) :i32 labels)
            (enc! st (cu/form-nth form 3) :i32 labels)
            (if (st-ks? st) (ks-call! st 'ks_fill) (do (b! st 0xfc) (b! st 0x0b) (b! st 0x00)))   ;; K1: ks_fill
            nil)
        ;; THE KERNEL ARMS (U4.4-S2, boot and program_runtime): vs-to-wat's lowering of each (transpile.vs), opcode for opcode
        (= h 'wasm/i64-const)                            ;; (wasm/i64-const "<decimal>" | "0x<hex>"): 0x42 sleb
        (let [v (cu/form-nth form 1) v (if (js-string? v) v (str v))]
          (b! st 0x42)
          (cond (= (vs.core/rt-str-byte-at v 1) 120) (sleb-hex! st v)                     ;; "0x…"
                (and (> (count v) 2) (= (vs.core/rt-str-byte-at v 2) 120)) (refuse! (str "wasm/i64-const " v))  ;; "-0x…"
                :else (sleb-dec! st v))
          :i64)
        (= h 'wasm/memory-grow)                          ;; memory.grow 0 (0x40 0x00)
        (do (enc! st (cu/form-nth form 1) :i32 labels) (b! st 0x40) (b! st 0x00) :i32)
        (= h 'wasm/cond) (enc! st (cond-if form) hint labels)
        (= h 'wasm/try-table)                            ;; (wasm/try-table [L] [:- T] [[:catch tag L1] [:catch-all L2] …] body…):
        (let [k (tt-skip form)                           ;; 0x1f bt, the clauses (their labels in the ENCLOSING scope), the
              lbl (if (= k 1) (cu/form-nth form 1) nil)  ;; body as a block's under the try-table's own label, end
              t (if (typed? form k) (typed-type form k) nil)
              ci (body-start form k)
              cs (cu/form-nth form ci)
              nc (cu/form-count cs)]
          (b! st 0x1f) (b! st (bt-byte t)) (uleb! st nc)
          (loop [i 0]
            (when (< i nc)
              (let [c (cu/form-nth cs i) kd (cu/form-nth c 0)]
                (cond (= kd :catch)
                      (let [ti (cu/form-index-of (st-tags st) (cu/form-nth c 1))]
                        (when (< ti 0) (refuse! (str "tag " (cu/form-nth c 1))))
                        (b! st 0x00) (uleb! st ti) (uleb! st (label-depth labels (cu/form-nth c 2))))
                      (= kd :catch-all) (do (b! st 0x02) (uleb! st (label-depth labels (cu/form-nth c 1))))
                      :else (refuse! (str "wasm/try-table clause " kd))))
              (recur (inc i))))
          (seq! st form (inc ci) hint (cu/form-conj labels lbl))
          (b! st 0x0b)
          t)
        (= h 'wasm/atomic-wait)                          ;; (wasm/atomic-wait :i32|:i64 ptr exp timeout): memory.atomic.wait32
        (let [t (cu/form-nth form 1)]                    ;; 0xfe 0x01 align 2 · wait64 0xfe 0x02 align 3, offset 0
          (enc! st (cu/form-nth form 2) :i32 labels) (enc! st (cu/form-nth form 3) t labels) (enc! st (cu/form-nth form 4) :i64 labels)
          (b! st 0xfe) (if (= t :i64) (do (b! st 0x02) (uleb! st 3)) (do (b! st 0x01) (uleb! st 2))) (uleb! st 0)
          :i32)
        (= h 'wasm/atomic-notify)                        ;; (wasm/atomic-notify ptr count): memory.atomic.notify 0xfe 0x00 align 2
        (do (enc! st (cu/form-nth form 1) :i32 labels) (enc! st (cu/form-nth form 2) :i32 labels)
            (b! st 0xfe) (b! st 0x00) (uleb! st 2) (uleb! st 0)
            :i32)
        ;; THE KERNEL ARMS (U4.4-S2, closures): the module context's globals, declared types and tables
        (= h 'wasm/global-get)                           ;; global.get <globalidx> (0x23)
        (let [r (mx-row st 0 (cu/form-nth form 1) "global")]
          (b! st 0x23) (uleb! st (cu/form-nth r 0))
          (cu/form-nth (cu/form-nth r 1) 1))
        (= h 'wasm/global-set)                           ;; (wasm/global-set g v): v at g's type, global.set <globalidx> (0x24)
        (let [r (mx-row st 0 (cu/form-nth form 1) "global")]
          (enc! st (cu/form-nth form 2) (cu/form-nth (cu/form-nth r 1) 1) labels)
          (b! st 0x24) (uleb! st (cu/form-nth r 0))
          nil)
        (= h 'wasm/call-indirect)                        ;; (wasm/call-indirect table type idx arg…): the args under the
        (let [r (cu/form-nth (mx-row st 1 (cu/form-nth form 2) "type") 1)   ;; type's params, then idx; 0x11 typeidx tableidx
              ps (cu/form-nth r 2)
              ti (cu/form-index-of (cu/form-nth (st-mx st) 2) (cu/form-nth form 1))
              n (- (cu/form-count form) 4)]
          (when (< ti 0) (refuse! (str "table " (cu/form-nth form 1))))
          (when (not (= n (cu/form-count ps))) (refuse! (str "wasm/call-indirect: arity " n)))
          (loop [k 0] (when (< k n) (enc! st (cu/form-nth form (+ 4 k)) (cu/form-nth ps k) labels) (recur (inc k))))
          (enc! st (cu/form-nth form 3) :i32 labels)
          (b! st 0x11) (uleb! st (cu/form-nth r 1)) (uleb! st ti)
          (cu/form-nth r 3))
        ;; (wasm/typed-call park fi sig arg… noff): THE TYPED CALL (U2 step 5a; vs.wasm.backend d-emit-typed-call) — the
        ;; args at the signature's valtypes, the name leaf, `call fi` (u.t:<sig>, an import write-uni-module! writes after the
        ;; callee table's), the payload set into the park; the tag is left -> :i32
        (= h 'wasm/typed-call)
        (let [ps (nth (cu/form-nth form 3) 0) n (count ps)]
          (when (not (= (cu/form-count form) (+ 5 n))) (refuse! (str "wasm/typed-call: arity " (- (cu/form-count form) 5))))
          (loop [k 0]
            (when (< k n)
              (let [p (nth ps k)]
                (enc! st (cu/form-nth form (+ 4 k)) (cond (= p "long") :i64 (= p "double") :f64 :else :i32) labels))
              (recur (inc k))))
          (enc! st (cu/form-nth form (+ 4 n)) :i32 labels)
          (b! st 0x10) (uleb! st (cu/form-nth form 2))
          (b! st 0x21) (uleb! st (local-index st (cu/form-nth form 1)))
          :i32)
        (= h 'wasm/memory-copy)                          ;; memory.copy 0 0 (0xfc 0x0a 0x00 0x00)
        (do (enc! st (cu/form-nth form 1) :i32 labels) (enc! st (cu/form-nth form 2) :i32 labels)
            (enc! st (cu/form-nth form 3) :i32 labels)
            (if (st-ks? st) (ks-call! st 'ks_copy) (do (b! st 0xfc) (b! st 0x0a) (b! st 0x00) (b! st 0x00)))   ;; K1: ks_copy
            nil)
        :else (call! st form labels)))))

;; ══ REGION the module ════════════════════════════════════════════════════════════════════════════════════════════

(defn enc!
  "enc-form!, with THE POSITION MARKS (the A5+A2+source-map collation): a form the backend gave its IR node's
   source-location record (vs.wasm.backend/rt-pos-link) is marked where its first byte goes, and the enclosing record
   put back where its last ends — vs.jit-wasm/rt-pos-enter / rt-pos-leave against mb's byte length, as the byte
   emitter marks the node. A form with no record marks nothing; no byte written depends on a mark"
  [st form hint labels]
  (if (cu/dsl-form? form)
    (let [mb (st-mb st)
          pm (jw/rt-pos-enter mb form)
          t (enc-form! st form hint labels)]
      (jw/rt-pos-leave mb pm)
      t)
    (enc-form! st form hint labels)))

(defn- sig-typeidx
  "an import's or the entry's signature as its index in the UNI frame's fixed type section (runtime_abi.vs
   wuni-functypes / -wide): (i32^k)->i32 for k in 0..9, (f64)->i32"
  [params ret]
  (when (not (= ret :i32)) (refuse! (str "a function returning " ret)))
  (let [k (cu/form-count params)]
    (cond (and (= k 1) (= (cu/form-nth params 0) :f64)) 2
          (not (cu/form-every? (fn [p] (= p :i32)) params)) (refuse! (str "signature " (pr-str params)))
          (<= k 7) (ra/wuni-arity-typeidx k)
          (= k 8) 9
          (= k 9) 10
          :else (refuse! (str "a function of " k " params")))))

(defn- import-row
  "(wasm/import m/n [params] :- ret) -> (m/n params ret)"
  [f]
  (let [s (cu/form-nth f 1) ps (cu/form-nth f 2)]
    (when (not (and (cu/vec-form? ps) (= (cu/form-nth f 3) :-))) (refuse! (str "import " (pr-str f))))
    (cu/dsl-list3 s ps (cu/form-nth f 4))))

;; THE ROW'S ENTRIES in the UNI frame (model-migration U2.4, R2/R3): under THE SESSION's exec, vs.wasm.backend/invoke-defns
;; appends `invoke-d0` … `invoke-d3` after `entry` (a module of arity <= 3) — the closure ABI's invoke.d<k>(cid, blk, a0 …
;; ak-1) -> i32, invoke.d<arity> calling $entry with its args, the other three `unreachable`. MEASURED before (THE SESSION
;; on dev image 5a7426b9, VS_UNI_FRAME=why): this writer took the LAST part for `entry` and every part between for an
;; import, so it refused every exec module (`UNI-GAP vs.wasm.encode: import (wasm/defn entry …)`): the roots fell to the
;; byte frames after UNI, and a body only UNI frames — a fn value called (u.W*), a closure made (u.C*: `try`, a local
;; `fn`) — gapped (`E … vs.jit-wasm/emit-gap`; a defn's call trapped). The entries are written as the byte frames write
;; theirs (runtime_abi.vs invoke-func-section / invoke-export-section / invoke-bodies): types (i32^(k+2))->i32, exports
;; "$entry" then "invoke.d0" … "invoke.d3" at nimp+1 … nimp+4, their bodies after $entry's in the code section.
(defn- entry-pos
  "the index of the module form's `(wasm/defn entry …)` part (the first wasm/defn), refused when there is none"
  [form nf]
  (loop [i 2]
    (cond (>= i nf) (refuse! "no entry defn")
          (head? (cu/form-nth form i) 'wasm/defn) i
          :else (recur (inc i)))))

(defn- invoke-name
  "the module-local name of invoke.d<k> (a literal symbol each, compared by =: a symbol's str is its marker string here)"
  [k]
  (cond (= k 0) 'invoke-d0 (= k 1) 'invoke-d1 (= k 2) 'invoke-d2 :else 'invoke-d3))

(defn- invoke-parts?
  "the parts after entry, at ei+1 … nf-1: none, or exactly invoke-d0 … invoke-d3 in order -> true when the four are there"
  [form ei nf]
  (let [n (- nf (+ ei 1))]
    (cond (= n 0) false
          (not (= n 4)) (refuse! (str (pr-str n) " parts after the entry defn"))
          :else (loop [k 0]
                  (if (> k 3)
                    true
                    (let [d (cu/form-nth form (+ ei (+ k 1)))]
                      (when (not (and (head? d 'wasm/defn) (= (cu/form-nth d 1) (invoke-name k))))
                        (refuse! (str "part " (pr-str (+ ei (+ k 1))) " is not invoke-d" (pr-str k))))
                      (recur (inc k))))))))

(defn- invoke-exports!
  "the export section: \"$entry\" at efi, \"invoke.d0\" … \"invoke.d3\" at efi+1 … efi+4 (one-byte indices: efi < 124)"
  [mb efi]
  (when (>= efi 124) (refuse! "an entry past funcidx 123 with the row's entries"))
  (wb/wasm-buffer-byte mb 0x07)
  (wb/wasm-buffer-byte mb 58)                                    ;; content: 1 + (1 + 6 + 2) + 4 x (1 + 9 + 2)
  (wb/wasm-buffer-byte mb 5)
  ;; the names as bytes, as wb/export-func-at and runtime_abi.vs invoke-export-section write them: name! takes letters and
  ;; digits only (MEASURED on the integrator's probe b46e3597: `UNI-GAP vs.wasm.encode: a name character "$"` x18)
  (wb/wasm-buffer-byte mb 6)
  (wb/wasm-buffer-byte mb 0x24) (wb/wasm-buffer-byte mb 0x65) (wb/wasm-buffer-byte mb 0x6e)   ;; "$en"
  (wb/wasm-buffer-byte mb 0x74) (wb/wasm-buffer-byte mb 0x72) (wb/wasm-buffer-byte mb 0x79)   ;; "try"
  (wb/wasm-buffer-byte mb 0) (wb/wasm-buffer-byte mb efi)
  (loop [k 0]
    (when (<= k 3)
      (wb/wasm-buffer-byte mb 9)
      (wb/wasm-buffer-byte mb 0x69) (wb/wasm-buffer-byte mb 0x6e) (wb/wasm-buffer-byte mb 0x76)   ;; "inv"
      (wb/wasm-buffer-byte mb 0x6f) (wb/wasm-buffer-byte mb 0x6b) (wb/wasm-buffer-byte mb 0x65)   ;; "oke"
      (wb/wasm-buffer-byte mb 0x2e) (wb/wasm-buffer-byte mb 0x64)                                 ;; ".d"
      (wb/wasm-buffer-byte mb (+ 48 k))
      (wb/wasm-buffer-byte mb 0) (wb/wasm-buffer-byte mb (+ efi (+ k 1)))
      (recur (inc k)))))

(defn- invoke-packed-body!
  "invoke.d1's body for a fn of four to eight params. Two callers reach it, told apart by the CLO block's capture count
   (blk @+16, read first: blk is always the row's own 'clo ' block — clo-invoke1 found the row through it):
   - THE SESSION'S CLOSURE of arity - 1 captures called with ONE argument (EVE-IN-LANDING-PLAN D6): its captures (+24 +
     4i) first, then a0 — Lane E's capture entry (invoke-bodies! below) at an arity past 3. MEASURED before
     (specs/eve-surface/probes/d6.vs; the dev image of 0bf7afd15f8981c7): every entry of a lifted closure whose captures
     + params pass 3 was `unreachable` but this packed one, so `(reduce (fn [acc x] (+ acc x a b)) 0 xs)` — two captures,
     two params — trapped the image; eve's type macros stopped THE SESSION there (and S2's, by the same trace shape);
   - Lane F's PACKED call (D0-32: the image's one convention for a 4-8-arg call — program-runtime $calln's and $vfn_acc's
     'pak ' block applied through clo-invoke1): a0 a 'pak ' block — its typekey @+0 (spelled (n|1) xor 1, as
     wb/i32-const-int spells an aligned constant), its count n @+16, the args RAW from +24 — whose n args and the block's
     c captures (local 3) fill the arity: param i is capture i (blk +24 + 4i) while i < c, else pack arg i - c, read
     at +24 + 4i from local 4 = a0 - 4c. This is the convention THE LINK's own closure rows keep (boot.vs $lk_rowfill's
     packed entry: the captures through clo-cap-at, then fnth(a0, j) for the call's argc): the pack holds the call's
     args, never the captures. MEASURED before (K6, usermanager's `vs run`, dev image 0c99f405cbacf26c-608b17a6a1adb8e4,
     a vs_trap backtrace): cohost.shim/dot's arity-4 closure (3 captures, 4 args) applied through `apply` reached this
     entry with a pack of 4 and trapped `unreachable` — only a pack of exactly arity (a capture-free fn) was served;
   anything else `unreachable`. The UNI frame's twin of vs.jit.runtime-abi/invoke-packed-body, byte for byte.
   66 + 24 x arity bytes (162 … 258: a two-byte size)"
  [mb efi arity]
  (let [size (+ 66 (* 24 arity))]
    (wb/wasm-buffer-byte mb (bit-or (bit-and size 0x7f) 0x80))
    (wb/wasm-buffer-byte mb (unsigned-bit-shift-right size 7))
    (let [b0 (wb/wasm-buffer-length mb)]
      (wb/wasm-buffer-bytes mb [0x01 0x02 0x7f                       ;; two i32 locals: 3 (c), 4 (a0 - 4c)
                                0x20 0x01 0x28 0x02 0x10 0x41])      ;; local.get 1 (blk) · i32.load @+16 (capc) · i32.const
      (wb/wasm-buffer-byte mb (- arity 1))
      (wb/wasm-buffer-bytes mb [0x46 0x04 0x7f])                     ;; i32.eq · if (result i32)
      (loop [i 0]
        (when (< i (- arity 1))
          (wb/wasm-buffer-bytes mb [0x20 0x01 0x28 0x02])            ;; local.get 1 · i32.load capture i @+24+4i
          (wb/wasm-buffer-byte mb (+ 24 (* 4 i)))
          (recur (inc i))))
      (wb/wasm-buffer-bytes mb [0x20 0x02 0x10])                     ;; local.get 2 (a0) · call $entry
      (wb/wasm-buffer-byte mb efi)
      (wb/wasm-buffer-bytes mb [0x05                                 ;; else: the packed call
                                0x20 0x01 0x28 0x02 0x10 0x21 0x03   ;; local.get 1 · i32.load @+16 · local.set 3 (c)
                                0x20 0x02 0x28 0x02 0x00             ;; local.get 2 · i32.load @+0
                                0x41 0xf1 0xc2 0xad 0x83 0x02        ;; i32.const 543908209
                                0x41 0x01 0x73 0x46                  ;; i32.const 1 · i32.xor ('pak ') · i32.eq
                                0x20 0x02 0x28 0x02 0x10             ;; local.get 2 · i32.load @+16 (n)
                                0x20 0x03 0x6a 0x41])                ;; local.get 3 · i32.add · i32.const
      (wb/wasm-buffer-byte mb arity)
      (wb/wasm-buffer-bytes mb [0x46 0x71 0x04 0x7f                  ;; i32.eq (n + c = arity) · i32.and · if (result i32)
                                0x20 0x02 0x20 0x03 0x41 0x02 0x74   ;; local.get 2 · local.get 3 · i32.const 2 · i32.shl
                                0x6b 0x21 0x04])                     ;; i32.sub · local.set 4 (a0 - 4c)
      (loop [i 0]
        (when (< i arity)
          (wb/wasm-buffer-byte mb 0x41)                              ;; i32.const i
          (wb/wasm-buffer-byte mb i)
          (wb/wasm-buffer-bytes mb [0x20 0x03 0x49 0x04 0x7f         ;; local.get 3 · i32.lt_u · if (result i32)
                                    0x20 0x01 0x28 0x02])            ;; local.get 1 · i32.load capture i @+24+4i
          (wb/wasm-buffer-byte mb (+ 24 (* 4 i)))
          (wb/wasm-buffer-bytes mb [0x05 0x20 0x04 0x28 0x02])       ;; else · local.get 4 · i32.load pack arg i - c @+24+4i
          (wb/wasm-buffer-byte mb (+ 24 (* 4 i)))
          (wb/wasm-buffer-byte mb 0x0b)                              ;; end
          (recur (inc i))))
      (wb/wasm-buffer-byte mb 0x10)                                  ;; call $entry
      (wb/wasm-buffer-byte mb efi)
      (wb/wasm-buffer-bytes mb [0x05 0x00 0x0b 0x0b 0x0b])           ;; else · unreachable · end · end (outer if) · end
      (when (not (= (- (wb/wasm-buffer-length mb) b0) size))
        (refuse! (str "invoke.d1's packed body wrote " (pr-str (- (wb/wasm-buffer-length mb) b0)) " bytes, not " (pr-str size))))
      :ok)))

(defn- invoke-bodies!
  "the four entries' bodies after $entry's (wuni-code-end has closed it): invoke.d<k>(cid, blk, a0 … ak-1) for k <= arity
   serves a CLO block of c = arity - k captures (THE SESSION'S CLOSURES, Act 3 U2.4 Lane E; backend.vs invoke-defns) —
   `local.get 1 · i32.load 16` (its capture count), `i32.const c · i32.ne` when c > 0, `if · unreachable · end`; its
   captures `local.get 1 · i32.load 24+4i` (i < c); the args `local.get 2 … k+1`; `call efi` — at EVERY arity the row
   has (<= 8; EVE-IN-LANDING-PLAN D6: at 4 … 8 the entries were `unreachable`, so a closure of two captures and two
   params could not be called); at arity 4 … 8 invoke.d1 serves the closure of arity - 1 captures AND the PACKED call
   (invoke-packed-body!); an entry past the arity `unreachable`; then the code section's count (positions 1: 1 -> 5) and
   size (positions 0) re-patched. A capture body's size is 13 + 5c + 2k, + 3 when c > 0 (at most 56: one byte)"
  [mb positions efi arity]
  (loop [k 0]
    (when (<= k 3)
      (if (and (<= k arity) (not (and (= k 1) (> arity 3))))
        (let [c (- arity k)]
          (wb/wasm-buffer-byte mb (+ 13 (+ (if (> c 0) 3 0) (+ (* 5 c) (* 2 k)))))
          (wb/wasm-buffer-byte mb 0)                                                                     ;; no locals
          (wb/wasm-buffer-byte mb 0x20) (wb/wasm-buffer-byte mb 1)                                      ;; local.get 1 (blk)
          (wb/wasm-buffer-byte mb 0x28) (wb/wasm-buffer-byte mb 2) (wb/wasm-buffer-byte mb 16)          ;; i32.load +16: capc
          (when (> c 0) (wb/wasm-buffer-byte mb 0x41) (wb/wasm-buffer-byte mb c) (wb/wasm-buffer-byte mb 0x47))   ;; i32.const c · i32.ne
          (wb/wasm-buffer-byte mb 0x04) (wb/wasm-buffer-byte mb 0x40)                                   ;; if (no result)
          (wb/wasm-buffer-byte mb 0x00) (wb/wasm-buffer-byte mb 0x0b)                                   ;; unreachable · end
          (loop [i 0]
            (when (< i c)
              (wb/wasm-buffer-byte mb 0x20) (wb/wasm-buffer-byte mb 1)                                  ;; local.get 1
              (wb/wasm-buffer-byte mb 0x28) (wb/wasm-buffer-byte mb 2) (wb/wasm-buffer-byte mb (+ 24 (* 4 i)))   ;; i32.load capture i
              (recur (inc i))))
          (loop [i 0] (when (< i k) (wb/wasm-buffer-byte mb 0x20) (wb/wasm-buffer-byte mb (+ i 2)) (recur (inc i))))
          (wb/wasm-buffer-byte mb 0x10) (wb/wasm-buffer-byte mb efi) (wb/wasm-buffer-byte mb 0x0b))
        (if (and (= k 1) (> arity 3))
          (invoke-packed-body! mb efi arity)
          (do (wb/wasm-buffer-byte mb 3) (wb/wasm-buffer-byte mb 0) (wb/wasm-buffer-byte mb 0x00) (wb/wasm-buffer-byte mb 0x0b))))
      (recur (inc k))))
  (wb/wasm-buffer-patch-byte mb (jw/-vnth positions 1) 5)
  (wb/wasm-buffer-patch5 mb (jw/-vnth positions 0) (- (wb/wasm-buffer-length mb) (jw/-vnth positions 1))))

;; ── THE RAW INSTANCE (type-system U2 step 4, §2.2 (c); vs.wasm.backend d-typed-raw) ──────────────────────────────────────
(defn- typed-param-kw [p] (cond (= p "long") :i64 (= p "double") :f64 :else :i32))

(defn- typed-raw-body!
  "THE RAW INSTANCE's code entry, from the backend's [body tag]: $entry's local declarations (lbytes), `i32.const tag`, the
   body encoded under the state st (its params at the signature's valtypes), then for tag 1 the host offset made the result's
   payload as the boxing adapter makes it (jit_wasm.vs w5-emit-typed-instance: i64.extend_i32_u for a long or double result,
   then f64.reinterpret_i64 for a double); tag 0's payload is the raw long. The answer (tag, payload) is the stack at the end"
  [st lbytes raw sig]
  (let [mb (cu/form-nth st 0) b (nth raw 0) tag (nth raw 1) r (nth sig 1)
        sp (wb/wasm-buffer-length mb)]
    (wb/wasm-buffer-uleb5-ph mb)
    (let [bs (wb/wasm-buffer-length mb)]
      (jw/w5-emit-local-decls mb lbytes)
      (wb/i32-const mb tag)
      (if (head? b 'wasm/let)                            ;; as $entry's: vs-to-wat parses an fn's body with no hint
        (do! st b 2 nil (cu/dsl-list0))
        (enc! st b nil (cu/dsl-list0)))
      (when (= tag 1)
        (when (not (= r "any")) (wb/wasm-buffer-byte mb 0xad))   ;; i64.extend_i32_u
        (when (= r "double") (wb/wasm-buffer-byte mb 0xbf)))     ;; f64.reinterpret_i64
      (wb/wasm-buffer-end mb)
      (wb/patch-uleb5 mb sp (- (wb/wasm-buffer-length mb) bs))
      :ok)))

(defn- typed-bodies!
  "THE INSTANCES' code entries after the frame's own nown (runtime_abi.vs typed-bodies): per signature THE RAW INSTANCE when
   raws has its [body tag] (typed-raw-body!, the instance's local types its params' valtypes then $entry's declared dt), else
   the boxing adapter over $entry (funcidx efi); each noted as the record's typed row, then the section closed. tp: (nown ts
   raws), one list — six operands at most (a seventh is packed through the rest ABI, whose cons is a HOST stub in the
   linked builder: MEASURED, pair 6, every form's stage 4 stopped X 4 0 769 vs.core/cons-cell)"
  [st dt arity positions efi tp]
  (when (> (count (cu/form-nth tp 1)) 0)
    (let [nown (cu/form-nth tp 0) ts (cu/form-nth tp 1) raws (cu/form-nth tp 2)
          mb (cu/form-nth st 0)
          lbytes (cu/form-range (cu/form-count dt) (fn [i] (vt-byte (cu/form-nth dt i))))]
      (loop [k 0]
        (when (< k (count ts))
          (let [sig (nth ts k) raw (if (< k (count raws)) (nth raws k) 0)]
            (if (= raw 0)
              (jw/w5-emit-typed-instance mb sig efi)
              (typed-raw-body! (cu/dsl-list5 mb
                                             (cu/form-concat (cu/form-range arity (fn [i] (typed-param-kw (nth (nth sig 0) i)))) dt)
                                             (cu/form-nth st 2) (cu/form-nth st 3) (cu/form-nth st 4))
                               lbytes raw sig))
            (jw/w5-typed-note! (jw/w5-typed-def-qn) k sig (str "fn$t" k)))
          (recur (inc k))))
      (ra/typed-bodies-close mb positions nown (count ts))))
  :ok)

(defn write-uni-module!
  "write the backend's UNI-frame module form into the 'WBUF' record mb -> :emitted"
  [mb form]
  (when (not (head? form 'wasm/module)) (refuse! "not a wasm/module"))
  (let [nf0 (cu/form-count form)                                 ;; (wasm/module mem import… entry [invoke-d0 … d3] [(wasm/typed sigs raws calls)])
        ;; THE INSTANCES (U2 step 4 piece 2): a trailing `(wasm/typed sigs raws)` part (vs.wasm.backend/uni-module) — the
        ;; def's typed signatures, written by runtime_abi.vs THE INSTANCES' writers as wuni-module-for-bytes writes them, each
        ;; instance's body THE RAW INSTANCE's form where raws has one (typed-bodies!), else the boxing adapter
        tp? (head? (cu/form-nth form (- nf0 1)) 'wasm/typed)
        ts (if tp? (cu/form-nth (cu/form-nth form (- nf0 1)) 1) [])
        raws (if (and tp? (> (cu/form-count (cu/form-nth form (- nf0 1))) 2)) (cu/form-nth (cu/form-nth form (- nf0 1)) 2) [])
        ;; THE TYPED CALLS (U2 step 5a): the part's calls — u.t:<sig> imported after the callee table's imports, their functypes
        ;; after the instances' (runtime_abi.vs uni-typed-calls), so $entry is after them (efi)
        cs (if (and tp? (> (cu/form-count (cu/form-nth form (- nf0 1))) 3)) (cu/form-nth (cu/form-nth form (- nf0 1)) 3) [])
        nf (if tp? (- nf0 1) nf0)
        mem (cu/form-nth form 1)
        _ (when (not (and (head? mem 'wasm/import) (= (cu/form-nth mem 1) 'env/memory))) (refuse! "the memory import first"))
        ei (entry-pos form nf)
        inv (invoke-parts? form ei nf)
        imps (cu/form-range-from 2 ei (fn [i] (import-row (cu/form-nth form i))))
        nimp (cu/form-count imps)
        efi (+ nimp (count cs))
        dfn (cu/form-nth form ei)
        _ (when (not (and (head? dfn 'wasm/defn) (= (cu/form-nth dfn 1) 'entry))) (refuse! "the entry defn last"))
        pv (cu/form-nth dfn 3)
        arity (bit-or (/ (cu/form-count pv) 3) 0)                ;; [l<i> :- :i32 …]
        body0 (cu/form-nth dfn 4)
        lets? (head? body0 'wasm/let)
        decls (if lets? (cu/form-nth body0 1) (cu/dsl-list0))
        nl (bit-or (/ (cu/form-count decls) 4) 0)                ;; [l<k> :- <type> 0 …]
        dt (cu/form-range nl (fn [i] (cu/form-nth decls (+ (* 4 i) 2))))   ;; the declared locals' types
        lt (cu/form-concat (cu/form-repeat arity :i32) dt)
        ln (cu/form-concat (cu/form-range arity (fn [i] (cu/form-nth pv (* 3 i)))) (cu/form-range nl (fn [i] (cu/form-nth decls (* 4 i)))))
        fs (cu/form-conj (cu/form-map (fn [r] (cu/form-nth r 0)) imps) 'entry)
        fr (cu/form-conj (cu/form-range nimp (fn [i] (let [r (cu/form-nth imps i)] (cu/dsl-list3 i (cu/form-nth r 1) (cu/form-nth r 2)))))
                         (cu/dsl-list3 efi (cu/form-repeat arity :i32) :i32))
        st (cu/dsl-list5 mb lt ln fs fr)
        wide? (or (> arity 7) (cu/form-some (fn [r] (>= (cu/form-count (cu/form-nth r 1)) 8)) imps))]   ;; ra/wuni-entry-typeidx
    (loop [i 0]                                          ;; the let's inits: vs-to-wat writes a zero one as nothing
      (when (< i nl)
        (when (not (= (cu/form-nth decls (+ (* 4 i) 3)) 0)) (refuse! "a local with a non-zero init"))
        (recur (inc i))))
    (wb/header mb)
    (ra/wuni-type-section-t mb wide? ts cs)
    (let [ipos (wb/wuni-import-section-begin mb (+ (+ nimp 1) (count cs)))]
      ;; wb/import-mem's bytes, the names written in place (name!): kind 2, limits flags shared + has-max, min, max
      (name! mb "env") (name! mb "memory")
      (wb/wasm-buffer-byte mb 0x02) (wb/wasm-buffer-byte mb 0x03)
      (wb/wasm-buffer-uleb mb (cu/form-nth mem 3)) (wb/wasm-buffer-uleb mb (cu/form-nth mem 4))
      (loop [i 0]
        (when (< i nimp)
          (let [r (cu/form-nth imps i) s (cu/form-nth r 0)]
            ;; wb/import-func's bytes: the names, kind 0, the type index
            (name! mb (reader-symbol-ns s)) (name! mb (reader-symbol-name s))
            (wb/wasm-buffer-byte mb 0x00)
            (wb/wasm-buffer-uleb mb (sig-typeidx (cu/form-nth r 1) (cu/form-nth r 2))))
          (recur (inc i))))
      (ra/typed-call-imports! mb cs (+ (if wide? 11 9) (count ts)))   ;; THE TYPED CALLS, after the callee table's
      (wb/wuni-import-section-end mb ipos))
    (if (> (count ts) 0)   ;; THE INSTANCES' functions after the frame's own, their types from the table's count
      (wb/func-section-many mb (ra/typed-fidx (if inv
                                                (cu/dsl-list5 (sig-typeidx (cu/form-repeat arity :i32) :i32)
                                                              (sig-typeidx (cu/form-repeat 2 :i32) :i32) (sig-typeidx (cu/form-repeat 3 :i32) :i32)
                                                              (sig-typeidx (cu/form-repeat 4 :i32) :i32) (sig-typeidx (cu/form-repeat 5 :i32) :i32))
                                                (cu/dsl-list1 (sig-typeidx (cu/form-repeat arity :i32) :i32)))
                                              (if wide? 11 9) ts))
      (if inv
        (wb/func-section-many mb (cu/dsl-list5 (sig-typeidx (cu/form-repeat arity :i32) :i32)
                                               (sig-typeidx (cu/form-repeat 2 :i32) :i32) (sig-typeidx (cu/form-repeat 3 :i32) :i32)
                                               (sig-typeidx (cu/form-repeat 4 :i32) :i32) (sig-typeidx (cu/form-repeat 5 :i32) :i32)))
        (wb/func-section-many mb (cu/dsl-list1 (sig-typeidx (cu/form-repeat arity :i32) :i32)))))
    (cond (> (count ts) 0) (ra/typed-export-section mb efi inv ts)
          inv (invoke-exports! mb efi)
          :else (wb/export-func-at mb efi))
    (let [positions (jw/wuni-code-begin mb (cu/form-range-from arity (cu/form-count lt) (fn [i] (vt-byte (cu/form-nth lt i)))))]
      (if lets?                                          ;; vs-to-wat parses an fn's body with no hint
        (do! st body0 2 nil (cu/dsl-list0))
        (enc! st body0 nil (cu/dsl-list0)))
      (jw/wuni-code-end mb positions)
      (when inv (invoke-bodies! mb positions efi arity))
      (typed-bodies! st dt arity positions efi (cu/dsl-list3 (if inv 5 1) ts raws)))   ;; THE INSTANCES' bodies (none: nothing)
    :emitted))

;; ══ REGION a kernel port's defn (U4.4-S1, THE FOLD) ══════════════════════════════════════════════════════════════════
;; A kernel port's `(wasm/defn …)` written as its code entry's body — the local declarations, the instructions, `end` —
;; the bytes wabt assembles from vs-to-wat's text for that func, in the port module's own index space: fs / fr are the
;; module's callees by symbol (its imports, under their `mod/name` or `:as` symbol, then its defns, in funcidx order)
;; and their (funcidx params ret) rows; tags / tagps its tags by name and their param types. The defn is read as
;; transpile.vs parse-fn reads it: `wasm/defn` or `wasm/defn-`, its name, an opts map (`:return`, default :i32; :none
;; for none), its params (bare symbols are i32; else `p :- :t` throughout), its body forms — the last hinted by the
;; return type; a body that is one `wasm/let` declares its locals (`x init` or `x :- :t init`), a non-zero init set first.

(defn- kparam-rows
  "a params vector as the list form ((name type) …)"
  [pv]
  (let [n (cu/form-count pv)]
    (if (and (> n 1) (= (cu/form-nth pv 1) :-))
      (cu/form-range (bit-or (/ n 3) 0) (fn [i] (cu/dsl-list2 (cu/form-nth pv (* 3 i)) (cu/form-nth pv (+ 2 (* 3 i))))))
      (cu/form-map (fn [p] (cu/dsl-list2 p :i32)) pv))))

(defn- klet-rows
  "a let's declarations as the list form ((name type init) …)"
  [dv]
  (let [n (cu/form-count dv)]
    (loop [i 0 a (cu/acc)]
      (if (>= i n)
        (cu/acc-list a)
        (if (= (cu/form-nth-or dv (+ i 1) nil) :-)
          (recur (+ i 4) (cu/acc+ a (cu/dsl-list3 (cu/form-nth dv i) (cu/form-nth dv (+ i 2)) (cu/form-nth dv (+ i 3)))))
          (recur (+ i 2) (cu/acc+ a (cu/dsl-list3 (cu/form-nth dv i) :i32 (cu/form-nth dv (+ i 1))))))))))

(defn- klet-collect
  "the (name type init) rows of every wasm/let in form, appended to the accumulator acc in transpile.vs collect-locals'
   order: a let's own declarations, then its body's (U4.4-S2: a let anywhere in a kernel defn's body)"
  [form acc]
  (if (not (cu/dsl-form? form))
    acc
    (let [n (cu/form-count form)]
      (if (head? form 'wasm/let)
        (let [rows (klet-rows (cu/form-nth form 1)) nr (cu/form-count rows)
              a (loop [i 0 a acc] (if (< i nr) (recur (inc i) (cu/acc+ a (cu/form-nth rows i))) a))]
          (loop [i 2 a a] (if (< i n) (recur (inc i) (klet-collect (cu/form-nth form i) a)) a)))
        (loop [i 1 a acc] (if (< i n) (recur (inc i) (klet-collect (cu/form-nth form i) a)) a))))))

(defn- ks-has-load?
  "form holds a load (its lists and vectors walked): a K1 fn that does declares `__ksp` after its own locals, as
   transpile.vs emit :fn declares `$__ksp` once a lowered load registers it (THE PORT'S INLINE TEST, enc-form!)"
  [form]
  (if (or (cu/dsl-form? form) (cu/vec-form? form))
    (let [n (cu/form-count form)]
      (if (and (cu/dsl-form? form) (> n 0) (> (load-opcode (cu/form-nth form 0)) 0))
        true
        (loop [i 0] (if (< i n) (if (ks-has-load? (cu/form-nth form i)) true (recur (inc i))) false))))
    false))

(defn- klet-dedup "rows, each name once (its first), as transpile.vs emit :fn dedups the collected locals" [rows]
  (let [n (cu/form-count rows)]
    (loop [i 0 names (cu/dsl-list0) a (cu/acc)]
      (if (>= i n)
        (cu/acc-list a)
        (let [r (cu/form-nth rows i) nm (cu/form-nth r 0)]
          (if (< (cu/form-index-of names nm) 0)
            (recur (inc i) (cu/form-conj names nm) (cu/acc+ a r))
            (recur (inc i) names a)))))))

(defn kernel-fn-ret
  "a kernel defn's return type: its opts' :return, :i32 when it has none, nil for :none"
  [defn-form]
  (let [o (cu/form-nth-or defn-form 2 nil)
        r (if (map? o) (get o :return) nil)]
    (cond (nil? r) :i32 (= r :none) nil :else r)))

(defn kernel-fn-params
  "a kernel defn's param types, in order, as a list form"
  [defn-form]
  (let [o (cu/form-nth-or defn-form 2 nil)
        pv (cu/form-nth defn-form (if (map? o) 3 2))]
    (cu/form-map (fn [r] (cu/form-nth r 1)) (kparam-rows pv))))

(defn- kbody!
  "a kernel fn's body forms from index start, as parse-fn reads them: each unhinted but the last, which takes the
   return type; a non-final one that pushes a value is dropped, and so is the last of a :none fn; labels the enclosing
   ones (a let's value block's, U4.4-S2)"
  [st form start ret labels]
  (let [n (cu/form-count form)]
    (loop [i start]
      (when (< i n)
        (let [f (cu/form-nth form i) last? (= i (- n 1)) h (if last? ret nil)]
          (enc! st f h labels)
          (when (and (or (not last?) (nil? ret)) (not (void? st f h))) (b! st 0x1a))
          (recur (inc i)))))))

(defn- ks-on-g? "K1 INLINE: the module context defines KS_ON_G (transpile.vs ks-inline-module?)" [mx]
  (let [gs (cu/form-nth mx 0) n (cu/form-count gs)]
    (loop [i 0] (cond (>= i n) false (= (cu/form-nth (cu/form-nth gs i) 0) 'KS_ON_G) true :else (recur (inc i))))))

(defn- ks-walk!
  "K1 INLINE's temporaries in transpile.vs's registration order (emit :mem-load / :mem-store, the body pre-order): a
   lowered load registers `__ksp` once; a lowered store `__ksp<k>` and `__ksv<k>`, k the count registered so far,
   before its operands'. a: a cell holding [rows ((name type) …) · stores ((p v) …) · __ksp registered?], this call's
   own (one defn, one thread)"
  [form a]
  (when (cu/dsl-form? form)
    (let [n (cu/form-count form) h (cu/form-nth-or form 0 nil) lo (load-opcode h) so (store-opcode h) s (deref a)]
      (cond
        (and (> lo 0) (not (nth s 2)))
        (reset! a [(conj (nth s 0) ["__ksp" :i32]) (nth s 1) true])
        (> so 0)
        (let [k (count (nth s 0)) p (str "__ksp" k) v (str "__ksv" k)]
          (reset! a [(conj (conj (nth s 0) [p :i32]) [v (mem-type so)]) (conj (nth s 1) [p v]) (nth s 2)])))
      (when (head? form 'wasm/let)                       ;; a let's inits, in its declarations, before its body
        (let [dv (cu/form-nth form 1) nd (cu/form-count dv)]
          (loop [i 0] (when (< i nd) (ks-walk! (cu/form-nth dv i) a) (recur (inc i))))))
      (loop [i (if (head? form 'wasm/let) 2 1)] (when (< i n) (ks-walk! (cu/form-nth form i) a) (recur (inc i)))))))

(declare write-kernel-fn-mx!)

(defn write-kernel-fn!
  "the code entry body of a kernel defn (the locals, the instructions, end) into mb -> :emitted; ks? the module's K1
   flag (`--keystream`), off for a defn whose opts say {:raw-memory true}"
  [mb fs fr tags tagps ks? defn-form]
  (write-kernel-fn-mx! mb fs fr ks?
                       (cu/dsl-list* (cu/dsl-list0) (cu/dsl-list4 (cu/dsl-list0) (cu/dsl-list0) tags tagps)) defn-form))

(defn write-kernel-fn-mx!
  "write-kernel-fn! against the module context mx: (globals, declared types, tables, tags, each tag's param types)
   (U4.4-S2; six params — a call of seven or more is a spread site at a program's link, MEASURED: an 8-param version
   linked unresolved)"
  [mb fs fr ks? mx defn-form]
  (let [tags (cu/form-nth mx 3)
        tagps (cu/form-nth mx 4)
        o (cu/form-nth-or defn-form 2 nil)
        b0 (if (map? o) 4 3)
        pv (cu/form-nth defn-form (- b0 1))
        ret (kernel-fn-ret defn-form)
        prs (kparam-rows pv)
        nb (- (cu/form-count defn-form) b0)
        let? (and (= nb 1) (head? (cu/form-nth defn-form b0) 'wasm/let))
        lf (if let? (cu/form-nth defn-form b0) nil)
        tops (if let? (klet-rows (cu/form-nth lf 1)) (cu/dsl-list0))   ;; the top let's own rows: their sets below
        fks (and ks? (not (and (map? o) (get o :raw-memory))))
        ;; K1 INLINE: this defn's temporaries, declared after its own locals (transpile.vs emit :fn temp-strs) — in a
        ;; module that defines KS_ON_G; in a port (none), THE PORT'S INLINE TEST's one `__ksp`, when the defn loads
        kw (when (and fks (ks-on-g? mx))
             (let [a (atom [[] [] false])]
               (loop [i b0] (when (< i (cu/form-count defn-form)) (ks-walk! (cu/form-nth defn-form i) a) (recur (inc i))))
               (deref a)))
        lrs0 (klet-dedup (cu/acc-list (loop [i b0 a (cu/acc)] (if (< i (cu/form-count defn-form)) (recur (inc i) (klet-collect (cu/form-nth defn-form i) a)) a))))
        lrs (cond (some? kw) (cu/form-concat lrs0 (cu/form-map (fn [r] (cu/dsl-list3 (nth r 0) (nth r 1) 0)) (nth kw 0)))
                  (and fks (loop [i b0] (if (< i (cu/form-count defn-form)) (if (ks-has-load? (cu/form-nth defn-form i)) true (recur (inc i))) false)))
                  (cu/form-conj lrs0 (cu/dsl-list3 '__ksp :i32 0))
                  :else lrs0)
        nl (cu/form-count lrs)
        lt (cu/form-concat (cu/form-map (fn [r] (cu/form-nth r 1)) prs) (cu/form-map (fn [r] (cu/form-nth r 1)) lrs))
        ln (cu/form-concat (cu/form-map (fn [r] (cu/form-nth r 0)) prs) (cu/form-map (fn [r] (cu/form-nth r 0)) lrs))
        ki (if (nil? kw) nil (cu/dsl-list2 (atom 0) (nth kw 1)))
        st (cu/dsl-list* mb (cu/acc-list (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc) lt) ln) fs) fr) ret) tags) tagps) fks) mx) ki)))]
    ;; the local declarations: one (count type) group per run of a type, as wabt writes them
    (let [ng (loop [i 0 g 0 prev nil] (if (< i nl) (let [t (cu/form-nth (cu/form-nth lrs i) 1)] (recur (inc i) (if (= t prev) g (inc g)) t)) g))]
      (uleb! st ng)
      (loop [i 0]
        (when (< i nl)
          (let [t (cu/form-nth (cu/form-nth lrs i) 1)
                j (loop [j i] (if (and (< j nl) (= (cu/form-nth (cu/form-nth lrs j) 1) t)) (recur (inc j)) j))]
            (uleb! st (- j i)) (b! st (vt-byte t))
            (recur j)))))
    ;; a let's non-zero inits, in order (vs-to-wat elides a zero one); a let with one and a value is one
    ;; `block (result T)` around the sets and the body (transpile.vs emit :let, U4.4-S2: MEASURED on boot's lk_nsname)
    (let [nt (cu/form-count tops)
          nz? (loop [i 0] (cond (>= i nt) false
                                (let [v (cu/form-nth (cu/form-nth tops i) 2)] (not (and (number-form? v) (= v 0)))) true
                                :else (recur (inc i))))
          wt (if (and let? nz?) (ftype st lf ret) nil)
          lb (if (nil? wt) (cu/dsl-list0) (cu/dsl-list1 nil))]
      (when (not (nil? wt)) (b! st 0x02) (b! st (bt-byte wt)))
      (loop [i 0]
        (when (< i nt)
          (let [r (cu/form-nth tops i) v (cu/form-nth r 2)]
            (when (not (and (number-form? v) (= v 0)))
              (enc! st v (cu/form-nth r 1) lb)
              (b! st 0x21) (uleb! st (local-index st (cu/form-nth r 0)))))
          (recur (inc i))))
      (if let?
        (kbody! st lf 2 (if (nil? wt) ret wt) lb)
        (kbody! st defn-form b0 ret lb))
      (when (not (nil? wt)) (b! st 0x0b) (when (nil? ret) (b! st 0x1a))))
    (b! st 0x0b)
    :emitted))

;; THE ARM's BYTE LAYER is its own (od-*), over the ground ops __vs-rt-strleaf / __vs-rt-strput — the same ops
;; vs.toolchain.bytes itself is built on. bytes CANNOT be called from here: it has no records in the image's
;; universe (vs/records holds no vs.toolchain.bytes), and the first :redef link of this move read exactly that —
;; UNRESOLVED vs.toolchain.bytes/{byte-str,init-bytes!,leaf,put-str,put8,uleb} from the arm's members
;; (byform-unresolved.log, 2026-11-01). The layer mirrors bytes.vs's shapes (a set-once state atom, put8 through
;; the one-byte strings, put-uleb threading put8's next position) at cold-path scale: one defn per edit.
(def od-byte-state (atom nil))
;; D9-62: the layer calls only names the pair serves to a member — `byte` / `make-array` / `quot` / `mod` were sent by
;; name and no arm served them (ARM-UNSERVED byte/1, make-array/1, mod/2, quot/2 from od-*: emit! threw in a kernel edit)
;; — so a byte's string is vs.core/rt-byte's, the one-byte strings a vector, and the ULEB's arithmetic is bit ops
(defn- od-init-bytes! []
  (let [t (__vs-rt-strleaf 256)]
    (loop [b 0] (when (< b 256) (__vs-rt-strput t b (vs.core/rt-byte b)) (recur (inc b))))
    (reset! od-byte-state [t (loop [b 0 v []] (if (< b 256) (recur (inc b) (conj v (subs t b (inc b)))) v))])))
(defn- od-ensure-bytes! [] (when (nil? (deref od-byte-state)) (od-init-bytes!)))
(defn- od-byte-str [b] (aget (second (deref od-byte-state)) b))
(defn- od-put8 [buf p b] (__vs-rt-strput buf p (od-byte-str b)))
(defn- od-put-str [buf p s] (__vs-rt-strput buf p s))
(defn- od-leaf [n] (__vs-rt-strleaf n))
(defn- od-uleb-len [n] (loop [n n k 1] (if (< n 128) k (recur (unsigned-bit-shift-right n 7) (inc k)))))
(defn- od-put-uleb [buf p n] (loop [n n p p] (if (< n 128) (od-put8 buf p n) (recur (unsigned-bit-shift-right n 7) (od-put8 buf p (+ 128 (bit-and n 127)))))))
(defn- od-uleb [n] (let [b (od-leaf (od-uleb-len n))] (od-put-uleb b 0 n) b))

;; ── THE SESSION's KERNEL ARM (model-migration U4.4b item 3, moved here by D6-71) ─────────────────────────────
;; onedefn / emit! and their helpers lived in vs/toolchain/kernel-onedefn.vs, whose forms THE SESSION compiled
;; at warm-up — and session-compiled code holds member-world values unlike the image's (D6-71, root-caused
;; 2026-11-01 from u44b-krow/session-arm-probes.txt):
;;   (b1) the arm's keyword literals (the ks-shim sig table, vt, import-sig / global-type's :i32) minted in the
;;        session as names carrying the keyword form's marker byte — a session :i32 prints "\u0002:i32" beside
;;        the image's :i32 (probes rows 180-182), so its call-sigs never match the image's;
;;   (b2) mem-imp (below) threw through od-uleb on the memory import's fields, and call-imps' (reader-symbol-ns q)
;;        threw reader-symbol-ns (row 6305) — backend/bytes primitives reached from session-compiled code;
;;   (c)  under `session exec lazy`, emit! threw vs.toolchain.bytes/byte-table unresolved (17 s): the arm's b/
;;        references resolve lazily in the session and bytes is not in its loaded set.
;; As members of THIS file the arm is minted by the shipped pair like the encoder it wraps: its literals are the
;; image's own, its calls are in-module, and THE SESSION calls emit! with one spec vector (<= 3 args anywhere).
;; kernel-onedefn.vs keeps only the CLI tool form, over (vs.wasm.encode/onedefn ...).

(defn- fnth "element i of a form (vs.form-runtime/formNth: a call of cu/form-nth from code THE SESSION compiled trips
   vs.compiler-utils/js-nth on the dev image d5b8d09f — MEASURED 2026-10-31)" [f i] (vs.form-runtime/formNth f i))
(defn- strv "the str of core vector v's parts (a call of str with four or more arguments throws in THE SESSION)" [v]
  (loop [i 0 o ""] (if (< i (count v)) (recur (inc i) (str o (nth v i))) o)))
;; D9-64: THE CONTEXT'S KEYWORDS. The context is read with vs.reader/read-string, so its keywords are READER keywords
;; ('keyw' blocks), and a member's own keyword literal is the PROGRAM keyword: `=` never matched them. MEASURED (session
;; probe, build 0d85e8b7d6's :redef image): `(vs.wasm.encode/vt (vs.reader/read-string ":i32" nil))` threw
;; "kernel-onedefn: value type #object[]" — the kernel-file-edit row's throw — and the same keyword through
;; vs.core/rt-kw-text answered 127. So every comparison of a context form against a keyword goes through kwv / fidx.
(defn- kwv [t] (if (vs.core/rt-kwblk? t) (vs.core/rt-kw-text t) t))
(defn- fnth-or [f i dflt] (if (< i (cu/form-count f)) (fnth f i) dflt))
(defn- fidx "the index of keyword k in form x (its reader keywords read as program ones), else -1" [x k]
  (let [n (cu/form-count x)] (loop [i 0] (if (< i n) (if (= (kwv (fnth x i)) k) i (recur (inc i))) -1))))
(defn- head [x] (if (cu/dsl-form? x) (fnth-or x 0 nil) nil))
(defn- defn? [x] (let [h (head x)] (or (= h 'wasm/defn) (= h 'wasm/defn-))))
(defn- has? [v x] (loop [i 0] (if (< i (count v)) (if (= (nth v i) x) true (recur (inc i))) false)))
(defn- vidx [v x] (loop [i 0] (if (< i (count v)) (if (= (nth v i) x) i (recur (inc i))) -1)))
(defn- distinct-in-order [v] (loop [i 0 o []] (if (< i (count v)) (recur (inc i) (if (has? o (nth v i)) o (conj o (nth v i)))) o)))
(defn- mem-import? [x] (>= (fidx x :memory) 0))
(defn- vec-of "the elements of form f as a core vector" [f]
  (let [n (cu/form-count f)] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (fnth f i))) v))))
(defn- lst "core vector v as a list form" [v]
  (loop [i 0 a (cu/acc)] (if (< i (count v)) (recur (inc i) (cu/acc+ a (nth v i))) (cu/acc-list a))))
(defn- vform "core vector v as a vector form" [v]
  (loop [i 0 a (cu/acc)] (if (< i (count v)) (recur (inc i) (cu/acc+ a (nth v i))) (cu/acc-vec a))))
(defn- items-of
  "the items of module form m (from index 1) of kind k, a core vector — :fimp a function import, :mimp the memory import,
   :defn a defn, else the items headed by symbol k (no predicate argument: THE SESSION's frame takes a gap on a call of a
   fn-valued local or parameter, and on a closure — MEASURED 2026-10-31 on d5b8d09f, so nothing above the tool's form
   has either)"
  [m k]
  (let [n (cu/form-count m)]
    (loop [i 1 v []]
      (if (< i n)
        (let [x (fnth m i)
              imp? (= (head x) 'wasm/import)
              ok (cond (= k :fimp) (and imp? (not (mem-import? x)))
                       (= k :mimp) (and imp? (mem-import? x))
                       (= k :defn) (defn? x)
                       :else (= (head x) k))]
          (recur (inc i) (if ok (conj v x) v)))
        v))))
(defn- item "the context's item headed hd whose name is s" [ctx hd s]
  (let [v (items-of ctx hd)
        j (loop [i 0] (if (< i (count v)) (if (= (fnth-or (nth v i) 1 nil) s) i (recur (inc i))) -1))]
    (if (>= j 0) (nth v j) (throw (str "kernel-onedefn: " (name s) " not in the context")))))

;; the fourteen ks.vs shims K1 lowers loads and stores to, in the encoder's import order (a fn, not a def: THE SESSION's
;; exec compile of the def's vector literal took the frame's gap — MEASURED 2026-10-31 on the dev image d5b8d09f)
(defn- ks-shims []
  [['ks_load8 [:i32] :i32] ['ks_load16 [:i32] :i32] ['ks_load32 [:i32] :i32] ['ks_load64 [:i32] :i64]
   ['ks_load_f64 [:i32] :f64] ['ks_load_f32 [:i32] :f32] ['ks_store8 [:i32 :i32] nil] ['ks_store16 [:i32 :i32] nil]
   ['ks_store32 [:i32 :i32] nil] ['ks_store64 [:i32 :i64] nil] ['ks_store_f64 [:i32 :f64] nil] ['ks_store_f32 [:i32 :f32] nil]
   ['ks_copy [:i32 :i32 :i32] nil] ['ks_fill [:i32 :i32 :i32] nil]])
(defn- shim? [s] (let [ks (ks-shims)] (loop [i 0] (if (< i (count ks)) (if (= (nth (nth ks i) 0) s) true (recur (inc i))) false))))

;; ── bytes ─────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- vt [t0] (let [t (kwv t0)] (cond (= t :i32) 0x7f (= t :i64) 0x7e (= t :f32) 0x7d (= t :f64) 0x7c (= t :v128) 0x7b :else (throw (str "kernel-onedefn: value type " t)))))
(defn- bcat "the byte strings of core vector parts, one after another, in one leaf" [parts]
  (let [n (count parts)
        tot (loop [i 0 t 0] (if (< i n) (recur (inc i) (+ t (count (nth parts i)))) t))
        out (od-leaf tot)]
    (loop [i 0 p 0] (if (< i n) (recur (inc i) (od-put-str out p (nth parts i))) out))))
;; a name's bytes by the kernel row (vs.core/rt-str-byte-at, encode.vs name!'s read): `.charCodeAt` is an interop call no
;; member makes — THE SESSION threw `charCodeAt` (MEASURED 2026-10-31, d5b8d09f)
(defn- ascii [s] (let [n (count s) out (od-leaf n)] (loop [i 0] (when (< i n) (od-put8 out i (vs.core/rt-str-byte-at s i)) (recur (inc i)))) out))
(defn- name-bytes [s] (bcat [(od-uleb (count s)) (ascii s)]))
(defn- vec-bytes [items] (bcat (loop [i 0 v [(od-uleb (count items))]] (if (< i (count items)) (recur (inc i) (conj v (nth items i))) v))))
(defn- section [id payload] (bcat [(od-byte-str id) (od-uleb (count payload)) payload]))
(defn- vt-bytes [ts] (loop [i 0 v []] (if (< i (count ts)) (recur (inc i) (conj v (od-byte-str (vt (nth ts i))))) v)))
(defn- functype "sig [ps r]: ps a core vector of value types, r one or nil" [sig]
  (let [r (nth sig 1)]
    (bcat [(od-byte-str 0x60) (vec-bytes (vt-bytes (nth sig 0))) (vec-bytes (if (nil? r) [] [(od-byte-str (vt r))]))])))

;; ── the context's items (forms) ───────────────────────────────────────────────────────────────────────────────────
(defn- import-sig "(wasm/import m/f [ps] :- r) -> [ps r] (r :i32 when unsaid, nil for :none)" [x]
  (let [i (fidx x :-) r (if (>= i 0) (fnth x (inc i)) :i32)]
    [(vec-of (fnth x 2)) (if (= (kwv r) :none) nil (kwv r))]))
(defn- import-sym "the symbol an import binds: its :as, else its qualified name" [x]
  (let [i (fidx x :as)] (if (>= i 0) (fnth x (inc i)) (fnth x 1))))
(defn- defn-sig [d] [(vec-of (kernel-fn-params d)) (kernel-fn-ret d)])
(defn- global-type [g] (let [i (fidx g :-)] (if (>= i 0) (kwv (fnth g (inc i))) :i32)))
(defn- global-mut? [g] (let [o (fnth-or g 2 nil)] (if (and (map? o) (get o :mut)) true false)))

(defn- walk
  "the names defn body x reaches, in first-mention order, into acc [calls globals tags tables] (core vectors), over the
   module's bound function names fnames (a core vector: a list head equal to one is a call); a vector [:catch tag label]
   names a tag"
  [x fnames acc]
  (cond
    (cu/dsl-form? x)
    (let [n (cu/form-count x)
          h (fnth-or x 0 nil)
          s (fnth-or x 1 nil)
          s? (symbol? s)
          acc (cond (and s? (or (= h 'wasm/global-get) (= h 'wasm/global-set))) [(nth acc 0) (conj (nth acc 1) s) (nth acc 2) (nth acc 3)]
                    (and s? (= h 'wasm/throw)) [(nth acc 0) (nth acc 1) (conj (nth acc 2) s) (nth acc 3)]
                    (and s? (= h 'wasm/call-indirect)) [(nth acc 0) (nth acc 1) (nth acc 2) (conj (nth acc 3) s)]
                    (and (symbol? h) (has? fnames h)) [(conj (nth acc 0) h) (nth acc 1) (nth acc 2) (nth acc 3)]
                    :else acc)]
      ;; a list whose head is a symbol: its arguments; one whose head is no symbol: every element
      (loop [i (if (symbol? h) 1 0) acc acc] (if (< i n) (recur (inc i) (walk (fnth x i) fnames acc)) acc)))
    (cu/vec-form? x)
    (let [n (cu/form-count x)
          acc (if (and (> n 1) (= (kwv (fnth x 0)) :catch) (symbol? (fnth x 1)))
                [(nth acc 0) (nth acc 1) (conj (nth acc 2) (fnth x 1)) (nth acc 3)]
                acc)]
      (loop [i 0 acc acc] (if (< i n) (recur (inc i) (walk (fnth x i) fnames acc)) acc)))
    :else acc))

(defn- conj-all [v w] (loop [i 0 v v] (if (< i (count w)) (recur (inc i) (conj v (nth w i))) v)))
(defn- ctx-info "context module form ctx's index: [fimps mimp defns isyms dsyms fnames] (core vectors)" [ctx]
  (let [fimps (items-of ctx :fimp)
        mv    (items-of ctx :mimp)
        defns (items-of ctx :defn)
        isyms (loop [i 0 v []] (if (< i (count fimps)) (recur (inc i) (conj v (import-sym (nth fimps i)))) v))
        dsyms (loop [i 0 v []] (if (< i (count defns)) (recur (inc i) (conj v (fnth (nth defns i) 1))) v))]
    [fimps (if (> (count mv) 0) (nth mv 0) nil) defns isyms dsyms (conj-all isyms dsyms)]))
(defn- csig "callee s's signature [ps r]: its import's, else its defn's" [ci s]
  (let [j (vidx (nth ci 3) s)] (if (>= j 0) (import-sig (nth (nth ci 0) j)) (defn-sig (nth (nth ci 2) (vidx (nth ci 4) s))))))
(defn- reach-of "walk over defn form d's body (from its index 3): [calls globals tags tables]" [d fnames]
  (loop [i 3 acc [[] [] [] []]] (if (< i (cu/form-count d)) (recur (inc i) (walk (fnth d i) fnames acc)) acc)))
(defn- callees "cs without the defn itself and, under K1, the ks shims" [cs nm k1?]
  (loop [i 0 v []] (if (< i (count cs)) (recur (inc i) (let [s (nth cs i)] (if (or (= s nm) (and k1? (shim? s))) v (conj v s)))) v)))
(defn- call-sigs [ci calls] (loop [i 0 v []] (if (< i (count calls)) (recur (inc i) (conj v (csig ci (nth calls i)))) v)))
(defn- shim-sigs [ksi] (loop [i 0 v []] (if (< i (count ksi)) (recur (inc i) (conj v [(nth (nth ksi i) 1) (nth (nth ksi i) 2)])) v)))
(defn- shim-names [ksi] (loop [i 0 v []] (if (< i (count ksi)) (recur (inc i) (conj v (nth (nth ksi i) 0))) v)))
(defn- fn-rows "the encoder's fr: the list form of (index (params…) result) per function" [sigs]
  (lst (loop [i 0 v []] (if (< i (count sigs)) (recur (inc i) (conj v (cu/dsl-list3 i (vform (nth (nth sigs i) 0)) (nth (nth sigs i) 1)))) v))))
(defn- decls "the context's declared types [name ps r], in order" [ctx]
  (let [td (items-of ctx 'wasm/type)]
    (loop [i 0 v []] (if (< i (count td))
                       (recur (inc i) (let [x (nth td i) j (fidx x :-) r (if (>= j 0) (kwv (fnth x (inc j))) :i32)]
                                        (conj v [(fnth x 1) (vec-of (fnth x 2)) (if (= r :none) nil r)])))
                       v))))
(defn- tag-sigs [ctx tg] (loop [i 0 v []] (if (< i (count tg)) (recur (inc i) (conj v [(vec-of (fnth (item ctx 'wasm/tag (nth tg i)) 2)) nil])) v)))
(defn- type-list "the declared types first (wabt's order, kernel-assemble.vs), then each other signature of sigs once" [decl sigs]
  (let [v (loop [i 0 v []] (if (< i (count decl)) (recur (inc i) (conj v [(nth (nth decl i) 1) (nth (nth decl i) 2)])) v))]
    (loop [i 0 v v] (if (< i (count sigs)) (recur (inc i) (let [s (nth sigs i)] (if (has? v s) v (conj v s)))) v))))
(defn- module-cx "the encoder's mx: (globals declared-types tables tags tag-params); rt [_ gl tg tb tsigs]" [ctx decl rt]
  (let [gl (nth rt 1) tg (nth rt 2) tb (nth rt 3) tsigs (nth rt 4)]
    (lst [(lst (loop [i 0 v []] (if (< i (count gl)) (recur (inc i) (conj v (cu/dsl-list2 (nth gl i) (global-type (item ctx 'wasm/global (nth gl i)))))) v)))
          (lst (loop [i 0 v []] (if (< i (count decl))
                                  (recur (inc i) (let [x (nth decl i)] (conj v (lst [(nth x 0) i (vform (nth x 1)) (nth x 2)]))))
                                  v)))
          (lst tb) (lst tg)
          (lst (loop [i 0 v []] (if (< i (count tsigs)) (recur (inc i) (conj v (vform (nth (nth tsigs i) 0)))) v)))])))
(defn- encode-body "the code entry body: spec [fs fr k1? mx d] through the builder's encoder -> its bytes" [spec]
  (let [mb (wb/wasm-buf-new)
        _  (od-ensure-bytes!)
        ;; six arguments: in THE SESSION on d5b8d09f this call threw (u.d6 is THE LINK's call-by-name dispatcher, which
        ;; arms only what the frozen pair called by name; `apply` threw too) — STATUS U4.4b item 3, the corpus home
        r  (write-kernel-fn-mx! mb (nth spec 0) (nth spec 1) (nth spec 2) (nth spec 3) (nth spec 4))
        _  (when-not (= r :emitted) (throw (strv ["kernel-onedefn: encode refused " (name (fnth (nth spec 4) 1)) ": " r])))
        n  (wb/wasm-buffer-length mb)
        buf (od-leaf n)]   ;; mb's bytes, copied as kernel-encode.vs's mb-hex copies them
    (loop [i 0] (when (< i n) (od-put8 buf i (wb/-wasm-buffer-slab-byte-at mb i)) (recur (inc i))))
    buf))
(defn- qual [pns s] (str pns "/" (name s)))
(defn- fimp [mod fld ti] (bcat [(name-bytes mod) (name-bytes fld) (od-byte-str 0x00) (od-uleb ti)]))
;; the imports, each [bytes line]; P = [pns ctx ci ksi calls gl tg tb types tsigs]
(defn- mem-imp [mimp]
  [(bcat [(name-bytes "env") (name-bytes "memory") (od-byte-str 0x02) (od-byte-str 0x03) (od-uleb (fnth mimp 3)) (od-uleb (fnth mimp 4))])
   "I memory env memory"])
(defn- table-imps [P]
  (let [ctx (nth P 1) tb (nth P 7)]
    (loop [i 0 v []]
      (if (< i (count tb))
        (recur (inc i)
               (let [s (nth tb i) x (item ctx 'wasm/table s) mn (fnth x 2) m (fnth-or x 3 nil)
                     lim (if (or (nil? m) (= (kwv m) :funcref)) (bcat [(od-byte-str 0x00) (od-uleb mn)]) (bcat [(od-byte-str 0x01) (od-uleb mn) (od-uleb m)]))]
                 (conj v [(bcat [(name-bytes "env") (name-bytes (name s)) (od-byte-str 0x01) (od-byte-str 0x70) lim]) (str "I table env " (name s))])))
        v))))
(defn- shim-imps [P]
  (let [ksi (nth P 3) types (nth P 8)]
    (loop [i 0 v []]
      (if (< i (count ksi))
        (recur (inc i) (let [r (nth ksi i) f (name (nth r 0))]
                         (conj v [(fimp "kernel" f (vidx types [(nth r 1) (nth r 2)])) (str "I func kernel " f)])))
        v))))
(defn- call-imps [P]
  (let [pns (nth P 0) ci (nth P 2) calls (nth P 4) types (nth P 8)]
    (loop [i 0 v []]
      (if (< i (count calls))
        (recur (inc i)
               (let [s (nth calls i) j (vidx (nth ci 3) s) ti (vidx types (csig ci s))]
                 (if (>= j 0)
                   (let [q (fnth (nth (nth ci 0) j) 1) m (reader-symbol-ns q) f (reader-symbol-name q)]
                     (conj v [(fimp m f ti) (strv ["I func " m " " f])]))
                   (conj v [(fimp "k" (qual pns s) ti) (str "I func k " (qual pns s))]))))
        v))))
(defn- global-imps [P]
  (let [pns (nth P 0) ctx (nth P 1) gl (nth P 5)]
    (loop [i 0 v []]
      (if (< i (count gl))
        (recur (inc i) (let [s (nth gl i) g (item ctx 'wasm/global s)]
                         (conj v [(bcat [(name-bytes "g") (name-bytes (qual pns s)) (od-byte-str 0x03)
                                         (od-byte-str (vt (global-type g))) (od-byte-str (if (global-mut? g) 1 0))])
                                  (str "I global g " (qual pns s))])))
        v))))
(defn- tag-imps [P]
  (let [pns (nth P 0) tg (nth P 6) types (nth P 8) tsigs (nth P 9)]
    (loop [i 0 v []]
      (if (< i (count tg))
        (recur (inc i) (let [s (nth tg i)]
                         (conj v [(bcat [(name-bytes "t") (name-bytes (qual pns s)) (od-byte-str 0x04) (od-byte-str 0x00)
                                         (od-uleb (vidx types (nth tsigs i)))])
                                  (str "I tag t " (qual pns s))])))
        v))))
(defn- column [v k] (loop [i 0 o []] (if (< i (count v)) (recur (inc i) (conj o (nth (nth v i) k))) o)))
(defn- assemble "the module's bytes: spec [types imps dsig nm nimp body]" [spec]
  (let [types (nth spec 0) dsig (nth spec 2) body (nth spec 5)]
    (bcat [(bcat [(od-byte-str 0x00) (od-byte-str 0x61) (od-byte-str 0x73) (od-byte-str 0x6d)
                  (od-byte-str 0x01) (od-byte-str 0x00) (od-byte-str 0x00) (od-byte-str 0x00)])
           (section 1 (vec-bytes (loop [i 0 v []] (if (< i (count types)) (recur (inc i) (conj v (functype (nth types i)))) v))))
           (section 2 (vec-bytes (column (nth spec 1) 0)))
           (section 3 (vec-bytes [(od-uleb (vidx types dsig))]))
           (section 7 (vec-bytes [(bcat [(name-bytes (name (nth spec 3))) (od-byte-str 0x00) (od-uleb (nth spec 4))])]))
           (section 10 (vec-bytes [(bcat [(od-uleb (count body)) body])]))])))

(defn onedefn
  "THE LOADABLE KERNEL BODY: spec [pns ctx d k1?] — defn form d of port pns (a string) against the port's context module
   form ctx (its non-defn items, every defn cut to its signature) — -> [module-bytes report-lines], the first line
   `ONEDEFN …`, then one `I …` line per import. ONE parameter, as emit!'s (and three at most anywhere above): a call THE
   SESSION makes of a definition it loaded takes the row's invoke.d0-d3, so four or more arguments do not reach it
   (dynamic-link-abi.md §3, u.d4-u.d8 — MEASURED 2026-10-31: a five-argument emit! threw). The builder's encoder as it
   stands: a refusal is the frame's own gap in THE SESSION (gap-mode 0, the request's E row), a thrown {:dsl-gap why} in
   the tool (which sets gap-mode 1)."
  [spec]
  (let [pns   (nth spec 0)
        ctx   (nth spec 1)
        d     (nth spec 2)
        k1?   (nth spec 3)
        _     (when-not (defn? d) (throw "kernel-onedefn: <defn> holds no wasm/defn"))
        nm    (fnth d 1)
        ci    (ctx-info ctx)
        reach (reach-of d (nth ci 5))
        calls (callees (distinct-in-order (nth reach 0)) nm k1?)
        gl    (distinct-in-order (nth reach 1))
        tg    (distinct-in-order (nth reach 2))
        tb    (distinct-in-order (nth reach 3))
        ksi   (if k1? (ks-shims) [])
        isigs (conj-all (shim-sigs ksi) (call-sigs ci calls))
        dsig  (defn-sig d)
        decl  (decls ctx)
        tsigs (tag-sigs ctx tg)
        types (type-list decl (conj-all (conj isigs dsig) tsigs))
        body  (encode-body [(lst (conj (conj-all (shim-names ksi) calls) nm)) (fn-rows (conj isigs dsig)) k1?
                            (module-cx ctx decl [nil gl tg tb tsigs]) d])
        P     [pns ctx ci ksi calls gl tg tb types tsigs]
        imps  (conj-all (conj-all (conj-all (conj-all (conj-all [(mem-imp (nth ci 1))] (table-imps P)) (shim-imps P)) (call-imps P))
                                  (global-imps P))
                        (tag-imps P))
        nimp  (count isigs)
        module (assemble [types imps dsig nm nimp body])]
    [module (conj-all [(strv ["ONEDEFN " (name nm) " " (count module) " B · funcs " nimp " · globals " (count gl) " · tags "
                              (count tg) " · tables " (count tb) (if k1? " · K1" " · K0")])]
                      (column imps 1))]))

(defn emit!
  "THE SESSION's kernel arm (model-migration U4.4b items 3 and 5): spec [pns ctx dtext out k1? k] — kernel defn text dtext
   of port pns, against the port's context file ctx — encoded IN THE RUNNING BUILDER and written to out as its one-defn
   module (K1 when k1?) -> the report's ONEDEFN line. Read by the builder's own reader (vs.reader/read-string: forms, as
   the builder reads every form it compiles; core `read-string` trips vs.core/num-read-string in a member — MEASURED).
   With k (the record index the loader will be handed: vs-embed `kload` / `kecall`), the record is NAMED first —
   `__vs-kernel-rowname` (program-runtime rowname: \"\\x01rn:\"<k> -> the qualified `<pns>/<defn>`), as THE SESSION names a
   fn definition's record — so the loader's `vr-row-record(k, R)` publishes the new body through the name's Var."
  [spec]
  (let [d (vs.reader/read-string (nth spec 2) nil)
        r (onedefn [(nth spec 0) (vs.reader/read-string (slurp (nth spec 1)) nil) d (nth spec 4)])
        k (nth spec 5 nil)]
    (spit (nth spec 3) (nth r 0))
    (when-not (nil? k) (__vs-kernel-rowname k (qual (nth spec 0) (fnth d 1))))
    (nth (nth r 1) 0)))
