;; check.vs — is the module valid? The specification's algorithm (its appendix): a stack of operand types and a stack of
;; control frames, kept up instruction by instruction. In the spelling of vs.toolchain.modc-surface.
;;
;; The first thing found wrong ends the run (`bad`). `check-module` is everything but the code; a body is walked by
;; `body-start` and then, per decoded instruction, `check` — the translation of an instruction runs right after its
;; check, so it may rely on every index and every operand. The garbage-collection instructions (the 0xfb prefix) are
;; refused by name rather than checked: no engine here runs them.
;;
;; WHERE IT DIFFERS from the Java translator it replaced (ModC over the Endive parser), found by feeding both 27,000
;; damaged modules. Everything else is taken or refused alike.
;;   refused here, taken there    a name that is no UTF-8 · the export of an index that does not exist · a function body
;;                                without its END, or longer than its size says · more in a constant expression than its
;;                                one constant (the extended forms: Java wrote the first constant and dropped the rest) ·
;;                                a heap type the format does not name · an unassigned number after a prefix byte · a garbage-collection
;;                                instruction in code nothing reaches
;;   taken here, refused there    a damaged "name" section: a custom section says nothing about the module's meaning,
;;                                and the format says a damaged one is ignored
;;   refused by both, 1 for 3     or 3 for 1, when a module has something invalid and something unsupported: the first
;;                                one met decides, and the two do not walk a module in the same order
;;   taken by both                two exports of one name (the format forbids it)

(ns check)

;; ── types that match ──────────────────────────────────────────────────────────────────────────────────────────

(defn same-ref "do two heap types of the rec groups at b1 and b2 (g types each) name the same type?" [h1 b1 h2 b2 g]
  (cond (or (<s h1 0) (<s h2 0)) (= h1 h2)
        (or (< (- h1 b1) g) (< (- h2 b2) g)) (= (- h1 b1) (- h2 b2))
        :else (same-type h1 h2)))

(defn same-value [v1 b1 v2 b2 g]
  (cond (not= (type-code v1) (type-code v2)) 0
        (not (ref? v1)) 1
        :else (same-ref (heap-of v1) b1 (heap-of v2) b2 g)))

(defn same-type "are types i and j equal, a rec group's references to itself read by position?" [i j]
  (when (= i j) (return 1))
  (let [a (type-at i) b (type-at j) b1 (ld a T_BASE) b2 (ld b T_BASE) g (ld a T_GROUP)]
    (when (or (not= g (ld b T_GROUP)) (not= (- i b1) (- j b2))) (return 0))
    (for [k 0 g]
      (let [x (type-at (+ b1 k)) y (type-at (+ b2 k)) n (ld x T_NP) step (if (ld x T_KIND) 8 4)]
        (when (or (not= (ld x T_FINAL) (ld y T_FINAL)) (not= (ld x T_NSUP) (ld y T_NSUP))) (return 0))
        (when (or (not= (ld x T_KIND) (ld y T_KIND)) (or (not= n (ld y T_NP)) (not= (ld x T_NR) (ld y T_NR)))) (return 0))
        (for [s 0 (ld x T_NSUP)]
          (when-not (same-ref (ld (+ (ld x T_SUP) (* 4 s))) b1 (ld (+ (ld y T_SUP) (* 4 s))) b2 g) (return 0)))
        (for [s 0 n]
          (let [p (+ (ld x T_PP) (* step s)) q (+ (ld y T_PP) (* step s))]
            (when-not (same-value (ld p) b1 (ld q) b2 g) (return 0))
            (when (= step 8) (when (not= (ld p 4) (ld q 4)) (return 0)))))
        (for [s 0 (ld x T_NR)]
          (when-not (same-value (ld (+ (ld x T_RP) (* 4 s))) b1 (ld (+ (ld y T_RP) (* 4 s))) b2 g) (return 0)))))
    1))

(defn data-kind? "a struct or an array" [h] (and (>=s h 0) (not= (ld (type-at h) T_KIND) K-FUNC)))

