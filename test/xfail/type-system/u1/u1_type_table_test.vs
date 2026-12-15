;; gaps: TS-U1.2 TS-U1.3
(ns u1-type-table-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.1, §2.2; step 2): the type syntax and THE
   TYPE TABLE in P3 §5.2's shape. Every type crosses a boundary as canonical text: one spelling per type, so a record line
   and a bundle entry are byte-stable. The table keeps the rung's two codes (0xF2 long, 0xF3 double, jit_wasm.vs:3433-3434)
   so unit 2's swap moves no byte, and it gives every other kind an id clear of the emitter's codes 0xF0-0xF4. In-flight
   valtypes are wasm valtype bytes (0x7e i64, 0x7c f64, 0x7f i32).
   Red today: no ty- function exists in vs.analyzer (grep -c '(defn ty-' src/vs/analyzer.vs is 0)."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]))

;; ── the syntax: canonical text
(deftest canonical-text-is-one-spelling-per-type
  (is (= ":long" (an/ty-canon ":long")))
  (is (= "[:or :long :nil]" (an/ty-canon "[:or :nil :long]")))                     ;; members sorted bytewise
  (is (= "[:or :double :long :nil]" (an/ty-canon "[:or :nil [:or :long :double]]"))) ;; nested unions flattened
  (is (= "[:or :long :nil]" (an/ty-canon "[:or :nil :long :nil]")))                ;; and deduplicated
  (is (= "[:named {:a :double :b :long}]" (an/ty-canon "[:named {:b :long :a :double}]")))  ;; keys sorted
  (is (= "[:fn [[:long :long] :long]]" (an/ty-canon "[:fn  [[:long  :long]  :long]]")))      ;; whitespace normalized
  (is (= "[:any [:with-redefs \"t/base\"]]" (an/ty-canon "[:any [:with-redefs \"t/base\"]]"))))

(deftest variables-are-renamed-by-first-occurrence
  (is (= "[:all [t0 t1] [] [:fn [[t0] t1]]]" (an/ty-canon "[:all [t7 t3] [] [:fn [[t7] t3]]]")))
  (is (= "[:all [t0 t1 t2] [[:Arith :add t0 t1 t2]] [:fn [[t0 t1] t2]]]"
         (an/ty-canon "[:all [t9 t4 t2] [[:Arith :add t4 t9 t2]] [:fn [[t4 t9] t2]]]")))
  ;; a scheme with no quantified variable prints as its body
  (is (= "[:fn [[] :long]]" (an/ty-canon "[:all [] [] [:fn [[] :long]]]"))))

(deftest text-outside-the-grammar-reads-nil-and-never-throws
  (is (nil? (an/ty-read "")))
  (is (nil? (an/ty-read "[:or")))
  (is (nil? (an/ty-read ":longg")))
  (is (nil? (an/ty-read "[:or :long]")))            ;; a union has 2-4 members
  (is (nil? (an/ty-read "[:any :because]")))         ;; reasons are a closed list
  (is (nil? (an/ty-canon "{:a 1}"))))

(deftest text-round-trips
  (doseq [s [":nil" ":long" "[:vec :long]" "[:map :keyword [:or :long :nil]]" "[:tuple :long :double :string]"
             "[:named {:x :long :y :double}]" "[:fn [[:long] :long] [[:long & :long] :long]]"
             "[:all [t0] [[:Counted t0]] [:fn [[t0] :long]]]" "[:any :eval]" "[:struct \"t/Point\"]"]]
    (is (= s (an/ty-text (an/ty-read s))))
    (is (= s (an/ty-canon s)))))

