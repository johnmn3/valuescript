;; names.vs — the named mode: every symbol a name of its own content, and a file per namespace and bucket. In the
;; spelling of vs.toolchain.modc-surface.
;;
;; A function is named by its label (the names file: `index<TAB>label` a line), a data segment by its bytes, a global by
;; the literal it is filled from; what has no such name keeps its index. No index of the module's reaches a file of
;; bodies except through a constant the main file defines, so a function that did not change is the same C.

(ns names)

(global NAMES-AT 0) (global NAMES-END 0)

;; ── symbols ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn letter-or-digit? [c]
  (or (and (>= c \0) (<= c \9)) (or (and (>= c \A) (<= c \Z)) (and (>= c \a) (<= c \z)))))

(defn put-mangled :none "a label as a C identifier: _ doubled, any other byte _<hex>; a long one cut, its hash after it" [p n]
  (let [len 0]
    (for [i 0 n]
      (let [c (ld8 (+ p i))] (add! len (cond (letter-or-digit? c) 1 (= c \_) 2 :else 3))))
    (let [room-left (if (> len 120) 80 len) i 0]
      (while room-left
        (let [c (ld8 (+ p i)) k 0]
          (cond (letter-or-digit? c) (do (putc c) (set! k 1))
                (= c \_) (do (putc \_) (when (> room-left 1) (putc \_)) (set! k 2))
                :else (do (putc \_)
                          (when (> room-left 1) (putc (hexdigit (shr c 4))))
                          (when (> room-left 2) (putc (hexdigit (bit-and c 15))))
                          (set! k 3)))
          (set! room-left (if (> k room-left) 0 (- room-left k)))
          (inc! i))))
    (when (> len 120) (e "_h") (sha-start) (sha-add p n) (sha-hex16))))

(defn repeated "t, or t with sep and how often it was met before" [seen-by t sep]
  (let [o (seen seen-by t)]
    (if o (do (text-open) (e t (putc sep) (putu o)) (text-close)) t)))

(defn read-names-file :none "LABEL by defined function: its last line's label" []
  (let [p NAMES-AT nf NCODE]
    (check-utf8 p (- NAMES-END p))
    (while (< p NAMES-END)
      (let [q p tab 0 ix 0 good 1]
        (while (and (< q NAMES-END) (and (not= (ld8 q) 10) (not= (ld8 q) 13)))
          (when (and (= tab 0) (= (ld8 q) 9)) (set! tab q))
          (inc! q))
        (when (and tab (> tab p))
          (let [d (if (and (= (ld8 p) \+) (> (- tab p) 1)) (inc p) p)]
            (while (< d tab)
              (let [c (- (ld8 d) \0)] (if (or (> c 9) (> ix 200000000)) (set! good 0) (set! ix (+ (* ix 10) c))))
              (inc! d)))
          (when (and good (and (>= ix NFI) (< (- ix NFI) nf)))
            (when (> (- q tab) 1)
              (st (+ LABEL (* 4 (- ix NFI))) 0 (text-of (inc tab) (- (- q tab) 1))))))
        (set! p (inc q))
        (when (and (< q NAMES-END) (and (= (ld8 q) 13) (< p NAMES-END))) (when (= (ld8 p) 10) (inc! p)))))))

