;; reader.vs — Plan #26 port destination of src/vs/reader.js.
;;
;; STRATUM (CLAUDE.md §13 — name the stratum): this is the
;; LANGUAGE-IMPL reader, src/vs/reader.{js,vs}, the file the main
;; compile pipeline drives. It is NOT src/vs/kernel/wasm/reader.vs
;; (the kernel-layer reader module). They share a base name and
;; nothing else.
;;
;; The phase-by-phase plan + per-fn strategy live in
;; src/vs/port-reader-inventory.md.
;;
;; ─── Phase status ────────────────────────────────────────────
;;
;; Phase A–F — ✅ flag axis + dispatch spine + headline entries +
;;            explicit-leg parity (the "route to JS" arc).
;; S8 (vs-in-vs reader lane) — ✅ THIS FILE. The headline entries
;;            (read-string / read-string-all) are DE-DELEGATED: they
;;            no longer bounce wholesale to the JS reader (those
;;            delegation bridges are now RETIRED). Instead they
;;            build a Reader (host primitive) and drive `vs-read-form`,
;;            the .vs port of the recursive-descent dispatch. The
;;            char DISPATCH and the form RECURSION live HERE, in .vs;
;;            only the irreducible substrate stays a host primitive:
;;            the low-level char I/O (P30: cursor-peek / cursor-advance
;;            / skipWhitespace / cursor-loc / cursor-at-end? — core
;;            vocab, no longer interop methods on the Reader), the
;;            leaf token scanners (.readNumber / .readKeyword /
;;            .readSymbol / .readChar / .readString / .readRegex —
;;            no readForm recursion, so S8-safe like ir.vs's leaf
;;            constructors), and node construction (__vs-makeList /
;;            __vs-sym / …). This mirrors ir.vs exactly: dispatch +
;;            recursion in .vs, construction + leaves as host
;;            primitives. READER-DELETE step 1 (2026-07-03): the
;;            `:else` no longer bridges to a JS arm — the only
;;            reachable chars there are unmatched closers, and their
;;            "Unexpected character" throw is ported into the .vs
;;            dispatch itself. All three JS-delegation bridges are
;;            RETIRED (.vs-retired-surfaces).
;;
;; ─── Why the smoke fn is the seam proof ──────────────────────
;;
;; `(defn smoke-reader [] 42)` is the minimal proof that the three
;; moving parts in reader.js are wired: (1) maybeWireVsReaderImpl()
;; compiles this file, (2) the harvester registers each vs.reader/…
;; defn into _vsReaderImplDispatch, (3) _routeToVsReader pins the
;; re-entrancy guard. The parity test calls it through
;; _vsReaderImplDispatch.smoke_reader() and asserts 42. If this fn
;; ever gets harder to call, fix the seam — don't add complexity here.

(ns vs.reader)

;; ── Phase C cover-commit smoke ───────────────────────────────
(defn smoke-reader [] 42)

;; ── Headline read entries — DE-DELEGATED to the .vs read spine ──
;; (S8). read-string builds a Reader and reads ONE form through the
;; .vs dispatch; read-string-all clears reader meta (inside
;; make-reader-all) and loops the .vs dispatch over every form.
;; Neither bounces to the wholesale JS reader anymore — under the S8
;; arm-off, a wholesale bounce (or an unported char case) THROWS.

(defn read-string [input opts]
  (vs-read-form (make-reader input opts)))

(defn read-string-all [input opts]
  (vs-read-all (make-reader-all input opts)))

;; ── The read spine (S8 port of the Reader recursive descent) ────
;;
;; P1 (dispatch pack, this lane): the form accumulator is the core-vocab
;; ACCUMULATOR PAIR `reader-accum-new` / `reader-accum-push` (threading:
;; push RETURNS the accumulator; APPEND — forward read order, no reverse
;; at the consume boundary). Leg-appropriate reps behind one vocabulary:
;;   • JS leg (runtime_host CORE_IMPLS → vec_accum_native): the proven B2
;;     registry — scalar/offset elements ride the kernel transient vec,
;;     the first non-encodable push (keyword object, mixed-rep ._type
;;     sub-form array, tagged float, regex) demotes the entry to a JS
;;     array IN PLACE, preserving element identity + ._meta. (A raw core
;;     vector cannot hold the mixed corpus: knc toVal eveToKnc-rebuilds
;;     ._type arrays, losing identity/meta.)
;;   • wasm legs (jit_wasm.vs w5-emit-call arms, uni/wic frames): native
;;     kernel-vec accumulation — k.vc (vec_create) / k.vj (vec_conj_off),
;;     the ALWAYS-present imports at funcidx 17/18. Elements ride RAW
;;     (slab value offsets or io handles); the loop never leaves the
;;     slab. The consume boundary (jit_host ures seam for __vs-makeList/
;;     makeVector/makeSet/makeMap/toJsForm) materializes the vec through
;;     the io's handle-aware fv — value-identical to what the retired
;;     per-cons u.f2 crossings produced.
;; The former cons-list accumulator (Revised-P1) is retired from this
;; file; itemsArray keeps its seq branch for the stale-artifact
;; self-hosted regeneration flow (the OLD committed reader parsing THIS
;; source still returns cons accumulators).
;;
;; The #?@ splice is inlined at both accumulation loops (vs-read-all /
;; vs-read-until): a forward walk of the spliced form's elements through
;; the same push — the polymorphic form accessors (__vs-formCount /
;; __vs-formNth) handle a slab FORM offset OR a JS ._type array. The
;; former vs-conj-splice member (prepend + itemsArray global-reverse
;; pairing) is deleted with the cons rep.

;; vs-read-all — the readStringAll top-level loop. Reads forms until
;; EOF; drops #_ discards (SKIP); splices #?@ markers. Mirrors
;; reader.js _readStringAllImpl's while-loop.
(defn vs-read-all [reader]
  (loop [forms (reader-accum-new)]
    (let [form (vs-read-form reader)]
      (cond
        (eof-sentinel? form)    forms
        (skip-sentinel? form)   (recur forms)
        (splice-marker? form)
        (recur (let [inner (splice-unwrap form)]
                 (loop [i 0 acc forms]
                   (if (< i (__vs-formCount inner))
                     (recur (+ i 1) (reader-accum-push acc (__vs-formNth inner i)))
                     acc))))
        :else                (recur (reader-accum-push forms form))))))

