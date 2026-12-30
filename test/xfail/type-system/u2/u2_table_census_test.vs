;; gaps: TS-U2.1
(ns u2-table-census-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §2.2 (a), step 1): the rung reads the type table,
   and no 0xF2 / 0xF3 class-code test remains outside it. The two codes are the rung's private notion of a long and a
   Double. At 73cc31ba0f2 they sit on 147 code lines of src/vs/jit_wasm.vs and 70 of src/vs/wasm/backend.vs (re-counted
   for the spec; PLAN §1's 134 / 59 is an older tree's count). Once the unit lands, every one of those tests asks unit 1's
   table instead, and the table keeps the codes, so today's emission is byte-identical. The table is vs.analyzer's (U1
   §6: ty-id, ty-long?, ty-double?, ty-scalar?, ty-in-flight; a type is named by its text, \":long\"), not the
   vs.type-table this file first assumed (names moved 2026-12-18 with the change list's item 2; parked, not run)."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.analyzer :as an]))

;; the text of a line before its comment: a code mention in a `;;` comment is documentation, not a test. A docstring is
;; code here on purpose: the spec has the implementer reword docstrings that spell a code to name the type
(defn- code-part [line]
  (let [k (str/index-of line ";;")]
    (if (nil? k) line (subs line 0 k))))

(defn- class-code-lines
  "the lines of the file at path whose code part names 0xF2 or 0xF3 (either case, not as the prefix of a longer hex)"
  [path]
  (filter (fn [l] (re-find #"0x[Ff][23]([^0-9A-Fa-f]|$)" (code-part l)))
          (str/split-lines (slurp path))))

(deftest the-class-codes-live-only-in-the-table
  (is (= [] (vec (class-code-lines "src/vs/jit_wasm.vs"))))
  (is (= [] (vec (class-code-lines "src/vs/wasm/backend.vs")))))

;; what the rung needs from the table: the two codes kept (so the bytes do not move), the predicates the rung's tests
;; become, and the wasm valtype each scalar occupies in flight (w6-valtype reads it)
(deftest the-table-keeps-the-rung-codes
  (is (= 0xF2 (an/ty-id ":long")))
  (is (= 0xF3 (an/ty-id ":double")))
  (is (true? (an/ty-long? (an/ty-id ":long"))))
  (is (false? (an/ty-long? (an/ty-id ":double"))))
  (is (true? (an/ty-double? (an/ty-id ":double"))))
  (is (true? (an/ty-scalar? (an/ty-id ":long"))))
  (is (true? (an/ty-scalar? (an/ty-id ":double"))))
  (is (false? (an/ty-scalar? (an/ty-id "[:any :eval]"))))
  (is (= [0x7e] (an/ty-in-flight ":long")))
  (is (= [0x7c] (an/ty-in-flight ":double")))
  (is (= [0x7f] (an/ty-in-flight "[:any :eval]"))))

;; second wave, 2026-12-18 (parked, not run): the emitter's two id reads (vs.jit-wasm/w6-mt-long, w6-mt-dbl) go through
;; the table's constant readers, which must answer what ty-id answers for the two texts — a reader that drifted from the
;; table would class a long as something else at every rung site at once
(deftest the-constant-readers-answer-the-tables-ids
  (is (= (an/ty-id ":long") (an/ty-long-id)))
  (is (= (an/ty-id ":double") (an/ty-double-id)))
  (is (true? (an/ty-long? (an/ty-long-id))))
  (is (true? (an/ty-double? (an/ty-double-id)))))
