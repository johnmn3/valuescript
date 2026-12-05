(ns vs.toolchain.validate
  "vs.toolchain.validate — is a module valid? `wasm-validate --enable-all`'s verdict (wabt 1.0.39), over the features
   the toolchain's modules are built from: MVP, multi-value, sign extension, saturating truncation, bulk memory,
   reference types, multi-memory, memory64, threads (atomics, shared memory), tail calls, extended constant
   expressions, exceptions (legacy try / catch / delegate / rethrow, and try_table / throw_ref with exnref). A module
   that uses SIMD (0xfd), GC (0xfb, and its rec / sub / struct / array types), typed function references (0x14…,
   `(ref …)` value types) or another proposal outside that list is REFUSED — the toolchain's modules never carry one,
   and a refusal here is a module kept from the template, never a broken link.

   `check` reads every byte: the header, every section in its order (each known section once; custom sections
   anywhere, their names UTF-8), every vector and LEB128 within its section (and within its width: u32, s32, s33,
   s64), and every function body by the validation algorithm — an operand stack of value types, a stack of control
   frames, the unreachable stack's polymorphism — as wabt applies it. wabt's own readings, measured and kept: `ref.func`
   pushes a typed `(ref <type>)` that only `drop` and `ref.is_null` take in code (a constant expression takes it as
   funcref); a function `ref.func` names must be declared in an element segment; a constant expression reads only an
   imported, immutable global; `memory.init` and `data.drop` need no data-count section; the `name` section is read
   (`name-section!`) and no known section may follow it. wabt also parses the `linking`, `reloc.*`, `target_features`
   and `dylink` / `dylink.0` custom sections (an object file's); no toolchain module carries one, and a module that
   does is refused here, as every construct outside the list above is.

   All of a body's state is one int array (the operand stack, the control frames, the locals' types): on the compiled
   path a map lookup costs ~700 B and a byte read ~60 B, and nothing is reclaimed (vs/toolchain/README.md, \"Memory\")."
  (:require [clojure.string :as str]))

(defn- bad [msg at] (throw (ex-info msg {:at at})))

;; ── value types ─────────────────────────────────────────────────────────────────────────────────────────
;; A value type is its byte: i32 0x7f · i64 0x7e · f32 0x7d · f64 0x7c · v128 0x7b · funcref 0x70 · externref 0x6f ·
;; exnref 0x69. `ref.func`'s typed reference is 1000 + its type index; -1 is the unreachable stack's unknown value.

(def ^:private I 0x7f)
(def ^:private L 0x7e)
(def ^:private F 0x7d)
(def ^:private D 0x7c)
(def ^:private UNKNOWN -1)

(defn- valtype? [c] (or (and (>= c 0x7b) (<= c 0x7f)) (= c 0x70) (= c 0x6f) (= c 0x69)))

(defn- reftype? [c] (or (= c 0x70) (= c 0x6f) (= c 0x69)))

(defn- ref-value? [t] (or (reftype? t) (>= t 1000)))

;; ── reading: bounds- and width-checked ──────────────────────────────────────────────────────────────────

(defn- byte-at [s p e] (if (< p e) (.charCodeAt s p) (bad "unexpected end" p)))

(defn- u32
  "the u32 LEB128 at p, within e"
  [s p e]
  (loop [q p r 0 m 1 k 0]
    (let [c (byte-at s q e)]
      (cond (= k 4) (if (> c 15) (bad "invalid u32 LEB128" q) (+ r (* c m)))
            (< c 128) (+ r (* c m))
            :else (recur (+ q 1) (+ r (* (- c 128) m)) (* m 128) (+ k 1))))))

(defn- u32-end [s p e]
  (loop [q p k 0]
    (let [c (byte-at s q e)]
      (cond (= k 4) (if (> c 15) (bad "invalid u32 LEB128" q) (+ q 1))
            (< c 128) (+ q 1)
            :else (recur (+ q 1) (+ k 1))))))

(defn- sleb-end
  "the end of the signed LEB128 at p of at most width bytes; its last byte, at the width, must end it and be a sign
   extension: below lim or at least 128 - lim"
  [s p e width lim]
  (loop [q p k 1]
    (let [c (byte-at s q e)]
      (cond (= k width) (if (and (< c 128) (or (< c lim) (>= c (- 128 lim)))) (+ q 1) (bad "invalid signed LEB128" q))
            (< c 128) (+ q 1)
            :else (recur (+ q 1) (+ k 1))))))

(defn- s32-end [s p e] (sleb-end s p e 5 8))
(defn- s64-end [s p e] (sleb-end s p e 10 1))
(defn- s33-end [s p e] (sleb-end s p e 5 16))

(defn- s33
  "the s33 at p (a block type)"
  [s p e]
  (loop [q p r 0 m 1]
    (let [c (byte-at s q e)]
      (if (< c 128)
        (if (< c 64) (+ r (* c m)) (- (+ r (* c m)) (* m 128)))
        (recur (+ q 1) (+ r (* (- c 128) m)) (* m 128))))))

(defn- utf8-end
  "the end of the name at p (length, UTF-8 bytes), within e; refused when the bytes are not UTF-8"
  [s p e]
  (let [n (u32 s p e) a (u32-end s p e) b (+ a n)]
    (when (> b e) (bad "name overruns its section" p))
    (loop [i a]
      (if (< i b)
        (let [c (.charCodeAt s i)
              k (cond (< c 0x80) 0 (< c 0xc2) -1 (< c 0xe0) 1 (< c 0xf0) 2 (< c 0xf5) 3 :else -1)]
          (when (or (< k 0) (> (+ i k) (- b 1))) (bad "invalid UTF-8 name" i))
          (let [c1 (if (> k 0) (.charCodeAt s (+ i 1)) 0x80)]
            (when (or (and (= c 0xe0) (< c1 0xa0)) (and (= c 0xed) (> c1 0x9f))
                      (and (= c 0xf0) (< c1 0x90)) (and (= c 0xf4) (> c1 0x8f)))
              (bad "invalid UTF-8 name" i)))
          (loop [j 1] (when (<= j k)
                        (let [cj (.charCodeAt s (+ i j))] (when (or (< cj 0x80) (> cj 0xbf)) (bad "invalid UTF-8 name" i)))
                        (recur (+ j 1))))
          (recur (+ i 1 k)))
        b))))

;; ── the module's index spaces: one int array ────────────────────────────────────────────────────────────
;; mi: 0 ntypes · 1 nfuncs · 2 nglobals · 3 ntables · 4 nmems · 5 ntags · 6 nelems · 7 ndata · 8 nfimp · 9 ngimp ·
;; then the offsets of its regions: 10 types (4 a type: params start, nparams, results start, nresults) · 11 a
;; function's type · 12 a global's type · 13 a global's mutability · 14 a table's element type · 15 a memory's
;; flags · 16 a tag's type · 17 an element segment's type · 18 a function's declared flag. 19 the data-count
;; section's count (-1 none).

(defn- mi-get [mi region i] (vs.core/aget mi (+ (vs.core/aget mi region) i)))
(defn- mi-set! [mi region i x] (vs.core/aset mi (+ (vs.core/aget mi region) i) x))

(defn- tparams [mi t] (mi-get mi 10 (+ (* 4 t) 1)))
(defn- tresults [mi t] (mi-get mi 10 (+ (* 4 t) 3)))
(defn- tparam [s mi t i] (.charCodeAt s (+ (mi-get mi 10 (* 4 t)) i)))
(defn- tresult [s mi t i] (.charCodeAt s (+ (mi-get mi 10 (+ (* 4 t) 2)) i)))

(defn- same-results?
  "whether types a and b have the same results"
  [s mi a b]
  (and (= (tresults mi a) (tresults mi b))
       (loop [i 0] (cond (= i (tresults mi a)) true (= (tresult s mi a i) (tresult s mi b i)) (recur (+ i 1)) :else false))))

(defn- mem-addr "the address type of memory m" [mi m] (if (= 0 (bit-and (mi-get mi 15 m) 4)) I L))

;; ── a body's state: one int array ───────────────────────────────────────────────────────────────────────
;; vm: 0 sp · 1 depth · 2 the operand stack's offset · 3 the frames' offset · 4 the stack's capacity · 5 the frames'
;; capacity · 6 the local count · 7 the locals' offset · 8 the locals' capacity. A frame is four slots: its opening
;; opcode (0 the function), its block type (the function's: its type index), the operand height at its entry, its
;; unreachable flag.

(defn- sp [vm] (vs.core/aget vm 0))
(defn- depth [vm] (vs.core/aget vm 1))
(defn- frame-get [vm d k] (vs.core/aget vm (+ (vs.core/aget vm 3) (* 4 d) k)))

(defn- push! [vm t at]
  (let [n (vs.core/aget vm 0)]
    (when (>= n (vs.core/aget vm 4)) (bad "the operand stack outgrows the validator's bound" at))
    (vs.core/aset vm (+ (vs.core/aget vm 2) n) t)
    (vs.core/aset vm 0 (+ n 1))))

(defn- pop!
  "pops one value, which must be of type want (UNKNOWN: any) -> its type"
  [vm want at]
  (let [n (vs.core/aget vm 0) d (- (vs.core/aget vm 1) 1)]
    (if (= n (frame-get vm d 2))
      (if (= 1 (frame-get vm d 3)) UNKNOWN (bad "type mismatch: the stack is empty" at))
      (let [t (vs.core/aget vm (+ (vs.core/aget vm 2) (- n 1)))]
        (vs.core/aset vm 0 (- n 1))
        (if (or (= want UNKNOWN) (= t UNKNOWN) (= t want)) t (bad (str "type mismatch: expected " want ", got " t) at))))))

(defn- push-frame! [vm kind bt at]
  (let [d (vs.core/aget vm 1) o (+ (vs.core/aget vm 3) (* 4 d))]
    (when (>= d (vs.core/aget vm 5)) (bad "blocks nest past the validator's bound" at))
    (vs.core/aset vm o kind) (vs.core/aset vm (+ o 1) bt) (vs.core/aset vm (+ o 2) (vs.core/aget vm 0)) (vs.core/aset vm (+ o 3) 0)
    (vs.core/aset vm 1 (+ d 1))))

(defn- unreachable! [vm]
  (let [d (- (vs.core/aget vm 1) 1)]
    (vs.core/aset vm 0 (frame-get vm d 2))
    (vs.core/aset vm (+ (vs.core/aget vm 3) (* 4 d) 3) 1)))

;; A block type: -64 empty · a negative value type (its byte - 128) · a type index.

(defn- bt-count [mi bt params?]
  (cond (>= bt 0) (if params? (tparams mi bt) (tresults mi bt))
        (= bt -64) 0
        :else (if params? 0 1)))

(defn- bt-type [s mi bt params? i]
  (if (>= bt 0) (if params? (tparam s mi bt i) (tresult s mi bt i)) (+ bt 128)))

(defn- label-params?
  "frame d's label carries its block's params (a loop) rather than its results"
  [vm d]
  (= 3 (frame-get vm d 0)))

(defn- pop-types!
  "pops block type bt's params (params? true) or results, last first"
  [s vm mi bt params? at]
  (loop [i (- (bt-count mi bt params?) 1)]
    (when (>= i 0) (pop! vm (bt-type s mi bt params? i) at) (recur (- i 1)))))

(defn- push-types! [s vm mi bt params? at]
  (let [n (bt-count mi bt params?)]
    (loop [i 0] (when (< i n) (push! vm (bt-type s mi bt params? i) at) (recur (+ i 1))))))

(defn- pop-label!
  "pops the types of the label d frames out"
  [s vm mi l at]
  (let [d (- (depth vm) 1 l)]
    (pop-types! s vm mi (frame-get vm d 1) (label-params? vm d) at)))

(defn- push-label! [s vm mi l at]
  (let [d (- (depth vm) 1 l)]
    (push-types! s vm mi (frame-get vm d 1) (label-params? vm d) at)))

(defn- label-check [vm l at]
  (when (>= l (depth vm)) (bad (str "invalid depth: " l) at)))

(defn- end-frame!
  "the top frame's results must be exactly the stack above its entry height; pops the frame"
  [s vm mi at]
  (let [d (- (depth vm) 1)]
    (pop-types! s vm mi (frame-get vm d 1) false at)
    (when (not= (sp vm) (frame-get vm d 2)) (bad "type mismatch at the end of a block: values remain" at))
    (vs.core/aset vm 1 d)))

(defn- reopen!
  "else / catch / catch_all: the top frame's results checked, its stack cleared, kind changed"
  [s vm mi kind at]
  (let [d (- (depth vm) 1) bt (frame-get vm d 1)]
    (pop-types! s vm mi bt false at)
    (when (not= (sp vm) (frame-get vm d 2)) (bad "type mismatch at else / catch: values remain" at))
    (vs.core/aset vm (+ (vs.core/aget vm 3) (* 4 d)) kind)
    (vs.core/aset vm (+ (vs.core/aget vm 3) (* 4 d) 3) 0)))

(defn- local-type [vm i at]
  (if (< i (vs.core/aget vm 6)) (vs.core/aget vm (+ (vs.core/aget vm 7) i)) (bad (str "local variable out of range: " i) at)))

;; ── the numeric instructions 0x45-0xc4: [operand, operand (0: none), result] ────────────────────────────

(def ^:private numeric
  (let [a (vs.core/int-array (* 3 256))
        rows [[0x45 0x45 I 0 I] [0x46 0x4f I I I] [0x50 0x50 L 0 I] [0x51 0x5a L L I]
              [0x5b 0x60 F F I] [0x61 0x66 D D I] [0x67 0x69 I 0 I] [0x6a 0x78 I I I]
              [0x79 0x7b L 0 L] [0x7c 0x8a L L L] [0x8b 0x91 F 0 F] [0x92 0x98 F F F]
              [0x99 0x9f D 0 D] [0xa0 0xa6 D D D]
              [0xa7 0xa7 L 0 I] [0xa8 0xa9 F 0 I] [0xaa 0xab D 0 I] [0xac 0xad I 0 L]
              [0xae 0xaf F 0 L] [0xb0 0xb1 D 0 L] [0xb2 0xb3 I 0 F] [0xb4 0xb5 L 0 F]
              [0xb6 0xb6 D 0 F] [0xb7 0xb8 I 0 D] [0xb9 0xba L 0 D] [0xbb 0xbb F 0 D]
              [0xbc 0xbc F 0 I] [0xbd 0xbd D 0 L] [0xbe 0xbe I 0 F] [0xbf 0xbf L 0 D]
              [0xc0 0xc1 I 0 I] [0xc2 0xc4 L 0 L]]]
    (doseq [[lo hi x y r] rows]
      (loop [op lo] (when (<= op hi)
                      (vs.core/aset a (* 3 op) x) (vs.core/aset a (+ (* 3 op) 1) y) (vs.core/aset a (+ (* 3 op) 2) r)
                      (recur (+ op 1)))))
    a))

;; loads 0x28-0x35, stores 0x36-0x3e: [value type, natural alignment (log2)]
(def ^:private memops
  (let [a (vs.core/int-array (* 2 64))
        ts [I L F D I I I I L L L L L L I L F D I I L L L]
        al [2 3 2 3 0 0 1 1 0 0 1 1 2 2 2 3 2 3 0 1 0 1 2]]
    (loop [i 0] (when (< i 23) (vs.core/aset a (* 2 i) (nth ts i)) (vs.core/aset a (+ (* 2 i) 1) (nth al i)) (recur (+ i 1))))
    a))

(defn- memarg-end
  "checks the memarg at p (alignment at most natural, or exactly it when exact?) -> [the memory's index, the end]
   packed as end * 128 + index"
  [s mi p e natural exact?]
  (let [fl (u32 s p e) q (u32-end s p e)
        multi (not= 0 (bit-and fl 64))
        align (if multi (- fl 64) fl)
        m (if multi (u32 s q e) 0)
        q (if multi (u32-end s q e) q)]
    (when (>= m (vs.core/aget mi 4)) (bad (str "memory variable out of range: " m) p))
    (when (> align 63) (bad "invalid memarg flags" p))
    (if exact?
      (when (not= align natural) (bad "alignment must be equal to natural alignment" p))
      (when (> align natural) (bad "alignment must not be larger than natural alignment" p)))
    (let [q2 (if (= I (mem-addr mi m)) (u32-end s q e) (sleb-end s q e 10 1))]
      (+ (* q2 128) m))))

;; atomics 0xfe 0x10-0x4e: the seven widths of each group [value type, natural alignment]
(def ^:private atomic-t [I L I I L L L])
(def ^:private atomic-a [2 3 0 1 0 1 2])

;; ── constant expressions ────────────────────────────────────────────────────────────────────────────────

(defn- const-expr-end
  "checks the constant expression at p, of type want (a reftype want takes `ref.func`) -> the offset after its end"
  [s mi p e want]
  (let [st (vs.core/int-array 64)]
    (loop [p p n 0]
      (let [op (byte-at s p e) q (+ p 1)
            pop2 (fn [t] (when (or (< n 2) (not= (vs.core/aget st (- n 1)) t) (not= (vs.core/aget st (- n 2)) t))
                           (bad "type mismatch in an initializer expression" p)))]
        (when (>= n 63) (bad "an initializer expression too deep" p))
        (cond (= op 0x0b) (do (when (or (not= n 1) (not= (vs.core/aget st 0) want))
                                (bad "type mismatch in an initializer expression" p))
                              q)
              (= op 0x41) (do (vs.core/aset st n I) (recur (s32-end s q e) (+ n 1)))
              (= op 0x42) (do (vs.core/aset st n L) (recur (s64-end s q e) (+ n 1)))
              (= op 0x43) (do (when (> (+ q 4) e) (bad "unexpected end" q)) (vs.core/aset st n F) (recur (+ q 4) (+ n 1)))
              (= op 0x44) (do (when (> (+ q 8) e) (bad "unexpected end" q)) (vs.core/aset st n D) (recur (+ q 8) (+ n 1)))
              (= op 0x23) (let [g (u32 s q e)]
                            (when (>= g (vs.core/aget mi 9)) (bad "initializer expression can only reference an imported global" p))
                            (when (= 1 (mi-get mi 13 g)) (bad "initializer expression cannot reference a mutable global" p))
                            (vs.core/aset st n (mi-get mi 12 g)) (recur (u32-end s q e) (+ n 1)))
              (= op 0xd0) (let [h (byte-at s q e)]
                            (when-not (reftype? h) (bad "unsupported heap type" q))
                            (vs.core/aset st n h) (recur (+ q 1) (+ n 1)))
              (= op 0xd2) (let [f (u32 s q e)]
                            (when (>= f (vs.core/aget mi 1)) (bad (str "function variable out of range: " f) p))
                            (vs.core/aset st n 0x70) (recur (u32-end s q e) (+ n 1)))
              (or (= op 0x6a) (= op 0x6b) (= op 0x6c)) (do (pop2 I) (vs.core/aset st (- n 2) I) (recur q (- n 1)))
              (or (= op 0x7c) (= op 0x7d) (= op 0x7e)) (do (pop2 L) (vs.core/aset st (- n 2) L) (recur q (- n 1)))
              :else (bad (str "invalid opcode in an initializer expression: " op) p))))))

;; ── a function body ─────────────────────────────────────────────────────────────────────────────────────

(defn- block-type-end
  "checks the block type at p -> its end; the type is (s33 s p e)"
  [s mi p e]
  (let [c (byte-at s p e)]
    (cond (= c 0x40) (+ p 1)
          (valtype? c) (+ p 1)
          (< c 0x40) (let [t (s33 s p e)]
                       (when (>= t (vs.core/aget mi 0)) (bad (str "function type variable out of range: " t) p))
                       (s33-end s p e))
          :else (bad "unsupported block type" p))))

(defn- open-block!
  "block / loop / if / try / try_table: its params popped, the frame pushed, the params pushed again"
  [s vm mi kind bt at]
  (pop-types! s vm mi bt true at)
  (push-frame! vm kind bt at)
  (push-types! s vm mi bt true at))

(defn- call! [s vm mi t at]
  (loop [i (- (tparams mi t) 1)] (when (>= i 0) (pop! vm (tparam s mi t i) at) (recur (- i 1))))
  (loop [i 0] (when (< i (tresults mi t)) (push! vm (tresult s mi t i) at) (recur (+ i 1)))))

(defn- return-call! [s vm mi t at]
  (when-not (same-results? s mi t (frame-get vm 0 1)) (bad "return signatures have inconsistent types" at))
  (loop [i (- (tparams mi t) 1)] (when (>= i 0) (pop! vm (tparam s mi t i) at) (recur (- i 1))))
  (unreachable! vm))

(defn- tag-params! [s vm mi x at]
  (when (>= x (vs.core/aget mi 5)) (bad (str "tag variable out of range: " x) at))
  (mi-get mi 16 x))

(defn- check-catch-label
  "try_table's catch to label l (counted outside the try_table) carries tag x's params (x -1: none), then an exnref
   when ref?"
  [s vm mi x l ref?]
  (label-check vm l -1)
  (let [d (- (depth vm) 1 l) bt (frame-get vm d 1) params? (label-params? vm d)
        n (if (< x 0) 0 (tparams mi (tag-params! s vm mi x -1)))
        want (+ n (if ref? 1 0))]
    (when (not= want (bt-count mi bt params?)) (bad "catch signature doesn't match target" -1))
    (loop [i 0]
      (when (< i n)
        (when (not= (tparam s mi (mi-get mi 16 x) i) (bt-type s mi bt params? i)) (bad "catch signature doesn't match target" -1))
        (recur (+ i 1))))
    (when (and ref? (not= 0x69 (bt-type s mi bt params? n))) (bad "catch signature doesn't match target" -1))))

(defn- br-table! [s vm mi p e]
  (let [n (u32 s p e)
        def-at (loop [i 0 q (u32-end s p e)] (if (< i n) (recur (+ i 1) (u32-end s q e)) q))
        dl (u32 s def-at e)
        _ (label-check vm dl p)
        dd (- (depth vm) 1 dl)
        arity (bt-count mi (frame-get vm dd 1) (label-params? vm dd))]
    (pop! vm I p)
    (loop [i 0 q (u32-end s p e)]
      (when (< i n)
        (let [l (u32 s q e)]
          (label-check vm l p)
          (let [d (- (depth vm) 1 l) bt (frame-get vm d 1) params? (label-params? vm d)]
            (when (not= arity (bt-count mi bt params?)) (bad "br_table labels have inconsistent types" p))
            ;; the top `arity` values must match this label too (an unknown value matches anything)
            (let [base (frame-get vm (- (depth vm) 1) 2) top (sp vm) unr (= 1 (frame-get vm (- (depth vm) 1) 3))]
              (loop [k 0]
                (when (< k arity)
                  (let [slot (- top arity (- k))
                        have (if (>= slot base) (vs.core/aget vm (+ (vs.core/aget vm 2) slot)) UNKNOWN)
                        want (bt-type s mi bt params? k)]
                    (when (and (< slot base) (not unr)) (bad "type mismatch in br_table" p))
                    (when (and (not= have UNKNOWN) (not= have want)) (bad "type mismatch in br_table" p)))
                  (recur (+ k 1))))))
          (recur (+ i 1) (u32-end s q e)))))
    (pop-label! s vm mi dl p)
    (unreachable! vm)
    (u32-end s def-at e)))

(defn- prefix-fc! [s vm mi p e]
  (let [sub (u32 s p e) q (u32-end s p e)
        table (fn [x] (when (>= x (vs.core/aget mi 3)) (bad (str "table variable out of range: " x) p)) (mi-get mi 14 x))
        data (fn [x] (when (>= x (vs.core/aget mi 7)) (bad (str "data segment variable out of range: " x) p)))
        elem (fn [x] (when (>= x (vs.core/aget mi 6)) (bad (str "elem segment variable out of range: " x) p)) (mi-get mi 17 x))
        mem (fn [x] (when (>= x (vs.core/aget mi 4)) (bad (str "memory variable out of range: " x) p)) (mem-addr mi x))]
    (cond (<= sub 7) (let [from (if (< sub 2) F (if (< sub 4) D (if (< sub 6) F D))) to (if (< sub 4) I L)]
                       (pop! vm from p) (push! vm to p) q)
          (= sub 8) (let [x (u32 s q e) r (u32-end s q e) m (u32 s r e)]
                      (data x) (pop! vm I p) (pop! vm I p) (pop! vm (mem m) p) (u32-end s r e))
          (= sub 9) (do (data (u32 s q e)) (u32-end s q e))
          (= sub 10) (let [a (u32 s q e) r (u32-end s q e) b (u32 s r e) ta (mem a) tb (mem b)]
                       (pop! vm (if (and (= ta L) (= tb L)) L I) p) (pop! vm tb p) (pop! vm ta p) (u32-end s r e))
          (= sub 11) (let [t (mem (u32 s q e))] (pop! vm t p) (pop! vm I p) (pop! vm t p) (u32-end s q e))
          (= sub 12) (let [x (u32 s q e) r (u32-end s q e) tt (table (u32 s r e))]
                       (when (not= (elem x) tt) (bad "type mismatch in table.init" p))
                       (pop! vm I p) (pop! vm I p) (pop! vm I p) (u32-end s r e))
          (= sub 13) (do (elem (u32 s q e)) (u32-end s q e))
          (= sub 14) (let [a (u32 s q e) r (u32-end s q e) ta (table a) tb (table (u32 s r e))]
                       (when (not= ta tb) (bad "type mismatch in table.copy" p))
                       (pop! vm I p) (pop! vm I p) (pop! vm I p) (u32-end s r e))
          (= sub 15) (let [t (table (u32 s q e))] (pop! vm I p) (pop! vm t p) (push! vm I p) (u32-end s q e))
          (= sub 16) (do (table (u32 s q e)) (push! vm I p) (u32-end s q e))
          (= sub 17) (let [t (table (u32 s q e))] (pop! vm I p) (pop! vm t p) (pop! vm I p) (u32-end s q e))
          :else (bad (str "unexpected opcode: 0xfc " sub) p))))

(defn- prefix-fe! [s vm mi p e]
  (let [sub (u32 s p e) q (u32-end s p e)]
    (cond (= sub 3) (do (when (not= 0 (byte-at s q e)) (bad "atomic.fence: a nonzero reserved byte" q)) (+ q 1))
          (<= sub 2) (let [r (memarg-end s mi q e (if (= sub 2) 3 2) true) a (mem-addr mi (rem r 128))]
                       (cond (= sub 0) (pop! vm I p)
                             (= sub 1) (do (pop! vm L p) (pop! vm I p))
                             :else (do (pop! vm L p) (pop! vm L p)))
                       (pop! vm a p) (push! vm I p) (quot r 128))
          (and (>= sub 0x10) (<= sub 0x4e))
          (let [k (- sub 0x10)
                [t al] (cond (< k 7) [(nth atomic-t k) (nth atomic-a k)]
                             (< k 14) [(nth atomic-t (- k 7)) (nth atomic-a (- k 7))]
                             :else (let [w (rem (- k 14) 7)] [(nth atomic-t w) (nth atomic-a w)]))
                r (memarg-end s mi q e al true) a (mem-addr mi (rem r 128))]
            (cond (< k 7) (do (pop! vm a p) (push! vm t p))
                  (< k 14) (do (pop! vm t p) (pop! vm a p))
                  (< k 56) (do (pop! vm t p) (pop! vm a p) (push! vm t p))
                  :else (do (pop! vm t p) (pop! vm t p) (pop! vm a p) (push! vm t p)))
            (quot r 128))
          :else (bad (str "unexpected opcode: 0xfe " sub) p))))

(defn- instr!
  "validates the instruction at p of a body ending at e -> the offset after it"
  [s vm mi p e]
  (let [op (byte-at s p e) q (+ p 1)]
    (cond
      (= op 0x00) (do (unreachable! vm) q)
      (= op 0x01) q
      (or (= op 0x02) (= op 0x03) (= op 0x06))
      (let [r (block-type-end s mi q e)] (open-block! s vm mi op (s33 s q e) p) r)
      (= op 0x04) (let [r (block-type-end s mi q e)] (pop! vm I p) (open-block! s vm mi op (s33 s q e) p) r)
      (= op 0x05) (let [d (- (depth vm) 1)]
                    (when (not= 4 (frame-get vm d 0)) (bad "else without an if" p))
                    (reopen! s vm mi 5 p)
                    (push-types! s vm mi (frame-get vm d 1) true p)
                    q)
      (= op 0x07) (let [x (u32 s q e) d (- (depth vm) 1) k (frame-get vm d 0)]
                    (when (and (not= k 6) (not= k 7)) (bad "catch without a try" p))
                    (reopen! s vm mi 7 p)
                    (let [t (tag-params! s vm mi x p)]
                      (loop [i 0] (when (< i (tparams mi t)) (push! vm (tparam s mi t i) p) (recur (+ i 1)))))
                    (u32-end s q e))
      (= op 0x19) (let [k (frame-get vm (- (depth vm) 1) 0)]
                    (when (and (not= k 6) (not= k 7)) (bad "catch_all without a try" p))
                    (reopen! s vm mi 0x19 p)
                    q)
      (= op 0x18) (let [l (u32 s q e) d (- (depth vm) 1) bt (frame-get vm d 1)]
                    (when (not= 6 (frame-get vm d 0)) (bad "delegate without a try" p))
                    (end-frame! s vm mi p)
                    (label-check vm l p)
                    (push-types! s vm mi bt false p)
                    (u32-end s q e))
      (= op 0x09) (let [l (u32 s q e)]
                    (label-check vm l p)
                    (let [k (frame-get vm (- (depth vm) 1 l) 0)]
                      (when (and (not= k 7) (not= k 0x19)) (bad "rethrow not in try catch block" p)))
                    (unreachable! vm)
                    (u32-end s q e))
      (= op 0x08) (let [t (tag-params! s vm mi (u32 s q e) p)]
                    (loop [i (- (tparams mi t) 1)] (when (>= i 0) (pop! vm (tparam s mi t i) p) (recur (- i 1))))
                    (unreachable! vm)
                    (u32-end s q e))
      (= op 0x0a) (do (pop! vm 0x69 p) (unreachable! vm) q)
      (= op 0x0b) (let [d (- (depth vm) 1) bt (frame-get vm d 1)]
                    (when (and (= 4 (frame-get vm d 0))
                               (or (not= (bt-count mi bt true) (bt-count mi bt false))
                                   (loop [i 0] (cond (= i (bt-count mi bt true)) false
                                                     (= (bt-type s mi bt true i) (bt-type s mi bt false i)) (recur (+ i 1))
                                                     :else true))))
                      (bad "type mismatch in `if false` branch" p))
                    (end-frame! s vm mi p)
                    (when (> d 0) (push-types! s vm mi bt false p))
                    q)
      (= op 0x0c) (let [l (u32 s q e)] (label-check vm l p) (pop-label! s vm mi l p) (unreachable! vm) (u32-end s q e))
      (= op 0x0d) (let [l (u32 s q e)]
                    (label-check vm l p) (pop! vm I p) (pop-label! s vm mi l p) (push-label! s vm mi l p)
                    (u32-end s q e))
      (= op 0x0e) (br-table! s vm mi q e)
      (= op 0x0f) (do (pop-types! s vm mi (frame-get vm 0 1) false p) (unreachable! vm) q)
      (or (= op 0x10) (= op 0x12))
      (let [f (u32 s q e)]
        (when (>= f (vs.core/aget mi 1)) (bad (str "function variable out of range: " f) p))
        (if (= op 0x10) (call! s vm mi (mi-get mi 11 f) p) (return-call! s vm mi (mi-get mi 11 f) p))
        (u32-end s q e))
      (or (= op 0x11) (= op 0x13))
      (let [t (u32 s q e) r (u32-end s q e) x (u32 s r e)]
        (when (>= t (vs.core/aget mi 0)) (bad (str "function type variable out of range: " t) p))
        (when (>= x (vs.core/aget mi 3)) (bad (str "table variable out of range: " x) p))
        (when (not= 0x70 (mi-get mi 14 x)) (bad "type mismatch: call_indirect must reference table of funcref type" p))
        (pop! vm I p)
        (if (= op 0x11) (call! s vm mi t p) (return-call! s vm mi t p))
        (u32-end s r e))
      (= op 0x1a) (do (pop! vm UNKNOWN p) q)
      (= op 0x1b) (do (pop! vm I p)
                      (let [a (pop! vm UNKNOWN p) b (pop! vm UNKNOWN p)]
                        (when (or (ref-value? a) (ref-value? b)) (bad "type mismatch in select" p))
                        (when (and (not= a UNKNOWN) (not= b UNKNOWN) (not= a b)) (bad "type mismatch in select" p))
                        (push! vm (if (= a UNKNOWN) b a) p))
                      q)
      (= op 0x1c) (let [n (u32 s q e) r (u32-end s q e) t (byte-at s r e)]
                    (when (not= n 1) (bad "invalid arity in select" p))
                    (when-not (valtype? t) (bad "unsupported value type" r))
                    (pop! vm I p) (pop! vm t p) (pop! vm t p) (push! vm t p)
                    (+ r 1))
      (= op 0x1f) (let [r (block-type-end s mi q e) bt (s33 s q e) n (u32 s r e)
                        end (loop [i 0 c (u32-end s r e)]
                              (if (< i n)
                                (let [k (byte-at s c e)]
                                  (cond (< k 2) (let [x (u32 s (+ c 1) e) c2 (u32-end s (+ c 1) e)]
                                                  (check-catch-label s vm mi x (u32 s c2 e) (= k 1))
                                                  (recur (+ i 1) (u32-end s c2 e)))
                                        (< k 4) (do (check-catch-label s vm mi -1 (u32 s (+ c 1) e) (= k 3))
                                                    (recur (+ i 1) (u32-end s (+ c 1) e)))
                                        :else (bad "invalid catch kind" c)))
                                c))]
                    (open-block! s vm mi 0x1f bt p)
                    end)
      (or (= op 0x20) (= op 0x21) (= op 0x22))
      (let [t (local-type vm (u32 s q e) p)]
        (cond (= op 0x20) (push! vm t p) (= op 0x21) (pop! vm t p) :else (do (pop! vm t p) (push! vm t p)))
        (u32-end s q e))
      (or (= op 0x23) (= op 0x24))
      (let [g (u32 s q e)]
        (when (>= g (vs.core/aget mi 2)) (bad (str "global variable out of range: " g) p))
        (if (= op 0x23)
          (push! vm (mi-get mi 12 g) p)
          (do (when (= 0 (mi-get mi 13 g)) (bad "can't global.set on immutable global" p))
              (pop! vm (mi-get mi 12 g) p)))
        (u32-end s q e))
      (or (= op 0x25) (= op 0x26))
      (let [x (u32 s q e)]
        (when (>= x (vs.core/aget mi 3)) (bad (str "table variable out of range: " x) p))
        (if (= op 0x25)
          (do (pop! vm I p) (push! vm (mi-get mi 14 x) p))
          (do (pop! vm (mi-get mi 14 x) p) (pop! vm I p)))
        (u32-end s q e))
      (and (>= op 0x28) (<= op 0x3e))
      (let [k (- op 0x28) t (vs.core/aget memops (* 2 k)) r (memarg-end s mi q e (vs.core/aget memops (+ (* 2 k) 1)) false)
            a (mem-addr mi (rem r 128))]
        (if (< op 0x36) (do (pop! vm a p) (push! vm t p)) (do (pop! vm t p) (pop! vm a p)))
        (quot r 128))
      (or (= op 0x3f) (= op 0x40))
      (let [m (u32 s q e)]
        (when (>= m (vs.core/aget mi 4)) (bad (str "memory variable out of range: " m) p))
        (when (= op 0x40) (pop! vm (mem-addr mi m) p))
        (push! vm (mem-addr mi m) p)
        (u32-end s q e))
      (= op 0x41) (do (push! vm I p) (s32-end s q e))
      (= op 0x42) (do (push! vm L p) (s64-end s q e))
      (= op 0x43) (do (when (> (+ q 4) e) (bad "unexpected end" q)) (push! vm F p) (+ q 4))
      (= op 0x44) (do (when (> (+ q 8) e) (bad "unexpected end" q)) (push! vm D p) (+ q 8))
      (and (>= op 0x45) (<= op 0xc4))
      (let [x (vs.core/aget numeric (* 3 op)) y (vs.core/aget numeric (+ (* 3 op) 1))]
        (when (not= y 0) (pop! vm y p))
        (pop! vm x p)
        (push! vm (vs.core/aget numeric (+ (* 3 op) 2)) p)
        q)
      (= op 0xd0) (let [h (byte-at s q e)] (when-not (reftype? h) (bad "unsupported heap type" q)) (push! vm h p) (+ q 1))
      (= op 0xd1) (let [t (pop! vm UNKNOWN p)]
                    (when (and (not= t UNKNOWN) (not (ref-value? t))) (bad "type mismatch in ref.is_null" p))
                    (push! vm I p) q)
      (= op 0xd2) (let [f (u32 s q e)]
                    (when (>= f (vs.core/aget mi 1)) (bad (str "function variable out of range: " f) p))
                    (when (= 0 (mi-get mi 18 f)) (bad (str "function " f " is not declared in any elem sections") p))
                    (push! vm (+ 1000 (mi-get mi 11 f)) p)
                    (u32-end s q e))
      (= op 0xfc) (prefix-fc! s vm mi q e)
      (= op 0xfe) (prefix-fe! s vm mi q e)
      :else (bad (str "unexpected opcode: " op) p))))

(defn- body!
  "validates function f's body [p, e) (its locals, then its expression)"
  [s vm mi f p e]
  (let [t (mi-get mi 11 f) np (tparams mi t) ng (u32 s p e)]
    (loop [i 0] (when (< i np) (vs.core/aset vm (+ (vs.core/aget vm 7) i) (tparam s mi t i)) (recur (+ i 1))))
    (let [[q nl] (loop [g 0 q (u32-end s p e) nl np]
                   (if (< g ng)
                     (let [c (u32 s q e) r (u32-end s q e) vt (byte-at s r e)]
                       (when-not (valtype? vt) (bad "unsupported local type" r))
                       (when (> (+ nl c) (vs.core/aget vm 8)) (bad "too many locals for the validator's bound" q))
                       (loop [i 0] (when (< i c) (vs.core/aset vm (+ (vs.core/aget vm 7) nl i) vt) (recur (+ i 1))))
                       (recur (+ g 1) (+ r 1) (+ nl c)))
                     [q nl]))]
      (vs.core/aset vm 6 nl) (vs.core/aset vm 0 0) (vs.core/aset vm 1 0)
      (push-frame! vm 0 t q)
      (loop [p q]
        (if (= 0 (depth vm))
          (when (not= p e) (bad "the function body continues past its end" p))
          (recur (instr! s vm mi p e)))))))

;; ── the module ──────────────────────────────────────────────────────────────────────────────────────────

(def ^:private section-order
  "a known section id's place in the order (custom sections, id 0, go anywhere)"
  (let [a (vs.core/int-array 14)]
    (loop [i 0 xs [0 1 2 3 4 5 7 8 9 10 12 13 11 6]] (when (< i 14) (vs.core/aset a i (first xs)) (recur (+ i 1) (rest xs))))
    a))

(defn- exact! [q e what] (when (not= q e) (bad (str "the " what " section's size does not match its contents") q)))

(defn- limits-end
  "checks limits at p (flags: bit 0 a maximum, bit 1 shared, bit 2 64-bit) for a memory (memory? true) or a table"
  [s p e memory?]
  (let [fl (byte-at s p e) q (+ p 1)]
    (when (> fl (if memory? 7 5)) (bad "invalid limits flags" p))
    (when (and memory? (= 2 (bit-and fl 3))) (bad "shared memories must have max sizes" p))
    (let [wide (not= 0 (bit-and fl 4))
          mn (if wide (s64-end s q e) 0)
          mn-v (if wide 0 (u32 s q e))
          r (if wide mn (u32-end s q e))
          has-max (odd? fl)
          mx-v (if (and has-max (not wide)) (u32 s r e) 0)
          r2 (if has-max (if wide (s64-end s r e) (u32-end s r e)) r)]
      (when (and memory? (not wide) (> mn-v 65536)) (bad (str "initial pages (" mn-v ") must be <= (65536)") p))
      (when (and memory? has-max (not wide) (> mx-v 65536)) (bad (str "max pages (" mx-v ") must be <= (65536)") p))
      (when (and has-max (not wide) (< mx-v mn-v))
        (bad (if memory? (str "max pages (" mx-v ") must be >= initial pages (" mn-v ")")
                 (str "max elems (" mx-v ") must be >= initial elems (" mn-v ")")) p))
      r2)))

(defn- name-section?
  "whether the custom section whose content starts at q is named `name`"
  [s q e]
  (and (= 4 (u32 s q e)) (let [a (u32-end s q e)]
                           (and (<= (+ a 4) e) (= (.charCodeAt s a) 110) (= (.charCodeAt s (+ a 1)) 97)
                                (= (.charCodeAt s (+ a 2)) 109) (= (.charCodeAt s (+ a 3)) 101)))))

(defn- object-section?
  "whether the custom section whose content starts at q is one wabt parses that this reader does not: `linking`,
   `target_features`, `dylink`, `dylink.0`, `reloc.…`"
  [s q e]
  (let [l (u32 s q e) a (u32-end s q e) nm (.slice s a (min e (+ a l)))]
    (or (= nm "linking") (= nm "target_features") (= nm "dylink") (= nm "dylink.0")
        (and (>= (.-length nm) 6) (= (.slice nm 0 6) "reloc.")))))

(defn- scan-sections
  "the sections in order -> an int array: for id i, [start end) at 2i, 2i+1 (-1 when absent), and at 28, 29 the
   `name` section's payload (past its name); every custom section's name checked. No known section may follow the
   `name` section (wabt)"
  [s n]
  (let [at (vs.core/int-array 30)]
    (loop [i 0] (when (< i 30) (vs.core/aset at i -1) (recur (+ i 1))))
    (loop [p 8 last -1]
      (when (< p n)
        (let [id (.charCodeAt s p) sz (u32 s (+ p 1) n) q (u32-end s (+ p 1) n) e (+ q sz)]
          (when (> id 13) (bad (str "invalid section code: " id) p))
          (when (> e n) (bad "invalid section size: extends past end" p))
          (if (= id 0)
            (let [b (utf8-end s q e)]
              (when (object-section? s q e) (bad "an object file's custom section, outside this validator" p))
              (when (and (< (vs.core/aget at 28) 0) (name-section? s q e)) (vs.core/aset at 28 b) (vs.core/aset at 29 e))
              (recur e last))
            (let [o (vs.core/aget section-order id)]
              (when (<= o last) (bad (str "section " id " out of order") p))
              (when (>= (vs.core/aget at 28) 0) (bad (str "section " id " can not occur after the name section") p))
              (vs.core/aset at (* 2 id) q) (vs.core/aset at (+ (* 2 id) 1) e)
              (recur e o))))))
    at))

(defn- sec-start [at id] (vs.core/aget at (* 2 id)))
(defn- sec-end [at id] (vs.core/aget at (+ (* 2 id) 1)))
(defn- sec-count [s at id] (if (< (sec-start at id) 0) 0 (u32 s (sec-start at id) (sec-end at id))))

(defn- import-kinds
  "the import section -> [functions tables memories globals tags] imported"
  [s at]
  (if (< (sec-start at 2) 0)
    [0 0 0 0 0]
    (let [p (sec-start at 2) e (sec-end at 2) n (u32 s p e)]
      (loop [i 0 q (u32-end s p e) nf 0 nt 0 nm 0 ng 0 nx 0]
        (if (< i n)
          (let [q (utf8-end s (utf8-end s q e) e) k (byte-at s q e) r (+ q 1)]
            (cond (= k 0) (recur (+ i 1) (u32-end s r e) (+ nf 1) nt nm ng nx)
                  (= k 1) (recur (+ i 1) (limits-end s (+ r 1) e false) nf (+ nt 1) nm ng nx)
                  (= k 2) (recur (+ i 1) (limits-end s r e true) nf nt (+ nm 1) ng nx)
                  (= k 3) (recur (+ i 1) (+ r 2) nf nt nm (+ ng 1) nx)
                  (= k 4) (recur (+ i 1) (u32-end s (+ r 1) e) nf nt nm ng (+ nx 1))
                  :else (bad (str "invalid import kind: " k) q)))
          (do (exact! q e "import") [nf nt nm ng nx]))))))

(defn- module-info
  "the index spaces -> mi (above)"
  [s at]
  (let [[nf nt nm ng nx] (import-kinds s at)
        ntypes (sec-count s at 1) nfd (sec-count s at 3) ntd (sec-count s at 4) nmd (sec-count s at 5)
        ngd (sec-count s at 6) nxd (sec-count s at 13) nel (sec-count s at 9) ndata (sec-count s at 11)
        nfuncs (+ nf nfd) nglobals (+ ng ngd) ntables (+ nt ntd) nmems (+ nm nmd) ntags (+ nx nxd)
        sizes [(* 4 ntypes) nfuncs nglobals nglobals ntables nmems ntags nel nfuncs]
        mi (vs.core/int-array (+ 20 (reduce + 0 sizes)))]
    (vs.core/aset mi 0 ntypes) (vs.core/aset mi 1 nfuncs) (vs.core/aset mi 2 nglobals) (vs.core/aset mi 3 ntables) (vs.core/aset mi 4 nmems) (vs.core/aset mi 5 ntags)
    (vs.core/aset mi 6 nel) (vs.core/aset mi 7 ndata) (vs.core/aset mi 8 nf) (vs.core/aset mi 9 ng)
    (loop [r 10 o 20 xs sizes] (when (seq xs) (vs.core/aset mi r o) (recur (+ r 1) (+ o (first xs)) (rest xs))))
    (vs.core/aset mi 19 (if (< (sec-start at 12) 0) -1 (sec-count s at 12)))
    mi))

(defn- valtypes-end
  "checks n value types at p -> the offset after them"
  [s p e n]
  (loop [k 0] (when (< k n) (when-not (valtype? (byte-at s (+ p k) e)) (bad "unsupported value type" (+ p k))) (recur (+ k 1))))
  (+ p n))

(defn- types! [s at mi]
  (when (>= (sec-start at 1) 0)
    (let [p (sec-start at 1) e (sec-end at 1) n (u32 s p e)]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n)
          (do (when (not= 0x60 (byte-at s q e)) (bad "unsupported type form" q))
              (let [np (u32 s (+ q 1) e) ps (u32-end s (+ q 1) e) r (valtypes-end s ps e np)
                    nr (u32 s r e) rs (u32-end s r e)]
                (mi-set! mi 10 (* 4 i) ps) (mi-set! mi 10 (+ (* 4 i) 1) np)
                (mi-set! mi 10 (+ (* 4 i) 2) rs) (mi-set! mi 10 (+ (* 4 i) 3) nr)
                (recur (+ i 1) (valtypes-end s rs e nr))))
          (exact! q e "type"))))))

