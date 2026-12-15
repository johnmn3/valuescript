;; gaps: TS-U2.1
(ns u2-table-census-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §2.2 (a), step 1): the rung reads the type table,
   and no 0xF2 / 0xF3 class-code test remains outside it. The two codes are the rung's private notion of a long and a
   Double. At 73cc31ba0f2 they sit on 147 code lines of src/vs/jit_wasm.vs and 70 of src/vs/wasm/backend.vs (re-counted
   for the spec; PLAN §1's 134 / 59 is an older tree's count). Once the unit lands, every one of those tests asks unit 1's
   table (vs.type-table) instead, and the table keeps the codes, so today's emission is byte-identical.
   Red today: vs.type-table does not exist yet (unit 1), and both files still name the codes."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.type-table :as tt]))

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
  (is (= 0xF2 (tt/id :long)))
  (is (= 0xF3 (tt/id :double)))
  (is (true? (tt/long? (tt/id :long))))
  (is (false? (tt/long? (tt/id :double))))
  (is (true? (tt/double? (tt/id :double))))
  (is (true? (tt/scalar? (tt/id :long))))
  (is (true? (tt/scalar? (tt/id :double))))
  (is (false? (tt/scalar? (tt/id :any))))
  (is (= [0x7e] (tt/in-flight (tt/id :long))))
  (is (= [0x7c] (tt/in-flight (tt/id :double))))
  (is (= [0x7f] (tt/in-flight (tt/id :any)))))
