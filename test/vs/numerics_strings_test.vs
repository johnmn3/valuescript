;; vs-test-timeout: 120
(ns numerics-strings-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; Numerics / strings port-gap tests (VSv1 -> VSv2).
;; Plan: docs/test-plans/numerics-strings-test-plan.md (NS-1 .. NS-13, NF-1, NF-2).
;; "Expected" = VSv1 (April JS runtime) or the semantics a ruling requires.
;; "Actual"   = VSv2 on this branch (all citations verified by measurement).
;;
;; Conformance anchor is Clojure (JVM) semantics (the 2026-10-11 ruling:
;; char/string interop is Clojure, not CLJS), MEASURED against Clojure 1.12.0
;; on the JVM where the plan's claims needed ground truth. Deliberate
;; divergences (UP1 A1 distinct types, UP1 A2 numeric tower) are pinned, not
;; asserted against.

;; ── shared fixtures ──────────────────────────────────────────────────────
;; Non-BMP probe: U+1D11E MUSICAL SYMBOL G CLEF (UTF-8 F0 9D 84 9E).
;; Built from the code point so the file needs no raw non-BMP bytes.
(def gclef (str (char 119070)))
(def non-bmp-s (str gclef "ab"))
(def non-bmp-mid (str "a" gclef "b"))

;; ── NS-1: ratios and BigInt literals are new value types ──────────────────

(deftest ns1-ratio-literal-division
  (testing "(/ 1 2) is the Ratio 1/2 (Java tower), not the f64 0.5 (VSv1)"
    ;; VSv1 answered 0.5; UP1 A2 retired that (ratios are the permanent contract), and the test that asserted VSv1's answer
    ;; (vsv1_ratio_prints_as_double_test, L10 C22) is deleted (audit R2): the contract is pinned here and in semantics.md.
    (is (= "1/2" (str (/ 1 2))))
    (is (= (/ 1 2) 1/2))
    (is (ratio? (/ 1 2)))
    (is (= "clojure.lang.Ratio" (.getName (class (/ 1 2)))))))

(deftest ns1-bigint-literal
  (testing "123N reads as a BigInt (new literal in VSv2)"
    (is (= 123N 123))                         ; category-and-value =
    ;; Clojure: str has no N suffix (plan's "123N" was wrong; MEASURED on Clojure 1.12.0).
    (is (= "123" (str 123N)))
    (is (= "123N" (pr-str 123N)))              ; pr keeps the N
    (is (integer? 123N))
    (is (not (int? 123N)))                    ; not fixed-precision
    (is (= "clojure.lang.BigInt" (.getName (class 123N))))))

;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): a long `+`
;; wraps, the wasm instruction's answer; a program compiled with --long-overflow throw throws Clojure's "long overflow".
;; Before: ArithmeticException "integer overflow" in every program
(deftest ns1-long-overflow-by-mode
  (testing "(+ Long/MAX_VALUE 1) wraps, and throws ArithmeticException under --long-overflow throw"
    (is (= (if (= :throw (vs.core/long-overflow-mode)) "long overflow" -9223372036854775808)
           (try (+ 9223372036854775807 1) (catch ArithmeticException e (ex-message e)))))))

(deftest ns1-promoting-overflow
  (testing "(+' Long/MAX_VALUE 1) promotes to BigInt (passes today; pins the promoting contract)"
    (let [r (+' 9223372036854775807 1)]
      (is (= r 9223372036854775808N))
      (is (integer? r))
      (is (not (int? r)))
      (is (= "clojure.lang.BigInt" (.getName (class r)))))))

;; ── NS-2: quot / rem edge behavior ────────────────────────────────────────

(deftest ns2-quot-zero-divisor-throws
  (testing "(quot 5 0) throws ArithmeticException \"Divide by zero\" (VSv1: ##Inf)"
    (is (thrown? ArithmeticException (quot 5 0)))
    (is (thrown-with-msg? ArithmeticException #"Divide by zero" (quot 5 0)))))

(deftest ns2-rem-zero-divisor-throws
  (testing "(rem 5 0) throws ArithmeticException \"Divide by zero\" (VSv1: ##NaN)"
    (is (thrown? ArithmeticException (rem 5 0)))
    (is (thrown-with-msg? ArithmeticException #"Divide by zero" (rem 5 0)))))

(deftest ns2-quot-minvalue-neg1-wraps
  (testing "(quot Long/MIN_VALUE -1) wraps like Java long division (Clojure: -9223372036854775808)"
    (is (= -9223372036854775808 (quot -9223372036854775808 -1)))))

(deftest ns2-quot-double-zero-divisor-throws
  (testing "(quot 1.0 0.0) throws (VSv1: ##Inf; Clojure: ArithmeticException \"Divide by zero\")"
    (is (thrown? ArithmeticException (quot 1.0 0.0)))
    (is (thrown-with-msg? ArithmeticException #"Divide by zero" (quot 1.0 0.0)))))

;; ── NS-3: string indexing is UTF-16-unit indexed, as Clojure's ────────────
;; B1 (docs/binary-native.md §3.1, the operator's 2026-11-24 ruling "default to clojure", superseding UP1 A1's code
;; points): count, subs, nth, index-of answer in UTF-16 units; a char is a UTF-16 unit, so a non-BMP character is two
;; chars, its surrogates. Clojure 1.12.0: (count "𝄞") 2, (subs "𝄞ab" 0 1) the lone lead surrogate.

(deftest ns3-count-non-bmp
  (testing "(count \"𝄞\") is 2 (Clojure JVM: 2)"
    (is (= 2 (count gclef)))))

(deftest ns3-nth-non-bmp
  (testing "(nth \"𝄞ab\" 0) is the lead surrogate char, as Clojure's"
    (is (char? (nth non-bmp-s 0)))
    (is (= 55348 (int (nth non-bmp-s 0))))
    (is (= 56606 (int (nth non-bmp-s 1))))))

(deftest ns3-subs-non-bmp
  (testing "subs slices UTF-16 units, as Clojure's"
    (is (= gclef (subs non-bmp-s 0 2)))
    (is (= 55348 (int (first (subs non-bmp-s 0 1)))))
    (is (= "ab" (subs non-bmp-s 2 4)))
    ;; Bad ranges throw StringIndexOutOfBoundsException with the JDK message.
    (is (thrown? StringIndexOutOfBoundsException (subs non-bmp-s 2 1)))
    (is (thrown-with-msg? StringIndexOutOfBoundsException #"begin 2, end 1, length 4"
                           (subs non-bmp-s 2 1)))))

(deftest ns3-index-of-non-bmp
  (testing "index-of answers in UTF-16 units, as Clojure JVM: 3 for \"b\" (B1)"
    (is (= 3 (str/index-of non-bmp-mid "b")))
    (is (= 1 (str/index-of non-bmp-mid gclef)))))

;; ── NS-4: regex dialect ───────────────────────────────────────────────────
;; The plan expected the Thompson-NFA to REFUSE backreferences, lookaround,
;; \p properties and inline flags (its phase-6 rejection list). MEASURED on
;; this branch the engine SUPPORTS all four (Java-dialect answers), plus named
;; groups and {m,n} up to 1000. The tests below pin what the engine DOES. The
;; constructs it once refused (\G \X \N{name} \b{g}, a bound past 1000, script and
;; block properties, CANON_EQ over a class or property) are asserted served, with
;; Java's answers, by vs/test-xfail/numerics-strings/regex_refusals_supported_test.vs
;; (L10 C7-C14); the old pin of the refusal table (ns4-narrower-than-java-refusals)
;; asserted the gap itself and is retired with it.

(deftest ns4-backref-supported
  (testing "backreferences match (plan's refusal premise was stale)"
    (is (= ["aa" "a"] (re-find #"(\w)\1" "aa")))))

(deftest ns4-lookaround-supported
  (testing "lookaround matches (plan's refusal premise was stale)"
    (is (= "b" (re-find #"(?<=a)b" "ab")))))

(deftest ns4-unicode-property-supported
  (testing "\\p properties match (plan's refusal premise was stale)"
    (is (= "abc" (re-find #"\p{L}+" "abc")))))

(deftest ns4-inline-flags-supported
  (testing "inline flags match (plan's refusal premise was stale)"
    (is (= "ABC" (re-find #"(?i)abc" "ABC")))))

(deftest ns4-char-class-s-dialect
  (testing "\\s follows the Java class table ([ \\t\\n\\x0B\\f\\r], the ASCII space included): U+00A0 does not match"
    (is (nil? (re-find #"\s" (str (char 160)))))))

(deftest ns4-positive-pins
  (testing "everyday patterns keep working"
    (is (= "123" (re-find #"\d+" "abc123")))
    (is (= ["a" "b"] (re-seq #"\w+" "a b")))
    (is (= ["ab" "a" "b"] (re-matches #"(a)(b)" "ab")))))

;; ── NS-5: clojure.string/replace follows the Java replacement grammar ─────

(deftest ns5-replace-dollar-amp-throws
  (testing "JS $& is gone: throws IllegalArgumentException \"Illegal group reference\" (VSv1: \"abc\")"
    (is (thrown? IllegalArgumentException (str/replace "abc" #"b" "$&")))
    (is (thrown-with-msg? IllegalArgumentException #"Illegal group reference"
                           (str/replace "abc" #"b" "$&")))))

(deftest ns5-replace-dollar-dollar-throws
  (testing "JS $$ is gone: throws (VSv1: \"a$c\")"
    (is (thrown? IllegalArgumentException (str/replace "abc" #"b" "$$")))))

(deftest ns5-replace-group-ref
  (testing "$n is group n (Java grammar; passes today)"
    (is (= "ba" (str/replace "ab" #"(a)(b)" "$2$1")))))

(deftest ns5-replace-fn
  (testing "fn replacement is taken literally (passes today)"
    (is (= "a[1]b" (str/replace "a1b" #"\d" (fn [m] (str "[" m "]")))))))

;; ── NF-1: (= ##NaN ##NaN) is false in every namespace ───────────────────────────

(deftest nf1-nan-eq-consistent
  (testing "in a user namespace (= ##NaN ##NaN) is false (Clojure: false)"
    (is (false? (= ##NaN ##NaN))))
  (testing "NaN is never = to itself, even across two reads of one binding"
    (let [n ##NaN]
      (is (false? (= n n)))))
  ;; FIXED 2026-10-11 (numerics-strings phase 2): eqv_m's identity fast path
  ;; applied the NaN check only in strict 1 (user namespaces, via
  ;; vs.core/num-equals) while strict 0 (the language's own namespaces,
  ;; prog:values-equal, leg:host.value-equals) answered true. The arm now
  ;; applies the nanbox check regardless of strict, so (= ##NaN ##NaN) is
  ;; false everywhere, as in Clojure. Strictness is a compile-time
  ;; call-site property: the language-namespace (strict 0) side is asserted,
  ;; in every shape (def, let, fn parameter, apply, vector, map), by
  ;; vs/test/vs/nan_equality_lang_ns_test.vs (L10 C19), a namespace marked
  ;; {:vs/lang true}; this test is the user-namespace side.
  ;; VSv1: false everywhere.
  )

;; ── NF-2: low-level string interop is UTF-8-BYTE indexed (third domain) ────

(deftest nf2-charcodeat-byte-domain
  (testing ".charCodeAt reads UTF-8 bytes: U+1D11E is F0 9D 84 9E (deliberate; pinned)"
    (is (= 240 (.charCodeAt gclef 0)))   ; 0xF0
    (is (= 157 (.charCodeAt gclef 1)))   ; 0x9D
    (is (= 132 (.charCodeAt gclef 2)))   ; 0x84
    (is (= 158 (.charCodeAt gclef 3)))   ; 0x9E
    ;; The other two domains, for the record (deliberately NOT .charCodeAt's answers):
    (is (= 55348 (int (nth gclef 0))))  ; the UTF-16 lead surrogate, as Clojure JVM (.charAt "𝄞" 0)
    ))

;; ── NS-9 .. NS-13: chars are their own value class ────────────────────────
;; John's 2026-10-11 ruling: char/string interop is Clojure (JVM) semantics.
;; MEASURED on Clojure 1.12.0 (JVM): (= \a "a") false, (compare \a "a")
;; throws ClassCastException, (split "a,b" \,) throws ClassCastException,
;; (= (.charAt "abc" 0) (first "abc")) true, (= (subs "abc" 0 1) (nth "abc" 0))
;; false, (str (nth "abc" 0)) "a". VSv2 already conforms on all five: these
;; are conformance pins, not failures. (The plan wrote them against the VSv1
;; contract; the ruling supersedes it.)

(deftest ns9-char-string-eq
  (testing "a char is not its single-char string (Clojure JVM: false)"
    (is (false? (= \a "a")))
    (is (false? (= [\a] ["a"])))))

(deftest ns10-char-string-compare
  (testing "(compare \\a \"a\") throws ClassCastException (Clojure JVM)"
    (is (thrown? ClassCastException (compare \a "a")))))

(deftest ns11-str-split-char-sep
  (testing "(split \"a,b\" \\,) throws: a char is not a valid separator (Clojure JVM: ClassCastException)"
    (is (thrown? ClassCastException (str/split "a,b" \,)))))

(deftest ns12-charAt-first-agree
  (testing "(.charAt s 0) is a char, as (first s) is (Clojure JVM: both \\a)"
    (is (char? (.charAt "abc" 0)))
    (is (= (.charAt "abc" 0) (first "abc")))))

(deftest ns13-subs-nth-agree
  (testing "(subs s 0 1) is a string, (nth s 0) a char: never = (Clojure JVM: false)"
    (is (false? (= (subs "abc" 0 1) (nth "abc" 0))))
    (is (= "a" (str (nth "abc" 0))))))