(defn heap-matches [a b]
  (when (or (= a b) (= a H-BOT)) (return 1))
  (when (>=s a 0)
    (let [t (type-at a) k (ld t T_KIND)]
      (when (<s b 0)
        (return (cond (= b H-FUNC) (= k K-FUNC)
                      (or (= b H-ANY) (= b H-EQ)) (not= k K-FUNC)
                      (= b H-STRUCT) (= k K-STRUCT)
                      :else (and (= b H-ARRAY) (= k K-ARRAY)))))
      (for [i 0 (ld t T_NSUP)] (when (heap-matches (ld (+ (ld t T_SUP) (* 4 i))) b) (return 1)))
      (return (same-type a b))))
  (cond
    (= a H-NONE) (or (= b H-ANY) (data-kind? b))
    (= a H-NOFUNC) (or (= b H-FUNC) (and (>=s b 0) (not (data-kind? b))))
    (= a H-NOEXTERN) (= b H-EXTERN)
    (= a H-NOEXN) (= b H-EXN)
    (or (= a H-I31) (or (= a H-STRUCT) (= a H-ARRAY))) (or (= b H-EQ) (= b H-ANY))
    :else (and (= a H-EQ) (= b H-ANY))))

(defn matches "is a value of type a one of type b?" [a b]
  (cond (or (= a b) (= a T-BOT)) 1
        (not (and (ref? a) (ref? b))) 0
        (and (= (type-code a) R-NULL) (= (type-code b) R-REF)) 0
        :else (heap-matches (heap-of a) (heap-of b))))

;; ── the module but its code ───────────────────────────────────────────────────────────────────────────────────

(defn bound-ref :none [v limit] (when (and (ref? v) (>=s (heap-of v) limit)) (bad "unknown type")))

(defn packed? [t] (or (= t S-I8) (= t S-I16)))
(defn field-matches [p q]
  (let [a (ld p) b (ld q)]
    (cond (not= (ld p 4) (ld q 4)) 0
          (or (packed? a) (packed? b)) (= a b)
          (ld p 4) (and (matches a b) (matches b a))
          :else (matches a b))))

(defn check-super :none [t s]
  (let [ok (= (ld t T_KIND) (ld s T_KIND)) n (ld s T_NP)]
    (when (ld s T_FINAL) (set! ok 0))
    (when ok
      (if (= (ld t T_KIND) K-FUNC)
        (if (or (not= n (ld t T_NP)) (not= (ld t T_NR) (ld s T_NR)))
          (set! ok 0)
          (do (for [i 0 n]
                (when-not (matches (ld (+ (ld s T_PP) (* 4 i))) (ld (+ (ld t T_PP) (* 4 i)))) (set! ok 0)))
              (for [i 0 (ld t T_NR)]
                (when-not (matches (ld (+ (ld t T_RP) (* 4 i))) (ld (+ (ld s T_RP) (* 4 i)))) (set! ok 0)))))
        (if (< (ld t T_NP) n)
          (set! ok 0)
          (for [i 0 n] (when-not (field-matches (+ (ld t T_PP) (* 8 i)) (+ (ld s T_PP) (* 8 i))) (set! ok 0))))))
    (when-not ok (bad "sub type does not match super type"))))

(defn check-types :none []
  (for [i 0 NTYPES]
    (let [t (type-at i) limit (+ (ld t T_BASE) (ld t T_GROUP)) step (if (ld t T_KIND) 8 4)]
      (for [k 0 (ld t T_NP)] (bound-ref (ld (+ (ld t T_PP) (* step k))) limit))
      (for [k 0 (ld t T_NR)] (bound-ref (ld (+ (ld t T_RP) (* 4 k))) limit))
      (for [k 0 (ld t T_NSUP)] (when (>= (ld (+ (ld t T_SUP) (* 4 k))) limit) (bad "unknown type")))))
  (for [i 0 NTYPES]
    (let [t (type-at i)]
      (for [k 0 (ld t T_NSUP)] (check-super t (type-at (ld (+ (ld t T_SUP) (* 4 k)))))))))