(defn- type-index [s mi p e]
  (let [t (u32 s p e)] (when (>= t (vs.core/aget mi 0)) (bad (str "function type variable out of range: " t) p)) t))

(defn- tag-type [s mi p e]
  (when (not= 0 (byte-at s p e)) (bad "invalid tag attribute" p))
  (let [t (type-index s mi (+ p 1) e)]
    (when (not= 0 (tresults mi t)) (bad "Tag signature must have 0 results." p))
    t))

(defn- imports! [s at mi]
  (when (>= (sec-start at 2) 0)
    (let [p (sec-start at 2) e (sec-end at 2) n (u32 s p e)]
      (loop [i 0 q (u32-end s p e) nf 0 nt 0 nm 0 ng 0 nx 0]
        (when (< i n)
          (let [q (utf8-end s (utf8-end s q e) e) k (.charCodeAt s q) r (+ q 1)]
            (cond (= k 0) (do (mi-set! mi 11 nf (type-index s mi r e)) (recur (+ i 1) (u32-end s r e) (+ nf 1) nt nm ng nx))
                  (= k 1) (let [rt (byte-at s r e)]
                            (when-not (reftype? rt) (bad "unsupported table type" r))
                            (mi-set! mi 14 nt rt) (recur (+ i 1) (limits-end s (+ r 1) e false) nf (+ nt 1) nm ng nx))
                  (= k 2) (do (mi-set! mi 15 nm (byte-at s r e)) (recur (+ i 1) (limits-end s r e true) nf nt (+ nm 1) ng nx))
                  (= k 3) (let [vt (byte-at s r e) mu (byte-at s (+ r 1) e)]
                            (when-not (valtype? vt) (bad "unsupported value type" r))
                            (when (> mu 1) (bad "invalid global mutability" (+ r 1)))
                            (mi-set! mi 12 ng vt) (mi-set! mi 13 ng mu) (recur (+ i 1) (+ r 2) nf nt nm (+ ng 1) nx))
                  :else (do (mi-set! mi 16 nx (tag-type s mi r e)) (recur (+ i 1) (u32-end s (+ r 1) e) nf nt nm ng (+ nx 1))))))))))

