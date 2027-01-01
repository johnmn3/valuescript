;; wasm.vs — the module's binary, read: every section into flat records, a function's code left where it is and decoded
;; one instruction at a time (`decode`). In the spelling of vs.toolchain.modc-surface.
;;
;; A value type is one word: its code (0x7f i32 … 0x7b v128, 0x64 ref, 0x63 ref null) and, over 8 bits, a reference's
;; heap type (an index, or a negative code). The short forms (funcref, externref …) are read as the ref null they mean.

(ns wasm)

;; ── bytes and numbers ─────────────────────────────────────────────────────────────────────────────────────────

(global IN 0) (global IN-END 0)          ;; the module's bytes
(global P 0) (global E 0)                ;; the next byte, the end of what is being read

(defn u8 [] (if (>= P E) (do (bad "length out of bounds") 0) (let [b (ld8 P)] (inc! P) b)))

(defn u32 []
  (let [b (u8)]
    (if (< b 128)
      b
      (let [r (bit-and b 127) sh 7]
        (while 1
          (set! b (u8))
          (when (and (= sh 28) (> b 15)) (bad (if (< b 128) "integer too large" "integer representation too long")))
          (set! r (bit-or r (shl (bit-and b 127) sh)))
          (when (< b 128) (break))
          (add! sh 7))
        r))))

(defn s32 []
  (let [r 0 sh 0 b 0]
    (while 1
      (set! b (u8))
      (set! r (bit-or r (shl (bit-and b 127) sh)))
      (when (= sh 28)
        (when (>= b 128) (bad "integer representation too long"))
        (when (and (not= (bit-and b 0x78) 0) (not= (bit-and b 0x78) 0x78)) (bad "integer too large"))
        (return r))
      (add! sh 7)
      (when (< b 128) (break)))
    (if (bit-and b 64) (bit-or r (shl 0xffffffff sh)) r)))

(defn s64-leb :i64 []
  (let [:i64 r 0 sh 0 b 0]
    (while 1
      (set! b (u8))
      (set! r (bit-or r (shl (u64 (bit-and b 127)) (u64 sh))))
      (when (= sh 63)
        (when (>= b 128) (bad "integer representation too long"))
        (when (and (not= b 0) (not= b 127)) (bad "integer too large"))
        (return r))
      (add! sh 7)
      (when (< b 128) (break)))
    (if (bit-and b 64) (bit-or r (shl (i64 -1) (u64 sh))) r)))

(defn how-many "a count of things of a byte or more each" []
  (let [n (u32)] (when (> n (- E P)) (bad "length out of bounds")) n))

(defn skip :none [n] (when (> n (- E P)) (bad "length out of bounds")) (add! P n))

(defn check-utf8 :none [p n]
  (let [e (+ p n)]
    (while (< p e)
      (let [b (ld8 p) more 0 lo 128 hi 191]
        (inc! p)
        (cond (< b 128) (set! more 0)
              (< b 0xc2) (set! more 9)
              (< b 0xe0) (set! more 1)
              (< b 0xf0) (do (set! more 2) (when (= b 0xe0) (set! lo 0xa0)) (when (= b 0xed) (set! hi 0x9f)))
              (< b 0xf5) (do (set! more 3) (when (= b 0xf0) (set! lo 0x90)) (when (= b 0xf4) (set! hi 0x8f)))
              :else (set! more 9))
        (when (> more (- e p)) (bad "malformed UTF-8 encoding"))
        (while more
          (let [c (ld8 p)]
            (when (or (< c lo) (> c hi)) (bad "malformed UTF-8 encoding"))
            (set! lo 128) (set! hi 191) (inc! p) (set! more (dec more))))))))

(defn name-text "a name, as a text" []
  (let [n (how-many) p P] (skip n) (check-utf8 p n) (text-of p n)))

;; ── value types ───────────────────────────────────────────────────────────────────────────────────────────────

(const T-I32 0x7f) (const T-I64 0x7e) (const T-F32 0x7d) (const T-F64 0x7c) (const T-V128 0x7b)
(const T-BOT 0)                          ;; what unreachable code pops
(const R-NULL 0x63) (const R-REF 0x64)
(const H-NOEXN -12) (const H-NOFUNC -13) (const H-NOEXTERN -14) (const H-NONE -15) (const H-FUNC -16)
(const H-EXTERN -17) (const H-ANY -18) (const H-EQ -19) (const H-I31 -20) (const H-STRUCT -21) (const H-ARRAY -22)
(const H-EXN -23) (const H-BOT -1)