(defn func-of "the type record of function i" [i]
  (when (>= i (vlen FUNCS)) (bad "unknown function"))
  (type-at (vat FUNCS i)))

(global CONSTS 0)                        ;; a vec: the operand types of the constant expression being checked

(defn const-op2 :none [t]
  (let [n (vlen CONSTS)]
    (when (or (< n 2) (or (not= (vat CONSTS (- n 1)) t) (not= (vat CONSTS (- n 2)) t))) (bad "type mismatch"))
    (st CONSTS V_N (dec n))))

(defn check-const :none "a constant expression that answers a want and reads no global from limit on" [at end want limit]
  (set! P at) (set! E end)
  (st CONSTS V_N 0)
  (while 1
    (decode)
    (switch OPC
      (0x41 (vpush CONSTS T-I32))
      (0x42 (vpush CONSTS T-I64))
      (0x43 (vpush CONSTS T-F32))
      (0x44 (vpush CONSTS T-F64))
      ([0x6a 0x6b 0x6c] (const-op2 T-I32))
      ([0x7c 0x7d 0x7e] (const-op2 T-I64))
      (0xd0 (check-heap IA) (vpush CONSTS (ref-type R-NULL IA)))
      (0xd2 (drop (func-of IA)) (vpush CONSTS (ref-type R-REF (vat FUNCS IA))))
      (0x23 (when (>= IA limit) (bad "unknown global"))
        (when (ld (global-at IA) G_MUT) (bad "constant expression required"))
        (vpush CONSTS (ld (global-at IA) G_TYPE)))
      (END-OP (break))
      (else (if (= OPC 780)
              (vpush CONSTS T-V128)
              (if (= (shr OPC 8) 1) (refuse-op) (bad "constant expression required"))))))
  (when (or (not= (vlen CONSTS) 1) (not (matches (vat CONSTS 0) want))) (bad "type mismatch"))
  (set! AT 0))

(global DECLARED 0)                      ;; by function: is it named by an element segment?

(defn declare-func :none [f] (drop (func-of f)) (st8 (+ DECLARED f) 0 1))

(defn check-element :none [e]
  (let [want (ld e EL_TYPE)]
    (when (= (ld e EL_MODE) E-ACTIVE)
      (when (>= (ld e EL_TABLE) NTABLES) (bad "unknown table"))
      (set! want (ld (table-at (ld e EL_TABLE)) TB_TYPE))
      (when-not (matches (ld e EL_TYPE) want) (bad "type mismatch, active element doesn't match table type"))
      (check-const (ld e EL_OFF) (ld e EL_OFF-END) T-I32 NGLOBALS))
    (for [k 0 (ld e EL_N)]
      (if (ld e EL_FUNCS)
        (declare-func (ld (+ (ld e EL_FUNCS) (* 4 k))))
        (let [x (+ (ld e EL_INITS) (* 8 k))]
          (check-const (ld x) (ld x 4) want NGLOBALS)
          (set! P (ld x)) (decode)
          (set! AT 0)
          (when (= OPC 0xd2) (declare-func IA)))))))