(defn- functions! [s at mi]
  (when (>= (sec-start at 3) 0)
    (let [p (sec-start at 3) e (sec-end at 3) n (u32 s p e) nf (vs.core/aget mi 8)]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n)
          (do (mi-set! mi 11 (+ nf i) (type-index s mi q e)) (recur (+ i 1) (u32-end s q e)))
          (exact! q e "function"))))))

(defn- tables! [s at mi]
  (when (>= (sec-start at 4) 0)
    (let [p (sec-start at 4) e (sec-end at 4) n (u32 s p e) n0 (- (vs.core/aget mi 3) n)]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n)
          (let [rt (byte-at s q e)]
            (when-not (reftype? rt) (bad "unsupported table type" q))
            (mi-set! mi 14 (+ n0 i) rt)
            (recur (+ i 1) (limits-end s (+ q 1) e false)))
          (exact! q e "table"))))))

(defn- memories! [s at mi]
  (when (>= (sec-start at 5) 0)
    (let [p (sec-start at 5) e (sec-end at 5) n (u32 s p e) n0 (- (vs.core/aget mi 4) n)]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n)
          (do (mi-set! mi 15 (+ n0 i) (byte-at s q e)) (recur (+ i 1) (limits-end s q e true)))
          (exact! q e "memory"))))))