(defn ref-type [code heap] (bit-or code (shl heap 8)))
(defn type-code [t] (bit-and t 255))
(defn heap-of [t] (shrs t 8))
(defn ref? [t] (let [c (bit-and t 255)] (or (= c R-NULL) (= c R-REF))))

(global NTYPES 0) (global TYPES 0) (global TYPES-DONE 0)

(defn check-heap :none [h]
  (if (>=s h 0)
    (when (and TYPES-DONE (>= h NTYPES)) (bad "unknown type"))
    (when (or (>s h H-NOEXN) (<s h H-EXN)) (bad "malformed heap type"))))

(defn heap-type []
  (let [h (s32)] (when (>=s h 0x800000) (bad "unknown type")) (check-heap h) h))

(defn type-of-code [c]
  (cond (and (>= c T-V128) (<= c T-I32)) c
        (and (>= c 0x69) (<= c 0x74)) (ref-type R-NULL (- c 0x80))
        (or (= c R-NULL) (= c R-REF)) (ref-type c (heap-type))
        :else (do (bad "malformed value type") 0)))

(defn value-type [] (type-of-code (u32)))

;; ── the type section ──────────────────────────────────────────────────────────────────────────────────────────

(const K-FUNC 0) (const K-STRUCT 1) (const K-ARRAY 2)
;; NP parameters at PP, NR results after them at RP (a struct's or an array's fields: NP pairs of type and mutability)
(fields T_ KIND NP PP NR RP BASE GROUP FINAL NSUP SUP SIG CODE)
(const S-I8 0x78) (const S-I16 0x77)     ;; a field's packed types

(defn type-at [i] (+ TYPES (* i T_SIZE)))
(defn func-type "the record of a function type" [i]
  (when (>= i NTYPES) (bad "unknown type"))
  (let [t (type-at i)] (when (ld t T_KIND) (bad "a function type is expected")) t))

(defn mutability [] (let [m (u8)] (when (> m 1) (bad "malformed mutability")) m))

(defn field-type :none [p]
  (let [c (u32)]
    (st p 0 (if (or (= c S-I8) (= c S-I16)) c (type-of-code c)))
    (st p 4 (mutability))))

(defn comp-type :none [t c]
  (cond
    (= c 0x60)
    (let [n (how-many) p (alloc (* 4 n))]
      (st t T_KIND K-FUNC) (st t T_NP n) (st t T_PP p)
      (for [i 0 n] (st (+ p (* 4 i)) 0 (value-type)))
      (let [m (how-many) r (alloc (* 4 m))]
        (st t T_NR m) (st t T_RP r)
        (for [i 0 m] (st (+ r (* 4 i)) 0 (value-type)))))
    (or (= c 0x5e) (= c 0x5f))
    (let [n (if (= c 0x5e) 1 (how-many)) p (alloc (* 8 n))]
      (st t T_KIND (if (= c 0x5e) K-ARRAY K-STRUCT)) (st t T_NP n) (st t T_PP p) (st t T_NR 0) (st t T_RP 0)
      (for [i 0 n] (field-type (+ p (* 8 i)))))
    :else (bad "malformed composite type")))

(global TYPES-CAP 0)

(defn sub-type :none [c base group]
  (when (= NTYPES TYPES-CAP)
    (let [p (alloc (* 2 (* TYPES-CAP T_SIZE)))]
      (copy p TYPES (* NTYPES T_SIZE)) (set! TYPES p) (set! TYPES-CAP (* 2 TYPES-CAP))))
  (let [t (type-at NTYPES)]
    (st t T_BASE base) (st t T_GROUP group) (st t T_FINAL 1) (st t T_NSUP 0) (st t T_SUP 0) (st t T_SIG 0) (st t T_CODE 0)
    (if (or (= c 0x50) (= c 0x4f))
      (let [n (how-many) p (alloc (* 4 n))]
        (st t T_FINAL (= c 0x4f)) (st t T_NSUP n) (st t T_SUP p)
        (for [i 0 n] (st (+ p (* 4 i)) 0 (u32)))
        (comp-type t (u32)))
      (comp-type t c))
    (inc! NTYPES)))

