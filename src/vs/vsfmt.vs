;; vsfmt.vs — the canonical formatter: source of truth (ns vs.vsfmt).
;;
;; Ported from src/vs/vsfmt.js in two waves:
;;   · every ROSTER and
;;     every LAYOUT DECISION TABLE (the five rosters, the pairwise-clause
;;     table, the width budget, the indent deltas, the first-line-args
;;     decision chain).
;;   · Wave-A A1 (closure-waves, 2026-08-06): the BODY — the CST tree
;;     walk, memoisation, column arithmetic and comment re-attachment.
;;     format-string / format-node are the served API; vsfmt.js is
;;     deleted whole (rule 13, whole-file retirement).
;;
;; Runs compiled (`vs compile` / `vs test`), with no host interop. The
;; body calls the vs.cst grammar/navigation/editing vocabulary by its
;; qualified names; the ns form requires vs.cst, so the launcher compiles
;; cst.vs in front of this file.
;;
;; WIDTHS are what the JS twin measured: a string's UTF-16 length (-u16-len
;; — a character counts 1, an astral one 2), so a line holding é, — or 😀
;; breaks where it broke. Byte offsets (-last-byte / -first-nl over
;; .charCodeAt and the runtime's byte search) only ever locate a newline or
;; a '/'; the width of the text after it is measured in UTF-16 units again.
;;
;; MEMOISATION keys format-node's result by NODE IDENTITY and indent, as
;; the JS twin's WeakMap did, for one format-string top-level form at a
;; time; format-node standalone runs unmemoised. The entries live in each
;; wood node's memo cell (vs.cst/cst-memo-cell) under the current form's
;; epoch: a slab map cannot key by identity (it hashes content, and an
;; array key traps). The JS twin cleared its memo box in no finally (the
;; frozen emit had no try arm); here a throw past format-node leaves the
;; epoch set until the next format-string — a stale entry is only ever
;; read under its own epoch, so that is memory, never wrongness.
;;
;; Thread-safety: the rosters are immutable data +
;; pure fns; the memo box is module state set per top-level form — the
;; same single-thread contract as the JS body's module-level _fmtMemo.
(ns vs.vsfmt
  (:require [vs.cst]))

(defn vec-contains? [xs x]
  (loop [i 0]
    (if (< i (count xs))
      (if (= (nth xs i) x) true (recur (inc i)))
      false)))

;; ── the five rosters ──────────────────────────────────────────────────

;; Special forms that use "body" indentation (2 spaces, not aligned).
;; The ns sub-forms (:require …) are here so even short requires stay
;; multi-line for clean diffs; they are NOT in single-line-friendly.
(def body-forms
  ["defn" "defn-" "def" "defmacro" "defonce" "deftype" "defrecord"
   "defprotocol" "defmethod" "defmulti" "fn" "fn*" "let" "loop"
   "if" "if-let" "if-not" "if-some" "when" "when-let" "when-not"
   "when-first" "when-some" "do" "try" "catch" "finally"
   "for" "doseq" "dotimes" "while"
   "binding" "with-open" "with-redefs" "with-local-vars"
   "ns" "extend-type" "extend-protocol" "reify"
   "go" "go-loop" "thread"
   "case" "cond" "condp" "cond->>" "cond->"
   "assert" "comment" "testing"
   "defcheck"
   ":require" ":import" ":refer-clojure" ":use"])

;; Threading macros — one step per line.
(def threading ["->" "->>" "as->" "some->" "some->>" "cond->" "cond->>"])

;; Forms whose first argument is a pair-vector [name value …]; pairs stay
;; together per line when the vector breaks multi-line.
(def binding-forms
  ["let" "loop" "binding" "for" "doseq" "dotimes"
   "with-open" "with-redefs" "with-local-vars"
   "if-let" "when-let" "when-first"
   "when-some" "if-some"])

;; Body forms that try single-line layout first. Definition forms are
;; deliberately absent — defining is a "block" operation.
(def single-line-friendly
  ["fn" "fn*"
   "if" "if-not" "if-let" "if-some"
   "when" "when-not" "when-let" "when-first" "when-some"
   "catch" "finally"
   "comment" "testing" "assert"])

;; Keyword-headed ns sub-forms use 1-space indent by Clojure convention.
(def ns-subform-keywords [":require" ":import" ":refer-clojure" ":use"])

(defn body-form? [n] (vec-contains? body-forms n))
(defn threading? [n] (vec-contains? threading n))
(defn binding-form? [n] (vec-contains? binding-forms n))
(defn single-line-friendly? [n] (vec-contains? single-line-friendly n))
(defn ns-subform? [n] (vec-contains? ns-subform-keywords n))

;; `def` / `defonce` bind one value, no body — they try single-line first.
(defn simple-def? [n]
  (if (= n "def") true (if (= n "defonce") true false)))

;; ── pairwise clause forms ─────────────────────────────────────────────
;; Body args after the leader section come as test/result PAIRS; value is
;; the index of the first pair arg (condp: pred + expr lead → 3).
(def pairwise-clause-keys ["cond" "case" "condp" "cond->" "cond->>"])

(def pairwise-clause-forms
  {"cond" 1 "case" 2 "condp" 3 "cond->" 2 "cond->>" 2})

(defn pair-start [n] (get pairwise-clause-forms n))

;; ── width budget ──────────────────────────────────────────────────────
(def soft-limit 80)

;; ── body indent deltas ────────────────────────────────────────────────
;; ns sub-forms indent 1 space past the open paren; everything else 2.
(def ns-subform-indent-delta 1)
(def default-body-indent-delta 2)

(defn body-indent-delta [head]
  (if (ns-subform? head) ns-subform-indent-delta default-body-indent-delta))

;; ── first-line args decision chain (formatBodyForm) ───────────────────
;; How many args ride the head line before the body starts, keyed by the
;; (namespace-qualified-as-received) head name. -1 marks the defn family,
;; whose count depends on docstring/params shape:
;;   docstring present → 1 (name alone; docstring gets its own line)
;;   params vector (or meta-wrapped vector) at forms[2] → 2 (name+params)
;;   otherwise (multi-arity) → 1
;; A head absent from this table contributes 0 first-line args.
(def first-line-args-keys
  ["def" "defonce" "defcheck"
   "defn" "defn-" "defmacro"
   "fn" "fn*"
   "let" "loop" "binding" "for" "doseq" "dotimes"
   "with-open" "with-redefs" "with-local-vars"
   "if-let" "when-let" "when-first" "when-some" "if-some"
   "if" "if-not" "when" "when-not" "while" "assert"
   "ns" "catch" "case" "condp" "cond->" "cond->>"
   "defmethod" "deftype" "defrecord" "defprotocol" "defmulti"
   "extend-type" "extend-protocol" "reify"])

(def first-line-args-table
  {"def" 1 "defonce" 1 "defcheck" 1
   "defn" -1 "defn-" -1 "defmacro" -1
   "fn" 1 "fn*" 1
   "let" 1 "loop" 1 "binding" 1 "for" 1 "doseq" 1 "dotimes" 1
   "with-open" 1 "with-redefs" 1 "with-local-vars" 1
   "if-let" 1 "when-let" 1 "when-first" 1 "when-some" 1 "if-some" 1
   "if" 1 "if-not" 1 "when" 1 "when-not" 1 "while" 1 "assert" 1
   "ns" 1 "catch" 2 "case" 1 "condp" 2 "cond->" 1 "cond->>" 1
   "defmethod" 2 "deftype" 2 "defrecord" 2 "defprotocol" 1 "defmulti" 1
   "extend-type" 1 "extend-protocol" 1 "reify" 1})

(defn first-line-args [head has-docstring has-vector-params]
  (let [v (get first-line-args-table head)]
    (if (nil? v)
      0
      (if (= v -1)
        (if has-docstring 1 (if has-vector-params 2 1))
        v))))

;; ═════════════════════════════════════════════════════════════════════
;; THE BODY (Wave-A A1) — tree walk, memoisation, column arithmetic,
;; comment re-attachment. Ported bug-for-bug from vsfmt.js@d655e527.
;; ═════════════════════════════════════════════════════════════════════

(declare format-node)
(declare -format-bracket-collection)

;; ── small string / array helpers ──────────────────────────────────────

(defn -str-or-empty [s] (if (nil? s) "" s))

;; UTF-16 units in bytes [from, to) of s: a character counts 1 at its
;; lead byte (continuation bytes 0x80-0xBF count nothing), an astral one
;; (lead byte 0xF0+) 2.
(defn -u16-span [s from to]
  (loop [i from n 0]
    (if (< i to)
      (let [b (.charCodeAt s i)]
        (recur (inc i) (if (= (bit-and b 192) 128) n (if (>= b 240) (+ n 2) (inc n)))))
      n)))

;; Any non-ASCII byte. (Not `count`: a string's count is its characters
;; (Clojure's model), and the JS twin's width is UTF-16 units.)
(def -non-ascii-re #"[^\x00-\x7F]")

;; The UTF-16 length of s (the JS twin's .length). An ASCII string's is its
;; byte length: no byte walk.
(defn -u16-len [s]
  (let [len (.-length s)]
    (if (nil? (re-find -non-ascii-re s)) len (-u16-span s 0 len))))

;; The byte index of the last byte b of s, or -1.
(defn -last-byte [s b]
  (loop [i (dec (.-length s))]
    (cond (< i 0) -1
          (= b (.charCodeAt s i)) i
          :else (recur (dec i)))))

;; The byte index of the first '\n' of s, or -1.
(defn -first-nl [s]
  (let [i (__vs-rt-str-find s "\n" 0)] (if (nil? i) -1 i)))

;; Count '\n' chars in a string (the raw.match(/\n/g) idiom, regex-free).
(defn -nl-count [s]
  (let [len (.-length s)]
    (loop [i 0 n 0]
      (if (< i len)
        (recur (inc i) (if (= (.charCodeAt s i) 10) (inc n) n))
        n))))

;; Width of the LAST line of a string (printWidth over a rendered node).
(defn -last-line-width [s]
  (let [ln (-last-byte s 10)]
    (if (= ln -1) (-u16-len s) (-u16-span s (+ ln 1) (.-length s)))))

;; Column after appending `s` at column `col`.
(defn -advance-col [col s]
  (let [ln (-last-byte s 10)]
    (if (= ln -1) (+ col (-u16-len s)) (-u16-span s (+ ln 1) (.-length s)))))

(defn -to-str [n] (vs.cst/cst-to-string n))

;; n spaces (the JS twin's " ".repeat(n)); the common widths come from a
;; table built once at install (immutable after: rule 11).
(def -space-runs
  (let [a (vs.core/make-array 0)]
    (loop [i 0 s ""]
      (if (< i 161)
        (do (vs.core/conj! a s) (recur (inc i) (str s " ")))
        a))))

(defn -spaces [n]
  (if (< n 0)
    (throw (ex-info (str "Invalid count value: " n) {}))
    (if (< n 161)
      (vs.core/aget -space-runs n)
      (let [a (vs.core/make-array 0)]
        (loop [i 0]
          (if (< i n) (do (vs.core/conj! a " ") (recur (inc i))) (apply str a)))))))

;; The strings of an array joined with sep between them (the JS twin's
;; .join); one join over an array, never a string grown piece by piece.
(defn -join-sep [parts sep]
  (let [n (vs.core/alength parts)
        out (vs.core/make-array 0)]
    (loop [i 0]
      (if (< i n)
        (do (if (> i 0) (vs.core/conj! out sep) nil)
            (vs.core/conj! out (vs.core/aget parts i))
            (recur (inc i)))
        (apply str out)))))

;; Reverse an array in place (the JS twin's .reverse); answers it.
(defn -reverse! [arr]
  (let [n (vs.core/alength arr)]
    (loop [i 0 j (- n 1)]
      (if (< i j)
        (let [t (vs.core/aget arr i)]
          (vs.core/aset arr i (vs.core/aget arr j))
          (vs.core/aset arr j t)
          (recur (inc i) (dec j)))
        arr))))

;; ── memoisation box ───────────────────────────────────────────────────
;; Slot 0 holds nil, or the epoch of the format-string top-level form being
;; formatted; slot 1 counts epochs. A node's memo cell is an array
;; [epoch indent result indent result …] (see the header); a cell of an
;; older epoch is stale. Set per top-level form; format-node standalone
;; runs unmemoised (nil), exactly like the JS body's module-level _fmtMemo.
(def -memo-box
  (let [b (vs.core/make-array 2)]
    (vs.core/aset b 1 0)
    b))

;; A memo miss (the JS twin's undefined): a stored result is never this.
(def -miss :vs.vsfmt/miss)

(defn -memo-lookup [node indent]
  (let [ep (vs.core/aget -memo-box 0)]
    (if (nil? ep)
      -miss
      (let [cell (vs.cst/cst-memo-cell node)]
        (if (or (nil? cell) (not (= (vs.core/aget cell 0) ep)))
          -miss
          (let [n (vs.core/alength cell)]
            (loop [i 1]
              (if (< i n)
                (if (= (vs.core/aget cell i) indent) (vs.core/aget cell (+ i 1)) (recur (+ i 2)))
                -miss))))))))

(defn -memo-store [node indent result]
  (let [ep (vs.core/aget -memo-box 0)]
    (if (and (not (nil? ep)) (not (identical? result node)))
      (let [cell0 (vs.cst/cst-memo-cell node)
            cell (if (and (not (nil? cell0)) (= (vs.core/aget cell0 0) ep))
                   cell0
                   (let [c (vs.core/make-array 0)]
                     (vs.core/conj! c ep)
                     (vs.cst/cst-set-memo-cell! node c)
                     c))
            n (vs.core/alength cell)]
        (loop [i 1]
          (if (< i n)
            (if (= (vs.core/aget cell i) indent) (vs.core/aset cell (+ i 1) result) (recur (+ i 2)))
            (do (vs.core/conj! cell indent) (vs.core/conj! cell result))))
        result)
      result)))

;; ── comment topology walkers ──────────────────────────────────────────

;; True iff `comment-node` shares a line with the previous non-trivia
;; node (i.e. it is a trailing comment OF that node, not a header of the
;; next one).
(defn -trailing-comment-of-prev? [parent comment-node]
  (let [idx (vs.cst/child-index-of parent comment-node)]
    (if (<= idx 0)
      false
      (loop [j (- idx 1)]
        (if (< j 0)
          false
          (let [ch (vs.cst/cst-child-at parent j)
                ct (vs.cst/cst-type ch)
                raw (-str-or-empty (vs.cst/cst-raw ch))]
            (if (and (= ct "newline")
                     (.includes (if (= raw "") "\n" raw) "\n"))
              false
              (if (and (or (= ct "ws") (= ct "comma")) (.includes raw "\n"))
                false
                (if (or (= ct "newline") (= ct "ws") (= ct "comma") (= ct "comment"))
                  (recur (- j 1))
                  true)))))))))

;; Collect ALL comment nodes before `target` (walking back over trivia,
;; stopping at a form), in source order.
(defn -find-all-preceding-comments [parent target]
  (let [idx (vs.cst/child-index-of parent target)
        out (vs.core/make-array 0)]
    (if (<= idx 0)
      out
      (do
        (loop [j (- idx 1)]
          (if (< j 0)
            nil
            (let [ch (vs.cst/cst-child-at parent j)
                  ct (vs.cst/cst-type ch)]
              (if (= ct "comment")
                (if (-trailing-comment-of-prev? parent ch)
                  nil
                  (do (vs.core/conj! out ch) (recur (- j 1))))
                (if (or (= ct "ws") (= ct "comma") (= ct "newline"))
                  (recur (- j 1))
                  nil)))))
        (-reverse! out)))))

;; The same-line trailing comment of `form`, or nil.
(defn -find-trailing-comment-of [parent form]
  (let [idx (vs.cst/child-index-of parent form)]
    (if (< idx 0)
      nil
      (let [len (vs.cst/cst-child-count parent)]
        (loop [j (+ idx 1)]
          (if (>= j len)
            nil
            (let [ch (vs.cst/cst-child-at parent j)
                  ct (vs.cst/cst-type ch)
                  raw (-str-or-empty (vs.cst/cst-raw ch))]
              (if (and (= ct "newline")
                       (.includes (if (= raw "") "\n" raw) "\n"))
                nil
                (if (and (or (= ct "ws") (= ct "comma")) (.includes raw "\n"))
                  nil
                  (if (= ct "comment")
                    ch
                    (if (or (= ct "newline") (= ct "ws") (= ct "comma"))
                      (recur (+ j 1))
                      nil)))))))))))

;; Push `form`'s trailing same-line comment (if any) onto `children` as
;; `  ;; comment` (two spaces before the semicolons). Returns true iff a
;; comment was emitted.
(defn -push-trailing-comment [children parent form]
  (let [tc (-find-trailing-comment-of parent form)]
    (if (nil? tc)
      false
      (do
        (vs.core/conj! children (vs.cst/mk-ws "  " form))
        (vs.core/conj! children tc)
        true))))

;; Comments after the last form-child and before the close delimiter,
;; excluding the last form's own trailing comment.
(defn -find-end-of-collection-comments [parent last-form]
  (let [out (vs.core/make-array 0)]
    (if (nil? last-form)
      out
      (let [start-idx (vs.cst/child-index-of parent last-form)]
        (if (< start-idx 0)
          out
          (let [len (vs.cst/cst-child-count parent)
                trailing (-find-trailing-comment-of parent last-form)]
            (loop [j (+ start-idx 1)]
              (if (>= j len)
                out
                (let [ch (vs.cst/cst-child-at parent j)]
                  (if (not (= (vs.cst/cst-type ch) "comment"))
                    (recur (+ j 1))
                    (if (and (not (nil? trailing))
                             (vs.cst/cst-same-node ch trailing))
                      (recur (+ j 1))
                      (do (vs.core/conj! out ch) (recur (+ j 1))))))))))))))

;; Emit end-of-collection comments, each on its own line at `indent`,
;; then park the close delimiter on its own line at `close-indent`.
(defn -push-end-of-collection-comments [children parent last-form indent close-indent]
  (let [comments (-find-end-of-collection-comments parent last-form)
        n (vs.core/alength comments)]
    (if (= n 0)
      nil
      (do
        (loop [i 0]
          (if (< i n)
            (do
              (vs.core/conj! children (vs.cst/mk-newline parent))
              (vs.core/conj! children (vs.cst/mk-ws (-spaces indent) parent))
              (vs.core/conj! children (vs.core/aget comments i))
              (recur (inc i)))
            nil))
        (vs.core/conj! children (vs.cst/mk-newline parent))
        (if (> close-indent 0)
          (vs.core/conj! children (vs.cst/mk-ws (-spaces close-indent) parent))
          nil)
        nil))))

;; True iff `target` appears on the SAME LINE as the immediately
;; preceding non-trivia node.
(defn -on-same-line-as-prev? [parent target]
  (let [idx (vs.cst/child-index-of parent target)]
    (if (<= idx 0)
      false
      (loop [j (- idx 1)]
        (if (< j 0)
          false
          (let [ch (vs.cst/cst-child-at parent j)
                ct (vs.cst/cst-type ch)
                raw (-str-or-empty (vs.cst/cst-raw ch))]
            (if (= ct "newline")
              (if (.includes (if (= raw "") "\n" raw) "\n")
                false
                (recur (- j 1)))
              (if (or (= ct "ws") (= ct "comma"))
                (if (.includes raw "\n")
                  false
                  (recur (- j 1)))
                true))))))))

;; ≥2 newlines in the trivia run immediately before `target` (does NOT
;; walk through comments).
(defn -blank-line-immediately-before? [parent target]
  (let [idx (vs.cst/child-index-of parent target)]
    (if (<= idx 0)
      false
      (loop [j (- idx 1) nl 0]
        (if (< j 0)
          false
          (let [ch (vs.cst/cst-child-at parent j)
                ct (vs.cst/cst-type ch)
                raw (-str-or-empty (vs.cst/cst-raw ch))]
            (if (= ct "newline")
              (let [n2 (+ nl (-nl-count (if (= raw "") "\n" raw)))]
                (if (>= n2 2) true (recur (- j 1) n2)))
              (if (or (= ct "ws") (= ct "comma"))
                (let [n2 (+ nl (-nl-count raw))]
                  (if (>= n2 2) true (recur (- j 1) n2)))
                false))))))))

;; ≥2 newlines somewhere in the trivia between `target` and the previous
;; FORM (comments reset the count — a blank line above a comment block
;; does not count as a blank before the form).
(defn -blank-line-before? [parent target]
  (let [idx (vs.cst/child-index-of parent target)]
    (if (<= idx 0)
      false
      (loop [j (- idx 1) nl 0]
        (if (< j 0)
          false
          (let [ch (vs.cst/cst-child-at parent j)
                ct (vs.cst/cst-type ch)
                raw (-str-or-empty (vs.cst/cst-raw ch))]
            (if (= ct "newline")
              (let [n2 (+ nl (-nl-count (if (= raw "") "\n" raw)))]
                (if (>= n2 2) true (recur (- j 1) n2)))
              (if (or (= ct "ws") (= ct "comma"))
                (let [n2 (+ nl (-nl-count raw))]
                  (if (>= n2 2) true (recur (- j 1) n2)))
                (if (= ct "comment")
                  (recur (- j 1) 0)
                  false)))))))))

;; ── shape predicates ──────────────────────────────────────────────────

;; True iff `node` is a meta wrapper (^tag, ^{…}) whose payload is a
;; vector — `(defn f ^String [x] …)` meta-wraps the params vector.
(defn -meta-wrapping-vector? [node]
  (if (nil? node)
    false
    (if (not (= (vs.cst/cst-type node) "meta"))
      false
      (if (nil? (vs.cst/cst-children node))
        false
        (let [len (vs.cst/cst-child-count node)]
          (loop [i 0]
            (if (>= i len)
              false
              (let [c (vs.cst/cst-child-at node i)
                    ct (vs.cst/cst-type c)]
                (if (= ct "vector")
                  true
                  (recur (inc i)))))))))))

;; Reader-conditional tagged node: `#?(…)` / `#?@(…)`.
(defn -reader-conditional? [node]
  (if (not (= (vs.cst/cst-type node) "tagged"))
    false
    (if (nil? (vs.cst/cst-children node))
      false
      (let [forms (vs.cst/collect-form-children node)
            tag-sym (if (> (vs.core/alength forms) 0) (vs.core/aget forms 0) nil)]
        (if (nil? tag-sym)
          false
          (if (not (= (vs.cst/cst-type tag-sym) "symbol"))
            false
            (let [v0 (vs.cst/cst-value tag-sym)
                  v (if (nil? v0) (vs.cst/cst-raw tag-sym) v0)]
              (if (= v "?") true (= v "?@")))))))))

;; ── single-line measurement + attempt ─────────────────────────────────

;; Over the budget: -measure-single-line-width's "no fit" (the JS twin's
;; Infinity). Only ever compared with =; never added to a width.
(def -over -1)

;; Width the node would occupy rendered on ONE line (normalized
;; whitespace). Bails to -over as soon as `limit` is exceeded.
(defn -measure-single-line-width [node limit]
  (if (= (vs.cst/cst-type node) "comment")
    -over
    (if (not (vs.cst/cst-has-children node))
      (-u16-len (-str-or-empty (vs.cst/cst-raw node)))
      (let [w0 (+ (-u16-len (-str-or-empty (vs.cst/cst-open node)))
                  (-u16-len (-str-or-empty (vs.cst/cst-close node))))]
        (if (> w0 limit)
          -over
          (let [forms (vs.cst/collect-form-children node)
                n (vs.core/alength forms)]
            (loop [i 0 w w0]
              (if (>= i n)
                w
                (let [w1 (if (> i 0) (+ w 1) w)]
                  (if (> w1 limit)
                    -over
                    (let [cw (-measure-single-line-width (vs.core/aget forms i) (- limit w1))]
                      (if (= cw -over)
                        -over
                        (let [w2 (+ w1 cw)]
                          (if (> w2 limit)
                            -over
                            (recur (inc i) w2)))))))))))))))

;; Try to lay the node out on a single line. Returns the formatted node
;; or nil (comments present / over budget / renders multi-line anyway).
(defn -format-single-line [node indent]
  (if (vs.cst/children-some node (fn [c] (= (vs.cst/cst-type c) "comment")))
    nil
    (let [ind (if (nil? indent) 0 indent)
          budget (- soft-limit ind)
          w (-measure-single-line-width node budget)]
      (if (= w -over)
        nil
        (let [forms (vs.cst/collect-form-children node)
              n (vs.core/alength forms)
              children (vs.core/make-array 0)]
          (loop [i 0]
            (if (< i n)
              (do
                (if (> i 0) (vs.core/conj! children (vs.cst/mk-ws " " node)) nil)
                (vs.core/conj! children (format-node (vs.core/aget forms i) (+ ind 1)))
                (recur (inc i)))
              nil))
          (let [result (vs.cst/cst-with-children node children)
                rendered (-to-str result)]
            (if (.includes rendered "\n")
              nil
              result)))))))

;; ── root ──────────────────────────────────────────────────────────────

(defn -format-root [root]
  (let [children (vs.core/make-array 0)
        len (vs.cst/cst-child-count root)]
    (loop [i 0 prev-was-form false prev-was-comment false]
      (if (>= i len)
        (do
          (if prev-was-comment (vs.core/conj! children (vs.cst/mk-newline root)) nil)
          (vs.cst/cst-with-children root children))
        (let [child (vs.cst/cst-child-at root i)
              ct (vs.cst/cst-type child)]
          (if (and (vs.cst/is-form-node child) (not (= ct "comment")))
            (do
              (if prev-was-comment
                (if (-blank-line-immediately-before? root child)
                  (do (vs.core/conj! children (vs.cst/mk-newline root))
                      (vs.core/conj! children (vs.cst/mk-newline root)))
                  (vs.core/conj! children (vs.cst/mk-newline root)))
                (if prev-was-form
                  (if (-blank-line-immediately-before? root child)
                    (do (vs.core/conj! children (vs.cst/mk-newline root))
                        (vs.core/conj! children (vs.cst/mk-newline root)))
                    (vs.core/conj! children (vs.cst/mk-newline root)))
                  nil))
              (vs.core/conj! children (format-node child 0))
              (recur (inc i) true false))
            (if (= ct "comment")
              (do
                (if prev-was-comment
                  (vs.core/conj! children (vs.cst/mk-newline root))
                  (if prev-was-form
                    (if (-on-same-line-as-prev? root child)
                      (vs.core/conj! children (vs.cst/mk-ws " " root))
                      (if (-blank-line-before? root child)
                        (do (vs.core/conj! children (vs.cst/mk-newline root))
                            (vs.core/conj! children (vs.cst/mk-newline root)))
                        (vs.core/conj! children (vs.cst/mk-newline root))))
                    nil))
                (vs.core/conj! children child)
                (recur (inc i) false true))
              (if (or (= ct "newline") (= ct "ws"))
                (recur (inc i) prev-was-form prev-was-comment)
                (do
                  (vs.core/conj! children child)
                  (recur (inc i) prev-was-form prev-was-comment))))))))))

;; ── arity body / method signature ─────────────────────────────────────

;; `([params] body …)` — params vector on head line, each body form on
;; its own line at body indent.
(defn -format-arity-body [node indent forms]
  (let [children (vs.core/make-array 0)
        body-indent (+ indent 2)
        n (vs.core/alength forms)]
    (vs.core/conj! children (format-node (vs.core/aget forms 0) (+ indent 1)))
    (-push-trailing-comment children node (vs.core/aget forms 0))
    (loop [i 1]
      (if (>= i n)
        (vs.cst/cst-with-children node children)
        (do
          (if (-blank-line-before? node (vs.core/aget forms i))
            (vs.core/conj! children (vs.cst/mk-newline node))
            nil)
          (let [pcs (-find-all-preceding-comments node (vs.core/aget forms i))
                pn (vs.core/alength pcs)]
            (loop [j 0]
              (if (< j pn)
                (do
                  (vs.core/conj! children (vs.cst/mk-newline node))
                  (vs.core/conj! children (vs.cst/mk-ws (-spaces body-indent) node))
                  (vs.core/conj! children (vs.core/aget pcs j))
                  (recur (inc j)))
                nil)))
          (vs.core/conj! children (vs.cst/mk-newline node))
          (vs.core/conj! children (vs.cst/mk-ws (-spaces body-indent) node))
          (vs.core/conj! children (format-node (vs.core/aget forms i) body-indent))
          (-push-trailing-comment children node (vs.core/aget forms i))
          (recur (inc i)))))))

;; `(name [params] body …)` — name + params on head line; body at body
;; indent.
(defn -format-method-signature [node indent forms]
  (let [children (vs.core/make-array 0)
        body-indent (+ indent 2)
        n (vs.core/alength forms)]
    (vs.core/conj! children (vs.core/aget forms 0))
    (-push-trailing-comment children node (vs.core/aget forms 0))
    (vs.core/conj! children (vs.cst/mk-ws " " node))
    (let [name-str (-to-str (vs.core/aget forms 0))
          open-width (-u16-len (let [op (vs.cst/cst-open node)]
                                 (if (nil? op) "(" op)))]
      (vs.core/conj! children (format-node (vs.core/aget forms 1)
                                   (+ (+ (+ indent open-width) (-u16-len name-str)) 1)))
      (-push-trailing-comment children node (vs.core/aget forms 1))
      (loop [i 2]
        (if (>= i n)
          (vs.cst/cst-with-children node children)
          (do
            (if (-blank-line-before? node (vs.core/aget forms i))
              (vs.core/conj! children (vs.cst/mk-newline node))
              nil)
            (let [pcs (-find-all-preceding-comments node (vs.core/aget forms i))
                  pn (vs.core/alength pcs)]
              (loop [j 0]
                (if (< j pn)
                  (do
                    (vs.core/conj! children (vs.cst/mk-newline node))
                    (vs.core/conj! children (vs.cst/mk-ws (-spaces body-indent) node))
                    (vs.core/conj! children (vs.core/aget pcs j))
                    (recur (inc j)))
                  nil)))
            (vs.core/conj! children (vs.cst/mk-newline node))
            (vs.core/conj! children (vs.cst/mk-ws (-spaces body-indent) node))
            (vs.core/conj! children (format-node (vs.core/aget forms i) body-indent))
            (-push-trailing-comment children node (vs.core/aget forms i))
            (recur (inc i))))))))

;; ── reader conditional ────────────────────────────────────────────────

;; `#?(:feat form …)` / `#?@(:feat form …)` — inner list is pairwise.
;; Try single-line; on overflow break BETWEEN pairs at the column inside
;; the `(`. Returns nil when the shape is not recognised.
(defn -format-reader-conditional [node indent]
  (let [form-children (vs.cst/collect-form-children node)]
    (if (< (vs.core/alength form-children) 2)
      nil
      (let [tag-sym (vs.core/aget form-children 0)
            inner-list (loop [i 0]
                         (if (>= i (vs.core/alength form-children))
                           nil
                           (let [c (vs.core/aget form-children i)]
                             (if (= (vs.cst/cst-type c) "list")
                               c
                               (recur (inc i))))))]
        (if (nil? inner-list)
          nil
          (let [tag-v (vs.cst/cst-value tag-sym)
                tag-str (if (nil? tag-v) (vs.cst/cst-raw tag-sym) tag-v)
                list-open (let [op (vs.cst/cst-open inner-list)]
                            (if (nil? op) "(" op))
                prefix (str "#" tag-str list-open)
                pair-forms (vs.cst/collect-form-children inner-list)
                pn (vs.core/alength pair-forms)
                single (if (vs.cst/children-some
                            inner-list
                            (fn [c] (= (vs.cst/cst-type c) "comment")))
                         nil
                         ;; try single line: format each pair form at the
                         ;; prefix column, join with spaces, measure.
                         (let [pieces (vs.core/make-array 0)]
                           (loop [i 0]
                             (if (< i pn)
                               (do
                                 (vs.core/conj! pieces (-to-str (format-node
                                                         (vs.core/aget pair-forms i)
                                                         (+ indent (-u16-len prefix)))))
                                 (recur (inc i)))
                               nil))
                           (let [joined (-join-sep pieces " ")]
                             (if (and (not (.includes joined "\n"))
                                      (<= (+ (+ (+ indent (-u16-len prefix))
                                                (-u16-len joined))
                                             1)
                                          soft-limit))
                               ;; rebuild single-line inner list + strip ws
                               ;; between tag and list
                               (let [single-ch (vs.core/make-array 0)]
                                 (loop [i 0]
                                   (if (< i pn)
                                     (do
                                       (if (> i 0)
                                         (vs.core/conj! single-ch (vs.cst/mk-ws " " inner-list))
                                         nil)
                                       (vs.core/conj! single-ch (vs.core/aget pair-forms i))
                                       (recur (inc i)))
                                     nil))
                                 (let [single-inner (vs.cst/cst-with-children
                                                     inner-list single-ch)
                                       out (vs.core/make-array 0)
                                       clen (vs.cst/cst-child-count node)]
                                   (loop [i 0 seen-tag false]
                                     (if (>= i clen)
                                       nil
                                       (let [c (vs.cst/cst-child-at node i)]
                                         (if (vs.cst/cst-same-node c inner-list)
                                           (do (vs.core/conj! out single-inner)
                                               (recur (inc i) false))
                                           (if (vs.cst/cst-same-node c tag-sym)
                                             (do (vs.core/conj! out c)
                                                 (recur (inc i) true))
                                             (if (and seen-tag
                                                      (= (vs.cst/cst-type c) "ws"))
                                               (recur (inc i) seen-tag)
                                               (do
                                                 (vs.core/conj! out c)
                                                 (recur (inc i)
                                                        (if (and (not (= (vs.cst/cst-type c) "ws"))
                                                                 (not (= (vs.cst/cst-type c) "newline"))
                                                                 (not (= (vs.cst/cst-type c) "comma")))
                                                          false
                                                          seen-tag)))))))))
                                   (vs.cst/cst-with-children node out)))
                               nil))))]
            (if (not (nil? single))
              single
              ;; multi-line: break between pairs at the prefix column
              (let [pair-col (+ indent (-u16-len prefix))
                    new-inner (vs.core/make-array 0)]
                (loop [i 0]
                  (if (>= i pn)
                    nil
                    (let [feature (vs.core/aget pair-forms i)
                          value (if (< (+ i 1) pn) (vs.core/aget pair-forms (+ i 1)) nil)]
                      (if (> i 0)
                        (do
                          (vs.core/conj! new-inner (vs.cst/mk-newline inner-list))
                          (vs.core/conj! new-inner (vs.cst/mk-ws (-spaces pair-col) inner-list)))
                        nil)
                      (vs.core/conj! new-inner feature)
                      (if (nil? value)
                        nil
                        (let [leading (-find-all-preceding-comments inner-list value)
                              feat-str (-to-str feature)
                              inline-col (+ (+ pair-col (-u16-len feat-str)) 1)
                              inline-formatted (format-node value inline-col)
                              inline-str (-to-str inline-formatted)
                              break-between (if (> (vs.core/alength leading) 0)
                                              true
                                              (if (.includes inline-str "\n")
                                                true
                                                (> (+ inline-col (-u16-len inline-str))
                                                   soft-limit)))]
                          (if break-between
                            (do
                              (let [ln (vs.core/alength leading)]
                                (loop [j 0]
                                  (if (< j ln)
                                    (do
                                      (vs.core/conj! new-inner (vs.cst/mk-newline inner-list))
                                      (vs.core/conj! new-inner (vs.cst/mk-ws (-spaces pair-col) inner-list))
                                      (vs.core/conj! new-inner (vs.core/aget leading j))
                                      (recur (inc j)))
                                    nil)))
                              (vs.core/conj! new-inner (vs.cst/mk-newline inner-list))
                              (vs.core/conj! new-inner (vs.cst/mk-ws (-spaces pair-col) inner-list))
                              (vs.core/conj! new-inner (format-node value pair-col)))
                            (do
                              (vs.core/conj! new-inner (vs.cst/mk-ws " " inner-list))
                              (vs.core/conj! new-inner inline-formatted)))))
                      (recur (+ i 2)))))
                (let [new-inner-list (vs.cst/cst-with-children inner-list new-inner)
                      out (vs.core/make-array 0)
                      clen (vs.cst/cst-child-count node)]
                  (loop [i 0 seen-tag false injected false]
                    (if (>= i clen)
                      nil
                      (let [c (vs.cst/cst-child-at node i)]
                        (if (vs.cst/cst-same-node c inner-list)
                          (do (vs.core/conj! out new-inner-list)
                              (recur (inc i) false true))
                          (if (vs.cst/cst-same-node c tag-sym)
                            (do (vs.core/conj! out c)
                                (recur (inc i) true injected))
                            (if (and seen-tag
                                     (not injected)
                                     (or (= (vs.cst/cst-type c) "ws")
                                         (= (vs.cst/cst-type c) "newline")
                                         (= (vs.cst/cst-type c) "comma")))
                              (recur (inc i) seen-tag injected)
                              (do (vs.core/conj! out c)
                                  (recur (inc i) seen-tag injected))))))))
                  (vs.cst/cst-with-children node out))))))))))

;; ── pair vector (let-style bindings) ──────────────────────────────────

(defn -format-pair-vector [node indent]
  (let [forms (vs.cst/collect-form-children node)
        n (vs.core/alength forms)]
    (if (= n 0)
      (vs.cst/cst-with-children node (vs.core/make-array 0))
      (let [single (if (<= n 2)
                     (let [sl (-format-single-line node indent)]
                       (if (and (not (nil? sl))
                                (<= (+ (-last-line-width (-to-str sl)) indent)
                                    soft-limit))
                         sl
                         nil))
                     nil)]
        (if (not (nil? single))
          single
          (if (not (= (mod n 2) 0))
            (-format-bracket-collection node indent)
            (let [children (vs.core/make-array 0)
                  elem-indent (+ indent (-u16-len (let [op (vs.cst/cst-open node)]
                                                    (if (nil? op) "[" op))))]
              (loop [i 0]
                (if (>= i n)
                  (vs.cst/cst-with-children node children)
                  (let [name-node (format-node (vs.core/aget forms i) elem-indent)
                        name-str (-to-str name-node)
                        value-indent (+ (+ elem-indent (-u16-len name-str)) 1)
                        value (format-node (vs.core/aget forms (+ i 1)) value-indent)
                        pcs (-find-all-preceding-comments node (vs.core/aget forms i))
                        pn2 (vs.core/alength pcs)]
                    (if (= i 0)
                      (loop [j 0]
                        (if (< j pn2)
                          (do
                            (vs.core/conj! children (vs.core/aget pcs j))
                            (vs.core/conj! children (vs.cst/mk-newline node))
                            (vs.core/conj! children (vs.cst/mk-ws (-spaces elem-indent) node))
                            (recur (inc j)))
                          nil))
                      (do
                        (loop [j 0]
                          (if (< j pn2)
                            (do
                              (vs.core/conj! children (vs.cst/mk-newline node))
                              (vs.core/conj! children (vs.cst/mk-ws (-spaces elem-indent) node))
                              (vs.core/conj! children (vs.core/aget pcs j))
                              (recur (inc j)))
                            nil))
                        (vs.core/conj! children (vs.cst/mk-newline node))
                        (vs.core/conj! children (vs.cst/mk-ws (-spaces elem-indent) node))))
                    (vs.core/conj! children name-node)
                    (let [name-had-tc (-push-trailing-comment children node (vs.core/aget forms i))]
                      (if name-had-tc
                        (do
                          (vs.core/conj! children (vs.cst/mk-newline node))
                          (vs.core/conj! children (vs.cst/mk-ws (-spaces (+ elem-indent 1)) node))
                          (vs.core/conj! children (format-node (vs.core/aget forms (+ i 1)) (+ elem-indent 1))))
                        (do
                          (vs.core/conj! children (vs.cst/mk-ws " " node))
                          (vs.core/conj! children value))))
                    (-push-trailing-comment children node (vs.core/aget forms (+ i 1)))
                    (recur (+ i 2))))))))))))

;; ── bracket collection (vector, set) ──────────────────────────────────

(defn -format-bracket-collection [node indent]
  (let [forms (vs.cst/collect-form-children node)
        n (vs.core/alength forms)]
    (if (= n 0)
      (vs.cst/cst-with-children node (vs.core/make-array 0))
      (let [has-inline-comments (vs.cst/children-some node
                                                      (fn [c]
                                                        (= (vs.cst/cst-type c)
                                                           "comment")))
            single (if has-inline-comments
                     nil
                     (let [sl (-format-single-line node indent)]
                       (if (and (not (nil? sl))
                                (<= (+ (-last-line-width (-to-str sl)) indent)
                                    soft-limit))
                         sl
                         nil)))]
        (if (not (nil? single))
          single
          (let [children (vs.core/make-array 0)
                elem-indent (+ indent
                               (-u16-len (let [op (vs.cst/cst-open node)]
                                           (if (nil? op) "[" op))))]
            (loop [i 0]
              (if (>= i n)
                (do
                  ;; comments after the last element, each on its own line, the close on its own line (a quoted
                  ;; vector of a kernel module's members ends in its section comments: dropped before)
                  (-push-end-of-collection-comments children node
                                                    (vs.core/aget forms (- n 1))
                                                    elem-indent indent)
                  (vs.cst/cst-with-children node children))
                (do
                  ;; the comment lines above the FIRST element, each on its own line (dropped before: only the
                  ;; elements after it emitted theirs — a kernel module's `body` vector opens with its header)
                  (if (= i 0)
                    (let [pcs (-find-all-preceding-comments node (vs.core/aget forms 0))
                          pn (vs.core/alength pcs)]
                      (if (> pn 0)
                        (do
                          (loop [j 0]
                            (if (< j pn)
                              (do
                                (vs.core/conj! children (vs.cst/mk-newline node))
                                (vs.core/conj! children
                                       (vs.cst/mk-ws (-spaces elem-indent) node))
                                (vs.core/conj! children (vs.core/aget pcs j))
                                (recur (inc j)))
                              nil))
                          (vs.core/conj! children (vs.cst/mk-newline node))
                          (vs.core/conj! children
                                 (vs.cst/mk-ws (-spaces elem-indent) node)))
                        nil))
                    nil)
                  (if (> i 0)
                    (do
                      (if (-blank-line-before? node (vs.core/aget forms i))
                        (vs.core/conj! children (vs.cst/mk-newline node))
                        nil)
                      (let [pcs (-find-all-preceding-comments node
                                                              (vs.core/aget forms i))
                            pn (vs.core/alength pcs)]
                        (loop [j 0]
                          (if (< j pn)
                            (do
                              (vs.core/conj! children (vs.cst/mk-newline node))
                              (vs.core/conj! children
                                     (vs.cst/mk-ws (-spaces elem-indent) node))
                              (vs.core/conj! children (vs.core/aget pcs j))
                              (recur (inc j)))
                            nil)))
                      (vs.core/conj! children (vs.cst/mk-newline node))
                      (vs.core/conj! children (vs.cst/mk-ws (-spaces elem-indent) node)))
                    nil)
                  (vs.core/conj! children (format-node (vs.core/aget forms i) elem-indent))
                  (-push-trailing-comment children node (vs.core/aget forms i))
                  (recur (inc i)))))))))))

;; ── map ───────────────────────────────────────────────────────────────

(defn -format-map [node indent]
  (let [forms (vs.cst/collect-form-children node)
        n (vs.core/alength forms)]
    (if (= n 0)
      (vs.cst/cst-with-children node (vs.core/make-array 0))
      (let [has-inline-comments (vs.cst/children-some node
                                                      (fn [c]
                                                        (= (vs.cst/cst-type c)
                                                           "comment")))
            single (if has-inline-comments
                     nil
                     (let [sl (-format-single-line node indent)]
                       (if (and (not (nil? sl))
                                (<= (+ (-last-line-width (-to-str sl)) indent)
                                    soft-limit))
                         sl
                         nil)))]
        (if (not (nil? single))
          single
          (let [children (vs.core/make-array 0)
                pair-indent (+ indent
                               (-u16-len (let [op (vs.cst/cst-open node)]
                                           (if (nil? op) "{" op))))]
            (loop [i 0]
              (if (>= i n)
                (do
                  ;; comments after the last entry, each on its own line (dropped before)
                  (-push-end-of-collection-comments children node
                                                    (vs.core/aget forms (- n 1))
                                                    pair-indent indent)
                  (vs.cst/cst-with-children node children))
                (let [pcs (-find-all-preceding-comments node (vs.core/aget forms i))
                      pn (vs.core/alength pcs)]
                  (if (> i 0)
                    (do
                      (loop [j 0]
                        (if (< j pn)
                          (do
                            (vs.core/conj! children (vs.cst/mk-newline node))
                            (vs.core/conj! children
                                   (vs.cst/mk-ws (-spaces pair-indent) node))
                            (vs.core/conj! children (vs.core/aget pcs j))
                            (recur (inc j)))
                          nil))
                      (vs.core/conj! children (vs.cst/mk-newline node))
                      (vs.core/conj! children (vs.cst/mk-ws (-spaces pair-indent) node)))
                    (loop [j 0]
                      (if (< j pn)
                        (do
                          (vs.core/conj! children (vs.core/aget pcs j))
                          (vs.core/conj! children (vs.cst/mk-newline node))
                          (vs.core/conj! children
                                 (vs.cst/mk-ws (-spaces pair-indent) node))
                          (recur (inc j)))
                        nil)))
                  (vs.core/conj! children (format-node (vs.core/aget forms i) pair-indent))
                  (-push-trailing-comment children node (vs.core/aget forms i))
                  (if (< (+ i 1) n)
                    (do
                      (vs.core/conj! children (vs.cst/mk-ws " " node))
                      (vs.core/conj! children
                             (format-node (vs.core/aget forms (+ i 1))
                                          (+ (+ pair-indent
                                                (-last-line-width (-to-str (aget
                                                                             forms
                                                                             i))))
                                             1)))
                      (-push-trailing-comment children node (vs.core/aget forms (+ i 1))))
                    nil)
                  (recur (+ i 2)))))))))))

;; ── threading ─────────────────────────────────────────────────────────

(defn -format-threading [node indent forms]
  (let [sl (-format-single-line node indent)]
    (if (and (not (nil? sl))
             (<= (+ (-last-line-width (-to-str sl)) indent) soft-limit))
      sl
      (let [children (vs.core/make-array 0)
            head-str (-to-str (vs.core/aget forms 0))
            open-width (-u16-len (let [op (vs.cst/cst-open node)]
                                   (if (nil? op) "(" op)))
            step-col (+ (+ (+ indent open-width) (-u16-len head-str)) 1)
            n (vs.core/alength forms)]
        (vs.core/conj! children (format-node (vs.core/aget forms 0) indent))
        (if (> n 1)
          (do
            (vs.core/conj! children (vs.cst/mk-ws " " node))
            (vs.core/conj! children (format-node (vs.core/aget forms 1) step-col))
            (-push-trailing-comment children node (vs.core/aget forms 1)))
          nil)
        (loop [i 2]
          (if (>= i n)
            nil
            (do
              (let [pcs (-find-all-preceding-comments node (vs.core/aget forms i))
                    pn (vs.core/alength pcs)]
                (loop [j 0]
                  (if (< j pn)
                    (do
                      (vs.core/conj! children (vs.cst/mk-newline node))
                      (vs.core/conj! children (vs.cst/mk-ws (-spaces step-col) node))
                      (vs.core/conj! children (vs.core/aget pcs j))
                      (recur (inc j)))
                    nil)))
              (vs.core/conj! children (vs.cst/mk-newline node))
              (vs.core/conj! children (vs.cst/mk-ws (-spaces step-col) node))
              (vs.core/conj! children (format-node (vs.core/aget forms i) step-col))
              (-push-trailing-comment children node (vs.core/aget forms i))
              (recur (inc i)))))
        (-push-end-of-collection-comments children node (vs.core/aget forms (- n 1))
                                          step-col indent)
        (vs.cst/cst-with-children node children)))))

;; ── call form ─────────────────────────────────────────────────────────

(defn -format-call-form [node indent forms]
  (let [n (vs.core/alength forms)
        formatted-args (vs.core/make-array 0)]
    (loop [i 0]
      (if (< i n)
        (do
          (vs.core/conj! formatted-args (format-node (vs.core/aget forms i) (+ indent 2)))
          (recur (inc i)))
        nil))
    (let [has-inline-comments (vs.cst/children-some
                               node
                               (fn [c] (= (vs.cst/cst-type c) "comment")))
          all-single-line (loop [i 0]
                            (if (>= i n)
                              true
                              (if (.includes (-to-str (vs.core/aget formatted-args i)) "\n")
                                false
                                (recur (inc i)))))
          single (if (and all-single-line (not has-inline-comments))
                   (let [pieces (vs.core/make-array 0)]
                     (loop [i 0]
                       (if (< i n)
                         (do (vs.core/conj! pieces (-to-str (vs.core/aget formatted-args i)))
                             (recur (inc i)))
                         nil))
                     (let [trial (-join-sep pieces " ")]
                       (if (<= (+ (+ (-u16-len trial) indent) 2) soft-limit)
                         (let [children (vs.core/make-array 0)]
                           (loop [i 0]
                             (if (< i n)
                               (do
                                 (if (> i 0) (vs.core/conj! children (vs.cst/mk-ws " " node)) nil)
                                 (vs.core/conj! children (vs.core/aget formatted-args i))
                                 (recur (inc i)))
                               nil))
                           (vs.cst/cst-with-children node children))
                         nil)))
                   nil)]
      (if (not (nil? single))
        single
        ;; multi-line: hanging indent when viable, else 2-space indent
        (let [children (vs.core/make-array 0)
              open-width (-u16-len (let [op (vs.cst/cst-open node)]
                                     (if (nil? op) "(" op)))
              head-str (-to-str (vs.core/aget formatted-args 0))
              cont-indent (+ (+ (+ indent open-width) (-u16-len head-str)) 1)
              first-arg-has-pcs (if (> n 1)
                                  (> (vs.core/alength (-find-all-preceding-comments
                                               node (vs.core/aget forms 1)))
                                     0)
                                  false)
              use-hanging (if (> n 1)
                            (if (<= cont-indent soft-limit)
                              (not first-arg-has-pcs)
                              false)
                            false)
              eff-cont-indent (if use-hanging cont-indent (+ indent 2))]
          (vs.core/conj! children (vs.core/aget formatted-args 0))
          (let [start-state
                (if use-hanging
                  (do
                    (vs.core/conj! children (vs.cst/mk-ws " " node))
                    (vs.core/conj! children (format-node (vs.core/aget forms 1) eff-cont-indent))
                    (let [tc (-push-trailing-comment children node (vs.core/aget forms 1))
                          first-arg-str (-to-str (vs.core/aget children
                                                       (- (vs.core/alength children)
                                                          (if tc 3 1))))
                          ln (-last-byte first-arg-str 10)
                          cur-col (if (= ln -1)
                                    (+ eff-cont-indent (-u16-len first-arg-str))
                                    (-u16-span first-arg-str (+ ln 1) (.-length first-arg-str)))
                          st (vs.core/make-array 3)]
                      (vs.core/aset st 0 2)
                      (vs.core/aset st 1 cur-col)
                      (vs.core/aset st 2 (if tc true false))
                      st))
                  (let [st (vs.core/make-array 3)]
                    (vs.core/aset st 0 1)
                    (vs.core/aset st 1 eff-cont-indent)
                    (vs.core/aset st 2 false)
                    st))
                start-arg (vs.core/aget start-state 0)
                cur-col0 (vs.core/aget start-state 1)
                last-tc0 (vs.core/aget start-state 2)]
            (loop [i start-arg cur-col cur-col0 last-was-tc last-tc0]
              (if (>= i n)
                nil
                (let [has-blank (-blank-line-before? node (vs.core/aget forms i))
                      pcs (-find-all-preceding-comments node (vs.core/aget forms i))
                      pn (vs.core/alength pcs)
                      formatted (format-node (vs.core/aget forms i) eff-cont-indent)
                      rendered (-to-str formatted)
                      is-multi (.includes rendered "\n")
                      fits-inline (if has-blank
                                    false
                                    (if (> pn 0)
                                      false
                                      (if is-multi
                                        false
                                        (if last-was-tc
                                          false
                                          (<= (+ (+ cur-col 1) (-u16-len rendered))
                                              soft-limit)))))]
                  (if fits-inline
                    (do
                      (vs.core/conj! children (vs.cst/mk-ws " " node))
                      (vs.core/conj! children formatted)
                      (let [tc (-push-trailing-comment children node (vs.core/aget forms i))]
                        (recur (inc i) (+ (+ cur-col 1) (-u16-len rendered)) (if tc true false))))
                    (do
                      (if has-blank (vs.core/conj! children (vs.cst/mk-newline node)) nil)
                      (loop [j 0]
                        (if (< j pn)
                          (do
                            (vs.core/conj! children (vs.cst/mk-newline node))
                            (vs.core/conj! children (vs.cst/mk-ws (-spaces eff-cont-indent) node))
                            (vs.core/conj! children (vs.core/aget pcs j))
                            (recur (inc j)))
                          nil))
                      (vs.core/conj! children (vs.cst/mk-newline node))
                      (vs.core/conj! children (vs.cst/mk-ws (-spaces eff-cont-indent) node))
                      (vs.core/conj! children formatted)
                      (let [tc (-push-trailing-comment children node (vs.core/aget forms i))
                            next-col (if is-multi
                                       (+ soft-limit 1)
                                       (+ eff-cont-indent (-u16-len rendered)))]
                        (recur (inc i) next-col (if tc true false))))))))
            ;; NOTE: the JS tracked lastWasTrailingComment across the loop's
            ;; end for the close-bracket break; recompute it here from the
            ;; last form's trailing comment.
            (let [last-tc (if (> n start-arg)
                            (not (nil? (-find-trailing-comment-of node (vs.core/aget forms (- n 1)))))
                            (if last-tc0 true false))]
              (-push-end-of-collection-comments children node (vs.core/aget forms (- n 1))
                                                eff-cont-indent indent)
              (if last-tc
                (do
                  (vs.core/conj! children (vs.cst/mk-newline node))
                  (vs.core/conj! children (vs.cst/mk-ws (-spaces indent) node)))
                nil)
              (vs.cst/cst-with-children node children))))))))

;; ── body form (defn, let, if, do, …) ──────────────────────────────────

(defn -format-body-form [node indent forms head-name]
  (let [children (vs.core/make-array 0)
        n (vs.core/alength forms)
        body-indent (+ indent (body-indent-delta head-name))]
    ;; head symbol rides unformatted (it is a leaf)
    (vs.core/conj! children (vs.core/aget forms 0))
    (let [head-had-tc (-push-trailing-comment children node (vs.core/aget forms 0))
          has-docstring (if (> n 2)
                          (= (vs.cst/cst-type (vs.core/aget forms 2)) "string")
                          false)
          params-form (if (> n 2) (vs.core/aget forms 2) nil)
          has-vector-params (if (nil? params-form)
                              false
                              (if (= (vs.cst/cst-type params-form) "vector")
                                true
                                (if (-meta-wrapping-vector? params-form) true false)))
          fla (first-line-args head-name has-docstring has-vector-params)
          unqual-head (if (nil? head-name)
                        nil
                        (.slice head-name (+ (-last-byte head-name 47) 1)))
          is-binding-form (if (binding-form? unqual-head) true false)
          head-str (-to-str (vs.core/aget forms 0))
          open-str (let [op (vs.cst/cst-open node)] (if (nil? op) "(" op))
          first-line-formatted (vs.core/make-array 0)]
      ;; pre-format first-line args at their hanging columns
      (loop [i 1 col (+ (+ indent (-u16-len open-str)) (-u16-len head-str))]
        (if (and (<= i fla) (< i n))
          (let [col1 (+ col 1)
                f (if (and is-binding-form
                           (= i 1)
                           (= (vs.cst/cst-type (vs.core/aget forms i)) "vector"))
                    (-format-pair-vector (vs.core/aget forms i) col1)
                    (format-node (vs.core/aget forms i) col1))]
            (vs.core/conj! first-line-formatted f)
            (recur (inc i) (-advance-col col1 (-to-str f))))
          nil))
      ;; do all first-line args fit the head line?
      (let [fln (vs.core/alength first-line-formatted)
            all-fit0 (loop [k 0
                            w (+ (+ indent (-u16-len open-str)) (-u16-len head-str))]
                       (if (>= k fln)
                         true
                         (let [s (-to-str (vs.core/aget first-line-formatted k))
                               nli (-first-nl s)
                               first-line-w (if (= nli -1) (-u16-len s) (-u16-span s 0 nli))]
                           (if (> (+ (+ w 1) first-line-w) soft-limit)
                             false
                             (if (not (= nli -1))
                               true ;; multi-line arg: stop scanning, keep fit
                               (recur (inc k) (+ (+ w 1) first-line-w)))))))
            all-fit1 (if (and is-binding-form (> fln 0)) true all-fit0)
            all-fit2 (if head-had-tc false all-fit1)
            any-multi (loop [k 0]
                        (if (>= k fln)
                          false
                          (if (.includes (-to-str (vs.core/aget first-line-formatted k)) "\n")
                            true
                            (recur (inc k)))))
            all-fit (if (and (not is-binding-form) (> fln 1) any-multi)
                      false
                      all-fit2)]
        ;; emit first-line args
        (loop [k 0 saw-multi false]
          (if (>= k fln)
            nil
            (let [inline (if all-fit (not saw-multi) false)
                  form-idx (+ k 1)]
              (if inline
                (do
                  (vs.core/conj! children (vs.cst/mk-ws " " node))
                  (vs.core/conj! children (vs.core/aget first-line-formatted k))
                  (-push-trailing-comment children node (vs.core/aget forms form-idx))
                  (recur (inc k)
                         (if (.includes (-to-str (vs.core/aget first-line-formatted k)) "\n")
                           true
                           saw-multi)))
                (do
                  (vs.core/conj! children (vs.cst/mk-newline node))
                  (vs.core/conj! children (vs.cst/mk-ws (-spaces body-indent) node))
                  (if (and is-binding-form
                           (= form-idx 1)
                           (< form-idx n)
                           (= (vs.cst/cst-type (vs.core/aget forms form-idx)) "vector"))
                    (vs.core/conj! children (-format-pair-vector (vs.core/aget forms form-idx) body-indent))
                    (vs.core/conj! children (format-node (vs.core/aget forms form-idx) body-indent)))
                  (-push-trailing-comment children node (vs.core/aget forms form-idx))
                  (recur (inc k) saw-multi))))))
        ;; body forms, pairwise-aware
        (let [ps (pair-start unqual-head)
              last-tc
              (loop [i (+ fla 1) last-body-tc false]
                (if (>= i n)
                  last-body-tc
                  (do
                    (if (-blank-line-before? node (vs.core/aget forms i))
                      (vs.core/conj! children (vs.cst/mk-newline node))
                      nil)
                    (let [pcs (-find-all-preceding-comments node (vs.core/aget forms i))
                          pn (vs.core/alength pcs)]
                      (loop [j 0]
                        (if (< j pn)
                          (do
                            (vs.core/conj! children (vs.cst/mk-newline node))
                            (vs.core/conj! children (vs.cst/mk-ws (-spaces body-indent) node))
                            (vs.core/conj! children (vs.core/aget pcs j))
                            (recur (inc j)))
                          nil)))
                    (vs.core/conj! children (vs.cst/mk-newline node))
                    (vs.core/conj! children (vs.cst/mk-ws (-spaces body-indent) node))
                    (vs.core/conj! children (format-node (vs.core/aget forms i) body-indent))
                    (let [test-had-tc (-push-trailing-comment children node (vs.core/aget forms i))
                          test-rendered (-to-str (vs.core/aget children
                                                       (- (vs.core/alength children)
                                                          (if test-had-tc 3 1))))
                          test-single (not (.includes test-rendered "\n"))
                          pairable (if (nil? ps)
                                     false
                                     (if (< i ps)
                                       false
                                       (if (>= (+ i 1) n)
                                         false
                                         (if (not test-single)
                                           false
                                           (if test-had-tc
                                             false
                                             (if (-blank-line-before? node (vs.core/aget forms (+ i 1)))
                                               false
                                               (= (vs.core/alength (-find-all-preceding-comments
                                                            node (vs.core/aget forms (+ i 1))))
                                                  0)))))))]
                      (if pairable
                        (let [partner-col (+ (+ body-indent (-u16-len test-rendered)) 1)
                              partner (format-node (vs.core/aget forms (+ i 1)) partner-col)
                              partner-str (-to-str partner)
                              partner-single (not (.includes partner-str "\n"))
                              combined (+ (+ (+ body-indent (-u16-len test-rendered)) 1)
                                          (-u16-len partner-str))]
                          (if (and partner-single (<= combined soft-limit))
                            (do
                              (vs.core/conj! children (vs.cst/mk-ws " " node))
                              (vs.core/conj! children partner)
                              (let [tc2 (-push-trailing-comment children node (vs.core/aget forms (+ i 1)))]
                                (recur (+ i 2) (if tc2 true false))))
                            (recur (+ i 1) (if test-had-tc true false))))
                        (recur (+ i 1) (if test-had-tc true false)))))))]
          (-push-end-of-collection-comments children node (vs.core/aget forms (- n 1))
                                            body-indent indent)
          (if last-tc
            (do
              (vs.core/conj! children (vs.cst/mk-newline node))
              (vs.core/conj! children (vs.cst/mk-ws (-spaces indent) node)))
            nil)
          (vs.cst/cst-with-children node children))))))

;; ── list dispatch ─────────────────────────────────────────────────────

(defn -format-list [node indent]
  (let [forms (vs.cst/collect-form-children node)
        n (vs.core/alength forms)]
    (if (= n 0)
      (vs.cst/cst-with-children node (vs.core/make-array 0))
      (let [head (vs.core/aget forms 0)
            ht (vs.cst/cst-type head)
            head-name (if (or (= ht "symbol") (= ht "keyword"))
                        (let [v (vs.cst/cst-value head)]
                          (if (nil? v) (vs.cst/cst-raw head) v))
                        nil)
            unqual-name (if (nil? head-name)
                          nil
                          (.slice head-name (+ (-last-byte head-name 47) 1)))
            is-simple-def (if (nil? unqual-name)
                            false
                            (if (= unqual-name "def")
                              true
                              (= unqual-name "defonce")))
            is-slf (if (nil? unqual-name)
                     false
                     (if (single-line-friendly? unqual-name) true false))]
        (if (and (not (nil? unqual-name))
                 (body-form? unqual-name)
                 (> n 2)
                 (not is-simple-def)
                 (not is-slf))
          (-format-body-form node indent forms unqual-name)
          (let [sl (-format-single-line node indent)]
            (if (and (not (nil? sl))
                     (<= (+ (-last-line-width (-to-str sl)) indent) soft-limit))
              sl
              ;; simple def / single-line-friendly retry: formatted children
              ;; may fit one line even when the raw children were multi-line
              (let [retry
                    (if (and (or is-simple-def is-slf)
                             (nil? sl)
                             (not (vs.cst/children-some
                                   node
                                   (fn [c] (= (vs.cst/cst-type c) "comment")))))
                      (let [fmt-forms (vs.core/make-array 0)
                            pieces (vs.core/make-array 0)]
                        (loop [i 0]
                          (if (< i n)
                            (let [f (format-node (vs.core/aget forms i) (+ indent 2))]
                              (vs.core/conj! fmt-forms f)
                              (vs.core/conj! pieces (-to-str f))
                              (recur (inc i)))
                            nil))
                        (let [trial (-join-sep pieces " ")]
                          (if (and (not (.includes trial "\n"))
                                   (<= (+ (+ (-u16-len trial) indent) 2) soft-limit))
                            (let [children (vs.core/make-array 0)]
                              (loop [i 0]
                                (if (< i n)
                                  (do
                                    (if (> i 0)
                                      (vs.core/conj! children (vs.cst/mk-ws " " node))
                                      nil)
                                    (vs.core/conj! children (vs.core/aget fmt-forms i))
                                    (recur (inc i)))
                                  nil))
                              (vs.cst/cst-with-children node children))
                            nil)))
                      nil)]
                (if (not (nil? retry))
                  retry
                  (if (and (not (nil? unqual-name)) (threading? unqual-name))
                    (-format-threading node indent forms)
                    (if (and (not (nil? unqual-name)) (body-form? unqual-name))
                      (-format-body-form node indent forms unqual-name)
                      (if (and (= (vs.cst/cst-type (vs.core/aget forms 0)) "vector") (> n 1))
                        (-format-arity-body node indent forms)
                        (if (and (= ht "symbol")
                                 (>= n 3)
                                 (= (vs.cst/cst-type (vs.core/aget forms 1)) "vector"))
                          (-format-method-signature node indent forms)
                          (-format-call-form node indent forms))))))))))))))

;; ── node dispatch ─────────────────────────────────────────────────────

(defn format-node
  ([node] (format-node node 0))
  ([node indent]
   (if (nil? node)
     node
     (if (and (not (vs.cst/cst-has-children node))
              (nil? (vs.cst/cst-children node)))
       node ;; leaf node, unchanged
       (let [cached (-memo-lookup node indent)]
         (if (not (identical? cached -miss))
           cached
           (let [type (vs.cst/cst-type node)]
             (if (= type "root")
               (-memo-store node indent (-format-root node))
               (if (or (= type "list") (= type "anon-fn"))
                 (-memo-store node indent (-format-list node indent))
                 (if (= type "vector")
                   (-memo-store node indent (-format-bracket-collection node indent))
                   (if (or (= type "map") (= type "ns-map"))
                     (-memo-store node indent (-format-map node indent))
                     (if (= type "set")
                       (-memo-store node indent (-format-bracket-collection node indent))
                       (let [rc (if (and (= type "tagged") (-reader-conditional? node))
                                  (-format-reader-conditional node indent)
                                  nil)]
                         (if (not (nil? rc))
                           (-memo-store node indent rc)
                           ;; wrapping types (quote, deref, meta, discard,
                           ;; tagged) — format children, bump indent by
                           ;; prefix width
                           (if (nil? (vs.cst/cst-children node))
                             node
                             (let [children (vs.core/make-array 0)
                                   clen (vs.cst/cst-child-count node)]
                               (loop [i 0
                                      col (+ indent
                                             (-u16-len (-str-or-empty
                                                        (vs.cst/cst-open node))))]
                                 (if (>= i clen)
                                   nil
                                   (let [c (vs.cst/cst-child-at node i)
                                         ct (vs.cst/cst-type c)]
                                     (if (or (= ct "ws") (= ct "newline") (= ct "comma"))
                                       (do
                                         (vs.core/conj! children c)
                                         (recur (inc i)
                                                (-advance-col col
                                                              (-str-or-empty
                                                               (vs.cst/cst-raw c)))))
                                       (let [formatted (format-node c col)]
                                         (vs.core/conj! children formatted)
                                         (recur (inc i)
                                                (-advance-col col (-to-str formatted))))))))
                               (-memo-store node indent
                                            (vs.cst/cst-with-children node children))))))))))))))))))

;; ── the string driver ─────────────────────────────────────────────────

;; The output's two normalisations, in place of the JS twin's regexes:
;; the trailing newline run (/\n*$/, its first match) becomes exactly one
;; "\n", and every run of three or more newlines (/\n{3,}/g) two.
(defn -one-trailing-newline [s]
  (let [len (.-length s)
        end (loop [e len]
              (if (and (> e 0) (= (.charCodeAt s (- e 1)) 10)) (recur (- e 1)) e))]
    (str (.slice s 0 end) "\n")))

(defn -collapse-blank-runs [s]
  (let [len (.-length s)
        out (vs.core/make-array 0)]
    (loop [i 0 run 0]                                  ;; run = start of the text not yet emitted
      (if (>= i len)
        (do (if (< run len) (vs.core/conj! out (.slice s run len)) nil)
            (apply str out))
        (if (= (.charCodeAt s i) 10)
          (let [e (loop [k i] (if (and (< k len) (= (.charCodeAt s k) 10)) (recur (inc k)) k))]
            (if (>= (- e i) 3)
              (do (vs.core/conj! out (.slice s run i))
                  (vs.core/conj! out "\n\n")
                  (recur e e))
              (recur e run)))
          (recur (inc i) run))))))

;; The next memo epoch, made current.
(defn -memo-begin! []
  (let [e (+ (vs.core/aget -memo-box 1) 1)]
    (vs.core/aset -memo-box 1 e)
    (vs.core/aset -memo-box 0 e)
    e))

;; Format a source string to canonical form. Incremental wood path:
;; parse + format one top-level node at a time, each node's text joined
;; once at the end. Synchronous, like the JS body.
(defn format-string [source]
  (let [parts (vs.core/make-array 0)
        cur (vs.cst/parse-incremental-start source)]
    (loop [batch (let [b (vs.cst/parse-incremental-next cur)]
                   (if (nil? b) nil (if (= (vs.core/alength b) 0) nil b)))
           bi 0
           prev-was-form false
           prev-was-comment false
           pending-blank false
           prev-ws-same-line false]
      (if (nil? batch)
        (if prev-was-comment (vs.core/conj! parts "\n") nil)
        (if (>= bi (vs.core/alength batch))
          (recur (let [b (vs.cst/parse-incremental-next cur)]
                   (if (nil? b) nil (if (= (vs.core/alength b) 0) nil b)))
                 0 prev-was-form prev-was-comment pending-blank prev-ws-same-line)
          (let [node (vs.core/aget batch bi)
                nt (vs.cst/cst-type node)]
            (if (= nt "ws")
              (let [raw (-str-or-empty (vs.cst/cst-raw node))
                    nlc (-nl-count raw)]
                (recur batch (inc bi) prev-was-form prev-was-comment
                       (>= nlc 2) (= nlc 0)))
              (if (= nt "comment")
                (do
                  (if prev-was-comment
                    (vs.core/conj! parts "\n")
                    (if prev-was-form
                      (if prev-ws-same-line
                        (vs.core/conj! parts " ")
                        (if pending-blank
                          (vs.core/conj! parts "\n\n")
                          (vs.core/conj! parts "\n")))
                      nil))
                  (vs.core/conj! parts (vs.cst/cst-raw node))
                  (recur batch (inc bi) false true false false))
                (if (vs.cst/is-form-node node)
                  (do
                    (if prev-was-comment
                      (if pending-blank (vs.core/conj! parts "\n\n") (vs.core/conj! parts "\n"))
                      (if prev-was-form
                        (if pending-blank (vs.core/conj! parts "\n\n") (vs.core/conj! parts "\n"))
                        nil))
                    ;; oversized forms (likely unbalanced brackets) ride raw
                    (let [raw-text (-to-str node)]
                      (if (> (-u16-len raw-text) 50000)
                        (vs.core/conj! parts raw-text)
                        (do
                          (-memo-begin!)
                          (vs.core/conj! parts (-to-str (format-node node 0)))
                          (vs.core/aset -memo-box 0 nil))))
                    (recur batch (inc bi) true false false false))
                  (recur batch (inc bi) prev-was-form prev-was-comment
                         pending-blank prev-ws-same-line))))))))
    (-collapse-blank-runs (-one-trailing-newline (apply str parts)))))