;; vs-read-form — the central char dispatch (reader.js readForm). Skip
;; whitespace, bail at EOF, capture the start loc, dispatch on the
;; next char, then attach source-position meta (parity with readForm).
;; Collections + reader macros recurse through vs-read-form ITSELF (in
;; .vs); leaf atoms call the irreducible Reader token scanners via
;; interop; an unmatched closer throws the reader error IN .vs (the
;; former per-form JS-arm fallback is retired — see the :else note).
;; W1 keystone: the dispatch is BYTE-WISE — cursor-peek-byte returns a raw i32
;; code unit (-1 at EOF; native r.pb on the wasm legs, charCodeAt/byte on the
;; JS leg) and the sigil compares are int-literal compares (native i32.eq — no
;; per-char host `=`, no per-peek 1-char STRING alloc). The number/symbol
;; predicates are INLINE byte tests (a raw byte must never cross a sibling-call
;; boundary — member params/results are offsets). The error branch keeps the
;; legacy STRING peek for its message (cold).
(defn vs-read-form [reader]
  (vs-skip-whitespace reader)
  (if (cursor-at-end? reader)
    (eof-sentinel)
    (let [start (cursor-loc reader)
          b     (cursor-peek-byte reader)
          form  (cond
                  (= b 40)  (vs-read-list reader)          ;; (
                  (= b 91)  (vs-read-vector reader)        ;; [
                  (= b 123) (vs-read-map reader)           ;; {
                  (= b 34)  (vs-read-string-token reader)  ;; "
                  (= b 58)  (vs-read-keyword reader)       ;; :
                  (= b 92)  (vs-read-char reader)          ;; backslash
                  (= b 35)  (vs-read-dispatch reader)      ;; #
                  (= b 39)  (vs-read-quote reader)         ;; '
                  (= b 96)  (vs-read-syntax-quote reader)  ;; `
                  (= b 126) (vs-read-unquote reader)       ;; ~
                  (= b 64)  (vs-read-deref reader)         ;; @
                  (= b 94)  (vs-read-meta reader)          ;; ^
                  ;; number start (vs-starts-number inlined): a digit, or +/-
                  ;; followed by a digit (peek 1 past EOF = -1, never a digit).
                  (or (and (>= b 48) (<= b 57))
                      (and (or (= b 43) (= b 45))
                           (let [b1 (cursor-peek-byte reader 1)]
                             (and (>= b1 48) (<= b1 57)))))
                  (vs-read-number reader)
                  ;; symbol start (vs-is-sym-start inlined): any non-terminator
                  ;; (b ≥ 0 — EOF is handled by the atEnd guard above).
                  (not (or (= b 32) (= b 9) (= b 13) (= b 10) (= b 44)
                           (= b 41) (= b 93) (= b 125) (= b 59) (= b 34)))
                  (vs-read-symbol reader)
                  ;; READER-DELETE step 1 (2026-07-03): only unmatched closers
                  ;; ) ] } reach here; the JS arm threw "Unexpected character"
                  ;; — ported byte-identically. The per-form JS delegation
                  ;; bridge is RETIRED (.vs-retired-surfaces).
                  :else (reader-error! reader
                          (str "Unexpected character: '" (cursor-peek reader 0) "'")))]
      (attach-loc reader form start))))

;; ── Collections — readUntil drives the recursion in .vs ─────────
;;
;; vs-read-until is the workhorse: skip ws, throw at EOF, stop at the
;; closer, else read a form (recursing through vs-read-form) and
;; collect it (dropping EOF/SKIP, splicing #?@). The accumulator is the
;; P1 reader-accum (kernel vec on the wasm legs, B2 registry on the JS
;; leg) threaded through recur; makeList/Vector/Map/Set consume its
;; materialized elements in read order (push appends).
;; W1: the closer test is a NATIVE byte compare — the closer's code unit is
;; hoisted ONCE per collection (one .charCodeAt interop), and the per-item test
;; lowers to i32 ops: `(= 0 (- peek-byte cb))` rides the int-literal `=` arm
;; (the peek is raw i32; cb a host-boxed int the arith walk unboxes; EOF -1
;; never equals a closer byte, and the at-end guard precedes it anyway).
(defn vs-read-until [reader closer]
  (let [cb (.charCodeAt closer 0)]
    (loop [items (reader-accum-new)]
      (do
        (vs-skip-whitespace reader)
        (cond
          (cursor-at-end? reader)            (eof-error! reader closer)
          (= 0 (- (cursor-peek-byte reader) cb))  (do (cursor-advance-byte reader) items)
          :else
          (let [form (vs-read-form reader)]
            (cond
              (eof-sentinel? form)    (recur items)
              (skip-sentinel? form)   (recur items)
              (splice-marker? form)
              (recur (let [inner (splice-unwrap form)]
                       (loop [i 0 acc items]
                         (if (< i (__vs-formCount inner))
                           (recur (+ i 1) (reader-accum-push acc (__vs-formNth inner i)))
                           acc))))
              :else                (recur (reader-accum-push items form)))))))))

(defn vs-read-list [reader]
  (cursor-advance-byte reader)
  (__vs-makeList (vs-read-until reader ")")))

(defn vs-read-vector [reader]
  (cursor-advance-byte reader)
  (__vs-makeVector (vs-read-until reader "]")))

(defn vs-read-map [reader]
  (cursor-advance-byte reader)
  (__vs-makeMap reader (vs-read-until reader "}")))

;; ── Dispatch (#…) — the reader-macro hub (reader.js readDispatch) ─
;; Recursive sub-forms (#{set}, #(anon-fn), #'var, #_discard, #?cond,
;; #^meta, #!shebang, #tag) recurse through the .vs spine; the leaf
;; cases (#"regex", ##symbolic) call irreducible host primitives.
(defn vs-read-dispatch [reader]
  (cursor-advance-byte reader)
  (if (cursor-at-end? reader)
    (eof-error-after-hash! reader)
    (let [b (cursor-peek-byte reader)]
      (cond
        (= b 123) (do (cursor-advance-byte reader) (__vs-makeSet (vs-read-until reader "}")))  ;; {
        (= b 40)  (vs-read-anon-fn reader)                                                     ;; (
        (= b 39)  (do (cursor-advance-byte reader) (__vs-varQuote (vs-read-form reader)))      ;; '
        (= b 95)  (vs-read-discard reader)                                                     ;; _
        (= b 63)  (vs-read-reader-conditional reader)                                          ;; ?
        (= b 34)  (vs-read-regex reader)                                                       ;; "
        (= b 35)  (vs-read-symbolic reader)                                                    ;; #
        (= b 94)  (do (cursor-advance-byte reader) (vs-read-meta reader))                      ;; ^
        (= b 33)  (vs-read-shebang reader)                                                     ;; !
        :else     (vs-read-tagged reader)))))

;; #_form — read and discard forms until a non-SKIP one is consumed,
;; then return SKIP (the parent loop skips without terminating).
(defn vs-read-discard [reader]
  (cursor-advance-byte reader)
  (loop [dropped (vs-read-form reader)]
    (if (skip-sentinel? dropped)
      (recur (vs-read-form reader))
      (skip-sentinel))))

;; #!shebang — skip to end of line, then read the next form.
(defn vs-read-shebang [reader]
  (vs-skip-to-eol reader)
  (vs-read-form reader))

;; #tag form — read the tag token, read the form (recurse), then apply
;; the tag (custom reader / #inst / #uuid / #js / tagged-literal). The
;; form RECURSION is in .vs; tag application is a leaf host primitive.
(defn vs-read-tagged [reader]
  (let [tag (vs-read-token reader)]
    (vs-apply-tag reader tag (vs-read-form reader))))

;; #(…) anonymous fn — ported below (vs-read-anon-fn in the S8
;; dispatch-leaf helpers section): findMaxArg + replacePercent +
;; (fn [%1 …] body) synthesis all in .vs.

;; #?(…) / #?@(…) reader conditional — consume ?, the optional @, the
;; (; read the pairs (recurse via vs-read-until); finish (feature
;; select in :allow mode, else the :preserve reader-conditional form).
(defn vs-read-reader-conditional [reader]
  (cursor-advance-byte reader)
  (let [splicing (vs-cond-read-splice reader)]
    (do
      (vs-skip-whitespace reader)
      (vs-cond-require-paren reader)
      (vs-cond-result reader (vs-read-until reader ")") splicing))))

;; Quote family — each consumes its sigil then wraps the next form.
(defn vs-read-quote [reader]
  (cursor-advance-byte reader)
  (__vs-wrapSym "quote" (vs-read-form reader)))

(defn vs-read-syntax-quote [reader]
  (cursor-advance-byte reader)
  (__vs-wrapSym "syntax-quote" (vs-read-form reader)))

(defn vs-read-unquote [reader]
  (cursor-advance-byte reader)
  (if (= (cursor-peek-byte reader) 64)
    (do (cursor-advance-byte reader) (__vs-wrapSym "unquote-splicing" (vs-read-form reader)))
    (__vs-wrapSym "unquote" (vs-read-form reader))))

;; @x → (deref x) ; @@x → (js-await (deref x)) (explicit async deref).
(defn vs-read-deref [reader]
  (cursor-advance-byte reader)
  (if (= (cursor-peek-byte reader) 64)
    (do (cursor-advance-byte reader) (__vs-wrapDerefAwait (vs-read-form reader)))
    (__vs-wrapSym "deref" (vs-read-form reader))))

;; ^meta form — read the meta (map / :kw→{:kw true} / tag→{:tag t}),
;; read the target form, attach (symbol side-table / collection meta /
;; scalar passthrough). Both reads recurse through the .vs spine; the
;; meta-shape construction + the attach are leaf host primitives.
(defn vs-read-meta [reader]
  (cursor-advance-byte reader)
  (vs-skip-whitespace reader)
  (let [b    (cursor-peek-byte reader)
        meta (cond
               (= b 123) (vs-read-form reader)
               (= b 58)  (meta-kw-true (vs-read-form reader))
               :else     (meta-tag (vs-read-form reader)))
        form (vs-read-form reader)]
    (__vs-attachMeta form meta)))

;; ══════════════════════════════════════════════════════════════════
;; S8 LEAF SCANNERS — the recursive descent's token readers, ported
;; from reader.js's Reader methods. The SCANNING (which chars to
;; consume, format detection, the token loop) lives HERE in .vs; only
;; the irreducible substrate stays a host primitive: cursor I/O
;; (.peek / .advance / .loc / .atEnd — raw char access), the OUTPUT-rep
;; constructors (__vs-sym / __vs-keyword / __vs-makeList / __vs-tagFloat
;; / regex-literal / inst-literal), the numeric conversions (parseInt /
;; parseFloat / BigInt / fromCharCode / ratio), and the error ctor.
;; This mirrors ir.vs: the logic in .vs, construction + conversion as
;; bridges. With the JS parsing arm armed off, these carry every leaf.
;; ══════════════════════════════════════════════════════════════════

;; char-class lookup tables (referenced by the predicates below).
(def vs-digit-chars "0123456789")
(def vs-hex-chars   "0123456789abcdefABCDEF")
;; space tab CR LF comma ) ] } ; "  — the token terminators (reader.js
;; isTerminator). The ; inside the literal is a string char, not a
;; comment (the reader is between the quotes).
(def vs-terminator-chars " \t\r\n,)]};\"")

;; ── Char-class predicates (reader.js isDigit/isHexDigit/isRadixDigit/
;; isTerminator). nil (peek past EOF) matches reader.js's coercion: a
;; null char reads as a digit/hex/terminator (ch >= '0' etc. coerce to
;; 0; null is a terminator). isRadixDigit is only reached with a real
;; char (the scan loop guards atEnd) so it needs no nil case.
(defn vs-is-digit [ch]
  (if (nil? ch) true (.includes vs-digit-chars ch)))

(defn vs-is-hex-digit [ch]
  (if (nil? ch) true (.includes vs-hex-chars ch)))

(defn vs-is-terminator [ch]
  (or (nil? ch) (.includes vs-terminator-chars ch)))

(defn vs-is-radix-digit [ch radix]
  (let [c (.charCodeAt (.toLowerCase ch) 0)]
    (if (<= radix 10)
      (and (>= c 48) (< c (+ 48 radix)))
      (or (and (>= c 48) (<= c 57))
          (and (>= c 97) (< c (+ 97 (- radix 10))))))))

;; readForm's number/symbol dispatch guards (reader.js __vs-startsNumber
;; / __vs-isSymStart, inlined from the readForm switch default).
(defn vs-starts-number [reader ch]
  (if (or (= ch "+") (= ch "-"))
    (let [n (cursor-peek reader 1)]
      (and (not (nil? n)) (vs-is-digit n)))
    (vs-is-digit ch)))

(defn vs-is-sym-start [ch]
  (and (not (nil? ch)) (not (vs-is-terminator ch))))

;; ── Whitespace + comments (reader.js skipWhitespace) ────────────────
(defn vs-skip-whitespace [reader]
  (loop []
    (let [b (cursor-peek-byte reader)]
      (cond
        (or (= b 32) (= b 9) (= b 13) (= b 10) (= b 44))
        (do (cursor-advance-byte reader) (recur))
        (= b 59)                                     ;; ; comment → skip to EOL/EOF
        (do
          (loop []
            (let [c (cursor-peek-byte reader)]
              (if (or (< c 0) (= c 10))
                nil
                (do (cursor-advance-byte reader) (recur)))))
          (recur))
        :else nil))))

;; ── Token scan (reader.js readToken): consume to the next terminator.
(defn vs-read-token [reader]
  (let [start (cursor-pos reader)]
    (loop []
      (let [b (cursor-peek-byte reader)]
        (if (or (< b 0) (= b 32) (= b 9) (= b 13) (= b 10) (= b 44)
                (= b 41) (= b 93) (= b 125) (= b 59) (= b 34))
          nil                                        ;; EOF or terminator
          (do (cursor-advance-byte reader) (recur)))))
    (if (= (cursor-pos reader) start)
      (reader-error! reader (str "Unexpected character: '" (cursor-peek reader 0) "'"))
      (cursor-slice reader start (cursor-pos reader)))))

;; ── Numbers (reader.js readNumber) — scan in .vs, convert via bridges.
(defn vs-scan-digits [reader]
  (let [start (cursor-pos reader)]
    (loop []
      (let [b (cursor-peek-byte reader)]
        (if (and (>= b 48) (<= b 57))
          (do (cursor-advance-byte reader) (recur))
          nil)))
    (cursor-slice reader start (cursor-pos reader))))

(defn vs-scan-hexdigits [reader]
  (let [start (cursor-pos reader)]
    (loop []
      (let [b (cursor-peek-byte reader)]
        (if (or (and (>= b 48) (<= b 57))
                (and (>= b 97) (<= b 102))
                (and (>= b 65) (<= b 70)))
          (do (cursor-advance-byte reader) (recur))
          nil)))
    (cursor-slice reader start (cursor-pos reader))))

(defn vs-scan-radix-digits [reader radix]
  (let [start (cursor-pos reader)]
    (loop []
      ;; digit value d without a lowercase intermediate: every cond branch is
      ;; ARITHMETIC on the byte (f64 in BOTH the local-decl walk and the emit
      ;; walk — a bare byte as an if-VALUE would type i32 under the cursor env
      ;; but host in the decl walk, the P49 local-valtype divergence class).
      (let [b0 (cursor-peek-byte reader)
            d  (cond (and (>= b0 48) (<= b0 57))  (- b0 48)    ;; '0'-'9' → 0-9
                     (and (>= b0 97) (<= b0 122)) (- b0 87)    ;; 'a'-'z' → 10-35
                     (and (>= b0 65) (<= b0 90))  (- b0 55)    ;; 'A'-'Z' → 10-35
                     :else 999)]                               ;; EOF/invalid
        (if (< d radix)
          (do (cursor-advance-byte reader) (recur))
          nil)))
    (cursor-slice reader start (cursor-pos reader))))

;; decimal / exponent / ratio / N-bigint / M-bigdecimal / plain tail.
(defn vs-number-finish [reader s0 is-float0]
  (let [has-dec (and (= (cursor-peek-byte reader) 46)          ;; .
                     (let [b1 (cursor-peek-byte reader 1)]
                       (or (< b1 0) (and (>= b1 48) (<= b1 57)))))   ;; nil→digit (JS coercion parity)
        s1      (if has-dec
                  (str (str s0 (cursor-advance reader)) (vs-scan-digits reader))
                  s0)
        has-exp (let [eb (cursor-peek-byte reader)] (or (= eb 101) (= eb 69)))  ;; e E
        s2      (if has-exp
                  (let [se  (str s1 (cursor-advance reader))
                        se2 (let [sb (cursor-peek-byte reader)]
                              (if (or (= sb 43) (= sb 45))     ;; + -
                                (str se (cursor-advance reader))
                                se))]
                    (str se2 (vs-scan-digits reader)))
                  s1)
        is-float (or is-float0 has-dec has-exp)]
    (cond
      (= (cursor-peek-byte reader) 47)                          ;; /
      (let [sr  (str s2 (cursor-advance reader))
            sr2 (str sr (vs-scan-digits reader))]
        (ratio-literal sr2))
      (= (cursor-peek-byte reader) 78)                          ;; N
      (do (cursor-advance-byte reader) (bigint-literal s2))
      (= (cursor-peek-byte reader) 77)                          ;; M
      (do (cursor-advance-byte reader) (bigdec s2))
      :else
      (let [num (vs-parse-float s2)]
        (if (__vs-isNaN num)
          (reader-error! reader (str "Invalid number: \"" s2 "\""))
          (if is-float (tagFloat num) num))))))

;; P4: pure-.vs parseInt(s, radix) over a PRE-VALIDATED, non-empty digit
;; string (call sites strip sign / 0x and pre-scan valid digits, so there is
;; no whitespace/sign/prefix/stop-at-invalid handling to do — verified at
;; every listed consumer). f64-seeded accumulator (0.0) so core */+ stay on
;; the f64 rung and >2^53 precision matches parseInt (not bignum auto-promote).
;; Mirrors vs-is-radix-digit's `.charCodeAt (.toLowerCase …)` idiom.
(defn vs-parse-radix [s radix]
  (let [ls (.toLowerCase s)]
    (loop [i 0 acc 0.0]
      (if (< i (.-length ls))
        (let [c (.charCodeAt ls i)
              d (cond (and (>= c 48) (<= c 57))  (- c 48)         ;; '0'-'9'
                      (and (>= c 97) (<= c 122)) (+ (- c 97) 10)  ;; 'a'-'z'
                      :else 999)]                                  ;; invalid (unreachable)
          (if (< d radix) (recur (+ i 1) (+ (* acc radix) d)) acc))
        acc))))

;; P4: pure-.vs parseFloat(s) — the strtod FAST PATH, correctly-rounded for
;; the in-class domain (≤15 significant digits, |decimal-exp| ≤ 22). Parse the
;; mantissa as an EXACT f64 integer (<2^53) and apply 10^exp by ONE exact op:
;; multiply (exp≥0) or divide (exp<0) — 10^k is f64-exact for k≤22, so the
;; single op is correctly rounded == parseFloat. Out-of-class literals keep
;; __vs_parseFloat (see status; census: none in the reader/numeric corpus).
;; 10^|totexp| computed inline by repeated ×10 (each 10^i, i≤22, f64-exact).
(defn vs-parse-float [s]
  (let [n (.-length s)]
    (loop [i 0 neg false mant 0.0 dexp 0 dot false eneg false eval 0 ine false]
      (if (< i n)
        (let [c (.charCodeAt s i)]
          (cond
            (and (= c 45) (= i 0)) (recur (+ i 1) true mant dexp dot eneg eval ine)   ;; '-' mantissa
            (and (= c 45) ine)     (recur (+ i 1) neg mant dexp dot true eval ine)    ;; '-' exponent
            (= c 43)               (recur (+ i 1) neg mant dexp dot eneg eval ine)    ;; '+' (lead or post-e)
            (or (= c 101) (= c 69)) (recur (+ i 1) neg mant dexp dot eneg eval true)  ;; 'e' / 'E'
            (= c 46)               (recur (+ i 1) neg mant dexp true eneg eval ine)   ;; '.'
            (and (>= c 48) (<= c 57))
            (if ine
              (recur (+ i 1) neg mant dexp dot eneg (+ (* eval 10) (- c 48)) ine)     ;; exponent digit
              (recur (+ i 1) neg (+ (* mant 10) (- c 48)) (if dot (- dexp 1) dexp) dot eneg eval ine)) ;; mantissa digit
            :else (recur (+ i 1) neg mant dexp dot eneg eval ine)))
        (let [totexp (+ dexp (if eneg (* -1 eval) eval))
              base   (if neg (* -1.0 mant) mant)
              ae     (if (>= totexp 0) totexp (* -1 totexp))
              p10    (loop [j 0 acc 1.0] (if (< j ae) (recur (+ j 1) (* acc 10)) acc))]
          (if (>= totexp 0) (* base p10) (/ base p10)))))))

;; P4 C2: pure-.vs byte scans replacing the __vs_allDigits (/^\d+$/) and
;; __vs_isHex4 (/^[0-9a-fA-F]{4}/, prefix-anchored) bridges. String-arg
;; .charCodeAt loops (vs-parse-radix precedent). all-digits? = nonempty AND
;; every char '0'-'9'; hex4? = length>=4 AND first FOUR chars hex (prefix
;; match; false at EOF/short — matches the JS regex on a <4-char slice).
(defn vs-all-digits? [s]
  (let [n (.-length s)]
    (if (= n 0)
      false
      (loop [i 0]
        (if (< i n)
          (let [c (.charCodeAt s i)]
            (if (and (>= c 48) (<= c 57)) (recur (+ i 1)) false))
          true)))))

(defn vs-hex4? [s]
  (if (< (.-length s) 4)
    false
    (loop [i 0]
      (if (< i 4)
        (let [c (.charCodeAt s i)]
          (if (or (and (>= c 48) (<= c 57))
                  (and (>= c 65) (<= c 70))
                  (and (>= c 97) (<= c 102)))
            (recur (+ i 1))
            false))
        true))))

;; NrDIGITS radix notation (reader.js readNumber radix branch).
(defn vs-read-number-radix [reader s-int]
  (let [neg       (.startsWith s-int "-")
        radix-str (if neg (.slice s-int 1) s-int)]
    (if (vs-all-digits? radix-str)
      (let [radix (vs-parse-radix radix-str 10)]
        (cursor-advance-byte reader)
        (let [digits (vs-scan-radix-digits reader radix)
              val    (vs-parse-radix digits radix)]
          (if neg (* -1 val) val)))
      (vs-number-finish reader s-int false))))

(defn vs-read-number [reader]
  (let [b0     (cursor-peek-byte reader)
        s-sign (if (or (= b0 43) (= b0 45))                     ;; + -
                 (cursor-advance reader)
                 "")
        zero?  (= (cursor-peek-byte reader) 48)                 ;; 0 (peek hit ⇒ not at end)
        s-zero (if zero? (str s-sign (cursor-advance reader)) s-sign)
        xb     (cursor-peek-byte reader)
        hex?   (and zero? (or (= xb 120) (= xb 88)))]           ;; x X
    (if hex?
      ;; P4: strip the 0x prefix + sign to a BARE hex-digit string (like the
      ;; radix path splits sign from digits) so vs-parse-radix parses a
      ;; pre-validated digit run. parseInt("0xFF",16)==255, parseInt("-0xFF",16)
      ;; ==-255 → vs-parse-radix("ff",16) then apply the sign.
      (do
        (cursor-advance-byte reader)               ;; consume the x/X
        (let [val (vs-parse-radix (vs-scan-hexdigits reader) 16)]
          (if (= s-sign "-") (* -1 val) val)))
      (let [s-int (str s-zero (vs-scan-digits reader))]
        (let [rb (cursor-peek-byte reader)]
          (cond
            (or (= rb 114) (= rb 82))                           ;; r R → radix
            (vs-read-number-radix reader s-int)
            ;; a float / ratio / bigint / bigdecimal continuation follows — hand
            ;; off to the general finisher (it scans '.'/'e', '/', trailing N/M).
            (or (= rb 46) (= rb 101) (= rb 69)                  ;; . e E
                (= rb 47) (= rb 78) (= rb 77))                  ;; / N M
            (vs-number-finish reader s-int false)
            ;; WALL-1 (P4/RB3 number rung): a PLAIN decimal integer — no float /
            ;; ratio / bigint continuation follows. Parse it HERE, in
            ;; vs-read-number's frame — the SAME frame the 0x-hex path above
            ;; returns from, which boxes an INT block on the vs1 wasm leg. Routing
            ;; the integer through vs-number-finish instead read it back _isFloat
            ;; (that member's return is float-normalized — its cond is number /
            ;; float-dominated); produced here it reads as an INT, exactly as
            ;; 0xFF / 2r1010 already do. s-int is (optional sign + decimal
            ;; digits); the JS leg is unchanged (vs-parse-radix "42" == 42).
            :else
            (let [neg    (.startsWith s-int "-")
                  signed (or neg (.startsWith s-int "+"))
                  digits (if signed (.slice s-int 1) s-int)
                  val    (vs-parse-radix digits 10)]
              (if neg (* -1 val) val))))))))

;; ── Strings (reader.js readString) — escapes incl. \uXXXX ───────────
(defn vs-read-unicode-escape [reader]
  (let [start (cursor-pos reader)]
    (vs-advance-n reader 4)
    (char (vs-parse-radix (cursor-slice reader start (cursor-pos reader)) 16))))

(defn vs-read-string-token [reader]
  (cursor-advance-byte reader)                     ;; consume the opening \"
  (loop [acc "" seg (cursor-pos reader)]
    (let [b (cursor-advance-byte reader)]
      (cond
        (< b 0)  (reader-error! reader "Unterminated string")
        (= b 34)                                   ;; closing " → flush the last segment
        (if (= seg (- (cursor-pos reader) 1))
          acc
          (str acc (cursor-slice reader seg (- (cursor-pos reader) 1))))
        (= b 92)                                   ;; backslash → flush, decode the escape
        (let [pre (if (= seg (- (cursor-pos reader) 1))
                    acc
                    (str acc (cursor-slice reader seg (- (cursor-pos reader) 1))))
              esc (cursor-advance-byte reader)]
          (cond
            (= esc 110) (recur (str pre "\n") (cursor-pos reader))
            (= esc 116) (recur (str pre "\t") (cursor-pos reader))
            (= esc 114) (recur (str pre "\r") (cursor-pos reader))
            (= esc 92)  (recur (str pre "\\") (cursor-pos reader))
            (= esc 34)  (recur (str pre "\"") (cursor-pos reader))
            (= esc 98)  (recur (str pre "\b") (cursor-pos reader))
            (= esc 102) (recur (str pre "\f") (cursor-pos reader))
            (= esc 117) (recur (str pre (vs-read-unicode-escape reader)) (cursor-pos reader))
            (< esc 0)   (reader-error! reader "Unterminated string")
            :else       (recur (str pre (char esc)) (cursor-pos reader))))
        :else (recur acc seg)))))

;; #"…" reads to the own-props carrier {_type:'regex', source, flags} (P5,
;; the keyword-rep precedent) — core vocab regex-literal (runtime_host.js
;; CORE_IMPLS). Consumers read .source/.flags; the emitter reconstructs a
;; host RegExp at compile time (jit j1LitRegex), the pike/JS matchers at
;; run time (re-find/_reSrc).
(defn vs-read-regex [reader]
  (regex-literal (vs-read-string-token reader)))

;; ── Keywords (reader.js readKeyword), incl. ::auto-resolved ─────────
(defn vs-read-keyword [reader]
  (cursor-advance-byte reader)
  (if (= (cursor-peek-byte reader) 58)             ;; :: auto-resolved
    (do
      (cursor-advance-byte reader)
      (let [token (vs-read-token reader)
            slash (.indexOf token "/")]
        (if (>= slash 0)
          (let [alias    (.substring token 0 slash)
                nm       (.substring token (+ slash 1))
                resolved (auto-resolve reader alias)]
            (__vs-keyword nm (or resolved alias)))
          (let [current (auto-resolve-current reader)]
            (__vs-keyword token (or current nil))))))
    (let [token (vs-read-token reader)
          slash (.indexOf token "/")]
      (if (>= slash 0)
        (__vs-keyword (.substring token (+ slash 1)) (.substring token 0 slash))
        (__vs-keyword token nil)))))

;; ── Symbols (reader.js readSymbol) — nil/true/false/Inf/NaN, ns/name.
(defn vs-read-symbol [reader]
  (let [token (vs-read-token reader)]
    (cond
      (= token "nil")   nil
      (= token "true")  true
      (= token "false") false
      (or (= token "Infinity") (= token "##Inf"))   (float-infinity)
      (or (= token "-Infinity") (= token "##-Inf")) (float-neg-infinity)
      (or (= token "##NaN") (= token "NaN"))        (float-nan)
      :else
      (let [slash (.indexOf token "/")]
        (if (and (>= slash 0) (> slash 0) (< slash (- (.-length token) 1)))
          (__vs-sym (.substring token (+ slash 1)) (.substring token 0 slash))
          (__vs-sym token nil))))))

;; ── Characters (reader.js readChar) — named / \uXXXX / single ───────
(defn vs-advance-n [reader n]
  (loop [i 0]
    (if (< i n)
      (do (cursor-advance-byte reader) (recur (+ i 1)))
      nil)))

;; W1: startsWith-at-cursor via peek-bytes + a terminator/EOF check after —
;; no .-input/.-pos interop (the slab cursor carries no JS input string).
(defn vs-named-char-match? [reader name]
  (let [n (.-length name)]
    (if (loop [i 0]
          (if (< i n)
            (if (= (cursor-peek-byte reader i) (.charCodeAt name i))
              (recur (+ i 1))
              false)
            true))
      (let [a (cursor-peek-byte reader n)]
        (or (< a 0)                                ;; EOF after the name
            (= a 32) (= a 9) (= a 13) (= a 10) (= a 44)
            (= a 41) (= a 93) (= a 125) (= a 59) (= a 34)))
      false)))

(defn vs-named-char [reader name]
  (if (vs-named-char-match? reader name)
    (do (vs-advance-n reader (.-length name)) true)
    false))

(defn vs-unicode-char? [reader]
  (and (= (cursor-peek-byte reader) 117)           ;; u (a hit ⇒ not at end)
       (>= (cursor-peek-byte reader 4) 0)          ;; 4 more chars exist (pos+5 ≤ len)
       (vs-hex4? (cursor-slice reader (+ (cursor-pos reader) 1) (+ (cursor-pos reader) 5)))))

(defn vs-read-char-unicode [reader]
  (cursor-advance-byte reader)                     ;; consume the u
  (vs-read-unicode-escape reader))

(defn vs-read-char [reader]
  (cursor-advance-byte reader)
  (if (cursor-at-end? reader)
    (reader-error! reader "Unexpected EOF after \\")
    (cond
      (vs-named-char reader "newline")   "\n"
      (vs-named-char reader "return")    "\r"
      (vs-named-char reader "space")     " "
      (vs-named-char reader "tab")       "\t"
      (vs-named-char reader "backspace") "\b"
      (vs-named-char reader "formfeed")  "\f"
      (vs-unicode-char? reader)          (vs-read-char-unicode reader)
      :else                              (cursor-advance reader))))

;; ══════════════════════════════════════════════════════════════════
;; S8 DISPATCH-LEAF HELPERS — the reader-macro tails ported from
;; reader.js (findMaxArg / replacePercent / readAnonFn synthesis, the
;; ##symbolic branch, tagged-literal application). Same discipline:
;; the LOGIC in .vs, construction + rep-mutation + opts access via
;; substrate bridges.
;; ══════════════════════════════════════════════════════════════════

;; #(…) anonymous fn (reader.js findMaxArg / replacePercent / readAnonFn).
;; vs-find-max-arg walks the body for the highest %N; vs-read-anon-fn
;; synthesizes the [%1 … %max] param vector inline and ALIASES bare `%`.
;;
;; BARE-% BY ALIAS, NOT BY MUTATION (2026-08-30, measured). The old shape
;; rewrote the body IN PLACE — `vs-replace-percent` + the `__vs-aset` array
;; primitive. That silently stopped working once this file's members were
;; baked into vs1: the write crosses the wasm boundary, and core_host.vs
;; `-v1-enc` marshals a `_type`-BRANDED array (every reader form) BY VALUE
;; via `-v1-build-form`, so wasm mutated a fresh slab COPY and the caller's
;; form was never written. Every `#(… % …)` in the tree therefore read as
;; `(fn [%1] (… % …))` with `%` UNBOUND — a silent wrong answer at 135
;; sites in 40 .vs files ((#(+ % 1) 10) => NaN). Sibling vs-find-max-arg
;; only READS, which is why %2 kept working and the param vectors were
;; always right.
;;
;; The fix carries no write across the seam at all: detect bare `%` with a
;; READ-only walk (the proven `.reduce` shape find-max-arg already uses) and
;; emit `(fn [%1 …] (let [% %1] body))`. `%` and `%1` both bind arg 1, which
;; IS Clojure's contract for the two spellings, so a body that mixes them
;; stays correct. Nothing is marshalled, nothing is mutated, and the body
;; form is passed through untouched — no rebuild, so list/vector/map/set
;; brands and nested sub-form offsets are preserved by construction.
;; Retires this file's ONLY `__vs-aset` call site, which grounds `aset` out
;; of the reader's hostless import surface (F1-T3 `u.f3` remaining 2 -> 1).
(defn vs-find-max-arg [form]
  (cond
    (__vs-isSym form)
    (let [xn (__vs-symName form)]
      (cond
        (or (= xn "%") (= xn "%1")) 1
        (= xn "%&") 0
        (.startsWith xn "%")
        (let [n (vs-parse-radix (.substring xn 1) 10)]
          (if (__vs-isNaN n) 0 n))
        :else 0))
    (__vs-isArray form)
    (.reduce form (fn [m item] (__vs-max m (vs-find-max-arg item))) 0)
    :else 0))

;; Read-only: does this form mention bare `%` anywhere? An explicit indexed
;; walk over the reader's own form accessors (__vs-formCount / __vs-formNth, the
;; rep-polymorphic reads every other reader walk uses), short-circuiting on the
;; first hit — value-identical to the `.reduce` any-of it replaces.
;;   WHY NOT `.reduce` WITH A LAMBDA (2026-09-10, the bake-#3 landing): once the
;; value-fn recognizer counted interop-arg closures (jit_wasm.vs
;; w5-valuefn-scan), this body framed ALONE and became a compiled member — and
;; its `.reduce` is a GENERIC interop method call (only the non-capturing
;; uni-reduce-kind shape rides the u.r1 fold arm; this lambda captures the
;; recursion), i.e. an h.c2 host call that the hostless artifact bakes as a trap.
;; The reader then trapped on every `#(…)` literal at read time (measured:
;; `(println (#(+ %1 1) 41))` → 42 on the 09-02 pair, wasmtime rc 134 on the
;; bake-#3 pair; F1-T3 saw `reduce` drift into h.c2's REMAINING set). Before
;; that the member was NON-framable and the reader reached it BY NAME through
;; u.f1, which F1's WAT twin served hostless. A native loop needs neither.
(defn vs-has-bare-percent? [form]
  (cond
    (__vs-isSym form) (= (__vs-symName form) "%")
    (__vs-isArray form)
    (let [n (__vs-formCount form)]
      (loop [i 0]
        (if (< i n)
          (if (vs-has-bare-percent? (__vs-formNth form i)) true (recur (inc i)))
          false)))
    :else false))

(defn vs-read-anon-fn [reader]
  ;; B0 FORMS SEAM-DECODE: when VS_SLAB_FORMS is on, (vs-read-list reader) mints a
  ;; slab FORM block (a bare int offset) for the body. The re-readers below —
  ;; vs-find-max-arg and vs-has-bare-percent? (both __vs-isArray + .reduce) —
  ;; do RAW form access an offset breaks (SILENT maxArg=0 + an undetected bare
  ;; %). Decode ONCE here (identity for a JS array ⇒ flag-off inert); the final
  ;; __vs-makeList re-encodes to a slab form. Both walks are READ-only now, so
  ;; nothing depends on a write surviving the marshal (the header records the
  ;; measured failure that dependence caused).
  ;; The [%1 … %max] param vector is built inline via the P1 reader-accum
  ;; (push appends; consumed in read order).
  (let [body    (__vs-toJsForm (vs-read-list reader))
        max-arg (vs-find-max-arg body)
        args    (__vs-makeVector
                  (if (= max-arg 0)
                    (reader-accum-push (reader-accum-new) (__vs-sym "%1" nil))
                    (loop [i 1 arr (reader-accum-new)]
                      (if (<= i max-arg)
                        (recur (+ i 1) (reader-accum-push arr (__vs-sym (str "%" i) nil)))
                        arr))))
        ;; bare `%` → wrap the body in `(let [% %1] …)` rather than rewriting
        ;; it in place (see the header): both spellings bind arg 1, and the
        ;; body form itself is passed through untouched.
        body2   (if (vs-has-bare-percent? body)
                  (__vs-makeList
                    (reader-accum-push
                      (reader-accum-push
                        (reader-accum-push (reader-accum-new) (__vs-sym "let" nil))
                        (__vs-makeVector
                          (reader-accum-push
                            (reader-accum-push (reader-accum-new) (__vs-sym "%" nil))
                            (__vs-sym "%1" nil))))
                      body))
                  body)]
    ;; forward push chain → (fn args body).
    (__vs-makeList
      (reader-accum-push
        (reader-accum-push
          (reader-accum-push (reader-accum-new) (__vs-sym "fn" nil))
          args)
        body2))))

;; ## symbolic values (reader.js readDispatch '#' case).
(defn vs-read-symbolic [reader]
  (cursor-advance-byte reader)
  (let [token (vs-read-token reader)]
    (cond
      (= token "Inf")  (float-infinity)
      (= token "-Inf") (float-neg-infinity)
      (= token "NaN")  (float-nan)
      :else (reader-error! reader (str "Unknown symbolic value: ##" token)))))

;; ── #inst (P5) — pure-.vs RFC-3339-subset parse → {_type:'inst', ms} ──
;; Grammar: YYYY-MM-DD(THH:MM(:SS(.f+)?)?(Z|[+-]HH:MM)?)? — absent offset
;; is UTC. Replaces the retired __vs-mkDate (new Date) bridge; the carrier
;; rides core vocab inst-literal (runtime_host.js CORE_IMPLS, the regex-literal
;; twin). The parse is INLINED in vs-apply-tag's #inst arm (below) rather than a
;; standalone member so it costs no extra boot-artifact member (ratchet-lean),
;; and produces i32-safe (days, tod-ms) so vs-apply-tag still frames into
;; reader.wasm — inst-literal does the f64 epoch multiply (days*86400000 + tod).
;; Off-grammar (incl. out-of-range month/day/hh/mm/ss) is a reader error
;; (Clojure's #inst posture; the old bridge silently produced an Invalid Date).
;; Helpers are letfn-local:
;;   udv  floor(m/b) for m>=0, b>0 — restoring binary division over i32,
;;        whose ops lower INLINE on the wasm leg (no host name at all).
;;   dv   floor division for b>0, any sign of a — udv under a sign fold.
;;   dg?  digit-run predicate over s[from,to).
;;   days Hinnant days-from-civil; year pre-shifted +800 (multiple of 400) so
;;        era-division truncates for every 4-digit year; the shift's 2*146097
;;        days fold into the constant 1011662 (= 719468 + 2*146097). i32-safe.
;;   fend end index of the .fff digit run.  err  reader-error for off-grammar.

;; #tag application (reader.js readDispatch default / custom readers /
;; #inst / #uuid / #js / tagged-literal). The dispatch is .vs; inst parse /
;; makeList / keyword construction + the ::js meta-mark are substrate.

;; U49 (2026-09-21): vs-apply-tag's #inst helpers, hoisted verbatim from its `letfn` (the corpus's one letfn; the control-region
;; typed walk has no IRLetfn arm). `form` / `reader` are explicit params where the local closed over them; bodies,
;; arithmetic and call order are unchanged.
(defn- vs--inst-udv [m b]                      ;; floor(m/b): m >= 0 < 2^31, b > 0
                (loop [i 30 r 0 q 0]
                  (if (< i 0)
                    q
                    (let [r2 (+ (bit-shift-left r 1) (bit-and (bit-shift-right m i) 1))]
                      (if (>= r2 b)
                        (recur (- i 1) (- r2 b) (+ (bit-shift-left q 1) 1))
                        (recur (- i 1) r2 (bit-shift-left q 1)))))))
(defn- vs--inst-dv [a b] (let [t (vs--inst-udv (if (< a 0) (- 0 a) a) b)
                              q (if (< a 0) (- 0 t) t)]
                          (if (< (- a (* q b)) 0) (- q 1) q)))
(defn- vs--inst-dg? [form from to] (vs-all-digits? (.substring form from to)))
(defn- vs--inst-days [year month day]
                (let [y   (+ (if (<= month 2) (- year 1) year) 800)
                      era (vs--inst-dv y 400)
                      yoe (- y (* era 400))
                      mp  (if (> month 2) (- month 3) (+ month 9))
                      doy (+ (vs--inst-dv (+ (* 153 mp) 2) 5) (- day 1))
                      doe (+ (- (+ (* yoe 365) (vs--inst-dv yoe 4)) (vs--inst-dv yoe 100)) doy)]
                  (- (+ (* era 146097) doe) 1011662)))
(defn- vs--inst-fend [form i] (loop [j i] (if (and (< j (.-length form)) (vs--inst-dg? form j (+ j 1))) (recur (+ j 1)) j)))
(defn- vs--inst-err [reader form] (reader-error! reader (str "Invalid #inst: " form)))
(defn vs-apply-tag [reader tag form]
  (let [custom (tag-reader reader tag)]
    (cond
      custom         (custom form)
      (= tag "inst")
      ;; Act 1 closing batch (2026-09-12): floor division without `mod` (a u.f2 host leg on
      ;; the pair; this was the census's one reader.vs site) — trunc, stepped down when the
      ;; remainder is negative (b > 0 throughout).
      ;; Wave 9 lane R9 (2026-09-13): floor division with ZERO host interop.
      ;; The 2026-09-12 form traded a `mod` host leg for a Math.trunc interop
      ;; call — but that is ARITHMETIC wearing a host API, which rule 16 arm
      ;; (a) makes native `.vs` work, not a boundary; it was also this file's
      ;; LAST interop site, so reader.vs is now interop-free. `udv` is
      ;; restoring binary division over i32, and every operator it uses
      ;; (bit-shift-left / bit-shift-right / bit-and / + - < >=) lowers
      ;; INLINE on the wasm leg (jit_wasm `w5-bitwise?` -> vs.jit.wasm-builder
      ;; i32-shl / i32-shr-s / i32-and, :3683-3813), so the #inst arm now
      ;; reaches NO host NAME at all — where the Math.trunc call needed the
      ;; u.f1 `mtrunc` arm (p23-bake-boot.mjs's GROUND table) just to stay
      ;; hostless. Domain: every live call site passes a >= 0 (y in
      ;; [799,10799]; yoe in [0,399]; 153*mp+2 in [2,1685]) and b > 0, so the
      ;; 31-bit loop is exact; the sign fold plus the kept negative-remainder
      ;; step-down leave `dv` TOTAL and value-identical to the body it
      ;; replaces (proved by exhaustive execution — see the commit's Gate).
      (if (not (__vs-isString form))
          (vs--inst-err reader form)
          (let [n (.-length form)]
            (if (or (< n 10)
                    (not (vs--inst-dg? form 0 4)) (not (= (.charAt form 4) "-"))
                    (not (vs--inst-dg? form 5 7)) (not (= (.charAt form 7) "-"))
                    (not (vs--inst-dg? form 8 10)))
              (vs--inst-err reader form)
              (let [year  (vs-parse-radix (.substring form 0 4) 10)
                    month (vs-parse-radix (.substring form 5 7) 10)
                    day   (vs-parse-radix (.substring form 8 10) 10)
                    dnum  (vs--inst-days year month day)]
                (if (or (< month 1) (> month 12) (< day 1) (> day 31))
                  (vs--inst-err reader form)
                  (if (= n 10)
                    (inst-literal dnum 0)
                    (if (or (< n 16)
                            (not (= (.charAt form 10) "T"))
                            (not (vs--inst-dg? form 11 13)) (not (= (.charAt form 13) ":"))
                            (not (vs--inst-dg? form 14 16)))
                      (vs--inst-err reader form)
                      (let [hh     (vs-parse-radix (.substring form 11 13) 10)
                            mm     (vs-parse-radix (.substring form 14 16) 10)
                            has-ss (and (> n 16) (= (.charAt form 16) ":"))
                            ss-ok  (and has-ss (>= n 19) (vs--inst-dg? form 17 19))
                            ss     (if ss-ok (vs-parse-radix (.substring form 17 19) 10) 0)
                            p0     (if has-ss 19 16)]
                        (if (or (and has-ss (not ss-ok)) (> hh 23) (> mm 59) (> ss 59))
                          (vs--inst-err reader form)
                          (let [has-frac (and has-ss (> n p0) (= (.charAt form p0) "."))
                                fe       (if has-frac (vs--inst-fend form (+ p0 1)) p0)
                                fdigits  (if has-frac (.substring form (+ p0 1) fe) "")
                                p1       fe]
                            (if (and has-frac (= fdigits ""))
                              (vs--inst-err reader form)
                              (let [fff (if has-frac (vs-parse-radix (.substring (str fdigits "00") 0 3) 10) 0)
                                    zc  (if (< p1 n) (.charAt form p1) "")
                                    tod (+ (* hh 3600000) (* mm 60000) (* ss 1000) fff)]
                                (cond
                                  (= p1 n)                        (inst-literal dnum tod)
                                  (and (= zc "Z") (= (+ p1 1) n)) (inst-literal dnum tod)
                                  (and (or (= zc "+") (= zc "-"))
                                       (= (+ p1 6) n)
                                       (vs--inst-dg? form (+ p1 1) (+ p1 3)) (= (.charAt form (+ p1 3)) ":")
                                       (vs--inst-dg? form (+ p1 4) (+ p1 6)))
                                  (inst-literal dnum
                                    (- tod
                                       (* (if (= zc "-") -1 1)
                                          (+ (* (vs-parse-radix (.substring form (+ p1 1) (+ p1 3)) 10) 3600000)
                                             (* (vs-parse-radix (.substring form (+ p1 4) (+ p1 6)) 10) 60000)))))
                                  :else (vs--inst-err reader form))))))))))))))
      (= tag "uuid")
      (if (__vs-isString form)
        ;; forward push chain → (uuid form).
        (__vs-makeList (reader-accum-push
                         (reader-accum-push (reader-accum-new) (__vs-sym "uuid" nil))
                         form))
        form)
      (= tag "js") (__vs-markJs form)
      :else
      ;; forward push chain → (tagged-literal :tag form).
      (__vs-makeList
        (reader-accum-push
          (reader-accum-push
            (reader-accum-push (reader-accum-new) (__vs-sym "tagged-literal" nil))
            (__vs-keyword tag nil))
          form)))))

;; #!shebang — skip to end of line (reader.js readDispatch '!' case).
(defn vs-skip-to-eol [reader]
  (loop []
    (let [b (cursor-peek-byte reader)]
      (if (or (< b 0) (= b 10))
        nil
        (do (cursor-advance-byte reader) (recur))))))

;; #?(…) / #?@(…) reader conditional (reader.js readReaderConditional).
;; The @ splice probe, the ( guard, and the feature-select / :preserve
;; finish are all .vs now; construction + opts/feature access ride
;; substrate bridges; the splice marker is core vocab (splice-wrap /
;; splice-marker? / splice-unwrap — P31, runtime.vs slab wrapper).
(defn vs-cond-read-splice [reader]
  (if (= (cursor-peek-byte reader) 64)             ;; @
    (do (cursor-advance-byte reader) true)
    false))

(defn vs-cond-require-paren [reader]
  (if (not (= (cursor-peek-byte reader) 40))       ;; (
    (reader-error! reader "Reader conditional must be a list")
    (cursor-advance-byte reader)))

(defn vs-cond-select [reader pairs splicing i]
  (if (< i (.-length pairs))
    (let [feature (__vs-agetSlab pairs i)
          form    (__vs-agetSlab pairs (+ i 1))]
      (if (and (__vs-isKeyword feature)
               (or (feature-has? reader (.-name feature))
                   (= (.-name feature) "default")))
        (if splicing (splice-wrap form) form)
        (vs-cond-select reader pairs splicing (+ i 2))))
    (skip-sentinel)))

(defn vs-cond-result [reader pairs splicing]
  ;; B2/B0 SEAM-DECODE (READER-DELETE step 4 fix): vs-read-until returns a
  ;; vec-accum HANDLE (a bare negative int) when the B2 producers are on —
  ;; the raw (.-length pairs) / __vs-agetSlab / odd-len interop below
  ;; misread it silently (length=nil ⇒ every branch select fell through to
  ;; SKIP). Decode to elements first — the vs-read-anon-fn precedent
  ;; (__vs-toJsForm resolves accum handles AND slab FORM offsets; identity
  ;; for a plain JS array, so gate-off is byte-inert). Exposed when
  ;; reader_test retargeted from the deleted JS arm to this leg.
  (let [pairs (__vs-toJsForm pairs)]
    (if (odd-len pairs)
      (reader-error! reader "Reader conditional must have even number of forms")
      (if (= (.-readCond reader) "allow")
        (vs-cond-select reader pairs splicing 0)
        ;; forward push chain → (reader-conditional [pairs…] splicing).
        (__vs-makeList
          (reader-accum-push
            (reader-accum-push
              (reader-accum-push (reader-accum-new) (__vs-sym "reader-conditional" nil))
              (__vs-makeVector pairs))
            splicing))))))

;; ── Phase D — pure-helper port-shape contract. Declared +
;; dispatch-wired (callable through the table, parity-testable),
;; NOT routed from the public JS exports. ────────────────────────

;; P32 (kw/sym rep migration, stage-1 constructor family): the dead
;; `sym`/`keyword` object-ctor shims (wrapping __vs-symJs/__vs-keywordJs)
;; are DELETED. They were parity-test scaffold ("NOT routed from the
;; public JS exports"), never reached from any reader entry (0 calls by
;; execution census) — the live symbol ctor is __vs-sym (marker string =
;; slab STRING_LEAF, already the target rep) and the live keyword ctor is
;; __vs-keyword (slab KEYWORD block). Bridges banked out of the ratchet.
;; RETIRED (LEG B rebuild-free, reader-wasm-dispatch-refactor lane): the
;; dead Phase-D shims sym-name / sym-ns / print-form / is-list / is-vector
;; / is-map / is-set / is-sym / is-keyword / is-tagged-float — parity-test
;; scaffold, "NOT routed from the public JS exports", 0 callers by census
;; (verified: zero `(shim …)` call sites in reader.vs; zero
;; `$ns["vs.reader/<shim>"]` / dispatch.<shim> invocations across src+test;
;; the one runtime_sym_name test hits the kernel export, not the shim).
;; Their sole use was wrapping the __vs-*Js host bridges, which are DELETED
;; with them (ratchet banked). Opts normalization is the JS export
;; normalizeOpts (reader_host.js), consumed by ReaderBase directly; the
;; dead `defn normalize-opts` wrapper (sole __vs-normalizeOptsJs caller,
;; 0 .vs call sites, unreachable from the two entryNames) is DELETED (P2).

;; ══ Z2 — fetched-209 leaf ports (same-name-defn conversion) ══════════════
;; P24–26 host-collapse lane, package Z2; recipe + scope derivation in the lane
;; doc's "Z2 RESCOPED OWNED SET" subsection. The kebab name STAYS and becomes a
;; pure `.vs` defn here, so the analyzer resolves it to a local def instead of
;; emitting a host call. ADDITIVE: the reader_host.js mirrors are untouched and
;; staleness stays 405/0; the mirror deletions + same-commit line-ratchet
;; re-bank are the regen-day patch.
;;
;; Of Z2's 13 `vs.reader` names only these two are LEAVES. The other eleven are
;; held, each for a reason read off its own JS body:
;;   makeList / makeVector / agetSlab — NOT reader_host.js at all; they are
;;     form_runtime.js `installFormBridges` registrations (:278) whose bodies
;;     branch on `isSlabForm` / accum-handle resolution.
;;   makeMap (reader_host.js:374) — takes the READER as its first argument and
;;     raises through `reader.error`, over an `itemsArray`-normalised list; the
;;     internal `makeMap(items)` it delegates to is a module import with a
;;     different arity, so the bridge is not a forward.
;;   makeSet (:373) / sym (:380) / toJsForm (:432) — module imports.
;;   attachMeta (:399) — walks a map form pairwise through isSym/isKeyword/
;;     symName and calls `withReaderSymMeta`; four module imports.
;;   varQuote (:395) — STILL HELD, now with a MEASURED reason (see the B0/B2
;;     census note below): its internal `makeList` always brands a JS array,
;;     while the in-cluster `__vs-makeList` spelling routes to the flag-aware
;;     `produceList`, which mints a SLAB FORM OFFSET whenever B0 is active and
;;     the items are encodable. Structurally equal, representationally NOT —
;;     and B0-active is the live compile-pipeline posture.
;;   metaKwTrue (:397) / metaTag (:398) — RESOLVED by the B0/B2 census; ported
;;     below. (Retained above for the record: they build a form by calling the
;;     INTERNAL `makeMap(items)` over a plain JS array, and the in-cluster
;;     spelling is the reader-accum push chain — the vs-cond-result precedent
;;     at :963-967 — a DIFFERENT construction path. The census settled it.)

;; ══ B0/B2 PRODUCER-FLAG REP-EQUALITY CENSUS (Z2 remainder, executed) ══════
;; Method: call-recording over the live reader runtime registrations, plus an
;; alternative-path recomputation of the in-cluster accum-push spelling on the
;; SAME recorded arguments, across the full B0 x B2 flag matrix. Working-tree
;; harness only, never committed. Corpus: 13 sources covering every batch-C
;; construction path (#'var, ^:kw, ^tag, ^{...}, #{}, {}, '(), [], nested,
;; and a non-encodable regex child). 44 recorded calls per posture, 0 corpus
;; errors. Positive controls: PC1 recorder non-empty; PC2 comparator proven to
;; detect both value and _type differences; PC5 negative control (a
;; deliberately wrong ported body) DETECTED.
;;
;; THE RESULT that unblocks two names: there is NO flag-aware MAP producer.
;; `installFormBridges` overrides only makeList/makeVector; `__vs-makeMap`
;; normalises through `itemsArray` and delegates to the same internal
;; `makeMap`, so a map form is a plain `_type:'map'` JS array in ALL FOUR
;; postures. Measured, per posture (B0/B2 = 0/0, 1/0, 0/1, 1/1):
;;   metaKwTrue  REP-EQUAL · REP-EQUAL · REP-EQUAL · REP-EQUAL
;;   metaTag     REP-EQUAL · REP-EQUAL · REP-EQUAL · REP-EQUAL
;;   varQuote    REP-EQUAL · REP-DIFF  · REP-EQUAL · REP-DIFF
;; varQuote's REP-DIFF is exactly `js-array:list` vs `slab-form-offset`, and
;; it tracks B0 alone (B2 is not the discriminator). B0 defaults ON, so the
;; divergence is in the LIVE posture — varQuote stays HELD.
;;
;; Port-shape verification (second harness, 32/32 pairs equal across all four
;; postures, negative control detected): the two ported bodies below preserve
;; the Z2 same-name-defn recipe EXACTLY — name and ARITY unchanged, both call
;; sites (:306/:307) untouched. The `nil` first argument to `__vs-makeMap` is
;; the one thing that needs an argument: that parameter is used ONLY to raise
;; `reader.error` when the item count is ODD, and each body below pushes
;; EXACTLY TWO items, so the throw is structurally unreachable. Measured as
;; PC4: with an odd accum a nil reader raises TypeError instead of the reader
;; error — which is why the two-push shape is load-bearing.
;; MAINTENANCE FENCE: if either body ever pushes a third item, pass the real
;; `reader` (in scope at both call sites) instead of nil.
;;
;; `__vs-keyword` is the live in-cluster keyword ctor and yields the JS
;; keyword rep on the executed leg — proven by execution, not assumed:
;; reading `:foo` through reader.vs's own `(__vs-keyword token nil)` at :656
;; decodes to `{_type:'keyword',name:'foo',ns:null}`, byte-equal to the
;; `keyword('tag')` the JS mirror embeds. (Note for any future harness: the
;; runtime's BARE `keyword` key is a Z5 cold-CORE_IMPLS throw-stub —
;; runtime_host.js:3255 (this line said :4348 until 2026-07-28; re-measured
;; `grep -n "'keyword': _z5s" src/vs/runtime_host.js` -> 3255, and :4348 is
;; now an unrelated R5 comment) — so a probe must not reach for `rt.keyword`;
;; the reader's own leg does not resolve through it.)

;; reader_host.js:397 — `(kw) => makeMap([kw, true])`.
;; REP-EQUAL in all four B0/B2 postures (census above). Two pushes ⇒ the
;; parity throw is unreachable ⇒ the nil reader is safe.
(defn meta-kw-true [kw]
  (__vs-makeMap nil
    (reader-accum-push (reader-accum-push (reader-accum-new) kw) true)))

;; reader_host.js:398 — `(tag) => makeMap([keyword('tag'), tag])`.
;; REP-EQUAL in all four B0/B2 postures (census above). Same two-push shape.
(defn meta-tag [tag]
  (__vs-makeMap nil
    (reader-accum-push
      (reader-accum-push (reader-accum-new) (__vs-keyword "tag" nil))
      tag)))

;; reader_host.js:392 — `(arr) => arr.length % 2 !== 0`.
;; SAFE ON ITS CALL SITE: the only caller is vs-cond-result (:952), which reads
;; `pairs` only AFTER the `(__vs-toJsForm pairs)` seam-decode on the line above
;; it — so `arr` is a plain JS array, never an accum handle or a slab-form
;; offset. The neighbouring `(.-length pairs)` at that same site is the
;; established raw-interop idiom there, so `.-length` needs no new lowering.
;; `%2 !== 0` on a non-negative integer length is exactly `(bit-and n 1)` being
;; non-zero — the in-cluster even/odd spelling already compiled at
;; analyzer.vs:1312 — which avoids introducing a `rem`/`mod` ref.
(defn odd-len [arr]
  (not (= 0 (bit-and (.-length arr) 1))))

;; RETIRED 2026-08-30: `__vs-aset` and `vs-replace-percent` are GONE.
;; Their sole purpose was the in-place bare-% rewrite, which stopped
;; working once these members were baked into vs1 — the write crossed the
;; wasm boundary and the branded form marshalled BY VALUE, so wasm mutated
;; a copy (see the vs-read-anon-fn header for the measurement). The rewrite
;; is an alias binding now, no write crosses the seam, and this file no
;; longer calls `aset` at all — which grounds `aset` out of the reader's
;; hostless import surface (F1-T3 `u.f3`) at the next bake.

;; form-list-of — the accumulator→'list'-form consume boundary as a NAMED
;; member (2026-09-01, the Z4 map-consumer lane). Cross-ns slab-leg
;; consumers call it (vs.ir/ir-refs-vec, the map-result consumer legs at
;; the ir.vs tail): their own ns's `__vs-makeList` spelling has no live
;; mirror row, and the ir boot-artifact generator refuses a dead
;; symbolic read (gen-ir-boot-artifact.mjs symres — measured 2026-09-01;
;; minting a FACADE_SEAMS row for it is the growth rule 16 forbids).
;; THIS file's `__vs-makeList` spelling is grounded on both legs already:
;; live, the reader host wiring / produceList family; hostless, the f1
;; `ml` WAT arm (form_from_vec over a T_VEC accumulator, 'list' typekey).
;; A member wrapper makes that grounding nameable from any ns — the
;; qualified call compiles member-to-member (in-module post-bake via the
;; F1c member dispatch), and no new bridge, row, or fetched spelling is
;; minted anywhere.
(defn form-list-of [items]
  (__vs-makeList items))

;; ---- wave-8 lane R2 ----
;; UNIT 1 — THE READER'S MINT VOCABULARY AS NAMED MEMBERS (brief §3-R2 1).
;;
;; Lane A2's family D is four `vs.analyzer/__vs-*` names whose serving
;; bodies in `analyzer_host.vs` are passthroughs to the READER's minting
;; vocabulary, measured on this tree 2026-09-09:
;;
;;   analyzer_host.vs:900  (defn sym [n] (sym-js n))
;;        `sym-js` -> `_seamRSym` -> `sym` imported FROM
;;        reader_host_boot_artifact.mjs (gen-ir-boot-artifact.mjs:1343,
;;        :1371). The analyzer body is a one-arg passthrough to the
;;        reader's own marker-string ctor (reader_host.vs:51).
;;   analyzer_host.vs:896  (defn makeList [arr] (_twinMkList arr))
;;        = resolve-accum + slice + `_type='list'` (:1030) — the
;;        reader's `makeList` (reader_host.vs:176) minus itemsArray's
;;        seq/Ref legs.
;;   analyzer_host.vs:826  (defn mkFormVec [arr0] …)
;;        the children-list producer: resolve-accum, then
;;        `formVecCreate` (kernel_collections.vs:700 -> FORM_VEC_TYPEKEY 'vec ',
;;        kernel_collections.vs:375) when the ANODE ctx is live and every child is an
;;        integer offset.
;;   analyzer_host.vs:698  (defn internId [s] …)
;;        `core-intern-js` (= `_seamV.intern`) + the `__vsPreWireRev`
;;        reverse-snapshot mirror — byte-for-byte the body that already
;;        exists natively as `vs.core-surface/intern` (core_surface.vs:256).
;;
;; So the four are exposed HERE, as named members, exactly the way
;; `form-list-of` (:1149) was exposed for `vs.ir/ir-refs-vec` on
;; 2026-09-01: each body is this file's OWN grounded spelling, the
;; qualified cross-ns call compiles member-to-member through the F1c
;; member dispatch, and no bridge, FACADE_SEAMS row or fetched spelling
;; is minted anywhere. MEASURED grounding of the three spellings these
;; wrap (`p23-bake-boot.mjs --emit-arms`, this tree, 2026-09-09):
;; `vs.reader/__vs-makeList` and `__vs-makeVector` ARMED at u.f1,
;; `vs.reader/__vs-sym` ARMED at u.f2 — so no member below adds an
;; unarmed host name to this file's owner line.
;;
;; THE MEMBER NAMES ARE `-of`-SUFFIXED, AND THAT IS LOAD-BEARING — MEASURED,
;; NOT STYLE. A member may NOT take the name of the host body that this
;; file's own `__vs-` spelling routes to: the route target for
;; `vs.reader/__vs-sym` IS `sym` and for `__vs-makeList` IS `makeList`
;; (reader_host.vs:51, :176), so a `(defn sym …)` here whose body calls
;; `(__vs-sym …)` resolves to ITSELF. Measured by execution on the seeded
;; wire, first attempt: `Maximum call stack size exceeded` on every read
;; that mints a symbol or a list — 10/28 parity axes, the reader unusable.
;; `form-list-of` (:1149) was named that way in 2026-09-01 for exactly this
;; reason; this block follows it instead of re-learning it.
;;
;; A2's repoint, per name (the 71 sites of family D):
;;   (__vs-mkFormVec x)   -> (vs.reader/form-vec-of x)    27 sites
;;   (__vs-makeList x)    -> (vs.reader/form-list-of x)   22 sites  [:1149, EXISTS]
;;   (__vs-internId s)    -> BLOCKED, see the `internId` note below
;;   (__vs-sym n)         -> (vs.reader/sym-of n nil)     10 sites
;;   (__vs-sym n ns)      -> (vs.reader/sym-of n ns)      22 off-leg sites
;; The two-arg `sym-of` is the load-bearing part of that table: the pair
;; carries only a u.f1 leg for `vs.analyzer/__vs-sym`, so analyzer.vs's
;; 22 two-arg calls are OFF-LEG today (census line 3, this tree). The
;; member below carries both arities natively, which is what retires
;; those 22 rather than re-filing them.

;; `sym-of` — the reader's marker-string symbol ctor, both arities.
;; \x01name (unqualified) / \x01ns\x00name (qualified): slab-storable
;; and ===-comparable (reader_host.vs:44-52). Param is `nm`, not `name`
;; — `name` is one of the terminal criterion's tripped names and this
;; file does not shadow it.
(defn sym-of [nm ns]
  (__vs-sym nm ns))

;; The 'list'-FORM member A2 needs ALREADY EXISTS as `form-list-of`
;; (:1149, landed 2026-09-01 for `vs.ir/ir-refs-vec`). No second spelling
;; is minted here: one name, two consumers.

;; `form-vec-of` — the 'vec '-FORM children producer. This file's
;; `__vs-makeVector` mints the same FORM_VEC block `formVecCreate` does
;; (live: form_runtime.vs:259 `produceVector`; hostless: the f1 `$mv`
;; WAT arm), so the member IS "whatever reader.vs mints".
;; ONE DIFFERENCE A2 MUST SEE, stated here rather than discovered:
;; analyzer_host's `mkFormVec` returns the RESOLVED BARE ARRAY when the
;; ANODE ctx is not live or a child is not an integer offset
;; (:829-831), whereas `__vs-makeVector` always brands. The sites that
;; relied on the unbranded fall-through are A2's to classify when it
;; repoints; ir.vs:879-913 records the same question being settled the
;; other way for `ir-refs-vec` (children rep = the FORM block).
(defn form-vec-of [items]
  (__vs-makeVector items))

;; `internId` — NOT DELIVERED AS A READER MEMBER. **BLOCKED, measured by
;; execution, not by argument.** It was written here as
;; `(defn intern-id-of [nm] (vs.core-surface/intern nm))` and it EMITS
;; correctly — the minted seed carries
;; `$.$ns["vs.core-surface/intern"](l0)` verbatim — but on the seeded
;; reader wire that lookup lands on the CORE-VOCAB `intern`
;; (`c5_intern`, runtime_host.vs:6012 — Clojure's var intern, a
;; different function that happens to share the tail) and throws
;;   intern: no namespace: zzz/qqq
;; while the analyzer_host body it was to replace returns 256. The `$ns`
;; table the reader's wire serves does not carry `vs.core-surface/*`;
;; no corpus `.vs` file calls that namespace today (the only
;; `vs.core-surface/*` caller in the tree is jit_host.vs:1031, a host
;; file). Shipping a member that throws would have A2 repoint 12 live
;; sites onto a broken call, so it is filed instead of shipped.
;; WHAT IT IS, so nobody re-derives it: `internId`'s body ALREADY EXISTS
;; natively as `vs.core-surface/intern` (core_surface.vs:256) — the same
;; `vs-intern` call and the same `__vsPreWireRev` mint-record as
;; analyzer_host.vs:698, byte for byte. It is a DUPLICATE, not an
;; unported name, and it is not reader vocabulary at all: reader.vs
;; interns nothing, and no intern name exists in the reader's armed
;; surface or in core.vs (measured).
;; THE UNBLOCKING ACT is therefore NOT a reader member — it is making
;; `vs.core-surface/intern` reachable from a corpus module's `$ns`
;; (lane Z2, the install surface), after which A2's 12 sites point
;; straight at it and this file needs no member at all.

;; UNIT 2 — `cursor-peek`, the name wave 6 lane L left BLOCKED
;; (brief §3-R2 2). WHY IT WAS BLOCKED, MEASURED ON THIS TIP:
;; `p23-bake-boot.mjs --emit-arms` arms `vs.reader/cursor-peek` at
;; **u.f1 ONLY**, while this file called it at TWO arities — so the
;; u.f2 leg (`(cursor-peek reader 1)`, :357) had no armed twin and the
;; whole name stayed on the census's unarmed-live line as
;; `vs.reader/cursor-peek[u.f1+u.f2](3)`. The WAT twin `$cpk`
;; (program-runtime.wat:153) is one-arg; the JS leg was a Z5 throw-stub
;; until it was resurrected for this file's error formatter
;; (runtime_host.vs:4418-4441).
;;
;; It is rule-16 arm (a) — computation, not a host call — and it
;; composes out of three primitives this file ALREADY calls, each armed
;; on the arity used here (same --emit-arms run): `cursor-peek-byte`
;; u.f1+u.f2, `cursor-pos` u.f1, `cursor-slice` u.f3. So the port adds
;; no host name at any arity.
;;
;; PARITY WITH `c5_cursorPeek` (runtime_host.vs:4432), leg by leg:
;;   * the END TEST. Both legs of `cursor-peek-byte`
;;     (runtime_host.vs:4411) compute the SAME index `i = pos + off` and
;;     return -1 exactly when `i >= length` — the byte leg against
;;     `_bytes.length`, the string leg against `input.length`, which are
;;     the same two lengths `c5_cursorPeek` guards on. A byte is 0..255
;;     and a UTF-16 code unit 0..65535, so `< 0` is reached ONLY at/after
;;     end.
;;   * the VALUE. Byte leg: `c5_cursorPeek` decodes
;;     `_bytes.subarray(i, i+1)`, which is `cursor-slice reader i (i+1)`
;;     verbatim (runtime_host.vs:4473 — same `-rh-utf8-decode` of the
;;     same subarray). String leg: `c5_cursorPeek` returns `input[i]`
;;     and `cursor-slice` returns `input.substring(i, i+1)`; for
;;     `i < length` those are the same one-code-unit string.
;; So: a 1-char string, or nil at/after end — `cursor-peek`'s contract,
;; unchanged.
;;
;; The three call sites now pass their offset EXPLICITLY (0 at :168 and
;; :391, 1 at :357) instead of relying on the host body's `(js-or-js o 0)`
;; default. That is deliberate: the corpus carries ZERO multi-arity
;; `defn`s (measured across core.vs / analyzer.vs / ir.vs / reader.vs),
;; so this port does not make itself the first one, and a fixed 2-param
;; native needs no nil-coalesce on `off`.
(defn cursor-peek [reader off]
  (let [b (cursor-peek-byte reader off)]
    (if (< b 0)
      nil
      (let [i (+ (cursor-pos reader) off)]
        (cursor-slice reader i (+ i 1))))))
;; ---- end wave-8 lane R2 ----