(defn read-types :none []
  (let [n (how-many)]
    (set! TYPES-CAP (+ n 1))
    (set! TYPES (alloc (* TYPES-CAP T_SIZE)))
    (for [i 0 n]
      (let [c (u32)]
        (if (= c 0x4e)
          (let [m (how-many) base NTYPES] (for [j 0 m] (sub-type (u32) base m)))
          (sub-type c NTYPES 1))))
    (set! TYPES-DONE 1)))

;; ── the other sections ────────────────────────────────────────────────────────────────────────────────────────
;; An index space holds its imports first. A constant expression is kept as its (start, end).

(const X-FUNC 0) (const X-TABLE 1) (const X-MEMORY 2) (const X-GLOBAL 3) (const X-TAG 4)

(fields M_ MOD NAME KIND AT) (global NIMPORTS 0) (global IMPORTS 0)    ;; AT: its index in its space
(global FUNCS 0) (global NFI 0)                                        ;; a vec: each function's type index
(fields TB_ TYPE MIN MAX INIT INIT-END) (global TABLES 0) (global NTI 0) (global NTABLES 0)
(fields ME_ MIN MAX SHARED) (global MEMS 0) (global NMI 0) (global NMEMS 0)
(fields G_ TYPE MUT INIT INIT-END) (global GLOBALS 0) (global NGI 0) (global NGLOBALS 0)
(global TAGS 0) (global NTAGI 0)                                       ;; a vec: each tag's type index
(fields X_ NAME KIND AT) (global NEXPORTS 0) (global EXPORTS 0)
(global START 0)                                                       ;; the start function, -1: none
(fields EL_ MODE TABLE OFF OFF-END TYPE N FUNCS INITS) (global NELEMS 0) (global ELEMS 0)
(const E-ACTIVE 0) (const E-PASSIVE 1) (const E-DECLARED 2)            ;; FUNCS: indexes · INITS: (start, end) pairs, or 0
(fields D_ MODE MEM OFF OFF-END AT LEN) (global NDATA 0) (global DATA 0)
(global DATA-COUNT 0)                                                  ;; -1: no such section
(fields C_ AT END) (global NCODE 0) (global CODE 0)

(defn table-at [i] (+ TABLES (* i TB_SIZE)))
(defn mem-at [i] (+ MEMS (* i ME_SIZE)))
(defn global-at [i] (+ GLOBALS (* i G_SIZE)))
(defn elem-at [i] (+ ELEMS (* i EL_SIZE)))
(defn data-at [i] (+ DATA (* i D_SIZE)))
(defn import-at [i] (+ IMPORTS (* i M_SIZE)))
(defn export-at [i] (+ EXPORTS (* i X_SIZE)))

(defn grown "an array of have records of size bytes, with room for more" [at have more size]
  (let [p (alloc (* (+ have more) size))] (copy p at (* have size)) p))

(const TABLE-MAX 10000000)

(defn table-type :none [t type import?]
  (when-not (ref? type) (bad "a table of no reference type"))
  (let [k (u8) lo (u32) hi TABLE-MAX]
    (when (and (not= k 0) (not= k 1) (not (and import? (= k 3)))) (bad "malformed table limits"))
    (when k (set! hi (u32)))
    (when (> lo hi) (bad "size minimum must not be greater than maximum"))
    (st t TB_TYPE type)
    (st t TB_MIN (if (< lo TABLE-MAX) lo TABLE-MAX))
    (st t TB_MAX (if (< hi TABLE-MAX) hi TABLE-MAX))
    (st t TB_INIT 0) (st t TB_INIT-END 0)))

(defn memory-type :none [m]
  (let [k (u8) lo (u32) hi 65536]
    (when (or (= k 2) (> k 3)) (bad "malformed memory limits"))
    (when k (set! hi (u32)))
    (when (or (> lo 65536) (> hi 65536)) (bad "memory size must be at most 65536 pages (4GiB)"))
    (when (> lo hi) (bad "size minimum must not be greater than maximum"))
    (st m ME_MIN lo) (st m ME_MAX hi) (st m ME_SHARED (= k 3))))

