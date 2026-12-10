(ns vs.wasm.parse
  "Reverse parser: WAT source → VS DSL form.

   Pipeline:
     1. tokenize     — WAT text → seq of tokens
     2. parse-sexpr  — tokens → nested sexpr tree (plain vectors)
     3. wat->vs      — sexpr tree → VS DSL form (the `wasm/module …` shape
                       that `vs.wasm.transpile/vs-to-wat` consumes)

   Round-trip contract: for canonical-formatted WAT input `f`,
     (vs-to-wat (wat->vs f)) ≡ f
   modulo whitespace. W4.e's round-trip harness enforces the
   fixpoint.

   This module is scoped to the W1 surface in the first slice —
   (module (func … (param …) (result …) <body>)) where the body
   contains i32.add / i32.sub / i32.mul / local.get / local.set /
   i32.const / call. Subsequent slices extend coverage to W2
   (control flow + I/O), W3 (memory, SIMD, atomics, GC)." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.wasm.types :as t]))

;; ============================================================================
;; W4.a — Tokenizer
;; ============================================================================

;; The scan reads BYTE CODES (`.charCodeAt`), never one-character
;; strings, and cuts each atom / string with one `.slice` — byte offsets
;; over the text's byte length (`.-length`), byte-exact in every namespace
;; (a user namespace's `count` / `subs` read characters: a UTF-8 byte in a
;; comment or a string would shift every later offset); tokens and list
;; children accumulate in transients. A persistent `conj` clones the
;; vector's tail on this runtime, and nothing allocated is freed before
;; the process exits — MEASURED (2026-10-03, interpreter.wat, 105 KB):
;; the per-char `conj` scan grew the slab by 304 MB to tokenize 15,104
;; tokens, 15,000 persistent conjs of a small vector cost 115 MB against
;; 12 MB through a transient, and the whole ingest + emit peaked at 1.1 GB
;; — the 674 KB boot.wat died at the slab's 2 GiB end inside `tokenize`.

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare sexpr-list? body-void? tag-translate-stmt-tail tag-translate-stmt-with-rest body-form->vs
  defn-body-parts fixup-import-calls hoist-returns result-type values-group walk-tree)

(defn- whitespace-code? [c]
  (or (= c 32) (= c 9) (= c 10) (= c 13)))           ;; space tab \n \r

(defn- atom-terminator-code? [c]
  (or (whitespace-code? c) (= c 40) (= c 41) (= c 59) (= c 34)))   ;; ( ) ; "

(defn- code-at
  "The character code at `i`, or -1 past the end."
  [s n i]
  (if (< i n) (.charCodeAt s i) -1))

(defn- scan-line-comment
  "Advance past `;; ...` to end-of-line (or EOF). Returns new position."
  [s n pos]
  (loop [i pos]
    (if (or (>= i n) (= (.charCodeAt s i) 10)) i (recur (inc i)))))

(defn- scan-block-comment
  "Advance past `(; ... ;)` — WAT block comments nest. Returns new pos
   pointing just past the closing `;)`. Assumes pos is at the opening `(;`."
  [s n pos]
  (loop [i (+ pos 2), depth 1]
    (let [c (code-at s n i)
          d (code-at s n (inc i))]
      (cond
        (< c 0)
        (throw (ex-info "unterminated block comment" {:pos pos}))

        (and (= c 40) (= d 59))                         ;; (;
        (recur (+ i 2) (inc depth))

        (and (= c 59) (= d 41))                         ;; ;)
        (if (= 1 depth) (+ i 2) (recur (+ i 2) (dec depth)))

        :else
        (recur (inc i) depth)))))

(defn- scan-string
  "Read a `\"...\"` literal starting at pos. Returns [end-pos str-content]
   — content excludes the surrounding quotes (escapes kept as written)."
  [s n pos]
  (loop [i (inc pos)]
    (let [c (code-at s n i)]
      (cond
        (< c 0)                       (throw (ex-info "unterminated string" {:pos pos}))
        (= c 34)                      [(inc i) (.slice s (inc pos) i)]         ;; "
        (and (= c 92) (< (inc i) n))  (recur (+ i 2))                          ;; \x
        :else                         (recur (inc i))))))

(defn- scan-atom
  "Read a bare atom (symbol-like token) starting at pos. Atoms run from
   pos until the next whitespace, `(`, `)`, `;`, or `\"`. Returns
   [end-pos atom-string]."
  [s n pos]
  (loop [i pos]
    (if (or (>= i n) (atom-terminator-code? (.charCodeAt s i)))
      [i (.slice s pos i)]
      (recur (inc i)))))

(def ^:private lparen-token [:lparen])
(def ^:private rparen-token [:rparen])