(defn put-operands :none "the operands of the instruction decoded, a space before each" []
  (switch (ld ROW O_IMM)
    (0 (when (or (= OPC 0x1a) (= OPC 0x1b)) (e " 0")))
    ([I-U I-BYTE] (e " " (putu IA)))
    (I-UU (e " " (putu IA) " " (putu IB)))
    (I-S (e " " (puti64 (s64 IA))))
    (I-F32 (e " " (puti64 (s64 IA))))
    ([I-S64 I-F64] (e " " (puti64 IL)))
    ([I-BLOCK I-TRY] (put-block-operand)
      (when (= OPC 0x1f)
        (let [n (div (vlen LIST) 3)]
          (e " " (putu n))
          (for [i 0 n]
            (let [k (vat LIST (* 3 i))]
              (e " " (putu k))
              (when (< k 2) (e " " (putu (vat LIST (+ 1 (* 3 i))))))
              (e " " (putu (vat LIST (+ 2 (* 3 i))))))))))
    (I-TABLE (for [i 0 (vlen LIST)] (e " " (putu (vat LIST i)))))
    (I-TYPES (for [i 0 (vlen LIST)] (e " " (puti64 (type-id (vat LIST i))))))
    (I-MEM (e " " (putu IA) " " (putu IB) " " (putu IC)))
    (I-MEMLANE (e " " (putu IA) " " (putu IB) " " (putu IC) " " (putu ID)))
    (I-V128 (e " " (puti64 (ld64 IA)) " " (puti64 (ld64 IA 8))))
    (else)))

(defn type-id :i64 "a value type's number: its heap type over its code, a word each" [t]
  (bit-or (shl (u64 (if (ref? t) (heap-of t) 0)) 32) (u64 (type-code t))))

(defn put-block-operand :none []
  (cond (= BLK BLK-EMPTY) (e " " (puti64 (shl (i64 1) 63)))
        (= BLK BLK-VALUE) (e " " (puti64 (bit-or (shl (i64 1) 62)
                                                 (bit-or (shl (u64 (if (ref? IA) (heap-of IA) 0)) 8) (u64 (type-code IA))))))
        :else (e " " (putu BLK))))

;; A global filled from a literal: a memory.init of a segment and, at most 6 instructions on, the global.set. It is
;; named by the segment's bytes and what stands between (a call by its label); one set so twice keeps its index.
(defn put-callee :none [f]
  (when (>= f (vlen FUNCS)) (bad "unknown function"))
  (e " ")
  (cond (< f NFI) (e "f" (putu f))
        (word-at LABEL (- f NFI)) (puts (word-at LABEL (- f NFI)))
        :else (e "#" (putu f))))

(defn global-key "the name of a global filled from segment d by the instructions t" [d t]
  (sha-start) (sha-add (ld d D_AT) (ld d D_LEN)) (sha-add (+ "|" 4) 1) (sha-add (+ t 4) (ld t))
  (text-open) (e "G_" (sha-hex16)) (text-close))

;; The global a module keeps the keystream's flag in is the one an atomic load from the flag's address goes to; the first
;; function with such a one says which (its last, if it has several).
(defn name-globals-in :none "body i of the code, into two words a defined global: its name, was it set twice; and MIRROR" [i keys]
  (let [c (+ CODE (* i C_SIZE)) seg 0 since 7 open 0      ;; since: the instructions since the last memory.init
        flag 0 mirror MIRROR]                             ;; flag: 1 its address was pushed · 2 and it was loaded
    (set! P (ld c C_AT)) (set! E (ld c C_END))
    (for [k 0 (how-many)] (drop (u32)) (drop (value-type)))
    (while (< P E)
      (decode)
      (cond
        (= OPC 520) (do (when (>= IA NDATA) (bad "unknown data segment"))
                        (when open (drop (text-close)))
                        (text-open)
                        (set! open 1) (set! seg IA) (set! since 0))
        (> since 6) (when open (drop (text-close)) (set! open 0))
        (and (= OPC 0x24) (>= IA NGI)) (let [k (+ keys (* 8 (- IA NGI)))]
                                         (when (>= IA NGLOBALS) (bad "unknown global"))
                                         (when (ld k) (st k 4 1))
                                         (st k 0 (global-key (data-at seg) (text-close)))
                                         (set! open 0) (set! since 7))
        :else (do (e (puts (ld ROW O_NAME)))
                  (if (= OPC 0x10) (put-callee IA) (put-operands))
                  (e ";")))
      (when (= MIRROR -1)
        (when (and (= flag 2) (= OPC 0x24)) (set! mirror IA))
        (set! flag (cond (and (= flag 1) (and (= OPC 1040) (= IB 0))) 2 (flag-address? OPC IA) 1 :else 0)))
      (inc! since))
    (set! MIRROR mirror)
    (when open (drop (text-close)))))