(defn read-imports :none []
  (let [n (how-many)]
    (set! IMPORTS (alloc (* n M_SIZE)))
    (set! TABLES (alloc (* n TB_SIZE))) (set! MEMS (alloc (* n ME_SIZE))) (set! GLOBALS (alloc (* n G_SIZE)))
    (for [i 0 n]
      (let [m (import-at i)]
        (st m M_MOD (name-text)) (st m M_NAME (name-text))
        (let [k (u8)]
          (st m M_KIND k)
          (switch k
            (X-FUNC (st m M_AT (vlen FUNCS)) (vpush FUNCS (u32)))
            (X-TABLE (st m M_AT NTABLES) (table-type (table-at NTABLES) (value-type) 1) (inc! NTABLES))
            (X-MEMORY (st m M_AT NMEMS) (memory-type (mem-at NMEMS)) (inc! NMEMS))
            (X-GLOBAL (st m M_AT NGLOBALS)
              (let [g (global-at NGLOBALS)]
                (st g G_TYPE (value-type)) (st g G_MUT (mutability)) (st g G_INIT 0) (st g G_INIT-END 0) (inc! NGLOBALS)))
            (X-TAG (st m M_AT (vlen TAGS)) (u8) (vpush TAGS (u32)))
            (else (bad "malformed import kind"))))))
    (set! NIMPORTS n)
    (set! NFI (vlen FUNCS)) (set! NTI NTABLES) (set! NMI NMEMS) (set! NGI NGLOBALS) (set! NTAGI (vlen TAGS))))

(defn read-tables :none []
  (let [n (how-many)]
    (set! TABLES (grown TABLES NTABLES n TB_SIZE))
    (for [i 0 n]
      (let [t (table-at NTABLES) c (u32)]
        (if (= c 0x40)
          (do (when (u32) (bad "malformed table"))
              (table-type t (value-type) 0)
              (st t TB_INIT P) (skip-expr) (st t TB_INIT-END P))
          (table-type t (type-of-code c) 0))
        (inc! NTABLES)))))

(defn read-memories :none []
  (let [n (how-many)]
    (set! MEMS (grown MEMS NMEMS n ME_SIZE))
    (for [i 0 n] (memory-type (mem-at NMEMS)) (inc! NMEMS))))

(defn read-globals :none []
  (let [n (how-many)]
    (set! GLOBALS (grown GLOBALS NGLOBALS n G_SIZE))
    (for [i 0 n]
      (let [g (global-at NGLOBALS)]
        (st g G_TYPE (value-type)) (st g G_MUT (mutability))
        (st g G_INIT P) (skip-expr) (st g G_INIT-END P)
        (inc! NGLOBALS)))))

(defn read-exports :none []
  (let [n (how-many)]
    (set! EXPORTS (alloc (* n X_SIZE)))
    (for [i 0 n]
      (let [x (export-at i)]
        (st x X_NAME (name-text)) (st x X_KIND (u8)) (st x X_AT (u32))
        (when (> (ld x X_KIND) X-TAG) (bad "malformed export kind"))))
    (set! NEXPORTS n)))

(defn read-element :none [el]
  (let [k (u32) passive (bit-and k 1) second (bit-and k 2) exprs (bit-and k 4)]
    (when (> k 7) (bad "malformed element segment"))
    (st el EL_MODE (cond (not passive) E-ACTIVE second E-DECLARED :else E-PASSIVE))
    (st el EL_TABLE 0) (st el EL_OFF 0) (st el EL_OFF-END 0) (st el EL_FUNCS 0) (st el EL_INITS 0)
    (when-not passive
      (when second (st el EL_TABLE (u32)))
      (st el EL_OFF P) (skip-expr) (st el EL_OFF-END P))
    (st el EL_TYPE (ref-type (if (and exprs (not (or passive second))) R-NULL R-REF) H-FUNC))
    (when (or passive second)
      (if exprs
        (let [t (value-type)] (when-not (ref? t) (bad "malformed reference type")) (st el EL_TYPE t))
        (when (u32) (bad "malformed element kind"))))
    (let [n (how-many) at (alloc (* n (if exprs 8 4)))]
      (st el EL_N n)
      (if exprs
        (do (st el EL_INITS at)
            (for [i 0 n] (st (+ at (* 8 i)) 0 P) (skip-expr) (st (+ at (* 8 i)) 4 P)))
        (do (st el EL_FUNCS at)
            (for [i 0 n] (st (+ at (* 4 i)) 0 (u32))))))))