(defn check-module :none []
  (set! FN -1)
  (when (not= (- (vlen FUNCS) NFI) NCODE) (bad "function and code section have inconsistent lengths"))
  (when (and (not= DATA-COUNT 0xffffffff) (not= DATA-COUNT NDATA)) (bad "data count and data section have inconsistent lengths"))
  (check-types)
  (for [i 0 (vlen FUNCS)] (drop (func-type (vat FUNCS i))))
  (for [i 0 (vlen TAGS)] (when (ld (func-type (vat TAGS i)) T_NR) (bad "non-empty tag result type")))
  (when (not= START 0xffffffff)
    (let [t (func-of START)] (when (or (ld t T_NP) (ld t T_NR)) (bad "invalid start function, must have empty signature"))))
  (set! CONSTS (vec-new 16))
  (for [i NGI NGLOBALS]
    (let [g (global-at i)] (check-const (ld g G_INIT) (ld g G_INIT-END) (ld g G_TYPE) i)))
  (for [i NTI NTABLES]
    (let [t (table-at i)]
      (if (ld t TB_INIT)
        (check-const (ld t TB_INIT) (ld t TB_INIT-END) (ld t TB_TYPE) NGLOBALS)
        (when (= (type-code (ld t TB_TYPE)) R-REF) (bad "type mismatch")))))
  (set! DECLARED (alloc (vlen FUNCS)))
  (fill DECLARED 0 (vlen FUNCS))
  (for [i 0 NELEMS] (check-element (elem-at i)))
  (for [i 0 NDATA]
    (let [d (data-at i)]
      (when-not (ld d D_MODE)
        (when (>= (ld d D_MEM) NMEMS) (bad "unknown memory"))
        (check-const (ld d D_OFF) (ld d D_OFF-END) T-I32 NGLOBALS))))
  (for [i 0 NEXPORTS]
    (let [x (export-at i)
          n (switch :i32 (ld x X_KIND)
              (X-FUNC (vlen FUNCS)) (X-TABLE NTABLES) (X-MEMORY NMEMS) (X-GLOBAL NGLOBALS) (else (vlen TAGS)))]
      (when (>= (ld x X_AT) n) (bad "an export of nothing"))))
  (set! STACK-CAP 1024) (set! STACK (alloc (* 4 STACK-CAP)))
  (set! FRAMES-CAP 64) (set! FRAMES (alloc (* FRAMES-CAP F_SIZE)))
  (set! LOCALS-CAP 0) (set! NLOCALS 0) (set! LOCALS 0) (set! UNSET 0)
  (set! UNSET-SEEN (vec-new 8)))

;; ── a body ────────────────────────────────────────────────────────────────────────────────────────────────────