(defn new-stamps :none []
  (let [nf (vlen FUNCS)]
    (set! STAMPS (alloc (* 4 REF-KINDS)))
    (st STAMPS (* 4 REF-OPEN) (words-0 NCODE)) (st STAMPS (* 4 REF-KEPT) (words-0 NCODE))
    (st STAMPS (* 4 REF-CALL) (words-0 nf)) (st STAMPS (* 4 REF-IX) (words-0 nf))
    (st STAMPS (* 4 REF-DATA) (words-0 NDATA)) (st STAMPS (* 4 REF-DROP) (words-0 NDATA))
    (st STAMPS (* 4 REF-GLOBAL) (words-0 NGLOBALS))))

(defn read-names :none []
  (let [nf NCODE met (seen-new nf) ng (- NGLOBALS NGI) keys (words-0 (* 2 ng)) dmet (seen-new NDATA) gmet (seen-new ng)]
    (set! LABEL (words-0 nf)) (set! FSYM (words-0 (* 3 nf))) (set! DSYM (words-0 NDATA)) (set! GSYM (words-0 ng))
    (read-names-file)
    (for [i 0 nf]
      (let [l (word-at LABEL i) p (* 4 i)]
        (when l
          (set! l (repeated met l \~))
          (st (+ LABEL p) 0 l))
        (text-open)
        (if l (do (e "F_") (put-mangled (+ l 4) (ld l))) (e "U_" (putu (+ NFI i))))
        (st (+ FSYM p) 0 (text-close))))
    (for [i 0 NDATA]
      (let [d (data-at i)]
        (sha-start) (sha-add (ld d D_AT) (ld d D_LEN))
        (text-open) (e "D_" (sha-hex16))
        (st (+ DSYM (* 4 i)) 0 (repeated dmet (text-close) \_))))
    (for [i 0 nf] (name-globals-in i keys))
    (for [i 0 ng]
      (let [k (+ keys (* 8 i))]
        (when (and (ld k) (not (ld k 4))) (st (+ GSYM (* 4 i)) 0 (repeated gmet (ld k) \_)))))))

;; ── the files ─────────────────────────────────────────────────────────────────────────────────────────────────

(const BUCKET 16)                        ;; a namespace has one file below twice this many functions, else 2^n files

(defn namespace-of "what stands before the label's first /" [i]
  (let [l (word-at LABEL i) n 0]
    (when (= l 0) (return "(unnamed)"))
    (while (and (< n (ld l)) (not= (ld8 (+ l n) 4) \/)) (inc! n))
    (if (or (= n 0) (= n (ld l))) "(no-ns)" (text-of (+ l 4) n))))

(defn bucket-hash [i]
  (let [l (word-at LABEL i)]
    (when (= l 0) (text-open) (e "#" (putu (+ NFI i))) (set! l (text-close)))
    (wrap (fnv64 (+ l 4) (ld l)))))

(global TAKEN 0)                         ;; vecs, by kind: what the file being written refers to

(defn take :none [kind i] (when-not (stamped? kind i) (vpush (word-at TAKEN kind) i)))

(defn sorted-by "the vec x, sorted by the texts of names" [x names] (set! SORTKEY names) (sort (ld x V_AT) (vlen x) BY-KEY-TEXT) x)
(defn taken-by [kind names] (sorted-by (word-at TAKEN kind) names))