(defn read-elements :none []
  (let [n (how-many)]
    (set! ELEMS (alloc (* n EL_SIZE)))
    (for [i 0 n] (read-element (elem-at i)))
    (set! NELEMS n)))

(defn read-data :none []
  (let [n (how-many)]
    (set! DATA (alloc (* n D_SIZE)))
    (for [i 0 n]
      (let [d (data-at i) k (u32)]
        (when (> k 2) (bad "malformed data segment"))
        (st d D_MODE (= k 1)) (st d D_MEM 0) (st d D_OFF 0) (st d D_OFF-END 0)
        (when (= k 2) (st d D_MEM (u32)))
        (when-not (= k 1) (st d D_OFF P) (skip-expr) (st d D_OFF-END P))
        (let [len (u32)] (st d D_AT P) (st d D_LEN len) (skip len))))
    (set! NDATA n)))

(defn read-code :none []
  (let [n (how-many)]
    (set! CODE (alloc (* n C_SIZE)))
    (for [i 0 n]
      (let [len (u32) c (+ CODE (* i C_SIZE))] (st c C_AT P) (skip len) (st c C_END P)))
    (set! NCODE n)))

(defn section :none [id]
  (switch id
    (0 (let [n (how-many) p P] (skip n) (check-utf8 p n) (set! P E)))
    (1 (read-types))
    (2 (read-imports))
    (3 (let [n (how-many)] (for [i 0 n] (vpush FUNCS (u32)))))
    (4 (read-tables))
    (5 (read-memories))
    (6 (read-globals))
    (7 (read-exports))
    (8 (set! START (u32)) (when (= START 0xffffffff) (bad "unknown function")))
    (9 (read-elements))
    (10 (read-code))
    (11 (read-data))
    (12 (set! DATA-COUNT (u32)))
    (13 (let [n (how-many)] (for [i 0 n] (u8) (vpush TAGS (u32)))))
    (else (bad "malformed section id"))))

;; the order the sections come in, by id: a custom one (0) goes anywhere, the tags (13) too, once
(words SECTION-RANK 0 1 2 3 4 5 6 7 8 9 11 12 10 0)

(global READING 0)                       ;; is read-module at work?

(defn read-module :none "the module's bytes, IN to IN-END, into the records above" []
  (set! NTYPES 0) (set! TYPES 0) (set! TYPES-DONE 0) (set! NIMPORTS 0) (set! IMPORTS 0)
  (set! FUNCS (vec-new 64)) (set! NFI 0) (set! TAGS (vec-new 4)) (set! NTAGI 0)
  (set! TABLES 0) (set! NTI 0) (set! NTABLES 0) (set! MEMS 0) (set! NMI 0) (set! NMEMS 0)
  (set! GLOBALS 0) (set! NGI 0) (set! NGLOBALS 0) (set! NEXPORTS 0) (set! EXPORTS 0) (set! START 0xffffffff)
  (set! NELEMS 0) (set! ELEMS 0) (set! NDATA 0) (set! DATA 0) (set! DATA-COUNT 0xffffffff) (set! NCODE 0) (set! CODE 0)
  (set! LIST (vec-new 64))
  (set! P IN) (set! E IN-END) (set! AT 0) (set! READING 1)
  (when (or (< (- E P) 8) (or (not= (ld P) 0x6d736100) (not= (ld P 4) 1))) (bad "no wasm module of version 1"))
  (add! P 8)
  (let [rank 0 tags 0]
    (while (< P IN-END)
      (let [id (u8) len (u32)]
        (when (> len (- IN-END P)) (bad "length out of bounds"))
        (when (> id 13) (bad "malformed section id"))
        (let [r (ld (+ SECTION-RANK (* 4 id)))]
          (when r (when (<= r rank) (bad "unexpected content after last section")) (set! rank r))
          (when (= id 13) (when tags (bad "two tag sections")) (set! tags 1)))
        (set! E (+ P len))
        (section id)
        (when (not= P E) (bad "section size mismatch"))
        (set! E IN-END)))
    (set! READING 0)))

;; ── one instruction ───────────────────────────────────────────────────────────────────────────────────────────