(defn tokenize
  "WAT text → vector of tokens. Tokens:
     [:lparen]
     [:rparen]
     [:atom \"module\"]  ;; or any non-paren / non-string identifier
     [:string \"hello\"]"
  [s]
  (let [n (.-length s)]                                ;; bytes: the scan's offsets are byte offsets
    (loop [pos 0, out (transient [])]
      (let [c (code-at s n pos)
            d (code-at s n (inc pos))]
        (cond
          (< c 0)                 (persistent! out)
          (whitespace-code? c)    (recur (inc pos) out)
          (and (= c 59) (= d 59)) (recur (scan-line-comment s n pos) out)    ;; ;; …
          (and (= c 40) (= d 59)) (recur (scan-block-comment s n pos) out)   ;; (; … ;)
          (= c 40)                (recur (inc pos) (conj! out lparen-token))
          (= c 41)                (recur (inc pos) (conj! out rparen-token))
          (= c 34)
          (let [[end-pos content] (scan-string s n pos)]
            (recur end-pos (conj! out [:string content])))
          :else
          (let [[end-pos a] (scan-atom s n pos)]
            (recur end-pos (conj! out [:atom a]))))))))

;; ============================================================================
;; W4.b — Sexpr parser
;; ============================================================================

(declare read-sexpr-list)

(defn- read-sexpr-one
  "[node next-index] for the form starting at token `i`."
  [tokens n i]
  (let [t   (nth tokens i)
        tag (first t)]
    (cond
      (= tag :lparen) (read-sexpr-list tokens n (inc i))
      (= tag :rparen) (throw (ex-info "unexpected `)`" {}))
      :else           [t (inc i)])))

(defn- read-sexpr-list
  "[list next-index] for the children from token `i0` to the closing `)`."
  [tokens n i0]
  (loop [i i0, acc (transient [])]
    (cond
      (>= i n)
      (throw (ex-info "unterminated `(`" {}))

      (= :rparen (first (nth tokens i)))
      [(persistent! acc) (inc i)]

      :else
      (let [[v i'] (read-sexpr-one tokens n i)]
        (recur i' (conj! acc v))))))

(defn parse-sexpr
  "Tokens → [tree rest-tokens] where tree is a nested vector with
   atom/string leaves. Each nested form is a vector starting with an
   `:atom` leaf for the head (matching WAT convention). Leaves carry
   their kind as a tuple [:atom s] / [:string s].

   Call with the full token vector; returns [forms rest-tokens] where
   `forms` is a vector of top-level forms and `rest-tokens` is empty
   on success. Reads by index; each list's children accumulate in a
   transient (see the tokenizer's note). The readers are top-level fns
   taking the token vector and its count: a `letfn` closing over a
   let-bound count compiled to invalid wasm (i32/f64 mismatch, MEASURED
   2026-10-03)."
  [tokens]
  (let [tokens (vec tokens)
        n      (count tokens)]
    (loop [i 0, forms (transient [])]
      (if (>= i n)
        [(persistent! forms) []]
        (let [[f i'] (read-sexpr-one tokens n i)]
          (recur i' (conj! forms f)))))))

;; ============================================================================
;; Helpers over the parsed sexpr tree
;; ============================================================================

(defn- head
  "For a parsed list form, returns the first child as a bare string.
   For `[[:atom \"module\"] ...]`, returns `\"module\"`. Returns nil
   if the form doesn't start with an atom.

   No `seq` of the form: on this runtime `seq` copies a vector — MEASURED,
   200,000 `(seq v)` of an 8-element vector ran the 2 GiB slab out, against
   ~30 MB for `count` / `first` / a destructuring — and every pass of the
   reader asks every node its head (the parity driver's largest L3b twin,
   241 KB of WAT, took ~1 GB to read raw).

   An ATOM token is itself a vector `[:atom \"x\"]`, whose first child is the keyword `:atom`: that child is not a
   token, so the form has no head (UP1 A1 — a keyword is no string, so it does not destructure as one; the head of
   a token read nil before only because `(nth \":atom\" 0)` was the string's first character)."
  [form]
  (when (and (vector? form) (pos? (count form)))
    (let [t (first form)]
      (when (vector? t)
        (let [[tag val] t]
          (when (= tag :atom) val))))))

(defn- atom-val
  "An atom token's text, or nil (destructured: `second` walks a seq)."
  [t]
  (when (vector? t)
    (let [[tag v] t]
      (when (= tag :atom) v))))

(defn- strip-dollar [s]
  (if (and s (> (count s) 0) (= (nth s 0) \$))   ;; a string's element is a char (UP1 A1)
    (subs s 1)
    s))

(defn- unmunge-name
  "Reverse the munging applied by vs.wasm.types/munge-name. Strips the
   leading `$` first. e.g. `$foo_DASH_bar` → `foo-bar`, `$foo_QMARK_`
   → `foo?`."
  [wat-sym]
  (let [bare (strip-dollar wat-sym)]
    (t/unmunge-name bare)))

(defn- type-from-atom
  "WAT primitive type atom → keyword. `i32`, `i64`, `f32`, `f64`, `v128`."
  [s]
  (case s
    "i32" :i32  "i64" :i64  "f32" :f32  "f64" :f64  "v128" :v128
    nil))

(defn- parse-value-type
  "A value-type form may be:
     - a primitive atom   `[:atom \"i32\"]`      → :i32
     - a GC ref type list `(ref $T)`              → (ref T)
     - a GC ref type list `(ref null $T)`         → (ref null T)
   Returns the DSL type representation suitable for use in param/result/
   field/global positions."
  [form]
  (cond
    (and (vector? form) (= :atom (first form)))
    (type-from-atom (second form))

    (and (vector? form) (= "ref" (head form)))
    (let [parts (rest form)]
      (cond
        ;; (ref $T)
        (and (= 1 (count parts))
             (= :atom (first (first parts))))
        (list 'ref (symbol (unmunge-name (atom-val (first parts)))))

        ;; (ref null $T)
        (and (= 2 (count parts))
             (= :atom (first (first parts)))
             (= "null" (second (first parts)))
             (= :atom (first (second parts))))
        (list 'ref 'null (symbol (unmunge-name (atom-val (second parts)))))

        :else
        (throw (ex-info "parse-value-type: unsupported ref shape"
                        {:form form}))))

    :else
    (throw (ex-info "parse-value-type: unsupported value-type form"
                    {:form form}))))

(defn- parse-field-type
  "A struct field's type: either a bare value-type or `(mut T)`.
   Returns `[ty mutable?]`."
  [form]
  (if (and (vector? form) (= "mut" (head form)))
    [(parse-value-type (nth form 1)) true]
    [(parse-value-type form) false]))

;; ============================================================================
;; W4.c — Sexpr → VS DSL form
;;
;; Scope of first slice: W1 core surface.
;;   (module <field>*)
;;   (func $name (param $p T)* (result T)? (local $l T)* <body>*)
;;   (export "name" (func $name))
;;   body: (i32.add ...) (local.get $x) (i32.const 42) (call $f ...)
;;         plus add/sub/mul/div_s/div_u etc.
;; ============================================================================

(def ^:private binop-wat->vs
  {"i32.add" 'wasm/+ "i64.add" 'wasm/+ "f32.add" 'wasm/+ "f64.add" 'wasm/+
   "i32.sub" 'wasm/- "i64.sub" 'wasm/- "f32.sub" 'wasm/- "f64.sub" 'wasm/-
   "i32.mul" 'wasm/* "i64.mul" 'wasm/* "f32.mul" 'wasm/* "f64.mul" 'wasm/*
   "i32.div_s" 'wasm/div "i64.div_s" 'wasm/div "f32.div" 'wasm/div "f64.div" 'wasm/div
   "i32.div_u" 'wasm/div-u "i64.div_u" 'wasm/div-u
   "i32.rem_s" 'wasm/rem "i64.rem_s" 'wasm/rem
   "i32.rem_u" 'wasm/rem-u "i64.rem_u" 'wasm/rem-u
   "i32.and" 'wasm/bit-and "i64.and" 'wasm/bit-and
   "i32.or"  'wasm/bit-or  "i64.or"  'wasm/bit-or
   "i32.xor" 'wasm/bit-xor "i64.xor" 'wasm/bit-xor
   "i32.shl" 'wasm/shl "i64.shl" 'wasm/shl
   "i32.shr_s" 'wasm/shr "i64.shr_s" 'wasm/shr
   "i32.shr_u" 'wasm/shr-u "i64.shr_u" 'wasm/shr-u
   "i32.rotl"  'wasm/rotl  "i64.rotl"  'wasm/rotl
   "i32.rotr"  'wasm/rotr  "i64.rotr"  'wasm/rotr})

(def ^:private cmp-wat->vs
  {"i32.eq" 'wasm/= "i64.eq" 'wasm/= "f32.eq" 'wasm/= "f64.eq" 'wasm/=
   "i32.ne" 'wasm/not= "i64.ne" 'wasm/not= "f32.ne" 'wasm/not= "f64.ne" 'wasm/not=
   "i32.lt_s" 'wasm/< "i64.lt_s" 'wasm/< "f32.lt" 'wasm/< "f64.lt" 'wasm/<
   "i32.le_s" 'wasm/<= "i64.le_s" 'wasm/<= "f32.le" 'wasm/<= "f64.le" 'wasm/<=
   "i32.gt_s" 'wasm/> "i64.gt_s" 'wasm/> "f32.gt" 'wasm/> "f64.gt" 'wasm/>
   "i32.ge_s" 'wasm/>= "i64.ge_s" 'wasm/>= "f32.ge" 'wasm/>= "f64.ge" 'wasm/>=
   "i32.lt_u" 'wasm/<u  "i64.lt_u" 'wasm/<u
   "i32.le_u" 'wasm/<=u "i64.le_u" 'wasm/<=u
   "i32.gt_u" 'wasm/>u  "i64.gt_u" 'wasm/>u
   "i32.ge_u" 'wasm/>=u "i64.ge_u" 'wasm/>=u})

(def ^:private numeric-unary-wat->vs
  ;; mnemonic → DSL head for every numeric unary op / conversion: the
  ;; catalogue (vs.wasm.types/numeric-unary-ops, the table vs-to-wat
  ;; dispatches) inverted, plus the conversions whose heads predate it.
  (reduce (fn [m e] (assoc m (first (second e)) (first e)))
          {"f64.convert_i32_s"   'wasm/f64-convert-i32
           "f64.convert_i64_s"   'wasm/f64-convert-i64
           "i64.trunc_f64_s"     'wasm/i64-trunc-f64
           "i64.extend_i32_s"    'wasm/i64-extend-i32-s
           "i64.extend_i32_u"    'wasm/i64-extend-i32-u
           "i32.wrap_i64"        'wasm/i32-wrap-i64
           "i64.reinterpret_f64" 'wasm/i64-reinterpret-f64
           "f64.reinterpret_i64" 'wasm/f64-reinterpret-i64}
          t/numeric-unary-ops))

(def ^:private numeric-binary-wat->vs
  ;; "f64.max" → wasm/f64-max, … (vs.wasm.types/numeric-binary-ops inverted)
  (reduce (fn [m e] (let [spec (second e)]
                      (assoc m (str (name (first spec)) "." (second spec)) (first e))))
          {}
          t/numeric-binary-ops))

(def ^:private max-safe-integer 9007199254740991)   ;; 2^53 - 1

(defn- parse-int-literal
  "Parse a WAT integer literal, accepting decimal (`42`, `-7`) and
   hex (`0x48`, `-0x1A`) forms. WAT permits `_` as digit separators
   (e.g. `0xbe4ba423396cfeb8`); strip them before conversion.

   Returns the integer when its magnitude is at most 2^53 - 1 (exact as
   a number); past that, nil — the value has no exact number here (a
   number is a double, and the host BigInt this parse once used is one
   too on the wasm leg: `3978425819141910832` read back
   `3978425819141911000`), so the caller keeps the literal's text."
  [s]
  (let [;; WAT `_` digit separators: `1_000_000` → `1000000`.
        s     (clojure.string/replace s "_" "")
        neg?  (clojure.string/starts-with? s "-")
        body  (if (or neg? (clojure.string/starts-with? s "+")) (subs s 1) s)
        hex?  (clojure.string/starts-with? body "0x")
        digits (if hex? (subs body 2) body)
        radix (if hex? 16 10)
        digit (fn [c]                                  ;; c a char of the literal (UP1 A1)
                (let [code (int c)]
                  (cond
                    (and (>= code 48) (<= code 57))  (- code 48)    ;; 0-9
                    (and (>= code 97) (<= code 102)) (- code 87)    ;; a-f
                    (and (>= code 65) (<= code 70))  (- code 55)    ;; A-F
                    :else (throw (ex-info (str "wat->vs: bad integer literal " s) {:literal s})))))
        ;; Exact while the running value stays at most 2^53 - 1; once
        ;; past it, the value only grows, so the range check stays right.
        ;; Past it the value stops growing (every digit still checked): a long
        ;; overflows by throwing, and a 64-bit literal (`0xffffffffffffffff`)
        ;; would carry the running value past 2^63.
        mag   (reduce (fn [acc c] (let [d (digit c)]
                                    (if (> acc max-safe-integer) acc (+ (* acc radix) d))))
                      0 (seq digits))]
    (when (<= mag max-safe-integer)
      (if neg? (- 0 mag) mag))))

(defn- parse-const-wat
  "(i32.const 42) → 42 ; (i32.const 0x48) → 72 ;
   (i64.const 3978425819141910832) → (wasm/i64-const \"3978425819141910832\") ;
   (f64.const 3.14) → (wasm/f64-const \"3.14\") ; (f64.const inf) → (wasm/f64-const \"inf\").
   An integer past 2^53 - 1 keeps its text (no exact number holds it). A
   float const keeps its type and its spelling: an integral float reads
   back as an integer (typed i32 where no hint reaches it), and inf / nan /
   hex floats have no number spelling WAT accepts."
  [form]
  (let [h (head form)
        val-str (atom-val (nth form 1))]
    (cond
      (or (= h "i32.const") (= h "i64.const"))
      (let [v (parse-int-literal val-str)]
        (if (some? v) v (list 'wasm/i64-const val-str)))   ;; only an i64 gets past 2^53
      (= h "f32.const") (list 'wasm/f32-const val-str)
      (= h "f64.const") (list 'wasm/f64-const val-str)
      :else
      (throw (ex-info (str "unknown const op " h) {:form form})))))

;; ---- W4 slice 4: memory loads/stores + bulk + globals + atomics ----------
;;
;; Forward emits:
;;   (<type>.load[<width><sign>] [offset=N] [align=N] <ptr>)
;;   (<type>.store[<width>]      [offset=N] [align=N] <ptr> <val>)
;;   (memory.size)
;;   (memory.grow <delta>)
;;   (memory.copy <dst> <src> <len>)
;;   (memory.fill <dst> <byte> <len>)
;;   (global.get $<name>)
;;   (global.set $<name> <val>)
;;   (<type>.atomic.load <ptr>)
;;   (<type>.atomic.store <ptr> <val>)
;;   (<type>.atomic.rmw.<op> <ptr> <delta>)    ; add/sub/and/or/xor/xchg
;;   (<type>.atomic.rmw.cmpxchg <ptr> <exp> <des>)
;;   (memory.atomic.wait32 <ptr> <exp> <timeout>)
;;   (memory.atomic.notify <ptr> <count>)
;;   (atomic.fence)

(defn- wat-load-mnemonic->vs-sym
  "Map a WAT load mnemonic like \"i32.load\" or \"i32.load8_s\" to the
   DSL symbol. Returns nil if not a recognized load."
  [s]
  (case s
    "i32.load" 'wasm/i32-load "i64.load" 'wasm/i64-load
    "f32.load" 'wasm/f32-load "f64.load" 'wasm/f64-load
    "i32.load8_s"  'wasm/i32-load8-s  "i32.load8_u"  'wasm/i32-load8-u
    "i32.load16_s" 'wasm/i32-load16-s "i32.load16_u" 'wasm/i32-load16-u
    "i64.load8_s"  'wasm/i64-load8-s  "i64.load8_u"  'wasm/i64-load8-u
    "i64.load16_s" 'wasm/i64-load16-s "i64.load16_u" 'wasm/i64-load16-u
    "i64.load32_s" 'wasm/i64-load32-s "i64.load32_u" 'wasm/i64-load32-u
    nil))

(defn- wat-store-mnemonic->vs-sym
  [s]
  (case s
    "i32.store"    'wasm/i32-store    "i64.store"    'wasm/i64-store
    "f32.store"    'wasm/f32-store    "f64.store"    'wasm/f64-store
    "i32.store8"   'wasm/i32-store8   "i32.store16"  'wasm/i32-store16
    "i64.store8"   'wasm/i64-store8   "i64.store16"  'wasm/i64-store16
    "i64.store32"  'wasm/i64-store32
    nil))

(defn- split-imm-and-operands
  "Memory ops can carry trailing immediates: `offset=N` and `align=N`
   appear as :atom tokens before the operand sub-forms. They may also
   carry an optional leading `$<memory>` reference (named memory, e.g.
   `(i32.load $data ptr)`). This walks a WAT op's arg-tokens and
   splits off both the memory ref (silently dropped — DSL assumes a
   single default memory) and the immediates.

   Returns [{:offset n? :align n?} operands] where operands is the
   vector of remaining sexpr children."
  [args]
  (loop [remaining args, opts {}]
    (let [a (first remaining)]
      (cond
        (nil? a) [opts []]

        ;; Leading memory ref: [:atom \"$data\"] — capture as :memory.
        ;; Multi-memory modules (kernel hamt/vec/atom/serial/etc.)
        ;; rely on this to dispatch loads/stores to the right memory;
        ;; previously dropped (silently!) which made every $scratch
        ;; write land in $data and broke the kernel JS test suite
        ;; after the .wat→.vs port.
        (and (vector? a) (= :atom (first a))
             (clojure.string/starts-with? (or (second a) "") "$")
             (empty? opts)
             (nil? (:memory opts)))
        (let [mem-name (subs (second a) 1)]
          (recur (rest remaining) (assoc opts :memory (symbol mem-name))))

        ;; Immediate: [:atom \"offset=8\"] or [:atom \"align=4\"]
        (and (vector? a) (= :atom (first a))
             (or (clojure.string/starts-with? (second a) "offset=")
                 (clojure.string/starts-with? (second a) "align=")))
        (let [s (second a)
              eq-idx (clojure.string/index-of s "=")
              k (keyword (subs s 0 eq-idx))
              v (js/parseInt (subs s (inc eq-idx)) 10)]
          (recur (rest remaining) (assoc opts k v)))

        :else
        [opts (vec remaining)]))))

(defn- mem-imm-args [opts]
  ;; Common DSL keyword args for load/store immediates + multi-memory
  ;; selector. Order: :memory first, then :offset, then :align — keeps
  ;; the sugared form readable: `(wasm/i32-load p :memory $scratch :offset 8)`.
  (concat
    (when (:memory opts) [:memory (:memory opts)])
    (when (:offset opts) [:offset (:offset opts)])
    (when (:align  opts) [:align  (:align  opts)])))

(defn- parse-mem-load-wat [vs-sym form]
  ;; (op [$mem] [offset=N] [align=N] <ptr>)
  (let [[opts operands] (split-imm-and-operands (rest form))
        ptr-vs (body-form->vs (first operands))]
    (apply list vs-sym ptr-vs (mem-imm-args opts))))

(defn- parse-mem-store-wat [vs-sym form]
  ;; (op [$mem] [offset=N] [align=N] <ptr> <val>)
  (let [[opts operands] (split-imm-and-operands (rest form))
        ptr-vs (body-form->vs (nth operands 0))
        val-vs (body-form->vs (nth operands 1))]
    (apply list vs-sym ptr-vs val-vs (mem-imm-args opts))))

(def ^:private atomic-rmw-wat->vs
  ;; "i32.atomic.rmw.add" etc. The WAT op suffix after
  ;; `<type>.atomic.rmw.` is the DSL verb part.
  {"add" 'wasm/atomic-rmw-add
   "sub" 'wasm/atomic-rmw-sub
   "and" 'wasm/atomic-rmw-and
   "or"  'wasm/atomic-rmw-or
   "xor" 'wasm/atomic-rmw-xor
   "xchg" 'wasm/atomic-rmw-xchg})

(defn split-atomic-mnemonic
  "\"i32.atomic.load\" → [:i32 \"load\"]
   \"i32.atomic.rmw.add\" → [:i32 \"rmw.add\"]
   \"memory.atomic.wait32\" / \"memory.atomic.notify\" / \"atomic.fence\"
   → nil (handled separately).
   Returns nil when not a type-prefixed atomic op."
  [wat-mnemonic]
  ;; VS reader currently mis-parses #"\." — split on the literal char.
  (let [parts (clojure.string/split wat-mnemonic ".")]
    (when (and (>= (count parts) 3) (= "atomic" (second parts)))
      (let [ty-str (first parts)
            ty    (case ty-str "i32" :i32 "i64" :i64 nil)]
        (when ty
          [ty (clojure.string/join "." (drop 2 parts))])))))

(declare body->vs)
(declare body-form->vs)

(defn- bare-local-set?
  "a `(local.set $x)` with no operand: it pops a value an earlier instruction of the sequence pushed"
  [f]
  (and (vector? f) (= 2 (count f)) (vector? (first f)) (= "local.set" (second (first f)))))

(declare stack-style? stack-seq->vs stack-take void-expr?)

(def ^:private best-effort
  ;; module->vs's mode for the module it reads: true in the best-effort reading (wat->vs given {:best-effort? true},
  ;; wat->vs-window — `vs detranspile` of a module that embeds no source, vs/docs/sourcemap.md), where a form the
  ;; reader does not lift stays as `(wasm/unknown-op "<its WAT>")` so the rest of the module still reads; false
  ;; otherwise — wat->vs and the faithful ingest (wat->vs-raw: the kernel ports) refuse it
  (atom false))

(defn- sexpr->wat
  "A parsed form printed back as WAT: an atom as written, a string quoted with its escapes as written, a list in
   parentheses, a form the stack reading already lifted ([:dsl f]) as its DSL."
  [f]
  (cond
    (= :atom (first f))   (second f)
    (= :string (first f)) (str "\"" (second f) "\"")
    (= :dsl (first f))    (pr-str (second f))
    :else                 (str "(" (clojure.string/join " " (map sexpr->wat f)) ")")))

(defn- unknown-op
  "The form f the reader does not lift: in the best-effort reading `(wasm/unknown-op \"<f's WAT>\")`, which vs-to-wat
   writes back as that text; otherwise refused, with why."
  [f why]
  (if @best-effort
    (list 'wasm/unknown-op (sexpr->wat f))
    (throw (ex-info why {:form f}))))

(defn- unknown-seq
  "The instruction sequence forms as one `(wasm/unknown-op \"<their WAT>\")` — the best-effort reading's answer to a
   sequence it cannot follow."
  [forms]
  (list 'wasm/unknown-op (clojure.string/join " " (map sexpr->wat forms))))

(defn- lifted-or-unknown
  "(convert) — in the best-effort reading, the field (a module field, a func) it refuses stays as
   `(wasm/unknown-op …)`."
  [field convert]
  (if @best-effort
    (try (convert) (catch Exception e (unknown-op field "")))
    (convert)))

(declare seq->vs*)

(defn- seq->vs
  "seq->vs* — in the best-effort reading, a sequence it cannot follow (an instruction the stack reading does not
   count, a value between an instruction's operands and the instruction, a multi-value operand) stays as one
   `(wasm/unknown-op …)` of its WAT."
  [forms]
  (if @best-effort
    (try (seq->vs* forms) (catch Exception e [(unknown-seq forms)]))
    (seq->vs* forms)))

(defn- folded-set-run?
  "True when forms[i] is a `(local.set $x e)` holding its value folded and forms[i+1] an operand-less `(local.set $y)`:
   the head of a set-all! run as wasm2wat --fold-exprs spells it (seq->vs*)"
  [forms i]
  (let [f (nth forms i)]
    (and (vector? f) (= 3 (count f)) (vector? (first f)) (= "local.set" (second (first f)))
         (< (inc i) (count forms))
         (bare-local-set? (nth forms (inc i))))))

(defn- seq->vs*
  "an instruction sequence as DSL exprs, each instruction by body-form->vs — except a run of k operand-less
   `(local.set $x)` after k pushed values, `e1 … ek (local.set $xk) … (local.set $x1)` (every value pushed before any
   local is set), which is one `(wasm/set-all! [x1 … xk] e1 … ek)` — and the same run whose FIRST set holds its value
   folded, `e1 … ek-1 (local.set $xk ek) (local.set $xk-1) … (local.set $x1)`: wasm2wat --fold-exprs's spelling of what
   vs-to-wat writes for a set-all!, the last value pushed folded into the set that takes it. A sequence where any other instruction is short of
   operands — wasm2wat's spelling where a statement sits between an instruction and the values it takes — is read on a
   stack (stack-seq->vs)."
  [forms]
  (let [v (vec forms)
        n (count v)]
    (if (some stack-style? v)
      (stack-seq->vs v)
      (loop [i 0
             out []
             ws []]
        (if (>= i n)
          out
          (let [f (nth v i)
                lead? (folded-set-run? v i)]
            (if (or lead? (bare-local-set? f))
              ;; the run's values are the last k VALUES read before it: a statement between two of them (wasm2wat keeps
              ;; one in place — e.g. a release temp zeroed before the value that tees it) rides with the value after it,
              ;; as stack-take does for stack-seq->vs (MEASURED 2026-10-18: eve.net.codec/i64-bytes's 3-arg recur read
              ;; `(wasm/set! l15 0)` as its first value — a local.set short of its operand in the WAT vs-to-wat wrote back)
              ;; In a folded run, statements read just before it ran after the last pushed value and before the folded
              ;; one: they ride with the folded value.
              (let [s0 (if lead? (inc i) i)
                    j (loop [j s0]
                        (if (and (< j n) (bare-local-set? (nth v j)))
                          (recur (inc j))
                          j))
                    st (mapv (fn [e w]
                               {:e e
                                :w w
                                :v (if (or (void-expr? e)
                                           (and (seq? e)
                                                (= 'wasm/when (first e))))
                                     0
                                     1)}) out ws)
                    t (if lead?
                        (loop [t (count st)]
                          (if (and (> t 0) (zero? (:v (nth st (dec t)))))
                            (recur (dec t))
                            t))
                        (count st))
                    [ops below] (stack-take (subvec st 0 t) (- j s0))
                    folded (when lead?
                             (let [fv (body-form->vs (nth f 2))
                                   pre (mapv :e (subvec st t))]
                               (if (seq pre)
                                 (apply list 'wasm/do (conj pre fv))
                                 fv)))]
                (recur j
                       (conj (mapv :e below)
                             (apply list 'wasm/set-all!
                                    (vec (reverse (map (fn [x]
                                                         (symbol (unmunge-name (atom-val
                                                                                 (nth
                                                                                   x
                                                                                   1)))))
                                                       (subvec v i j))))
                                    (if lead? (conj ops folded) ops)))
                       (conj (mapv :w below) nil)))
              (recur (inc i) (conj out (body-form->vs f)) (conj ws f)))))))))

;; --- W3.c — SIMD reverse parsing -------------------------------------------

(def ^:private simd-shapes
  ;; WAT shape prefix strings for the 6 SIMD lane shapes.
  #{"i8x16" "i16x8" "i32x4" "i64x2" "f32x4" "f64x2"})

(defn- simd-shape-from-wat [wat-mnemonic]
  ;; "i32x4.add" → "i32x4"; "v128.load" → nil.
  (let [dot (clojure.string/index-of wat-mnemonic ".")]
    (when dot
      (let [prefix (subs wat-mnemonic 0 dot)]
        (when (contains? simd-shapes prefix) prefix)))))

(defn- simd-op-from-wat [wat-mnemonic]
  (let [dot (clojure.string/index-of wat-mnemonic ".")]
    (when dot (subs wat-mnemonic (inc dot)))))

(defn- simd-dsl-sym [shape op]
  ;; shape "i32x4", op "shr_s" → 'wasm/i32x4-shr-s.
  (symbol "wasm" (str shape "-" (clojure.string/replace op "_" "-"))))

(defn- parse-lane-int [a]
  (js/parseInt (atom-val a) 10))

(defn- parse-simd-shape-op [shape op form]
  (let [args (subvec form 1)]
    (cond
      (= op "shuffle")
      ;; (i8x16.shuffle l0 .. l15 <a> <b>) — 16 lane imms then 2 v128 exprs.
      (let [lane-atoms (take 16 args)
            body-args  (drop 16 args)
            lanes      (mapv parse-lane-int lane-atoms)
            a-vs       (body-form->vs (nth body-args 0))
            b-vs       (body-form->vs (nth body-args 1))]
        (list (simd-dsl-sym shape "shuffle") lanes a-vs b-vs))

      (clojure.string/starts-with? op "extract_lane")
      ;; (<shape>.extract_lane[_s|_u] <lane> <v>)
      (let [lane (parse-lane-int (nth args 0))
            v-vs (body-form->vs (nth args 1))]
        (list (simd-dsl-sym shape op) lane v-vs))

      (= op "replace_lane")
      ;; (<shape>.replace_lane <lane> <v> <s>)
      (let [lane (parse-lane-int (nth args 0))
            v-vs (body-form->vs (nth args 1))
            s-vs (body-form->vs (nth args 2))]
        (list (simd-dsl-sym shape op) lane v-vs s-vs))

      :else
      ;; Plain unary / binary / ternary: all remaining args are exprs.
      (apply list (simd-dsl-sym shape op)
             (mapv body-form->vs args)))))

(defn- parse-v128-const-wat [form]
  ;; (v128.const <shape> <lane>...) — shape atom, then N lane atoms
  ;; (N = 16/8/4/2 depending on shape).
  (let [shape-atom (nth form 1)
        shape-kw   (keyword (atom-val shape-atom))
        lane-atoms (subvec form 2)
        parse-one  (fn [a]
                     (let [s (atom-val a)]
                       (if (or (clojure.string/includes? s ".")
                               (clojure.string/includes? s "e")
                               (clojure.string/includes? s "E"))
                         (js/parseFloat s)
                         (js/parseInt s 10))))
        lanes      (mapv parse-one lane-atoms)]
    (list 'wasm/v128-const shape-kw lanes)))

(defn- parse-v128-load-wat [form]
  ;; (v128.load [offset=N] [align=N] <ptr>)
  (let [[opts operands] (split-imm-and-operands (rest form))
        ptr-vs   (body-form->vs (first operands))
        imm-args (concat
                  (when (:offset opts) [:offset (:offset opts)])
                  (when (:align  opts) [:align  (:align  opts)]))]
    (apply list 'wasm/v128-load ptr-vs imm-args)))

(defn- parse-v128-store-wat [form]
  ;; (v128.store [offset=N] [align=N] <ptr> <val>)
  (let [[opts operands] (split-imm-and-operands (rest form))
        ptr-vs   (body-form->vs (nth operands 0))
        val-vs   (body-form->vs (nth operands 1))
        imm-args (concat
                  (when (:offset opts) [:offset (:offset opts)])
                  (when (:align  opts) [:align  (:align  opts)]))]
    (apply list 'wasm/v128-store ptr-vs val-vs imm-args)))

(defn- bin-vs-sym [wat-head]
  (or (get binop-wat->vs wat-head) (get cmp-wat->vs wat-head)))

;; --- stack-style instructions ------------------------------------------------
;; wasm2wat --fold-exprs folds an instruction's operands into it only when the
;; instructions that push them come right before it. Where a statement sits
;; between them it writes the instruction with what it could fold, the rest of
;; its operands left on the stack by earlier statements — MEASURED in the
;; parity driver's L3b twins (toolchain/dsl-backend-parity):
;;   (call $k.vc) (local.set $l0 (i32.const 0)) (call $r.bi …)
;;   (call $k.vj (call $k.vj) (call $u.d1 …))
;; the inner `(call $k.vj)` takes the values of `(call $k.vc)` and
;; `(call $r.bi …)`. Such a sequence is read on a stack of the DSL forms its
;; statements built: an instruction short of operands takes them off it, and a
;; statement between two of them rides with the operand after it —
;; (k/vj (k/vj (k/vc) (wasm/do (wasm/set! l0 0) (r/bi …))) (u/d1 …)) is the
;; same instructions in the same order.

(def ^:private call-sigs
  ;; {"$callee" [param count, result count, result type]} of the module module->vs reads
  ;; (its funcs and function imports, by the name a call writes): the operand
  ;; count of a call short of operands, and the type of its one result (a stack-take temp's)
  (atom {}))

(def ^:private local-types
  ;; {local symbol type} of the func func->vs is reading: the type of a local.get, for a stack-take temp
  (atom {}))

(def ^:private stack-temps
  ;; [{:name :type}] — the temps stack-take declared in the func func->vs is reading, bound by its wasm/let
  (atom []))

(defn- wat-type
  "the one value type the instruction `w` pushes — a local's, a call's, an if / block's (result T), a numeric
   instruction's by its mnemonic (a comparison or test an i32) — or nil where this reader cannot name it"
  [w]
  (let [h (when w (head w))]
    (cond
      (nil? h) nil
      (contains? #{"local.get" "local.tee"} h) (get (deref local-types) (symbol (unmunge-name (atom-val (nth w 1)))))
      (= h "call") (nth (get (deref call-sigs) (atom-val (nth w 1))) 2 nil)
      (contains? #{"if" "block" "loop"} h)
      (some (fn [c] (when (and (= "result" (head c)) (= 2 (count c))) (parse-value-type (nth c 1)))) (rest w))
      (and (> (count h) 4) (contains? #{"i32." "i64." "f32." "f64."} (subs h 0 4)))
      (if (contains? #{"eqz" "eq" "ne" "lt" "gt" "le" "ge" "lt_s" "lt_u" "gt_s" "gt_u" "le_s" "le_u" "ge_s" "ge_u"}
                     (subs h 4))
        :i32
        (keyword (subs h 0 3)))
      :else nil)))

(defn- operand-form?
  "True for a folded operand of a plain instruction: a list child but a
   `(result …)` / `(type …)` annotation (select's, call_indirect's)."
  [c]
  (and (sexpr-list? c) (not (contains? #{"result" "type"} (head c)))))

(defn- operand-forms
  "The folded operands of the plain instruction `form` (operand-form?)."
  [form]
  (filterv operand-form? (rest form)))

(defn- stack-arity
  "{:in operands-taken :out values-pushed} of the plain instruction `form` —
   :in nil where it takes what it folds (a branch) — or nil for one this
   reader does not count."
  [form]
  (let [h (head form)]
    (cond
      (nil? h) nil
      (= h "call") (let [s (get (deref call-sigs) (atom-val (nth form 1)))]
                     (when s {:in (first s) :out (second s)}))
      (contains? #{"local.set" "global.set" "drop"} h) {:in 1 :out 0}
      (= h "local.tee") {:in 1 :out 1}
      (contains? #{"local.get" "global.get" "memory.size" "i32.const" "i64.const" "f32.const" "f64.const"} h)
      {:in 0 :out 1}
      (= h "select") {:in 3 :out 1}
      (contains? #{"i32.eqz" "i64.eqz" "memory.grow"} h) {:in 1 :out 1}
      (get numeric-unary-wat->vs h) {:in 1 :out 1}
      (or (get numeric-binary-wat->vs h) (bin-vs-sym h)) {:in 2 :out 1}
      (wat-load-mnemonic->vs-sym h) {:in 1 :out 1}
      (wat-store-mnemonic->vs-sym h) {:in 2 :out 0}
      (contains? #{"br" "br_table" "return" "unreachable" "nop"} h) {:in nil :out 0}
      :else nil)))

(defn- if-cond-span
  "[c0 c1] for `(if $L? (result T)? cond… (then …) (else …)?)`: its condition
   forms sit at [c0, c1), its (then …) at c1."
  [form]
  (let [n (count form)
        b0 (if (and (> n 1) (= :atom (first (nth form 1)))) 2 1)
        c0 (if (and (< b0 n) (= "result" (head (nth form b0)))) (inc b0) b0)
        c1 (loop [j c0]
             (if (and (< j n) (not (contains? #{"then" "else"} (head (nth form j)))))
               (recur (inc j))
               j))]
    [c0 c1]))

(defn- stack-style?
  "True when the statement `form` holds an instruction short of operands —
   it, or a folded operand at any depth (a nested block, loop or arm is a
   sequence of its own, read on its own) — but a bare `(local.set $x)`, which
   seq->vs reads as wasm/set-all!. Read-only."
  [form]
  (and (sexpr-list? form)
       (let [h (head form)]
         (cond
           (= h "if")
           (let [[c0 c1] (if-cond-span form)]
             (or (= c0 c1)
                 (loop [j c0] (cond (>= j c1) false
                                    (stack-style? (nth form j)) true
                                    :else (recur (inc j))))))

           (contains? #{"block" "loop" "try_table"} h) false

           :else
           (let [a (stack-arity form)
                 ops (operand-forms form)]
             (or (and (some? a) (some? (:in a)) (< (count ops) (:in a))
                      (not (and (= h "local.set") (empty? ops))))
                 (boolean (some stack-style? ops))))))))

(defn- stack-take
  "[the `k` top values of `stack` as k DSL operands, the stack below them].
   `stack` is a vector of {:e DSL form, :v values it pushed (0 / 1)}; a
   statement between two taken values rides with the value after it,
   `(wasm/do <statement>… <value>)`. A statement above the last of them ran
   after the operands were pushed; the DSL says that only where the last
   value is pure past it — a constant, a local the statement does not write, or
   a numeric operator, comparison or conversion over such values that cannot
   trap (no call, load, global or control) — and then the statement runs before
   that value, which reads the same either way. Any other value of a type the
   reader can name (wat-type) is set to a temp before the statement, the
   temp the operand. Any other such statement is refused."
  [stack k]
  (if (zero? k)
    [[] stack]
    (let [n (count stack)
          i (loop [i (dec n)
                   got 0]
              (cond
                (< i 0)
                (throw (ex-info "wat->vs: an instruction takes more operands than the statements before it left"
                                {:k k}))
                (= 1 (:v (nth stack i)))
                (if (= (inc got) k) i (recur (dec i) (inc got))) :else
                (recur (dec i) got)))]
      (if-not (= 1 (:v (nth stack (dec n))))
        (let [l (loop [j (dec n)]
                  (if (= 1 (:v (nth stack j))) j (recur (dec j))))
              top (subvec stack (inc l) n)
              written (fn wr
                        [acc x]
                        (cond
                          (and (seq? x)
                               (contains? '#{wasm/set! wasm/local-tee} (first x))
                               (symbol? (second x)))
                          (reduce wr (conj acc (second x)) (rest (rest x)))
                          (and (seq? x) (= 'wasm/set-all! (first x))
                               (vector? (second x)))
                          (reduce wr (into acc (second x)) (rest (rest x)))
                          (or (seq? x) (vector? x)) (reduce wr acc x)
                          :else acc))
              ws (reduce written #{} (map :e top))
              v (:e (nth stack l))
              heads (-> (into #{'wasm/i64-const
                                'wasm/f32-const
                                'wasm/f64-const
                                'wasm/zero?}
                              (concat (vals binop-wat->vs) (vals cmp-wat->vs)
                                      (vals numeric-unary-wat->vs)))
                        (disj 'wasm/div 'wasm/rem 'wasm/div-u 'wasm/rem-u
                              'wasm/i64-trunc-f64))
              pure? (fn pure?
                      [x]
                      (or (number? x) (string? x) (keyword? x)
                          (and (symbol? x) (not (contains? ws x)))
                          (and (seq? x) (contains? heads (first x))
                               (every? pure? (rest x)))))]
          (if (pure? v)
            (stack-take (conj (into (subvec stack 0 l) top) (nth stack l)) k)
            ;; otherwise the value goes to a temp of its type first: (wasm/do (wasm/set! tmp v) <statement>… tmp) is
            ;; the same instructions in the same order, the temp bound by the func's wasm/let (func->vs)
            (let [ty (wat-type (:w (nth stack l)))
                  tmp (symbol (str "stk_tmp" (count (deref stack-temps))))]
              (when-not (keyword? ty)
                (throw (ex-info "wat->vs: a statement between an instruction's operands and the instruction"
                                {:k k})))
              (swap! stack-temps conj {:name tmp :type ty})
              (stack-take (conj (into (conj (subvec stack 0 l)
                                            {:e (list 'wasm/set! tmp v) :v 0})
                                      top) {:e tmp :v 1 :w nil}) k))))
        [(loop [j i
                voids []
                ops []]
           (if (>= j n)
             ops
             (let [en (nth stack j)]
               (if (= 1 (:v en))
                 (recur (inc j) []
                        (conj ops
                              (if (seq voids)
                                (apply list 'wasm/do (conj voids (:e en)))
                                (:e en))))
                 (recur (inc j) (conj voids (:e en)) ops)))))
         (subvec stack 0 i)]))))

(defn- stack-read
  "`stack` after the statement `form` runs on it (above): its folded operands
   read first, left to right, then the operands it is short of taken off the
   stack, and its DSL form — body-form->vs of the instruction with every
   operand a `[:dsl form]` — pushed, with the instruction itself (:w, the
   type a stack-take temp takes: wat-type)."
  [form stack]
  (let [h (head form)]
    (cond
      (= h "if")
      (let [[c0 c1] (if-cond-span form)
            st (loop [j c0
                      s stack]
                 (if (< j c1) (recur (inc j) (stack-read (nth form j) s)) s))
            [ops st2] (stack-take st 1)]
        (conj st2
              {:e (body-form->vs (into (conj (subvec form 0 c0)
                                             [:dsl (first ops)])
                                       (subvec form c1)))
               :v (if (and (> c0 1) (= "result" (head (nth form (dec c0)))))
                    1
                    0)
               :w form}))

      (contains? #{"block" "loop" "try_table"} h)
      (let [n (count form)
            r? (some (fn [j] (= "result" (head (nth form j))))
                     (range 1 (min n 3)))]
        (conj stack {:e (body-form->vs form) :v (if r? 1 0) :w form}))

      :else
      (let [a (stack-arity form)]
        (when (nil? a)
          (throw (ex-info (str "wat->vs: a stack-style sequence holds an instruction this reader does not count: "
                               h) {:form form})))
        (let [ops (operand-forms form)
              st (loop [j 0
                        s stack]
                   (if (< j (count ops))
                     (recur (inc j) (stack-read (nth ops j) s))
                     s))
              [taken st2] (stack-take st (or (:in a) (count ops)))
              ;; the head and immediates (by shape: a set of sexpr vectors
              ;; misses an equal vector on this runtime — module->vs's note)
              lead (filterv (fn [c] (not (operand-form? c))) form)]
          (conj st2
                {:e (body-form->vs (into lead (map (fn [e] [:dsl e]) taken)))
                 :v (:out a)
                 :w form}))))))

(defn- stack-seq->vs
  "seq->vs for a sequence holding an instruction short of operands: each
   statement read on the stack the statements before it left (stack-read);
   a run of bare `(local.set $x)` takes its values as seq->vs's
   wasm/set-all! does. The DSL forms left on the stack are the sequence's."
  [forms]
  (let [n (count forms)
        bare? (fn [f] (and (= "local.set" (head f)) (= 2 (count f))))]
    (loop [i 0, stack []]
      (if (>= i n)
        (mapv :e stack)
        (let [f (nth forms i)
              lead? (folded-set-run? forms i)]
          (if (or lead? (bare? f))
            (let [s0 (if lead? (inc i) i)
                  j (loop [j s0] (if (and (< j n) (bare? (nth forms j))) (recur (inc j)) j))
                  [ops st] (stack-take stack (- j s0))
                  ops (if lead? (conj ops (:e (peek (stack-read (nth f 2) [])))) ops)]
              (recur j (conj st {:e (apply list 'wasm/set-all!
                                           (vec (reverse (map (fn [x] (symbol (unmunge-name (atom-val (nth x 1)))))
                                                              (subvec forms i j))))
                                           ops)
                                 :v 0})))
            (recur (inc i) (stack-read f stack))))))))

;; Known-void expression heads — forms that push nothing on the
;; stack. `fold-implicit-returns` must NOT fold one of these into
;; `(wasm/return …)`; doing so produces `(wasm/return <void-expr>)` which
;; forward-emits back as `(return <void-expr>)` — a textually
;; different WAT than the original `<void-expr> (return)`, breaking
;; `(vs-to-wat (wat->vs f)) ≡ f` on anything that stacks a void op right
;; before a bare `(wasm/return)`. Kernel sites like xxhash's
;; `ensure_secret` have exactly this shape:
;;   (wasm/when c (init_secret_body) (wasm/atomic-store …) (wasm/return))
;; which we must keep as four sibling statements on the reverse pass.
(def ^:private void-heads
  '#{wasm/set! wasm/set-all! wasm/nop wasm/br wasm/br-if wasm/br-table wasm/return wasm/unreachable
     wasm/drop wasm/throw
     wasm/global-set wasm/atomic-fence wasm/atomic-store
     wasm/memory-copy wasm/memory-fill wasm/memory-grow
     wasm/i32-store wasm/i32-store8 wasm/i32-store16
     wasm/i64-store wasm/i64-store8 wasm/i64-store16 wasm/i64-store32
     wasm/f32-store wasm/f64-store
     wasm/v128-store
     wasm/struct-set wasm/array-set
     wasm/atomic-rmw-add wasm/atomic-rmw-sub wasm/atomic-rmw-and
     wasm/atomic-rmw-or wasm/atomic-rmw-xor wasm/atomic-rmw-xchg})

(defn- void-expr?
  "True when `expr` is syntactically known to push nothing on the
   stack (a statement). Conservative: unknown heads are treated as
   value-producing so we don't drop real return values."
  [expr]
  (and (seq? expr)
       (contains? void-heads (first expr))))

(defn- fold-implicit-returns
  "WAT idiom: `<value-expr> (return)` means 'return <value-expr>' (the
   value is left on the stack; bare `(return)` pops it). When we see
   `(wasm/return)` at the end of a sequence with a preceding expr, fold
   to `(wasm/return <expr>)` — but only when `<expr>` is value-producing.
   Void statements preceding a `(wasm/return)` are unrelated to the
   return's payload and stay as siblings."
  [exprs]
  (let [v (vec exprs)
        n (count v)]
    (if (and (>= n 2)
             (= '(wasm/return) (nth v (dec n)))
             (not (void-expr? (nth v (- n 2)))))
      (conj (subvec v 0 (- n 2))
            (list 'wasm/return (nth v (- n 2))))
      v)))

(defn- arm-exprs
  "The DSL exprs of a (then <body>*) / (else <body>*) arm of a WAT if
   form, implicit returns folded; [] for a missing arm."
  [form]
  (if form
    (fold-implicit-returns (seq->vs (vec (rest form))))
    []))

(defn- arm-body
  "An arm's exprs as one VS body form — (wasm/nop) for none, the expr
   for one, else a (wasm/do …) wrapping the sequence."
  [exprs]
  (let [n (count exprs)]
    (cond
      (= 0 n) '(wasm/nop)
      (= 1 n) (first exprs)
      :else (apply list 'wasm/do exprs))))

(defn- void-placeholder?
  "True when a DSL expr is semantically 'no else' — either (wasm/nop) or
   an (else) clause containing only (nop) primitives."
  [expr]
  (or (= expr '(wasm/nop))
      (and (seq? expr) (= 'wasm/do (first expr))
           (every? (fn [e] (= e '(wasm/nop))) (rest expr)))))

(defn- if-form?
  "DSL-level: is this a `(wasm/if cond then else)` form (3-arg, value form)?"
  [expr]
  (and (seq? expr) (= 'wasm/if (first expr)) (= 4 (count expr))))

(defn- cond-form? [expr]
  (and (seq? expr) (= 'wasm/cond (first expr))))

(defn- collapse-to-cond
  "`(wasm/if t1 e1 (wasm/if t2 e2 final))` → `(wasm/cond t1 e1 t2 e2 :else final)`.
   Also folds `(wasm/if t1 e1 (wasm/cond t2 e2 … :else f))` into one wasm/cond,
   so chains build up as their else-branch is parsed recursively.
   Leaves single (wasm/if …) alone."
  [expr]
  (cond
    (not (if-form? expr)) expr

    :else
    (let [[_ c t e] expr]
      (cond
        ;; Else is already a collapsed cond — fold this if in as the
        ;; first pair.
        (cond-form? e)
        (apply list 'wasm/cond c t (rest e))

        ;; Else is a nested if — collect as (wasm/cond c t … :else final).
        (if-form? e)
        (loop [cur e, pairs [c t]]
          (cond
            (if-form? cur)
            (let [[_ c2 t2 e2] cur]
              (recur e2 (conj pairs c2 t2)))
            ;; cur might be a cond too (from deeper recursion).
            (cond-form? cur)
            (apply list 'wasm/cond (concat pairs (rest cur)))
            :else
            (apply list 'wasm/cond (concat pairs [:else cur]))))

        ;; Plain if — leave alone (2-way is still readable).
        :else expr))))

(def ^:private never-falls-through-heads
  ;; DSL heads after which control never falls through — the forms
  ;; vs-to-wat's `polymorphic-ops` parse to
  '#{wasm/return wasm/br wasm/br-table wasm/unreachable wasm/throw})

(defn- never-falls-through?
  "True when control never leaves `expr` normally, read off its shape as
   vs-to-wat's `polymorphic-ast?` reads the parsed node: a never-falls-through
   head, or a `wasm/do` whose last expr is one."
  [expr]
  (and (seq? expr)
       (or (contains? never-falls-through-heads (first expr))
           (and (= 'wasm/do (first expr))
                (> (count expr) 1)
                (never-falls-through? (last expr))))))

(defn- parse-if-wat
  "(if [(result T)] <cond> (then <t>*) [(else <e>*)]) →
     (wasm/if <cond> <t> <e>)   — value if
     (wasm/if :- T <cond> <t> <e>) — the block type stated, where the arms
                                  cannot say it (below)
     (wasm/when <cond> <t>…)    — void if (no else, or else is nop)
     (wasm/cond t1 e1 … :else f) — when 3+ ifs are right-nested"
  [form]
  ;; Positional access by 2-arg `nth` + `count` ONLY: on the live runtime
  ;; `(nth <seq> i nil)`, `(vec <seq>)` and `subvec` on a body form each
  ;; returned nil/empty for real elements here (the else arm, then the whole
  ;; `if`, silently dropped — found converting k_sort.wat / k_val.wat; same
  ;; class as the split-at stub). 2-arg nth on a form is used file-wide.
  ;; Each arm is converted ONCE (it was converted twice for a void if —
  ;; for the wasm/if shape and again for the wasm/when one — so nested
  ;; void ifs cost 2^depth conversions; MEASURED part of the ingest's
  ;; slab growth, see the tokenizer's note).
  ;; A label, `(if $I0 (result i32) …)` — wasm2wat --generate-names labels
  ;; every if — is skipped: wasm/if has none, and func->vs has refused a
  ;; body where a branch names one (if-label-branched).
  (let [n (count form)
        b0 (if (and (> n 1)
                    (= :atom (first (nth form 1)))
                    (clojure.string/starts-with? (or (atom-val (nth form 1)) "") "$"))
             2
             1)
        has-result? (and (> n b0) (= "result" (head (nth form b0))))
        base (if has-result? (inc b0) b0)
        cond-form (if (> n base) (nth form base) nil)
        then-form (if (> n (+ base 1)) (nth form (+ base 1)) nil)
        else-form (if (> n (+ base 2)) (nth form (+ base 2)) nil)
        c-vs    (body-form->vs cond-form)
        t-exprs (arm-exprs then-form)
        then-vs (arm-body t-exprs)
        else-vs (when else-form (arm-body (arm-exprs else-form)))
        ;; The block type, stated as `(wasm/if :- T …)` where vs-to-wat could
        ;; not infer it from the arms: both arms never fall through (a void
        ;; if/else of two returns — program-runtime.wat's `$nth2` — and the
        ;; same arms under `(result i32)` are the same DSL), or a non-i32
        ;; result whose arms are bare literals or never fall through (a bare
        ;; literal reads as i32).
        ret-ty  (when has-result? (parse-value-type (nth (nth form b0) 1)))
        untyped? (fn [a] (or (number? a) (never-falls-through? a)))
        stated  (cond
                  (and else-vs (never-falls-through? then-vs) (never-falls-through? else-vs))
                  (or ret-ty :none)
                  (and ret-ty (not= :i32 ret-ty) (untyped? then-vs) (untyped? else-vs)) ret-ty
                  :else nil)]
    (cond
      stated
      (list 'wasm/if :- stated c-vs then-vs (or else-vs '(wasm/nop)))

      ;; Void if with an else → keep as wasm/if so the else branch shows.
      (and (not has-result?) else-vs (not (void-placeholder? else-vs)))
      (list 'wasm/if c-vs then-vs else-vs)

      ;; Void if with no else, or an else that's just (nop) → wasm/when.
      (not has-result?)
      (if (= 1 (count t-exprs))
        (list 'wasm/when c-vs (first t-exprs))
        (apply list 'wasm/when c-vs t-exprs))

      ;; Value if — try to collapse nested ifs into wasm/cond.
      :else
      (collapse-to-cond
        (list 'wasm/if c-vs then-vs (or else-vs '(wasm/nop)))))))

(defn- parse-block-or-loop-wat
  "(block $L [(result T)] body*) → (wasm/block L :- T body*)
                                  → (wasm/block L body*) (void)
   (loop  $L [(result T)] body*) → (wasm/loop L body*) — vs-to-wat reads a
                                   loop's result off its last value-
                                   producing form; when the body never
                                   falls through (it leaves by br /
                                   return only) there is none, and the
                                   result is written out:
                                   (wasm/loop L :- T body*)"
  [wat-head vs-sym form]
  (let [label-atom (atom-val (nth form 1))
        label-sym  (symbol (unmunge-name label-atom))
        tail       (vec (drop 2 form))
        [ret-type body]
        (if (and (seq tail) (= "result" (head (first tail))))
          (let [rt (result-type (mapv (fn [a] (type-from-atom (atom-val a))) (rest (first tail))))]
            [(when-not (= :none rt) rt) (rest tail)])
          [nil tail])
        body-vs (seq->vs body)
        body-vs (if (vector? ret-type) (values-group body-vs (count ret-type)) body-vs)]
    (cond
      (and (= vs-sym 'wasm/block) ret-type)
      (apply list 'wasm/block label-sym :- ret-type body-vs)
      (and ret-type (seq body-vs) (never-falls-through? (last body-vs)))
      (apply list 'wasm/loop label-sym :- ret-type body-vs)
      :else
      (apply list vs-sym label-sym body-vs))))

(def ^:private catch-clause-wat->vs
  ;; try_table clause head → [DSL keyword, takes a tag?]. catch_ref and
  ;; catch_all_ref deliver an exnref, a type the DSL does not have: a
  ;; try_table with one is no try_table this parse reads (it throws).
  {"catch"     [:catch     true]
   "catch_all" [:catch-all false]})

(defn- parse-try-table-wat
  "(try_table [$L] [(result T)] (catch $tag $L)* (catch_all $L)? body*) →
   (wasm/try-table [L] [:- T] [[:catch tag L] [:catch-all L] …] body*).
   The clause vector is always present (empty when the try_table catches
   nothing); a clause's label names an enclosing block."
  [form]
  (let [n        (count form)
        labeled? (and (> n 1)
                      (= :atom (first (nth form 1)))
                      (clojure.string/starts-with? (or (atom-val (nth form 1)) "") "$"))
        i0       (if labeled? 2 1)
        result?  (and (> n i0) (= "result" (head (nth form i0))))
        i1       (if result? (inc i0) i0)
        ;; the clauses run from i1 to the first non-clause child
        i2       (loop [i i1]
                   (if (and (< i n) (get catch-clause-wat->vs (head (nth form i))))
                     (recur (inc i))
                     i))
        clauses  (mapv (fn [i]
                         (let [c    (nth form i)
                               spec (get catch-clause-wat->vs (head c))
                               syms (mapv (fn [j] (symbol (unmunge-name (atom-val (nth c j)))))
                                          (range 1 (count c)))]
                           (when-not (= (count syms) (if (second spec) 2 1))
                             (throw (ex-info (str "wat->vs: bad try_table clause " (head c))
                                             {:form c})))
                           (into [(first spec)] syms)))
                       (range i1 i2))
        body     (seq->vs (mapv (fn [i] (nth form i)) (range i2 n)))]
    (apply list 'wasm/try-table
           (concat (when labeled? [(symbol (unmunge-name (atom-val (nth form 1))))])
                   (when result? [:- (parse-value-type (nth (nth form i0) 1))])
                   [clauses]
                   body))))

(defn- parse-br-table-wat
  "(br_table $L1 $L2 … $Ldefault <idx>) — the last-before-idx label is
   the default, remaining are the table. <idx> is the final expr."
  [form]
  (let [parts     (rest form)
        ;; All labels are atoms; idx is the last list form.
        ;; Actually all parts except the FINAL expr are labels: the
        ;; last label is the default, preceding are the table.
        n         (count parts)
        label-atoms (take (dec n) parts)
        idx-form  (last parts)
        labels    (mapv (fn [a] (symbol (unmunge-name (atom-val a))))
                        (butlast label-atoms))
        default   (symbol (unmunge-name (atom-val (last label-atoms))))]
    (list 'wasm/br-table labels default (body-form->vs idx-form))))

(defn- body-form->vs
  "Convert one parsed WAT body form to a VS DSL body form."
  [form]
  (cond
    ;; an operand the stack reading took off the stack, already DSL
    ;; (stack-read)
    (= :dsl (first form))
    (second form)

    ;; plain atom — a local reference like `$x` or a bare sym
    (= :atom (first form))
    (symbol (unmunge-name (second form)))

    ;; list form
    :else
    (let [h (head form)]
      (cond
        (nil? h) nil

        (= h "local.get")
        (symbol (unmunge-name (atom-val (nth form 1))))

        (= h "local.set")
        (list 'wasm/set!
              (symbol (unmunge-name (atom-val (nth form 1))))
              (body-form->vs (nth form 2)))

        ;; local.tee: "set this local and return its value" — emitted
        ;; by foreign compilers as a fused set+get. No DSL equivalent
        ;; in our kernel sources (we always split). Preserve as a
        ;; dedicated symbol so the intent survives; the emit side
        ;; can lower it to `(do (set! x v) x)` if it ever needs to
        ;; round-trip. For the ingest-only use-case this is enough.
        (= h "local.tee")
        (list 'wasm/local-tee
              (symbol (unmunge-name (atom-val (nth form 1))))
              (body-form->vs (nth form 2)))

        ;; select: (select [(result T)] <a> <b> <cond>) — the WASM
        ;; ternary, BOTH operands evaluated (wasm/if evaluates one arm,
        ;; so it is no rewrite of this). The typed form keeps its type.
        (= h "select")
        (let [typed? (and (> (count form) 1) (= "result" (head (nth form 1))))
              base   (if typed? 2 1)
              ops    (list (body-form->vs (nth form base))
                           (body-form->vs (nth form (+ base 1)))
                           (body-form->vs (nth form (+ base 2))))]
          (if typed?
            (apply list 'wasm/select :- (parse-value-type (nth (nth form 1) 1)) ops)
            (apply list 'wasm/select ops)))

        (or (= h "i32.const") (= h "i64.const")
            (= h "f32.const") (= h "f64.const"))
        (parse-const-wat form)

        (or (= h "i32.eqz") (= h "i64.eqz"))
        (list 'wasm/zero? (body-form->vs (nth form 1)))

        ;; Numeric unary ops and conversions (f64.abs, i32.trunc_f64_s,
        ;; f64.convert_i32_u, the sign extensions, …) — one table.
        (get numeric-unary-wat->vs h)
        (list (get numeric-unary-wat->vs h) (body-form->vs (nth form 1)))

        (get numeric-binary-wat->vs h)
        (list (get numeric-binary-wat->vs h)
              (body-form->vs (nth form 1))
              (body-form->vs (nth form 2)))

        (bin-vs-sym h)
        (list (bin-vs-sym h)
              (body-form->vs (nth form 1))
              (body-form->vs (nth form 2)))

        (= h "if")        (parse-if-wat form)
        (= h "block")     (parse-block-or-loop-wat h 'wasm/block form)
        (= h "loop")      (parse-block-or-loop-wat h 'wasm/loop  form)
        (= h "br")        (list 'wasm/br
                                (symbol (unmunge-name (atom-val (nth form 1)))))
        (= h "br_if")
        (cond
          ;; (br_if $L cond)          → void br_if (count = 3)
          (= 3 (count form))
          (list 'wasm/br-if
                (symbol (unmunge-name (atom-val (nth form 1))))
                (body-form->vs (nth form 2)))
          ;; (br_if $L val cond)      → value-returning br_if (count = 4)
          (>= (count form) 4)
          (list 'wasm/br-if
                (symbol (unmunge-name (atom-val (nth form 1))))
                (body-form->vs (nth form 2))
                (body-form->vs (nth form 3)))
          :else
          (list 'wasm/br-if (symbol (unmunge-name (atom-val (nth form 1))))))
        (= h "br_table")  (parse-br-table-wat form)
        (= h "return")    (if (= 1 (count form))
                            (list 'wasm/return)
                            (list 'wasm/return (body-form->vs (nth form 1))))
        (= h "unreachable") '(wasm/unreachable)
        (= h "nop")         '(wasm/nop)
        ;; drop stays explicit: the emitter re-adds a drop only for a
        ;; non-final value expr of a `wasm/do`, and a drop also sits where
        ;; no do is — the last statement of a void fn, a `then` arm, a
        ;; block body (boot.wat's `(then (drop (call $defmod …)))`).
        (= h "drop")        (list 'wasm/drop (body-form->vs (nth form 1)))

        ;; --- the exceptions proposal ---
        (= h "throw")
        (apply list 'wasm/throw
               (symbol (unmunge-name (atom-val (nth form 1))))
               (mapv body-form->vs (subvec form 2)))
        (= h "try_table") (parse-try-table-wat form)

        (= h "call")
        ;; Callee emit convention:
        ;;   module-local fn  → $<munged-name>
        ;;   imported fn      → $<mod>_<name>
        ;; We can't tell them apart here without module context.
        ;; Emit a tentative symbol via unmunge; a module-level
        ;; post-pass (fixup-import-calls) rewrites known imports
        ;; to their qualified `mod/name` form.
        (let [fn-sym-atom (atom-val (nth form 1))
              fn-sym (symbol (unmunge-name fn-sym-atom))
              args (mapv body-form->vs (subvec form 2))]
          (apply list fn-sym args))

        (= h "call_indirect")
        ;; (call_indirect (type $T) <args...> <idx>)
        ;; → (wasm/call-indirect <first-table> T <idx> <args...>)
        ;; Same single-table assumption as (wasm/elem …).
        (let [type-ref   (nth form 1)
              type-sym   (symbol (unmunge-name (atom-val (nth type-ref 1))))
              args-plus  (subvec form 2)
              idx-form   (last args-plus)
              arg-forms  (butlast args-plus)]
          (apply list 'wasm/call-indirect
                 '_CALL_INDIRECT_TABLE  ; placeholder; fixed-up in module->vs
                 type-sym
                 (body-form->vs idx-form)
                 (mapv body-form->vs arg-forms)))

        (= h "ref.func")
        (list 'wasm/func-ref
              (symbol (unmunge-name (atom-val (nth form 1)))))

        ;; --- W3.a — memory loads ---
        (wat-load-mnemonic->vs-sym h)
        (parse-mem-load-wat (wat-load-mnemonic->vs-sym h) form)

        ;; --- W3.a — memory stores ---
        (wat-store-mnemonic->vs-sym h)
        (parse-mem-store-wat (wat-store-mnemonic->vs-sym h) form)

        ;; --- W3.a — bulk memory ---
        (= h "memory.size") '(wasm/memory-size)
        (= h "memory.grow") (list 'wasm/memory-grow (body-form->vs (nth form 1)))
        (= h "memory.copy")
        ;; (memory.copy [$dst-mem] [$src-mem] <dst> <src> <len>)
        ;; — capture optional memory refs as :dst-memory / :src-memory
        ;; keyword args. Multi-memory modules need both for cross-mem
        ;; copies (e.g. xxhash $scratch ← $data); previously dropped.
        (let [raw (vec (rest form))
              ;; Peel up to two leading $-atoms.
              mem? (fn [a] (and (vector? a) (= :atom (first a))
                                (clojure.string/starts-with?
                                  (or (second a) "") "$")))
              mems (vec (take-while mem? raw))
              tail (vec (drop (count mems) raw))
              dst-mem (when (>= (count mems) 1)
                        (symbol (subs (second (nth mems 0)) 1)))
              src-mem (when (>= (count mems) 2)
                        (symbol (subs (second (nth mems 1)) 1)))
              kw-args (concat
                        (when dst-mem [:dst-memory dst-mem])
                        (when src-mem [:src-memory src-mem]))]
          (apply list 'wasm/memory-copy
                 (body-form->vs (nth tail 0))
                 (body-form->vs (nth tail 1))
                 (body-form->vs (nth tail 2))
                 kw-args))
        (= h "memory.fill")
        ;; (memory.fill [$mem] <dst> <byte> <len>) — :memory keyword.
        (let [raw (vec (rest form))
              mem? (fn [a] (and (vector? a) (= :atom (first a))
                                (clojure.string/starts-with?
                                  (or (second a) "") "$")))
              mems (vec (take-while mem? raw))
              tail (vec (drop (count mems) raw))
              mem (when (>= (count mems) 1)
                    (symbol (subs (second (nth mems 0)) 1)))
              kw-args (when mem [:memory mem])]
          (apply list 'wasm/memory-fill
                 (body-form->vs (nth tail 0))
                 (body-form->vs (nth tail 1))
                 (body-form->vs (nth tail 2))
                 kw-args))

        ;; --- W3.a — globals ---
        (= h "global.get")
        (list 'wasm/global-get
              (symbol (unmunge-name (atom-val (nth form 1)))))
        (= h "global.set")
        (list 'wasm/global-set
              (symbol (unmunge-name (atom-val (nth form 1))))
              (body-form->vs (nth form 2)))

        ;; --- W3.b — atomics ---
        (= h "memory.atomic.wait32")
        (list 'wasm/atomic-wait :i32
              (body-form->vs (nth form 1))
              (body-form->vs (nth form 2))
              (body-form->vs (nth form 3)))
        (= h "memory.atomic.wait64")
        (list 'wasm/atomic-wait :i64
              (body-form->vs (nth form 1))
              (body-form->vs (nth form 2))
              (body-form->vs (nth form 3)))
        (= h "memory.atomic.notify")
        (list 'wasm/atomic-notify
              (body-form->vs (nth form 1))
              (body-form->vs (nth form 2)))
        (= h "atomic.fence") '(wasm/atomic-fence)

        ;; --- W3.c — SIMD (v128) ---
        (= h "v128.const")     (parse-v128-const-wat form)
        (= h "v128.load")      (parse-v128-load-wat form)
        (= h "v128.store")     (parse-v128-store-wat form)
        (= h "v128.bitselect") (list 'wasm/v128-bitselect
                                     (body-form->vs (nth form 1))
                                     (body-form->vs (nth form 2))
                                     (body-form->vs (nth form 3)))
        (= h "v128.any_true")  (list 'wasm/v128-any-true
                                     (body-form->vs (nth form 1)))

        (simd-shape-from-wat h)
        (parse-simd-shape-op (simd-shape-from-wat h)
                             (simd-op-from-wat h) form)

        ;; --- W3.d — GC proposal: struct body ops ---
        (= h "struct.new")
        (apply list 'wasm/struct-new
               (symbol (unmunge-name (atom-val (nth form 1))))
               (mapv body-form->vs (subvec form 2)))
        (= h "struct.new_default")
        (list 'wasm/struct-new-default
              (symbol (unmunge-name (atom-val (nth form 1)))))
        (= h "struct.get")
        (list 'wasm/struct-get
              (symbol (unmunge-name (atom-val (nth form 1))))
              (symbol (unmunge-name (atom-val (nth form 2))))
              (body-form->vs (nth form 3)))
        (= h "struct.set")
        (list 'wasm/struct-set
              (symbol (unmunge-name (atom-val (nth form 1))))
              (symbol (unmunge-name (atom-val (nth form 2))))
              (body-form->vs (nth form 3))
              (body-form->vs (nth form 4)))

        ;; --- W3.d — GC proposal: array body ops ---
        (= h "array.new")
        (list 'wasm/array-new
              (symbol (unmunge-name (atom-val (nth form 1))))
              (body-form->vs (nth form 2))
              (body-form->vs (nth form 3)))
        (= h "array.new_default")
        (list 'wasm/array-new-default
              (symbol (unmunge-name (atom-val (nth form 1))))
              (body-form->vs (nth form 2)))
        (= h "array.new_fixed")
        ;; (array.new_fixed $T N <v1> <v2> …) — N is a count immediate,
        ;; skipped on the DSL side (re-derived from arg count).
        (apply list 'wasm/array-new-fixed
               (symbol (unmunge-name (atom-val (nth form 1))))
               (mapv body-form->vs (subvec form 3)))
        (= h "array.get")
        (list 'wasm/array-get
              (symbol (unmunge-name (atom-val (nth form 1))))
              (body-form->vs (nth form 2))
              (body-form->vs (nth form 3)))
        (= h "array.set")
        (list 'wasm/array-set
              (symbol (unmunge-name (atom-val (nth form 1))))
              (body-form->vs (nth form 2))
              (body-form->vs (nth form 3))
              (body-form->vs (nth form 4)))
        (= h "array.len")
        (list 'wasm/array-len (body-form->vs (nth form 1)))

        ;; --- W3.d — GC proposal: ref ops ---
        (= h "ref.null")
        (list 'wasm/ref-null
              (symbol (unmunge-name (atom-val (nth form 1)))))
        (= h "ref.is_null")
        (list 'wasm/ref-is-null (body-form->vs (nth form 1)))
        (= h "ref.as_non_null")
        (list 'wasm/ref-as-non-null (body-form->vs (nth form 1)))
        (= h "ref.test")
        ;; (ref.test (ref $T) <expr>) — first arg is a ref-type form
        (let [rt (nth form 1)
              tname (symbol (unmunge-name (atom-val (nth rt 1))))]
          (list 'wasm/ref-test tname (body-form->vs (nth form 2))))
        (= h "ref.cast")
        (let [rt (nth form 1)
              tname (symbol (unmunge-name (atom-val (nth rt 1))))]
          (list 'wasm/ref-cast tname (body-form->vs (nth form 2))))
        (= h "ref.eq")
        (list 'wasm/ref-eq
              (body-form->vs (nth form 1))
              (body-form->vs (nth form 2)))
        (split-atomic-mnemonic h)
        (let [[ty op-suffix] (split-atomic-mnemonic h)]
          (cond
            (= op-suffix "load")
            (list 'wasm/atomic-load ty (body-form->vs (nth form 1)))

            (= op-suffix "store")
            (list 'wasm/atomic-store ty
                  (body-form->vs (nth form 1))
                  (body-form->vs (nth form 2)))

            (clojure.string/starts-with? op-suffix "rmw.")
            (let [verb (subs op-suffix 4)]
              (cond
                (= verb "cmpxchg")
                (list 'wasm/atomic-rmw-cas ty
                      (body-form->vs (nth form 1))
                      (body-form->vs (nth form 2))
                      (body-form->vs (nth form 3)))

                (get atomic-rmw-wat->vs verb)
                (list (get atomic-rmw-wat->vs verb) ty
                      (body-form->vs (nth form 1))
                      (body-form->vs (nth form 2)))

                :else
                (unknown-op form (str "unknown atomic rmw verb " verb))))

            :else
            (unknown-op form (str "unknown atomic op " op-suffix))))

        :else
        (unknown-op form (str "wat->vs: unhandled body form " h))))))

(defn- body->vs [body-forms]
  (seq->vs body-forms))

(defn- parse-param
  "Parse a `(param …)` form into a vector of param maps. Shapes:
     (param $a T)           →  [{:name a :type T}]       — named
     (param T)              →  [{:name _ :type T}]       — single anon
     (param T1 T2 T3 …)     →  [{...} {...} {...}]       — multi-anon
                                from foreign compilers that pack several
                                unnamed params of possibly-differing
                                types into one decl.
   `start-idx` is the positional index of the first param in the func's
   overall param list, used to synthesize `$p<idx>` names for the
   anonymous cases so body-form refs have something to bind to."
  [form start-idx]
  (let [parts (rest form)]
    (cond
      ;; (param $a T) — named single
      (and (= 2 (count parts))
           (vector? (first parts))
           (= :atom (first (first parts)))
           (clojure.string/starts-with? (second (first parts)) "$"))
      (let [name-atom (atom-val (first parts))
            ty        (parse-value-type (second parts))]
        [{:name (symbol (unmunge-name name-atom)) :type ty}])

      ;; (param T*) — zero or more unnamed type atoms. Catches both the
      ;; original "single anon" case and the "multi anon" foreign shape.
      (every? (fn [p]
                (or (and (vector? p) (= :atom (first p))
                         (not (clojure.string/starts-with?
                                (or (second p) "") "$")))
                    ;; Also allow ref-type lists `(ref …)`.
                    (and (vector? p) (= "ref" (head p)))))
              parts)
      (vec (map-indexed
             (fn [i p]
               {:name (symbol (str "p" (+ start-idx i)))
                :type (parse-value-type p)})
             parts))

      :else
      (throw (ex-info "unsupported (param …) shape" {:form form})))))

(defn- parse-result [form]
  ;; (result T…) — every type it names (multi-value: `(result i32 i64)`), each primitive or a ref-type list.
  (mapv parse-value-type (rest form)))

(defn- result-type
  "The DSL's result of a func, a type, an import or a block with these result types: :none for none, the type for one,
   the vector of them for several (multi-value)."
  [types]
  (cond (empty? types) :none (= 1 (count types)) (first types) :else (vec types)))

(declare values-group)

(defn- parse-local-decl
  "Parse a `(local …)` form into a vector of local maps. Shapes:
     (local $x T)           →  [{:name x :type T}]       — named
     (local T1 T2 T3 …)     →  [{...} ...]               — foreign-shaped
                                multi-anon decl emitted by clang et al.

   `start-idx` is the positional index of the first local (starting
   after all params) used to synthesize `$l<idx>` for anonymous cases."
  [form start-idx]
  (let [parts (rest form)]
    (cond
      ;; (local $x T) — named single
      (and (= 2 (count parts))
           (vector? (first parts))
           (= :atom (first (first parts)))
           (clojure.string/starts-with? (second (first parts)) "$"))
      [{:name (symbol (unmunge-name (atom-val (first parts))))
        :type (parse-value-type (second parts))}]

      ;; (local T*) — multi-anon.
      (every? (fn [p]
                (or (and (vector? p) (= :atom (first p))
                         (not (clojure.string/starts-with?
                                (or (second p) "") "$")))
                    (and (vector? p) (= "ref" (head p)))))
              parts)
      (vec (map-indexed
             (fn [i p]
               {:name (symbol (str "l" (+ start-idx i)))
                :type (parse-value-type p)})
             parts))

      :else
      (throw (ex-info "wat->vs: unsupported (local …) shape"
                      {:form form})))))

(defn- local-default
  "The zero a local of `ty` starts with, as a let init the emitter elides: the integer 0 for every type (a float
   local's zero reads back through its `:- :f64` annotation, emit-let-binding's float? false — as the language
   namespace's 0.0 literal answered, an integral value boxed as an integer; a user namespace's 0.0 is a Double, which
   would write the binding unannotated and print `0.0`)."
  [ty]
  (case ty :i32 0  :i64 0  :f32 0  :f64 0  0))

(declare form-some?)

(defn- zero-or-typed-const?
  "True for a let init vs-to-wat may elide as the local's own zero — `emit :let`
   drops a zero init, so `(local.set $x (i32.const 0))` read as one would
   vanish on re-emit: the literal 0, or a typed const form (wasm/i64-const,
   f32-const, f64-const), whatever its value (read conservatively)."
  [init]
  (or (and (number? init) (zero? init))
      (and (seq? init) (contains? '#{wasm/i64-const wasm/f32-const wasm/f64-const} (first init)))))

(defn- split-leading-local-sets
  "Given a fn body sequence and a vector of declared locals, pair each
   local with its first (local.set $local …) if that set appears at
   the front of the body. Returns [pairs remaining-body] where
   `pairs` is a vector of [local-info init-form] pairs suitable for a
   wasm/let, and `remaining-body` is the body sequence after those sets.

   A set is paired only when vs-to-wat re-emits the init as that set: not a
   zero (the emitter elides a zero init — zero-or-typed-const?), and naming
   no local from its own on (vs-to-wat binds a let's locals in order: an init
   holding `(local.tee $l3 …)` for an earlier $l1 read as an unknown local).
   The pairing stops at the first set it leaves; a local with no paired set
   binds its zero, which the emitter elides. func->vs pairs only a void fn's
   sets: a valued let with an init emits inside `(block (result T) …)`."
  [body-seq locals]
  (loop [bs body-seq
         pending-locals locals
         pairs []]
    (cond
      (empty? pending-locals)
      [pairs bs]

      (and (seq bs)
           (= "local.set" (head (first bs)))
           (= 3 (count (first bs)))
           (= (symbol (unmunge-name (atom-val (nth (first bs) 1))))
              (:name (first pending-locals)))
           (let [init (body-form->vs (nth (first bs) 2))
                 later (set (map :name pending-locals))]
             (and (not (zero-or-typed-const? init))
                  (not (form-some? (fn [x] (contains? later x)) init)))))
      (recur (rest bs)
             (rest pending-locals)
             (conj pairs [(first pending-locals)
                          (body-form->vs (nth (first bs) 2))]))

      :else
      ;; This local wasn't set up front — emit a default init.
      (let [l (first pending-locals)]
        (recur bs
               (rest pending-locals)
               (conj pairs [l (local-default (:type l))]))))))

(def ^:private flat-instr-immediates
  ;; Plain (unfolded) instructions the live WATs write bare inside a folded
  ;; body — `(then unreachable)`, `(then br $next)` — by immediate count.
  ;; None of them pops an operand the folded form would have to find (a
  ;; `br` to a valued label takes what the stack holds, as `(br $L)` does),
  ;; so each folds in place and assembles to the same bytes.
  {"unreachable" 0 "nop" 0 "return" 0 "br" 1})

(def ^:private instr-seq-heads
  ;; list heads whose children (past their own immediates) are an
  ;; instruction sequence
  #{"func" "then" "else" "block" "loop" "try_table"})

(defn- sexpr-list? [form]
  (and (vector? form) (pos? (count form)) (vector? (first form))))

(defn- flat-instr-free?
  "True when no instruction sequence in `form` holds a bare plain
   instruction — a read-only walk, so fold-flat-instrs returns such a form
   as it is instead of rebuilding it (every vector built is kept until the
   process exits; see the tokenizer's note)."
  [form]
  (if (sexpr-list? form)
    (let [n (count form)
          seq-head? (contains? instr-seq-heads (head form))]
      (loop [i 1]
        (if (>= i n)
          true
          (let [k (nth form i)]
            (if (or (and seq-head? (= :atom (first k)) (contains? flat-instr-immediates (second k)))
                    (not (flat-instr-free? k)))
              false
              (recur (inc i)))))))
    true))

(defn- fold-flat-instrs
  "Sexpr pre-pass: fold every bare plain instruction of an instruction
   sequence into list form, its immediates with it — `then unreachable`
   → `(then (unreachable))`, `then br $next` → `(then (br $next))`. A
   form with none is returned as it is."
  [form]
  (if (and (sexpr-list? form) (not (flat-instr-free? form)))
    (let [kids (mapv fold-flat-instrs form)
          n    (count kids)]
      (if (contains? instr-seq-heads (head form))
        (loop [i 0, out (transient [])]
          (if (>= i n)
            (persistent! out)
            (let [k    (nth kids i)
                  nimm (when (= :atom (first k)) (get flat-instr-immediates (second k)))]
              (if (nil? nimm)
                (recur (inc i) (conj! out k))
                (let [end (min n (+ i 1 nimm))]
                  (recur end (conj! out (mapv (fn [j] (nth kids j)) (range i end)))))))))
        kids))
    form))

(defn- dollar-atom-at?
  "True when child `i` of sexpr list `form` is a `$name` atom."
  [form i]
  (clojure.string/starts-with? (or (atom-val (nth form i nil)) "") "$"))

(defn- named-shape?
  "True when `form` already has the shape body-form->vs expects — every
   block / loop labeled, every br / br_if / br_table target and every
   local.get / set / tee ref a `$name` — so normalize-foreign-body would
   return it unchanged and does not rebuild it. Read-only."
  [form]
  (if (sexpr-list? form)
    (let [h (head form)
          n (count form)]
      (and (cond
             (or (= h "block") (= h "loop") (= h "br") (= h "br_if")
                 (= h "local.get") (= h "local.set") (= h "local.tee"))
             (dollar-atom-at? form 1)

             (= h "br_table")
             (loop [i 1]
               (cond (>= i (dec n)) true
                     (dollar-atom-at? form i) (recur (inc i))
                     :else false))

             :else true)
           (loop [i 1]
             (cond (>= i n) true
                   (named-shape? (nth form i)) (recur (inc i))
                   :else false))))
    true))

(defn- normalize-foreign-body
  "Pre-pass that rewrites a func's body-form tree from foreign-compiler
   shape into the named shape body-form->vs expects. Three rewrites,
   tracked via per-call state:

   1. Anonymous `(block body*)` / `(loop body*)` — insert a synthesized
      `[:atom \"$B<N>\"]` label as position 1. Per-call counter makes
      labels unique. Already-labeled blocks pass through unchanged.

   2. Numeric `(br N)` / `(br_if N expr)` / `(br_table N* dflt expr)` —
      resolve each numeric target against the block-stack (depth 0 =
      innermost) and swap for the label atom. Labels (starting with
      `$`) pass through.

   3. Numeric `(local.get N)` / `(local.set N val)` / `(local.tee N val)` —
      resolve N against `local-names` (params then locals in
      declaration order) and rewrite to the `$<name>` atom.

   `local-names` is a vector of bare symbols — `$` prefix added on
   emit. nil entries (shouldn't happen in practice) leave the numeric
   ref unchanged."
  [body-forms local-names]
  (let [counter (atom 0)
        next-label!
        (fn [] (str "$B" (swap! counter inc)))

        starts-with-$?
        (fn [s] (and s (> (count s) 0) (= "$" (subs s 0 1))))

        resolve-depth
        (fn [atom-form block-stack]
          (let [s (atom-val atom-form)]
            (cond
              (nil? s) atom-form
              (starts-with-$? s) atom-form
              :else
              (let [depth (js/parseInt s 10)
                    idx   (- (count block-stack) 1 depth)]
                (if (and (>= idx 0) (< idx (count block-stack)))
                  [:atom (nth block-stack idx)]
                  atom-form)))))

        resolve-local
        (fn [atom-form]
          (let [s (atom-val atom-form)]
            (cond
              (nil? s) atom-form
              (starts-with-$? s) atom-form
              :else
              (let [i (js/parseInt s 10)]
                (if (and (>= i 0) (< i (count local-names)))
                  [:atom (str "$" (nth local-names i))]
                  atom-form)))))

        walk
        (fn walk [form block-stack]
          (cond
            ;; Bare atom — leaf. Preserve.
            (and (vector? form) (= :atom (first form)))
            form

            (vector? form)
            (let [h (head form)]
              (cond
                ;; Anonymous (or named) block / loop — track label +
                ;; recurse into body.
                (or (= h "block") (= h "loop"))
                (let [label-slot (when (> (count form) 1) (nth form 1))
                      has-label? (and (vector? label-slot)
                                      (= :atom (first label-slot))
                                      (starts-with-$?
                                        (or (second label-slot) "")))
                      label-str (if has-label?
                                  (second label-slot)
                                  (next-label!))
                      form-labeled
                      (if has-label?
                        form
                        (into [(first form) [:atom label-str]]
                              (subvec form 1)))
                      new-stack (conj block-stack label-str)
                      ;; split-at is Z5-stubbed on the live runtime — spell it out
                      [prefix body] [(vec (take 2 form-labeled)) (vec (drop 2 form-labeled))]]
                  (into (vec prefix)
                        (mapv (fn [sub] (walk sub new-stack))
                              (vec body))))

                ;; br / br_if — rewrite the target (arg 1).
                (or (= h "br") (= h "br_if"))
                (let [target (nth form 1)
                      resolved (resolve-depth target block-stack)
                      rest-walked (mapv (fn [sub] (walk sub block-stack))
                                        (subvec form 2))]
                  (into [(first form) resolved] rest-walked))

                ;; br_table — every leading atom is a target; the
                ;; trailing non-atom is the index expression.
                (= h "br_table")
                (let [parts (subvec form 1)
                      n (count parts)
                      targets (subvec parts 0 (dec n))
                      idx-form (last parts)
                      resolved (mapv (fn [t] (resolve-depth t block-stack))
                                     targets)
                      idx-walked (walk idx-form block-stack)]
                  (into [(first form)]
                        (conj (vec resolved) idx-walked)))

                ;; local.get / set / tee — rewrite the local ref (arg 1).
                (or (= h "local.get") (= h "local.set") (= h "local.tee"))
                (let [ref (nth form 1)
                      resolved (resolve-local ref)
                      rest-walked (mapv (fn [sub] (walk sub block-stack))
                                        (subvec form 2))]
                  (into [(first form) resolved] rest-walked))

                :else
                ;; Generic list — recurse over every child.
                (into [(first form)]
                      (mapv (fn [sub] (walk sub block-stack))
                            (subvec form 1)))))

            :else form))]
    ;; A top-level form already in the named shape is kept as it is.
    (mapv (fn [f] (if (named-shape? f) f (walk f []))) body-forms)))

(defn- branch-labels
  "`acc` (a set) with every label a br / br_if / br_table in sexpr `form`
   names — a read-only walk."
  [form acc]
  (if (sexpr-list? form)
    (let [h (head form)
          n (count form)
          acc (cond
                (and (or (= h "br") (= h "br_if")) (> n 1))
                (conj acc (atom-val (nth form 1)))

                (= h "br_table")
                (loop [i 1, acc acc]
                  (if (and (< i n) (atom-val (nth form i)))
                    (recur (inc i) (conj acc (atom-val (nth form i))))
                    acc))

                :else acc)]
      (loop [i 1, acc acc]
        (if (>= i n) acc (recur (inc i) (branch-labels (nth form i) acc)))))
    acc))

(defn- if-label-branched
  "The first label of an `if` in sexpr `form` that `targets` (branch
   labels, branch-labels') holds, or nil — a read-only walk. wasm2wat
   --generate-names labels every if, `(if $I0 (result i32) …)`, and
   parse-if-wat drops the label (wasm/if has none): faithful only while no
   branch names it."
  [form targets]
  (when (sexpr-list? form)
    (let [n (count form)
          a (when (and (> n 1) (= "if" (head form))) (atom-val (nth form 1)))]
      (if (and a (contains? targets a))
        a
        (loop [i 1]
          (when (< i n)
            (or (if-label-branched (nth form i) targets) (recur (inc i)))))))))

(defn- func->vs [form opts]
  (let [faithful? (:faithful? opts)
        form (fold-flat-instrs form)
        name (atom-val (nth form 1))
        fname-sym (symbol (unmunge-name name))
        rest-forms (vec (drop 2 form))
        {:keys [params results locals body]} (reduce (fn [acc f]
                                                       (let [h (head f)]
                                                         (cond
                                                           (= h "param")
                                                           (update acc :params
                                                                   into
                                                                   (parse-param f
                                                                                (count
                                                                                  (:params
                                                                                    acc))))
                                                           (= h "result")
                                                           (update acc :results
                                                                   into
                                                                   (parse-result f))
                                                           (= h "local")
                                                           (update acc :locals
                                                                   into
                                                                   (parse-local-decl f
                                                                     (+ (count (:params
                                                                                 acc))
                                                                        (count (:locals
                                                                                 acc)))))
                                                           ;; Foreign compilers emit `(type N)` inside the func as a
                                                           ;; back-ref to the module's type table for the fn's
                                                           ;; signature. VS defns carry the signature directly in
                                                           ;; param/result declarations, so we drop the type-ref.
                                                           (= h "type") acc
                                                           ;; Inline export sugar — `(func $f (export "f") …)` — is the
                                                           ;; module-level `(export "f" (func $f))` written inside the
                                                           ;; func (the hand-written k_*.wat twins used it). module->vs
                                                           ;; lifts it into the exports set; here it is not a body form.
                                                           (= h "export") acc
                                                           :else
                                                           (update acc :body
                                                                   conj f))))
                                                     {:params []
                                                      :results []
                                                      :locals []
                                                      :body []}
                                                     rest-forms)
        ;; WAT has no (result …) → void. Encode as :none so the
        ;; forward parser can distinguish "explicit void" from "default
        ;; (missing :return in opts → i32)". Several results (multi-value)
        ;; are the vector of their types.
        ret (result-type results)
        ;; Canonical sugar: if every param is :i32, drop the `:-` annotations
        ;; and emit a bare vector of names. The forward parser defaults
        ;; unannotated params to :i32, so this round-trips exactly.
        all-i32-params? (and (seq params)
                             (every? (fn [p] (= :i32 (:type p))) params))
        param-forms (cond
                      (empty? params) []
                      all-i32-params? (mapv :name params)
                      :else
                      (vec (mapcat (fn [p] [(:name p) :- (:type p)]) params)))
        ;; Foreign-compiler normalization: before walking the body,
        ;; give anonymous blocks/loops synthesized labels, resolve
        ;; numeric br depths against those labels, and rewrite numeric
        ;; local refs to the `$p<idx>` / `$l<idx>` names synthesized
        ;; by parse-param / parse-local-decl. VS-authored input passes
        ;; through unchanged (every block is labeled, every local has
        ;; a name, every br already names its target).
        local-names (into (mapv :name params) (mapv :name locals))
        body (normalize-foreign-body body local-names)
        ;; an if's label is dropped (parse-if-wat): refuse a body where a
        ;; branch names one, which the DSL cannot say
        _ (let [targets (reduce (fn [acc f] (branch-labels f acc)) #{} body)
                hit (when (seq targets)
                      (some (fn [f] (if-label-branched f targets)) body))]
            (when hit
              (throw (ex-info (str "wat->vs: a branch names the if label " hit
                                   " (wasm/if has no label)") {:label hit}))))
        ;; If the fn declared locals, pair them with leading local.sets
        ;; to reconstruct a `wasm/let` binding — only where the let re-emits
        ;; the sets it came from. A let with inits emits inside a
        ;; `(block (result T) …)` in a valued fn, and a zero init is elided —
        ;; either way not the instructions it came from: so the faithful
        ;; ingest, and the lifted one in a valued fn (MEASURED: the parity
        ;; driver's L3b twins, every root a valued fn, read their leading
        ;; sets into inits and re-emitted them inside a block), take no set
        ;; as an init. Every local binds its zero; the sets stay statements.
        ;; A void fn's leading sets pair (split-leading-local-sets).
        [let-pairs remaining-body] (if (or faithful? (not= :none ret))
                                     [(mapv (fn [l]
                                              [l (local-default (:type l))])
                                            locals)
                                      body]
                                     (split-leading-local-sets body locals))
        ;; Body as a sequence of DSL forms (multi-expression bodies
        ;; have an implicit `wasm/do`; we splice them directly into defn /
        ;; let rather than wrapping).
        ;; stack-take's temps (a value set aside past a statement) are this func's: none yet, its locals' types known
        _ (reset! stack-temps [])
        _ (reset! local-types
                  (into {}
                        (map (fn [l] [(:name l) (:type l)])
                             (concat params locals))))
        body-exprs (seq->vs remaining-body)
        let-pairs (into let-pairs
                        (map (fn [t] [t (local-default (:type t))])
                             (deref stack-temps)))
        ;; WAT idiom: `<value-expr> (return)` → `(wasm/return <value-expr>)`.
        ;; The bare (return) pops the stack value; we want it explicit.
        body-exprs (fold-implicit-returns body-exprs)
        ;; Strip a trailing (wasm/return <expr>) — the fn's final
        ;; expression is implicitly its return value (Clojure-style).
        ;; The faithful ingest keeps it: the return is an instruction.
        body-exprs (if-let [last-expr (when-not faithful? (peek body-exprs))]
                     (if (and (seq? last-expr)
                              (= 'wasm/return (first last-expr))
                              (= 2 (count last-expr)))
                       (conj (pop body-exprs) (second last-expr))
                       body-exprs)
                     body-exprs)
        ;; an empty body stays empty: `(func $f)` is no `nop` (a `(wasm/nop)` here wrote one more instruction —
        ;; MEASURED 2026-10-19 on the spec testsuite, the bytes DIFFERED); vs-to-wat writes a defn with no body form as
        ;; the empty func
        ;; multi-value: the body's last values are the results, written out as one (wasm/values …)
        body-exprs (if (vector? ret)
                     (values-group body-exprs (count ret))
                     body-exprs)
        ;; Let-binding canonicalization. `:- :i32` is always elided —
        ;; i32 is the forward parser's default for sugared bindings, so
        ;; `[name init]` round-trips identically to `[name :- :i32 init]`
        ;; regardless of init shape (literal, symbol, call expression).
        ;; `:- :f64` stays implicit only when the init is a float
        ;; literal (otherwise the parser would sugar to i32). All other
        ;; non-i32 types (i64, f32, v128, refs) keep explicit annotation.
        emit-let-binding (fn [[l init]]
                           (let [ty (:type l)
                                 implicit? (or (= ty :i32)
                                               (and (= ty :f64) (float? init)))]
                             (if implicit?
                               [(:name l) init]
                               [(:name l) :- ty init])))
        body-forms (if (seq let-pairs)
                     ;; Splice body-exprs into the let-body.
                     [(apply list 'wasm/let
                             (vec (mapcat emit-let-binding let-pairs))
                             body-exprs)]
                     body-exprs)]
    ;; Emit with `{:return ret}` — module->vs applies canonical elision
    ;; (drops :- :i32 default, drops the map entirely when empty) and
    ;; switches the head to wasm/defn / wasm/defn- based on export. The body
    ;; is spliced so multi-expr bodies need no explicit (wasm/do …).
    (apply list 'wasm/defn fname-sym {:return ret} param-forms body-forms)))

(defn- all-digits?
  "True when `s` is a non-empty string of only decimal digits. Avoids
   VS's `re-matches` / `number?` quirks — those don't behave the way
   a Clojure programmer would expect on numeric literals parsed from
   WAT text."
  [s]
  (and (string? s)
       (pos? (count s))
       (every? (fn [c]                                ;; c a char of s (UP1 A1)
                 (let [code (int c)]
                   (and (>= code 48) (<= code 57))))
               s)))

(defn- resolve-export-ref
  "Resolve an export reference (the `$sym-or-index` inside `(kind X)`)
   against the given kind-specific index→name map. WAT lets exports
   refer to either a named sym ($foo) or a positional index (0). When
   the ref is a numeric index, use the map. Otherwise pass through."
  [kind-str raw-str kind-maps]
  (cond
    (all-digits? raw-str)
    (let [submap (get kind-maps kind-str)
          idx-str raw-str]
      (or (get submap idx-str)
          (symbol (unmunge-name raw-str))))

    :else
    (symbol (unmunge-name raw-str))))

(defn- export->vs
  "(export \"name\" (<kind> $sym-or-idx)) → (wasm/export \"name\" [kind] sym).
   `kind` is func | global | memory | table. Func is the default and
   emits without the kind keyword; others are explicit.

   When the target references a positional index rather than a $name
   (e.g. `(memory 0)`, `(global 8)`), resolve it against `kind-maps`
   — a map {\"memory\" {0 'mem0}, \"global\" {8 'g8}, …} built by
   module->vs from the declared name positions."
  [form kind-maps]
  (let [public-name (second (nth form 1))
        target-ref  (nth form 2)
        kind-str    (head target-ref)
        raw-str     (atom-val (nth target-ref 1))
        sym         (resolve-export-ref kind-str raw-str kind-maps)]
    (case kind-str
      "func"   (list 'wasm/export public-name sym)
      "global" (list 'wasm/export public-name :global sym)
      "memory" (list 'wasm/export public-name :memory sym)
      "table"  (list 'wasm/export public-name :table  sym)
      (throw (ex-info (str "wat->vs: unsupported export kind " kind-str)
                      {:form form})))))

;; ---- W4 slice 3: module-level W2 — imports, types, tables, elems ---------

(defn- parse-memory-attrs
  "Parse the sequence of atoms following a memory decl — `$name N [M]
   [shared]` — into {:name sym :initial int :max int? :shared? bool}.
   Atoms come in as :atom tokens; we skip the name when present."
  [atoms]
  (let [skip-name? (and (seq atoms)
                        (= :atom (first (first atoms)))
                        (clojure.string/starts-with?
                          (or (atom-val (first atoms)) "") "$"))
        name-sym (when skip-name?
                   (symbol (unmunge-name (atom-val (first atoms)))))
        nums-and-tags (if skip-name? (rest atoms) atoms)
        all-strs (mapv atom-val nums-and-tags)
        shared?  (some #{"shared"} all-strs)
        nums     (filterv (fn [s] (and s (not= s "shared"))) all-strs)
        initial  (when (seq nums) (js/parseInt (nth nums 0) 10))
        max-     (when (> (count nums) 1) (js/parseInt (nth nums 1) 10))]
    {:name name-sym :initial initial :max max- :shared? (boolean shared?)}))

(defn- import->vs
  "Function or memory import. Forward forms:
     (import \"mod\" \"name\" (func $<mod>_<name> (param …)* (result …)?))
     (import \"env\" \"memory\" (memory $<mod>_memory N [M] [shared]))
   `keep-alias?`: a function import keeps its own `$alias` as `:as alias`
   (module->vs asks for it when one mod/name is imported more than once —
   each import is its own function index, called by its own name).
   `type-sigs`: a function import that names its signature by a type use
   alone, `(func $u.d1 (type $t3))` — wasm2wat's spelling — has no
   `(param …)` / `(result …)` to read; its [param types, result type or
   nil] is the func type's, from this map of type ref → signature
   (module->vs builds it, keyed by the type's `$name` and by its index)."
  [form keep-alias? type-sigs]
  (let [mod-str  (second (nth form 1))
        name-str (second (nth form 2))
        decl     (nth form 3)
        h        (head decl)]
    (cond
      (= h "func")
      (let [decl-parts (subvec decl 1)
            body       (if (and (seq decl-parts)
                                (= :atom (first (first decl-parts)))
                                (clojure.string/starts-with?
                                  (or (atom-val (first decl-parts)) "") "$"))
                         (rest decl-parts)
                         decl-parts)
            type-use (first (filter (fn [f] (= (head f) "type")) body))
            sig      (when (and type-use
                                (not (some (fn [f] (or (= (head f) "param") (= (head f) "result"))) body)))
                       (let [ref (atom-val (nth type-use 1))]
                         (or (get type-sigs ref)
                             (throw (ex-info (str "wat->vs: an import's type use names no func type: " ref)
                                             {:form form})))))
            param-types
            ;; A `(param …)` form may be one of:
            ;;   (param T)                  — anonymous, single type
            ;;   (param $name T)            — named, single type
            ;;   (param T1 T2 T3 …)         — anonymous, multi-type shorthand
            ;; The named-multi form `(param $n T1 T2)` is illegal in WAT.
            ;; Distinguish by whether the first atom starts with `$`.
            (if sig
              (first sig)
              (vec (mapcat
                    (fn [f]
                      (when (= (head f) "param")
                        (let [parts (rest f)
                              first-name? (and (seq parts)
                                               (vector? (first parts))
                                               (= :atom (first (first parts)))
                                               (clojure.string/starts-with?
                                                 (or (atom-val (first parts)) "")
                                                 "$"))
                              type-atoms (if first-name? (rest parts) parts)]
                          (mapv (fn [a] (type-from-atom (atom-val a)))
                                type-atoms))))
                    body)))
            rets     (vec (mapcat (fn [f] (when (= (head f) "result") (mapv (fn [a] (type-from-atom (atom-val a))) (rest f))))
                                  body))
            ret      (cond
                       sig         (second sig)
                       (seq rets)  (let [rt (result-type rets)] (when-not (= :none rt) rt))
                       :else       nil)]
        ;; Canonical form: `mod/name` as a single qualified sym; elide
        ;; `:- :i32` when return is the default; keep `:- :none` explicit
        ;; so void imports round-trip correctly.
        (let [qual-sym (symbol mod-str name-str)
              ret-kw   (or ret :none)
              alias-atom (when (and keep-alias? (seq decl-parts)
                                    (= :atom (first (first decl-parts))))
                           (atom-val (first decl-parts)))
              alias-tail (when (and alias-atom (clojure.string/starts-with? alias-atom "$"))
                           [:as (symbol (unmunge-name alias-atom))])]
          (cond
            (= :i32 ret-kw)
            (apply list 'wasm/import qual-sym param-types alias-tail)
            :else
            (apply list 'wasm/import qual-sym param-types :- ret-kw alias-tail))))

      (= h "memory")
      ;; `(memory $<alias> N [M] [shared])` — kernel modules use the
      ;; alias to dispatch loads/stores in multi-memory modules
      ;; (i32.load $data … vs $scratch …). Capture as :as <alias>
      ;; so the forward emit can recreate the memory binding.
      (let [decl-parts  (subvec decl 1)
            alias-atom  (when (and (seq decl-parts)
                                   (vector? (first decl-parts))
                                   (= :atom (first (first decl-parts)))
                                   (clojure.string/starts-with?
                                     (or (atom-val (first decl-parts)) "") "$"))
                          (atom-val (first decl-parts)))
            alias-sym   (when alias-atom
                          (symbol (unmunge-name alias-atom)))
            attrs (parse-memory-attrs (rest decl))
            initial (:initial attrs)
            max-    (:max attrs)
            shared? (:shared? attrs)
            qual-sym (symbol mod-str name-str)
            tail (cond-> []
                   true        (conj initial)
                   max-        (conj max-)
                   shared?     (conj :shared)
                   alias-sym   (concat [:as alias-sym]))]
        (apply list 'wasm/import qual-sym :memory tail))

      :else
      (throw (ex-info (str "wat->vs: unsupported import kind " h)
                      {:form form})))))

(defn- parse-struct-field [form]
  ;; (field $name T) or (field $name (mut T)) → [name :- T] / [name :- T :mut]
  (let [name-atom (atom-val (nth form 1))
        name-sym  (symbol (unmunge-name name-atom))
        [ty mut?] (parse-field-type (nth form 2))]
    (if mut?
      [name-sym :- ty :mut]
      [name-sym :- ty])))

(defn- struct-type-decl->vs
  ;; (type $T (struct (field $x i32) (field $y (mut i32)) …))
  [tname-sym struct-form]
  (let [field-forms (subvec struct-form 1)
        fields (mapv parse-struct-field field-forms)]
    (apply list 'wasm/struct-type tname-sym fields)))

(defn- array-type-decl->vs
  ;; (type $T (array T)) | (type $T (array (mut T)))
  [tname-sym array-form]
  (let [[ety mut?] (parse-field-type (nth array-form 1))]
    (if mut?
      (list 'wasm/array-type tname-sym :- ety :mut)
      (list 'wasm/array-type tname-sym :- ety))))

(defn- type-decl->vs
  "(type $T (func ...))   → (wasm/type T [Ts...] :- T)
   (type $T (struct ...)) → (wasm/struct-type T [f :- T] …)
   (type $T (array T))    → (wasm/array-type  T :- T [:mut])

   Handles anonymous types `(type (func …))` (post-comment-strip from
   foreign WAT `(type (;N;) (func …))`) by synthesizing `$t<name-idx>`."
  [form name-idx]
  (let [name-slot (nth form 1)
        has-name? (and (vector? name-slot)
                       (= :atom (first name-slot))
                       (clojure.string/starts-with?
                         (or (second name-slot) "") "$"))
        tname-sym  (if has-name?
                     (symbol (unmunge-name (atom-val name-slot)))
                     (symbol (str "t" name-idx)))
        body-form  (if has-name? (nth form 2) (nth form 1))
        inner-head (head body-form)]
    (cond
      (= inner-head "func")
      (let [body (subvec body-form 1)
            param-types
            (vec (mapcat
                  (fn [f]
                    (when (= (head f) "param")
                      (mapv parse-value-type (rest f))))
                  body))
            ret      (result-type (vec (mapcat (fn [f] (when (= (head f) "result") (mapv parse-value-type (rest f))))
                                               body)))]
        (list 'wasm/type tname-sym param-types :- ret))

      (= inner-head "struct")
      (struct-type-decl->vs tname-sym body-form)

      (= inner-head "array")
      (array-type-decl->vs tname-sym body-form)

      :else
      (throw (ex-info (str "wat->vs: unknown type decl inner " inner-head)
                      {:form form})))))

(defn- table-decl->vs
  "(table $name <size> funcref) → (wasm/table name <size> :funcref)"
  [form]
  (let [tname-atom (atom-val (nth form 1))
        size-atom  (atom-val (nth form 2))
        size       (js/parseInt size-atom 10)
        ;; elem kind is last atom — funcref / externref. We only
        ;; handle funcref in W2.
        tname-sym  (symbol (unmunge-name tname-atom))]
    (list 'wasm/table tname-sym size :funcref)))

(defn- elem-decl->vs
  "(elem (i32.const 0) $f1 $f2 …) → (wasm/elem <first-table> [f1 f2 …])
   The table is the module's first declared table (the forward
   emitter emits elems against the single table). If multiple tables
   are present, this is ambiguous — for now we assume a single table
   per module."
  [form first-table-name]
  (let [;; form[0] = (:atom "elem"); form[1] = (i32.const N); the
        ;; remaining entries are fn-sym atoms.
        fn-atoms (subvec form 2)
        fn-syms  (mapv (fn [a] (symbol (unmunge-name (atom-val a))))
                       fn-atoms)]
    (list 'wasm/elem first-table-name fn-syms)))

(defn- memory-decl->vs
  "(memory $name N [M] [shared]) → (wasm/memory name N [M] [:shared])
   Foreign wasm2wat output sometimes has no $name (just a comment
   index), so default to 'mem0 to satisfy the vs-to-wat requirement
   that the name be a symbol."
  [form]
  (let [attrs (parse-memory-attrs (rest form))
        name-sym (or (:name attrs) 'mem0)
        args (cond-> [name-sym (:initial attrs)]
               (:max attrs)     (conj (:max attrs))
               (:shared? attrs) (conj :shared))]
    (apply list 'wasm/memory args)))

(defn- global-decl->vs
  "(global $name T         (T.const N))  → (wasm/global name :- T N)
   (global $name (mut T)   (T.const N))  → (wasm/global name {:mut true} :- T N)

   When the source lacked a `$name` (foreign compilers routinely emit
   `(global (;N;) …)` where `(;N;)` is a block-comment index that
   tokenization strips), `name-idx` is used to synthesize `$g<idx>`.
   Call site: module->vs passes the positional index via map-indexed."
  [form name-idx]
  (let [name-slot (nth form 1)
        has-name? (and (vector? name-slot)
                       (= :atom (first name-slot))
                       (clojure.string/starts-with?
                         (or (second name-slot) "") "$"))
        ;; When the name slot is absent, form[1] is the type-form itself
        ;; (bare type atom or `(mut T)`). Shift our indices accordingly.
        name-sym  (if has-name?
                    (symbol (unmunge-name (atom-val name-slot)))
                    (symbol (str "g" name-idx)))
        ty-form   (if has-name? (nth form 2) (nth form 1))
        init-form (if has-name? (nth form 3) (nth form 2))
        [ty mut?]
        (cond
          (and (vector? ty-form) (= :atom (first ty-form)))
          [(type-from-atom (second ty-form)) false]

          (and (vector? ty-form) (= "mut" (head ty-form)))
          [(type-from-atom (atom-val (nth ty-form 1))) true]

          :else
          (throw (ex-info "unsupported global type shape" {:form form})))
        init-val  (parse-const-wat init-form)]
    ;; Canonical sugar: drop `:- :i32` (the default type). Non-i32
    ;; globals keep the explicit annotation.
    (let [i32? (= :i32 ty)]
      (cond
        (and mut? i32?)
        (list 'wasm/global name-sym {:mut true} init-val)

        mut?
        (list 'wasm/global name-sym {:mut true} :- ty init-val)

        i32?
        (list 'wasm/global name-sym init-val)

        :else
        (list 'wasm/global name-sym :- ty init-val)))))

(defn- tag-decl->vs
  "(tag $name (param T…)*) → (wasm/tag name [T…]). An anonymous tag is
   named `tag<idx>` (its position among the module's tags)."
  [form idx]
  (let [n         (count form)
        has-name? (and (> n 1)
                       (= :atom (first (nth form 1)))
                       (clojure.string/starts-with? (or (atom-val (nth form 1)) "") "$"))
        name-sym  (if has-name?
                    (symbol (unmunge-name (atom-val (nth form 1))))
                    (symbol (str "tag" idx)))
        params    (vec (mapcat
                        (fn [i]
                          (let [f (nth form i)]
                            (when-not (= "param" (head f))
                              (throw (ex-info (str "wat->vs: unsupported tag field " (head f))
                                              {:form form})))
                            ;; (param T…) or (param $p T)
                            (keep (fn [j]
                                    (let [a (nth f j)]
                                      (when-not (clojure.string/starts-with? (or (atom-val a) "") "$")
                                        (parse-value-type a))))
                                  (range 1 (count f)))))
                        (range (if has-name? 2 1) n)))]
    (list 'wasm/tag name-sym params)))

(defn- plain-ident?
  "True when `s` reads back as a plain unqualified symbol and munges
   reversibly: [A-Za-z_][A-Za-z0-9_?!*<>=+-]*. Used to name an anonymous
   func after its export."
  [s]
  (and (string? s)
       (pos? (count s))
       (let [ok? (fn [c first?]                        ;; c a char of s (UP1 A1)
                   (let [code (int c)]
                     (or (and (>= code 65) (<= code 90))
                         (and (>= code 97) (<= code 122))
                         (= c \_)
                         (and (not first?)
                              (or (and (>= code 48) (<= code 57))
                                  (contains? #{\- \? \! \* \< \> \= \+} c))))))]
         (and (ok? (nth s 0) true)
              (every? (fn [i] (ok? (nth s i) false)) (range 1 (count s)))))))

(defn- name-anonymous-funcs
  "Give every `(func …)` without a `$name` one, as module->vs needs a
   symbol per defn: its export's name when that is a plain identifier no
   other func or import uses (`(func (export \"tr\") …)` → `$tr`), else
   `f<k>` (k its position among the funcs), suffixed with `_` until free.
   An anonymous func is reachable only by index — never by a name in
   the text — so the name is the DSL's alone."
  [funcs taken0]
  (let [named? (fn [f] (and (> (count f) 1)
                            (= :atom (first (nth f 1)))
                            (clojure.string/starts-with? (or (atom-val (nth f 1)) "") "$")))]
    (loop [i 0, out [], taken taken0]
      (if (>= i (count funcs))
        out
        (let [f (nth funcs i)]
          (if (named? f)
            (recur (inc i) (conj out f) taken)
            (let [exp  (first (filter (fn [c] (and (vector? c) (= "export" (head c)))) (rest f)))
                  pub  (when exp (second (nth exp 1)))
                  base (if (and (plain-ident? pub) (not (contains? taken pub)))
                         pub
                         (str "f" i))
                  nm   (loop [s base] (if (contains? taken s) (recur (str s "_")) s))]
              (recur (inc i)
                     (conj out (into [(first f) [:atom (str "$" (t/munge-name (symbol nm)))]]
                                     (rest f)))
                     (conj taken nm)))))))))

(declare fixup-call-indirect-table)

(defn- sexpr-sig
  "[param count, result count, result type] of a func or function import from its
   declaration's children `parts`: its (param …) / (result …) forms, or a
   (type $t) use alone, through `type-sigs` (module->vs's). The result type is
   its one result's (nil for none or several)."
  [parts type-sigs]
  (let [ps (filter (fn [f] (= "param" (head f))) parts)
        rs (filter (fn [f] (= "result" (head f))) parts)
        tu (first (filter (fn [f] (= "type" (head f))) parts))]
    (if (and tu (empty? ps) (empty? rs))
      (let [s (get type-sigs (atom-val (nth tu 1)))
            r (when s (second s))]
        (when s
          [(count (first s))
           (cond
             (nil? r) 0
             (vector? r) (count r)
             :else 1)
           (when (keyword? r) r)]))
      (let [rc (reduce + 0 (map (fn [r] (dec (count r))) rs))]
        [(reduce + 0
                 (map (fn [p]
                        (let [xs (vec (rest p))]
                          (if (clojure.string/starts-with? (or (atom-val (nth xs
                                                                              0
                                                                              nil))
                                                               "") "$")
                            1
                            (count xs)))) ps))
         rc
         (when (= 1 rc)
           (parse-value-type (nth (first (filter (fn [r] (= 2 (count r))) rs)) 1)))]))))

(defn- data-decl->vs
  "(data $name? (memory M)? <offset>? \"bytes\"*) → (wasm/data name? {:memory M :offset <expr>}? \"bytes\"…): an
   active segment's offset (folded, or in `(offset …)`) read as a body form — `(i32.const 16)` → 16 — a passive one
   with no map; each string as written (its escapes kept), so vs-to-wat writes the same text. A memory by index is named
   through `memory-idx->name` (module->vs's)."
  [form memory-idx->name]
  (let [n         (count form)
        has-name? (and (> n 1) (= :atom (first (nth form 1)))
                       (clojure.string/starts-with? (or (atom-val (nth form 1)) "") "$"))
        parts     (subvec form (if has-name? 2 1))
        mem-form  (first (filter (fn [p] (= "memory" (head p))) parts))
        off-form  (first (filter (fn [p] (and (sexpr-list? p) (not= "memory" (head p)))) parts))
        off-expr  (when off-form (if (= "offset" (head off-form)) (nth off-form 1) off-form))
        mem-ref   (when mem-form (atom-val (nth mem-form 1)))
        opts      (cond-> {}
                    mem-ref  (assoc :memory (or (get memory-idx->name mem-ref) (symbol (unmunge-name mem-ref))))
                    off-expr (assoc :offset (body-form->vs off-expr)))]
    (apply list 'wasm/data
           (concat (when has-name? [(symbol (unmunge-name (atom-val (nth form 1))))])
                   (when (seq opts) [opts])
                   (map second (filter (fn [p] (= :string (first p))) parts))))))

(defn- start->vs
  "(start $f) → (wasm/start f); `(start N)` names function N of the index space (imports first) through
   `func-idx->name` (module->vs's)."
  [form func-idx->name]
  (let [ref (atom-val (nth form 1))]
    (list 'wasm/start (or (get func-idx->name ref) (symbol (unmunge-name ref))))))

(defn- module->vs
  ;; (module <field>*). `opts` {:faithful? true} — see func->vs;
  ;; {:best-effort? true} — the best-effort reading (the best-effort atom).
  [form opts]
  (reset! best-effort (boolean (:best-effort? opts)))
  (let [fields    (vec (rest form))
        imports   (filterv (fn [f] (= (head f) "import")) fields)
        types     (filterv (fn [f] (= (head f) "type"))   fields)
        memories  (filterv (fn [f] (= (head f) "memory")) fields)
        globals   (filterv (fn [f] (= (head f) "global")) fields)
        tables    (filterv (fn [f] (= (head f) "table"))  fields)
        elems     (filterv (fn [f] (= (head f) "elem"))   fields)
        tags      (filterv (fn [f] (= (head f) "tag"))    fields)
        datas     (filterv (fn [f] (= (head f) "data"))   fields)
        starts    (filterv (fn [f] (= (head f) "start"))  fields)
        ;; mod/name pairs imported more than once: each such import keeps
        ;; its own `$alias` (import->vs `:as`) — two function indices.
        ;; a string key, length-prefixed (a set of [mod name] vectors missed
        ;; an equal vector here — MEASURED, the twice-imported pair was not
        ;; found)
        import-key (fn [f] (let [m (second (nth f 1))]
                             (str (count m) ":" m (second (nth f 2)))))
        dup-import-keys
        (loop [i 0, seen #{}, dups #{}]
          (if (>= i (count imports))
            dups
            (let [k (import-key (nth imports i))]
              (recur (inc i) (conj seen k) (if (contains? seen k) (conj dups k) dups)))))
        ;; every name a func can be called by — the anonymous funcs are
        ;; named clear of them
        taken-names
        (into (set (keep (fn [f] (let [a (atom-val (nth f 1 nil))]
                                   (when (and a (clojure.string/starts-with? a "$"))
                                     (unmunge-name a))))
                         (filterv (fn [f] (= (head f) "func")) fields)))
              (keep (fn [imp] (let [d (nth imp 3)
                                    a (when (= "func" (head d)) (atom-val (nth d 1 nil)))]
                                (when (and a (clojure.string/starts-with? a "$"))
                                  (unmunge-name a))))
                    imports))
        func-idxs (filterv (fn [i] (= "func" (head (nth fields i)))) (range (count fields)))
        funcs     (name-anonymous-funcs (mapv (fn [i] (nth fields i)) func-idxs)
                                        taken-names)
        ;; A func's exports that sit AT the func — its inline `(export "x")`
        ;; and the module-level `(export "x" (func $f))` fields right after
        ;; it (vs-to-wat's own layout) — stay on its defn: `wasm/defn`, with
        ;; `{:export "x"}` when x is not the func's own name. The export
        ;; then keeps its place after the func — the export section's
        ;; order. A func's second such export becomes a module-level
        ;; `(wasm/export …)`.
        following-exports
        (fn [i]
          (let [fid (atom-val (nth (nth fields i) 1))]
            (loop [j (inc i), js []]
              (let [e (nth fields j nil)]
                (if (and e fid
                         (= "export" (head e))
                         (= "func" (head (nth e 2)))
                         (= fid (atom-val (nth (nth e 2) 1))))
                  (recur (inc j) (conj js j))
                  js)))))
        ;; per func (aligned with `funcs`): the public names exported at it
        at-func-exports
        (mapv (fn [k]
                (let [f (nth funcs k)]
                  (into (mapv (fn [c] (second (nth c 1)))
                              (filterv (fn [c] (and (vector? c) (= (head c) "export"))) (rest f)))
                        (map (fn [j] (second (nth (nth fields j) 1)))
                             (following-exports (nth func-idxs k))))))
              (range (count funcs)))
        consumed-export-idxs
        (set (mapcat following-exports func-idxs))
        exported-at-func
        (set (keep (fn [k] (when (seq (nth at-func-exports k))
                             (unmunge-name (atom-val (nth (nth funcs k) 1)))))
                   (range (count funcs))))
        extra-at-func-exports
        (vec (mapcat (fn [k]
                       (map (fn [pub] [[:atom "export"] [:string pub] [[:atom "func"] (nth (nth funcs k) 1)]])
                            (rest (nth at-func-exports k))))
                     (range (count funcs))))
        exports   (into (vec (keep (fn [i]
                                         (let [f (nth fields i)]
                                           (when (and (= "export" (head f))
                                                      (not (contains? consumed-export-idxs i)))
                                             f)))
                                       (range (count fields))))
                        extra-at-func-exports)

        ;; func type ref → [param types, result type or nil]: an import
        ;; that names its signature by a type use alone (wasm2wat writes
        ;; `(import "u" "d1" (func $u.d1 (type $t3)))`) reads it here, by
        ;; the type's `$name` or by its index
        type-sigs
        (loop [i 0, m {}]
          (if (>= i (count types))
            m
            (let [t (nth types i)
                  d (lifted-or-unknown t (fn [] (type-decl->vs t i)))
                  a (atom-val (nth t 1))]
              (recur (inc i)
                     (if (= 'wasm/type (first d))
                       (let [sig [(nth d 2) (when-not (= :none (nth d 4)) (nth d 4))]]
                         (cond-> (assoc m (str i) sig)
                           (and a (clojure.string/starts-with? a "$")) (assoc a sig)))
                       m)))))
        import-forms (mapv (fn [imp] (lifted-or-unknown
                                       imp (fn [] (import->vs imp (contains? dup-import-keys (import-key imp)) type-sigs))))
                           imports)
        ;; every callee's operand and result counts, by the name a call
        ;; writes, before any func body is read (stack-arity)
        _ (reset! call-sigs
                  (into (into {}
                              (keep (fn [imp]
                                      (let [d (nth imp 3)
                                            a (when (= "func" (head d)) (atom-val (nth d 1 nil)))]
                                        (when (and a (clojure.string/starts-with? a "$"))
                                          [a (sexpr-sig (drop 2 d) type-sigs)])))
                                    imports))
                        (keep (fn [f] (let [a (atom-val (nth f 1))]
                                        (when a [a (sexpr-sig (drop 2 f) type-sigs)])))
                              funcs)))
        tag-forms    (vec (map-indexed (fn [i tg] (lifted-or-unknown tg (fn [] (tag-decl->vs tg i)))) tags))
        memory-forms (mapv (fn [m] (lifted-or-unknown m (fn [] (memory-decl->vs m)))) memories)
        ;; Positional indexes for anonymous globals / types — foreign
        ;; compilers routinely omit `$name`, leaving us to synthesize
        ;; `$g<idx>` / `$t<idx>` so referents have something to bind to.
        global-forms (vec (map-indexed
                            (fn [i g] (lifted-or-unknown g (fn [] (global-decl->vs g i))))
                            globals))
        ;; Map from unmunged callee sym (what body-form->vs produces)
        ;; back to the qualified `mod/name` form. Forward emits the
        ;; import call as `$<mod>_<name>` which unmunges to `<mod>_<name>`
        ;; → we need to rewrite that back to `<mod>/<name>`.
        ;; Hand-written WAT may also use a bespoke local alias (e.g.
        ;; `(import "atomics" "store32" (func $atomic_store …))`) —
        ;; add that alias to the map too.
        import-call-map
        (reduce (fn [m [imp raw]]
                  (if-not (= 'wasm/import (first imp))
                    m                                    ;; an import the best-effort reading kept as its WAT
                  ;; imp is the DSL form produced by import->vs. It's
                  ;; one of the canonical shapes:
                  ;;   (wasm/import mod/name [types])        — i32 return
                  ;;   (wasm/import mod/name [types] :- ret) — explicit
                  ;;   (wasm/import mod/name :memory N …)    — memory
                  ;; In every shape, (nth imp 1) is the qualified sym.
                  (let [qual     (nth imp 1)
                        mod-str  (namespace qual)
                        name-str (name qual)
                        canonical (symbol (str mod-str "_" name-str))
                        ;; raw = (import "mod" "name" (<kind> $alias ...))
                        decl      (nth raw 3)
                        alias-atom (when (= (head decl) "func")
                                     (first (subvec decl 1)))
                        alias-sym (when (and alias-atom
                                             (vector? alias-atom)
                                             (= :atom (first alias-atom))
                                             (clojure.string/starts-with?
                                               (or (second alias-atom) "") "$"))
                                    (symbol (unmunge-name (second alias-atom))))]
                    ;; an import that keeps its alias (`:as`) is called by it
                    (if (contains? dup-import-keys (import-key raw))
                      m
                      (-> m
                          (assoc canonical qual)
                          (cond-> alias-sym (assoc alias-sym qual)))))))
                {}
                (map vector import-forms imports))
        type-forms   (vec (map-indexed
                            (fn [i t] (lifted-or-unknown t (fn [] (type-decl->vs t i))))
                            types))
        table-forms  (mapv (fn [t] (lifted-or-unknown t (fn [] (table-decl->vs t)))) tables)
        ;; First table name — used to fix up the single-table
        ;; (wasm/elem …) and (wasm/call-indirect …) forms that WAT doesn't
        ;; attach a table to when only one is present.
        first-table-sym
        (when (seq tables)
          (symbol (unmunge-name (atom-val (nth (first tables) 1)))))

        elem-forms
        (mapv (fn [e] (lifted-or-unknown e (fn [] (elem-decl->vs e first-table-sym)))) elems)

        ;; Only func exports participate in the auto-export fold onto
        ;; their defn — a module-level `(export "f" (func $f))` of a func
        ;; with no inline export. Globals / memories / tables are always
        ;; emitted as explicit (wasm/export "name" :kind sym) forms.
        auto-export-candidate?
        (fn [e]
          (let [name-str (second (nth e 1))
                target-ref (nth e 2)
                kind-str (head target-ref)
                ref-sym  (unmunge-name (atom-val (nth target-ref 1)))]
            (and (= "func" kind-str) (= name-str ref-sym)
                 (not (contains? exported-at-func ref-sym)))))
        ;; The export section's order is the text's order of its exports. A
        ;; folded export is written at its func (vs-to-wat puts it right after
        ;; the func) and an explicit one after every func, so the fold is
        ;; taken only when that layout keeps the text's order, or when the
        ;; unfolded layout does not keep it either. MEASURED 2026-10-19:
        ;; vs_kernel.wat lists its five exports in one block before its funcs,
        ;; `eval` first and defined last; folded, the round trip wrote eval's
        ;; export last and its bytes DIFFERED from the original's
        ;; (toolchain/wat-roundtrip).
        export-order
        (vec (mapcat (fn [f]
                       (cond
                         (= "func" (head f))   (keep (fn [c] (when (and (vector? c) (= (head c) "export"))
                                                               (second (nth c 1))))
                                                     (rest f))
                         (= "export" (head f)) [(second (nth f 1))]
                         :else                 nil))
                     fields))
        laid-out
        (fn [fold?]
          (let [folded (if fold?
                         (set (keep (fn [e] (when (auto-export-candidate? e) (second (nth e 1)))) exports))
                         #{})]
            (vec (concat
                  (mapcat (fn [k]
                            (let [p  (first (nth at-func-exports k))
                                  nm (unmunge-name (atom-val (nth (nth funcs k) 1)))]
                              (cond p                     [p]
                                    (contains? folded nm) [nm]
                                    :else                 nil)))
                          (range (count funcs)))
                  (keep (fn [e] (when-not (and fold? (auto-export-candidate? e)) (second (nth e 1)))) exports)))))
        fold-exports? (or (= (laid-out true) export-order) (not= (laid-out false) export-order))
        auto-export? (fn [e] (and fold-exports? (auto-export-candidate? e)))
        auto-exported
        (reduce
         (fn [acc e]
           (if (auto-export? e)
             (conj acc (unmunge-name (atom-val (nth (nth e 2) 1))))
             acc))
         #{}
         exports)
        faithful? (:faithful? opts)
        fn-forms
        (mapv
         (fn [k]
           (let [f          (nth funcs k)
                 raw        (lifted-or-unknown f (fn [] (func->vs f opts)))]
            (if (= 'wasm/unknown-op (first raw))
             raw                                 ;; a func the best-effort reading kept as its WAT
             (let [
                 ;; raw shape: (wasm/defn fname {:return ret} params body-form*)
                 fname      (nth raw 1)
                 fopts      (nth raw 2)
                 params     (nth raw 3)
                 body-forms (drop 4 raw)     ;; sequence of body exprs
                 fname-wat  (atom-val (nth f 1))
                 clean-name (unmunge-name fname-wat)
                 ;; the (first) export at the func, when it has one
                 inline-pub (first (nth at-func-exports k))
                 exported?  (or (some? inline-pub) (contains? auto-exported clean-name))
                 head       (if exported? 'wasm/defn 'wasm/defn-)
                 ;; Canonical opts: drop the default :return :i32.
                 ;; :export is implied by the head (wasm/defn vs wasm/defn-)
                 ;; unless the wire name is not the fn's own.
                 opts'      (cond-> fopts
                              (= :i32 (:return fopts)) (dissoc :return)
                              true                      (dissoc :export)
                              (and inline-pub (not= inline-pub clean-name))
                              (assoc :export inline-pub))
                 ;; Post-parse fixups on each body expr: rewrite
                 ;; call-indirect placeholder + imported-fn call heads,
                 ;; then hoist (wasm/when c (wasm/return v)) sequences out of
                 ;; tail-position cond :else bodies.
                 ;;
                 ;; NOTE: `try-loop-sugar` used to collapse the canonical
                 ;; (wasm/let [bindings] (wasm/block $B (wasm/loop $L (wasm/br-if $B c)
                 ;; … (wasm/br $L)))) shape into Clojure-idiom
                 ;; (wasm/loop [bindings] (wasm/cond c (wasm/nop) :else
                 ;; (wasm/recur …))). It's intentionally OFF here — the
                 ;; forward emit of the sugared form produces a
                 ;; `(loop (if c (then nop) (else body (br $L))))`
                 ;; shape that differs textually from the canonical
                 ;; block+loop+br_if emit, so applying the sugar
                 ;; unilaterally broke the (vs-to-wat (wat->vs f)) ≡ f
                 ;; round-trip fixpoint on every kernel module. Keep
                 ;; the raw shape through on reverse; source writers
                 ;; that prefer the sugar can still use `(wasm/loop
                 ;; [bindings] …)` in hand-written VS (that path
                 ;; round-trips within its own shape).
                 body-count (count body-forms)
                 body-fixed
                 (vec (map-indexed
                       (fn [idx b]
                         (let [piped (-> b
                                         (fixup-call-indirect-table first-table-sym)
                                         (fixup-import-calls import-call-map))]
                           ;; Only the final body form is in fn tail
                           ;; position — hoist returns only there. (Not in
                           ;; the faithful ingest: a hoisted return is no
                           ;; longer a `return` instruction.)
                           (if (and (= idx (dec body-count)) (not faithful?))
                             (hoist-returns piped)
                             piped)))
                       body-forms))]
             (if (seq opts')
               (apply list head fname opts' params body-fixed)
               (apply list head fname        params body-fixed))))))
         (range (count funcs)))
        ;; Keep every export that ISN'T in the auto-exported set — so
        ;; globals/memories/tables ALL pass through as explicit, and
        ;; any func export whose wire name doesn't match the defn's
        ;; local name also stays explicit.
        custom-exports
        (filterv (fn [e] (not (auto-export? e))) exports)
        ;; Position → name maps for exports that reference by index.
        ;; Keys are STRINGS (not numbers) because VS's numeric parsing
        ;; interop is fiddly; we get the raw index as a string from
        ;; the WAT tokenizer and look it up directly.
        named-at         (fn [forms] (into {} (keep identity
                                                    (map-indexed
                                                      (fn [i x] (when (symbol? (nth x 1 nil)) [(str i) (nth x 1)]))
                                                      forms))))
        memory-idx->name (named-at memory-forms)
        global-idx->name (named-at global-forms)
        table-idx->name  (named-at table-forms)
        ;; the function index space, imports first, by the names the module's calls use: `(start N)`'s, and an
        ;; export's `(func N)` (wasm2wat writes every export by index — MEASURED 2026-10-19 on the spec testsuite's
        ;; i32.wast, `(export "add" (func 0))` read back as `(export "add" (func $0))`, which no wabt assembles)
        func-idx->name (into {} (map-indexed
                                  (fn [i nm] [(str i) nm])
                                  (concat (keep (fn [imp]
                                                  (let [d (nth imp 3)]
                                                    (when (= "func" (head d))
                                                      (symbol (str (second (nth imp 1)) "/" (second (nth imp 2)))))))
                                                imports)
                                          (map (fn [f] (symbol (unmunge-name (atom-val (nth f 1))))) funcs))))
        export-kind-maps {"func"   func-idx->name
                          "memory" memory-idx->name
                          "global" global-idx->name
                          "table"  table-idx->name}
        custom-export-forms (mapv (fn [e] (lifted-or-unknown e (fn [] (export->vs e export-kind-maps))))
                                  custom-exports)
        start-forms (mapv (fn [st] (lifted-or-unknown st (fn [] (start->vs st func-idx->name)))) starts)
        data-forms  (mapv (fn [d] (lifted-or-unknown d (fn [] (data-decl->vs d memory-idx->name)))) datas)]
    ;; Canonical: emit `(wasm/module …)` with no placeholder name. The
    ;; forward parser accepts both `(wasm/module body…)` and
    ;; `(wasm/module some-name body…)`; WAT emission discards the name
    ;; either way, so the reverse picks the shorter form.
    (apply list 'wasm/module
           (concat type-forms import-forms memory-forms global-forms
                   table-forms elem-forms tag-forms
                   fn-forms custom-export-forms start-forms data-forms))))

(defn- form-some?
  "True when `pred` holds for `form` or for any form inside it (lists and
   vectors walked). Read-only: the fixups below rebuild only a form that
   has something to rewrite, and share every other one (a rebuilt node
   is kept until the process exits; see the tokenizer's note)."
  [pred form]
  (cond
    (pred form) true
    (seq? form) (loop [xs form]
                  (cond (empty? xs) false
                        (form-some? pred (first xs)) true
                        :else (recur (rest xs))))
    (vector? form) (let [n (count form)]
                     (loop [i 0]
                       (cond (>= i n) false
                             (form-some? pred (nth form i)) true
                             :else (recur (inc i)))))
    :else false))

(defn- call-indirect-placeholder? [x] (= x '_CALL_INDIRECT_TABLE))

(defn- fixup-call-indirect-table
  "Walk a VS body form, replacing the `_CALL_INDIRECT_TABLE` placeholder
   with the module's first table name. Pure structural rewrite."
  [form table-sym]
  (cond
    (= form '_CALL_INDIRECT_TABLE)
    table-sym

    (not (form-some? call-indirect-placeholder? form))
    form

    (seq? form)
    (apply list (map (fn [x] (fixup-call-indirect-table x table-sym)) form))

    (vector? form)
    (mapv (fn [x] (fixup-call-indirect-table x table-sym)) form)

    :else form))

(defn- fixup-import-calls
  "Walk a VS body form, rewriting `(<unmunged-import-sym> args...)`
   call heads to their qualified `mod/name` form.

   `import-map` is {unmunged-wat-sym → qualified-sym}, e.g.
     {env_log → env/log, math_sqrt → math/sqrt}.

   We only rewrite the HEAD of a seq call, never a value position —
   so the structural walk is: if `form` is a seq whose first element
   is in `import-map`, replace the head with the mapped qualified
   symbol. Otherwise recurse into children. A form with no such call
   inside it is returned as it is (form-some?)."
  [form import-map]
  (cond
    (not (form-some? (fn [f] (and (seq? f) (contains? import-map (first f)))) form))
    form

    (seq? form)
    (let [h (first form)
          rewritten-h (or (get import-map h) h)
          recursed-children (map (fn [x] (fixup-import-calls x import-map))
                                 (rest form))]
      (apply list rewritten-h recursed-children))

    (vector? form)
    (mapv (fn [x] (fixup-import-calls x import-map)) form)

    :else form))

;; ============================================================================
;; W5 slice 8f reverse: detect (wasm/let … (wasm/block $B (wasm/loop $L …)) post) and
;; collapse into (wasm/loop [bindings] …) + (wasm/recur …)
;; ============================================================================

(defn- let-form? [x]
  (and (seq? x) (= 'wasm/let (first x))))

(defn- block-form? [x]
  (and (seq? x) (= 'wasm/block (first x))))

(defn- loop-form? [x]
  (and (seq? x) (= 'wasm/loop (first x))))

(defn- set!-form? [x]
  (and (seq? x) (= 'wasm/set! (first x)) (= 3 (count x))))

(defn- br-form? [x]
  (and (seq? x) (= 'wasm/br (first x)) (= 2 (count x))))

(defn- br-if-form?
  "Void (wasm/br-if $L cond) — count = 3 — OR value-returning
   (wasm/br-if $L val cond) — count = 4."
  [x]
  (and (seq? x) (= 'wasm/br-if (first x))
       (or (= 3 (count x)) (= 4 (count x)))))

(defn- let-bindings->names
  "Works on either:
     [n1 :- t1 i1 n2 :- t2 i2 …]    — fully annotated
     [n1 i1 n2 i2 …]                 — sugared (i32 inferred)
     mixed                            — per-binding either shape
   Returns [n1 n2 …]."
  [bindings]
  (loop [i 0, names []]
    (cond
      (>= i (count bindings)) names
      (= :- (nth bindings (inc i) nil))
      (recur (+ i 4) (conj names (nth bindings i)))
      :else
      (recur (+ i 2) (conj names (nth bindings i))))))

(defn- split-recur-tail
  "If `body` ends with
     (wasm/set! b_1 v_1) … (wasm/set! b_k v_k) (wasm/br <loop-label>)
   where the set! targets are exactly `binding-names` (as a SET — any
   order accepted), return [non-recur-prefix recur-values] with
   `recur-values` reordered to match `binding-names`. Otherwise nil.

   Order-insensitive so that clang-emitted loops — whose set!
   sequencing follows register-allocator choices, not the binding-
   vector order — still collapse to (wasm/recur …)."
  [body binding-names loop-label]
  (let [n (count body)
        last-expr (when (pos? n) (nth body (dec n)))]
    (when (and last-expr
               (br-form? last-expr)
               (= loop-label (nth last-expr 1)))
      (let [k (count binding-names)
            set-start (- n 1 k)]
        (when (>= set-start 0)
          (let [set-slice (subvec (vec body) set-start (dec n))]
            (when (every? set!-form? set-slice)
              (let [set-names (mapv (fn [s] (nth s 1)) set-slice)]
                ;; Each binding must have exactly one matching set!.
                (when (= (set set-names) (set binding-names))
                  (when (= (count set-names) k)
                    (let [name->val
                          (loop [i 0, acc {}]
                            (if (>= i k)
                              acc
                              (let [s (nth set-slice i)]
                                (recur (inc i)
                                       (assoc acc (nth s 1) (nth s 2))))))]
                      [(subvec (vec body) 0 set-start)
                       (mapv (fn [nm] (get name->val nm))
                             binding-names)])))))))))))

(defn- partition-leading-br-ifs
  "Walk `body` from the front, collecting (wasm/br-if <break-label> cond)
   forms. Returns [break-conds remaining-body]."
  [body break-label]
  (loop [bs body, conds []]
    (let [h (first bs)]
      (if (and h (br-if-form? h) (= break-label (nth h 1)))
        (recur (rest bs) (conj conds (nth h 2)))
        [conds (vec bs)]))))

(defn- references-label?
  "True if `expr` anywhere contains a (wasm/br <label>) or
   (wasm/br-if <label> …) or (wasm/br-table … <label> …). Used to decide
   whether a loop transformation is safe — if the body has mid-flow
   jumps to the break label, we don't collapse."
  [expr label]
  (cond
    (not (seq? expr)) false
    :else
    (let [h (first expr)]
      (cond
        (and (= 'wasm/br h) (= 2 (count expr)))
        (= (nth expr 1) label)

        (and (= 'wasm/br-if h) (or (= 3 (count expr)) (= 4 (count expr))))
        (or (= (nth expr 1) label)
            ;; scan every position after the label for nested refs
            (some (fn [sub] (references-label? sub label))
                  (drop 2 expr)))

        (and (= 'wasm/br-table h) (= 4 (count expr)))
        (or (some (fn [l] (= l label)) (nth expr 1))
            (= (nth expr 2) label)
            (references-label? (nth expr 3) label))

        :else
        (some (fn [c] (references-label? c label)) (rest expr))))))

(declare try-loop-sugar map-kids)

(defn- split-recur-tail-when
  "Like split-recur-tail but the tail is (wasm/br-if <loop-label> cond)
   instead of a bare (wasm/br <loop-label>).

   If `body` ends with
     (wasm/set! b_1 v_1) … (wasm/set! b_k v_k) (wasm/br-if <loop-label> <cond>)
   and the set! targets equal `binding-names` as a set (any order),
   return [prefix recur-values cond] with recur-values reordered to
   match binding-names. Otherwise nil.

   The tail branches back to the loop WHEN cond is true; otherwise
   falls through. Produces a (wasm/when cond (wasm/recur …)) wrapper in
   the collapsed form."
  [body binding-names loop-label]
  (let [n (count body)
        last-expr (when (pos? n) (nth body (dec n)))]
    (when (and last-expr
               (br-if-form? last-expr)
               (= loop-label (nth last-expr 1)))
      (let [k (count binding-names)
            set-start (- n 1 k)
            cond-expr (nth last-expr 2)]
        (when (>= set-start 0)
          (let [set-slice (subvec (vec body) set-start (dec n))]
            (when (every? set!-form? set-slice)
              (let [set-names (mapv (fn [s] (nth s 1)) set-slice)]
                (when (= (set set-names) (set binding-names))
                  (when (= (count set-names) k)
                    (let [name->val
                          (loop [i 0, acc {}]
                            (if (>= i k)
                              acc
                              (let [s (nth set-slice i)]
                                (recur (inc i)
                                       (assoc acc (nth s 1) (nth s 2))))))]
                      [(subvec (vec body) 0 set-start)
                       (mapv (fn [nm] (get name->val nm))
                             binding-names)
                       cond-expr])))))))))))

(defn- collect-br-targets
  "Walk `expr` and return a set of all symbols used as targets of
   (wasm/br …), (wasm/br-if …), or (wasm/br-table …). Used by block-loop
   collapse transforms to verify that a body's branches only exit
   via the expected labels (no escapes to other scopes)."
  [expr]
  (loop [stack (list expr), out #{}]
    (if (empty? stack)
      out
      (let [f (first stack)
            rest-stack (rest stack)]
        (cond
          (not (seq? f))
          (recur rest-stack out)

          (and (= 'wasm/br (first f)) (= 2 (count f)))
          (recur (conj rest-stack (nth f 1))
                 (conj out (nth f 1)))

          (and (= 'wasm/br-if (first f))
               (or (= 3 (count f)) (= 4 (count f))))
          (recur (concat (drop 2 f) rest-stack)
                 (conj out (nth f 1)))

          (and (= 'wasm/br-table (first f)) (= 4 (count f)))
          (let [labels-vec (nth f 1)
                dflt (nth f 2)
                idx-expr (nth f 3)]
            (recur (concat (seq labels-vec) (list dflt idx-expr) rest-stack)
                   (into (conj out dflt) labels-vec)))

          :else
          (recur (concat (rest f) rest-stack) out))))))

(defn- fold-guards-into-cond
  "Given `body-forms` (a vector of statements, some of which are
   (wasm/br-if <break-label> cond-expr)) and a `tail` expression to
   land at the end (typically `(wasm/recur)` or a nested loop), build
   a right-associated form where RUNS of consecutive (wasm/br-if
   break-label c) become a single (wasm/cond c1 nil … cN nil :else
   <rest>) — cond dispatching on exit conditions, matching the
   user's framing that 'cond is a multi-level exit.' Non-br-if
   statements accumulate as (wasm/do …).

   Example:
     body = [(br-if L c1) (br-if L c2) s1 s2]
     tail = <loop-form>
     → (wasm/cond
         c1   nil
         c2   nil
         :else (wasm/do s1 s2 <loop-form>))

     body = [s0 (br-if L c1) s1 s2]
     tail = (wasm/recur)
     → (wasm/do s0
             (wasm/cond
               c1    nil
               :else (wasm/do s1 s2 (wasm/recur))))"
  [body-forms break-label tail]
  (let [guard?
        (fn [f]
          (and (seq? f)
               (= 'wasm/br-if (first f))
               (= 3 (count f))
               (= break-label (nth f 1))))
        ;; Partition body-forms into runs. Each run is
        ;; {:kind :guards/:stmts :items [...]}.
        groups
        (loop [i 0, curr nil, acc []]
          (if (>= i (count body-forms))
            (if curr (conj acc curr) acc)
            (let [f (nth body-forms i)
                  kind (if (guard? f) :guards :stmts)]
              (cond
                (nil? curr)
                (recur (inc i) {:kind kind :items [f]} acc)

                (= (:kind curr) kind)
                (recur (inc i)
                       (update curr :items conj f)
                       acc)

                :else
                (recur (inc i)
                       {:kind kind :items [f]}
                       (conj acc curr))))))
        do-splice
        (fn [new-forms existing]
          (cond
            (and (seq? existing) (= 'wasm/do (first existing)))
            (apply list 'wasm/do (concat new-forms (rest existing)))
            :else
            (apply list 'wasm/do (concat new-forms [existing]))))]
    ;; Fold groups right-to-left into the accumulated tail. Style
    ;; split: single-guard runs → (wasm/when (wasm/not c) tail) — reads
    ;; cleanly as "skip if c". Multi-guard runs → (wasm/cond c1 nil …
    ;; :else tail) — flatter than deeply nested when-nots.
    (loop [j (dec (count groups))
           acc tail]
      (if (< j 0)
        acc
        (let [g (nth groups j)]
          (cond
            (and (= :guards (:kind g)) (= 1 (count (:items g))))
            (let [br (first (:items g))
                  cnd (nth br 2)]
              (recur (dec j)
                     (list 'wasm/when (list 'wasm/not cnd) acc)))

            (= :guards (:kind g))
            (let [clauses (mapcat (fn [br] [(nth br 2) nil])
                                  (:items g))]
              (recur (dec j)
                     (apply list 'wasm/cond
                            (concat clauses [:else acc]))))

            :else
            (recur (dec j) (do-splice (:items g) acc))))))))

(defn- sequence-form-body-split
  "If `form` is a body-bearing sequence form, return
   [head body-vec reconstruct-fn] where:
     - head   = the tokens before the body (`'wasm/do` for do,
                `['wasm/block lbl]` for block, etc.)
     - body-vec = vector of body forms
     - reconstruct-fn [new-body-vec] → new-form
   Returns nil for non-body-bearing forms.

   Recognizes:
     (wasm/do    body…)              head = [wasm/do]
     (wasm/block $L body…)           head = [wasm/block $L]
     (wasm/loop  $L body…)           head = [wasm/loop $L]
     (wasm/loop  [bindings] body…)   head = [wasm/loop [binds]]
     (wasm/when  cond body…)         head = [wasm/when cond]
     (wasm/let   [bindings] body…)   head = [wasm/let  [binds]]"
  [form]
  (when (seq? form)
    (let [h (first form)
          n (count form)]
      (cond
        (and (= 'wasm/do h) (>= n 2))
        [[h] (vec (drop 1 form))
         (fn [nb] (apply list h nb))]

        (and (or (= 'wasm/block h) (= 'wasm/loop h) (= 'wasm/let h))
             (>= n 3))
        (let [label-or-bindings (nth form 1)]
          [[h label-or-bindings] (vec (drop 2 form))
           (fn [nb] (apply list h label-or-bindings nb))])

        (and (= 'wasm/when h) (>= n 3))
        (let [cnd (nth form 1)]
          [[h cnd] (vec (drop 2 form))
           (fn [nb] (apply list h cnd nb))])

        :else nil))))

(def ^:private no-fall-through-heads
  ;; vs.wasm.transpile's no-fall-through-ops, by DSL head: the forms its
  ;; parse-let / parse-do skip, walking a body back, to type the body by its
  ;; last value
  '#{wasm/br wasm/br-if wasm/br-table wasm/return wasm/unreachable wasm/set! wasm/set-all!
     wasm/i32-store wasm/i32-store8 wasm/i32-store16 wasm/i64-store wasm/i64-store8
     wasm/i64-store16 wasm/i64-store32 wasm/f32-store wasm/f64-store wasm/memory-copy
     wasm/memory-fill wasm/global-set wasm/atomic-store wasm/atomic-fence wasm/v128-store
     wasm/struct-set wasm/array-set wasm/nop wasm/drop wasm/throw})

(declare body-void?)

(defn- dsl-void?
  "True when vs-to-wat types `form` void, read off its shape and conservatively:
   a call, typed by its callee, reads as valued."
  [form]
  (and (seq? form)
       (let [h (first form)
             n (count form)]
         (cond
           (= 'wasm/when h) true
           (and (= 'wasm/if h) (= :- (nth form 1 nil))) (= :none (nth form 2 nil))
           (and (= 'wasm/if h) (= 4 n)) (and (body-void? [(nth form 2)]) (body-void? [(nth form 3)]))
           (and (= 'wasm/block h) (> n 1) (symbol? (nth form 1)) (not= :- (nth form 2 nil))) true
           (= 'wasm/do h) (body-void? (rest form))
           (and (= 'wasm/let h) (> n 2) (vector? (nth form 1))) (body-void? (drop 2 form))
           :else false))))

(declare body-void?)

(defn- values-group
  "A body of a func or block with k > 1 results (multi-value): its last k forms written out as one `(wasm/values …)`,
   which vs-to-wat emits without the drops a body's non-final values get — when each is plainly one value (a literal, a
   local, a valued `wasm/` form that is no block, branch or store); otherwise the body as it is."
  [forms k]
  (let [v (vec forms)
        n (count v)
        one? (fn [f] (or (number? f) (symbol? f)
                         (and (seq? f) (symbol? (first f)) (= "wasm" (namespace (first f)))
                              (not (contains? no-fall-through-heads (first f)))
                              (not (contains? '#{wasm/block wasm/loop wasm/if wasm/when wasm/let wasm/do wasm/values
                                                 wasm/unknown-op wasm/try-table}
                                              (first f)))
                              (not (dsl-void? f)))))]
    (if (or (< k 2) (< n k) (not (every? one? (subvec v (- n k)))))
      v
      (conj (subvec v 0 (- n k)) (apply list 'wasm/values (subvec v (- n k)))))))

(defn- body-void?
  "True when vs-to-wat types the body `forms` void, as its parse-let does: walked
   back past the no-fall-through forms, the last other one is void, or none is
   left. A trailing `(wasm/return v)` reads as valued (vs-to-wat types a return by
   its operand)."
  [forms]
  (let [v (vec forms)]
    (and (pos? (count v))
         (loop [i (dec (count v))]
           (if (< i 0)
             true
             (let [f (nth v i)]
               (cond
                 (and (seq? f) (= 'wasm/return (first f)) (> (count f) 1)) false
                 (and (seq? f) (contains? no-fall-through-heads (first f))) (recur (dec i))
                 :else (dsl-void? f))))))))

(defn- do-sets-to-let-once
  "Single-node rewrite. Given a body-bearing form whose body is
   `[form-1 … form-N]` with some (wasm/set! <sym> <expr>) forms and a
   final form that is NOT a (wasm/set! …), partition the leading
   forms into alternating runs of :sets / :other and fold:
     - each :sets run becomes a (wasm/let [b1 v1 …] inner) wrapper
       around the accumulated tail.
     - each :other run accumulates as a sequence of forms either
       spliced into the host's body or wrapped in (wasm/do …).

   Fires on (wasm/do …), (wasm/block $L …), (wasm/loop $L …), and
   (wasm/loop [bindings] …).

   Example (wasm/do):
     (wasm/do (wasm/set! x 1) (op) (wasm/set! y 2) last)
   → (wasm/do (wasm/let [x 1] (wasm/do (op) (wasm/let [y 2] last))))
     simplified (wasm/let's body is the do):
   → (wasm/let [x 1] (wasm/do (op) (wasm/let [y 2] last)))

   Example (wasm/block):
     (wasm/block M a b (wasm/set! i v) (wasm/set! j w) last)
   → (wasm/block M a b (wasm/let [i v j w] last))
     ;; a, b kept as block body direct children; set! run folds
     ;; into a single (wasm/let …) form that replaces the rest.

   Soundness: vswat lets are mutable (underlying WAT locals are
   mutable), let bindings are sequential L→R, identical to
   do+set! semantics. After the let exits, any shadowed outer
   binding reappears — safe only when no outer code reads the
   shadowed var. In tail-position use (cond :else / when body /
   defn body) nothing reads the shadow.

   A :sets run with duplicate LHSes is kept as a straight sequence
   (not folded into a let) — Clojure allows same-name in one let
   but the result is ugly and bug-prone.

   `types` is the defn's declared locals ({sym type}, declared-locals-step):
   a folded set! of a local declared other than :i32 binds `x :- T v` —
   bare, `[x v]` reads as an i32 binding, and an i64 local's
   `(wasm/set! big 99)` became `[big 99]`, which vs-to-wat refused (`local big
   declared with conflicting types`, g-rt-let-binding-sugar-mixed).

   A run folds only where vs-to-wat re-emits the let as the sets it came from
   (wat->vs: VS-authored WAT passes through unchanged): every target one of
   the defn's let-bound locals, `names` (a let binding a param's name would
   declare a second local), no init a zero (the emitter elides one —
   zero-or-typed-const?), and the let void (body-void?): a valued let with an
   init emits inside `(block (result T) …)`. MEASURED: the parity driver's L3b
   twins, valued fns, folded their leading sets into such lets and re-emitted
   them in a block. A form with no run that folds is returned unchanged.

   Non-matching or trailing-set! shapes returned unchanged."
  [types names form]
  (if-let [[head body-vec reconstruct] (sequence-form-body-split form)]
    (let [n (count body-vec)
          ;; In a (wasm/loop …) body, a (wasm/set! x v) followed by more
          ;; body (including (wasm/recur)) must NOT be folded into
          ;; (wasm/let [x v] rest) — the set!'s effect needs to persist
          ;; across loop iterations, but a let binding goes out of
          ;; scope at the recur point and the outer x reappears
          ;; unchanged. Detectable statically: if the containing
          ;; form is a loop, OR the body contains a (wasm/recur …)
          ;; at any depth, keep the set! form.
          loop-head? (and (sequential? head) (= 'wasm/loop (first head)))
          contains-recur?
          (letfn [(scan [f]
                    (cond
                      (and (seq? f) (= 'wasm/recur (first f))) true
                      (coll? f) (some scan f)
                      :else false))]
            (some scan body-vec))]
      (if (or (< n 2) loop-head? contains-recur?)
        form
        (let [set!? (fn [f]
                      (and (seq? f)
                           (= 'wasm/set! (first f))
                           (= 3 (count f))
                           (symbol? (nth f 1))))
              last-idx (dec n)
              last-form (nth body-vec last-idx)]
          (if (set!? last-form)
            form
            (let [prefix (subvec body-vec 0 last-idx)
                  groups
                  (loop [i 0, curr nil, acc []]
                    (if (>= i (count prefix))
                      (if curr (conj acc curr) acc)
                      (let [f (nth prefix i)
                            kind (if (set!? f) :sets :other)]
                        (cond
                          (nil? curr)
                          (recur (inc i) {:kind kind :items [f]} acc)

                          (= (:kind curr) kind)
                          (recur (inc i)
                                 (update curr :items conj f)
                                 acc)

                          :else
                          (recur (inc i)
                                 {:kind kind :items [f]}
                                 (conj acc curr))))))
                  ;; a run folds over `acc` (everything after it, folded) when
                  ;; the let it builds re-emits as its sets (the docstring)
                  foldable-over?
                  (fn [g acc]
                    (and (= :sets (:kind g))
                         (let [lhses (mapv (fn [s] (nth s 1))
                                           (:items g))]
                           (and (= (count (set lhses)) (count lhses))
                                (every? (fn [x] (contains? names x)) lhses)))
                         (not (some (fn [s] (zero-or-typed-const? (nth s 2))) (:items g)))
                         (body-void? [acc])))
                  do-splice
                  (fn [new-forms existing]
                    (cond
                      (and (seq? existing) (= 'wasm/do (first existing)))
                      (apply list 'wasm/do (concat new-forms (rest existing)))
                      :else
                      (apply list 'wasm/do (concat new-forms [existing]))))
                  ;; [the fold, how many runs folded]
                  fold
                  (loop [j (dec (count groups))
                         acc last-form
                         k 0]
                    (if (< j 0)
                      [acc k]
                      (let [g (nth groups j)]
                        (if (foldable-over? g acc)
                          (let [bindings
                                (vec (mapcat
                                       (fn [s]
                                         (let [x (nth s 1)
                                               t (get types x)]
                                           (if (and t (not= :i32 t))
                                             [x :- t (nth s 2)]
                                             [x (nth s 2)])))
                                       (:items g)))]
                            (recur (dec j)
                                   (list 'wasm/let bindings acc)
                                   (inc k)))
                          (recur (dec j)
                                 (do-splice (:items g) acc)
                                 k)))))]
              (if (pos? (nth fold 1))
                (let [folded (nth fold 0)]
                  ;; Reconstruct. For (wasm/do …) hosts, if the fold
                  ;; result is itself a (wasm/do …), splice to avoid
                  ;; (wasm/do (wasm/do …)). For (wasm/block …) / (wasm/loop …),
                  ;; the fold result goes in as a single-form body.
                  (cond
                    (and (= 'wasm/do (first head))
                         (seq? folded)
                         (= 'wasm/do (first folded)))
                    folded

                    (= 'wasm/do (first head))
                    folded

                    :else
                    ;; Block / loop host: body becomes the single
                    ;; folded form.
                    (reconstruct [folded])))
                form))))))
    form))

(defn- loop-tail->recur-form
  "Given a loop-body vector and `loop-label`, if the body ends with:
     (wasm/br <loop-label>)          → returns [body-without-tail '(wasm/recur)]
     (wasm/br-if <loop-label> cond)  → returns [body-without-tail
                                             (list 'wasm/when cond '(wasm/recur))]
   Otherwise returns nil."
  [body loop-label]
  (let [n (count body)]
    (when (pos? n)
      (let [last-expr (nth body (dec n))
            prefix (subvec body 0 (dec n))]
        (cond
          (and (seq? last-expr)
               (= 'wasm/br (first last-expr))
               (= 2 (count last-expr))
               (= loop-label (nth last-expr 1)))
          [prefix '(wasm/recur)]

          (and (seq? last-expr)
               (= 'wasm/br-if (first last-expr))
               (= 3 (count last-expr))
               (= loop-label (nth last-expr 1)))
          [prefix (list 'wasm/when (nth last-expr 2) '(wasm/recur))]

          :else nil)))))

(defn- collapse-block-loop-until
  "Pattern:
     (wasm/block $L
       pre-form-1 … pre-form-K
       (wasm/loop $N loop-body…))
   where:
     - Exactly ONE immediate child of the block is a (wasm/loop $N …)
       — no code AFTER the loop inside the block.
     - Pre-forms can be anything, but $L is referenced ONLY via
       (wasm/br-if $L c) (no bare (wasm/br $L) in pre-forms).
     - Loop body's br/br-if/br-table targets ⊆ {$L, $N}.
     - Loop body ends with (wasm/br $N) or (wasm/br-if $N cond).
     - Loop body contains at least one (wasm/br-if $L c) OR the loop
       tail is (wasm/br-if $N cond) — otherwise the loop is infinite
       and the rewrite isn't meaningful.

   Rewrite to:
     (wasm/do
       <pre-loop-non-guards>
       <leading-guards-folded-as-nested-when-nots around>
       (wasm/loop []
         <loop-body-with-br-if-$L-as-when-nots-and-recur-at-tail>))
   Multiple pre-loop forms produce a wasm/do wrapper; single form just
   the loop. Leading (wasm/br-if $L c_i) guards on the block body
   convert to `(wasm/when (wasm/not c_i) …)` chains around the rest.

   Returns the rewritten form or nil if preconditions fail."
  [form]
  (when (and (seq? form)
             (= 'wasm/block (first form))
             (>= (count form) 3))
    (let [break-label (nth form 1)
          block-body (vec (drop 2 form))
          ;; Find the loop. Must be the LAST form in the block body.
          n (count block-body)
          last-form (nth block-body (dec n))]
      (when (and (seq? last-form)
                 (= 'wasm/loop (first last-form))
                 (>= (count last-form) 3)
                 (symbol? (nth last-form 1)))
        (let [loop-label (nth last-form 1)
              loop-body (vec (drop 2 last-form))
              tail-split (loop-tail->recur-form loop-body loop-label)]
          (when tail-split
            (let [[loop-body-prefix recur-form] tail-split
                  block-pre-forms (subvec block-body 0 (dec n))
                  ;; Safety: pre-forms may contain $L references ONLY via
                  ;; leading (wasm/br-if $L c) guards at the DIRECT block
                  ;; level. Any $L reference nested inside a pre-form
                  ;; (e.g. `(wasm/when c (wasm/br $L))`, `(wasm/block M … (wasm/br $L))`)
                  ;; would become a dangling reference after we drop the
                  ;; block wrapper. Check via full-tree references-label?
                  ;; for each pre-form that ISN'T a leading (br-if $L c)
                  ;; guard.
                  unsafe-pre-forms?
                  (some (fn [e]
                          (let [is-leading-guard?
                                (and (seq? e)
                                     (= 'wasm/br-if (first e))
                                     (= 3 (count e))
                                     (= break-label (nth e 1)))]
                            ;; Guards have their cond expr which shouldn't
                            ;; reference break-label either (self-ref
                            ;; would be nonsense), so check cond too when
                            ;; it's a guard, and the WHOLE form otherwise.
                            (if is-leading-guard?
                              (references-label? (nth e 2) break-label)
                              (references-label? e break-label))))
                        block-pre-forms)
                  ;; The same in the loop body: fold-guards-into-cond turns
                  ;; only TOP-LEVEL (wasm/br-if $L c) statements into exits;
                  ;; a $L reference nested in a statement — `(wasm/when c
                  ;; (wasm/br $L))`, vec.wat's vec_relaxed_slot_for (br $found)
                  ;; inside a (then …) — would outlive the block it names
                  ;; (vs-to-wat: `wasm/br: unknown label`). Such a loop is not
                  ;; this sugar's to collapse: decline, and the block + loop
                  ;; round-trip as written (g-rt-collapse-declines-mid-body-br).
                  unsafe-loop-forms?
                  (some (fn [e]
                          (if (and (seq? e)
                                   (= 'wasm/br-if (first e))
                                   (= 3 (count e))
                                   (= break-label (nth e 1)))
                            (references-label? (nth e 2) break-label)
                            (references-label? e break-label)))
                        loop-body-prefix)
                  ;; Loop body (prefix before tail recur) target set.
                  loop-targets
                  (reduce (fn [acc e] (into acc (collect-br-targets e)))
                          #{}
                          loop-body-prefix)
                  allowed #{break-label loop-label}
                  loop-targets-ok?
                  (every? (fn [t] (contains? allowed t)) loop-targets)
                  ;; Nontrivial rewrite check: either the loop body has a
                  ;; (wasm/br-if $L c) exit OR the tail is (br-if $N c)
                  ;; (conditional continue, so the loop naturally
                  ;; terminates without a $L exit).
                  tail-is-conditional?
                  (and (seq? recur-form) (= 'wasm/when (first recur-form)))
                  has-break-in-body?
                  (some (fn [e]
                          (and (seq? e)
                               (= 'wasm/br-if (first e))
                               (= 3 (count e))
                               (= break-label (nth e 1))))
                        loop-body-prefix)
                  meaningful? (or has-break-in-body? tail-is-conditional?)]
              (when (and (not unsafe-pre-forms?)
                         (not unsafe-loop-forms?)
                         loop-targets-ok?
                         meaningful?)
                (let [rewritten-loop-body
                      (fold-guards-into-cond
                        loop-body-prefix break-label recur-form)
                      new-loop (list 'wasm/loop [] rewritten-loop-body)
                      ;; Now build the outer: pre-forms, then the loop,
                      ;; with any leading (wasm/br-if $L c) guards lifted to
                      ;; (wasm/when (wasm/not c) …) around the rest.
                      outer-body (conj (vec block-pre-forms) new-loop)
                      folded-outer (fold-guards-into-cond
                                     (subvec (vec outer-body) 0 (dec (count outer-body)))
                                     break-label
                                     (nth outer-body (dec (count outer-body))))]
                  ;; fold-guards-into-cond returns a single expression.
                  folded-outer)))))))))

(declare translate-escape-form translate-escape-sequence)

(defn- translate-escape-form
  "Walk `form`, rewriting (wasm/br …) / (wasm/br-if …) per `label-map`
   (a map from label symbol → target, where target is either
   a keyword tag like :exit-L OR `(wasm/recur)` for loop-continue).

   Recurses into nested structural forms (wasm/let / wasm/do / wasm/when /
   wasm/if / wasm/cond) so buried br's inside let bodies etc. get
   translated. Non-structural forms (calls, set!, atomic) pass
   through unchanged.

   Companion `translate-escape-sequence` handles the sequence
   case where a (wasm/br-if …) in the middle of a body splits the
   remaining forms into an exit-vs-continue dispatch."
  [form label-map]
  (cond
    (not (seq? form)) form
    (empty? form)     form

    :else
    (let [h (first form)]
      (cond
        ;; (wasm/br $L) — unconditional.
        (and (= 'wasm/br h) (= 2 (count form)))
        (let [target (nth form 1)
              v (get label-map target)]
          (cond
            (nil? v) form                  ; unknown label: keep as-is
            (= v :recur) '(wasm/recur)
            :else v))                       ; keyword tag

        ;; (wasm/br-if $L c) — conditional. At a "single-form" site
        ;; (inside an if/cond branch etc.) we emit `(wasm/when c
        ;; <target>)`; in a sequence the splitter handles it.
        (and (= 'wasm/br-if h) (= 3 (count form)))
        (let [target (nth form 1)
              cond-expr (nth form 2)
              v (get label-map target)]
          (cond
            (nil? v) form
            (= v :recur) (list 'wasm/when cond-expr '(wasm/recur))
            :else (list 'wasm/when cond-expr v)))

        ;; (wasm/br-table [l0 l1 … l{n-1}] l_def idx) — multi-way
        ;; branch (from C `switch`). Dispatch via (wasm/case idx …)
        ;; when every label resolves to a target via label-map.
        (and (= 'wasm/br-table h) (= 4 (count form))
             (vector? (nth form 1))
             (symbol? (nth form 2))
             (every? (fn [l] (contains? label-map l)) (nth form 1))
             (contains? label-map (nth form 2)))
        (let [labels (nth form 1)
              default (nth form 2)
              idx-expr (nth form 3)
              resolve (fn [l]
                        (let [v (get label-map l)]
                          (if (= v :recur) '(wasm/recur) v)))]
          (apply list 'wasm/case idx-expr
                 (concat
                   (mapcat (fn [i l] [i (resolve l)])
                           (range (count labels))
                           labels)
                   [(resolve default)])))

        ;; (wasm/let [bindings] body…) — recurse into body.
        (and (= 'wasm/let h) (>= (count form) 3) (vector? (nth form 1)))
        (let [bindings (nth form 1)
              body (vec (drop 2 form))
              translated (translate-escape-sequence body label-map)]
          (list 'wasm/let bindings translated))

        ;; (wasm/do form1 form2 …) — sequence.
        (and (= 'wasm/do h) (>= (count form) 2))
        (translate-escape-sequence (vec (rest form)) label-map)

        ;; (wasm/when cond body…) — cond guards body, body is a sequence.
        (and (= 'wasm/when h) (>= (count form) 3))
        (let [cond-expr (nth form 1)
              body (vec (drop 2 form))
              translated (translate-escape-sequence body label-map)]
          (list 'wasm/when cond-expr translated))

        ;; (wasm/if c t e) — translate both branches.
        (and (= 'wasm/if h) (= 4 (count form)))
        (list 'wasm/if
              (nth form 1)
              (translate-escape-form (nth form 2) label-map)
              (translate-escape-form (nth form 3) label-map))

        ;; (wasm/cond t1 v1 t2 v2 …) — translate clause values.
        (and (= 'wasm/cond h))
        (let [pairs (partition 2 (rest form))]
          (apply list 'wasm/cond
                 (mapcat (fn [pr]
                           (let [t (first pr)
                                 v (nth pr 1)]
                             [t (translate-escape-form v label-map)]))
                         pairs)))

        ;; Any other form (call, set!, etc.) — assume it contains no
        ;; br/br-if that we care about. Pass through.
        :else form))))

(defn- translate-escape-sequence
  "Translate a VECTOR of body forms. If a (wasm/br-if $L c) appears
   mid-sequence with $L in `label-map`, it splits the body:
     before + (cond c tag :else rest)
   where `rest` is the translated remainder. For :recur targets,
   uses (wasm/do (wasm/when c (wasm/recur)) rest) — recur on true, fall
   through to rest on false.

   An unconditional (wasm/br $L) mid-sequence makes the rest
   unreachable, so we drop it."
  [forms label-map]
  (cond
    (empty? forms) nil
    (= 1 (count forms)) (translate-escape-form (nth forms 0) label-map)

    :else
    (let [f (nth forms 0)
          rest-forms (subvec forms 1)]
      (cond
        ;; Unconditional (wasm/br $L) — rest is unreachable.
        (and (seq? f)
             (= 'wasm/br (first f))
             (= 2 (count f))
             (contains? label-map (nth f 1)))
        (translate-escape-form f label-map)

        ;; (wasm/br-if $L c) — split the sequence.
        (and (seq? f)
             (= 'wasm/br-if (first f))
             (= 3 (count f))
             (contains? label-map (nth f 1)))
        (let [target (nth f 1)
              cond-expr (nth f 2)
              v (get label-map target)
              rest-translated (translate-escape-sequence rest-forms label-map)]
          (cond
            (= v :recur)
            ;; If c true: recur. Else: run rest.
            (list 'wasm/do (list 'wasm/when cond-expr '(wasm/recur)) rest-translated)

            (keyword? v)
            (list 'wasm/cond cond-expr v :else rest-translated)

            :else
            ;; Unknown label — pass through unchanged, continue.
            (let [f' (translate-escape-form f label-map)]
              (cond
                (and (seq? rest-translated) (= 'wasm/do (first rest-translated)))
                (apply list 'wasm/do f' (rest rest-translated))
                :else
                (list 'wasm/do f' rest-translated)))))

        :else
        (let [f' (translate-escape-form f label-map)
              rest-translated (translate-escape-sequence rest-forms label-map)]
          (cond
            (and (seq? rest-translated) (= 'wasm/do (first rest-translated)))
            (apply list 'wasm/do f' (rest rest-translated))
            :else
            (list 'wasm/do f' rest-translated)))))))

(defn- collapse-L-M-N-pattern
  "Extension 3 — the L-M-N multi-level escape pattern.

   Pattern:
     (wasm/block $L
       (wasm/br-if $L c_i)*                ; zero or more leading guards
       (wasm/block $M (wasm/loop $N loop-body))
       post-L-form*)                     ; zero or more post-M forms

   Preconditions:
     - The M-block contains EXACTLY ONE child (the loop).
     - Loop body ends with (wasm/br $N) or (wasm/br-if $N cond).
     - Loop body's br/br-if/br-table targets ⊆ {$L, $M, $N}.
     - Leading guards are direct (wasm/br-if $L c) children of L-block,
       with no $L refs inside c.
     - Post-L-forms have no $L or $M references anywhere.

   Rewrite:
     <fold-guards-into-cond L-guards
       (wasm/let [tag <translated-loop>]
         (wasm/when (= tag :exit-M) <post-L-as-do>))>

   where translated-loop:
     (wasm/loop [] <loop-body translated with {L :exit-L, M :exit-M,
                                            N :recur}>)

   Returns the rewritten form or nil if the shape doesn't match."
  [form]
  (when (and (seq? form)
             (= 'wasm/block (first form))
             (>= (count form) 3))
    (let [l-label (nth form 1)
          l-body (vec (drop 2 form))
          n (count l-body)
          ;; Partition l-body: leading guards + one M-block + post-L forms.
          split-lead
          (loop [i 0, guards []]
            (if (>= i n)
              nil
              (let [e (nth l-body i)]
                (cond
                  (and (seq? e)
                       (= 'wasm/br-if (first e))
                       (= 3 (count e))
                       (= l-label (nth e 1)))
                  (recur (inc i) (conj guards e))

                  (and (seq? e)
                       (= 'wasm/block (first e))
                       (= 3 (count e))
                       (symbol? (nth e 1)))
                  {:guards guards :m-block e :m-idx i}

                  :else nil))))]
      (when split-lead
        (let [{:keys [guards m-block m-idx]} split-lead
              m-label (nth m-block 1)
              m-body (vec (drop 2 m-block))
              post-l-forms (subvec l-body (inc m-idx))]
          (when (and (= 1 (count m-body))
                     ;; M contains only the loop.
                     (let [mbf (nth m-body 0)]
                       (and (seq? mbf)
                            (= 'wasm/loop (first mbf))
                            (>= (count mbf) 3)
                            (symbol? (nth mbf 1)))))
            (let [loop-form (nth m-body 0)
                  n-label (nth loop-form 1)
                  raw-loop-body (vec (drop 2 loop-form))
                  ;; Unwrap a single (wasm/do …) wrapper if present.
                  loop-body
                  (if (and (= 1 (count raw-loop-body))
                           (seq? (nth raw-loop-body 0))
                           (= 'wasm/do (first (nth raw-loop-body 0))))
                    (vec (rest (nth raw-loop-body 0)))
                    raw-loop-body)
                  ;; Collect br-targets across the full loop body.
                  loop-targets
                  (reduce (fn [acc e] (into acc (collect-br-targets e)))
                          #{}
                          loop-body)
                  allowed #{l-label m-label n-label}
                  loop-targets-ok?
                  (every? (fn [t] (contains? allowed t)) loop-targets)
                  guards-clean?
                  (every? (fn [g]
                            (not (references-label? (nth g 2) l-label)))
                          guards)
                  post-clean?
                  (every? (fn [e]
                            (and (not (references-label? e l-label))
                                 (not (references-label? e m-label))))
                          post-l-forms)
                  ;; Must have at least one $L OR $M reference in the
                  ;; loop body — otherwise there's no tagged escape
                  ;; to differentiate.
                  has-l-ref? (contains? loop-targets l-label)
                  has-m-ref? (contains? loop-targets m-label)]
              (when (and loop-targets-ok?
                         guards-clean?
                         post-clean?
                         has-l-ref?
                         has-m-ref?)
                (let [label-map {l-label :exit-L
                                 m-label :exit-M
                                 n-label :recur}
                      translated-loop-inner
                      (translate-escape-sequence loop-body label-map)
                      new-loop
                      (list 'wasm/loop [] translated-loop-inner)
                      post-expr
                      (cond
                        (empty? post-l-forms) nil
                        (= 1 (count post-l-forms)) (first post-l-forms)
                        :else (apply list 'wasm/do post-l-forms))
                      wrapped
                      (if post-expr
                        (list 'wasm/let ['tag new-loop]
                              (list 'wasm/when
                                    (list 'wasm/= 'tag :exit-M)
                                    post-expr))
                        new-loop)]
                  (if (empty? guards)
                    wrapped
                    (fold-guards-into-cond
                      (vec guards) l-label wrapped)))))))))))

(defn- exit-tag-for
  "Convention: label sym `B2` → keyword `:exit-B2`. Used by the
   generalized scope collapser to give each escape label a distinct
   post-loop dispatch value."
  [sym]
  (keyword (str "exit-" (name sym))))

(defn- unwrap-nested-single-child-blocks
  "Descend through (wasm/block $L1 (wasm/block $L2 … (wasm/block $Lk <final>)))
   where each block has EXACTLY ONE child, returning
   [label-chain final-form]. The label-chain is [$L1 $L2 … $Lk] in
   outer-to-inner order; final-form is whatever the innermost block
   contains (typically a loop but could be anything).

   Empty label-chain + original form returned if the first form
   isn't a single-child block."
  [form]
  (loop [chain [], cur form]
    (if (and (seq? cur)
             (= 'wasm/block (first cur))
             (= 3 (count cur))
             (symbol? (nth cur 1)))
      (recur (conj chain (nth cur 1)) (nth cur 2))
      [chain cur])))

;; ============================================================================
;; Level 3d — Tag-translate (Ramsey-style recursive scope translation)
;; ============================================================================
;;
;; Full recursive CFG→structured translation. Every scope body becomes a
;; single expression that returns either `:continue` (natural completion)
;; or an `:exit-<label>` tag (escaped to a named outer scope). Tags
;; propagate through sequence elements via let-threading; consumers at
;; outer scopes cond-dispatch on them.
;;
;; Core invariant: translate-body-tagged(body, label-map) produces an
;; expression whose value is either :continue or one of the keyword
;; tags in label-map's values. The caller treats :continue as "this
;; sub-expr finished normally — keep going" and any tag as "escape
;; with this identity — stop and propagate."
;;
;; Mutually recursive:
;;   tag-translate-form — dispatches on form kind
;;   tag-translate-scope — handles (wasm/block $L …) / (wasm/loop $L …)
;;   tag-translate-body — handles a sequence of statements with tag
;;                        threading and (br / br-if) interception

(declare tag-translate-form tag-translate-scope tag-translate-body)

(defn- form-has-tag-escape?
  "True if `form` can evaluate to a non-:continue tag given the
   current `label-map`. Two detection paths, both needed:

   (1) Pre-translation: form has (wasm/br $X) / (wasm/br-if $X c) /
       (wasm/br-table …$X… …) where X is in label-map.
   (2) Post-translation: form has a keyword :exit-<label> appearing
       anywhere in its tree, where that keyword matches one of the
       values in label-map. This catches the case where an inner
       scope was already tag-translated and may produce an outer tag
       via its own let-if wrapping — the br forms are gone but the
       keyword remains."
  [form label-map]
  (let [target-tags (set (filter keyword? (vals label-map)))
        refs (collect-br-targets form)
        any-br-ref? (some (fn [r] (contains? label-map r)) refs)]
    (or any-br-ref?
        (loop [stack (list form)]
          (cond
            (empty? stack) false
            :else
            (let [f (first stack) rs (rest stack)]
              (cond
                (and (keyword? f) (contains? target-tags f)) true
                (coll? f) (recur (concat (seq f) rs))
                :else (recur rs))))))))

(defn- tag-translate-body
  "Translate `body-vec` (a vector of statements) into a single
   expression whose value is :continue (natural completion) or a
   keyword tag from `label-map`.

   Each statement either escapes (br / br-if targeting label-map)
   or runs-and-continues. Escapes short-circuit; running-statements
   thread :continue forward."
  [body-vec label-map]
  (cond
    (empty? body-vec) :continue
    (= 1 (count body-vec))
    (tag-translate-stmt-tail (first body-vec) label-map)

    :else
    (tag-translate-stmt-with-rest
      (first body-vec)
      (vec (rest body-vec))
      label-map)))

(defn- tag-translate-stmt-tail
  "Translate the LAST statement in a body. No `rest` to thread to;
   the statement's own value is the body's value."
  [stmt label-map]
  (cond
    ;; (wasm/br $X) — unconditional escape; emit tag/recur directly.
    (and (seq? stmt) (= 'wasm/br (first stmt)) (= 2 (count stmt))
         (contains? label-map (nth stmt 1)))
    (let [v (get label-map (nth stmt 1))]
      (if (= v :recur) '(wasm/recur) v))

    ;; (wasm/br-if $X c) — tail: (if c tag :continue) semantics.
    (and (seq? stmt) (= 'wasm/br-if (first stmt)) (= 3 (count stmt))
         (contains? label-map (nth stmt 1)))
    (let [target (nth stmt 1)
          cnd (nth stmt 2)
          v (get label-map target)]
      (cond
        (= v :recur)
        ;; At tail: (when c (recur)) — if c, recur; else loop falls out.
        ;; Loop wrapper treats non-recur completion as :continue.
        (list 'wasm/when cnd '(wasm/recur))

        :else
        ;; At tail: (if c v :continue). No rest to run.
        (list 'wasm/if cnd v :continue)))

    ;; (wasm/br-table [l0 l1 … l{n-1}] l_def idx) — multi-way branch
    ;; (from C `switch`). Each label becomes its tag from label-map;
    ;; the index dispatches via (wasm/case idx 0 t0 1 t1 … default).
    ;; If any label isn't in label-map, bail (leave form unchanged).
    ;; Rest is dead after a br_table (branch is unconditional once
    ;; the index is computed).
    (and (seq? stmt) (= 'wasm/br-table (first stmt)) (= 4 (count stmt))
         (vector? (nth stmt 1))
         (symbol? (nth stmt 2))
         (every? (fn [l] (contains? label-map l)) (nth stmt 1))
         (contains? label-map (nth stmt 2)))
    (let [labels (nth stmt 1)
          default (nth stmt 2)
          idx-expr (nth stmt 3)
          label->target (fn [l]
                          (let [v (get label-map l)]
                            (if (= v :recur) '(wasm/recur) v)))]
      (apply list 'wasm/case idx-expr
             (concat
               (mapcat (fn [i l] [i (label->target l)])
                       (range (count labels))
                       labels)
               [(label->target default)])))

    :else
    ;; Regular statement at tail.
    (let [stmt' (tag-translate-form stmt label-map)]
      (if (form-has-tag-escape? stmt' label-map)
        ;; stmt' might return a tag; thread it as the body's value.
        stmt'
        ;; No escape — run stmt, return :continue.
        (list 'wasm/do stmt' :continue)))))

(defn- tag-translate-stmt-with-rest
  "Translate `stmt` knowing there's `rest-vec` after it. Threads tag."
  [stmt rest-vec label-map]
  (cond
    ;; (wasm/br $X) — unconditional; rest is dead.
    (and (seq? stmt) (= 'wasm/br (first stmt)) (= 2 (count stmt))
         (contains? label-map (nth stmt 1)))
    (let [v (get label-map (nth stmt 1))]
      (if (= v :recur) '(wasm/recur) v))

    ;; (wasm/br-if $X c) — conditional; split body here.
    (and (seq? stmt) (= 'wasm/br-if (first stmt)) (= 3 (count stmt))
         (contains? label-map (nth stmt 1)))
    (let [target (nth stmt 1)
          cnd (nth stmt 2)
          v (get label-map target)
          rest-translated (tag-translate-body rest-vec label-map)]
      (cond
        (= v :recur)
        ;; (when c (recur)) then continue to rest.
        ;; If c true: recur (exits this call).
        ;; If c false: when returns nil, continue to rest.
        (list 'wasm/do (list 'wasm/when cnd '(wasm/recur)) rest-translated)

        :else
        ;; (cond c v :else rest). If c → tag. Else → run rest.
        (list 'wasm/cond cnd v :else rest-translated)))

    ;; (wasm/br-table …) — unconditional multi-way. Rest is dead.
    ;; Same dispatch as in the tail case; delegate.
    (and (seq? stmt) (= 'wasm/br-table (first stmt)) (= 4 (count stmt))
         (vector? (nth stmt 1))
         (symbol? (nth stmt 2))
         (every? (fn [l] (contains? label-map l)) (nth stmt 1))
         (contains? label-map (nth stmt 2)))
    (tag-translate-stmt-tail stmt label-map)

    :else
    ;; Regular statement. Translate first, then decide threading.
    (let [stmt' (tag-translate-form stmt label-map)
          rest-translated (tag-translate-body rest-vec label-map)]
      (if (form-has-tag-escape? stmt' label-map)
        ;; stmt' may produce a tag — thread it.
        ;; (let [t stmt'] (if (= t :continue) rest-translated t))
        (list 'wasm/let ['t stmt']
              (list 'wasm/if (list 'wasm/= 't :continue)
                    rest-translated
                    't))
        ;; No escape — just sequence.
        (cond
          (and (seq? rest-translated) (= 'wasm/do (first rest-translated)))
          (apply list 'wasm/do stmt' (rest rest-translated))
          :else
          (list 'wasm/do stmt' rest-translated))))))

(defn- tag-translate-scope
  "Translate a (wasm/block $L body) or (wasm/loop $L body) form into a
   tag-returning expression. The scope's OWN label gets inner-tag
   :exit-L (for block) or :recur (for loop); at the scope boundary
   we convert :exit-L back to :continue so outer consumer sees
   'this scope exited normally.'

   If the body does NOT reference the label (no wasm/br / wasm/br-if /
   wasm/br-table with this target), there's nothing to escape — we
   translate the body under the outer label-map only and return it
   directly, stripping the useless wrapper entirely."
  [form label-map]
  (let [kind (first form)
        label (nth form 1)
        body (vec (drop 2 form))
        self-ref? (some (fn [e] (references-label? e label)) body)]
    (cond
      (= 'wasm/block kind)
      (if (not self-ref?)
        ;; No self-reference — skip tag-wrap, translate body under
        ;; outer label-map so outer tags still propagate.
        (tag-translate-body body label-map)
        (let [this-tag (exit-tag-for label)
              local-map (assoc label-map label this-tag)
              inner (tag-translate-body body local-map)]
          ;; (let [r inner] (if (= r :exit-L) :continue r))
          ;; Convert this-tag → :continue at the scope boundary.
          (list 'wasm/let ['r inner]
                (list 'wasm/if (list 'wasm/= 'r this-tag)
                      :continue
                      'r))))

      (= 'wasm/loop kind)
      (if (not self-ref?)
        ;; Loop with no br to itself = runs once (no recur target
        ;; used). Strip the loop wrapper, translate body straight.
        (tag-translate-body body label-map)
        (let [local-map (assoc label-map label :recur)
              inner (tag-translate-body body local-map)]
          ;; (wasm/loop [] inner). recur jumps to loop top; non-recur
          ;; completion produces :continue (inner's value), which is
          ;; what the caller expects.
          (list 'wasm/loop [] inner)))

      :else form)))

(defn- tag-translate-form
  "Translate a form. For scopes (block/loop): tag-translate-scope.
   For body-bearing forms (wasm/when, wasm/let, wasm/do, wasm/if, wasm/cond):
   recurse into children so nested scopes get translated; return
   form with transformed children.
   For leaves / unknown: identity."
  [form label-map]
  (cond
    (not (seq? form)) form

    ;; (wasm/block $L body) — symbol-label only (skip [bindings] shape
    ;; and skip value-returning (wasm/block $L :- T body) which needs
    ;; value-threading, not tag-only translation).
    (and (= 'wasm/block (first form)) (>= (count form) 2)
         (symbol? (nth form 1))
         (not= :- (nth form 2 nil)))
    (tag-translate-scope form label-map)

    ;; (wasm/loop $L body) — symbol-label (not [bindings] form which is
    ;; already-collapsed Clojure-style loop).
    (and (= 'wasm/loop (first form)) (>= (count form) 2)
         (symbol? (nth form 1)))
    (tag-translate-scope form label-map)

    ;; (wasm/when cond body…) — sequence in body. Must emit wasm/if (not
    ;; wasm/when) because wasm/when returns nil when cnd is false, which
    ;; breaks downstream (wasm/= t :continue) tag checks. Emit explicit
    ;; :continue on the false path so tag propagation is preserved.
    (and (= 'wasm/when (first form)) (>= (count form) 3))
    (let [cnd (nth form 1)
          body (vec (drop 2 form))
          body-translated (tag-translate-body body label-map)]
      (list 'wasm/if cnd body-translated :continue))

    ;; (wasm/let [bindings] body…) — sequence in body.
    (and (= 'wasm/let (first form)) (>= (count form) 3)
         (vector? (nth form 1)))
    (let [bindings (nth form 1)
          body (vec (drop 2 form))
          body-translated (tag-translate-body body label-map)]
      (list 'wasm/let bindings body-translated))

    ;; (wasm/do forms…) — sequence directly.
    (and (= 'wasm/do (first form)) (>= (count form) 2))
    (tag-translate-body (vec (rest form)) label-map)

    ;; (wasm/if c t e) — if EITHER arm has a tag-escape (br targeting
    ;; label-map, or a keyword tag from a translated scope within),
    ;; route BOTH arms through tag-translate-body so each ends in
    ;; :continue-or-tag. Otherwise pass through — leaf values in
    ;; value-returning if's must not get wrapped as (do leaf
    ;; :continue), which would discard their value.
    (and (= 'wasm/if (first form)) (= 4 (count form)))
    (let [t-stmt (nth form 2)
          e-stmt (nth form 3)
          t-escapes? (form-has-tag-escape? t-stmt label-map)
          e-escapes? (form-has-tag-escape? e-stmt label-map)]
      (if (or t-escapes? e-escapes?)
        (list 'wasm/if
              (nth form 1)
              (tag-translate-body [t-stmt] label-map)
              (tag-translate-body [e-stmt] label-map))
        (list 'wasm/if
              (nth form 1)
              (tag-translate-form t-stmt label-map)
              (tag-translate-form e-stmt label-map))))

    ;; (wasm/cond t1 v1 …) — same guard: only tag-wrap clause values
    ;; when at least one has a tag-escape. Else recurse leaf-wise.
    (= 'wasm/cond (first form))
    (let [pairs (partition 2 (rest form))
          any-escape?
          (some (fn [pr] (form-has-tag-escape? (nth pr 1) label-map))
                pairs)]
      (apply list 'wasm/cond
             (mapcat (fn [pr]
                       (let [test (first pr)
                             val (nth pr 1)]
                         [test
                          (if any-escape?
                            (tag-translate-body [val] label-map)
                            (tag-translate-form val label-map))]))
                     pairs)))

    ;; Other form — may contain br/br-if (but we don't recurse into
    ;; arbitrary call forms; their args are pure expressions, no br).
    :else form))

;; True when `form` contains a (wasm/set! sym …) or a (wasm/local-tee sym …) anywhere — the binding is
;; MUTATED (the two local-writing forms), so its initial literal is not its value throughout the body.
(defn- sets-sym? [sym form]
  (cond
    (seq? form) (if (and (or (= 'wasm/set! (first form)) (= 'wasm/local-tee (first form))) (= sym (second form)))
                  true
                  (boolean (some (fn [c] (sets-sym? sym c)) form)))
    (vector? form) (boolean (some (fn [c] (sets-sym? sym c)) form))
    :else false))

(defn- simplify-trivial-scope
  "Peephole simplifier for tag-translated forms. Runs bottom-up via
   walk-tree so inner rewrites expose outer ones.

   Rewrites:
     • (wasm/if c :continue :continue)     → :continue
     • (wasm/if (wasm/= LIT TAG) T E)         → T or E when comparison is const
     • (wasm/let [r LIT] body)              → substitute r=LIT in body and simplify
     • (wasm/let [t LIT] (wasm/if (wasm/= t :continue) T E)) → T if LIT=:continue else E
     • (wasm/do x :continue)                → x
     • (wasm/do :continue x …)              → (wasm/do x …)
     • (wasm/do (wasm/do x y …) z …)           → (wasm/do x y … z …)   [flatten]
     • (wasm/do x)                          → x
     • (wasm/when c :continue)              → nil
     • (wasm/cond … :else :continue)        → strip trailing :continue clause
     • (wasm/if c :continue x)              → (wasm/when (wasm/not c) x)
     • (wasm/if c x :continue)              → (wasm/when c x)"
  [form]
  (walk-tree
    (fn [f]
      (cond
        ;; (wasm/if c :continue :continue) → :continue
        (and (seq? f) (= 'wasm/if (first f)) (= 4 (count f))
             (= (nth f 2) :continue) (= (nth f 3) :continue))
        :continue

        ;; (wasm/if (wasm/= KW1 KW2) T E) — const-fold equal keywords.
        (and (seq? f) (= 'wasm/if (first f)) (= 4 (count f))
             (let [c (nth f 1)]
               (and (seq? c) (= 'wasm/= (first c)) (= 3 (count c))
                    (keyword? (nth c 1)) (keyword? (nth c 2)))))
        (let [c (nth f 1)
              eq? (= (nth c 1) (nth c 2))]
          (if eq? (nth f 2) (nth f 3)))

        ;; NOTE: DO NOT rewrite (wasm/if c :continue x) → (wasm/when (wasm/not c) x) —
        ;; wasm/when returns nil (not :continue) when c matches, and downstream
        ;; consumers check (wasm/= t :continue) rather than nil?. Changing the
        ;; fallthrough sentinel from :continue to nil silently breaks tag
        ;; propagation through outer scope boundaries. Same for the mirrored
        ;; (wasm/if c x :continue) rewrite. Keep the explicit :continue literal.

        ;; (wasm/let [sym LIT] body) — substitute symbol with literal.
        (and (seq? f) (= 'wasm/let (first f)) (= 3 (count f))
             (vector? (nth f 1)) (= 2 (count (nth f 1)))
             (symbol? (nth (nth f 1) 0))
             (let [v (nth (nth f 1) 1)]
               (or (keyword? v) (nil? v)
                   (number? v) (string? v) (boolean? v)))
             ;; F9 unit C (2026-09-24): never when the body MUTATES the binding. MEASURED on the
             ;; compiled path: parse_l3b_recur_test G3's `(wasm/let [i 0] (wasm/loop L … (wasm/set! i (wasm/+ i 1)) …) i)`
             ;; became `(wasm/set! 0 (wasm/+ 0 1))` … `0` — a counter frozen at its initial value, and a
             ;; set! of a literal that vs-to-wat cannot emit; parse_l3b_tee_elim_test's `l1 = 5; (l1 := 10) + l1`
             ;; (20) became `(+ (local-tee 5 10) 5)`.
             (not (sets-sym? (nth (nth f 1) 0) (nth f 2))))
        (let [sym (nth (nth f 1) 0)
              lit (nth (nth f 1) 1)
              body (nth f 2)
              substituted (walk-tree
                            (fn [x] (if (= x sym) lit x))
                            body)]
          substituted)

        ;; (wasm/let [sym expr] sym) → expr   (identity body — unnecessary let)
        (and (seq? f) (= 'wasm/let (first f)) (= 3 (count f))
             (vector? (nth f 1)) (= 2 (count (nth f 1)))
             (symbol? (nth (nth f 1) 0))
             (= (nth (nth f 1) 0) (nth f 2)))
        (nth (nth f 1) 1)

        ;; (wasm/let [bs1] (wasm/let [bs2] body)) → (wasm/let [bs1 bs2] body)
        ;; Sequential let in Clojure allows rebinding, so even when
        ;; bs1 and bs2 share binding names the flatten is safe — the
        ;; later binding shadows the earlier one, which is exactly
        ;; what the nested form produced by walking out of the inner
        ;; scope already intends.
        (and (seq? f) (= 'wasm/let (first f)) (= 3 (count f))
             (vector? (nth f 1)) (even? (count (nth f 1)))
             (seq? (nth f 2)) (= 'wasm/let (first (nth f 2)))
             (= 3 (count (nth f 2)))
             (vector? (nth (nth f 2) 1)) (even? (count (nth (nth f 2) 1))))
        (let [outer-bs (nth f 1)
              inner (nth f 2)
              inner-bs (nth inner 1)
              inner-body (nth inner 2)
              merged (vec (concat outer-bs inner-bs))]
          (list 'wasm/let merged inner-body))

        ;; Inline-let flatten: when an outer let's FIRST binding's RHS
        ;; is itself a (wasm/let [inner-bs] inner-body), pull inner-bs out
        ;; so the outer sym rebinds to inner-body after they've run:
        ;;   (wasm/let [S (wasm/let [I1 V1 I2 V2 …] IBODY) …rest] BODY)
        ;;     → (wasm/let [I1 V1 I2 V2 … S IBODY …rest] BODY)
        ;; This collapses the nested-let threading that tag-translate
        ;; produces for multi-level escape chains into one flat binding
        ;; vector.
        (and (seq? f) (= 'wasm/let (first f)) (= 3 (count f))
             (vector? (nth f 1)) (even? (count (nth f 1)))
             (>= (count (nth f 1)) 2)
             (seq? (nth (nth f 1) 1))
             (= 'wasm/let (first (nth (nth f 1) 1)))
             (= 3 (count (nth (nth f 1) 1)))
             (vector? (nth (nth (nth f 1) 1) 1))
             (even? (count (nth (nth (nth f 1) 1) 1))))
        (let [outer-bs (nth f 1)
              outer-body (nth f 2)
              s-sym (nth outer-bs 0)
              inner-let (nth outer-bs 1)
              rest-bs (vec (drop 2 outer-bs))
              inner-bs (nth inner-let 1)
              inner-body (nth inner-let 2)
              merged (vec (concat inner-bs [s-sym inner-body] rest-bs))]
          (list 'wasm/let merged outer-body))

        ;; Tag-thread fold: two consecutive bindings of the shape
        ;;   [t (wasm/if (wasm/= r TAG) :continue r)
        ;;    r (wasm/if (wasm/= t :continue) POST t)]
        ;; collapse to a single binding
        ;;   [r (wasm/if (wasm/= r TAG) POST r)]
        ;; This is the exact output tag-translate emits per block
        ;; layer; folding it strips one layer of the let chain per
        ;; pass and composes with the flatten peepholes above.
        (and (seq? f) (= 'wasm/let (first f)) (= 3 (count f))
             (vector? (nth f 1)) (>= (count (nth f 1)) 4)
             (let [bs (nth f 1)
                   thread-pair?
                   (fn [i]
                     (let [t-sym (nth bs i)
                           t-rhs (nth bs (+ i 1))
                           r-sym (nth bs (+ i 2))
                           r-rhs (nth bs (+ i 3))]
                       (and (symbol? t-sym) (symbol? r-sym)
                            (not= t-sym r-sym)
                            (seq? t-rhs) (= 'wasm/if (first t-rhs))
                            (= 4 (count t-rhs))
                            (let [c (nth t-rhs 1)]
                              (and (seq? c) (= 'wasm/= (first c))
                                   (= 3 (count c))
                                   (= r-sym (nth t-rhs 3))
                                   (= :continue (nth t-rhs 2))
                                   (= (nth c 1) r-sym)
                                   (keyword? (nth c 2))))
                            (seq? r-rhs) (= 'wasm/if (first r-rhs))
                            (= 4 (count r-rhs))
                            (let [c2 (nth r-rhs 1)]
                              (and (seq? c2) (= 'wasm/= (first c2))
                                   (= 3 (count c2))
                                   (= (nth c2 1) t-sym)
                                   (= :continue (nth c2 2))
                                   (= (nth r-rhs 3) t-sym))))))]
               (loop [i 0]
                 (cond
                   (> i (- (count bs) 4)) false
                   (thread-pair? i) true
                   :else (recur (+ i 2))))))
        (let [bs (nth f 1)
              thread-pair?
              (fn [i]
                (let [t-sym (nth bs i)
                      t-rhs (nth bs (+ i 1))
                      r-sym (nth bs (+ i 2))
                      r-rhs (nth bs (+ i 3))]
                  (and (symbol? t-sym) (symbol? r-sym)
                       (not= t-sym r-sym)
                       (seq? t-rhs) (= 'wasm/if (first t-rhs))
                       (= 4 (count t-rhs))
                       (let [c (nth t-rhs 1)]
                         (and (seq? c) (= 'wasm/= (first c))
                              (= 3 (count c))
                              (= r-sym (nth t-rhs 3))
                              (= :continue (nth t-rhs 2))
                              (= (nth c 1) r-sym)
                              (keyword? (nth c 2))))
                       (seq? r-rhs) (= 'wasm/if (first r-rhs))
                       (= 4 (count r-rhs))
                       (let [c2 (nth r-rhs 1)]
                         (and (seq? c2) (= 'wasm/= (first c2))
                              (= 3 (count c2))
                              (= (nth c2 1) t-sym)
                              (= :continue (nth c2 2))
                              (= (nth r-rhs 3) t-sym))))))]
          (loop [i 0]
            (cond
              (> i (- (count bs) 4)) f
              (thread-pair? i)
              (let [t-rhs (nth bs (+ i 1))
                    r-sym (nth bs (+ i 2))
                    r-rhs (nth bs (+ i 3))
                    tag (nth (nth t-rhs 1) 2)
                    post (nth r-rhs 2)
                    new-r-rhs (list 'wasm/if
                                     (list 'wasm/= r-sym tag)
                                     post
                                     r-sym)
                    before (subvec bs 0 i)
                    after (subvec bs (+ i 4))
                    new-bs (vec (concat before [r-sym new-r-rhs] after))]
                (list 'wasm/let new-bs (nth f 2)))
              :else (recur (+ i 2)))))

        ;; Case-branch substitution: when a let binding rebinds `r`
        ;; via (wasm/if (wasm/= r KW) NEW r) and the PREVIOUS binding of
        ;; the same symbol `r` has RHS (wasm/case X k0 v0 k1 v1 …
        ;; default) where KW is a literal keyword, inline the
        ;; substitution into each case branch whose value equals KW.
        ;;
        ;; Before:
        ;;   [r (case X 0 :exit-L0 1 :exit-L1 2 :exit-L2 :exit-Ld)
        ;;    r (if (= r :exit-L0) :exit-Ld r)]
        ;; After:
        ;;   [r (case X 0 :exit-Ld 1 :exit-L1 2 :exit-L2 :exit-Ld)]
        ;;
        ;; Reduces the cascade tag-translate emits for nested br_table
        ;; blocks into a single flat case.
        (and (seq? f) (= 'wasm/let (first f)) (= 3 (count f))
             (vector? (nth f 1)) (>= (count (nth f 1)) 4)
             (let [bs (nth f 1)
                   case-rebind-pair?
                   (fn [i]
                     (let [r1-sym (nth bs i)
                           r1-rhs (nth bs (+ i 1))
                           r2-sym (nth bs (+ i 2))
                           r2-rhs (nth bs (+ i 3))]
                       (and (symbol? r1-sym)
                            (= r1-sym r2-sym)
                            (seq? r1-rhs) (= 'wasm/case (first r1-rhs))
                            ;; case has: op, dispatch-expr, [pairs...]
                            ;; default — need at least 3 after dispatch.
                            (>= (count r1-rhs) 4)
                            (seq? r2-rhs) (= 'wasm/if (first r2-rhs))
                            (= 4 (count r2-rhs))
                            (let [c (nth r2-rhs 1)]
                              (and (seq? c) (= 'wasm/= (first c)) (= 3 (count c))
                                   (= (nth c 1) r1-sym)
                                   (keyword? (nth c 2))
                                   (= (nth r2-rhs 3) r1-sym))))))]
               (loop [i 0]
                 (cond
                   (> i (- (count bs) 4)) false
                   (case-rebind-pair? i) true
                   :else (recur (+ i 2))))))
        (let [bs (nth f 1)
              case-rebind-pair?
              (fn [i]
                (let [r1-sym (nth bs i)
                      r1-rhs (nth bs (+ i 1))
                      r2-sym (nth bs (+ i 2))
                      r2-rhs (nth bs (+ i 3))]
                  (and (symbol? r1-sym)
                       (= r1-sym r2-sym)
                       (seq? r1-rhs) (= 'wasm/case (first r1-rhs))
                       (>= (count r1-rhs) 4)
                       (seq? r2-rhs) (= 'wasm/if (first r2-rhs))
                       (= 4 (count r2-rhs))
                       (let [c (nth r2-rhs 1)]
                         (and (seq? c) (= 'wasm/= (first c)) (= 3 (count c))
                              (= (nth c 1) r1-sym)
                              (keyword? (nth c 2))
                              (= (nth r2-rhs 3) r1-sym))))))]
          (loop [i 0]
            (cond
              (> i (- (count bs) 4)) f
              (case-rebind-pair? i)
              (let [r-sym (nth bs i)
                    case-form (nth bs (+ i 1))
                    if-form (nth bs (+ i 3))
                    tag (nth (nth if-form 1) 2)
                    new-val (nth if-form 2)
                    ;; (wasm/case X pair0k pair0v pair1k pair1v … default)
                    dispatch (nth case-form 1)
                    case-args (vec (drop 2 case-form))
                    n (count case-args)
                    default (nth case-args (dec n))
                    pairs (subvec case-args 0 (dec n))
                    sub (fn [v] (if (= v tag) new-val v))
                    new-pairs (loop [i 0, acc []]
                                (if (>= i (count pairs))
                                  acc
                                  (recur (+ i 2)
                                         (conj acc
                                               (nth pairs i)
                                               (sub (nth pairs (+ i 1)))))))
                    new-default (sub default)
                    new-case (apply list 'wasm/case dispatch
                                    (concat new-pairs [new-default]))
                    before (subvec bs 0 i)
                    after (subvec bs (+ i 4))
                    new-bs (vec (concat before [r-sym new-case] after))]
                (list 'wasm/let new-bs (nth f 2)))
              :else (recur (+ i 2)))))

        ;; Tag-thread tail-fold: when the LAST binding + body form
        ;; the same threading pair the let-binding-fold catches, but
        ;; the second half is the let body, do the same fold across
        ;; the binding/body boundary:
        ;;   (wasm/let […bs t (wasm/if (wasm/= r TAG) :continue r)]
        ;;     (wasm/if (wasm/= t :continue) POST t))
        ;;     → (wasm/let […bs] (wasm/if (wasm/= r TAG) POST r))
        ;; If …bs becomes empty, the let strips entirely.
        (and (seq? f) (= 'wasm/let (first f)) (= 3 (count f))
             (vector? (nth f 1)) (>= (count (nth f 1)) 2)
             (let [bs (nth f 1)
                   n (count bs)
                   t-sym (nth bs (- n 2))
                   t-rhs (nth bs (- n 1))
                   body (nth f 2)]
               (and (symbol? t-sym)
                    (seq? t-rhs) (= 'wasm/if (first t-rhs))
                    (= 4 (count t-rhs))
                    (let [c (nth t-rhs 1)]
                      (and (seq? c) (= 'wasm/= (first c)) (= 3 (count c))
                           (symbol? (nth c 1))
                           (keyword? (nth c 2))
                           ;; Fall-through branch uses the same symbol
                           ;; that c tests: (wasm/if (wasm/= r TAG) :continue r).
                           (= (nth c 1) (nth t-rhs 3))
                           (= :continue (nth t-rhs 2))))
                    (seq? body) (= 'wasm/if (first body))
                    (= 4 (count body))
                    (let [bc (nth body 1)]
                      (and (seq? bc) (= 'wasm/= (first bc)) (= 3 (count bc))
                           (= (nth bc 1) t-sym)
                           (= :continue (nth bc 2))
                           (= (nth body 3) t-sym))))))
        (let [bs (nth f 1)
              n (count bs)
              t-rhs (nth bs (- n 1))
              body (nth f 2)
              r-sym (nth (nth t-rhs 1) 1)
              tag (nth (nth t-rhs 1) 2)
              post (nth body 2)
              new-body (list 'wasm/if (list 'wasm/= r-sym tag) post r-sym)
              new-bs (subvec bs 0 (- n 2))]
          (cond
            (empty? new-bs) new-body
            :else (list 'wasm/let new-bs new-body)))

        ;; (wasm/do x) → x   — single-arg do is identity, safe.
        (and (seq? f) (= 'wasm/do (first f)) (= 2 (count f)))
        (nth f 1)

        ;; (wasm/do x1 … xN) — drop intermediate :continue and nil
        ;; (positions before the last). Those values are discarded
        ;; (not the do's return) and have no side effects, so dropping
        ;; them is a pure cleanup. The last element is preserved
        ;; verbatim because its value IS the do's value.
        (and (seq? f) (= 'wasm/do (first f)) (>= (count f) 3)
             (let [args (vec (drop 1 f))
                   n (count args)
                   init (subvec args 0 (dec n))]
               (some (fn [x] (or (= :continue x) (nil? x))) init)))
        (let [args (vec (drop 1 f))
              n (count args)
              init (subvec args 0 (dec n))
              last-arg (nth args (dec n))
              kept (filterv (fn [x] (not (or (= :continue x) (nil? x))))
                            init)
              all (conj kept last-arg)]
          (cond
            (= 1 (count all)) (first all)
            :else (apply list 'wasm/do all)))

        ;; (wasm/do (wasm/do a b …) c …) → (wasm/do a b … c …)    [flatten]
        (and (seq? f) (= 'wasm/do (first f)) (>= (count f) 2)
             (seq? (nth f 1)) (= 'wasm/do (first (nth f 1))))
        (apply list 'wasm/do
               (concat (rest (nth f 1)) (drop 2 f)))

        ;; Body-splice: any form that takes an implicit multi-expr
        ;; body (wasm/loop / wasm/let / wasm/when / wasm/block) whose body is
        ;; exactly one (wasm/do a b …) can be flattened — the enclosing
        ;; form's sequencing is already a do. Reduces
        ;;   (wasm/loop [] (wasm/do (wasm/set! x …) (wasm/recur)))
        ;; to
        ;;   (wasm/loop [] (wasm/set! x …) (wasm/recur))
        ;; Note: (wasm/if … then else) and (wasm/cond … clauseVal) are
        ;; NOT body-taking — each arm is a single expr.
        (and (seq? f)
             (or (= 'wasm/loop (first f))
                 (= 'wasm/when (first f))
                 (= 'wasm/let  (first f))
                 (= 'wasm/block (first f)))
             (>= (count f) 3)
             (= (count f) 3)
             (seq? (nth f 2))
             (= 'wasm/do (first (nth f 2))))
        (apply list (nth f 0) (nth f 1) (rest (nth f 2)))

        ;; Threading-flatten: (wasm/let [t (wasm/let [r X] Y)] Z)
        ;;                    → (wasm/let [r X, t Y] Z)
        ;; Safe when r ≠ t and r does not appear in Z (so we don't
        ;; accidentally widen r's scope into Z's reader). Reduces
        ;; nested-let threading into a flat binding sequence.
        (and (seq? f) (= 'wasm/let (first f)) (= 3 (count f))
             (vector? (nth f 1)) (= 2 (count (nth f 1)))
             (symbol? (nth (nth f 1) 0))
             (seq? (nth (nth f 1) 1))
             (= 'wasm/let (first (nth (nth f 1) 1)))
             (= 3 (count (nth (nth f 1) 1)))
             (vector? (nth (nth (nth f 1) 1) 1))
             (= 2 (count (nth (nth (nth f 1) 1) 1)))
             (symbol? (nth (nth (nth (nth f 1) 1) 1) 0)))
        (let [t-sym (nth (nth f 1) 0)
              inner-let (nth (nth f 1) 1)
              inner-bs (nth inner-let 1)
              inner-body (nth inner-let 2)
              r-sym (nth inner-bs 0)
              r-rhs (nth inner-bs 1)
              z-body (nth f 2)
              r-in-z? (boolean
                        (loop [stack (list z-body)]
                          (cond
                            (empty? stack) false
                            :else
                            (let [cur (first stack) rst (rest stack)]
                              (cond
                                (= cur r-sym) true
                                (coll? cur) (recur (concat (seq cur) rst))
                                :else (recur rst))))))]
          (if (or (= r-sym t-sym) r-in-z?)
            f
            (list 'wasm/let [r-sym r-rhs t-sym inner-body] z-body)))

        ;; NOTE: rules that were removed because they silently dropped
        ;; the :continue fall-through sentinel and broke tag threading:
        ;;   (wasm/do x :continue) → x            ← strips the completion tag
        ;;   (wasm/when c :continue) → nil        ← wrong on c-true branch
        ;;   (wasm/cond … :else :continue) → ⋯    ← nil on fall-through
        ;; Keep the explicit :continue literal; correctness over terseness.

        ;; Flatten right-nested cond:
        ;;   (wasm/cond t1 v1 :else (wasm/cond t2 v2 … :else VN))
        ;; → (wasm/cond t1 v1 t2 v2 … :else VN)
        ;; Reads like a decision table instead of a right-associated tree.
        (and (seq? f) (= 'wasm/cond (first f)) (>= (count f) 4)
             (let [n (count f)]
               (and (= :else (nth f (- n 2)))
                    (seq? (nth f (- n 1)))
                    (= 'wasm/cond (first (nth f (- n 1)))))))
        (let [n (count f)
              outer-pairs (butlast (butlast (rest f)))
              inner-cond (nth f (- n 1))
              inner-pairs (rest inner-cond)]
          (apply list 'wasm/cond (concat outer-pairs inner-pairs)))

        :else f))
    form))

(defn- strip-discarded-tag-wrap
  "At a top-of-defn-body-stmt position (not the last stmt — that's
   the return value), the outermost tag-wrap's return is discarded.
   Strip the wrap and emit just the body, since the let-if conversion
   between :exit-L and :continue is observable only by downstream
   tag-aware consumers, not by a plain WASM side-effect slot.

   Matches:
     (wasm/let [r body] (wasm/if (wasm/= r :exit-X) :continue r))  → body
   Also the tail-threading form:
     (wasm/let [t body] (wasm/if (wasm/= t :continue) rest t))     → (wasm/do body rest)
   (the latter only when we can prove body's tag is :continue on the
   normal path — which at a discarded-value slot means we can just run
   body then run rest.)

   Applied ONLY at the immediate outer shell of each non-last defn body
   stmt; does not recurse. simplify-trivial-scope handles the inner
   layers."
  [form]
  (cond
    (and (seq? form) (= 'wasm/let (first form)) (= 3 (count form))
         (vector? (nth form 1)) (= 2 (count (nth form 1)))
         (symbol? (nth (nth form 1) 0))
         (let [body (nth form 2)
               sym (nth (nth form 1) 0)]
           (and (seq? body) (= 'wasm/if (first body)) (= 4 (count body))
                (let [c (nth body 1)]
                  (and (seq? c) (= 'wasm/= (first c)) (= 3 (count c))
                       (= sym (nth c 1))
                       (keyword? (nth c 2))))
                (= sym (nth body 3))
                (= :continue (nth body 2)))))
    (nth (nth form 1) 1)

    ;; (wasm/let [t X] (wasm/if (wasm/= t :continue) Y t)) → (wasm/do X Y) at discarded slot
    (and (seq? form) (= 'wasm/let (first form)) (= 3 (count form))
         (vector? (nth form 1)) (= 2 (count (nth form 1)))
         (symbol? (nth (nth form 1) 0))
         (let [body (nth form 2)
               sym (nth (nth form 1) 0)]
           (and (seq? body) (= 'wasm/if (first body)) (= 4 (count body))
                (let [c (nth body 1)]
                  (and (seq? c) (= 'wasm/= (first c)) (= 3 (count c))
                       (= sym (nth c 1))
                       (= :continue (nth c 2))))
                (= sym (nth body 3)))))
    (let [rhs (nth (nth form 1) 1)
          then (nth (nth form 2) 2)]
      (list 'wasm/do rhs then))

    :else form))

(defn- tag-work?
  "True when `form` holds something apply-tag-translate exists to rewrite,
   at any depth: a scope tag-translate-form translates — (wasm/block $L …)
   that is not a typed value block, or (wasm/loop $L …) — or a tag keyword
   (:continue, :exit-<L>) an earlier collapse left."
  [form]
  (cond
    (keyword? form)
    (or (= form :continue)
        (let [nm (name form)]
          (and (>= (count nm) 5) (= "exit-" (subs nm 0 5)))))
    (seq? form)
    (or (and (or (= 'wasm/block (first form)) (= 'wasm/loop (first form)))
             (>= (count form) 2)
             (symbol? (nth form 1))
             (not (and (= 'wasm/block (first form)) (= :- (nth form 2 nil)))))
        (boolean (some tag-work? form)))
    (coll? form) (boolean (some tag-work? form))
    :else false))

(defn- apply-tag-translate
  "Module-level post-pass. Runs tag-translate on every defn's body,
   processing any residual (wasm/block $L …) / (wasm/loop $L …) forms
   that earlier transforms didn't simplify. Deferred to last slot
   in structural-uplift so specific matchers get first shot at
   clean shapes — this catches what they miss.

   Each defn body stmt is translated + simplified + (if not the last
   stmt) top-wrap-stripped. The last stmt keeps its wrapping because
   its value is the function's return value.

   A stmt with no tag work (`tag-work?`) is left as it is: translated it
   holds nothing for the simplifier to fold back but the stmt itself, and
   the simplifier's `(wasm/let [x LIT] body)` substitution then inlined a
   real local — `(wasm/let [x 5] …)` lost its `(local $x i32)` and the
   (block (result T) …) its let emits, so the VS-authored round trip
   `vs-to-wat(wat->vs(vs-to-wat f)) ≡ vs-to-wat f` broke (g-rt-implicit-do-let-body)."
  [module-form]
  (apply list 'wasm/module
         (map (fn [part]
                (if (and (seq? part)
                         (or (= 'wasm/defn  (first part))
                             (= 'wasm/defn- (first part))))
                  (let [[prefix body] (defn-body-parts part)
                        simplify-fixed
                        (fn [e]
                          (loop [cur e, n 0]
                            (let [nxt (simplify-trivial-scope cur)]
                              (cond
                                (= nxt cur) nxt
                                (> n 10) nxt
                                :else (recur nxt (inc n))))))
                        n (count body)
                        strip-trailing-continue
                        (fn strip [e]
                          ;; At the defn body's last position the
                          ;; stmt's value IS the function's return.
                          ;; Tag-translate appends :continue sentinels
                          ;; to leaf stmts and to body tails; they are
                          ;; meaningless at a return position and
                          ;; would overwrite the real value. Walk down
                          ;; the return chain (let / do body tails)
                          ;; stripping trailing :continue recursively.
                          (cond
                            (and (seq? e) (= 'wasm/do (first e))
                                 (>= (count e) 2))
                            (let [args (vec (drop 1 e))
                                  dropped (if (= :continue (peek args))
                                            (pop args)
                                            args)
                                  recursed (if (pos? (count dropped))
                                             (conj (pop dropped)
                                                   (strip (peek dropped)))
                                             dropped)]
                              (cond
                                (empty? recursed) 'wasm/nop
                                (= 1 (count recursed)) (first recursed)
                                :else (apply list 'wasm/do recursed)))

                            (and (seq? e) (= 'wasm/let (first e))
                                 (>= (count e) 3)
                                 (vector? (nth e 1)))
                            (let [bs (nth e 1)
                                  body (vec (drop 2 e))
                                  dropped (if (= :continue (peek body))
                                            (pop body)
                                            body)
                                  recursed (if (pos? (count dropped))
                                             (conj (pop dropped)
                                                   (strip (peek dropped)))
                                             dropped)]
                              (cond
                                (empty? recursed) 'wasm/nop
                                :else (apply list 'wasm/let bs recursed)))

                            :else e))
                        ;; Detect residual tag sentinels surviving the
                        ;; simplifier. tag-translate replaces (wasm/br X)
                        ;; with `:exit-X` keyword and (wasm/br-table …)
                        ;; with a (wasm/case …) over those keywords; if
                        ;; the surrounding block-wraps get stripped
                        ;; before the simplifier can fold them, the
                        ;; keywords are stranded as bare values that
                        ;; vs-to-wat can't render. (Manifests as
                        ;; "vs-to-wat: unrecognized body form :continue".)
                        ;; When that happens, fall back to the
                        ;; UN-translated stmt — the original
                        ;; (wasm/block X …) / (wasm/br-table …) shape
                        ;; round-trips directly through vs-to-wat.
                        residual-tag?
                        (fn residual? [f]
                          (cond
                            (keyword? f)
                            (or (= f :continue)
                                (let [nm (name f)]
                                  (and (>= (count nm) 5)
                                       (= "exit-" (subs nm 0 5)))))
                            (coll? f) (some residual? f)
                            :else false))
                        translated-all
                        (vec
                          (map-indexed
                            (fn [i e]
                              (if-not (tag-work? e)
                                e
                                (let [translated
                                      (simplify-fixed
                                        (tag-translate-form e {}))
                                      final
                                      (if (= i (dec n))
                                        (strip-trailing-continue translated)
                                        (simplify-fixed
                                          (strip-discarded-tag-wrap
                                            translated)))]
                                  ;; Bail-out: if the translation left
                                  ;; behind unresolved tag keywords,
                                  ;; drop it and use the original stmt.
                                  (if (residual-tag? final) e final))))
                            body))
                        ;; Tag-translate sometimes appends a bare
                        ;; :continue stmt after the real return value.
                        ;; Strip it, then re-run the tail strip on the
                        ;; new last stmt (which is the real tail now).
                        body'
                        (if (and (pos? (count translated-all))
                                 (= :continue (peek translated-all)))
                          (let [trimmed (pop translated-all)]
                            (if (pos? (count trimmed))
                              (conj (pop trimmed)
                                    (strip-trailing-continue (peek trimmed)))
                              trimmed))
                          translated-all)]
                    (apply list (concat prefix body')))
                  part))
              (rest module-form))))

(defn- value-block-form?
  "A typed (value-returning) block: (wasm/block $L :- T body…).
   Minimum shape: [wasm/block L :- T body] = 5 elements."
  [x]
  (and (seq? x) (= 'wasm/block (first x))
       (>= (count x) 5)
       (symbol? (nth x 1))
       (= :- (nth x 2))))

(defn- collapse-value-block
  "Rewrite (wasm/block $L :- T body…) to a tag-free expression when the
   shape is reducible. Two cases handled:

     1. Body has NO reference to $L.
        → Drop the block wrapper. If body has one form, return it;
          if many, wrap in (wasm/do …).
        This matches the common post-rewrite case where some earlier
        pass stripped all br/br-if references and the block is just
        declaration scaffolding.

     2. Body is of the form:
          (wasm/br-if $L v1 c1)
          (wasm/br-if $L v2 c2)
          …
          tail-expr
        with $L referenced only via those leading br-ifs.
        → (wasm/cond c1 v1 c2 v2 … :else tail-expr)
        The common clang-emitted ternary:
          (wasm/block $L :- i32 (wasm/br-if $L a c) b)
        collapses to (wasm/if c a b).

   Returns the rewritten form, or nil when no pattern matches."
  [form]
  (when (value-block-form? form)
    (let [label (nth form 1)
          ;; form = (wasm/block L :- T body…) — skip 4 elements.
          body (vec (drop 4 form))]
      (cond
        ;; Case 1: no reference to $L anywhere in body → strip wrapper.
        (not (some (fn [e] (references-label? e label)) body))
        (cond
          (empty? body) '(wasm/nop)
          (= 1 (count body)) (first body)
          :else (apply list 'wasm/do body))

        ;; Case 2: leading (br-if $L v c) sequence + one tail,
        ;; with NO other references to $L.
        ;;
        ;; `prefix-refs-safe?` accesses (nth e 3) on each prefix
        ;; element — only valid when `e` is the count-4 value-bearing
        ;; br-if form `(wasm/br-if $L value cond)`. If the prefix
        ;; contains a count-3 `(wasm/br-if $L cond)` (no value — appears
        ;; in arguably-malformed value-blocks where the br-if expects
        ;; a stack-top value rather than carrying one explicitly),
        ;; the unconditional nth would throw. Short-circuit via a
        ;; count guard inside the predicate so the case-2 check
        ;; correctly reports false rather than aborting the entire
        ;; reverse-parse pipeline. See W4 g-rt-block-br for the
        ;; canonical reproducer.
        (let [n (count body)
              last-idx (dec n)
              prefix (subvec body 0 last-idx)
              tail (nth body last-idx)
              br-ifs? (every? (fn [e]
                                (and (seq? e)
                                     (= 'wasm/br-if (first e))
                                     (= 4 (count e))
                                     (= label (nth e 1))))
                              prefix)
              prefix-refs-safe? (every?
                                  (fn [e]
                                    (and (seq? e)
                                         (>= (count e) 3)
                                         (not (references-label?
                                                (nth e 2) label))
                                         (or (< (count e) 4)
                                             (not (references-label?
                                                    (nth e 3) label)))))
                                  prefix)
              tail-ref-safe? (not (references-label? tail label))]
          (and (pos? n) br-ifs? prefix-refs-safe? tail-ref-safe?))
        (let [prefix (subvec body 0 (dec (count body)))
              tail (last body)
              pairs (mapcat (fn [e] [(nth e 3) (nth e 2)]) prefix)]
          (cond
            (empty? pairs) tail
            (= 2 (count pairs))
            (list 'wasm/if (first pairs) (second pairs) tail)
            :else
            (apply list 'wasm/cond (concat pairs [:else tail]))))

        :else nil))))

(defn- collapse-scope
  "Generalized block-scope collapse — the middle-path Ramsey-style
   translator scoped to reducible control flow with br / br-if.

   Pattern matched:
     (wasm/block $L0
       (wasm/br-if $L0 c_i)*           ; leading guards on $L0
       (wasm/block $L1 (wasm/block $L2 … (wasm/block $Lk (wasm/loop $N body))…))
       post-L0-form*)

   Any k ≥ 0 supported. k=0 degenerates to the single-level
   collapse-block-loop-until pattern; k=1 is the previous
   collapse-L-M-N-pattern; k≥2 is new territory that handles
   3+-level nests like memcmp/memcpy-style clang output.

   Preconditions:
     - Each intermediate block $L1 … $Lk has exactly one child.
     - Inner label chain labels distinct.
     - Loop body's br/br-if/br-table targets ⊆ {$L0,$L1,…,$Lk,$N}.
     - Leading guards' cond-exprs don't reference $L0.
     - Post-L0 forms don't reference any $Li.

   Rewrite:
     <fold-guards-into-cond L0-guards
       (wasm/let [tag (wasm/loop [] <translated-loop-body>)]
         (wasm/when (wasm/= tag :exit-L<k>)     ; deepest escape =
                                          ; fall through innermost
                                          ; scope = post-L0 runs
           <post-L0-as-do>))>

   Loop body translation uses translate-escape-sequence with
   label-map {L0 :exit-L0, L1 :exit-L1, …, Lk :exit-Lk, N :recur}.

   Returns nil if shape doesn't match."
  [form]
  (when (and (seq? form)
             (= 'wasm/block (first form))
             (>= (count form) 3)
             (symbol? (nth form 1)))
    (let [l0-label (nth form 1)
          l0-body (vec (drop 2 form))
          n (count l0-body)
          ;; Partition l0-body: [leading br-if-L0 guards, rest-forms].
          split
          (loop [i 0, guards []]
            (if (>= i n)
              {:guards guards :inner-idx i}
              (let [e (nth l0-body i)]
                (if (and (seq? e)
                         (= 'wasm/br-if (first e))
                         (= 3 (count e))
                         (= l0-label (nth e 1)))
                  (recur (inc i) (conj guards e))
                  {:guards guards :inner-idx i}))))
          {:keys [guards inner-idx]} split]
      (when (< inner-idx n)
        (let [inner-form (nth l0-body inner-idx)
              post-forms (subvec l0-body (inc inner-idx))
              ;; Unwrap nested single-child blocks down to the loop.
              [inner-labels innermost] (unwrap-nested-single-child-blocks inner-form)]
          (when (and (seq? innermost)
                     (= 'wasm/loop (first innermost))
                     (>= (count innermost) 3)
                     (symbol? (nth innermost 1))
                     ;; k=0 (no inner blocks) → defer to
                     ;; collapse-block-loop-until for cleaner
                     ;; single-guard output. This pass targets k≥1.
                     (not (empty? inner-labels)))
            (let [n-label (nth innermost 1)
                  raw-loop-body (vec (drop 2 innermost))
                  ;; Unwrap (wasm/do …) wrapper if present.
                  loop-body
                  (if (and (= 1 (count raw-loop-body))
                           (seq? (nth raw-loop-body 0))
                           (= 'wasm/do (first (nth raw-loop-body 0))))
                    (vec (rest (nth raw-loop-body 0)))
                    raw-loop-body)
                  all-labels (vec (cons l0-label
                                        (conj inner-labels n-label)))
                  distinct-labels? (= (count (set all-labels))
                                      (count all-labels))
                  allowed-set (set all-labels)
                  loop-targets
                  (reduce (fn [acc e] (into acc (collect-br-targets e)))
                          #{}
                          loop-body)
                  loop-targets-ok?
                  (every? (fn [t] (contains? allowed-set t)) loop-targets)
                  guards-clean?
                  (every? (fn [g]
                            (not (references-label? (nth g 2) l0-label)))
                          guards)
                  post-labels-clean?
                  (every? (fn [e]
                            (every? (fn [lbl]
                                      (not (references-label? e lbl)))
                                    (cons l0-label inner-labels)))
                          post-forms)
                  ;; Must have at least one escape reference in the
                  ;; loop body — otherwise there's no exit channel
                  ;; and the rewrite isn't a simplification.
                  has-escape-ref?
                  (some (fn [lbl]
                          (some (fn [e] (references-label? e lbl))
                                loop-body))
                        (cons l0-label inner-labels))]
              (when (and distinct-labels?
                         loop-targets-ok?
                         guards-clean?
                         post-labels-clean?
                         has-escape-ref?)
                (let [label-map
                      (reduce (fn [m lbl]
                                (assoc m lbl (exit-tag-for lbl)))
                              {n-label :recur}
                              (cons l0-label inner-labels))
                      translated-loop-inner
                      (translate-escape-sequence loop-body label-map)
                      new-loop
                      (list 'wasm/loop [] translated-loop-inner)
                      post-expr
                      (cond
                        (empty? post-forms) nil
                        (= 1 (count post-forms)) (first post-forms)
                        :else (apply list 'wasm/do post-forms))
                      ;; Post-L0 runs iff we did NOT exit via br-L0
                      ;; (br-L0 is the "skip everything inside L0
                      ;; including post-code" exit). Natural loop
                      ;; fall-through (tag = nil) and any other
                      ;; :exit-<inner> all continue into post-L0.
                      l0-exit-tag (exit-tag-for l0-label)
                      wrapped
                      (if post-expr
                        (list 'wasm/let ['tag new-loop]
                              (list 'wasm/when
                                    (list 'wasm/not
                                          (list 'wasm/= 'tag l0-exit-tag))
                                    post-expr))
                        new-loop)]
                  (if (empty? guards)
                    wrapped
                    (fold-guards-into-cond
                      (vec guards) l0-label wrapped)))))))))))

(defn- loop-bindings
  "A let's binding vector written as a (wasm/loop […] …)'s. vs-to-wat reads a
   bare let binding's type off its init (parse-let) but a bare loop binding's
   only off a numeric literal — an integer :i32, a float :f64 — and refuses
   any other init (`wasm/loop binding x lacks :- <type>`). Bare in this
   parser's output is :i32 (emit-let-binding elides the annotation for :i32
   alone, and for :f64 over a float literal), so a bare binding whose init is
   not a literal is written `name :- :i32 init`. MEASURED: vs_kernel.wat's
   env walk came back `(wasm/loop [current env_off i 0] …)` and its round trip
   (g-rt-kernel-corpus) threw in the first vs-to-wat."
  [bs]
  (let [bs (vec bs)]
    (loop [i 0, acc []]
      (cond
        (>= i (count bs)) acc
        (= :- (nth bs (inc i) nil))
        (recur (+ i 4) (into acc (subvec bs i (min (count bs) (+ i 4)))))
        :else
        (let [nm (nth bs i)
              init (nth bs (inc i) nil)]
          (recur (+ i 2)
                 (if (or (integer? init) (float? init))
                   (conj acc nm init)
                   (conj acc nm :- :i32 init))))))))

(defn- collapse-let-bare-loop
  "Given (wasm/let [bindings] (wasm/loop $L body…) post…) where the loop
   body ends with set!s on the binding names plus (wasm/br-if $L cond),
   AND the bindings are exactly what the loop recurs with, rewrite to
     (wasm/do
       (wasm/loop [bindings]
         body…-prefix
         (wasm/when cond (wasm/recur new-vals)))
       post…)
   or if post is empty:
     (wasm/loop [bindings] body…-prefix (wasm/when cond (wasm/recur new-vals)))

   Safety gates:
     - loop label must not appear anywhere OUTSIDE the tail br-if
       (mid-body br / br-if would lose their target)
     - bindings must be the SAME set as the loop's recur vars
       (shape: every let binding is a loop var and vice versa)

   Returns the rewritten form or nil."
  [let-form]
  (let [[_ bindings & let-body] let-form
        loop-candidate (first let-body)
        post-forms (vec (rest let-body))]
    (when (and (loop-form? loop-candidate)
               (>= (count loop-candidate) 3))
      (let [loop-label (nth loop-candidate 1)
            loop-body (vec (drop 2 loop-candidate))
            bnames (let-bindings->names bindings)
            tail-split (split-recur-tail-when loop-body bnames loop-label)]
        (when tail-split
          (let [[prefix recur-vals cond-expr] tail-split
                ;; Safety: loop-label must not appear in the prefix.
                ;; A mid-body reference would lose its target after we
                ;; wrap the recur into (wasm/when cond (wasm/recur …)).
                safe? (not (some (fn [e] (references-label? e loop-label))
                                 prefix))]
            (when safe?
              (let [recur-call (apply list 'wasm/recur recur-vals)
                    when-recur (list 'wasm/when cond-expr recur-call)
                    new-loop-body (conj (vec prefix) when-recur)
                    new-loop (apply list 'wasm/loop (loop-bindings bindings) new-loop-body)]
                (if (empty? post-forms)
                  new-loop
                  (apply list 'wasm/do new-loop post-forms))))))))))

(defn- collapse-let-block-loop
  "Given (wasm/let [bindings] (wasm/block $B (wasm/loop $L body…)) post…) → if the
   shape matches the canonical recur pattern, rewrite to
   (wasm/loop [bindings] <cond-body>). Returns the rewritten form or nil."
  [let-form]
  (let [[_ bindings & let-body] let-form
        block-form (first let-body)
        post-forms (vec (rest let-body))]
    (when (and (block-form? block-form)
               (= 3 (count block-form)))          ;; (wasm/block $B inner)
      (let [break-label (nth block-form 1)
            inner       (nth block-form 2)]
        (when (and (loop-form? inner)
                   (>= (count inner) 3))
          (let [loop-label (nth inner 1)
                loop-body  (vec (drop 2 inner))
                bnames     (let-bindings->names bindings)
                recur-split (split-recur-tail loop-body bnames loop-label)]
            (when recur-split
              (let [[pre-recur recur-vals] recur-split
                    [break-conds body-tail]
                    (partition-leading-br-ifs pre-recur break-label)
                    ;; Safety: if the body still contains ANY reference to
                    ;; break-label (mid-body wasm/br / wasm/br-if / wasm/br-table),
                    ;; abort the transformation. Those jumps would lose
                    ;; their target after we drop the (wasm/block …) wrapper.
                    safe? (not (some (fn [e]
                                       (references-label? e break-label))
                                     body-tail))]
                (when safe?
                  (let [post-vs (cond
                                  (empty? post-forms) '(wasm/nop)
                                  (= 1 (count post-forms)) (first post-forms)
                                  :else (apply list 'wasm/do post-forms))
                        recur-call (apply list 'wasm/recur recur-vals)
                        else-body (cond
                                    (empty? body-tail) recur-call
                                    (= 1 (count body-tail))
                                    (apply list 'wasm/do
                                           (conj (vec body-tail) recur-call))
                                    :else
                                    (apply list 'wasm/do
                                           (conj (vec body-tail) recur-call)))
                        loop-body-vs
                        (if (empty? break-conds)
                          else-body
                          (apply list 'wasm/cond
                                 (concat
                                   (mapcat (fn [c] [c post-vs]) break-conds)
                                   [:else else-body])))]
                    (list 'wasm/loop (loop-bindings bindings) loop-body-vs)))))))))))

(defn- try-loop-sugar
  "Walk `form` recursively; where a form matches a recognized
   recur shape, rewrite. Patterns tried in order:
     1. collapse-let-block-loop — outer let + block + loop + (wasm/br $L) tail.
     2. collapse-let-bare-loop  — let + bare (wasm/loop $L … (br-if $L c)).
     3. collapse-L-M-N-pattern  — (wasm/block L guards (wasm/block M (wasm/loop N …))
                                    post-L). Tagged loop + post-check.
     4. collapse-block-loop-until — (wasm/block $L (wasm/loop $N body (br $N)))
                                     with mid-body (br-if $L) exits.
   Otherwise recurse into children (map-kids: a form none of whose
   children changed is returned as it is)."
  [form]
  (cond
    (let-form? form)
    (if-let [rewritten (or (collapse-let-block-loop form)
                           (collapse-let-bare-loop form))]
      (try-loop-sugar rewritten)
      (map-kids try-loop-sugar form 2))

    (and (seq? form) (= 'wasm/block (first form)))
    (if-let [rewritten (or (collapse-value-block form)
                           (collapse-scope form)
                           (collapse-L-M-N-pattern form)
                           (collapse-block-loop-until form))]
      (try-loop-sugar rewritten)
      (map-kids try-loop-sugar form 1))

    (seq? form)
    (map-kids try-loop-sugar form 1)

    (vector? form)
    (map-kids try-loop-sugar form 0)

    :else form))

;; ============================================================================
;; W5 slice 8i: hoist (wasm/when c (wasm/return v)) out of tail-position
;; cond :else bodies — they become new cond clauses. Only applies in
;; tail-position (fn body, wasm/loop body, cond branches of tail-position
;; conds, tail of do/let). The transformation is semantics-preserving
;; because the hoisted value becomes the value of the cond (which is the
;; fn's result) — equivalent to returning it.
;; ============================================================================

(defn- when-return-form?
  "Shape `(wasm/when <cond> (wasm/return <val>))` — nothing else in the body."
  [expr]
  (and (seq? expr)
       (= 'wasm/when (first expr))
       (= 3 (count expr))
       (let [body (nth expr 2)]
         (and (seq? body) (= 'wasm/return (first body)) (= 2 (count body))))))

(defn- when-return-parts [expr]
  ;; expr = (wasm/when cond (wasm/return val))  →  [cond val]
  ;; (wasm/return val) has exactly 2 elements: 'wasm/return and val.
  [(nth expr 1) (nth (nth expr 2) 1)])

(defn- split-leading-when-returns
  "From `do-body` (a seq of exprs), peel off leading (wasm/when c (wasm/return
   v)) forms. Returns [[c v]*] plus the remainder (at least one expr)."
  [do-body]
  (loop [bs (vec do-body), pairs []]
    (let [h (first bs)]
      (if (and h (when-return-form? h))
        (recur (subvec bs 1) (conj pairs (when-return-parts h)))
        [pairs bs]))))

(declare hoist-returns)

(defn- hoist-returns-cond
  "Lift leading `(wasm/when c (wasm/return v))` forms from the :else branch of
   a tail-position cond into new cond clauses. The :else's remaining
   body becomes the new tail."
  [cond-form]
  (let [clauses (vec (rest cond-form))
        n       (count clauses)]
    (if (< n 2)
      cond-form
      ;; Last two tokens must be `:else body`.
      (let [last-test (nth clauses (- n 2))
            last-body (nth clauses (- n 1))
            prefix    (subvec clauses 0 (- n 2))]
        (if-not (= :else last-test)
          cond-form
          ;; Body in tail position — recurse into it first to catch
          ;; nested conds, then peel any leading wasm/when-returns.
          (let [recursed-body (hoist-returns last-body)
                do-body (when (and (seq? recursed-body)
                                   (= 'wasm/do (first recursed-body)))
                          (vec (rest recursed-body)))]
            (if (nil? do-body)
              ;; :else isn't a wasm/do — leave unchanged except for recursion.
              (apply list 'wasm/cond (concat prefix [:else recursed-body]))
              (let [[hoists rest-body] (split-leading-when-returns do-body)]
                (if (empty? hoists)
                  (apply list 'wasm/cond (concat prefix [:else recursed-body]))
                  (let [hoisted-clauses (mapcat identity hoists)
                        new-else (cond
                                   (empty? rest-body) '(wasm/nop)
                                   (= 1 (count rest-body)) (first rest-body)
                                   :else (apply list 'wasm/do rest-body))]
                    (apply list 'wasm/cond
                           (concat prefix
                                   hoisted-clauses
                                   [:else new-else]))))))))))))

(defn- hoist-returns
  "Walk `expr` under a tail-position assumption, rewriting
   tail-position cond forms whose :else contains leading wasm/when+wasm/return
   into flattened cond clauses. Only descends into positions that
   preserve tail-ness."
  [expr]
  (cond
    (not (seq? expr)) expr

    (= 'wasm/cond (first expr))
    (hoist-returns-cond expr)

    (and (= 'wasm/if (first expr)) (= 4 (count expr)))
    ;; Both branches of an if remain in tail position. (An if with its
    ;; block type stated, `(wasm/if :- T c t e)`, is left as it is.)
    (let [[_ c t e] expr]
      (list 'wasm/if c (hoist-returns t) (hoist-returns e)))

    (= 'wasm/when (first expr))
    ;; body is void (when is a statement); no tail transformation.
    expr

    (= 'wasm/do (first expr))
    ;; Only the last expr is in tail position.
    (let [exprs (vec (rest expr))
          n (count exprs)]
      (if (zero? n)
        expr
        (apply list 'wasm/do
               (conj (subvec exprs 0 (dec n))
                     (hoist-returns (nth exprs (dec n)))))))

    (= 'wasm/let (first expr))
    ;; let body's last form is in tail position.
    (let [bindings (nth expr 1)
          body     (vec (drop 2 expr))
          n        (count body)]
      (if (zero? n)
        expr
        (apply list 'wasm/let bindings
               (conj (subvec body 0 (dec n))
                     (hoist-returns (nth body (dec n)))))))

    (= 'wasm/loop (first expr))
    ;; (wasm/loop [bindings] body) — body in tail position (the value of
    ;; the loop is the fn's result). Legacy (wasm/loop <label> body…)
    ;; also has last form in tail position.
    (let [head (nth expr 1)]
      (cond
        (vector? head)
        (let [body (vec (drop 2 expr))
              n (count body)]
          (if (zero? n)
            expr
            (apply list 'wasm/loop head
                   (conj (subvec body 0 (dec n))
                         (hoist-returns (nth body (dec n)))))))

        :else expr))

    :else expr))

;; ============================================================================
;; Public entry
;; ============================================================================

;; ============================================================================
;; Level 1 post-pass — fold clang's C-runtime boilerplate
;; ============================================================================
;;
;; Every clang `--target=wasm32 -Wl,--export-all` module ships the same
;; 21 module fields: 10 runtime globals (stack/heap/memory/table/data/
;; dso markers), 10 exports (one per global + memory + __wasm_call_ctors),
;; and the empty $__wasm_call_ctors defn. Forty lines of noise that
;; have nothing to do with the library's actual code.
;;
;; If the fingerprint matches exactly, replace the whole set with a
;; single `(wasm/clang-runtime)` marker at the module top. This is an
;; ingest-only transform today — vs-to-wat hasn't been taught to expand
;; it back. If you need byte-identical round-trip of an ingested
;; clang module, don't apply Level 1.

(def ^:private clang-runtime-export-names
  ;; The 9 runtime globals clang exports by semantic name. (The 10th,
  ;; __stack_pointer, is named directly on its `(wasm/global)` form.
  ;; __wasm_call_ctors isn't here because its export gets auto-folded
  ;; into the matching public (wasm/defn) by module->vs's auto-export
  ;; step, so it never appears as a free-standing export.)
  #{"__dso_handle" "__data_end"
    "__stack_low" "__stack_high" "__global_base"
    "__heap_base" "__heap_end" "__memory_base" "__table_base"})

(defn- clang-runtime-fold
  "Module-form post-pass. Recognises clang's standard wasm32 runtime
   boilerplate and collapses it to a single `(wasm/clang-runtime)` marker
   at the module top. Detection is export-driven — clang always names
   these symbols via exports even when the underlying globals are
   anonymous (Level-0 synthesizes $g<idx> for those).

   Fingerprint (all required):
     • 9 exports matching clang-runtime-export-names by public name
     • memory export by any name
     • `__stack_pointer` mutable global (the one named runtime global)
     • `__wasm_call_ctors` defn whose body is just (wasm/nop)

   Returns the module with the matching fields stripped + the marker
   inserted, or the original module if the fingerprint doesn't match."
  [module-form]
  (let [parts (vec (rest module-form))
        seq? (fn [x] (and (list? x) (seq x)))
        w-head? (fn [sym] (fn [f] (and (seq? f) (= sym (first f)))))
        globals (filterv (w-head? 'wasm/global) parts)
        defns   (filterv (fn [f] (and (seq? f)
                                      (or (= 'wasm/defn (first f))
                                          (= 'wasm/defn- (first f)))))
                         parts)
        exports (filterv (w-head? 'wasm/export) parts)
        export-name (fn [e] (when (> (count e) 1) (nth e 1)))
        export-kind (fn [e] (when (> (count e) 2) (nth e 2)))
        ctors-defn
        (first (filter (fn [d] (= '__wasm_call_ctors (nth d 1 nil)))
                       defns))
        stack-pointer-global
        (first (filter (fn [g] (= '__stack_pointer (nth g 1 nil)))
                       globals))
        export-names-present
        (set (keep export-name exports))
        has-memory-export? (some (fn [e] (= :memory (export-kind e)))
                                 exports)
        ctors-body
        (when ctors-defn
          (let [rest-d (drop 2 ctors-defn)
                rest-d (if (map? (first rest-d)) (rest rest-d) rest-d)]
            (if (vector? (first rest-d)) (rest rest-d) rest-d)))
        ctors-empty? (and ctors-body
                          (= 1 (count ctors-body))
                          (= '(wasm/nop) (first ctors-body)))
        all-runtime-exports?
        (every? (fn [n] (contains? export-names-present n))
                clang-runtime-export-names)]
    (if (and stack-pointer-global
             ctors-empty?
             has-memory-export?
             all-runtime-exports?)
      ;; Fold. Strip: __stack_pointer global + all anonymous $g<idx>
      ;; globals (those synthesized by Level-0 for the 9 anon ones) +
      ;; __wasm_call_ctors defn + all matching exports + memory export.
      (let [anon-global? (fn [g]
                           (let [n (nth g 1 nil)]
                             (and (symbol? n)
                                  (clojure.string/starts-with?
                                    (name n) "g"))))
            fold-global? (fn [g]
                           (let [n (nth g 1 nil)]
                             (or (= '__stack_pointer n)
                                 (anon-global? g))))
            fold-export? (fn [e]
                           (or (= :memory (export-kind e))
                               (contains? clang-runtime-export-names
                                          (export-name e))))
            fold-ctors?  (fn [d] (= '__wasm_call_ctors (nth d 1 nil)))
            kept (filterv
                   (fn [f]
                     (not (or (and (seq? f) (= 'wasm/global (first f))
                                   (fold-global? f))
                              (and (seq? f)
                                   (or (= 'wasm/defn (first f))
                                       (= 'wasm/defn- (first f)))
                                   (fold-ctors? f))
                              (and (seq? f) (= 'wasm/export (first f))
                                   (fold-export? f)))))
                   parts)]
        (apply list 'wasm/module (cons '(wasm/clang-runtime) kept)))
      module-form)))

;; ============================================================================
;; Level 2 post-pass — drop dead type declarations
;; ============================================================================
;;
;; Foreign compilers emit a `(type $N (func …))` declaration for every
;; distinct function signature in the module, then reference it from
;; each func header as `(type N)`. Our func parser drops those
;; back-refs (VS defns already carry signatures in their param/result
;; declarations), so the type declarations end up referenced nowhere
;; except via the now-stripped back-refs and are dead.
;;
;; Safe rewrite: collect every `(wasm/type name …)` at module top, count
;; references to each name anywhere in the rest of the module, drop
;; declarations with zero references. `call_indirect` + GC struct/
;; array ops keep their type refs, so those stay intact.

(defn- symbols-in-step
  "`acc` (a set) with every symbol of `f` — a read-only walk, the set
   grown only at a symbol not in it."
  [acc f]
  (cond
    (symbol? f) (if (contains? acc f) acc (conj acc f))
    (or (seq? f) (vector? f)) (reduce symbols-in-step acc f)
    (map? f) (reduce symbols-in-step acc (concat (keys f) (vals f)))
    :else acc))

(defn- dead-type-elim
  "Module-form post-pass. Strip `(wasm/type name …)` forms at module top
   whose name isn't referenced anywhere else in the module body."
  [module-form]
  (let [parts (vec (rest module-form))
        type-forms (filterv (fn [f] (and (seq? f) (= 'wasm/type (first f))))
                            parts)
        non-type-forms (filterv (fn [f] (not (and (seq? f)
                                                  (= 'wasm/type (first f)))))
                                parts)
        ;; every symbol of the non-type forms, in one read-only walk (a
        ;; walk per type re-read the whole module that often). Types don't
        ;; reference other types in our DSL (struct/array field types are
        ;; keywords or (ref T) forms), so only non-type forms need scanning.
        live (reduce symbols-in-step #{} non-type-forms)
        live-type?
        (fn [t] (contains? live (nth t 1 nil)))
        kept-types (filterv live-type? type-forms)]
    (apply list 'wasm/module
           (concat kept-types non-type-forms))))

;; ============================================================================
;; Level 3a — structural rewrites on defn bodies
;; ============================================================================
;;
;; WASM control constructs (block + br, loop + br-if) are strictly more
;; general than Clojure's (if, cond, when, loop/recur). In cases where
;; foreign-compiler output happens to land in a sub-shape that Clojure
;; CAN express, we rewrite.
;;
;;   (wasm/block L body…) with L unreferenced        →  (wasm/do body…)  (or
;;                                                    just body if single)
;;   (wasm/loop  L body…) with L unreferenced        →  (wasm/do body…)
;;
;;   (wasm/block L (wasm/br-if L c) rest)               →  (wasm/if c (wasm/nop) rest)
;;     where L isn't referenced elsewhere           — classic guard.
;;
;;   (wasm/block L (wasm/br-if L c1) (wasm/br-if L c2) rest)  →
;;     (wasm/if c1 (wasm/nop) (wasm/if c2 (wasm/nop) rest))   — nested; downstream
;;                                                    collapse-to-cond
;;                                                    can flatten to
;;                                                    (wasm/cond c1 nop c2 nop
;;                                                            :else rest)
;;
;; Safety: we never rewrite a block whose label is referenced anywhere
;; deeper than the leading guard-br-if sequence — that indicates a
;; multi-level exit that Clojure doesn't express directly.

(defn- defn-body-parts
  "Given a (wasm/defn name [opts?] params body…) form, return a tuple
   [prefix body-exprs] where `prefix` is everything up to and
   including the params vector and `body-exprs` is the vector of body
   forms. Restoration: (into prefix body-exprs)."
  [defn-form]
  (let [head  (first defn-form)
        fname (nth defn-form 1)
        maybe-opts (nth defn-form 2 nil)
        has-opts? (map? maybe-opts)
        params-idx (if has-opts? 3 2)
        params (nth defn-form params-idx)
        body   (drop (inc params-idx) defn-form)]
    [(if has-opts?
       [head fname maybe-opts params]
       [head fname params])
     (vec body)]))

(defn- same-form?
  "True when `b` is `a` as it was: equal, and a vector where `a` is one
   (value equality — a program has no identity test on this runtime:
   `identical?` reads as the host leg's strict-equal?, which a compiled
   program cannot reach; `=` stops at the first difference)."
  [a b]
  (and (= (vector? a) (vector? b)) (= a b)))

(defn- map-kids
  "`form` (a list or a vector) with `g` applied once to each child from
   index `from` on: `form` itself when `g` returned every child as it was
   (same-form?), else a new list / vector. Nothing is built for a subtree
   a rewrite leaves alone — every node built is kept until the process exits
   (the tokenizer's note), and the uplift walks every defn once per rewrite
   per round. MEASURED: the parity driver's largest L3b twin (241 KB of WAT)
   ran the 2 GiB slab out when every pass rebuilt every node."
  [g form from]
  (if (seq? form)
    (loop [xs form, i 0]
      (if (empty? xs)
        form
        (let [c (first xs)
              c' (if (< i from) c (g c))]
          (if (same-form? c c')
            (recur (rest xs) (inc i))
            (apply list (concat (take i form) [c'] (map g (rest xs))))))))
    (let [n (count form)]
      (loop [i from]
        (if (>= i n)
          form
          (let [c (nth form i)
                c' (g c)]
            (if (same-form? c c')
              (recur (inc i))
              (mapv (fn [j] (cond (< j i) (nth form j) (= j i) c' :else (g (nth form j))))
                    (range n)))))))))

(defn- walk-tree
  "Generic structural walk: apply `f` bottom-up to every seq/vector
   node of the tree. Preserves form types (seq stays seq, vector stays
   vector). A node whose children the walk left as they were is handed to
   `f` as it is (map-kids)."
  [f form]
  (if (or (seq? form) (vector? form))
    (f (map-kids (fn [c] (walk-tree f c)) form 0))
    (f form)))

(defn- dead-label-elim-once
  "Single-node rewrite: if form is (wasm/block L body…) or (wasm/loop L body…)
   and L is referenced nowhere in body, unwrap.
     single body form → return it directly
     zero body forms  → return (wasm/nop)
     multiple         → return (wasm/do body…)
   Non-matching forms returned unchanged.

   A typed form, (wasm/block L :- T body…) — the shape `value-block-form?`
   names, what the reverse parser writes for `(block (result T) …)` —
   carries its result type after the label, so its body starts at 4, not 2.
   Unwrapping it at 2 left `:- T` as the first two body forms:
   `(wasm/do :- :i32 …)`, which vs-to-wat rejects (`unrecognized body form :-`).

   IMPORTANT: skips the Clojure-style (wasm/loop [bindings] body…) shape —
   position 1 is a bindings vector there, not a label, and the
   `(wasm/recur …)` calls inside reference the enclosing loop by position,
   not by a named label. Stripping would be catastrophic (the recur
   would have nothing to recur to)."
  [form]
  (if (and (seq? form)
           (>= (count form) 2)
           (or (= 'wasm/block (first form)) (= 'wasm/loop (first form)))
           ;; Skip (wasm/loop [bindings] …) — not label-wrapped.
           (not (and (= 'wasm/loop (first form))
                     (vector? (nth form 1)))))
    (let [label (nth form 1)
          body  (drop (if (= :- (nth form 2 nil)) 4 2) form)
          live? (some (fn [e] (references-label? e label)) body)]
      (if live?
        form
        (cond
          (empty? body) '(wasm/nop)
          (= 1 (count body)) (first body)
          :else (apply list 'wasm/do body))))
    form))

(defn- block-guard-to-if-once
  "Single-node rewrite: (wasm/block L (wasm/br-if L c1) … (wasm/br-if L cN) rest…)
   where L is referenced ONLY by those leading br-ifs becomes
     (wasm/if c1 (wasm/nop) (wasm/if c2 (wasm/nop) … <rest-body>))
   Nested `wasm/if` is emitted so the existing collapse-to-cond can flatten
   multi-condition chains into a canonical (wasm/cond …).

   Non-matching forms returned unchanged."
  [form]
  (if (and (seq? form)
           (>= (count form) 3)
           (= 'wasm/block (first form)))
    (let [label (nth form 1)
          body  (vec (drop 2 form))
          ;; Count leading br-ifs targeting `label`. Use an explicit
          ;; loop that returns the split-index (no vector destructuring,
          ;; which some VS runtimes don't unpack the way Clojure does).
          split-idx
          (loop [i 0]
            (if (< i (count body))
              (let [e (nth body i)]
                (if (and (seq? e)
                         (= 'wasm/br-if (first e))
                         (= 3 (count e))
                         (= label (nth e 1)))
                  (recur (inc i))
                  i))
              i))
          guards (subvec body 0 split-idx)
          tail   (subvec body split-idx)
          ;; Safety: label must not appear anywhere in the tail, or
          ;; in the condition exprs of the guards (that'd make the
          ;; guard self-referential which we can't collapse).
          tail-clean? (not (some (fn [e] (references-label? e label)) tail))
          guards-clean? (every?
                          (fn [g] (not (references-label? (nth g 2) label)))
                          guards)]
      (if (and (pos? (count guards)) tail-clean? guards-clean?)
        (let [rest-expr (cond
                          (empty? tail) '(wasm/nop)
                          (= 1 (count tail)) (first tail)
                          :else (apply list 'wasm/do tail))]
          ;; Fold right-to-left via explicit loop over indices (avoids
          ;; a reduce + nth interaction that tripped in this runtime).
          (loop [j (dec (count guards))
                 inner rest-expr]
            (if (< j 0)
              inner
              (let [g (nth guards j)
                    g-cond (nth g 2)]
                (recur (dec j)
                       (list 'wasm/if g-cond '(wasm/nop) inner))))))
        form))
    form))

(defn- defn-with-body
  "The defn `part` (split by defn-body-parts into `prefix` and the vector
   `body`) with its body forms `body'`: `part` itself when every body form
   came back as it was (map-kids' note)."
  [part prefix body body']
  (loop [i 0]
    (cond
      (>= i (count body)) part
      (same-form? (nth body i) (nth body' i)) (recur (inc i))
      :else (apply list (concat prefix body')))))

(defn- apply-to-defn-bodies
  "Run `xform` (a form → form rewriter) over every expression in every
   defn body in the module. `xform` is applied bottom-up via walk-tree
   so nested blocks/loops get a chance before their parents."
  [module-form xform]
  (apply list 'wasm/module
         (map (fn [part]
                (if (and (seq? part)
                         (or (= 'wasm/defn (first part))
                             (= 'wasm/defn- (first part))))
                  (let [[prefix body] (defn-body-parts part)
                        body' (mapv (fn [e] (walk-tree xform e)) body)]
                    (defn-with-body part prefix body body'))
                  part))
              (rest module-form))))

(defn- apply-walker-to-defn-bodies
  "Like apply-to-defn-bodies but passes each body form wholesale to
   `walker` (a function that does its own recursive walk). Used for
   try-loop-sugar, which walks itself — applying it via walk-tree
   would double-process."
  [module-form walker]
  (apply list 'wasm/module
         (map (fn [part]
                (if (and (seq? part)
                         (or (= 'wasm/defn (first part))
                             (= 'wasm/defn- (first part))))
                  (let [[prefix body] (defn-body-parts part)
                        body' (mapv walker body)]
                    (defn-with-body part prefix body body'))
                  part))
              (rest module-form))))

(defn- splat-do-body
  "If `expr` is (wasm/do a b c …), return the seq (a b c …).
   Otherwise return the 1-element seq (expr).
   Used to splice body forms under a new wrapper."
  [expr]
  (if (and (seq? expr) (= 'wasm/do (first expr)))
    (rest expr)
    (list expr)))

(defn- count-reads
  "Count READ occurrences of symbol `name` in `expr`. A 'read' is a
   bare-symbol occurrence of `name` outside a known write-target
   position. Write-target positions excluded:
     - index 1 of (wasm/set!      <name> v) — write target
     - index 1 of (wasm/local-tee <name> v) — write target
     - binding-name positions in (wasm/let [bindings] body…):
         [n1 :- t1 i1 n2 :- t2 i2 …]  — annotated: names at 0,4,8,…
         [n1 i1 n2 i2 …]               — sugared:  names at 0,2,4,…
   Shadowing is NOT tracked: nested (wasm/let [name …]) does not
   re-scope `name`. Clang-emitted code doesn't shadow locals, which
   is the intended use.

   Pure-functional. Uses an explicit loop/recur work-stack; no
   atoms / swap! / letfn — which would Promise-wrap the return in
   the current VS runtime."
  [name expr]
  (loop [stack (list expr), n 0]
    (if (empty? stack)
      n
      (let [f (first stack)
            rest-stack (rest stack)]
        (cond
          (= f name)
          (recur rest-stack (inc n))

          ;; (wasm/set! x v) / (wasm/local-tee x v) — descend only into v.
          (and (seq? f)
               (= 3 (count f))
               (or (= 'wasm/set!      (first f))
                   (= 'wasm/local-tee (first f))))
          (recur (conj rest-stack (nth f 2)) n)

          ;; (wasm/let [bindings] body…) — descend into init-values + body,
          ;; skip binding-name positions.
          (and (seq? f)
               (= 'wasm/let (first f))
               (>= (count f) 2)
               (vector? (nth f 1)))
          (let [bindings (nth f 1)
                body (drop 2 f)
                init-values
                (loop [i 0, vs []]
                  (cond
                    (>= i (count bindings)) vs
                    (= :- (nth bindings (inc i) nil))
                    (recur (+ i 4)
                           (conj vs (nth bindings (+ i 3))))
                    :else
                    (recur (+ i 2)
                           (conj vs (nth bindings (inc i))))))]
            (recur (concat init-values body rest-stack) n))

          ;; Collection — descend into all children.
          (coll? f)
          (recur (concat (seq f) rest-stack) n)

          :else
          (recur rest-stack n))))))

;; A first-use tee is not hoisted into its let's init: the tee-to-let hoist
;; (`(wasm/let [x 0] … (wasm/local-tee x v) …)` → `(wasm/let [x v] … x …)`) is
;; retired. It changed the program — the init emits as a local.set at the
;; let's head (inside `(block (result T) …)` in a valued fn) and the tee as a
;; local.get — where VS-authored WAT passes through wat->vs unchanged. MEASURED:
;; the parity driver's L3b twins (toolchain/dsl-backend-parity) hoisted the
;; backend's first-use tees and re-emitted another program.

(defn- single-use-tee-elim-in-defn
  "Whole-defn transform. For every (wasm/local-tee x v) anywhere in the
   defn body where `x` has zero READ occurrences across the whole
   body, rewrite the tee to just v — the set-component is dead.

   Writes to x via (wasm/set! x …) or other (wasm/local-tee x …) elsewhere
   don't count as reads. If nothing READS x, this tee is a dead
   store even if other writes exist — they're all dead together.

   The outer (wasm/let [x …]) declaration is left in place (x becomes a
   dead local). Dropping orphan let-bindings is a separate slice."
  [defn-form]
  (let [[prefix body] (defn-body-parts defn-form)
        body-expr (apply list 'wasm/do body)
        rewrite-expr
        (fn [expr]
          (walk-tree
            (fn [form]
              (if (and (seq? form)
                       (= 'wasm/local-tee (first form))
                       (= 3 (count form)))
                (let [x (nth form 1)
                      v (nth form 2)]
                  (if (zero? (count-reads x body-expr))
                    v
                    form))
                form))
            expr))
        new-body (mapv rewrite-expr body)]
    (apply list (concat prefix new-body))))

(defn- apply-single-use-tee-elim
  "Module-level post-pass. Runs single-use-tee-elim on every defn."
  [module-form]
  (apply list 'wasm/module
         (map (fn [part]
                (if (and (seq? part)
                         (or (= 'wasm/defn  (first part))
                             (= 'wasm/defn- (first part))))
                  (single-use-tee-elim-in-defn part)
                  part))
              (rest module-form))))

(defn- if-to-when-once
  "Level-3b single-node rewrite. Folds the (wasm/nop)-branch idiom that
   L3a's block-guard-to-if emits into canonical Clojure:

     (wasm/if c (wasm/nop) (wasm/nop)) → (wasm/nop)
     (wasm/if c t       (wasm/nop)) → (wasm/when          c  <splat-t>)
     (wasm/if c (wasm/nop) e)       → (wasm/when (wasm/not c)   <splat-e>)

   where splat unwraps a (wasm/do …) body into variadic forms under the
   new (wasm/when …) head. Non-matching (wasm/if …) forms — those where
   neither branch is a bare (wasm/nop) — are returned unchanged and fall
   through to downstream cond-collapse passes.

   Applied bottom-up so that nested (wasm/if c1 (wasm/nop) (wasm/if c2 (wasm/nop) e))
   shapes from chained br-if guards collapse one level at a time; the
   outer (wasm/when (wasm/not c1) (wasm/when (wasm/not c2) e)) is the stable form
   (further flattening to (wasm/and …) is a future slice)."
  [form]
  (if (and (seq? form)
           (= 4 (count form))
           (= 'wasm/if (first form)))
    (let [c (nth form 1)
          t (nth form 2)
          e (nth form 3)
          nop-form '(wasm/nop)
          t-nop? (= t nop-form)
          e-nop? (= e nop-form)]
      (cond
        (and t-nop? e-nop?) nop-form
        e-nop? (apply list 'wasm/when c (splat-do-body t))
        t-nop? (apply list 'wasm/when (list 'wasm/not c) (splat-do-body e))
        :else form))
    form))

;; ============================================================================
;; Level 3c — rename synthesized `p<N>` / `l<N>` / `B<N>` names
;; ============================================================================
;;
;; normalize-foreign-body synthesizes anonymous-positional names:
;;   p0, p1, p2, …   — params
;;   l0, l1, l2, …   — locals (by declaration index)
;;   B1, B2, B3, …   — anonymous block / loop labels
;;
;; These are positional markers, not semantic. Renaming them to short
;; Clojure-style letters dramatically improves readability without
;; breaking byte-identical round-trip within ingest-only mode.
;;
;; Pools (per-defn, assigned in first-appearance order):
;;   params  → x y z w a b c d      (single letters, common arg names)
;;   locals  → i j k m n p q r       (common loop / temp names)
;;   labels  → L M N P Q R S T       (distinct capital prefix)
;;
;; Pool overflow (> 8 of any kind) leaves the original name untouched.

(def ^:private synth-param-pool ['x 'y 'z 'w 'a 'b 'c 'd])
(def ^:private synth-local-pool ['i 'j 'k 'm 'n 'p 'q 'r])
(def ^:private synth-label-pool ['L 'M 'N 'P 'Q 'R 'S 'T])

(defn- digits-after-prefix
  "If `name-str` equals `<prefix><digits>` with only ASCII digits
   after the prefix (no leading zeros per synth convention), return
   the parsed int. Otherwise nil.

   Uses js/parseInt + roundtrip comparison to reject mixed inputs
   like `p2x` (parseInt stops at the non-digit but the tail isn't
   purely numeric)."
  [name-str prefix]
  (let [n (count name-str)
        plen (count prefix)]
    (when (and (> n plen)
               (= prefix (subs name-str 0 plen)))
      (let [tail (subs name-str plen)
            as-int (js/parseInt tail 10)]
        (when (and (not (js/isNaN as-int))
                   (= tail (str as-int)))
          as-int)))))

(defn- synth-name-kind
  "If `sym` is a symbol matching the synthesized-name shape
   (p<digits>, l<digits>, or B<digits>, no leading zero), return
   [:kind <index>]. Otherwise nil. Reads the name's character codes: it
   is asked of every symbol of every defn, and a `subs` an ask is kept
   until the process exits (map-kids' note)."
  [sym]
  (when (symbol? sym)
    (let [s (name sym)
          n (count s)
          c0 (if (> n 1) (.charCodeAt s 0) -1)
          kind (cond (= c0 112) :param (= c0 108) :local (= c0 66) :label :else nil)]
      (when (and kind (or (= n 2) (not= 48 (.charCodeAt s 1))))
        (let [idx (loop [i 1, v 0]
                    (if (>= i n)
                      v
                      (let [c (.charCodeAt s i)]
                        (if (and (>= c 48) (<= c 57))
                          (recur (inc i) (+ (* v 10) (- c 48)))
                          -1))))]
          (when (>= idx 0) [kind idx]))))))

(defn- synth-pool-pick
  "Pool-indexed rename. Returns the new symbol or nil on overflow."
  [kind idx]
  (let [pool (cond
               (= kind :param) synth-param-pool
               (= kind :local) synth-local-pool
               (= kind :label) synth-label-pool
               :else nil)]
    (when (and pool (< idx (count pool)))
      (nth pool idx))))

(defn- collect-synth-step
  "collect-synth-names' walk: `acc` [seen order] with the synthesized
   symbols of `f` not yet seen — rebuilt only at a new one."
  [acc f]
  (cond
    (symbol? f) (if (and (not (contains? (nth acc 0) f)) (synth-name-kind f))
                  [(conj (nth acc 0) f) (conj (nth acc 1) f)]
                  acc)
    (or (seq? f) (vector? f)) (reduce collect-synth-step acc f)
    :else acc))

(defn- collect-synth-names
  "Walk `form`, return a vector of unique synthesized symbols
   encountered, in first-appearance order (a read-only walk)."
  [form]
  (nth (collect-synth-step [#{} []] form) 1))

(defn- build-rename-map
  "From the list of synthesized names found in a defn body,
   build a {original → new} map. Per-kind pool index assigned
   in first-appearance order."
  [synth-names]
  (loop [names synth-names
         counts {:param 0 :local 0 :label 0}
         m {}]
    (if (empty? names)
      m
      (let [sym (first names)
            kind (first (synth-name-kind sym))
            idx (get counts kind)
            picked (synth-pool-pick kind idx)]
        (recur (rest names)
               (update counts kind inc)
               (if picked (assoc m sym picked) m))))))

(defn- apply-rename-map-in-defn
  "Walk-tree rewrite: replace every occurrence of a synthesized symbol
   in `defn-form` with its pool pick from `rename-map`. Params vector
   is rewritten too."
  [rename-map defn-form]
  (walk-tree
    (fn [form]
      (if (and (symbol? form) (contains? rename-map form))
        (get rename-map form)
        form))
    defn-form))

(defn- rename-synth-in-defn
  "Whole-defn transform. Collect synthesized names, assign pool
   picks, rewrite."
  [defn-form]
  (let [[_ body] (defn-body-parts defn-form)
        params (nth defn-form
                    (if (map? (nth defn-form 2 nil)) 3 2))
        scan-subject (apply list 'wasm/do (cons params body))
        synth-names (collect-synth-names scan-subject)
        rename-map (build-rename-map synth-names)]
    (if (empty? rename-map)
      defn-form
      (apply-rename-map-in-defn rename-map defn-form))))

(defn- apply-synth-rename
  "Module-level post-pass. Runs rename-synth-in-defn on every defn."
  [module-form]
  (apply list 'wasm/module
         (map (fn [part]
                (if (and (seq? part)
                         (or (= 'wasm/defn  (first part))
                             (= 'wasm/defn- (first part))))
                  (rename-synth-in-defn part)
                  part))
              (rest module-form))))

(defn- strip-w-prefix-sym
  "If `s` is a symbol whose namespace is 'wasm', return a bare symbol with
   the same name. Otherwise return `s` unchanged. Example: 'wasm/defn- →
   'defn-, 'wasm/+ → '+."
  [s]
  (if (and (symbol? s)
           (= "wasm" (namespace s)))
    (symbol (name s))
    s))

(defn- strip-w-in-module
  "Post-process: inside the body of a (wasm/module …) form, strip the
   'wasm/' prefix from every symbol. Keeps the outer wasm/module tag so
   consumers that pattern-match on it still work (wasm/module is the
   bridging macro that adds the prefixes back at expansion time,
   after which vs-to-wat sees its usual canonical form).

   The output reads as idiomatic Clojure: (wasm/module (defn- f [x]
   (cond (zero? x) nil …))) — less visual noise, same data."
  [module-form]
  (if (and (seq? module-form) (= 'wasm/module (first module-form)))
    (apply list 'wasm/module
           (map (fn [node]
                  (walk-tree strip-w-prefix-sym node))
                (rest module-form)))
    module-form))

(defn- collect-tag-keywords
  "Walk `form` and return a seq of unique keyword tags of the shape
   :continue or :exit-<label>. Used by lower-keyword-tags to assign
   integer codes."
  [form]
  (let [acc (atom #{})]
    (walk-tree
      (fn [f]
        (when (and (keyword? f)
                   (let [nm (name f)]
                     (or (= nm "continue")
                         (clojure.string/starts-with? nm "exit-"))))
          (swap! acc conj f))
        f)
      form)
    (vec @acc)))

(defn- lower-keyword-tags
  "Replace every :continue / :exit-<L> keyword in `form` with a
   distinct integer literal. Assigns :continue → 0 (so the common
   fall-through case compares against zero, a single-byte WAT
   constant) and each other keyword → 1, 2, 3, … in encounter order.

   After this pass the form contains only numeric tags — vs-to-wat can
   infer i32 types for the (let [r …]) bindings that previously held
   keyword values, and (= r :exit-L) compiles as a plain i32 eq."
  [form]
  (let [tags (collect-tag-keywords form)
        ;; :continue always gets 0 when present; others get 1..N in
        ;; the order they appear in `tags`.
        continue-tag :continue
        others (filterv (fn [k] (not= k continue-tag)) tags)
        has-continue? (some (fn [k] (= k continue-tag)) tags)
        tag->code (loop [acc {}
                         i (if has-continue? 1 0)
                         rs (seq others)]
                    (if (empty? rs)
                      (if has-continue?
                        (assoc acc continue-tag 0)
                        acc)
                      (recur (assoc acc (first rs) i)
                             (inc i)
                             (rest rs))))]
    (walk-tree
      (fn [f]
        (if (contains? tag->code f)
          (get tag->code f)
          f))
      form)))

(defn- binding-types
  "{sym type} for the `name :- type init` bindings of a let / loop binding
   vector (a bare `name init` binding is i32 and named nowhere)."
  [bs]
  (loop [i 0, acc {}]
    (cond
      (>= i (count bs)) acc
      (= :- (nth bs (inc i) nil)) (recur (+ i 4) (assoc acc (nth bs i) (nth bs (+ i 2))))
      :else (recur (+ i 2) acc))))

(defn- declared-locals-step
  "A defn's declared locals: `acc` [types names] with every
   (wasm/let […] …) / (wasm/loop […] …) binding vector in `f` — types
   {sym type} of its annotated (non-i32) bindings, names every name it
   binds (module->vs binds each local in the let it builds, its params
   not among them). Read-only; `acc` rebuilt only at a binding vector (a
   merge / into per node allocated per node of the defn, per pass)."
  [acc f]
  (cond
    (seq? f)
    (reduce declared-locals-step
            (if (and (or (= 'wasm/let (first f)) (= 'wasm/loop (first f)))
                     (vector? (nth f 1 nil)))
              [(merge (nth acc 0) (binding-types (nth f 1)))
               (into (nth acc 1) (let-bindings->names (nth f 1)))]
              acc)
            (rest f))
    (vector? f) (reduce declared-locals-step acc f)
    :else acc))

(defn- apply-with-locals
  "`xform` — (fn [types names form]) — bottom-up over every defn body, as
   apply-to-defn-bodies runs a rewrite, with that defn's declared local
   types and names (declared-locals-step)."
  [module-form xform]
  (apply list 'wasm/module
         (map (fn [part]
                (if (and (seq? part)
                         (or (= 'wasm/defn  (first part))
                             (= 'wasm/defn- (first part))))
                  (let [[prefix body] (defn-body-parts part)
                        locals (declared-locals-step [{} #{}] body)
                        types (nth locals 0)
                        names (nth locals 1)
                        body' (mapv (fn [e] (walk-tree (fn [f] (xform types names f)) e)) body)]
                    (defn-with-body part prefix body body'))
                  part))
              (rest module-form))))

(defn- apply-do-sets-to-let
  "do-sets-to-let-once over every defn body (apply-with-locals)."
  [module-form]
  (apply-with-locals module-form do-sets-to-let-once))

(defn- value-let-block-once
  "Single-node rewrite, the reverse of vs-to-wat's valued let: emit :let writes
   `(wasm/let [x v …] rest…)` with a non-zero init and a value as
   `(block (result T) (local.set $x v) … rest…)`, which reads back as the
   typed block (wasm/block L :- T (wasm/set! x v) … rest…), L referenced
   nowhere. That block is the let again: its leading sets — one or more, of
   distinct let-declared locals (`names`), no init a zero
   (zero-or-typed-const?) — the bindings, annotated by `types` as
   do-sets-to-let-once annotates them, the rest (one form or more) the body.
   A non-i32 block over a bare-literal tail is left as it is (vs-to-wat types the
   literal i32). dead-label-elim and collapse-value-block unwrap a typed block
   with no reference to its label, which drops the block from the program;
   this pass runs before them."
  [types names form]
  (if (and (value-block-form? form)
           (not (some (fn [e] (references-label? e (nth form 1))) (drop 4 form))))
    (let [body (vec (drop 4 form))
          ty (nth form 3)
          k (loop [i 0, seen #{}]
              (let [s (when (< i (dec (count body))) (nth body i))]
                (if (and (seq? s) (= 'wasm/set! (first s)) (= 3 (count s))
                         (contains? names (nth s 1)) (not (contains? seen (nth s 1)))
                         (not (zero-or-typed-const? (nth s 2))))
                  (recur (inc i) (conj seen (nth s 1)))
                  i)))
          rest-forms (subvec body k)]
      (if (or (zero? k) (and (not= :i32 ty) (number? (peek rest-forms))))
        form
        (apply list 'wasm/let
               (vec (mapcat (fn [s]
                              (let [x (nth s 1)
                                    t (get types x)]
                                (if (and t (not= :i32 t)) [x :- t (nth s 2)] [x (nth s 2)])))
                            (subvec body 0 k)))
               rest-forms)))
    form))

(defn- apply-value-let-blocks
  "value-let-block-once over every defn body (apply-with-locals)."
  [module-form]
  (apply-with-locals module-form value-let-block-once))

(defn- apply-tail-hoist-returns
  "Module-level post-pass: hoist-returns over every defn's tail form — the
   fn-tail hoist module->vs gives the raw bodies, run again here because
   try-loop-sugar builds its (wasm/loop [bindings] (wasm/cond … :else …))
   after module->vs, so the :else's leading (wasm/when c (wasm/return v))
   statements first exist here (g-rt-hoist-when-return-fixpoint)."
  [module-form]
  (apply list 'wasm/module
         (map (fn [part]
                (if (and (seq? part)
                         (or (= 'wasm/defn  (first part))
                             (= 'wasm/defn- (first part))))
                  (let [[prefix body] (defn-body-parts part)
                        n (count body)]
                    (if (zero? n)
                      part
                      (apply list (concat prefix
                                          (conj (subvec body 0 (dec n))
                                                (hoist-returns (nth body (dec n))))))))
                  part))
              (rest module-form))))

(declare structural-uplift-all)

(defn- try-table-form? [f]
  (and (seq? f) (= 'wasm/try-table (first f))))

(defn- structural-uplift
  "structural-uplift-all over every module part but the defns that hold a
   `wasm/try-table`, which pass through as they are: the uplift rewrites
   control flow it reads as blocks, loops and br / br-if / br-table, and a
   try-table's catch clause is a branch too — to a block it would see as
   unreferenced and unwrap (MEASURED: the block a `[:catch gap caught]`
   targets was eliminated, and vs-to-wat refused the dangling label). The
   rewrites are per defn, so the lifted parts keep their places."
  [module-form]
  (let [parts (vec (rest module-form))
        held? (fn [p] (and (seq? p)
                           (or (= 'wasm/defn (first p)) (= 'wasm/defn- (first p)))
                           (form-some? try-table-form? p)))]
    (if-not (some held? parts)
      (structural-uplift-all module-form)
      (let [lifted (vec (rest (structural-uplift-all
                                (apply list 'wasm/module (remove held? parts)))))]
        (loop [i 0, j 0, out []]
          (if (>= i (count parts))
            (apply list 'wasm/module out)
            (let [p (nth parts i)]
              (if (held? p)
                (recur (inc i) j (conj out p))
                (recur (inc i) (inc j) (conj out (nth lifted j)))))))))))

(defn- structural-uplift-all
  "Apply Level-3a + L3b structural rewrites until no more fire. Order:
     0. value-let-block     — (wasm/block L :- T (wasm/set! x v)… rest…), L
                               unreferenced — vs-to-wat's valued let — back
                               into (wasm/let [x v …] rest…), before 2
                               unwraps the block.
     1. block-guard-to-if   — rewrite (wasm/block L (wasm/br-if L c)… rest)
                               with no mid-body refs to L into a
                               nested (wasm/if c (wasm/nop) rest) chain.
     2. dead-label-elim     — unwrap (wasm/block L body) / (wasm/loop L body)
                               when L is now referenced nowhere.
     3. if-to-when          — fold (wasm/if c (wasm/nop) body) produced by
                               block-guard-to-if into (wasm/when …) /
                               (wasm/when (wasm/not c) …). Clojure-idiom,
                               purely local rewrite.
     4. try-loop-sugar      — collapses canonical block+loop+recur
                               shapes into (wasm/loop [bindings] …).
     5. tail hoist-returns  — the fn-tail (wasm/when c (wasm/return v))
                               hoist, over the conds the sugar built.
   Iterated to a fixpoint (bounded); typically converges in 1-2 passes."
  [module-form]
  (let [converged
        (loop [m module-form, n 0]
          (if (>= n 4)
            m
            (let [m' (-> m
                         apply-value-let-blocks
                         (apply-to-defn-bodies block-guard-to-if-once)
                         (apply-to-defn-bodies dead-label-elim-once)
                         (apply-to-defn-bodies if-to-when-once)
                         apply-single-use-tee-elim
                         (apply-walker-to-defn-bodies try-loop-sugar)
                         apply-do-sets-to-let
                         apply-tail-hoist-returns)]
              (if (= m m') m (recur m' (inc n))))))]
    ;; Tag-translate is NOT idempotent — running it twice on already-
    ;; wrapped output re-wraps, piling :continue sentinels. It must run
    ;; exactly once, AFTER the fixpoint loop has settled and no further
    ;; block/loop rewrites will fire.
    (apply-tag-translate converged)))

(declare wat-module->vs)

(defn wat->vs
  "Top-level: WAT source text → VS DSL form. The returned form, when
   passed to `vs.wasm.transpile/vs-to-wat`, should re-emit the same WAT
   (modulo whitespace and fn ordering).

   Scope: W1 surface (module + func + param + result + local.get +
   iN/fN arithmetic + const + call + simple exports). W4 slice 2
   extends to control flow, slice 3 to memory/globals/SIMD/GC.

   Post-pass pipeline (ingest-only idiom folding on foreign WAT;
   VS-authored WAT passes through unchanged):
     1. Level 1  — clang-runtime boilerplate fold.
     2. Level 2  — dead type-declaration elimination.
     3. Level 3a — structural rewrites (block-guard→if, dead-label
                    elim, loop-sugar).
     4. Level 3b — (wasm/if c (wasm/nop) body) → (wasm/when …) idiom fold;
                    set!-to-recur tail collapse; single-use tee elim.
     5. Level 3c — rename synthesized `p<N>` / `l<N>` / `B<N>` to
                    short Clojure-style pool letters.
     6. Level 4  — strip the `wasm/` prefix from symbols inside the
                    module body. The outer `wasm/module` tag survives,
                    and a `wasm/module` macro (stub in
                    `src/vs/wasm/module_macro.vs`) re-adds the
                    prefix at expansion time before vs-to-wat sees
                    the form.

   Level 1+2+3+4 are ingest-only; vs-to-wat doesn't yet re-expand
   (wasm/clang-runtime) or synthesize missing type declarations. For
   strict byte-identical round-trip of a foreign module, use
   wat->vs-raw.

   2-arity: `{:best-effort? true}` — the best-effort reading (`vs
   detranspile` of a module that embeds no source): a form the reader
   does not lift stays as `(wasm/unknown-op \"<its WAT>\")` instead of
   refusing the module."
  ([wat-source] (wat->vs wat-source nil))
  ([wat-source opts]
   (-> (wat-module->vs wat-source (when (:best-effort? opts) {:best-effort? true}))
       clang-runtime-fold
       dead-type-elim
       structural-uplift
       apply-synth-rename
       strip-w-in-module)))

(defn wat->vs-lowered
  "Like wat->vs — runs the full uplift pipeline — but the result is
   round-trippable through vs-to-wat. Differences from wat->vs:
     (1) skips clang-runtime-fold (vs-to-wat can't re-expand the
         `(wasm/clang-runtime)` marker).
     (2) keeps `wasm/` prefixes on symbols inside the module (skips the
         Level-4 strip) so vs-to-wat's pattern matchers fire.
     (3) runs lower-keyword-tags so `:continue` / `:exit-<L>` become
         integer constants and `(wasm/let [r …])` bindings get i32 RHSes
         vs-to-wat can type.
   The result is the 'same' lifted form semantically, just expressed
   in primitives vs-to-wat already understands."
  [wat-source]
  (-> (wat-module->vs wat-source nil)
      dead-type-elim
      structural-uplift
      apply-synth-rename
      lower-keyword-tags))

(defn- wat-module->vs
  "WAT source → the module->vs form, before any post-pass."
  [wat-source opts]
  (let [tokens (tokenize wat-source)
        [forms _] (parse-sexpr tokens)
        module (first forms)]
    (when-not (= "module" (head module))
      (throw (ex-info "wat->vs: input does not start with (module …)"
                      {:head (head module)})))
    (module->vs module opts)))

(defn wat->vs-window
  "wat->vs's best-effort reading over one window of a module too large to read in one process
   (vs/toolchain/detranspile-wasm.vs drives it): `wat-source` is the module's text with every func outside the window
   cut to its signature, so each func keeps its place, its name and its index. Every post-pass of wat->vs but
   dead-type-elim — a type only another window's bodies name is not dead here — and, for part :funcs, but
   clang-runtime-fold, which drops a defn: a :funcs window's defns stay one per func, in order. Part :preamble reads
   the module with every func cut (its fields); part :plain is :funcs with none of the post-passes but the strip — the
   reading itself, for a window whose lifting ran its process out of memory (every intermediate form of the uplift's
   fixpoint is kept until the process exits)."
  [wat-source part]
  (let [m (wat-module->vs wat-source {:best-effort? true})]
    (if (= part :plain)
      (strip-w-in-module m)
      (-> (if (= part :preamble) (clang-runtime-fold m) m)
          structural-uplift
          apply-synth-rename
          strip-w-in-module))))

(defn wat->vs-hydrate
  "wat->vs-window's :plain reading, FAITHFUL (wat->vs-raw's: no trailing `(return v)` dropped, no leading zero-const
   `local.set` dropped) and best-effort — a form the reader does not know stays as `(wasm/unknown-op \"<its WAT>\")`:
   the reading a source map's hydrated text is (toolchain/detranspile-wasm.vs hydrate), whose body forms must stay one
   a WAT statement so each maps to the instruction its statement starts at."
  [wat-source]
  (strip-w-in-module (wat-module->vs wat-source {:best-effort? true :faithful? true})))

(defn wat->vs-raw
  "Same as wat->vs but with none of its post-passes, and FAITHFUL: no
   lossy canonicalization (a trailing `(return v)` and a leading
   zero-const `local.set` stay, no return is hoisted). Preserves the full
   module exactly as the parser produced it, so vs-to-wat produces WAT that
   assembles to the same bytes — the six kernel WATs bake-cut assembles
   round-trip through it byte for byte."
  [wat-source]
  (wat-module->vs wat-source {:faithful? true}))
