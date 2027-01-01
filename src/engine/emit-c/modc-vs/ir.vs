;; ir.vs — the interpreter tier's code of a module, what vs-interp.c reads (VSI2). In the spelling of vs.toolchain.modc-surface.
;;
;; A module is its tables first (the instructions' names, the signatures, imports, exports … data) and then its bodies,
;; everything in 32-bit words. A body is a register machine's code: every depth of the operand stack is a 64-bit slot of
;; the frame after the locals, an instruction names its slots, its destination first, and a branch is a word's index.
;; Written as the instructions are checked (check.vs), over a stack that says of each entry where its value is:
;;   · local.get and a constant write nothing. The entry names the local's slot, or holds the constant (LAZY), until
;;     something wants it in its own: an instruction (a constant without an immediate form), a block whose parameter it
;;     is, a branch that carries it, a write of the local it names. A block the entry lies below leaves it alone, but for
;;     a local the block writes somewhere (`settle-for`).
;;   · a result that goes straight into a local is written there: the last instruction's destination is changed (LAST).
;;   · an i32 or i64 operation with a constant that fits 32 bits has an immediate form; x - k is x + -k, a constant on the
;;     left of a commutative operation or a comparison changes over. A comparison before a branch is one with it.
;;   · a reinterpretation is free: a slot holds bits.
;; try_table runs its body in a nested loop of the interpreter, and a branch out of it says so (BROUT, and the depth of
;; the tries at its target). A return inside one goes to the return at the code's end.
;;
;; A function with something the interpreter has no instruction for is written as refused, with the reason; the loader
;; runs its compiled form. An access of a second memory is one: beside a compiled build the function runs compiled (the Java
;; translator this replaced took it for the first memory's, and the run answered wrong), and a module of two memories without
;; one stops by name before it runs, exit 70, as it did (vs-interp.c ir_module). No record and no module of the pack has one.

(ns ir)

;; the instructions, by number: vs-interp.c's list, which the loader compares with this one
(texts ISA
  "UNREACHABLE" "BR" "BRIF" "BRIFNOT" "BRTABLE" "BROUT" "RET" "RET0" "LOOP" "TRY" "THROW" "THROWREF" "CALL" "CALLI"
  "MOV" "CONST32" "CONST64" "SELECT" "GGET" "GSET" "REFFUNC" "LD32" "LD64" "LD8S32" "LD8U" "LD16S32" "LD16U" "LD8S64"
  "LD16S64" "LD32S64" "LD32U" "ST8" "ST16" "ST32" "ST64" "MSIZE" "MGROW" "MFILL" "MCOPY" "MINIT" "DDROP" "ALD8"
  "ALD16" "ALD32" "ALD64" "AST8" "AST16" "AST32" "AST64" "AADD8" "AADD16" "AADD32" "AADD64" "ASUB8" "ASUB16" "ASUB32"
  "ASUB64" "AAND8" "AAND16" "AAND32" "AAND64" "AOR8" "AOR16" "AOR32" "AOR64" "AXOR8" "AXOR16" "AXOR32" "AXOR64"
  "AXCHG8" "AXCHG16" "AXCHG32" "AXCHG64" "ACMPXCHG8" "ACMPXCHG16" "ACMPXCHG32" "ACMPXCHG64" "AWAIT32" "AWAIT64"
  "ANOTIFY" "AFENCE" "TGET" "TSET" "TSIZE" "TGROW" "TFILL" "TCOPY" "TINIT" "EDROP" "CALLN" "CALLIN" "RETN" "I32_EQZ"
  "I32_EQ" "I32_NE" "I32_LT_S" "I32_LT_U" "I32_GT_S" "I32_GT_U" "I32_LE_S" "I32_LE_U" "I32_GE_S" "I32_GE_U" "I32_CLZ"
  "I32_CTZ" "I32_POPCNT" "I32_ADD" "I32_SUB" "I32_MUL" "I32_DIV_S" "I32_DIV_U" "I32_REM_S" "I32_REM_U" "I32_AND"
  "I32_OR" "I32_XOR" "I32_SHL" "I32_SHR_S" "I32_SHR_U" "I32_ROTL" "I32_ROTR" "I64_EQZ" "I64_EQ" "I64_NE" "I64_LT_S"
  "I64_LT_U" "I64_GT_S" "I64_GT_U" "I64_LE_S" "I64_LE_U" "I64_GE_S" "I64_GE_U" "I64_CLZ" "I64_CTZ" "I64_POPCNT"
  "I64_ADD" "I64_SUB" "I64_MUL" "I64_DIV_S" "I64_DIV_U" "I64_REM_S" "I64_REM_U" "I64_AND" "I64_OR" "I64_XOR" "I64_SHL"
  "I64_SHR_S" "I64_SHR_U" "I64_ROTL" "I64_ROTR" "F32_EQ" "F32_NE" "F32_LT" "F32_GT" "F32_LE" "F32_GE" "F64_EQ"
  "F64_NE" "F64_LT" "F64_GT" "F64_LE" "F64_GE" "F32_ABS" "F32_NEG" "F32_CEIL" "F32_FLOOR" "F32_TRUNC" "F32_NEAREST"
  "F32_SQRT" "F32_ADD" "F32_SUB" "F32_MUL" "F32_DIV" "F32_MIN" "F32_MAX" "F32_COPYSIGN" "F64_ABS" "F64_NEG" "F64_CEIL"
  "F64_FLOOR" "F64_TRUNC" "F64_NEAREST" "F64_SQRT" "F64_ADD" "F64_SUB" "F64_MUL" "F64_DIV" "F64_MIN" "F64_MAX"
  "F64_COPYSIGN" "I32_WRAP_I64" "I32_TRUNC_F32_S" "I32_TRUNC_F32_U" "I32_TRUNC_F64_S" "I32_TRUNC_F64_U"
  "I64_EXTEND_I32_S" "I64_EXTEND_I32_U" "I64_TRUNC_F32_S" "I64_TRUNC_F32_U" "I64_TRUNC_F64_S" "I64_TRUNC_F64_U"
  "F32_CONVERT_I32_S" "F32_CONVERT_I32_U" "F32_CONVERT_I64_S" "F32_CONVERT_I64_U" "F32_DEMOTE_F64" "F64_CONVERT_I32_S"
  "F64_CONVERT_I32_U" "F64_CONVERT_I64_S" "F64_CONVERT_I64_U" "F64_PROMOTE_F32" "I32_EXTEND_8_S" "I32_EXTEND_16_S"
  "I64_EXTEND_8_S" "I64_EXTEND_16_S" "I64_EXTEND_32_S" "I32_TRUNC_SAT_F32_S" "I32_TRUNC_SAT_F32_U"
  "I32_TRUNC_SAT_F64_S" "I32_TRUNC_SAT_F64_U" "I64_TRUNC_SAT_F32_S" "I64_TRUNC_SAT_F32_U" "I64_TRUNC_SAT_F64_S"
  "I64_TRUNC_SAT_F64_U" "I32_ADD_I" "I32_MUL_I" "I32_AND_I" "I32_OR_I" "I32_XOR_I" "I32_SHL_I" "I32_SHR_S_I"
  "I32_SHR_U_I" "I32_EQ_I" "I32_NE_I" "I32_LT_S_I" "I32_LT_U_I" "I32_GT_S_I" "I32_GT_U_I" "I32_LE_S_I" "I32_LE_U_I"
  "I32_GE_S_I" "I32_GE_U_I" "I64_ADD_I" "I64_MUL_I" "I64_AND_I" "I64_OR_I" "I64_XOR_I" "I64_SHL_I" "I64_SHR_S_I"
  "I64_SHR_U_I" "I64_EQ_I" "I64_NE_I" "I64_LT_S_I" "I64_LT_U_I" "I64_GT_S_I" "I64_GT_U_I" "I64_LE_S_I" "I64_LE_U_I"
  "I64_GE_S_I" "I64_GE_U_I" "I32_ROTL_I" "I32_ROTR_I" "I64_ROTL_I" "I64_ROTR_I" "BR_EQ" "BR_NE" "BR_LT_S" "BR_LT_U"
  "BR_GT_S" "BR_GT_U" "BR_LE_S" "BR_LE_U" "BR_GE_S" "BR_GE_U" "BR_EQ_I" "BR_NE_I" "BR_LT_S_I" "BR_LT_U_I" "BR_GT_S_I"
  "BR_GT_U_I" "BR_LE_S_I" "BR_LE_U_I" "BR_GE_S_I" "BR_GE_U_I" "BRG" "BRGNOT")
(const ISA-COUNT 286)

(const OP-UNREACHABLE 0) (const OP-BR 1) (const OP-BRIF 2) (const OP-BRIFNOT 3) (const OP-BRTABLE 4) (const OP-BROUT 5)
(const OP-RET 6) (const OP-RET0 7) (const OP-LOOP 8) (const OP-TRY 9) (const OP-THROW 10) (const OP-THROWREF 11)
(const OP-CALL 12) (const OP-CALLI 13) (const OP-MOV 14) (const OP-CONST32 15) (const OP-CONST64 16) (const OP-SELECT 17)
(const OP-GGET 18) (const OP-GSET 19) (const OP-REFFUNC 20) (const OP-MINIT 39) (const OP-DDROP 40) (const OP-AFENCE 80)
(const OP-TGET 81) (const OP-TSET 82) (const OP-TSIZE 83) (const OP-TGROW 84) (const OP-TFILL 85) (const OP-TCOPY 86)
(const OP-TINIT 87) (const OP-EDROP 88) (const OP-CALLN 89) (const OP-CALLIN 90) (const OP-RETN 91)
(const OP-I32-EQZ 92) (const OP-I32-EQ 93) (const OP-I64-EQZ 121)
(const OP-I32-ADD-I 224)                 ;; the first with an immediate, in the order of IMMEDIATE below
(const OP-I32-EQ-I 232)
(const OP-BR-EQ 264) (const OP-BR-EQ-I 274)   ;; a comparison and its branch: ten each, in the order of the comparisons
(const OP-BRG 284) (const OP-BRGNOT 285)

;; ── the signatures ────────────────────────────────────────────────────────────────────────────────────────────
;; A type's T_SIG is its signature's number + 1. The functions' come first, then what the calls through tables name, in
;; the order they are met.

(global SIGS 0) (global SIG-TABLE 0)     ;; a vec of texts · text → number + 1
(global SIGS-SHUT 0)                     ;; the list is written: nothing may join it
(global CALLED 0) (global SIG-STAMP 0)   ;; those a body calls, once each · by signature the last body that did (STAMP)

(defn sig-text "0 when a type of it has no letter" [t]
  (text-open) (e (put-params t) ":" (put-results t))
  (let [s (text-close)] (if UNSUP 0 s)))

(defn sig-of [t]
  (when-not (ld t T_SIG)
    (let [s (sig-text t)]
      (when-not s (return 0))
      (let [c (seen-at SIG-TABLE s)]
        (when-not (ld c)
          (when SIGS-SHUT (bad "a signature met too late"))
          (vpush SIGS s)
          (st c 0 (vlen SIGS)))
        (st t T_SIG (ld c)))))
  (dec (ld t T_SIG)))

(defn new-sigs? "does a type have a signature no function has?" []
  (for [i 0 NTYPES]
    (let [t (type-at i)]
      (when (and (= (ld t T_KIND) K-FUNC) (= (ld t T_SIG) 0))
        (let [s (sig-text t)]
          (if s
            (when-not (ld (seen-at SIG-TABLE s)) (return 1))
            (set! UNSUP 0))))))              ;; a call through it refuses the function it is in
  0)

;; ── the code ──────────────────────────────────────────────────────────────────────────────────────────────────

(global CODEV 0) (global CP 0) (global CE 0)   ;; the body's words: their start, the next one, the room's end
(global LAST 0)                          ;; the word with the last instruction's destination while that may change, or NO
(const NO -1)
(global SCRATCH 0)                       ;; the words that name the frame's spare slot, each holding the one before; NO

(defn pc [] (shr (- CP CODEV) 2))
(defn code-at [i] (+ CODEV (* 4 i)))
(defn patch :none [i x] (st (code-at i) 0 x))

(defn w :none "a word of code" [x]
  (when (= CP CE)
    (let [n (- CP CODEV) p (alloc (* 2 n))]
      (copy p CODEV n)
      (set! CODEV p) (set! CP (+ p n)) (set! CE (+ p (* 2 n)))))
  (st CP 0 x)
  (add! CP 4))

(defn op :none "an instruction" [o] (w o) (set! LAST NO))
(defn op-to :none "one with a destination, which may still change" [o d] (w o) (set! LAST (pc)) (w d))

;; ── the operand stack ─────────────────────────────────────────────────────────────────────────────────────────

(fields Q_ SLOT K BITS BITS-HI)          ;; 16 bytes: the slot the value is in, or LAZY: a constant · its letter · its bits
(const LAZY -1)
(global QS 0) (global QCAP 0) (global QN 0) (global QMAX 0)
(global GCONST 0)                        ;; by global: the entry an immutable one with a constant's value is; Q_K 0: another

(defn entry [d] (+ QS (* d Q_SIZE)))
(defn canon "depth d's own slot" [d] (+ NLOCALS d))

(defn q-push [k slot]
  (when (= QN QCAP)
    (let [p (alloc (* 2 (* QCAP Q_SIZE)))] (copy p QS (* QCAP Q_SIZE)) (set! QS p) (set! QCAP (* 2 QCAP))))
  (let [q (entry QN)]
    (st q Q_SLOT slot) (st q Q_K k)
    (inc! QN)
    (when (> QN QMAX) (set! QMAX QN))
    q))
(defn q-canon :none [k] (drop (q-push k (canon QN))))
(defn q-const :none [k :i64 bits] (st64 (q-push k LAZY) Q_BITS bits))

(defn const-into :none [slot k :i64 bits]
  (switch k
    ([\l \d] (op-to OP-CONST64 slot) (w (wrap bits)) (w (wrap (shr bits 32))))
    (\r (op-to OP-CONST64 slot) (w 0) (w 0))
    (else (op-to OP-CONST32 slot) (w (wrap bits)))))

(defn move-into :none "entry q's value in a slot" [slot q]
  (let [s (ld q Q_SLOT)]
    (cond (= s LAZY) (const-into slot (ld q Q_K) (ld64 q Q_BITS))
          (not= s slot) (do (op-to OP-MOV slot) (w s)))))

(defn settle :none "the entry at depth d in its own slot" [d]
  (let [q (entry d)] (move-into (canon d) q) (st q Q_SLOT (canon d))))
(defn settle-from :none [d] (while (< d QN) (settle d) (inc! d)))

(defn slot-at "the slot the entry at depth d is in, a constant put in its own" [d]
  (when (= (ld (entry d) Q_SLOT) LAZY) (settle d))
  (ld (entry d) Q_SLOT))

;; ── which locals a block writes ───────────────────────────────────────────────────────────────────────────────
;; Asked only when a block opens over an entry that names a local. The first time in a body the rest of it is read ahead
;; once: every block's end, and by local the places that set it, in order. Positions are P right after the instruction,
;; and only grow, so what lies behind is stepped over for good.

(global SKIMMED 0)
(global SETS 0) (global SET-OF 0) (global SET-OF-CAP 0)     ;; pairs (place, the local's next one) · by local its first (+ 1)
(global BLOCKS 0) (global BLOCK-I 0) (global OPEN 0)        ;; pairs (place, end) · how far they are used · the open ones
(global LIST2 0)

(defn skim :none []
  (let [p P l LIST]
    (set! LIST LIST2)
    (when (> NLOCALS SET-OF-CAP) (set! SET-OF-CAP (* 2 NLOCALS)) (set! SET-OF (alloc (* 4 SET-OF-CAP))))
    (fill SET-OF 0 (* 4 NLOCALS))
    (st SETS V_N 0) (st BLOCKS V_N 0) (st OPEN V_N 0) (set! BLOCK-I 0)
    (vpush OPEN 0) (vpush BLOCKS P) (vpush BLOCKS E)
    (while (< P E)
      (decode)
      (switch OPC
        ([0x02 0x03 0x04 0x1f] (vpush OPEN (vlen BLOCKS)) (vpush BLOCKS P) (vpush BLOCKS E))
        (0x0b (let [n (vlen OPEN)]
                (when n
                  (st (+ (ld BLOCKS V_AT) (* 4 (vat OPEN (dec n)))) 4 P)
                  (st OPEN V_N (dec n)))))
        ([0x21 0x22] (when (< IA NLOCALS) (vpush SETS P) (vpush SETS IA)))))
    (let [i (vlen SETS)]
      (while i
        (set! i (- i 2))
        (let [s (+ (ld SETS V_AT) (* 4 i)) h (+ SET-OF (* 4 (ld s 4)))]
          (st s 4 (ld h))
          (st h 0 (inc i)))))
    (set! LIST l) (set! P p) (set! SKIMMED 1)))

(defn block-end "of the block whose instruction was just read" []
  (when-not SKIMMED (skim))
  (while (not= (vat BLOCKS BLOCK-I) P) (add! BLOCK-I 2))
  (vat BLOCKS (inc BLOCK-I)))

(defn sets? "is local l set between here and end?" [l end]
  (let [h (+ SET-OF (* 4 l)) i (ld h) at (ld SETS V_AT)]
    (while (and i (< (ld (+ at (* 4 (dec i)))) P)) (set! i (ld (+ at (* 4 i)))))
    (st h 0 i)
    (if i (< (ld (+ at (* 4 (dec i)))) end) 0)))

;; ── the blocks ────────────────────────────────────────────────────────────────────────────────────────────────

(fields J_ KIND HEIGHT NP PP NR RP TRY FIX LOOP ELSE DEAD)
;; TRY: how deep in tries its label is · FIX: the words waiting for its label's place, each holding the one before · LOOP: a
;; loop's place · ELSE: the word waiting for the else's · DEAD: is what follows in it unreachable?
(global JS 0) (global JS-CAP 0) (global JN 0) (global JT 0)      ;; JT: the innermost
(global TRYD 0)                          ;; how many tries are open
(global NDEAD 0)                         ;; how many blocks are open in unreachable code

(defn target [depth] (+ JS (* (- (dec JN) depth) J_SIZE)))
(defn carried "how many values a branch to t takes along" [t] (if (= (ld t J_KIND) C-LOOP) (ld t J_NP) (ld t J_NR)))

(defn push-block :none [kind np pp nr rp]
  (when (= JN JS-CAP)
    (let [p (alloc (* 2 (* JS-CAP J_SIZE)))] (copy p JS (* JS-CAP J_SIZE)) (set! JS p) (set! JS-CAP (* 2 JS-CAP))))
  (inc! JN)
  (set! JT (target 0))
  (st JT J_KIND kind) (st JT J_HEIGHT (- QN np)) (st JT J_NP np) (st JT J_PP pp) (st JT J_NR nr) (st JT J_RP rp)
  (st JT J_TRY TRYD) (st JT J_FIX NO) (st JT J_LOOP 0) (st JT J_ELSE NO) (st JT J_DEAD 0))

(defn wait-for :none "word i waits for t's label" [t i] (patch i (ld t J_FIX)) (st t J_FIX i))
(defn land :none "t's label is at x" [t x]
  (let [i (ld t J_FIX)]
    (while (not= i NO) (let [n (ld (code-at i))] (patch i x) (set! i n)))))

(defn settle-for :none "a block opens at that height: its parameters settled, and what names a local it sets" [height]
  (let [d (ld JT J_HEIGHT) end 0]        ;; entries below were asked when the block around this one opened
    (while (< d height)
      (let [s (ld (entry d) Q_SLOT)]
        (when (< s NLOCALS)
          (when-not end (set! end (block-end)))
          (when (sets? s end) (settle d))))
      (inc! d))
    (settle-from d)))

;; ── branches ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn move-to :none "the top n values where depth base on begins; the entries stay as they are" [n base]
  (let [d (- QN n)] (for [i 0 n] (move-into (canon (+ base i)) (entry (+ d i))))))

(defn in-place? "are they there already?" [n base]
  (let [d (- QN n)]
    (for [i 0 n] (when (not= (ld (entry (+ d i)) Q_SLOT) (canon (+ base i))) (return 0)))
    1))

(defn jump-to :none [t]
  (let [out (< (ld t J_TRY) TRYD)]
    (op (if out OP-BROUT OP-BR))
    (w (ld t J_LOOP))
    (when (not= (ld t J_KIND) C-LOOP) (wait-for t (dec (pc))))
    (when out (w (ld t J_TRY)))))

(defn ret :none []
  (let [n (ld FTYPE T_NR) d (- QN n)]
    (switch n
      (0 (op OP-RET0))
      (1 (let [s (ld (entry d) Q_SLOT)]
           (when (= s LAZY) (set! s (canon d)) (move-into s (entry d)))   ;; on this path only: the entry stays lazy
           (op OP-RET) (w s)))
      (else (move-to n d) (op OP-RETN) (w (canon d)) (w n)))))

(defn returns? "is a branch to t a return right here?" [t] (and (= (ld t J_KIND) C-FUNC) (= TRYD 0)))

(defn go :none [t]
  (if (returns? t)
    (ret)
    (do (move-to (carried t) (ld t J_HEIGHT)) (jump-to t))))

;; the ten comparisons, in order: eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u
(words NEGATED 1 0 8 9 6 7 4 5 2 3)
(words TURNED 0 1 4 5 2 3 8 9 6 7)       ;; the same with the operands changed over

(defn branch-if "taken when slot c is not 0 (yes) or is 0, to a place filled in later: the word waiting for it" [yes c]
  (when (and (not= LAST NO) (>= c NLOCALS))
    (when (= (ld (code-at LAST)) c)      ;; the instruction before is the condition, and nothing else reads it
      (let [i (code-at (dec LAST)) o (ld i) a (ld i 8)]
        (cond
          (= o OP-I32-EQZ) (do (set! CP i) (op (if yes OP-BRIFNOT OP-BRIF)) (w a) (w 0) (return (dec (pc))))
          (= o OP-GGET) (do (set! CP i) (op (if yes OP-BRG OP-BRGNOT)) (w a) (w 0) (return (dec (pc))))
          (or (< (- o OP-I32-EQ) 10) (< (- o OP-I32-EQ-I) 10))
          (let [b (ld i 12) imm (>= o OP-I32-EQ-I) k (- o (if imm OP-I32-EQ-I OP-I32-EQ))]
            (set! CP i)
            (op (+ (if imm OP-BR-EQ-I OP-BR-EQ) (if yes k (word-at NEGATED k))))
            (w a) (w b) (w 0)
            (return (dec (pc))))))))
  (op (if yes OP-BRIF OP-BRIFNOT)) (w c) (w 0)
  (dec (pc)))

(defn branch-table :none []
  (let [ix (slot-at (dec QN)) n (vlen LIST) at 0]
    (set! QN (dec QN))
    (op OP-BRTABLE) (w ix) (w (dec n))
    (set! at (pc))
    (for [k 0 n] (w 0))
    (for [k 0 n]
      (let [t (target (vat LIST k)) direct 0]
        (when (and (= (ld t J_TRY) TRYD) (not (returns? t))) (set! direct (in-place? (carried t) (ld t J_HEIGHT))))
        (if direct
          (if (= (ld t J_KIND) C-LOOP) (patch (+ at k) (ld t J_LOOP)) (wait-for t (+ at k)))
          (do (set! LAST NO) (patch (+ at k) (pc)) (go t)))))    ;; the values moved first
    (st JT J_DEAD 1)))

;; ── instructions ──────────────────────────────────────────────────────────────────────────────────────────────

(defn ir-op :none
  "instruction o of the top n entries: its destination (a result of letter k; 0: none), ni numbers, the entries' slots"
  [o n k ni a b]
  (let [at (- QN n) d QN]
    (while (> d at) (set! d (dec d)) (when (= (ld (entry d) Q_SLOT) LAZY) (settle d)))
    (if k (op-to o (canon at)) (op o))
    (when ni (w a) (when (> ni 1) (w b)))
    (while (< d QN) (w (ld (entry d) Q_SLOT)) (inc! d))
    (set! QN at)
    (when k (q-canon k))))

;; the forms with an immediate, by opcode from add on: add sub mul div_s div_u rem_s rem_u and or xor shl shr_s shr_u rotl
;; rotr (sub's is add's). Their list: add mul and or xor shl shr_s shr_u, the ten comparisons, that again for i64, then
;; rotl and rotr of i32 and of i64
(words IMMEDIATE 0 0 1 -1 -1 -1 -1 2 3 4 5 6 7 36 37)

(defn immediate? "the operation decoded, of two integers, with a constant for one: written so if it can be" [k]
  (let [r (entry (dec QN)) l (entry (- QN 2)) wide 0 form 0 turned 0 arith 0 :i64 x 0]
    (cond (< (- OPC 0x46) 10) (set! arith (- OPC 0x46))
          (< (- OPC 0x51) 10) (do (set! arith (- OPC 0x51)) (set! wide 1))
          (< (- OPC 0x6a) 15) (set! arith (+ 16 (- OPC 0x6a)))
          (< (- OPC 0x7c) 15) (do (set! arith (+ 16 (- OPC 0x7c))) (set! wide 1))
          :else (return 0))
    (if (< arith 16)
      (do (set! form (+ 8 arith)) (set! turned (+ 8 (word-at TURNED arith))))
      (do (set! form (word-at IMMEDIATE (- arith 16)))
          (set! turned (if (and (< form 5) (not= arith 17)) form NO))))
    (cond (= (ld r Q_SLOT) LAZY) (set! x (ld64 r Q_BITS))
          (= (ld l Q_SLOT) LAZY) (do (set! x (ld64 l Q_BITS)) (set! form turned) (set! l r))
          :else (return 0))
    (when (= form NO) (return 0))
    (when (= arith 17) (set! x (- 0 x)))
    (when wide
      (when (not= x (s64 (wrap x))) (return 0))
      (set! form (+ form (if (< form 36) 18 2))))
    (let [a (slot-at (div (- l QS) Q_SIZE)) at (- QN 2)]
      (op-to (+ OP-I32-ADD-I form) (canon at)) (w a) (w (wrap x))
      (set! QN at)
      (q-canon k)
      1)))

(defn second-memory :none [] (unsup "a second memory's " (ld ROW O_NAME) 0 FN))

(defn ir-plain :none "an instruction whose row has all there is to say" [o]
  (let [sig (ld ROW O_SIG) k (ld ROW O_RES) n (- (ld sig) (if k 2 1))]
    (switch (ld ROW O_IMM)
      (0 (when (= n 2) (when (immediate? k) (return)))
        (ir-op o n k 0 0 0))
      (I-MEM (if IC (second-memory) (do (ir-op o n k 0 0 0) (w IB))))
      (else (if (or IA (and IB (= (ld ROW O_IMM) I-UU))) (second-memory) (ir-op o n k 0 0 0))))))

(defn ir-call :none "a call: of function IA (sig its signature), or of what the table IB has at slot ix" [t sig ix]
  (let [n (ld t T_NP) nr (ld t T_NR) at (- QN n) direct (= ix NO)]
    (for [d at QN] (drop (slot-at d)))
    (when-not (= STAMP (word-at SIG-STAMP sig)) (st (+ SIG-STAMP (* 4 sig)) 0 STAMP) (vpush CALLED sig))
    (let [o (if (> nr 1) (if direct OP-CALLN OP-CALLIN) (if direct OP-CALL OP-CALLI))]
      (if (= nr 1)
        (op-to o (canon at))
        (do (op o) (w (canon at)))))
    (when (= nr 0) (patch (dec (pc)) SCRATCH) (set! SCRATCH (dec (pc))))
    (if direct (w IA) (do (w IB) (w sig) (w ix)))
    (w n)
    (for [d at QN] (w (ld (entry d) Q_SLOT)))
    (set! QN at)
    (for [i 0 nr] (q-canon (result-letter t i)))))

(defn ir-global :none []
  (let [g (global-at IA) c (+ GCONST (* IA Q_SIZE))]
    (if (ld c Q_K)
      (q-const (ld c Q_K) (ld64 c Q_BITS))
      (ir-op OP-GGET 0 (letter (ld g G_TYPE)) 1 IA 0))))

(defn ir-local-set :none [l]
  (let [d (dec QN) q (entry d)]
    (for [i 0 d] (when (= (ld (entry i) Q_SLOT) l) (settle i)))      ;; whoever still names it
    (let [s (ld q Q_SLOT)]
      (cond (= s LAZY) (do (move-into l q) (set! LAST NO))
            (and (= s (canon d)) (and (not= LAST NO) (= s (ld (code-at LAST)))))
            (do (patch LAST l) (set! LAST NO) (st q Q_SLOT l))
            (not= s l) (do (op OP-MOV) (w l) (w s))))))

(defn check-block-letters "has every type of the block just opened a letter?" []
  (for [i 0 (ld TOPF F_NP)] (drop (letter (word-at (ld TOPF F_PP) i))))
  (for [i 0 (ld TOPF F_NR)] (drop (letter (word-at (ld TOPF F_RP) i))))
  (not UNSUP))

(defn ir-block :none [kind]
  (when (check-block-letters)
    (let [c 0 np (ld TOPF F_NP)]
      (when (= kind C-IF) (set! c (slot-at (dec QN))) (set! QN (dec QN)))
      (settle-for (- QN np))
      (push-block kind np (ld TOPF F_PP) (ld TOPF F_NR) (ld TOPF F_RP))
      (switch kind
        (C-LOOP (st JT J_LOOP (pc)) (op OP-LOOP))
        (C-IF (let [i (branch-if 0 c)] (st JT J_ELSE i)))))))

(defn ir-try :none []
  (when (check-block-letters)
    (settle-for (- QN (ld TOPF F_NP)))
    (let [n (div (vlen LIST) 3) c (ld LIST V_AT)]
      (op OP-TRY) (w n)
      (for [i 0 n]
        (let [k (ld c) tag (ld c 4) t (target (ld c 8)) h (ld t J_HEIGHT)
              more (+ h (+ (bit-and k 1) (if (< k 2) (ld (tag-of tag) T_NP) 0)))]
          (w k) (w (if (< k 2) tag 0)) (w (ld t J_LOOP))
          (when (not= (ld t J_KIND) C-LOOP) (wait-for t (dec (pc))))
          (w (ld t J_TRY)) (w (canon h))
          (when (> more QMAX) (set! QMAX more))
          (add! c 12)))
      (push-block C-TRY (ld TOPF F_NP) (ld TOPF F_PP) (ld TOPF F_NR) (ld TOPF F_RP))
      (inc! TRYD))))

(defn push-letters-of :none [n p] (for [i 0 n] (q-canon (letter (word-at p i)))))

(defn ir-else :none []
  (when-not (ld JT J_DEAD)
    (settle-from (ld JT J_HEIGHT))
    (op OP-BR) (w 0)
    (wait-for JT (dec (pc))))
  (set! LAST NO)
  (patch (ld JT J_ELSE) (pc))
  (st JT J_ELSE NO) (st JT J_DEAD 0)
  (set! QN (ld JT J_HEIGHT))
  (push-letters-of (ld JT J_NP) (ld JT J_PP)))

(defn ir-end :none []
  (let [b JT kind (ld b J_KIND) dead (ld b J_DEAD)]
    (if (= kind C-FUNC)
      (when-not dead (ret))
      (do
        (set! JN (dec JN)) (set! JT (target 0))
        (when-not dead (settle-from (ld b J_HEIGHT)))
        (when (= kind C-TRY)
          (set! TRYD (dec TRYD))
          (when-not dead (op OP-BROUT) (w 0) (wait-for b (dec (pc))) (w TRYD)))
        (set! QN (ld b J_HEIGHT))
        (push-letters-of (ld b J_NR) (ld b J_RP))
        (when (not= (ld b J_ELSE) NO) (patch (ld b J_ELSE) (pc)))     ;; an if without an else
        (set! LAST NO)
        (land b (pc))))))

(defn passed? "in unreachable code: is this instruction nothing but skipped?" []
  (switch OPC
    ([0x02 0x03 0x04 0x1f] (inc! NDEAD) (return 1))
    (0x05 (return (not= NDEAD 0)))
    (0x0b (when NDEAD (set! NDEAD (dec NDEAD)) (return 1)) (return 0)))
  1)

(defn ir-branch-if :none "br_if" []
  (let [c (slot-at (dec QN)) t (target IA) n (carried t)]
    (set! QN (dec QN))
    (if (and (= (ld t J_TRY) TRYD) (and (not (returns? t)) (in-place? n (ld t J_HEIGHT))))
      (let [i (branch-if 1 c)] (if (= (ld t J_KIND) C-LOOP) (patch i (ld t J_LOOP)) (wait-for t i)))
      (let [i (branch-if 0 c)] (go t) (set! LAST NO) (patch i (pc))))))

(defn ir-far :none "those of the prefix bytes" []
  (switch OPC
    (520 (if IB (second-memory) (ir-op OP-MINIT 3 0 1 IA 0)))
    (521 (ir-op OP-DDROP 0 0 1 IA 0))
    (524 (ir-op OP-TINIT 3 0 2 IB IA))
    (525 (ir-op OP-EDROP 0 0 1 IA 0))
    (526 (ir-op OP-TCOPY 3 0 2 IA IB))
    (527 (ir-op OP-TGROW 2 \i 1 IA 0))
    (528 (ir-op OP-TSIZE 0 \i 1 IA 0))
    (529 (ir-op OP-TFILL 3 0 1 IA 0))
    (else (if (= OPC 1027) (op OP-AFENCE) (unsup-op)))))

(defn ir-special :none []
  (switch OPC
    (0x00 (op OP-UNREACHABLE) (st JT J_DEAD 1))
    (0x01)
    (0x02 (ir-block C-BLOCK))
    (0x03 (ir-block C-LOOP))
    (0x04 (ir-block C-IF))
    (0x05 (ir-else))
    (0x08 (let [n (ld (tag-of IA) T_NP)]
            (for [d (- QN n) QN] (drop (slot-at d)))
            (ir-op OP-THROW n 0 2 IA n) (st JT J_DEAD 1)))
    (0x0a (ir-op OP-THROWREF 1 0 0 0 0) (st JT J_DEAD 1))
    (0x0b (ir-end))
    (0x0c (go (target IA)) (st JT J_DEAD 1))
    (0x0d (ir-branch-if))
    (0x0e (branch-table))
    (0x0f (go JS) (st JT J_DEAD 1))
    (0x10 (let [t (func-of IA)] (ir-call t (sig-of t) NO)))
    (0x11 (let [t (type-at IA) ix (slot-at (dec QN)) sig (sig-of t)]
            (set! QN (dec QN))
            (when-not UNSUP (ir-call t sig ix))))
    (0x1a (set! QN (dec QN)))
    ([0x1b 0x1c] (ir-op OP-SELECT 3 (ld (entry (- QN 3)) Q_K) 0 0 0))
    (0x1f (ir-try))
    (0x20 (drop (q-push (letter (local-type IA)) IA)))
    (0x21 (ir-local-set IA) (set! QN (dec QN)))
    (0x22 (ir-local-set IA))
    (0x23 (ir-global))
    (0x24 (ir-op OP-GSET 1 0 1 IA 0))
    (0x25 (ir-op OP-TGET 1 \r 1 IA 0))
    (0x26 (ir-op OP-TSET 2 0 1 IA 0))
    (0x41 (q-const \i IL))
    (0x42 (q-const \l IL))
    (0x43 (q-const \f IL))
    (0x44 (q-const \d IL))
    ([0xbc 0xbd 0xbe 0xbf] (st (entry (dec QN)) Q_K (ld ROW O_RES)))       ;; the reinterpretations
    (0xd0 (q-const \r (i64 0)))
    (0xd1 (ir-op OP-I64-EQZ 1 \i 0 0 0))
    (0xd2 (ir-op OP-REFFUNC 0 \r 1 IA 0))
    (else (ir-far))))

(defn ir-step :none "the instruction decoded, valid here, in the interpreter's code" []
  (when (ld JT J_DEAD) (when (passed?) (return)))
  (let [o (ld ROW O_IR)] (if o (ir-plain o) (ir-special))))

;; ── one function ──────────────────────────────────────────────────────────────────────────────────────────────

(defn putw :none "a word of the output" [x] (room 4) (st OP 0 x) (add! OP 4))
(defn putw64 :none [:i64 x] (putw (wrap x)) (putw (wrap (shr x 32))))
(defn put-pad :none [n] (while (bit-and n 3) (putc 0) (inc! n)))
(defn put-text :none [t] (putw (ld t)) (puts t) (put-pad (ld t)))

(defn interp-body :none "body i of the code, checked; its code, or the reason it is refused" [i]
  (body-start (+ i NFI))
  (inc! STAMP)
  (set! CP CODEV) (set! LAST NO) (set! SCRATCH NO) (set! QN 0) (set! QMAX 0) (set! SKIMMED 0)
  (set! JN 0) (set! TRYD 0) (set! NDEAD 0) (st CALLED V_N 0)
  (for [k 0 NLOCALS] (when (> (- (word-at LOCALS k) T-F64) 3) (drop (letter (word-at LOCALS k)))))
  (push-block C-FUNC 0 0 (ld FTYPE T_NR) (ld FTYPE T_RP))
  (while (< P E) (decode) (check) (when-not UNSUP (ir-step)))
  (when NFRAMES (bad "a function without its end"))
  (if UNSUP
    (do (putw 1) (put-text (why-text)) (set! UNSUP 0))
    (let [nr (ld FTYPE T_NR) back (pc) spare 0]
      (switch nr                         ;; where a return from inside a try, or a catch that returns, goes
        (0 (op OP-RET0))
        (1 (op OP-RET) (w (canon 0)))
        (else (op OP-RETN) (w (canon 0)) (w nr)))
      (land JS back)
      (when (< QMAX nr) (set! QMAX nr))
      (set! spare (+ NLOCALS QMAX))
      (while (not= SCRATCH NO) (let [before (ld (code-at SCRATCH))] (patch SCRATCH spare) (set! SCRATCH before)))
      (putw 0) (putw (ld FTYPE T_NP)) (putw NLOCALS) (putw (inc spare))
      (putw (vlen CALLED))
      (for [k 0 (vlen CALLED)] (putw (vat CALLED k)))
      (putw (pc))
      (putn CODEV (- CP CODEV)))))

;; ── the module ────────────────────────────────────────────────────────────────────────────────────────────────

(defn put-value :none "the constant expression from p to end: its kind, its 64 bits" [p end]
  (set! P p) (set! E end) (set! FN NO)
  (decode)
  (switch OPC
    ([0x41 0x42 0x43 0x44] (putw 0) (putw64 IL))
    (0x23 (putw 1) (putw IA) (putw 0))
    (0xd0 (putw 2) (putw64 (i64 0)))
    (0xd2 (putw 3) (putw IA) (putw 0))
    (else (unsup-op)))
  (decode)
  (when (not= OPC END-OP) (unsup-op)))

(defn read-constant :none "what global g holds for good, when that is a constant" [g]
  (let [c (+ GCONST (* g Q_SIZE)) at (global-at g)]
    (st c Q_K 0)
    (when (and (>= g NGI) (= (ld at G_MUT) 0))
      (set! P (ld at G_INIT)) (set! E (ld at G_INIT-END))
      (decode)
      (when (< (- OPC 0x41) 4) (st c Q_K (letter (ld at G_TYPE))) (st64 c Q_BITS IL)))))

(defn put-ir-table :none [t text]
  (when (not= (ld t TB_TYPE) (ref-type R-NULL H-FUNC)) (unsup text 0 (ld t TB_TYPE) NO))
  (putw (ld t TB_MIN)) (putw (ld t TB_MAX)))

(defn put-ir-import :none [m]
  (let [at (ld m M_AT)]
    (put-text (ld m M_MOD)) (put-text (ld m M_NAME)) (putw (ld m M_KIND))
    (switch (ld m M_KIND)
      (X-FUNC (put-text (vat SIGS (sig-of (func-of at)))))
      (X-GLOBAL (let [g (global-at at)]
                  (text-open) (putc (letter (ld g G_TYPE))) (when (ld g G_MUT) (putc \m))
                  (put-text (text-close))))
      (X-TAG (text-open) (put-params (tag-of at)) (put-text (text-close)))
      (else (putw 0)))))

(defn put-ir-segments :none []
  (putw NDATA)
  (for [i 0 NDATA]
    (let [d (data-at i) n (ld d D_LEN)]
      (if (ld d D_MODE)
        (do (putw 0) (putw 0) (putw 0) (putw64 (i64 0)))
        (do (putw 1) (putw (ld d D_MEM)) (put-value (ld d D_OFF) (ld d D_OFF-END))))
      (putw n)
      (cut) (when n (vpush PIECES (ld d D_AT)) (vpush PIECES (+ n (ld d D_AT))))       ;; from where they lie
      (put-pad n)))
  (putw NELEMS)
  (for [i 0 NELEMS]
    (let [el (elem-at i) mode (ld el EL_MODE) n (ld el EL_N)]
      (if (= mode E-ACTIVE)
        (do (putw 0) (putw (ld el EL_TABLE)) (put-value (ld el EL_OFF) (ld el EL_OFF-END)))
        (do (putw mode) (putw 0) (putw 0) (putw64 (i64 0))))
      (putw n)
      (for [k 0 n]
        (if (ld el EL_FUNCS)
          (putw (word-at (ld el EL_FUNCS) k))
          (do (set! P (ld (+ (ld el EL_INITS) (* 8 k)))) (set! E IN-END)
              (decode)
              (switch OPC
                (0xd2 (putw IA))
                (0xd0 (putw NO))
                (else (unsup "element initializer " (ld ROW O_NAME) 0 NO)))))))))

(defn put-ir-tables :none "all of the module but its code" []
  (let [nf (vlen FUNCS) nt (vlen TAGS)]
    (putw 0x32495356)                    ;; VSI2
    (putw ISA-COUNT)
    (for [i 0 ISA-COUNT] (put-text (word-at ISA i)))
    (putw (vlen SIGS))
    (for [i 0 (vlen SIGS)] (put-text (vat SIGS i)))
    (set! SIGS-SHUT 1)
    (putw NIMPORTS)
    (for [i 0 NIMPORTS] (put-ir-import (import-at i)))
    (putw NEXPORTS)
    (for [i 0 NEXPORTS]
      (let [x (export-at i)] (put-text (ld x X_NAME)) (putw (ld x X_KIND)) (putw (ld x X_AT))))
    (putw NFI) (putw nf)
    (for [i 0 nf] (putw (sig-of (func-of i))))
    (putw NGI) (putw NGLOBALS)
    (for [i NGI NGLOBALS]
      (let [g (global-at i)]
        (putw (bit-or (letter (ld g G_TYPE)) (shl (ld g G_MUT) 8)))
        (put-value (ld g G_INIT) (ld g G_INIT-END))))
    (putw NTI) (putw NTABLES)
    (for [i 0 NTABLES] (put-ir-table (table-at i) (if (< i NTI) "an imported table of " "a table of ")))
    (putw NTAGI) (putw nt)
    (for [i 0 nt] (text-open) (put-params (tag-of i)) (put-text (text-close)))
    (putw NMI) (putw NMEMS)
    (for [i 0 NMEMS] (let [m (mem-at i)] (putw (ld m ME_MIN)) (putw (ld m ME_MAX)) (putw (ld m ME_SHARED))))
    (put-ir-segments)
    (putw START)
    (putw NCODE)))

(defn ir-start :none "a module read and checked but for its code" []
  (set! UNSUP 0) (set! STAGE 0) (set! CUR 0) (set! STAMP 0) (set! FN NO) (set! SIGS-SHUT 0)
  (set! SIGS (vec-new 64)) (set! SIG-TABLE (seen-new NTYPES)) (set! SIG-STAMP (words-0 NTYPES)) (set! CALLED (vec-new 16))
  (set! CODEV (alloc 4096)) (set! CP CODEV) (set! CE (+ CODEV 4096))
  (set! QCAP 256) (set! QS (alloc (* QCAP Q_SIZE)))
  (set! JS-CAP 64) (set! JS (alloc (* JS-CAP J_SIZE)))
  (set! SETS (vec-new 64)) (set! BLOCKS (vec-new 64)) (set! OPEN (vec-new 16)) (set! LIST2 (vec-new 16)) (set! SET-OF-CAP 0)
  (for [i 0 (vlen FUNCS)] (drop (sig-of (func-of i))))
  (set! GCONST (alloc (* NGLOBALS Q_SIZE)))
  (for [i 0 NGLOBALS] (read-constant i))
  (when UNSUP (refuse))
  ;; the signatures are written before the bodies: when a call may name one that no function has, every body is done twice
  (when (new-sigs?) (for [i 0 NCODE] (interp-body i) (out-reset))))

(defn ir-next "one more stretch of the output; 0: there is none" []
  (out-reset)
  (set! NAME-NOW 0)
  (when (= STAGE 0)
    (set! STAGE 1) (set! NAME-NOW FILE-BASE)
    (put-ir-tables)
    (when UNSUP (refuse))
    (return 1))
  (when (= CUR NCODE) (return 0))
  (while (and (< CUR NCODE) (< USED 4)) (interp-body CUR) (inc! CUR))
  1)