(defn- tags! [s at mi]
  (when (>= (sec-start at 13) 0)
    (let [p (sec-start at 13) e (sec-end at 13) n (u32 s p e) n0 (- (vs.core/aget mi 5) n)]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n)
          (do (mi-set! mi 16 (+ n0 i) (tag-type s mi q e)) (recur (+ i 1) (u32-end s (+ q 1) e)))
          (exact! q e "tag"))))))

(defn- globals! [s at mi]
  (when (>= (sec-start at 6) 0)
    (let [p (sec-start at 6) e (sec-end at 6) n (u32 s p e) n0 (vs.core/aget mi 9)]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n)
          (let [vt (byte-at s q e) mu (byte-at s (+ q 1) e)]
            (when-not (valtype? vt) (bad "unsupported value type" q))
            (when (> mu 1) (bad "invalid global mutability" (+ q 1)))
            (mi-set! mi 12 (+ n0 i) vt) (mi-set! mi 13 (+ n0 i) mu)
            (recur (+ i 1) (const-expr-end s mi (+ q 2) e vt)))
          (exact! q e "global"))))))

(defn- export-name< [s ex]
  (fn [i j]
    (let [a (vs.core/aget ex (* 2 i)) b (vs.core/aget ex (* 2 j)) la (- (vs.core/aget ex (+ (* 2 i) 1)) a) lb (- (vs.core/aget ex (+ (* 2 j) 1)) b)]
      (loop [k 0]
        (cond (= k la) (< k lb)
              (= k lb) false
              (< (.charCodeAt s (+ a k)) (.charCodeAt s (+ b k))) true
              (> (.charCodeAt s (+ a k)) (.charCodeAt s (+ b k))) false
              :else (recur (+ k 1)))))))

