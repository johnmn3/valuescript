;; emit.vs — a module as C against vsmod.h. In the spelling of vs.toolchain.modc-surface.
;;
;; Every operand of the wasm stack is a C variable, s<letter><depth>: i l f d r for i32 i64 f32 f64 and a reference.
;; A function's C is its instructions in order, a line or so each (`step`); its declarations go before them and are
;; known only after them, so a body is two stretches of the output (base.vs). What the code is laid out in:
;;   one file      everything
;;   split K       <base>.h, <base>.c, the bodies over K files or more (<base>.p<k>.c), a giant in its own
;;   named         a file of bodies per namespace and bucket; every symbol named by what it is, never by its index, so
;;                 a file whose functions did not change is the same text (the C compiler's cache then has it)
;;
;; Something this C has no word for ends in `unsup`: the first such thing is the message, the emission goes quiet, and
;; the checking goes on, for an invalid module is refused as invalid.

(ns emit)

(global SPLIT 1) (global NAMED 0) (global FILE-BASE 0)
(global UNSUP 0)                         ;; is something refused?
(global WHY 0) (global WHY-OP 0) (global WHY-TYPE 0) (global WHY-FN 0)   ;; the first: a text, then an instruction's name,
                                                                        ;; or a type; in which function (-1: in none)
(global WHY-AT 0)                        ;; and where in the module, when an instruction is the reason

(defn unsup :none [text op type f]
  (when-not UNSUP (set! UNSUP 1) (set! WHY text) (set! WHY-OP op) (set! WHY-TYPE type) (set! WHY-FN f)
    (set! WHY-AT (if (or op (not= f -1)) AT 0))))

(defn unsup-op :none "the instruction decoded" []
  (unsup (if (= FN -1) "constant expression " "opcode ") (ld ROW O_NAME) 0 FN))

(defn why-text "the first thing refused, as a message" []
  (text-open)
  (e WHY)
  (when WHY-OP (e WHY-OP))
  (when WHY-TYPE (put-type-name WHY-TYPE))
  (when (not= WHY-FN -1) (e " in function " (putu WHY-FN)))
  (text-close))

(defn refuse :never "the run is over, with that message" []
  (set! MSG (why-text))
  (set! STATUS UNSUPPORTED)
  (set! AT WHY-AT)
  (throw bail))

(defn refuse-op :never "an instruction no engine here runs" [] (unsup-op) (refuse))

;; ── types in C ────────────────────────────────────────────────────────────────────────────────────────────────

(defn put-type-name :none "a type as the messages spell it" [t]
  (switch (type-code t)
    (T-I32 (e "I32")) (T-I64 (e "I64")) (T-F32 (e "F32")) (T-F64 (e "F64")) (T-V128 (e "V128"))
    (else (e (puts (if (= (type-code t) R-REF) "Ref" "RefNull")) "[" (puti64 (s64 (heap-of t))) "]"))))

(defn letter [t]
  (switch :i32 (type-code t)
    (T-I32 \i) (T-I64 \l) (T-F32 \f) (T-F64 \d) ([R-NULL R-REF] \r)
    (else (unsup "value type " 0 t -1) \v)))

(defn ctype [k]
  (switch :i32 k (\i "int32_t") (\l "int64_t") (\f "float") (\d "double") (else "void *")))

(defn param-letter [t i] (letter (ld (+ (ld t T_PP) (* 4 i)))))
(defn result-letter [t i] (letter (ld (+ (ld t T_RP) (* 4 i)))))
(defn put-params :none [t] (for [i 0 (ld t T_NP)] (putc (param-letter t i))))
(defn put-results :none [t] (for [i 0 (ld t T_NR)] (putc (result-letter t i))))

(defn put-ret :none "what a function of type t returns" [t]
  (switch (ld t T_NR)
    (0 (e "void"))
    (1 (puts (ctype (result-letter t 0))))
    (else (e "vs_r_" (put-results t)))))

(defn code-letter [k] (switch :i32 k (\i 1) (\l 2) (\f 3) (\d 4) (\r 5) (\: 6) (else 7)))

(defn put-sigcode :none "a signature's code, vsmod.h's vs_sigcode of its letters" [t]
  (when-not (ld t T_CODE)
    (text-open) (e (put-params t) ":" (put-results t))
    (let [s (text-close) n (ld s) :i64 h (i64 1) p (alloc 8)]
      (if (<= n 20)
        (for [i 0 n] (set! h (bit-or (shl h 3) (u64 (code-letter (ld8 (+ s i) 4))))))
        (set! h (bit-or (fnv64 (+ s 4) n) (shl (i64 1) 63))))
      (st64 p 0 h)
      (st t T_CODE p)))
  (e "0x" (puthex64 (ld64 (ld t T_CODE))) "ull"))

;; more than one result comes back as a struct named by its letters: one definition per list of letters, sorted
(defn put-result-struct :none [s]
  (e "#ifndef VS_R_" s "\n#define VS_R_" s "\ntypedef struct { ")
  (for [k 0 (ld s)] (e (puts (ctype (ld8 (+ s k) 4))) " r" (putu k) "; "))
  (e "} vs_r_" s ";\n#endif\n"))

(defn put-struct-list :none "one definition for each different text of a vec" [v]
  (sort (ld v V_AT) (vlen v) BY-TEXT)
  (for [i 0 (vlen v)]
    (when (or (= i 0) (text-cmp (vat v i) (vat v (dec i)))) (put-result-struct (vat v i)))))

(defn put-result-structs :none []
  (let [v (vec-new 8)]
    (for [i 0 NTYPES]
      (let [t (type-at i)]
        (when (and (= (ld t T_KIND) K-FUNC) (> (ld t T_NR) 1))
          (text-open) (put-results t) (vpush v (text-close)))))
    (put-struct-list v)))


;; ── names ─────────────────────────────────────────────────────────────────────────────────────────────────────

(global LABEL 0)                         ;; by defined function: its label (0: none)
(global FSYM 0)                          ;; its C symbol; NCODE on, its open version's, NCODE more on, its kept body's
(global GSYM 0)                          ;; by defined global: the constant holding its index (0: written as the index)
(global DSYM 0)                          ;; by data segment: its bytes' symbol

;; What a body refers to, for the declarations its file needs (named): words of an index over 3 bits of kind, each once
;; a body. A stamp per kind and index holds the last body (or file) that took it.
(const REF-CALL 0) (const REF-IX 1) (const REF-DATA 2) (const REF-DROP 3) (const REF-GLOBAL 4)
(const REF-OPEN 5) (const REF-KEPT 6) (const REF-KINDS 7)               ;; a function's other forms, by its index in the code
(global REFS 0) (global STAMPS 0) (global STAMP 0)
(global IN-BODY 0)                       ;; is a body being written? Then its named references go through constants …
(global MEASURING 0)                     ;; … and the first time they are listed

(defn stamped? "was x met under this stamp? It is now." [kind i]
  (let [p (+ (ld (+ STAMPS (* 4 kind))) (* 4 i))]
    (if (= (ld p) STAMP) 1 (do (st p 0 STAMP) 0))))

(defn refers :none [kind i]
  (when (and MEASURING IN-BODY) (when-not (stamped? kind i) (vpush REFS (bit-or (shl i 3) kind)))))

(defn word-at [p i] (ld (+ p (* 4 i))))

;; THE OPEN VERSIONS (names.vs open-versions). A defined function's body has up to three forms, each under a symbol of its
;; own: X as it is; X_o, X for a keystream flag that is off; X_k, X as it is when X itself is the choice between the two.
(const F-PLAIN 0) (const F-OPEN 1) (const F-KEPT 2)
(texts TAILS "" "_o" "_k")
(global FORM 0)                          ;; the form being written
(global COPY 0)                          ;; is it a copy, for a file whose functions call it?
(global OPENS 0)                         ;; by function of the code: 1 it has an open version, 2 and X is a choice · 0: none has
(global MIRROR -1)                       ;; the global that mirrors the flag; -1: this module has no keystream
(const FLAG 480)                         ;; the flag's address (ks.vs KS_ENABLED_OFF)

(defn open-of [i] (if OPENS (word-at OPENS i) 0))

(defn put-fname :none [i]
  (if (and NAMED (>= i NFI)) (puts (word-at FSYM (- i NFI))) (e "f" (putu i))))

(defn put-fref :none "the reference to function i" [i]
  (cond (< i NFI) (e "(&I->fimp[" (putu i) "])")
        (and NAMED IN-BODY) (do (refers REF-IX i) (e "(&I->frefs[IX" (puts (word-at FSYM (- i NFI))) "])"))
        :else (e "(&I->frefs[" (putu (- i NFI)) "])")))

(defn put-gslot :none [g]
  (cond (< g NGI) (e "I->gimp[" (putu g) "]")
        (and NAMED (word-at GSYM (- g NGI)))
        (do (refers REF-GLOBAL (- g NGI)) (e "(I->globals + " (puts (word-at GSYM (- g NGI))) ")"))
        :else (e "(I->globals + " (putu (- g NGI)) ")")))

(defn put-dname :none "the symbol of a data segment's bytes" [s]
  (if NAMED (do (refers REF-DATA s) (puts (word-at DSYM s))) (e "data" (putu s))))

(defn put-drop-index :none "its index in I->dropped" [s]
  (if (and NAMED IN-BODY) (do (refers REF-DROP s) (e "N" (puts (word-at DSYM s)))) (putu s)))

(defn put-decl :none "the prototype of function i in a form; the letter names the parameters" [i l form]
  (let [t (func-of i)]
    (e (put-ret t) " " (put-fname i) (puts (word-at TAILS form)) "(vs_inst *I")
    (for [p 0 (ld t T_NP)] (e ", " (puts (ctype (param-letter t p))) " " (putc l) (putu p)))
    (e ")")))

(defn put-import-macro :none [i]
  (let [t (func-of i)]
    (e "#define f" (putu i) "(I, ...) ((" (put-ret t) " (*)(vs_inst *")
    (for [p 0 (ld t T_NP)] (e ", " (puts (ctype (param-letter t p)))))
    (e ")) (I)->fimp[" (putu i) "].fn)((I)->fimp[" (putu i) "].inst, ##__VA_ARGS__)\n")))

(defn put-cstr :none [s]
  (putc \")
  (for [i 0 (ld s)]
    (let [c (ld8 (+ s i) 4)]
      (cond (or (= c \") (= c \\)) (do (putc \\) (putc c))
            (and (>= c 32) (< c 127)) (putc c)
            :else (e "\\" (putc (+ \0 (shr c 6))) (putc (+ \0 (bit-and 7 (shr c 3)))) (putc (+ \0 (bit-and 7 c)))))))
  (putc \"))

(defn put-const :none "the constant decoded, of letter k" [k]
  (switch k
    (\i (e "((int32_t) 0x" (puthex IA) "u)"))
    (\l (e "((int64_t) 0x" (puthex64 IL) "ull)"))
    (\f (e "f32_bits(0x" (puthex IA) "u)"))
    (else (e "f64_bits(0x" (puthex64 IL) "ull)"))))

;; A defined, immutable global filled by one constant holds it for the instance's life: a read of it is the literal, which
;; the C compiler folds, no load of the instance's slot. MEASURED: docs/receipts/2026-12-24-perf-rows
(global LITERALS 0)                      ;; by global: where such a constant's 8 bytes are; 0: any other global

(defn read-literals :none []
  (set! LITERALS (words-0 NGLOBALS))
  (for [i NGI NGLOBALS]
    (let [g (global-at i)]
      (when-not (ld g G_MUT)
        (set! P (ld g G_INIT)) (set! E (ld g G_INIT-END))
        (decode)
        (when (or (= OPC 0x41) (= OPC 0x42))
          (let [p (alloc 8)]
            (st64 p 0 IL)
            (decode)
            (when (= OPC END-OP) (st (+ LITERALS (* 4 i)) 0 p)))))))
  (set! AT 0))

(defn put-global-get :none "global g, of letter k" [g k]
  (let [p (word-at LITERALS g)]
    (cond (and (= FORM F-OPEN) (= g MIRROR)) (e "0")
          p (do (set! IL (ld64 p)) (set! IA (wrap IL)) (put-const k))
          :else (e "gget_" (putc k) "(" (put-gslot g) ")"))))

(defn put-const-expr :none "the constant expression at p, of letter k" [p end k]
  (set! P p) (set! E end)
  (decode)
  (switch OPC
    (0x41 (put-const \i))
    (0x42 (put-const \l))
    (0x43 (put-const \f))
    (0x44 (put-const \d))
    (0x23 (e "gget_" (putc k) "(" (put-gslot IA) ")"))
    (0xd0 (e "((void *) 0)"))
    (0xd2 (e "((void *) " (put-fref IA) ")"))
    (else (unsup-op)))
  (decode)
  (when (not= OPC END-OP) (unsup-op)))

;; ── one function ──────────────────────────────────────────────────────────────────────────────────────────────

;; The operand stack: a letter per depth. An operand is one word, its depth over its letter.
(global KS 0) (global KS-CAP 0) (global KN 0)
(global MAXS 0)                          ;; by letter: how many variables of it (the deepest named, + 1)
(global LL 0) (global LL-CAP 0)          ;; the locals' letters
(global LABELS 0) (global HANDLERS 0)
(global HAS-TRY 0)                       ;; is there a try_table? (C: what lives across setjmp is volatile)

(const C-FUNC 0) (const C-BLOCK 1) (const C-LOOP 2) (const C-IF 3) (const C-TRY 4)
(fields K_ KIND HEIGHT NP PP NR RP END LOOP ELSE HANDLER CATCHES NCATCH DEAD ELSED)
(global CTRLS 0) (global CTRLS-CAP 0) (global NC 0) (global CT 0)     ;; CT: the innermost

(defn slot [d k]
  (let [m (+ MAXS (* 4 k))]
    (when (>= d (ld m)) (st m 0 (inc d)))
    (bit-or (shl d 8) k)))

(defn opnd "the operand n below the top" [n]
  (let [d (- (dec KN) n)] (slot d (ld8 (+ KS d)))))

(defn push "an operand of letter k, on the stack" [k]
  (when (= KN KS-CAP)
    (let [p (alloc (* 2 KS-CAP))] (copy p KS KS-CAP) (set! KS p) (set! KS-CAP (* 2 KS-CAP))))
  (st8 (+ KS KN) 0 k)
  (inc! KN)
  (slot (dec KN) k))

(defn popn :none [n] (set! KN (- KN n)))

(defn v :none "an operand's variable" [r] (putc \s) (putc (bit-and r 255)) (putu (shr r 8)))

(defn ctrl-at [i] (+ CTRLS (* i K_SIZE)))

(defn new-label [] (inc! LABELS) (dec LABELS))
(defn put-label :none [n] (e "  L" (putu n) ": ;\n"))
(defn put-goto :none [n] (e "  goto L" (putu n) ";\n"))

(defn open-ctrl :none [kind height np pp nr rp]
  (when (= NC CTRLS-CAP)
    (let [p (alloc (* 2 (* CTRLS-CAP K_SIZE)))]
      (copy p CTRLS (* CTRLS-CAP K_SIZE)) (set! CTRLS p) (set! CTRLS-CAP (* 2 CTRLS-CAP))))
  (set! CT (ctrl-at NC))
  (inc! NC)
  (st CT K_KIND kind) (st CT K_HEIGHT height)
  (st CT K_NP np) (st CT K_PP pp) (st CT K_NR nr) (st CT K_RP rp)
  (st CT K_END (new-label))
  (st CT K_LOOP (if (= kind C-LOOP) (new-label) 0))
  (st CT K_DEAD 0) (st CT K_ELSED 0))

(defn push-letters :none [n p] (for [i 0 n] (drop (push (letter (word-at p i))))))

;; the variables of the top n operands moved down to the depths a branch's target wants them at
(defn move-down :none [n p base]
  (let [from (- KN n)]
    (when (not= from base)
      (for [i 0 n]
        (let [k (letter (word-at p i))] (e "  " (v (slot (+ base i) k)) " = " (v (slot (+ from i) k)) ";\n"))))))

;; a branch to ctrl t leaves every try_table above it, and t itself when it is one (its label is its end)
(defn pop-handlers :none [t]
  (let [c CT]
    (while (>= c t)
      (when (= (ld c K_KIND) C-TRY) (e "  I->thr->handlers = h" (putu (ld c K_HANDLER)) ".prev;\n"))
      (set! c (- c K_SIZE)))))

(defn leave-function :none [] (when HAS-TRY (e "  I->thr->handlers = hsave;\n")) (e "  VS_NOTAIL;\n"))

(defn put-return :none []
  (leave-function)
  (let [n (ld FTYPE T_NR)]
    (switch n
      (0 (e "  return;\n"))
      (1 (e "  return " (v (opnd 0)) ";\n"))
      (else (e "  return (" (put-ret FTYPE) ") {")
        (for [k 0 n] (when k (e ", ")) (v (opnd (- (dec n) k))))
        (e "};\n")))))

(defn branch :none [depth]
  (let [t (ctrl-at (- (dec NC) depth))]
    (if (= (ld t K_KIND) C-FUNC)
      (put-return)
      (let [loop? (= (ld t K_KIND) C-LOOP)]
        (move-down (if loop? (ld t K_NP) (ld t K_NR)) (if loop? (ld t K_PP) (ld t K_RP)) (ld t K_HEIGHT))
        (pop-handlers t)
        (put-goto (if loop? (ld t K_LOOP) (ld t K_END)))))))

(defn put-encoded :none "an operand as an exception's 64-bit value" [r]
  (switch (bit-and r 255)
    (\i (e "(uint64_t) (uint32_t) " (v r)))
    (\l (e "(uint64_t) " (v r)))
    (\f (e "(uint64_t) f32_to_bits(" (v r) ")"))
    (\d (e "f64_to_bits(" (v r) ")"))
    (else (e "(uint64_t) (uintptr_t) " (v r)))))

(defn put-caught :none "value i of the exception caught, of letter k (0: the exception itself)" [i k]
  (switch k
    (0 (e "(void *) ex"))
    (\i (e "(int32_t) (uint32_t) ex->v[" (putu i) "]"))
    (\l (e "(int64_t) ex->v[" (putu i) "]"))
    (\f (e "f32_bits((uint32_t) ex->v[" (putu i) "])"))
    (\d (e "f64_bits(ex->v[" (putu i) "])"))
    (else (e "(void *) (uintptr_t) ex->v[" (putu i) "]"))))

(defn put-catch :none "one clause: its branch carries the exception's values" [kind tag depth]
  (let [all (>= kind 2) t (if all 0 (tag-of tag)) nv (if all 0 (ld t T_NP)) n (+ nv (bit-and kind 1))
        to (ctrl-at (- (dec NC) depth))]
    (if all (e "  if (1) {\n") (e "  if (ex->tag == I->tags[" (putu tag) "]) {\n"))
    (if (= (ld to K_KIND) C-FUNC)
      (do (leave-function)
          (switch n
            (0 (e "  return;\n"))
            (1 (e "  return " (put-caught 0 (if nv (param-letter t 0) 0)) ";\n"))
            (else (e "  return (" (put-ret FTYPE) ") {")
              (for [i 0 n] (when i (e ", ")) (put-caught i (if (< i nv) (param-letter t i) 0)))
              (e "};\n"))))
      (do (for [i 0 n]
            (let [k (if (< i nv) (param-letter t i) 0)]
              (e "  " (v (slot (+ i (ld to K_HEIGHT)) (if k k \r))) " = " (put-caught i k) ";\n")))
          (pop-handlers to)
          (put-goto (if (= (ld to K_KIND) C-LOOP) (ld to K_LOOP) (ld to K_END)))))
    (e "  }\n")))

(defn end-ctrl :none []
  (let [b CT kind (ld b K_KIND)]
    (set! NC (dec NC))
    (set! CT (ctrl-at (dec NC)))
    (when (= kind C-TRY)
      (when-not (ld b K_DEAD)
        (e "  I->thr->handlers = h" (putu (ld b K_HANDLER)) ".prev;\n")
        (put-goto (ld b K_END)))
      (put-label (ld b K_ELSE))          ;; the dispatch, entered from setjmp's second return
      (e "  I->thr->handlers = h" (putu (ld b K_HANDLER)) ".prev;\n  { vs_exn *const ex = I->thr->exn;\n")
      (let [c (ld b K_CATCHES)]
        (for [i 0 (ld b K_NCATCH)] (put-catch (ld c 0) (ld c 4) (ld c 8)) (add! c 12)))
      (e "  vs_throw(I, ex); }\n"))
    (when (= kind C-IF) (when-not (ld b K_ELSED) (put-label (ld b K_ELSE))))
    (set! KN (ld b K_HEIGHT))
    (push-letters (ld b K_NR) (ld b K_RP))
    (put-label (ld b K_END))
    (when (= kind C-FUNC) (put-return))))

(defn open-block :none [kind]
  (let [c (if (= kind C-IF) (opnd 0) 0) f TOPF np (ld f F_NP)]
    (when (= kind C-IF) (popn 1))
    (open-ctrl kind (- KN np) np (ld f F_PP) (ld f F_NR) (ld f F_RP))
    (switch kind
      (C-LOOP (put-label (ld CT K_LOOP)))
      (C-IF (st CT K_ELSE (new-label))
        (e "  if (!" (v c) ") goto L" (putu (ld CT K_ELSE)) ";\n"))
      (C-TRY (let [n (vlen LIST) p (alloc (* 4 n)) h HANDLERS]
               (copy p (ld LIST V_AT) (* 4 n))
               (inc! HANDLERS)
               (st CT K_HANDLER h) (st CT K_ELSE (new-label)) (st CT K_CATCHES p) (st CT K_NCATCH (div n 3))
               (e "  h" (putu h) ".prev = I->thr->handlers; I->thr->handlers = &h" (putu h)
                  ";\n  if (setjmp(h" (putu h) ".jb)) goto L" (putu (ld CT K_ELSE)) ";\n")))
      (else))))

(defn put-br-table :none []
  (let [n (dec (vlen LIST))]
    (e "  switch ((uint32_t) " (v (opnd 0)) ") {\n")
    (popn 1)
    (for [k 0 n] (e "  case " (putu k) "u: {\n") (branch (vat LIST k)) (e "  }\n"))
    (e "  default: {\n")
    (branch (vat LIST n))
    (e "  }\n  }\n")))

;; where a call's results go. One: its variable, before the call. More: the struct, then each of its members, after it.
(defn put-result-open :none [t]
  (popn (ld t T_NP))
  (switch (ld t T_NR)
    (0)
    (1 (e (v (push (result-letter t 0))) " = "))
    (else (e "{ const " (put-ret t) " r_ = "))))
(defn put-result-close :none [t]
  (putc \;)
  (when (> (ld t T_NR) 1)
    (for [k 0 (ld t T_NR)] (e " " (v (push (result-letter t k))) " = r_.r" (putu k) ";"))
    (e " }")))

(defn put-call :none [f]
  (let [t (func-of f) n (ld t T_NP) open (if (and (= FORM F-OPEN) (>= f NFI)) (open-of (- f NFI)) 0)]
    (when NAMED (if open (refers REF-OPEN (- f NFI)) (refers REF-CALL f)))
    (when (< f NFI) (set! LEAVES 1))
    (e "  ")
    (put-result-open t)
    (put-fname f)
    (when open (e "_o"))
    (e "(I")
    (put-args-below t n)
    (e ")")
    (put-result-close t)
    (e "\n")))

;; the operands of a call whose result is already pushed: they stand from depth base on, under the letters of the type
(defn put-args-below :none [t n]
  (let [base (- KN (if (= (ld t T_NR) 1) 1 0))]
    (for [p 0 n] (e ", " (v (slot (+ base p) (param-letter t p)))))))

(defn put-call-indirect :none []
  (let [t (type-at IA) n (ld t T_NP) ix (opnd 0)]
    (popn 1)
    (e "  { vs_table *const tb_ = I->tables[" (putu IB) "]; uint32_t ci = (uint32_t) " (v ix)
       "; if (ci >= tb_->size) vs_trap(I, \"undefined element\"); const vs_ref *const rf = tb_->e[ci]; if (!rf) vs_trap(I, \"uninitialized element\"); if (rf->sig != "
       (put-sigcode t) ") vs_trap(I, \"indirect call type mismatch\");\n    ")
    (put-result-open t)
    (e "((" (put-ret t) " (*)(vs_inst *")
    (for [q 0 n] (e ", " (puts (ctype (param-letter t q)))))
    (e ")) rf->fn)(rf->inst")
    (put-args-below t n)
    (e ")")
    (put-result-close t)
    (e " }\n")))

(defn put-throw :none []
  (let [t (tag-of IA) n (ld t T_NP)]
    (e "  { vs_exn *const ex = vs_exn_new(I, I->tags[" (putu IA) "], " (putu n) ");")
    (for [i 0 n] (e " ex->v[" (putu i) "] = " (put-encoded (opnd (- (dec n) i))) ";"))
    (popn n)
    (e " vs_throw(I, ex); }\n")))

;; ── memory and tables ─────────────────────────────────────────────────────────────────────────────────────────

(defn put-access :none "a load's or a store's function, its instance, its memory (when not the first) and its address" [a]
  (let [c (ld ROW O_C)]
    (if (= IC 0)
      (e c "(I, (uint32_t) " (v a) ", " (putu IB) "u")
      (do (putn (+ c 4) 2) (e "m") (putn (+ c 6) (- (ld c) 2))
          (e "(I, I->memories[" (putu IC) "], (uint32_t) " (v a) ", " (putu IB) "u")))))

;; What a body has to do with the keystream's flag. The instruction before the one decoded says what a load loads.
(global LAST-OP 0) (global LAST-IA 0)    ;; its key and its number
(global READS 0)                         ;; does the body read the flag?
(global LEAVES 0)                        ;; may it run code that changes the flag, or wait while another thread does?

(defn flag-address? "does the instruction push the flag's address: the constant, or a constant global that holds it?" [op a]
  (cond (= op 0x41) (= a FLAG)
        (and (= op 0x23) (< a NGLOBALS))
        (let [p (word-at LITERALS a)] (if p (and (= (ld (global-at a) G_TYPE) T-I32) (= (ld p) FLAG)) 0))
        :else 0))

(defn flag-load? "is the instruction decoded a plain load of the flag from memory 0?" []
  (and (= OPC 0x28) (and (= LAST-OP 0x41) (and (= IC 0) (= (+ (s64 LAST-IA) (u64 IB)) (u64 FLAG))))))

(defn load? [op] (or (and (>= op 0x28) (<= op 0x35)) (and (>= op 1040) (<= op 1046))))
(defn store? "or a read and write in one" [op] (or (and (>= op 0x36) (<= op 0x3e)) (and (>= op 1047) (<= op 1102))))

(defn watch-flag :none "the instruction decoded, into READS and LEAVES" []
  (when (or (flag-load?) (and (= OPC 0x23) (= IA MIRROR))) (set! READS 1))
  (when (or (and (= OPC 0x24) (= IA MIRROR))
            (or (= OPC 0x11) (= OPC 0x14))                      ;; code it does not name
            (or (= OPC 1025) (= OPC 1026))                      ;; a wait
            (and (store? OPC) (= IB FLAG))
            (and (flag-address? LAST-OP LAST-IA) (not (load? OPC))))
    (set! LEAVES 1)))

(defn put-load :none []
  (let [a (opnd 0) k (ld ROW O_RES)]
    (popn 1)
    (if (and (= FORM F-OPEN) (flag-load?))
      (e "  " (v (push k)) " = 0;\n")
      (e "  " (v (push k)) " = " (put-access a) ");\n"))))

(defn put-store :none []
  (let [x (opnd 0) a (opnd 1)] (popn 2) (e "  " (put-access a) ", " (v x) ");\n")))

(texts UINT "uint8_t" "uint16_t" "uint32_t" "uint64_t")
(texts RMW "__atomic_fetch_add" "__atomic_fetch_sub" "__atomic_fetch_and" "__atomic_fetch_or" "__atomic_fetch_xor" "__atomic_exchange_n")

(defn put-atomic-address :none "aea checks the range and the alignment of w bytes" [a w]
  (if (= IC 0) (e "aea(I, (uint32_t) ") (e "aeam(I, I->memories[" (putu IC) "], (uint32_t) "))
  (e (v a) ", " (putu IB) "u, " (putu w) ")"))

(defn put-widened :none "a narrow result, zero-extended to letter k" [k]
  (if (= k \l) (e "(int64_t) (uint64_t) ") (e "(int32_t) (uint32_t) ")))

(defn put-atomic :none []
  (let [op (- OPC 1024) lg (dec (shr (ld ROW O_MEM) 4)) w (shl 1 lg) u (word-at UINT lg) k (ld ROW O_RES)]
    (cond
      (= op 0) (let [c (opnd 0) a (opnd 1)]
                 (popn 2)
                 (e "  " (v (push \i)) " = vs_atomic_notify(I, " (put-atomic-address a w) ", (uint32_t) " (v c) ");\n"))
      (< op 3) (let [to (opnd 0) x (opnd 1) a (opnd 2)]
                 (popn 3)
                 (e "  " (v (push \i)) " = vs_atomic_wait" (putu (* 8 w)) "(I, " (put-atomic-address a w) ", (" u ") " (v x)
                    ", (int64_t) " (v to) ");\n"))
      (= op 3) (e "  __atomic_thread_fence(__ATOMIC_SEQ_CST);\n")
      (< op 0x17) (let [a (opnd 0)]
                    (popn 1)
                    (e "  " (v (push k)) " = " (put-widened k) "__atomic_load_n((" u " *) ")
                    (if (= IC 0) (e "ael(I, (uint32_t) " (v a) ", " (putu IB) "u, " (putu w) ")") (put-atomic-address a w))
                    (e ", __ATOMIC_SEQ_CST);\n"))
      (< op 0x1e) (let [x (opnd 0) a (opnd 1)]
                    (popn 2)
                    (e "  __atomic_store_n((" u " *) " (put-atomic-address a w) ", (" u ") " (v x) ", __ATOMIC_SEQ_CST);\n"))
      (< op 0x48) (let [x (opnd 0) a (opnd 1)]
                    (popn 2)
                    (e "  " (v (push k)) " = " (put-widened k) (puts (word-at RMW (div (- op 0x1e) 7))) "((" u " *) " (put-atomic-address a w)
                       ", (" u ") " (v x) ", __ATOMIC_SEQ_CST);\n"))
      :else (let [y (opnd 0) x (opnd 1) a (opnd 2)]
              (popn 3)
              (e "  { " u " ex = (" u ") " (v x) "; __atomic_compare_exchange_n((" u " *) " (put-atomic-address a w)
                 ", &ex, (" u ") " (v y) ", 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); " (v (push k)) " = " (put-widened k) "ex; }\n")))))

(defn u32v :none [r] (e "(uint32_t) " (v r)))

(defn put-memory-op :none "size, grow, fill, copy, init" []
  (switch OPC
    (0x3f (if IA
            (e "  " (v (push \i)) " = (int32_t) I->memories[" (putu IA) "]->pages;\n")
            (e "  " (v (push \i)) " = (int32_t) I->memory->pages;\n")))
    (0x40 (let [n (opnd 0)]
            (if IA
              (e "  " (v n) " = vs_memory_grow_idx(I, " (putu IA) "u, " (u32v n) ");\n")
              (e "  " (v n) " = vs_memory_grow(I, " (u32v n) ");\n"))))
    (else
      (let [n (opnd 0) s (opnd 1) d (opnd 2)]
        (popn 3)
        (switch OPC
          (523 (if IA
                 (e "  { vs_memory *const m_ = I->memories[" (putu IA) "]; VS_BCHECK_M(I, m_, " (u32v d) ", " (u32v n)
                    "); memset(m_->base + " (u32v d) ", (int) " (v s) ", " (u32v n) "); }\n")
                 (e "  VS_BCHECK(I, " (u32v d) ", " (u32v n) "); memset(I->mem + " (u32v d) ", (int) " (v s) ", " (u32v n) ");\n")))
          (522 (if (or IA IB)
                 (e "  { vs_memory *const dm_ = I->memories[" (putu IA) "], *const sm_ = I->memories[" (putu IB) "]; VS_BCHECK_M(I, sm_, "
                    (u32v s) ", " (u32v n) "); VS_BCHECK_M(I, dm_, " (u32v d) ", " (u32v n) "); memmove(dm_->base + " (u32v d)
                    ", sm_->base + " (u32v s) ", " (u32v n) "); }\n")
                 (e "  VS_BCHECK(I, " (u32v s) ", " (u32v n) "); VS_BCHECK(I, " (u32v d) ", " (u32v n) "); memmove(I->mem + " (u32v d)
                    ", I->mem + " (u32v s) ", " (u32v n) ");\n")))
          (else
            (e "  { ")
            (when IB (e "vs_memory *const m_ = I->memories[" (putu IB) "]; "))
            (e "uint32_t sl = I->dropped[" (put-drop-index IA) "] ? 0u : " (putu (ld (data-at IA) D_LEN)) "u; if ((uint64_t)" (u32v s) " + " (u32v n)
               " > sl) vs_trap(I, \"out of bounds memory access\"); ")
            (if IB (e "VS_BCHECK_M(I, m_, ") (e "VS_BCHECK(I, "))
            (e (u32v d) ", " (u32v n) "); memcpy(" (puts (if IB "m_->base" "I->mem")) " + " (u32v d) ", " (put-dname IA) " + " (u32v s) ", "
               (u32v n) "); }\n")))))))

(defn put-element :none "element k of segment el, a reference or 0" [el k]
  (if (ld el EL_FUNCS)
    (put-fref (word-at (ld el EL_FUNCS) k))
    (do (set! P (ld (+ (ld el EL_INITS) (* 8 k)))) (set! E IN-END)
        (decode)
        (switch OPC
          (0xd2 (put-fref IA))
          (0xd0 (e "0"))
          (else (unsup "element initializer " (ld ROW O_NAME) 0 -1))))))

(defn put-table-init :none [seg tab]
  (let [n (opnd 0) s (opnd 1) d (opnd 2) el (elem-at seg) len (if (= (ld el EL_MODE) E-PASSIVE) (ld el EL_N) 0) p P end E]
    (popn 3)
    (e "  { vs_table *const tb_ = I->tables[" (putu tab) "]; uint32_t td = " (u32v d) ", ts = " (u32v s) ", tn = " (u32v n)
       ", sl = I->edropped[" (putu seg) "] ? 0u : " (putu len)
       "u; if ((uint64_t) ts + tn > sl || (uint64_t) td + tn > tb_->size) vs_trap(I, \"out of bounds table access\");")
    (when len
      (e " const vs_ref *const it_[" (putu len) "] = {")
      (for [k 0 len] (when k (e ", ")) (put-element el k))
      (e "}; for (uint32_t k = 0; k < tn; k++) tb_->e[td + k] = it_[ts + k];")
      (set! P p) (set! E end))
    (e " }\n")))

(defn put-table-op :none []
  (switch OPC
    (524 (put-table-init IA IB))
    (525 (e "  I->edropped[" (putu IA) "] = 1;\n"))
    (526 (let [n (opnd 0) s (opnd 1) d (opnd 2)]
           (popn 3)
           (e "  { vs_table *const td_ = I->tables[" (putu IA) "], *const ts_ = I->tables[" (putu IB) "]; uint32_t td = " (u32v d)
              ", ts = " (u32v s) ", tn = " (u32v n) "; if ((uint64_t) ts + tn > ts_->size || (uint64_t) td + tn > td_->size) "
              "vs_trap(I, \"out of bounds table access\"); memmove((void *) (td_->e + td), ts_->e + ts, (size_t) tn * sizeof *td_->e); }\n")))
    (527 (let [d (opnd 0) x (opnd 1)]
           (popn 2)
           (e "  " (v (push \i)) " = vs_table_grow(I, I->tables[" (putu IA) "], " (u32v d) ", (const vs_ref *) " (v x) ");\n")))
    (528 (e "  " (v (push \i)) " = (int32_t) I->tables[" (putu IA) "]->size;\n"))
    (529 (let [n (opnd 0) x (opnd 1) d (opnd 2)]
           (popn 3)
           (e "  { vs_table *const tb_ = I->tables[" (putu IA) "]; uint32_t td = " (u32v d) ", tn = " (u32v n)
              "; if ((uint64_t) td + tn > tb_->size) vs_trap(I, \"out of bounds table access\"); "
              "for (uint32_t k = 0; k < tn; k++) tb_->e[td + k] = (const vs_ref *) " (v x) "; }\n")))
    (else
      (when (and (not= OPC 0x25) (not= OPC 0x26)) (unsup-op) (return))
      (let [set (= OPC 0x26) x (opnd 0) ix (if set (opnd 1) x)]
        (popn (if set 2 1))
        (e "  { vs_table *const tb_ = I->tables[" (putu IA) "]; uint32_t ti = " (u32v ix)
           "; if (ti >= tb_->size) vs_trap(I, \"out of bounds table access\"); ")
        (if set
          (e "tb_->e[ti] = (const vs_ref *) " (v x) "; }\n")
          (e (v (push \r)) " = (void *) tb_->e[ti]; }\n"))))))

;; ── the instructions ──────────────────────────────────────────────────────────────────────────────────────────

(defn put-pure :none "c, a pure operation's C, over a and b" [c a b]
  (let [p (+ c 4) end (+ p (ld c)) from p]
    (while (< p end)
      (if (= (ld8 p) \$)
        (do (putn from (- p from))
            (if (= (ld8 p 1) \a) (v a) (v b))
            (add! p 2)
            (set! from p))
        (inc! p)))
    (putn from (- p from))))

(defn step-plain :none "an instruction whose operands are plain numbers" [sig]
  (let [c (ld ROW O_C)]
    (cond
      (= c 0) (switch OPC
                ([0x3f 0x40] (put-memory-op))
                (0x41 (e "  " (v (push \i)) " = " (put-const \i) ";\n"))
                (0x42 (e "  " (v (push \l)) " = " (put-const \l) ";\n"))
                (0x43 (e "  " (v (push \f)) " = " (put-const \f) ";\n"))
                (0x44 (e "  " (v (push \d)) " = " (put-const \d) ";\n"))
                (else (cond (= (shr OPC 8) 4) (put-atomic)
                            (= OPC 528) (put-table-op)
                            (and (>= OPC 520) (<= OPC 523)) (put-memory-op)
                            :else (unsup-op))))
      (= (ld ROW O_IMM) I-MEM) (if (ld ROW O_RES) (put-load) (put-store))
      (= (ld sig) 3) (let [a (opnd 0)] (popn 1) (e "  " (v (push (ld ROW O_RES))) " = " (put-pure c a a) ";\n"))
      :else (let [b (opnd 0) a (opnd 1)] (popn 2) (e "  " (v (push (ld ROW O_RES))) " = " (put-pure c a b) ";\n")))))

(defn step-special :none []
  (switch OPC
    (0x00 (e "  vs_trap(I, \"unreachable\");\n") (st CT K_DEAD 1))
    (0x01)
    (0x02 (open-block C-BLOCK))
    (0x03 (open-block C-LOOP))
    (0x04 (open-block C-IF))
    (0x1f (open-block C-TRY))
    (0x05 (when-not (ld CT K_DEAD) (put-goto (ld CT K_END)))
      (put-label (ld CT K_ELSE))
      (st CT K_ELSED 1) (st CT K_DEAD 0)
      (set! KN (ld CT K_HEIGHT))
      (push-letters (ld CT K_NP) (ld CT K_PP)))
    (0x08 (put-throw) (st CT K_DEAD 1))
    (0x0a (let [x (opnd 0)]
            (popn 1)
            (e "  if (!" (v x) ") vs_trap(I, \"null exception reference\"); vs_throw(I, (vs_exn *) " (v x) ");\n")
            (st CT K_DEAD 1)))
    (0x0b (end-ctrl))
    (0x0c (branch IA) (st CT K_DEAD 1))
    (0x0d (let [c (opnd 0)] (popn 1) (e "  if (" (v c) ") {\n") (branch IA) (e "  }\n")))
    (0x0e (put-br-table) (st CT K_DEAD 1))
    (0x0f (put-return) (st CT K_DEAD 1))
    (0x10 (put-call IA))
    (0x11 (put-call-indirect))
    (0x1a (popn 1))
    ([0x1b 0x1c] (let [c (opnd 0) b (opnd 1) a (opnd 2)] (popn 2) (e "  " (v a) " = " (v c) " ? " (v a) " : " (v b) ";\n")))
    (0x20 (e "  " (v (push (ld8 (+ LL IA)))) " = l" (putu IA) ";\n"))
    (0x21 (e "  l" (putu IA) " = " (v (opnd 0)) ";\n") (popn 1))
    (0x22 (e "  l" (putu IA) " = " (v (opnd 0)) ";\n"))
    (0x23 (let [k (letter (ld (global-at IA) G_TYPE))] (e "  " (v (push k)) " = " (put-global-get IA k) ";\n")))
    (0x24 (let [k (letter (ld (global-at IA) G_TYPE))]
            (e "  gset_" (putc k) "(" (put-gslot IA) ", " (v (opnd 0)) ");\n") (popn 1)))
    (0xd0 (e "  " (v (push \r)) " = (void *) 0;\n"))
    (0xd1 (let [r (opnd 0)] (popn 1) (e "  " (v (push \i)) " = (" (v r) " == 0);\n")))
    (0xd2 (e "  " (v (push \r)) " = (void *) " (put-fref IA) ";\n"))
    (else (cond (= OPC 521) (e "  I->dropped[" (put-drop-index IA) "] = 1;\n")
                (= OPC 1027) (put-atomic)
                :else (put-table-op)))))

(defn step :none "the instruction decoded (and checked), in C" []
  (when UNSUP (return))
  (when (ld CT K_DEAD)                   ;; nothing, but the nesting is kept, up to where the code is reached again
    (switch OPC
      ([0x02 0x03 0x04 0x1f] (open-ctrl C-BLOCK KN 0 0 0 0) (st CT K_DEAD 1) (return))
      (0x05 (when (not= (ld CT K_KIND) C-IF) (return)))
      (END-OP)
      (else (return))))
  (let [sig (ld ROW O_SIG)] (if sig (step-plain sig) (step-special))))

;; ── a function's text ─────────────────────────────────────────────────────────────────────────────────────────

(defn mark "where the output's next piece will be in PIECES" [] (cut) (vlen PIECES))

(defn pieces-length [from to]
  (let [n 0] (while (< from to) (add! n (- (vat PIECES (inc from)) (vat PIECES from))) (add! from 2)) n))

(defn lines-in "or more than most of them" [from to most]
  (let [n 0]
    (while (and (< from to) (<= n most))
      (let [p (vat PIECES from) end (vat PIECES (inc from))]
        (while (< p end) (when (= (ld8 p) 10) (inc! n)) (inc! p)))
      (add! from 2))
    n))

(defn try-in-body? "does the code at P hold a try_table?" []
  (let [p P q P]
    (while (and (< q E) (not= (ld8 q) 0x1f)) (inc! q))
    (when (= q E) (return 0))
    (while (< P E) (decode) (when (= OPC 0x1f) (set! P p) (return 1)))
    (set! P p)
    0))

(defn put-visibility :none [] (cond COPY (e "VS_COPY ") (or NAMED (> SPLIT 1)) (e "VS_HIDDEN ") :else (e "static ")))

(defn fn-start :none "a body begun by body-start" []
  (set! READS 0) (set! LEAVES 0) (set! LAST-OP 0)
  (st CUTS V_N 0) (set! LAST-CUT (written))
  (set! KN 0) (set! NC 0) (set! LABELS 0) (set! HANDLERS 0)
  (when (< LL-CAP NLOCALS) (set! LL-CAP (* 2 NLOCALS)) (set! LL (alloc LL-CAP)))
  (for [i 0 NLOCALS] (st8 (+ LL i) 0 (letter (word-at LOCALS i))))
  (set! HAS-TRY (try-in-body?))
  (for [k \d (inc \r)] (st (+ MAXS (* 4 k)) 0 0))
  (open-ctrl C-FUNC 0 0 0 (ld FTYPE T_NR) (ld FTYPE T_RP)))

(defn put-slots-of :none [k]
  (for [d 0 (ld (+ MAXS (* 4 k)))] (e "  " (puts (ctype k)) " s" (putc k) (putu d) ";\n")))
(defn put-slots :none "the stack's variables" []
  (put-slots-of \i) (put-slots-of \l) (put-slots-of \f) (put-slots-of \d) (put-slots-of \r))

(defn fn-head :none []
  (let [np (ld FTYPE T_NP) vol (if HAS-TRY "volatile " "")]
    (put-visibility)
    (put-decl FN (if HAS-TRY \p \l) FORM)
    (e " {\n  uint8_t *const M = I->mem;\n")    ;; the loads and the stores take it (prelude.vs)
    (when HAS-TRY
      (e "  vs_handler *const hsave = I->thr->handlers;\n")
      (for [p 0 np] (e "  volatile " (puts (ctype (ld8 (+ LL p)))) " l" (putu p) " = p" (putu p) ";\n"))
      (for [h 0 HANDLERS] (e "  vs_handler h" (putu h) ";\n")))
    (for [l np NLOCALS] (e "  " vol (puts (ctype (ld8 (+ LL l)))) " l" (putu l) " = 0;\n"))
    ;; The stack's variables are never volatile: a catch truncates the stack to its try_table's height, and nothing
    ;; below that height is written between the setjmp and a longjmp to it.
    (put-slots)))

;; A giant function is compiled with its own options. GCC's passes over a whole flow graph are superlinear in its size;
;; MEASURED 2026-11-23 on the builder's two giants, -O2 against -O1 with dominator opts and points-to off: `invoke/d1`
;; (134,780 lines) 205 s and 27 s, `pl:init` (89,916) 552 s and 36 s. Clang never sees the pragma.
(const BIG-LINES 40000)

(defn put-big-open :none []
  (e "#if defined(__GNUC__) && !defined(__clang__)\n#pragma GCC push_options\n#pragma GCC optimize (\"O1\", \"no-tree-dominator-opts\", \"no-tree-pta\")\n#endif\n"))
(defn put-big-close :none [] (e "#if defined(__GNUC__) && !defined(__clang__)\n#pragma GCC pop_options\n#endif\n"))

(defn list-again :none "the pieces [from, to), after all others too" [from to] (cut) (for [k from to] (vpush PIECES (vat PIECES k))))
(defn unlist :none "the pieces [from, to), no longer where they were" [from to]
  (for [k from to] (st (+ (ld PIECES V_AT) (* 4 k)) 0 0)))

;; THE LONG STRAIGHT BODY, IN PARTS (2026-12-26). A program's image is adopted, published and restored by three functions
;; that copy every global, one after another: about 39,000 lines of C each with no branch, and clang -O2 is worse than
;; linear in a function's length. MEASURED, one such pair of functions, clang 18: 28.6 s whole, 4.1 s in functions of 400
;; lines, the same object size. So a body of at least PART-MIN pieces, cut only where no value is on the stack and no block
;; is open, becomes that many static functions called in turn; the locals go through by address. A shorter body, or one that
;; returns or tries inside a piece, is written whole.
(const PART-CHARS 16000) (const PART-MIN 8)
(global CUTS 0) (global LAST-CUT 0)      ;; a vec: the code's pieces up to where a part may end · how much was written there

(defn cut-here :none "after an instruction: may a part end here, and is it long enough?" []
  (when (and (= NC 1) (and (= KN 0) (not (ld CT K_DEAD))))
    (let [at (written)]
      (when (> (- at LAST-CUT) PART-CHARS) (vpush CUTS (mark)) (set! LAST-CUT at)))))

(defn returns-in? "do the pieces [from, to) spell return, a statement's or a name's?" [from to]
  (let [n 0]
    (while (< from to)
      (let [p (vat PIECES from) end (vat PIECES (inc from))]
        (while (< p end)
          (let [c (ld8 p)]
            (when (and (= n 5) (not= c \n)) (set! n 1))    ;; retur's last letter may be the first of another
            (set! n (if (= c (ld8 (+ (+ "return" 4) n))) (inc n) (= c \r)))
            (when (= n 6) (return 1)))
          (inc! p)))
      (add! from 2))
    0))

(defn put-part-name :none [c] (e "part" (putu c) "_" (put-fname FN) (puts (word-at TAILS FORM)) "("))

(defn put-parts "the code from the piece at from up to its last cut, a function a cut; answers where their listing begins" [from]
  (let [in (mark) out 0 list 0]
    (for [l 0 NLOCALS] (e "  " (puts (ctype (ld8 (+ LL l)))) " l" (putu l) " = *q" (putu l) ";\n"))
    (put-slots)
    (set! out (mark))
    (for [l 0 NLOCALS] (e "  *q" (putu l) " = l" (putu l) ";\n"))
    (set! list (mark))
    (for [c 0 (vlen CUTS)]
      (e "static __attribute__((noinline)) void " (put-part-name c) "vs_inst *I")
      (for [l 0 NLOCALS] (e ", " (puts (ctype (ld8 (+ LL l)))) " *q" (putu l)))
      (e ") {\n  uint8_t *const M = I->mem;\n")
      (list-again in out)
      (list-again (if c (vat CUTS (dec c)) from) (vat CUTS c))
      (list-again out list)
      (e "}\n\n"))
    list))

(defn put-part-calls :none []
  (for [c 0 (vlen CUTS)]
    (e "  " (put-part-name c) "I")
    (for [l 0 NLOCALS] (e ", &l" (putu l)))
    (e ");\n")))

;; Of a body, when the files' layout asks (split, named): its length, is it a giant?, its references (REFS) and, named, its
;; lines (or more than COPY-LINES of them), whether it tries, READS and LEAVES. Named: NCODE on, its open version's.
(fields B_ LEN BIG REFS REFS-END LINES TRIES READS LEAVES)
(const COPY-LINES 150)
(global BODIES 0)
(defn body-of [i] (+ BODIES (* i B_SIZE)))

(defn put-body :none "body i of the code in a form: checked, and in C unless something before it was refused" [i form]
  (let [from (mark) mid 0]
    (body-start (+ i NFI))
    (set! IN-BODY 1) (set! FORM form)
    (when-not UNSUP (fn-start))
    (while (< P E)
      (decode) (check)
      (if (= MIRROR -1)
        (step)
        (let [op OPC a IA] (watch-flag) (step) (set! LAST-OP op) (set! LAST-IA a)))
      (when-not UNSUP (cut-here)))
    (when NFRAMES (bad "a function without its end"))
    (when-not UNSUP
      (e "}\n\n")
      (set! mid (mark))
      (fn-head)
      (let [top (mark) list top rest from k (vlen CUTS)
            parts (if (or HAS-TRY (< k PART-MIN)) 0 (not (returns-in? from (vat CUTS (dec k)))))]
        (when parts (set! list (put-parts from)) (set! rest (vat CUTS (dec k))))
        (list-again mid top)
        (when parts (put-part-calls))
        (list-again rest mid)
        (unlist from list)
        (let [to (mark) n (pieces-length list to) big (if (> n BIG-LINES) (> (lines-in list to BIG-LINES) BIG-LINES) 0)]
          (if MEASURING
            (let [b (body-of (+ i (* form NCODE)))]
              (st b B_LEN n) (st b B_BIG big)
              (when NAMED (st b B_LINES (lines-in list to COPY-LINES)))
              (st b B_TRIES HAS-TRY) (st b B_READS READS) (st b B_LEAVES LEAVES))
            (when big
              (put-big-open)
              (list-again list to)
              (put-big-close)
              (unlist list to))))))
    (set! IN-BODY 0) (set! FORM F-PLAIN)))

(defn put-door :none "X of function i of the code: its open version while the flag is off, else its own body" [i]
  (let [f (+ i NFI) t (func-of f) back (if (ld t T_NR) "return " "")]
    (put-visibility)
    (put-decl f \l F-PLAIN)
    (e " {\n  if (VS_OPEN(I)) { " back (put-fname f) "_o(I")
    (for [p 0 (ld t T_NP)] (e ", l" (putu p)))
    (e ");" (puts (if (ld t T_NR) "" " return;")) " }\n  " back (put-fname f) "_k(I")
    (for [p 0 (ld t T_NP)] (e ", l" (putu p)))
    (e ");\n}\n\n")))

;; What stands in a file, a word each: a function's index in the code over 3 bits, its form or, 3, its door; 4 more: a copy
(const W-DOOR 3) (const W-COPY 4)

(defn put-form :none [w]
  (set! COPY (bit-and w W-COPY))
  (if (= (bit-and w 3) W-DOOR) (put-door (shr w 3)) (put-body (shr w 3) (bit-and w 3)))
  (set! COPY 0))

;; ── the module around the functions ───────────────────────────────────────────────────────────────────────────

(const DATA-STRETCH 196608)              ;; a multiple of 24

(defn put-data :none "segment s from its byte at on, a stretch of it" [s at]
  (let [d (data-at s) n (ld d D_LEN) p (ld d D_AT) end (if (> (- n at) DATA-STRETCH) (+ at DATA-STRETCH) n)]
    (when (= at 0) (put-visibility) (e "const uint8_t " (put-dname s) "[" (putu (if n n 1)) "] = {"))
    (for [k at end]
      (when (= 0 (rem k 24)) (room 100) (e "\n  "))
      (let [b (ld8 (+ p k))]
        (when (>= b 100) (st8 OP 0 (+ \0 (div b 100))) (inc! OP))
        (when (>= b 10) (st8 OP 0 (+ \0 (rem (div b 10) 10))) (inc! OP))
        (st8 OP 0 (+ \0 (rem b 10))) (st8 OP 1 \,) (add! OP 2)))
    (when (= end n)
      (e "\n};\n")
      (when NAMED (e "VS_HIDDEN const uint32_t N" (puts (word-at DSYM s)) " = " (putu s) "u;\n")))))

(defn put-init :none []
  (e "static void vsmod_init(vs_inst *I) {\n")
  (for [i NGI NGLOBALS]
    (let [g (global-at i) k (letter (ld g G_TYPE))]
      (e "  gset_" (putc k) "(I->globals + " (putu (- i NGI)) ", " (put-const-expr (ld g G_INIT) (ld g G_INIT-END) k) ");\n")))
  (for [i 0 NELEMS]
    (let [el (elem-at i) n (ld el EL_N)]
      (when (not= (ld el EL_MODE) E-PASSIVE) (e "  I->edropped[" (putu i) "] = 1;\n"))
      (when (= (ld el EL_MODE) E-ACTIVE)
        (e "  { uint32_t o = (uint32_t) " (put-const-expr (ld el EL_OFF) (ld el EL_OFF-END) \i) "; vs_table *const tb = I->tables["
           (putu (ld el EL_TABLE)) "]; if ((uint64_t) o + " (putu n) " > tb->size) vs_trap(I, \"out of bounds table access\");\n")
        (for [k 0 n] (e "    tb->e[o + " (putu k) "] = " (put-element el k) ";\n"))
        (e "  }\n"))))
  (for [s 0 NDATA]
    (let [d (data-at s) m (ld d D_MEM) n (ld d D_LEN)]
      (when-not (ld d D_MODE)
        (e "  { uint64_t o = (uint32_t) " (put-const-expr (ld d D_OFF) (ld d D_OFF-END) \i))
        (if m
          (e "; vs_memory *const m_ = I->memories[" (putu m) "]; VS_BCHECK_M(I, m_, o, " (putu n) "); memcpy(m_->base + o, ")
          (e "; VS_BCHECK(I, o, " (putu n) "); memcpy(I->mem + o, "))
        (e (put-dname s) ", " (putu n) "); I->dropped[" (putu s) "] = 1; }\n"))))
  (e "}\n\n"))

(texts KINDS "VSMOD_FUNC" "VSMOD_TABLE" "VSMOD_MEMORY" "VSMOD_GLOBAL" "VSMOD_TAG")

(defn put-gsig :none [g] (putc (letter (ld g G_TYPE))) (when (ld g G_MUT) (putc \m)))

(defn put-imports-exports :none []
  (e "static const vsmod_import IMPORTS[] = {\n")
  (for [i 0 NIMPORTS]
    (let [m (import-at i) k (ld m M_KIND) at (ld m M_AT)]
      (e "  {" (put-cstr (ld m M_MOD)) ", " (put-cstr (ld m M_NAME)) ", " (puts (word-at KINDS k)) ", \"")
      (switch k
        (X-FUNC (let [t (func-of at)] (e (put-params t) ":" (put-results t))))
        (X-GLOBAL (put-gsig (global-at at)))
        (X-TAG (put-params (tag-of at)))
        (else))
      (e "\"},\n")))
  (e "  {0, 0, 0, 0}\n};\nstatic const vsmod_export EXPORTS[] = {\n")
  (for [i 0 NEXPORTS]
    (let [x (export-at i)]
      (e "  {" (put-cstr (ld x X_NAME)) ", " (puts (word-at KINDS (ld x X_KIND))) ", " (putu (ld x X_AT)) "u},\n")))
  (e "  {0, 0, 0}\n};\n"))

(defn row-of-8 :none [i] (if (rem i 8) (e " ") (e "\n  ")))

(defn put-tables :none "the instance's tables of functions, signatures, limits" []
  (let [nf (vlen FUNCS)]
    (e "static void *const FUNCS[] = {")
    (for [i NFI nf] (e (row-of-8 (- i NFI)) "(void *) " (put-fname i) ","))
    (when (= nf NFI) (e "0"))
    (e "\n};\nstatic const uint64_t FSIGS[] = {")
    (for [i 0 nf] (e (row-of-8 i) (put-sigcode (func-of i)) ","))
    (when (= nf 0) (e "0"))
    (e "\n};\nstatic const char *const GSIGS[] = {")
    (for [i 0 NGLOBALS] (e "\"" (put-gsig (global-at i)) "\", "))
    (e "0};\nstatic const uint32_t TMIN[] = {")
    (for [i 0 NTABLES] (e (putu (ld (table-at i) TB_MIN)) "u, "))
    (e "0}, TMAX[] = {")
    (for [i 0 NTABLES] (e (putu (ld (table-at i) TB_MAX)) "u, "))
    (e "0}, TAGN[] = {")
    (for [i 0 (vlen TAGS)] (e (putu (ld (tag-of i) T_NP)) "u, "))
    (e "0};\nstatic const uint32_t MINIT[] = {")
    (for [i 0 NMEMS] (e (putu (ld (mem-at i) ME_MIN)) "u, "))
    (e "0}, MMAX[] = {")
    (for [i 0 NMEMS] (e (putu (ld (mem-at i) ME_MAX)) "u, "))
    (e "0};\nstatic const int MSHARED[] = {")
    (for [i 0 NMEMS] (e (putu (ld (mem-at i) ME_SHARED)) ", "))
    (e "0};\n")))

(defn put-descriptor :none []
  (let [m (mem-at 0)]
    (e "static const vsmod_desc DESC = {VSMOD_ABI, " (putu NIMPORTS) ", IMPORTS, " (putu NEXPORTS) ", EXPORTS, " (putu NFI) ", " (putu (vlen FUNCS))
       ", FUNCS, FSIGS, " (putu NGI) ", " (putu NGLOBALS) ", GSIGS, " (putu NTI) ", " (putu NTABLES) ", TMIN, TMAX, " (putu NTAGI) ", " (putu (vlen TAGS))
       ", TAGN, " (putu (> NMEMS 0)) ", " (putu (> NMI 0)) ", ")
    (if NMEMS (e (putu (ld m ME_MIN)) "u, " (putu (ld m ME_MAX)) "u, " (putu (ld m ME_SHARED))) (e "0u, 65536u, 0"))
    (e ", " (putu NDATA) ", vsmod_init, " (puti64 (s64 START)) ", " (putu NELEMS) "u, " (putu NMI) "u, " (putu NMEMS)
       "u, MINIT, MMAX, MSHARED};\n__attribute__((visibility(\"default\"))) const vsmod_desc *vsmod_describe(void) { vs_hw_init(); return &DESC; }\n")))

;; ── the files ─────────────────────────────────────────────────────────────────────────────────────────────────

;; A file is its top (one of the TOP-… below), then, when it is the main one, the data; then the entries FROM to TO of
;; ORDER (no ORDER: the bodies in the module's order); then, main again, the tail.
(fields FI_ NAME TOP MAIN FROM TO)
(global FILES 0)                         ;; a vec of records
(global ORDER 0)
(const TOP-ALL 0) (const TOP-INCLUDE 1) (const TOP-NAMED 2) (const TOP-BUNDLE 3)

(defn file :none "one more: <base><a><name><n><b>, a name of 0 or an n of -1 left out" [a name n b top main from to]
  (text-open) (e FILE-BASE a) (when name (puts name)) (when (not= n -1) (putu n)) (e b)
  (let [t (text-close) f (alloc FI_SIZE)]
    (st f FI_NAME t) (st f FI_TOP top) (st f FI_MAIN main) (st f FI_FROM from) (st f FI_TO to)
    (vpush FILES f)))

(defn put-head :none [how]
  (e "/* emitted by emit-c (spike.modc.ModC" how ") — docs/chicory-selfhost/MODULES-SCOPE.md */\n"
     "#include \"vsmod.h\"\n#include <math.h>\n#define VS_HIDDEN __attribute__((visibility(\"hidden\")))\n")
  (when NAMED (e "#define VS_COPY extern inline __attribute__((gnu_inline, visibility(\"hidden\")))\n"))
  (e "\n" PRELUDE (put-result-structs)))

(defn put-top :none [f]
  (switch (ld f FI_TOP)
    (TOP-ALL
      (put-head "")
      (for [i 0 NFI] (put-import-macro i))
      (for [i NFI (vlen FUNCS)] (put-visibility) (put-decl i \l F-PLAIN) (e ";\n"))
      (e "\n")
      (when (> SPLIT 1)
        (for [s 0 NDATA]
          (let [n (ld (data-at s) D_LEN)] (e "extern VS_HIDDEN const uint8_t data" (putu s) "[" (putu (if n n 1)) "];\n")))))
    (TOP-INCLUDE (e "#include \"" FILE-BASE ".h\"\n"))
    (TOP-NAMED (put-named-top))
    (else (put-bundle-top (+ ORDER (* 4 (ld f FI_FROM))) (- (ld f FI_TO) (ld f FI_FROM))))))

(const PART-CAP 16777216)                ;; the most bytes of bodies in a part, about: clang.wasm ran out of memory on 38 MB

(defn plan-split :none []
  (let [small (vec-new 64) total 0 nbig 0]
    (file ".h" 0 -1 "" TOP-ALL 0 0 0)
    (file ".c" 0 -1 "" TOP-INCLUDE 1 0 0)
    (set! ORDER (alloc (* 4 NCODE)))
    (for [i 0 NCODE]
      (let [b (body-of i)]
        (if (ld b B_BIG)
          (do (st (+ ORDER (* 4 nbig)) 0 (shl i 3)) (file ".big" 0 nbig ".c" TOP-INCLUDE 0 nbig (inc nbig)) (inc! nbig))
          (do (vpush small i) (add! total (ld b B_LEN))))))
    ;; the largest first, each to the lightest part; an empty part is not written
    (let [k (div (+ total (- PART-CAP 1)) PART-CAP) parts (if (> SPLIT k) SPLIT k) sizes (words-0 parts)
          lens (alloc (* 4 NCODE)) part (alloc (* 4 NCODE)) order (ld small V_AT) w 0 at nbig]
      (for [i 0 NCODE] (st (+ lens (* 4 i)) 0 (ld (body-of i) B_LEN)))
      (set! SORTKEY lens)
      (sort order (vlen small) BY-KEY-DOWN)
      (for [i 0 (vlen small)]
        (let [x (word-at order i) best 0]
          (for [j 1 parts] (when (< (word-at sizes j) (word-at sizes best)) (set! best j)))
          (st (+ part (* 4 i)) 0 best)
          (st (+ sizes (* 4 best)) 0 (+ (word-at sizes best) (word-at lens x)))))
      (for [j 0 parts]
        (when (word-at sizes j)
          (let [from at]
            (for [i 0 (vlen small)]
              (when (= j (word-at part i)) (st (+ ORDER (* 4 at)) 0 (shl (word-at order i) 3)) (inc! at)))
            (file ".p" 0 w ".c" TOP-INCLUDE 0 from at)
            (inc! w)))))))

;; ── the run ───────────────────────────────────────────────────────────────────────────────────────────────────

(global FILE-I 0) (global STAGE 0)       ;; the file being written, and which of its stretches is next
(global CUR 0) (global CUR-AT 0)         ;; its next body, or data segment and the byte in it
(global NAME-NOW 0)                      ;; the file the stretch begins (0: it goes on)
(const S-TOP 0) (const S-DATA 1) (const S-BODIES 2) (const S-TAIL 3)

(defn check-letters :none [t]
  (for [k 0 (ld t T_NR)] (drop (result-letter t k)))
  (for [k 0 (ld t T_NP)] (drop (param-letter t k))))

(defn measure-body :none "body i in a form, for what B_ holds; its text is dropped" [i form]
  (let [b (body-of (+ i (* form NCODE)))]
    (inc! STAMP)
    (st b B_REFS (vlen REFS))
    (put-body i form)
    (st b B_REFS-END (vlen REFS))
    (out-reset)))

(defn measure :none "every body once" []
  (set! MEASURING 1)
  (set! BODIES (alloc (* (if NAMED (* 2 NCODE) NCODE) B_SIZE)))
  (when NAMED (new-stamps))
  (for [i 0 NCODE] (measure-body i F-PLAIN))
  (set! MEASURING 0)
  (when UNSUP (refuse)))

(defn emit-start :none "a module read and checked but for its code: what is refused before any of it, the files laid out" []
  (set! UNSUP 0) (set! IN-BODY 0) (set! MEASURING 0) (set! ORDER 0)
  (set! FORM F-PLAIN) (set! COPY 0) (set! OPENS 0) (set! MIRROR -1) (set! CUTS (vec-new 64)) (set! STAMP 0)
  (set! FILE-I 0) (set! STAGE S-TOP) (set! CUR-AT 0)
  (set! REFS (vec-new 64)) (set! FILES (vec-new 32))
  (set! KS-CAP 1024) (set! KS (alloc KS-CAP)) (set! MAXS (alloc 512)) (set! LL-CAP 0) (set! LL 0)
  (set! CTRLS-CAP 64) (set! CTRLS (alloc (* CTRLS-CAP K_SIZE)))
  (for [i 0 NTI]
    (when (not= (ld (table-at i) TB_TYPE) (ref-type R-NULL H-FUNC)) (unsup "an imported table of " 0 (ld (table-at i) TB_TYPE) -1)))
  (read-literals)
  (when NAMED (read-names))
  ;; the letters a file's top asks for: a type C has no word for is refused before anything is written
  (for [i 0 NTYPES]
    (let [t (type-at i)]
      (when (and (= (ld t T_KIND) K-FUNC) (> (ld t T_NR) 1)) (for [k 0 (ld t T_NR)] (drop (result-letter t k))))))
  (for [i 0 (vlen FUNCS)] (check-letters (func-of i)))
  (for [i NGI NGLOBALS] (drop (letter (ld (global-at i) G_TYPE))))
  (for [i 0 NGI] (drop (letter (ld (global-at i) G_TYPE))))
  (for [i 0 (vlen TAGS)] (check-letters (tag-of i)))
  (for [i NTI NTABLES]
    (let [t (table-at i)]
      (when (not= (ld t TB_TYPE) (ref-type R-NULL H-FUNC)) (unsup "a table of " 0 (ld t TB_TYPE) -1))))
  (if (or NAMED (> SPLIT 1))
    (do (measure)
        (if NAMED (do (open-versions) (plan-named)) (plan-split)))
    (file ".c" 0 -1 "" TOP-ALL 1 0 NCODE)))

(defn emit-next "one more stretch of the output; 0: there is none" []
  (out-reset)
  (set! NAME-NOW 0)
  (while (< FILE-I (vlen FILES))
    (let [f (vat FILES FILE-I) full (>= USED 4)]
      (switch STAGE
        (S-TOP
          (set! NAME-NOW (ld f FI_NAME))
          (when-not UNSUP (put-top f))
          (if (ld f FI_MAIN)
            (do (set! CUR 0) (set! STAGE S-DATA))
            (do (set! CUR (ld f FI_FROM)) (set! STAGE S-BODIES))))
        (S-DATA
          (cond (or UNSUP (= CUR NDATA)) (do (set! CUR (ld f FI_FROM)) (set! STAGE S-BODIES))
                full (return 1)
                :else (do (put-data CUR CUR-AT)
                          (add! CUR-AT DATA-STRETCH)
                          (when (>= CUR-AT (ld (data-at CUR) D_LEN)) (inc! CUR) (set! CUR-AT 0)))))
        (S-BODIES
          (cond (= CUR (ld f FI_TO)) (set! STAGE S-TAIL)
                full (return 1)
                :else (do (put-form (if ORDER (word-at ORDER CUR) (shl CUR 3))) (inc! CUR))))
        (else
          (when UNSUP (refuse))
          (when (ld f FI_MAIN)
            (set! FN -1)
            (put-init) (put-imports-exports) (put-tables) (put-descriptor)
            (when UNSUP (refuse)))
          (inc! FILE-I)
          (set! STAGE S-TOP)
          (return 1)))))
  0)