(defn take-entry "an entry's names, and what its C refers to; is a door part of it?" [w]
  (let [i (shr w 3) how (bit-and w 3) b (body-of (if (= how F-OPEN) (+ i NCODE) i))]
    (if (= how F-OPEN) (take REF-OPEN i) (take REF-CALL (+ i NFI)))
    (for [r (ld b B_REFS) (ld b B_REFS-END)] (let [x (vat REFS r)] (take (bit-and x 7) (shr x 3))))
    (when (< how F-KEPT) (return 0))
    (take REF-OPEN i) (take REF-KEPT i)
    (when (>= MIRROR NGI) (when (word-at GSYM (- MIRROR NGI)) (take REF-GLOBAL (- MIRROR NGI))))
    1))

(defn put-bundle-top :none "the head, and the declarations of what the n entries at list refer to" [list n]
  (inc! STAMP)
  (for [k 0 REF-KINDS] (st (word-at TAKEN k) V_N 0))
  (let [imports (vec-new 16) protos (vec-new 64) doors 0 x 0]
    (for [j 0 n] (when (take-entry (word-at list j)) (set! doors 1)))
    ;; the functions: the imports apart, in their order, and what is defined here by its symbol, each form a prototype
    (let [calls (word-at TAKEN REF-CALL) opens (word-at TAKEN REF-OPEN) kept (word-at TAKEN REF-KEPT)]
      (for [j 0 (vlen calls)] (let [f (vat calls j)] (if (< f NFI) (vpush imports f) (vpush protos (- f NFI)))))
      (for [j 0 (vlen opens)] (vpush protos (+ (vat opens j) NCODE)))
      (for [j 0 (vlen kept)] (vpush protos (+ (vat kept j) (* 2 NCODE)))))
    (let [ix (word-at TAKEN REF-IX)] (for [j 0 (vlen ix)] (let [p (+ (ld ix V_AT) (* 4 j))] (st p 0 (- (ld p) NFI)))))
    (sort (ld imports V_AT) (vlen imports) BY-NUMBER)
    (put-head " --names")
    (e "\n\n")
    (for [j 0 (vlen imports)] (put-import-macro (vat imports j)))
    (set! x (taken-by REF-GLOBAL GSYM))
    (for [j 0 (vlen x)] (e "extern VS_HIDDEN const uint32_t " (puts (word-at GSYM (vat x j))) ";\n"))
    (set! x (taken-by REF-IX FSYM))
    (for [j 0 (vlen x)] (e "extern VS_HIDDEN const uint32_t IX" (puts (word-at FSYM (vat x j))) ";\n"))
    (set! x (taken-by REF-DROP DSYM))
    (for [j 0 (vlen x)] (e "extern VS_HIDDEN const uint32_t N" (puts (word-at DSYM (vat x j))) ";\n"))
    (set! x (taken-by REF-DATA DSYM))
    (for [j 0 (vlen x)] (e "extern VS_HIDDEN const uint8_t " (puts (word-at DSYM (vat x j))) "[];\n"))
    (set! x (sorted-by protos FSYM))
    (for [j 0 (vlen x)] (let [p (vat x j)] (e "VS_HIDDEN " (put-decl (+ NFI (rem p NCODE)) \l (div p NCODE)) ";\n")))
    (when doors
      (e "static inline int32_t ks_flag(vs_inst *I) { int32_t v; memcpy(&v, I->mem + " (putu FLAG) ", 4); return v; }\n"
         "#define VS_OPEN(I) __builtin_expect(!(ks_flag(I) | gget_i(" (put-gslot MIRROR) ")), 1)\n"))
    (e "\n")))

(defn put-named-top :none "the main file's: every prototype, and the constants the bodies name their indexes by" []
  (let [ixs (words-0 NCODE)]
    (put-head " --names")
    (e "\n\n")
    (for [i 0 NCODE] (e "VS_HIDDEN " (put-decl (+ NFI i) \l F-PLAIN) ";\n"))
    (for [g 0 (- NGLOBALS NGI)]
      (when (word-at GSYM g) (e "VS_HIDDEN const uint32_t " (puts (word-at GSYM g)) " = " (putu g) "u;\n")))
    (for [r 0 (vlen REFS)]
      (let [w (vat REFS r)] (when (= (bit-and w 7) REF-IX) (st (+ ixs (* 4 (- (shr w 3) NFI))) 0 1))))
    (for [i 0 NCODE]
      (when (word-at ixs i) (e "VS_HIDDEN const uint32_t IX" (puts (word-at FSYM i)) " = " (putu i) "u;\n")))))