(defn- sort-ints! [a n lt]
  (let [sift (fn [root n]
               (loop [r root]
                 (let [c (+ (* 2 r) 1)]
                   (when (< c n)
                     (let [c (if (and (< (+ c 1) n) (lt (vs.core/aget a c) (vs.core/aget a (+ c 1)))) (+ c 1) c)]
                       (when (lt (vs.core/aget a r) (vs.core/aget a c))
                         (let [t (vs.core/aget a r)] (vs.core/aset a r (vs.core/aget a c)) (vs.core/aset a c t))
                         (recur c)))))))]
    (loop [i (- (quot n 2) 1)] (when (>= i 0) (sift i n) (recur (- i 1))))
    (loop [k (- n 1)] (when (> k 0) (let [t (vs.core/aget a 0)] (vs.core/aset a 0 (vs.core/aget a k)) (vs.core/aset a k t)) (sift 0 k) (recur (- k 1))))))

(defn- export-bound [mi k at]
  (cond (= k 0) (vs.core/aget mi 1) (= k 1) (vs.core/aget mi 3) (= k 2) (vs.core/aget mi 4) (= k 3) (vs.core/aget mi 2) (= k 4) (vs.core/aget mi 5)
        :else (bad (str "invalid export kind: " k) at)))

(defn- exports! [s at mi]
  (when (>= (sec-start at 7) 0)
    (let [p (sec-start at 7) e (sec-end at 7) n (u32 s p e) ex (vs.core/int-array (* 2 (max n 1))) ix (vs.core/int-array (max n 1))]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n)
          (let [r (utf8-end s q e) k (byte-at s r e) x (u32 s (+ r 1) e)]
            (when (>= x (export-bound mi k r)) (bad (str "export variable out of range: " x) r))
            (vs.core/aset ex (* 2 i) (u32-end s q e)) (vs.core/aset ex (+ (* 2 i) 1) r) (vs.core/aset ix i i)
            (recur (+ i 1) (u32-end s (+ r 1) e)))
          (exact! q e "export")))
      (let [lt (export-name< s ex)]
        (sort-ints! ix n lt)
        (loop [i 1]
          (when (< i n)
            (when (not (lt (vs.core/aget ix (- i 1)) (vs.core/aget ix i))) (bad "duplicate export" p))
            (recur (+ i 1))))))))

