;; door_tuple_test.vs — U2.2 pair 2: the DOOR / TUP / HINT rows (PLAN.md §1: L-SEQPORT kind 4 + DOOR,
;; L-CORE TUPc, L-HINT). This landing carries the HINT section only (branch claude/vs-1brc-u22-lhint);
;; the DOOR and TUPc sections join this file at collation. Every row validates on probe pair 2
;; (validate_in: probe-pair, PLAN §1 L-HINT) — no pair-2 result is claimed by the lane that wrote a row.
;;
;; HINT rows (cspeed PLAN §2.B, PLAN §8 TUP-1/2/3/12, Q2): the :tag long / :tag double field hints
;; (analyzer.vs native-field-hints) read as int64 (code 5) / float64 (code 2) in macros.vs -leg-* layout;
;; a ^long field stores through the checked num-long door (TUP-3 default: throws on out-of-range and
;; fractional — no silent truncation); and a ^T vector literal whose elements already have their
;; fields' classes is built as a typed tuple (flags 0x40, its own shape; its meta is the literal's, evaluated — TUP-2's nil retired 2026-11-23) with the
;; elements stored as written: the hint never coerces (B-2.1). Any element that fails the door — wrong
;; class, wrong count, a code 1/3 field in T (TUP-12), other meta beside the tag — keeps today's
;; (with-meta … {:tag T}) vector, exactly: a hint chooses the arm, never replaces the door test (Q2).
(ns door-tuple-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ── the fixtures ─────────────────────────────────────────────────────────────────────────────────────
(deftype HintPair [^long n ^double x])          ;; :tag long → int64/code 5, :tag double → float64/code 2
(deftype HintI32 [^:int32 a])                   ;; the VSv1 flag spelling, unchanged by the :tag arms
(deftype Stats [^double a ^long b ^long c ^long d])
(deftype HintRefused [^:int32 a ^long b])       ;; a code-1 field: the typed door refuses the type (TUP-12)

;; ── :tag long / :tag double read as code 5 / code 2 ──────────────────────────────────────────────────
(deftest tag-hints-layout
  (let [p (HintPair. 4294967297 1.5)]
    (is (= 4294967297 (.-n p)) "a ^long field holds a past-i32 long exactly: code 5 at size 8, no narrowing")
    (is (= 1.5 (.-x p)) "a ^double field holds the double as given"))
  (let [q (HintPair. 7 0.5)]
    (is (= 7 (.-n q)))
    (is (= 0.5 (.-x q)))))

;; ── the ^:int32 flag spelling is untouched (the :tag arms precede it, never shadow it) ──────────────
(deftest flag-hints-unchanged
  (is (= 1 (.-a (HintI32. 4294967297))) "a ^:int32 field still narrows through unchecked-int, as VSv1 did"))

;; ── ^long round trip: the checked num-long door keeps every in-range long exact ─────────────────────
(deftest long-field-round-trip
  (is (= 0 (.-n (HintPair. 0 0.0))))
  (is (= -9223372036854775808 (.-n (HintPair. -9223372036854775808 0.0))) "the long floor round-trips")
  (is (= 9223372036854775807 (.-n (HintPair. 9223372036854775807 0.0))) "the long ceiling round-trips"))

;; ── B-2.1: (nth ^Stats [1.5 2 3 4] 0) is 1.5 — the hint never coerces ───────────────────────────────
(deftest typed-literal-b21
  (is (= 1.5 (nth ^Stats [1.5 2 3 4] 0)) "1.5 stays 1.5: no coercion to the field type, ever")
  (is (= 2 (nth ^Stats [1.5 2 3 4] 1)))
  (is (= 3 (nth ^Stats [1.5 2 3 4] 2)))
  (is (= 4 (nth ^Stats [1.5 2 3 4] 3)))
  (is (= 4 (count ^Stats [1.5 2 3 4])))
  (is (= {:tag Stats} (meta ^Stats [1.5 2 3 4]))
      "the tag is evaluated, as Clojure evaluates a literal's metadata: {:tag <the Stats type>} (JVM 1.12.0); TUP-2's nil retired (operator, 2026-11-23: \"VS should match clojure\")"))

;; ── the door refuses: the literal stays today's with-meta vector (Q2) ───────────────────────────────
(deftest typed-literal-refusals
  (testing "an element of the wrong class"
    (is (= {:tag Stats} (meta ^Stats [1.5 2 3 "x"])) "a String for a ^long field: no tuple")
    (is (= "x" (nth ^Stats [1.5 2 3 "x"] 3)) "the value is the plain vector, elements as written")
    (is (= {:tag Stats} (meta ^Stats [1 2 3 4])) "a Long for a ^double field: the hint does not coerce it in"))
  (testing "the element count differs from the field count"
    (is (= {:tag Stats} (meta ^Stats [1.5 2]))))
  (testing "a type holding a code-1 field refuses the arm whole (TUP-12)"
    (is (= {:tag HintRefused} (meta ^HintRefused [1 2])))
    (is (= 2 (nth ^HintRefused [1 2] 1))))
  (testing "meta beside the tag is kept, not dropped"
    (is (= {:tag Stats :other 1} (meta ^{:tag Stats :other 1} [1.5 2 3 4])))))

;; ── DOOR rows (L-SEQPORT kind 4 + L-CORE TUPc, added at collation): a typed tuple against its vector ──
(deftest door-tuple-semantics
  (let [t ^Stats [1.5 2 3 4]]
    (is (= t [1.5 2 3 4]) "a tuple = the vector of its fields")
    (is (= (hash t) (hash [1.5 2 3 4])) "a tuple hashes as its vector (the wide fold over its fields)")
    (is (= 1.5 (t 0)) "(t 0): a tuple is a fn of its index")
    (is (= 2 (nth t 1)))
    (is (= 4 (nth t 3)))
    (is (= 4 (count t)))
    (is (= [1.5 2 3 4] (vec t)))
    (is (vector? t) "vector? reads a tuple as a vector (prog-h-pred-vec?'s third test)")
    (is (= 1.5 (first t)))
    (is (= 4 (peek t)))
    (is (= [1.5 2 3] (pop t)) "pop promotes, then the vector's pop")
    (is (= [1.5 2 3 4 5] (conj t 5)) "conj promotes, then the vector's conj")
    (is (= [1.5 2 3 99] (assoc t 3 99)) "assoc promotes at the port (passoc)")
    (is (= "[1.5 2 3 4]" (pr-str t)) "a tuple prints as a vector")
    (is (= :hit (get {^Stats [1.5 2 3 4] :hit} [1.5 2 3 4])) "a tuple keys a map as its vector does (kcanon)")
    (is (= {[1.5 2 3 4] :hit} {^Stats [1.5 2 3 4] :hit}))))

(deftest door-tuple-compare-sort
  (is (= -1 (compare ^Stats [1.5 2 3 4] [1.5 2 3 5])) "compare walks the fields against a vector's")
  (is (= 0 (compare ^Stats [1.5 2 3 4] [1.5 2 3 4])))
  (is (= [[1.5 2 3 4] [1.5 2 3 9]] (sort [^Stats [1.5 2 3 9] ^Stats [1.5 2 3 4]])) "sort orders tuples as vectors")
  (is (= :v (get {[1.5 2 3 4] :v} ^Stats [1.5 2 3 4])) "a vector key is found by the equal tuple"))

;; ── ^long store: the checked door throws (TUP-3 default) ────────────────────────────────────────────
(deftest long-field-overflow-throws
  (is (try (HintPair. 18446744073709551616 1.5)
           false
           (catch Throwable e true))
      "a past-i64 value at a ^long field is the cast refusal, never a truncation"))