;; ── the open versions ─────────────────────────────────────────────────────────────────────────────────────────

;; The kernel tests the keystream's flag at every load and store of a block (ks.vs: a header word, or the global that
;; mirrors it), three instructions each time. The flag is written only by what turns the keystream on or off, so a function
;; that can reach none of that, runs no code it does not name (no indirect call, no import) and never waits on another
;; thread runs whole under the flag it was entered with. Such a function gets a second version, X_o, with every test folded
;; to "off", and X_o calls its callees' open versions, so a call tree tests the flag once. A long X is then the door, a
;; choice between X_o and X_k, its own body; one of OPEN-SMALL lines or fewer stays as it is: the C compiler inlines it
;; whole, and a door there cost more than it saved. MEASURED: docs/receipts/2026-12-24-perf-rows
(const OPEN-SMALL 60)
(global SPACES 0)                        ;; by function of the code: its namespace, a text
(global KERNEL 0)                        ;; is that the kernel's: the unnamed functions, and the program's exported rows?
(global CALLERS-AT 0) (global CALLERS 0)     ;; by function of the code: where its callers begin in the second, all functions'

(defn read-spaces :none []
  (set! SPACES (words-0 NCODE)) (set! KERNEL (words-0 NCODE))
  (for [i 0 NCODE]
    (let [s (namespace-of i)]
      (st (+ SPACES (* 4 i)) 0 s)
      (st (+ KERNEL (* 4 i)) 0 (or (= 0 (text-cmp s "(unnamed)")) (= 0 (text-cmp s "program")))))))

(defn callee "the function of the code that reference w calls, in its plain form; -1: it is none" [w]
  (if (and (= (bit-and w 7) REF-CALL) (>= (shr w 3) NFI)) (- (shr w 3) NFI) -1))

(defn read-callers :none []
  (let [at (words-0 (+ NCODE 2)) n 0]    ;; two words on, so that filling moves each start to where it belongs
    (for [r 0 (vlen REFS)]
      (let [f (callee (vat REFS r))] (when (not= f -1) (let [p (+ at (* 4 (+ f 2)))] (st p 0 (inc (ld p)))) (inc! n))))
    (for [i 0 NCODE] (let [p (+ at (* 4 (inc i)))] (st p 0 (+ (ld p) (ld (- p 4))))))
    (set! CALLERS (alloc (* 4 n)))
    (for [i 0 NCODE]
      (for [r (ld (body-of i) B_REFS) (ld (body-of i) B_REFS-END)]
        (let [f (callee (vat REFS r))]
          (when (not= f -1)
            (let [p (+ at (* 4 (inc f)))] (st (+ CALLERS (* 4 (ld p))) 0 i) (st p 0 (inc (ld p))))))))
    (set! CALLERS-AT at)))

(defn opens? "may function i of the code have an open version?" [i]
  (let [b (body-of i)] (and (word-at KERNEL i) (not (or (ld b B_LEAVES) (ld b B_BIG))))))

(defn spread :none "what holds of the functions in queue, to their callers: they leave, or (how 1) they open when they may" [queue how]
  (let [at 0]
    (while (< at (vlen queue))
      (let [f (vat queue at)]
        (for [c (word-at CALLERS-AT f) (word-at CALLERS-AT (inc f))]
          (let [i (word-at CALLERS c) p (if how (+ OPENS (* 4 i)) (+ (body-of i) B_LEAVES))]
            (when (and (= 0 (ld p)) (or (= how 0) (opens? i))) (st p 0 1) (vpush queue i)))))
      (inc! at))))