(global STACK 0) (global STACK-CAP 0) (global SP 0)       ;; the operand types; SP of them
;; a frame: its instruction (0 a function's), its parameters and results (NP, PP, NR, RP), the stack's and the unset
;; locals' depths at its start, whether the code from here to its end is unreachable
(fields F_ OP NP PP NR RP DEPTH UNSETS DEAD)
(global FRAMES 0) (global FRAMES-CAP 0) (global NFRAMES 0) (global TOPF 0)
(global FN 0) (global FTYPE 0)                            ;; the function's index, its type's record
(global LOCALS 0) (global LOCALS-CAP 0) (global NLOCALS 0) ;; the locals' types, the parameters first
(global UNSET 0) (global UNSET-SEEN 0)                    ;; a local of a non-null reference is unset until it is set

(defn frame-at [i] (+ FRAMES (* i F_SIZE)))
(defn stack-slot [i] (+ STACK (* 4 i)))

(defn stack-room :none [n]
  (while (> (+ SP n) STACK-CAP)
    (let [p (alloc (* 8 STACK-CAP))] (copy p STACK (* 4 STACK-CAP)) (set! STACK p) (set! STACK-CAP (* 2 STACK-CAP)))))

(defn push-type :none [t]
  (when (= SP STACK-CAP) (stack-room 1))
  (st (+ STACK (* 4 SP)) 0 t)
  (inc! SP))

(defn pop-any []
  (if (= SP (ld TOPF F_DEPTH))
    (do (when-not (ld TOPF F_DEAD) (bad "type mismatch: the stack has too few operands")) T-BOT)
    (do (set! SP (dec SP)) (ld (+ STACK (* 4 SP))))))

(defn pop-type :none [want]
  (let [t (pop-any)] (when (not= t want) (when-not (matches t want) (bad "type mismatch")))))

(defn pop-ref []
  (let [t (pop-any)]
    (when (= t T-BOT) (return (ref-type R-REF H-BOT)))
    (when-not (ref? t) (bad "type mismatch, expected reference type"))
    t))

(defn push-types :none [n p] (for [i 0 n] (push-type (ld (+ p (* 4 i))))))
(defn pop-types :none [n p] (while n (set! n (dec n)) (pop-type (ld (+ p (* 4 n))))))

(defn push-frame :none "a frame of instruction op, its parameters pushed" [op np pp nr rp]
  (when (= NFRAMES FRAMES-CAP)
    (let [p (alloc (* 2 (* FRAMES-CAP F_SIZE)))]
      (copy p FRAMES (* FRAMES-CAP F_SIZE)) (set! FRAMES p) (set! FRAMES-CAP (* 2 FRAMES-CAP))))
  (let [f (frame-at NFRAMES)]
    (inc! NFRAMES)
    (set! TOPF f)
    (st f F_OP op) (st f F_NP np) (st f F_PP pp) (st f F_NR nr) (st f F_RP rp)
    (st f F_DEPTH SP) (st f F_UNSETS (vlen UNSET-SEEN)) (st f F_DEAD 0)
    (push-types np pp)))

(defn pop-frame "the frame that ends here; its results are checked and gone" []
  (let [f TOPF]
    (pop-types (ld f F_NR) (ld f F_RP))
    (when (not= SP (ld f F_DEPTH)) (bad "type mismatch, mismatching stack height"))
    (while (> (vlen UNSET-SEEN) (ld f F_UNSETS))
      (st UNSET-SEEN V_N (dec (vlen UNSET-SEEN)))
      (st8 (+ UNSET (vat UNSET-SEEN (vlen UNSET-SEEN))) 0 1))
    (set! NFRAMES (dec NFRAMES))
    (set! TOPF (frame-at (dec NFRAMES)))
    f))

(defn dead :none [] (set! SP (ld TOPF F_DEPTH)) (st TOPF F_DEAD 1))

;; a branch's operands are the parameters of a loop, the results of any other block
(defn label "the frame a branch of depth n names" [n]
  (when (>= n NFRAMES) (bad "unknown label"))
  (frame-at (- (dec NFRAMES) n)))
(defn label-n [f] (if (= (ld f F_OP) 0x03) (ld f F_NP) (ld f F_NR)))
(defn label-p [f] (if (= (ld f F_OP) 0x03) (ld f F_PP) (ld f F_RP)))
(defn pop-label :none [f] (pop-types (label-n f) (label-p f)))
(defn push-label :none [f] (push-types (label-n f) (label-p f)))

(defn add-local :none [t n]
  (when (> n 50000) (bad "too many locals"))
  (while (> (+ NLOCALS n) LOCALS-CAP)
    (let [cap (if (= LOCALS-CAP 0) 1024 (* 2 LOCALS-CAP)) p (alloc (* 4 cap)) q (alloc cap)]
      (copy p LOCALS (* 4 NLOCALS)) (copy q UNSET NLOCALS)
      (set! LOCALS p) (set! UNSET q) (set! LOCALS-CAP cap)))
  (for [i 0 n]
    (st (+ LOCALS (* 4 NLOCALS)) 0 t)
    (st8 (+ UNSET NLOCALS) 0 0)
    (inc! NLOCALS)))

(defn body-start :none "function i: its locals, then P and E on its code" [i]
  (let [c (+ CODE (* (- i NFI) C_SIZE)) t (func-of i)]
    (set! FN i) (set! FTYPE t) (set! P (ld c C_AT)) (set! E (ld c C_END)) (set! AT P)
    (set! NLOCALS 0) (set! SP 0) (set! NFRAMES 0)
    (st UNSET-SEEN V_N 0)
    (for [k 0 (ld t T_NP)] (add-local (ld (+ (ld t T_PP) (* 4 k))) 1))
    (for [k 0 (how-many)]
      (let [n (u32) ty (value-type) from NLOCALS]
        (add-local ty n)
        (when (= (type-code ty) R-REF) (for [j from NLOCALS] (st8 (+ UNSET j) 0 1)))))
    (push-frame 0 0 0 (ld t T_NR) (ld t T_RP))))

(defn local-type [i] (when (>= i NLOCALS) (bad "unknown local")) (ld (+ LOCALS (* 4 i))))
(defn local-set :none [i] (when (ld8 (+ UNSET i)) (st8 (+ UNSET i) 0 0) (vpush UNSET-SEEN i)))

(defn table-elem [i] (when (>= i NTABLES) (bad "unknown table")) (ld (table-at i) TB_TYPE))
(defn global-of [i] (when (>= i NGLOBALS) (bad "unknown global")) (global-at i))
(defn tag-of [i] (when (>= i (vlen TAGS)) (bad "unknown tag")) (type-at (vat TAGS i)))
(defn need-memory :none [i] (when (>= i NMEMS) (bad "unknown memory")))
(defn need-data :none [i]
  (when (= DATA-COUNT 0xffffffff) (bad "data count section required"))
  (when (>= i NDATA) (bad "unknown data segment")))
(defn need-elem :none [i] (when (>= i NELEMS) (bad "unknown elem segment")))

(defn call-type :none [t] (pop-types (ld t T_NP) (ld t T_PP)) (push-types (ld t T_NR) (ld t T_RP)))

(defn tail-call :none [t]
  (let [f (frame-at 0)]
    (when (not= (ld t T_NR) (ld f F_NR)) (bad "type mismatch: return arity"))
    (for [i 0 (ld t T_NR)]
      (when-not (matches (ld (+ (ld t T_RP) (* 4 i))) (ld (+ (ld f F_RP) (* 4 i)))) (bad "type mismatch: tail call")))
    (pop-types (ld f F_NR) (ld f F_RP))
    (dead)))

(defn call-through "the type a call through a table names" []
  (pop-type T-I32)
  (when-not (matches (table-elem IB) (ref-type R-NULL H-FUNC)) (bad "type mismatch, expected a table of functions"))
  (func-type IA))

(defn call-by-ref "the type a call of a reference names" []
  (let [r (pop-ref) t (func-type IA)]
    (when-not (matches r (ref-type R-NULL IA)) (bad "type mismatch"))
    t))

(defn check-catches :none []
  (let [n (div (vlen LIST) 3)]
    (for [i 0 n]
      (let [k (vat LIST (* 3 i)) l (label (vat LIST (+ 2 (* 3 i)))) ln (label-n l) lp (label-p l)]
        (push-frame 0x08 0 0 ln lp)
        (when (< k 2) (let [t (tag-of (vat LIST (+ 1 (* 3 i))))] (push-types (ld t T_NP) (ld t T_PP))))
        (when (bit-and k 1) (push-type (ref-type R-REF H-EXN)))
        (drop (pop-frame))))))

(words ONE-TYPE 0x7f 0x7e 0x7d 0x7c 0x7b)

(defn block-results "where the block's one result type stands" []
  (if (and (>= IA T-V128) (<= IA T-I32))
    (+ ONE-TYPE (* 4 (- T-I32 IA)))
    (let [p (alloc 4)] (st p 0 IA) p)))

(defn enter-block :none "the block decoded: a block, a loop, an if or a try_table" [op]
  (let [np 0 pp 0 nr 0 rp 0]
    (if (= BLK BLK-VALUE)
      (do (set! nr 1) (set! rp (block-results)))
      (when (not= BLK BLK-EMPTY)
        (let [t (func-type BLK)] (set! np (ld t T_NP)) (set! pp (ld t T_PP)) (set! nr (ld t T_NR)) (set! rp (ld t T_RP)))))
    (pop-types np pp)
    (when (= op 0x1f) (check-catches))
    (push-frame op np pp nr rp)))

(defn end-block :none []
  (let [f (pop-frame) n (ld f F_NR)]
    (when (= (ld f F_OP) 0x04)
      (when (not= (ld f F_NP) n) (bad "type mismatch, unbalanced if branches"))
      (for [i 0 n]
        (when-not (matches (ld (+ (ld f F_PP) (* 4 i))) (ld (+ (ld f F_RP) (* 4 i)))) (bad "type mismatch, an if without else"))))
    (when NFRAMES (push-types n (ld f F_RP)))))

(defn check-br-table :none []
  (pop-type T-I32)
  (let [n (dec (vlen LIST)) d (label (vat LIST n)) arity (label-n d)]
    (for [i 0 n]
      (let [f (label (vat LIST i)) sp SP]
        (when (not= (label-n f) arity) (bad "type mismatch, mismatched arity in br_table"))
        (pop-types arity (label-p f))
        ;; what was popped goes back as it was; what unreachable code did not have, as the bottom type below it
        (let [had (- sp SP) missing (- arity had)]
          (when missing
            (stack-room arity)
            (copy (stack-slot (+ SP missing)) (stack-slot SP) (* 4 had))
            (for [k 0 missing] (st (stack-slot (+ SP k)) 0 T-BOT)))
          (set! SP (+ SP arity)))))
    (pop-label d)
    (dead)))

(defn check-select :none []
  (pop-type T-I32)
  (let [a (pop-any) b (pop-any)]
    (when (or (ref? a) (ref? b)) (bad "type mismatch: select should have numeric arguments"))
    (when (and (not= a b) (and (not= a T-BOT) (not= b T-BOT))) (bad "type mismatch, in select"))
    (push-type (if (= a T-BOT) b a))))

(defn check-ref-op :none "the instructions on references, and the table's of the 0xfc prefix" []
  (switch OPC
    (0xd0 (check-heap IA) (push-type (ref-type R-NULL IA)))
    (0xd1 (drop (pop-ref)) (push-type T-I32))
    (0xd2 (drop (func-of IA))
      (when (and (= IA FN) (not (ld8 (+ DECLARED IA)))) (bad "undeclared function reference"))
      (push-type (ref-type R-REF (vat FUNCS IA))))
    (0xd3 (pop-type (ref-type R-NULL H-EQ)) (pop-type (ref-type R-NULL H-EQ)) (push-type T-I32))
    (0xd4 (push-type (ref-type R-REF (heap-of (pop-ref)))))
    (0xd5 (let [r (pop-ref) f (label IA)]
            (pop-label f) (push-label f) (push-type (ref-type R-REF (heap-of r)))))
    (0xd6 (let [r (pop-ref) f (label IA)]
            (push-type (ref-type R-REF (heap-of r))) (pop-label f) (push-label f) (drop (pop-any))))
    (521 (need-data IA))
    (524 (need-elem IA)
      (when-not (matches (ld (elem-at IA) EL_TYPE) (table-elem IB)) (bad "type mismatch"))
      (pop-type T-I32) (pop-type T-I32) (pop-type T-I32))
    (525 (need-elem IA))
    (526 (when-not (matches (table-elem IB) (table-elem IA)) (bad "type mismatch"))
      (pop-type T-I32) (pop-type T-I32) (pop-type T-I32))
    (527 (let [t (table-elem IA)] (pop-type T-I32) (pop-type t) (push-type T-I32)))
    (529 (let [t (table-elem IA)] (pop-type T-I32) (pop-type t) (pop-type T-I32)))
    (else (bad "an instruction without a rule"))))

(defn check-special :none []
  (switch OPC
    (0x00 (dead))
    (0x01)
    ([0x02 0x03 0x1f] (enter-block OPC))
    (0x04 (pop-type T-I32) (enter-block OPC))
    (0x05 (let [f (pop-frame)]
            (when (not= (ld f F_OP) 0x04) (bad "else doesn't belong to if"))
            (push-frame 0x05 (ld f F_NP) (ld f F_PP) (ld f F_NR) (ld f F_RP))))
    (0x08 (let [t (tag-of IA)] (pop-types (ld t T_NP) (ld t T_PP)) (dead)))
    (0x0a (pop-type (ref-type R-NULL H-EXN)) (dead))
    (0x0b (end-block))
    (0x0c (pop-label (label IA)) (dead))
    (0x0d (pop-type T-I32) (let [f (label IA)] (pop-label f) (push-label f)))
    (0x0e (check-br-table))
    (0x0f (let [f (frame-at 0)] (pop-types (ld f F_NR) (ld f F_RP)) (dead)))
    (0x10 (call-type (func-of IA)))
    (0x11 (call-type (call-through)))
    (0x12 (let [t (func-of IA)] (call-type t) (tail-call t)))
    (0x13 (let [t (call-through)] (call-type t) (tail-call t)))
    (0x14 (call-type (call-by-ref)))
    (0x15 (let [t (call-by-ref)] (call-type t) (tail-call t)))
    (0x1a (drop (pop-any)))
    (0x1b (check-select))
    (0x1c (when (not= (vlen LIST) 1) (bad "invalid result arity"))
      (pop-type T-I32) (pop-type (vat LIST 0)) (pop-type (vat LIST 0)) (push-type (vat LIST 0)))
    (0x20 (let [t (local-type IA)] (when (ld8 (+ UNSET IA)) (bad "uninitialized local")) (push-type t)))
    (0x21 (pop-type (local-type IA)) (local-set IA))
    (0x22 (let [t (local-type IA)] (pop-type t) (local-set IA) (push-type t)))
    (0x23 (push-type (ld (global-of IA) G_TYPE)))
    (0x24 (let [g (global-of IA)] (when-not (ld g G_MUT) (bad "global is immutable")) (pop-type (ld g G_TYPE))))
    (0x25 (let [t (table-elem IA)] (pop-type T-I32) (push-type t)))
    (0x26 (let [t (table-elem IA)] (pop-type t) (pop-type T-I32)))
    (else (check-ref-op))))

(defn check-memarg :none [m]
  (let [most (bit-and m 15) exact (bit-and (shr m 4) 15)]
    (when (and most (>= IA most)) (bad "alignment must not be larger than natural"))
    (when (and exact (not= IA (dec exact))) (bad "invalid memory alignment"))
    (need-memory IC)))

(defn check-indexes :none "the indexes and lanes of an instruction whose operands are plain numbers; m its row's memory" [m]
  (switch (ld ROW O_IMM)
    (I-MEM (check-memarg m))
    (I-MEMLANE (check-memarg m) (when (>= ID (shr m 8)) (bad "invalid lane index")))
    (I-BYTE (when (>= IA (shr m 8)) (bad "invalid lane index")))
    (I-U (if (= OPC 528) (drop (table-elem IA)) (need-memory IA)))
    (I-UU (if (= OPC 520) (do (need-memory IB) (need-data IA)) (do (need-memory IA) (need-memory IB))))
    (I-V128 (when (= OPC 781) (for [i 0 16] (when (>= (ld8 (+ IA i)) 32) (bad "invalid lane index")))))
    (else)))

(defn letter-type [c] (switch :i32 c (\i T-I32) (\l T-I64) (\f T-F32) (\d T-F64) (else T-V128)))

(defn check-plain :none [sig]
  (when (ld ROW O_IMM) (check-indexes (ld ROW O_MEM)))
  (let [res (ld ROW O_RES) k (- (ld sig) (if res 2 1))]
    (while k
      (let [want (letter-type (ld8 (+ sig k) 3))]
        (if (= SP (ld TOPF F_DEPTH))
          (when-not (ld TOPF F_DEAD) (bad "type mismatch: the stack has too few operands"))
          (let [t (ld (+ STACK (* 4 (dec SP))))]
            (when (and (not= t want) (not= t T-BOT)) (bad "type mismatch"))
            (set! SP (dec SP)))))
      (set! k (dec k)))
    (when res (push-type (letter-type res)))))

(defn check :none "the instruction decoded: is it valid here? The stacks after it." []
  (when (= NFRAMES 0) (bad "code after a function's end"))
  (let [sig (ld ROW O_SIG)]
    (cond sig (check-plain sig)
          (= OPC 1027) (when IA (bad "invalid memory alignment"))
          (= (shr OPC 8) 1) (refuse-op)
          :else (check-special))))