(defn- start! [s at mi]
  (when (>= (sec-start at 8) 0)
    (let [p (sec-start at 8) e (sec-end at 8) f (u32 s p e)]
      (exact! (u32-end s p e) e "start")
      (when (>= f (vs.core/aget mi 1)) (bad (str "function variable out of range: " f) p))
      (let [t (mi-get mi 11 f)]
        (when (or (not= 0 (tparams mi t)) (not= 0 (tresults mi t))) (bad "start function must be nullary" p))))))

(defn- elem-items-end
  "segment i's items at r: function indices, or constant expressions of type et when exprs? -> the end"
  [s mi r e et exprs?]
  (let [n (u32 s r e)]
    (loop [k 0 c (u32-end s r e)]
      (if (< k n)
        (if exprs?
          (do (when (= 0xd2 (byte-at s c e))
                (let [f (u32 s (+ c 1) e)] (when (< f (vs.core/aget mi 1)) (mi-set! mi 18 f 1))))
              (recur (+ k 1) (const-expr-end s mi c e et)))
          (let [f (u32 s c e)]
            (when (>= f (vs.core/aget mi 1)) (bad (str "function variable out of range: " f) c))
            (mi-set! mi 18 f 1)
            (recur (+ k 1) (u32-end s c e))))
        c))))