(global AT 0)                            ;; where it begins (0: no instruction is being read), for a refusal to say
(global OPC 0)                           ;; its key (ops.vs)
(global ROW 0)                           ;; its row
(global IA 0) (global IB 0) (global IC 0) (global ID 0)   ;; its numbers: of a memory access align, offset, memory, lane
(global IL :i64 0)                       ;; a constant's bits (an i32's or f32's: zero-extended)
(global BLK 0)                           ;; a block's type: a type index, or BLK-VALUE and the type in IA, or BLK-EMPTY
(const BLK-EMPTY -1) (const BLK-VALUE -2)
(global LIST 0)                          ;; a vec: br_table's labels (the default last) · the catches, (op tag label) each

(defn block-type :none []
  (let [:i64 r 0 sh 0 b 0]
    (while 1
      (set! b (u8))
      (when (and (= sh 28) (and (> (bit-and b 127) 0x0f) (< (bit-and b 127) 0x70))) (bad "integer too large"))
      (set! r (bit-or r (shl (u64 (bit-and b 127)) (u64 sh))))
      (add! sh 7)
      (when (< b 128) (break))
      (when (= sh 35) (bad "integer representation too long")))
    (when (bit-and b 64) (set! r (bit-or r (shl (i64 -1) (u64 sh)))))
    (cond (>=s r 0) (do (set! BLK (wrap r)) (when (>= BLK NTYPES) (bad "unknown type")))
          (= r (i64 -64)) (set! BLK BLK-EMPTY)
          (<s r (i64 -64)) (bad "invalid block type")
          :else (do (set! BLK BLK-VALUE) (set! IA (type-of-code (wrap (+ r 128))))))))

(defn f32-bits [] (skip 4) (ld (- P 4)))

(defn catches :none []
  (let [n (how-many)]
    (st LIST V_N 0)
    (for [i 0 n]
      (let [k (u8)]
        (when (> k 3) (bad "malformed catch clause"))
        (vpush LIST k)
        (vpush LIST (if (< k 2) (u32) 0))
        (vpush LIST (u32))))))

(defn memarg :none []
  (let [k (u32)]
    (set! IA (bit-and k 63))
    (set! IC (if (shr k 6) (u32) 0))
    (set! IB (u32))))

(defn no-opcode :never "byte b, and the number n after a prefix, is no instruction" [b n]
  (text-open)
  (e "illegal opcode 0x" (hex2 b))
  (when (>= b 0xfb) (e " 0x" (puthex n)))
  (bad (text-close)))

(defn decode :none "the instruction at P, into the globals above" []
  (set! AT P)
  (let [b (u8) n 0]
    (when (>= b 0xfb)
      (set! n (u32))
      (when (or (= b 0xff) (> n 255)) (no-opcode b n)))
    (set! OPC (if (>= b 0xfb) (+ (* 256 (- b 0xfa)) n) b))
    (set! ROW (+ OPS (* OPC O_SIZE)))
    (when (= 0 (ld ROW O_NAME)) (no-opcode b n))
    (switch (ld ROW O_IMM)
      (0)
      (I-U (set! IA (u32)))
      (I-UU (set! IA (u32)) (set! IB (u32)))
      (I-S (set! IA (s32)) (set! IL (u64 IA)))
      (I-S64 (set! IL (s64-leb)))
      (I-F32 (set! IA (f32-bits)) (set! IL (u64 IA)))
      (I-F64 (skip 8) (set! IL (ld64 (- P 8))))
      (I-BYTE (set! IA (u8)))
      (I-BLOCK (block-type))
      (I-TABLE (let [n (how-many)]
                 (st LIST V_N 0)
                 (for [i 0 (inc n)] (vpush LIST (u32)))))
      (I-TRY (block-type) (catches))
      (I-TYPES (let [n (how-many)]
                 (st LIST V_N 0)
                 (for [i 0 n] (vpush LIST (value-type)))))
      (I-V128 (set! IA P) (skip 16))
      (I-MEM (memarg))
      (I-MEMLANE (memarg) (set! ID (u32)))
      (else (set! IA (u8)) (set! IB (u32)) (s32) (s32)))))

(const END-OP 0x0b)

(defn skip-expr :none "past a constant expression, its end included" []
  (while 1 (decode) (when (= OPC END-OP) (break)))
  (set! AT 0))