;; ── THE TYPE TABLE
(deftest the-rung-codes-are-kept-and-the-rest-clear-them
  (is (= 0xF2 (an/ty-id ":long")))
  (is (= 0xF3 (an/ty-id ":double")))
  (is (an/ty-long? (an/ty-id ":long")))
  (is (an/ty-double? (an/ty-id ":double")))
  (is (an/ty-scalar? 0xF2))
  (is (an/ty-scalar? 0xF3))
  (is (not (an/ty-scalar? (an/ty-id ":boolean"))))
  (doseq [s [":boolean" ":char" ":keyword" "[:or :long :nil]" "[:or :double :long]" "[:tuple :long :long]"
             "[:named {:x :long}]" ":string" ":regex" "[:any :eval]"]]
    (let [id (an/ty-id s)]
      (is (>= id 0x100))                                 ;; not 0x7c-0x7f, not 0xF0-0xF4
      (is (not (an/ty-scalar? id)))))
  (is (= (an/ty-id "[:any :eval]") (an/ty-id ":regex")))) ;; every handle-represented type is 0x100

(deftest in-flight-valtypes
  (is (= [0x7e] (an/ty-in-flight ":long")))
  (is (= [0x7c] (an/ty-in-flight ":double")))
  (is (= [0x7f] (an/ty-in-flight ":boolean")))
  (is (= [0x7f] (an/ty-in-flight ":char")))
  (is (= [0x7f 0x7e] (an/ty-in-flight "[:or :long :nil]")))          ;; tag, then the long
  (is (= [0x7f 0x7c 0x7e] (an/ty-in-flight "[:or :double :long]")))  ;; tag, then each member's own slot
  (is (= [0x7f 0x7f] (an/ty-in-flight "[:or :boolean :char]")))      ;; tag, then ONE shared i32
  (is (= [0x7e 0x7c] (an/ty-in-flight "[:tuple :long :double]")))
  (is (= [0x7e 0x7c] (an/ty-in-flight "[:named {:y :double :x :long}]")))  ;; canonical (sorted) key order
  (is (= [0x7f 0x7f] (an/ty-in-flight ":string")))                    ;; a run: address, length
  (is (= [0x7f] (an/ty-in-flight "[:vec :long]")))                    ;; a handle
  (is (= [0x7f] (an/ty-in-flight "[:any :eval]"))))

(deftest flat-layouts-and-the-nil-tag
  (is (= [[0 8 ":long"]] (an/ty-entry-get ":long" "flat")))
  (is (= [[0 1 "tag"] [1 8 ":long"]] (an/ty-entry-get "[:or :long :nil]" "flat")))
  (is (= 0 (an/ty-entry-get "[:or :long :nil]" "tag")))
  (is (nil? (an/ty-entry-get ":long" "tag")))
  (is (= [[0 8 ":long"] [8 8 ":double"]] (an/ty-entry-get "[:tuple :long :double]" "flat")))
  (is (= "[:or :long :nil]" (an/ty-entry-get "[:or :nil :long]" "name")))
  (is (= [0x7e] (an/ty-entry-get ":long" "in-flight")))
  (is (nil? (an/ty-entry-get ":long" "no-such-field"))))

;; ── joins (P3 §5.2 "Joins", as types)
(deftest joins
  (is (= ":long" (an/ty-join ":long" ":long")))
  (is (= "[:or :double :long]" (an/ty-join ":long" ":double")))
  (is (= "[:or :long :nil]" (an/ty-join ":nil" ":long")))
  (is (= ":long" (an/ty-join ":none" ":long")))
  (is (= ":long" (an/ty-join ":long" ":none")))
  (is (= "[:vec [:or :double :long]]" (an/ty-join "[:vec :long]" "[:vec :double]")))       ;; covariant
  (is (= "[:tuple :long [:or :double :long]]" (an/ty-join "[:tuple :long :long]" "[:tuple :long :double]")))
  (is (= "[:vec :long]" (an/ty-join "[:tuple :long]" "[:tuple :long :long]")))             ;; lengths differ
  (is (= "[:named {:x [:or :double :long]}]" (an/ty-join "[:named {:x :long}]" "[:named {:x :double}]")))
  (is (= "[:map :keyword :long]" (an/ty-join "[:named {:x :long}]" "[:named {:y :long}]")))
  (is (= "[:any :union-width]"
         (an/ty-join "[:or :boolean :char :double :long]" ":string")))                     ;; a fifth member
  (is (= "[:any :eval]" (an/ty-join "[:any :eval]" ":long"))))                             ;; Any absorbs
