(ns vs.wasm.types
  "Type universe and name munging for the vs-wasm-interop DSL.

   Exposes:
     wasm-numeric     — the set #{:i32 :i64 :f32 :f64}
     wasm-numeric?    — predicate
     munge-name       — Clojure symbol → WAT-safe identifier
     unmunge-name     — reverse of munge-name (used by wat2vs in W4)
     infer-numeric    — pick a numeric type for a VS form given a context
     widen-numeric    — unify two numeric types (or nil on mismatch)
     type-of          — read the ^i32/^i64/^f32/^f64 metadata off a form
     numeric-op-prefix — dispatch prefix for arithmetic/compare (i32/i64/f32/f64)
     numeric-unary-ops  — DSL head → [mnemonic operand-type result-type] for
                          the numeric unary ops and conversions
     numeric-binary-ops — DSL head → [type instruction] for the float-only
                          binary ops (min / max / copysign)"
  (:require [clojure.string :as str]))

;; ----------------------------------------------------------------------------
;; Type universe
;; ----------------------------------------------------------------------------

;; The four WASM MVP scalar numeric types.
(def wasm-numeric #{:i32 :i64 :f32 :f64})

;; All WAT value types including SIMD. `:v128` is the 128-bit vector.
;; GC ref types (`(ref $T)`) are handled separately — they're compound,
;; not keywords.
(def wasm-value-type #{:i32 :i64 :f32 :f64 :v128})

(defn wasm-value-type? [t]
  (contains? wasm-value-type t))

;; SIMD lane shapes. Each shape describes how v128 is lane-sliced.
(def simd-shapes #{:i8x16 :i16x8 :i32x4 :i64x2 :f32x4 :f64x2})

(defn simd-shape? [s]
  (contains? simd-shapes s))

(defn wasm-numeric? [t]
  (contains? wasm-numeric t))

(def ^:private int-types #{:i32 :i64})
(def ^:private float-types #{:f32 :f64})

(defn int-type? [t] (contains? int-types t))
(defn float-type? [t] (contains? float-types t))

;; ----------------------------------------------------------------------------
;; Munging — Clojure identifier → WAT-safe identifier
;;
;; WAT identifiers start with $ and allow a wide character class, so we could
;; technically leave many of these alone. We munge anyway so the same token is
;; stable across languages, and so wat2vs's unmunge is deterministic.
;; ----------------------------------------------------------------------------

(def ^:private munge-pairs
  ;; Prefix-free escape scheme. Every special Clojure char becomes
  ;; `_TAG_`. `_` is NOT escaped — WAT allows it directly in
  ;; identifiers and the kernel's hand-written names (`$T_LIT`,
  ;; `$host_alloc`, etc.) depend on it round-tripping verbatim. The
  ;; theoretical collision (a Clojure sym containing `_DASH_` etc.
  ;; literally) is accepted as a user-error edge case.
  [["-"  "_DASH_"]
   ["?"  "_QMARK_"]
   ["!"  "_BANG_"]
   ["*"  "_STAR_"]
   ["/"  "_SLASH_"]
   ["<"  "_LT_"]
   [">"  "_GT_"]
   ["="  "_EQ_"]
   ["+"  "_PLUS_"]])

(def ^:private unmunge-pairs
  ;; Inverse table. Since `_` no longer escapes, there's no ordering
  ;; constraint — each `_TAG_` is prefix-free.
  [["_DASH_"    "-"]
   ["_QMARK_"   "?"]
   ["_BANG_"    "!"]
   ["_STAR_"    "*"]
   ["_SLASH_"   "/"]
   ["_LT_"      "<"]
   ["_GT_"      ">"]
   ["_EQ_"      "="]
   ["_PLUS_"    "+"]])

(defn munge-name
  "Munge a Clojure-style name into a WAT identifier body (no leading $).

   Round-trips via unmunge-name for every ident we care about."
  [sym]
  (let [s (if (symbol? sym) (name sym) (str sym))]
    (reduce (fn [acc [from to]]
              (str/replace acc from to))
            s
            munge-pairs)))

(defn unmunge-name
  "Inverse of munge-name."
  [s]
  (reduce (fn [acc [from to]]
            (str/replace acc from to))
          s
          unmunge-pairs))

;; ----------------------------------------------------------------------------
;; Type metadata + inference
;; ----------------------------------------------------------------------------

(defn type-of
  "Read an explicit ^i32/^i64/^f32/^f64 type tag off a form's metadata.
   Returns nil when absent."
  [form]
  (let [m (meta form)
        tag (cond
              (nil? m)  nil
              (:tag m)  (:tag m)
              :else     (some #(when (get m %) %) wasm-numeric))]
    (cond
      (nil? tag)     nil
      (keyword? tag) (when (wasm-numeric? tag) tag)
      (symbol? tag)  (let [k (keyword (name tag))]
                       (when (wasm-numeric? k) k))
      :else          nil)))

(defn widen-numeric
  "Unify two numeric types. Returns the shared type, or nil on mismatch.
   For W1 we require exact equality — WASM has no implicit numeric
   coercion, and clj-wasm's contract is 'both operands share a type'."
  [a b]
  (cond
    (and (nil? a) (nil? b)) nil
    (nil? a) b
    (nil? b) a
    (= a b)  a
    :else    nil))

(defn infer-numeric
  "Best-effort numeric type for a VS form in a context.

   Rules (kept deliberately simple for W1):
     1. If the form has an explicit ^type tag, use that.
     2. If it's a symbol already bound as a local in the context, use
        the local's declared type.
     3. If it's an integer literal and context supplies a hint, use
        the hint; otherwise default to :i32.
     4. If it's a floating literal and context supplies a hint, use
        the hint; otherwise default to :f64.
     5. Otherwise nil — caller must report the ambiguity.

   `ctx` is any map with (optional) keys:
     :locals    — {sym → type}
     :hint      — expected numeric type propagated from an enclosing form"
  [form ctx]
  (or (type-of form)
      (when (symbol? form)
        (get-in ctx [:locals form]))
      ;; VS's reader wraps float literals (1.0, 3.14) as Number objects
      ;; with ._isFloat = true; untagged plain JS numbers (1, 2, 40) are
      ;; integers. clojure.core's (float? x) and (integer? x) in VS both
      ;; accept every numeric value, so we can't use them here — probe
      ;; the reader's tag directly.
      (cond
        ;; BigInt literal (from WAT i64.const values > 2^53). Always i64.
        (= "bigint" (js/typeof form))
        (or (:hint ctx) :i64)

        ;; Integer-valued floats (1.0, 0.0) survive the JIT as tagged
        ;; Number objects with ._isFloat = true. Probe only on Number
        ;; objects; primitive numbers would crash the `in` check in
        ;; propOrGet.
        (and (number? form)
             (not (= "number" (js/typeof form)))
             (.-_isFloat form))
        (or (:hint ctx) :f64)

        ;; VS's `integer?` returns false for non-integer floats (3.14)
        ;; and true for integers (3) and integer-valued floats (3.0).
        ;; By this point tagged floats are ruled out, so integer? = false
        ;; implies a non-integer float literal.
        ;; An integral VALUE is an integer literal here, 1.0 and 0.0 too: the marked model's (integer? 1.0) answered
        ;; true, and encode.vs lit-type and transpile.vs parse-typed-const read an integral float the same way (i32
        ;; without a hint). Unmarked, (integer? 1.0) is false (MEASURED, pair 95a011effe3a3f6b), so the value is tested
        ;; explicitly (spec §2.6: `integer?` by value -> an explicit test); a NaN or an infinity is no integer.
        (number? form)
        (if (or (integer? form) (== form (long form)))
          (or (:hint ctx) :i32)
          (or (:hint ctx) :f64))

        :else nil)))

;; ----------------------------------------------------------------------------
;; Operator dispatch
;; ----------------------------------------------------------------------------

(defn numeric-op-prefix
  "Returns the WAT op prefix for a numeric type: :i32 → \"i32\".
   Used to build instruction names like `i32.add`, `f64.eq`."
  [t]
  (when (wasm-numeric? t)
    (name t)))

;; ----------------------------------------------------------------------------
;; Numeric op catalogue — the one table both directions read: the transpiler
;; dispatches these heads (vs-to-wat), the reverse parser maps each mnemonic back
;; to its head (wat->vs). The head is the mnemonic with `.` and `_` read as `-`
;; (`f64.convert_i32_u` → `wasm/f64-convert-i32-u`). Ops with a hand-written
;; parser of their own keep it and are not listed (wasm/f64-convert-i32 is
;; f64.convert_i32_s, wasm/f64-convert-i64 f64.convert_i64_s, wasm/i64-trunc-f64
;; i64.trunc_f64_s, wasm/i64-extend-i32-s / -u, wasm/i32-wrap-i64, and the two
;; f64/i64 reinterprets).
;; ----------------------------------------------------------------------------

(def numeric-unary-ops
  '{wasm/i32-clz    ["i32.clz"    :i32 :i32]
    wasm/i32-ctz    ["i32.ctz"    :i32 :i32]
    wasm/i32-popcnt ["i32.popcnt" :i32 :i32]
    wasm/i64-clz    ["i64.clz"    :i64 :i64]
    wasm/i64-ctz    ["i64.ctz"    :i64 :i64]
    wasm/i64-popcnt ["i64.popcnt" :i64 :i64]
    wasm/f32-abs     ["f32.abs"     :f32 :f32]
    wasm/f32-neg     ["f32.neg"     :f32 :f32]
    wasm/f32-ceil    ["f32.ceil"    :f32 :f32]
    wasm/f32-floor   ["f32.floor"   :f32 :f32]
    wasm/f32-trunc   ["f32.trunc"   :f32 :f32]
    wasm/f32-nearest ["f32.nearest" :f32 :f32]
    wasm/f32-sqrt    ["f32.sqrt"    :f32 :f32]
    wasm/f64-abs     ["f64.abs"     :f64 :f64]
    wasm/f64-neg     ["f64.neg"     :f64 :f64]
    wasm/f64-ceil    ["f64.ceil"    :f64 :f64]
    wasm/f64-floor   ["f64.floor"   :f64 :f64]
    wasm/f64-trunc   ["f64.trunc"   :f64 :f64]
    wasm/f64-nearest ["f64.nearest" :f64 :f64]
    wasm/f64-sqrt    ["f64.sqrt"    :f64 :f64]
    wasm/i32-trunc-f32-s     ["i32.trunc_f32_s"     :f32 :i32]
    wasm/i32-trunc-f32-u     ["i32.trunc_f32_u"     :f32 :i32]
    wasm/i32-trunc-f64-s     ["i32.trunc_f64_s"     :f64 :i32]
    wasm/i32-trunc-f64-u     ["i32.trunc_f64_u"     :f64 :i32]
    wasm/i64-trunc-f32-s     ["i64.trunc_f32_s"     :f32 :i64]
    wasm/i64-trunc-f32-u     ["i64.trunc_f32_u"     :f32 :i64]
    wasm/i64-trunc-f64-u     ["i64.trunc_f64_u"     :f64 :i64]
    wasm/i32-trunc-sat-f32-s ["i32.trunc_sat_f32_s" :f32 :i32]
    wasm/i32-trunc-sat-f32-u ["i32.trunc_sat_f32_u" :f32 :i32]
    wasm/i32-trunc-sat-f64-s ["i32.trunc_sat_f64_s" :f64 :i32]
    wasm/i32-trunc-sat-f64-u ["i32.trunc_sat_f64_u" :f64 :i32]
    wasm/i64-trunc-sat-f32-s ["i64.trunc_sat_f32_s" :f32 :i64]
    wasm/i64-trunc-sat-f32-u ["i64.trunc_sat_f32_u" :f32 :i64]
    wasm/i64-trunc-sat-f64-s ["i64.trunc_sat_f64_s" :f64 :i64]
    wasm/i64-trunc-sat-f64-u ["i64.trunc_sat_f64_u" :f64 :i64]
    wasm/f32-convert-i32-s ["f32.convert_i32_s" :i32 :f32]
    wasm/f32-convert-i32-u ["f32.convert_i32_u" :i32 :f32]
    wasm/f32-convert-i64-s ["f32.convert_i64_s" :i64 :f32]
    wasm/f32-convert-i64-u ["f32.convert_i64_u" :i64 :f32]
    wasm/f64-convert-i32-u ["f64.convert_i32_u" :i32 :f64]
    wasm/f64-convert-i64-u ["f64.convert_i64_u" :i64 :f64]
    wasm/f32-demote-f64      ["f32.demote_f64"      :f64 :f32]
    wasm/f64-promote-f32     ["f64.promote_f32"     :f32 :f64]
    wasm/i32-reinterpret-f32 ["i32.reinterpret_f32" :f32 :i32]
    wasm/f32-reinterpret-i32 ["f32.reinterpret_i32" :i32 :f32]
    wasm/i32-extend8-s  ["i32.extend8_s"  :i32 :i32]
    wasm/i32-extend16-s ["i32.extend16_s" :i32 :i32]
    wasm/i64-extend8-s  ["i64.extend8_s"  :i64 :i64]
    wasm/i64-extend16-s ["i64.extend16_s" :i64 :i64]
    wasm/i64-extend32-s ["i64.extend32_s" :i64 :i64]})

(def numeric-binary-ops
  '{wasm/f32-min      [:f32 "min"]
    wasm/f32-max      [:f32 "max"]
    wasm/f32-copysign [:f32 "copysign"]
    wasm/f64-min      [:f64 "min"]
    wasm/f64-max      [:f64 "max"]
    wasm/f64-copysign [:f64 "copysign"]})