(defn symbol-of :none "function i's symbol in a form, into FSYM" [i form]
  (text-open) (e (puts (word-at FSYM i)) (puts (word-at TAILS form)))
  (st (+ FSYM (* 4 (+ i (* form NCODE)))) 0 (text-close)))

(defn open-versions :none []
  (read-spaces)
  (when (= MIRROR -1) (return))
  (read-callers)
  (let [queue (vec-new 256)]
    (for [i 0 NCODE] (when (ld (body-of i) B_LEAVES) (vpush queue i)))
    (spread queue 0)
    (set! OPENS (words-0 NCODE))
    (st queue V_N 0)
    (for [i 0 NCODE] (when (and (ld (body-of i) B_READS) (opens? i)) (st (+ OPENS (* 4 i)) 0 1) (vpush queue i)))
    (spread queue 1)
    (set! MEASURING 1)
    (for [i 0 NCODE]
      (when (open-of i)
        (symbol-of i F-OPEN) (symbol-of i F-KEPT)
        (when (> (ld (body-of i) B_LINES) OPEN-SMALL) (st (+ OPENS (* 4 i)) 0 2))
        (measure-body i F-OPEN)))
    (set! MEASURING 0)))

;; ── the small helpers, copied ─────────────────────────────────────────────────────────────────────────────────