(defn- elem-end
  "checks element segment i at q (its flags, table, offset, type, items; each function it names declared) -> its end"
  [s mi i q e]
  (let [fl (u32 s q e) r (u32-end s q e)]
    (when (> fl 7) (bad "invalid elem segment flags" q))
    (let [active (even? fl)
          explicit (and active (= 2 (bit-and fl 2)))
          tx (if explicit (u32 s r e) 0)
          r (if explicit (u32-end s r e) r)
          _ (when (and active (>= tx (vs.core/aget mi 3))) (bad (str "table variable out of range: " tx) q))
          r (if active (const-expr-end s mi r e I) r)
          exprs (= 4 (bit-and fl 4))
          bare (or (= fl 0) (= fl 4))
          kind (if bare (if exprs 0x70 0) (byte-at s r e))
          r (if bare r (+ r 1))]
      (if exprs
        (when-not (reftype? kind) (bad "unsupported element type" r))
        (when (not= kind 0) (bad "invalid elem kind" r)))
      (let [et (if exprs kind 0x70)]
        (when (and active (not= et (mi-get mi 14 tx))) (bad "type mismatch at elem segment" q))
        (mi-set! mi 17 i et)
        (elem-items-end s mi r e et exprs)))))

(defn- elems! [s at mi]
  (when (>= (sec-start at 9) 0)
    (let [p (sec-start at 9) e (sec-end at 9) n (u32 s p e)]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n) (recur (+ i 1) (elem-end s mi i q e)) (exact! q e "elem"))))))

(defn- data-end [s mi q e]
  (let [fl (u32 s q e) r (u32-end s q e)]
    (when (> fl 2) (bad "invalid data segment flags" q))
    (let [m (if (= fl 2) (u32 s r e) 0) r (if (= fl 2) (u32-end s r e) r)]
      (when (and (not= fl 1) (>= m (vs.core/aget mi 4))) (bad (str "memory variable out of range: " m) q))
      (let [r (if (= fl 1) r (const-expr-end s mi r e (mem-addr mi m))) b (+ (u32-end s r e) (u32 s r e))]
        (when (> b e) (bad "a data segment overruns its section" r))
        b))))

(defn- datas! [s at mi]
  (when (and (>= (vs.core/aget mi 19) 0) (not= (vs.core/aget mi 19) (vs.core/aget mi 7)))
    (bad "data segment count does not equal the data count section's" (sec-start at 12)))
  (when (>= (sec-start at 11) 0)
    (let [p (sec-start at 11) e (sec-end at 11) n (u32 s p e)]
      (loop [i 0 q (u32-end s p e)]
        (if (< i n) (recur (+ i 1) (data-end s mi q e)) (exact! q e "data"))))))

(defn- code! [s at mi]
  (let [nfd (- (vs.core/aget mi 1) (vs.core/aget mi 8)) ncode (sec-count s at 10)]
    (when (not= nfd ncode) (bad "function and code section have inconsistent lengths" (max 0 (sec-start at 10))))
    (when (> ncode 0)
      (let [p (sec-start at 10) e (sec-end at 10)
            ;; the largest body bounds the stacks; the most locals (parameters and declared) a function has, the
            ;; locals' region — sized per module: nothing a module allocates is reclaimed, and merge2 checks thousands
            [maxima cap-locals]
            (loop [i 0 q (u32-end s p e) mb 0 ml 0]
              (if (< i ncode)
                (let [sz (u32 s q e) b (u32-end s q e) f (+ (vs.core/aget mi 8) i)
                      _ (when (> (+ b sz) e) (bad "a function body overruns the code section" q))
                      nl (loop [g 0 r (u32-end s b (+ b sz)) nl (tparams mi (mi-get mi 11 f))]
                           (cond (= g (u32 s b (+ b sz))) nl
                                 (> nl 50000) nl
                                 :else (recur (+ g 1) (+ (u32-end s r (+ b sz)) 1) (+ nl (u32 s r (+ b sz))))))]
                  (when (> nl 50000) (bad "too many locals for the validator's bound" b))
                  (recur (+ i 1) (+ b sz) (max mb sz) (max ml nl)))
                (do (exact! q e "code") [mb ml])))
            arity (loop [t 0 a 1] (if (< t (vs.core/aget mi 0)) (recur (+ t 1) (max a (tparams mi t) (tresults mi t))) a))
            cap-stack (+ 16 (* maxima arity)) cap-frames (+ 2 maxima)
            vm (vs.core/int-array (+ 16 cap-stack (* 4 cap-frames) cap-locals))]
        (vs.core/aset vm 2 16) (vs.core/aset vm 3 (+ 16 cap-stack)) (vs.core/aset vm 4 cap-stack) (vs.core/aset vm 5 cap-frames)
        (vs.core/aset vm 7 (+ 16 cap-stack (* 4 cap-frames))) (vs.core/aset vm 8 cap-locals)
        (loop [i 0 q (u32-end s p e)]
          (when (< i ncode)
            (let [sz (u32 s q e) b (u32-end s q e)]
              (body! s vm mi (+ (vs.core/aget mi 8) i) b (+ b sz))
              (recur (+ i 1) (+ b sz)))))))))

(defn- names-end
  "a name map at p (count; index, name): every name UTF-8; with ordered?, the indices strictly increasing and below
   bound -> the end"
  [s p e ordered? bound what]
  (let [n (u32 s p e)]
    (loop [i 0 q (u32-end s p e) last -1]
      (if (< i n)
        (let [x (u32 s q e)]
          (when ordered?
            (when (= x last) (bad (str "duplicate " what " name: " x) q))
            (when (< x last) (bad (str what " index out of order: " x) q))
            (when (>= x bound) (bad (str "invalid " what " index: " x) q)))
          (recur (+ i 1) (utf8-end s (u32-end s q e) e) x))
        q))))

(defn- name-section!
  "a `name` section's payload [p, e), as wabt reads it: subsections in increasing order (the module's first), each
   consumed exactly; function names and each function's local names ordered (the functions below the function
   count); the type, table, memory, global, elem, data and tag maps read for their names only; any other subsection
   skipped"
  [s mi p e]
  (loop [p p last -1]
        (when (< p e)
          (let [t (u32 s p e) q (u32-end s p e) sz (u32 s q e) b (u32-end s q e) end (+ b sz)]
            (when (and (>= last 0) (= t last)) (bad "duplicate sub-section" p))
            (when (and (>= last 0) (< t last)) (bad "out-of-order sub-section" p))
            (when (> end e) (bad "invalid sub-section size: extends past end" p))
            (let [r (cond (= sz 0) end
                          (= t 0) (utf8-end s b end)
                          (= t 1) (names-end s b end true (vs.core/aget mi 1) "function")
                          (= t 2) (let [n (u32 s b end)]
                                    (loop [i 0 c (u32-end s b end) lastf -1]
                                      (if (< i n)
                                        (let [f (u32 s c end)]
                                          (when (<= f lastf) (bad (str "locals function index out of order: " f) c))
                                          (when (>= f (vs.core/aget mi 1)) (bad (str "invalid function index: " f) c))
                                          (recur (+ i 1) (names-end s (u32-end s c end) end true 4294967296 "local") f))
                                        c)))
                          (or (= t 3) (= t 10) (> t 11)) end
                          :else (names-end s b end false 0 ""))]
              (when (not= r end) (bad "unfinished sub-section" r))
              (recur end t))))))

(defn check
  "nil when the bytes b are a valid module, else the reason (a string naming the defect and its offset). b is a binary
   or a byte string: a binary is read through ONE string view (rt-bin-str, one copy: no binary sub-range row yet)"
  [b]
  (try
    (let [s (if (binary? b) (vs.core/rt-bin-str b) b) n (.-length s)]
      (when (< n 4) (bad "unable to read the magic" 0))
      (when-not (and (= (.charCodeAt s 0) 0) (= (.charCodeAt s 1) 0x61) (= (.charCodeAt s 2) 0x73) (= (.charCodeAt s 3) 0x6d))
        (bad "bad magic value" 4))
      (when (< n 8) (bad "unable to read the version" 4))
      (when-not (and (= (.charCodeAt s 4) 1) (= (.charCodeAt s 5) 0) (= (.charCodeAt s 6) 0) (= (.charCodeAt s 7) 0))
        (bad "bad wasm file version" 8))
      (let [at (scan-sections s n) mi (module-info s at)]
        (types! s at mi)
        (imports! s at mi)
        (functions! s at mi)
        (tables! s at mi)
        (memories! s at mi)
        (tags! s at mi)
        (globals! s at mi)
        (exports! s at mi)
        (start! s at mi)
        (elems! s at mi)
        (code! s at mi)
        (datas! s at mi)
        (loop [p 8]                                     ; every `name` section, in order
          (when (< p n)
            (let [q (u32-end s (+ p 1) n) e (+ q (u32 s (+ p 1) n))]
              (when (and (= 0 (.charCodeAt s p)) (name-section? s q e)) (name-section! s mi (utf8-end s q e) e))
              (recur e))))
        nil))
    (catch Exception e (str (ex-message e) " at " (:at (ex-data e))))))

(defn valid? "whether the bytes b (a binary or a byte string) are a valid module" [b] (nil? (check b)))