;; Every definition stands in its own bucket's file, so the C compiler could never inline one file's helper into another's
;; caller, and the kernel is built from helpers of a few instructions. A kernel file therefore also carries the small
;; functions its own call, COPY-DEPTH calls deep, as GNU inline definitions (VS_COPY): the compiler may inline one, and where
;; it does not the call goes to the one definition in its own file, so no function exists twice. Never copied: a function
;; with a try_table (its setjmp cannot be inlined) and one over COPY-LINES lines. Of a function that is a door, the door and
;; its open version are copied; its own body stays a call. A PROGRAM'S OWN FILE, compiled on its user's machine, copies the
;; smallest of the kernel's functions alone, of TINY-LINES lines at most: the calls the compiler puts round every
;; expression. MEASURED: docs/receipts/2026-12-24-perf-rows, 2026-12-25-read-gaps
(const COPY-DEPTH 3) (const TINY-LINES 32) (const TINY-DEPTH 2)
(global COPIES 0)                        ;; a vec: the forms the file being planned copies (a function's index, NCODE on: open)
(global OWNERS 0) (global COPIED 0)      ;; by function, by form: the last file it stood in, that copied it
(global PLANNED 0)                       ;; how many files are planned

(defn copy-in :none "form x, into the file's copies when it is one to copy" [x most]
  (let [i (rem x NCODE) b (body-of x) p (+ COPIED (* 4 x))]
    (when (or (ld b B_TRIES) (= (word-at OWNERS i) PLANNED)
              (> (ld b B_LINES) most) (and (= most TINY-LINES) (not (word-at KERNEL i))))
      (return))
    (when (not= (ld p) PLANNED) (st p 0 PLANNED) (vpush COPIES x))
    (when (and (= x i) (= (open-of i) 2)) (copy-in (+ i NCODE) most))))

(defn copy-callees :none "what form x calls" [x most]
  (when (and (< x NCODE) (= (open-of x) 2)) (return))    ;; its door stands for it; its own body runs with the flag on
  (let [b (body-of x)]
    (for [r (ld b B_REFS) (ld b B_REFS-END)]
      (let [w (vat REFS r)]
        (if (= (bit-and w 7) REF-OPEN)
          (copy-in (+ (shr w 3) NCODE) most)
          (let [f (callee w)] (when (not= f -1) (copy-in f most))))))))

(defn plan-copies :none "for the file of the n functions at own, into COPIES, sorted" [own n]
  (let [kernel (word-at KERNEL (word-at own 0)) most (if kernel COPY-LINES TINY-LINES) from 0 to 0]
    (for [j 0 n]
      (let [i (word-at own j)]
        (copy-callees i most)
        (when (open-of i) (copy-callees (+ i NCODE) most))))
    (for [d 1 (if kernel COPY-DEPTH TINY-DEPTH)]
      (set! from to) (set! to (vlen COPIES))
      (for [j from to] (copy-callees (vat COPIES j) most)))
    (drop (sorted-by COPIES FSYM))))

(defn plan-bundle :none "a file for the n functions at own, in the order of their symbols: its copies, then they" [entries own n giant a middle k b]
  (let [first (vlen entries)]
    (inc! PLANNED)
    (st COPIES V_N 0)
    (set! SORTKEY FSYM)
    (sort own n BY-KEY-TEXT)
    (for [j 0 n] (st (+ OWNERS (* 4 (word-at own j))) 0 PLANNED))
    (when-not giant (plan-copies own n))
    (for [j 0 (vlen COPIES)]
      (let [x (vat COPIES j) i (rem x NCODE) how (cond (not= x i) F-OPEN (= (open-of i) 2) W-DOOR :else F-PLAIN)]
        (vpush entries (bit-or (shl i 3) (bit-or W-COPY how)))))
    (for [j 0 n]
      (let [i (word-at own j) w (shl i 3) open (open-of i)]
        (when open (vpush entries (bit-or w F-OPEN)))
        (vpush entries (bit-or w (if (= open 2) F-KEPT F-PLAIN)))
        (when (= open 2) (vpush entries (bit-or w W-DOOR)))))
    (file a middle k b TOP-BUNDLE 0 first (vlen entries))))

(defn plan-named :none []
  (let [sorted (alloc (* 4 NCODE)) own (alloc (* 4 NCODE)) entries (vec-new 1024) n 0 giants (vec-new 4) i 0]
    (set! TAKEN (alloc (* 4 REF-KINDS)))
    (for [k 0 REF-KINDS] (st (+ TAKEN (* 4 k)) 0 (vec-new 64)))
    (set! COPIES (vec-new 256)) (set! OWNERS (words-0 NCODE)) (set! COPIED (words-0 (* 2 NCODE))) (set! PLANNED 0)
    (file ".c" 0 -1 "" TOP-NAMED 1 0 0)
    (for [i 0 NCODE] (if (ld (body-of i) B_BIG) (vpush giants i) (do (st (+ sorted (* 4 n)) 0 i) (inc! n))))
    (set! SORTKEY SPACES)
    (sort sorted n BY-KEY-TEXT)
    ;; a namespace's functions stand together now, in their order: over its buckets, by the hash of their labels
    (while (< i n)
      (let [j i space (word-at SPACES (word-at sorted i)) nb 1]
        (while (and (< j n) (= 0 (text-cmp space (word-at SPACES (word-at sorted j))))) (inc! j))
        (while (<= (* nb (* 2 BUCKET)) (- j i)) (set! nb (* nb 2)))
        (text-open) (e ".n.") (put-mangled (+ space 4) (ld space)) (e ".")
        (let [middle (text-close)]
          (for [k 0 nb]
            (let [m 0]
              (for [x i j]
                (let [f (word-at sorted x)]
                  (when (= k (bit-and (bucket-hash f) (dec nb))) (st (+ own (* 4 m)) 0 f) (inc! m))))
              (when m (plan-bundle entries own m 0 "" middle k ".c")))))
        (set! i j)))
    (set! SORTKEY FSYM)
    (sort (ld giants V_AT) (vlen giants) BY-KEY-TEXT)
    (for [k 0 (vlen giants)] (plan-bundle entries (+ (ld giants V_AT) (* 4 k)) 1 1 ".big" 0 k ".c"))
    (set! ORDER (ld entries V_AT))))
