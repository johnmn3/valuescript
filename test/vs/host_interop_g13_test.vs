(ns host-interop-g13-test
  "HI-G13 — string encoding at the boundary (CORRECTNESS, deliberate).

  VSv1: JS UTF-16 strings. VSv2: strings are UTF-8 byte strings, but the
  method domain is MIXED (measured 2026-10-11):
  - charCodeAt: BYTE domain (code-unit divergence for non-ASCII, as documented).
  - indexOf / lastIndexOf: char domain since D69 (the JDK's, as Clojure's).
  - count / subs: UNICODE CODE POINT domain (NOT bytes, contrary to the plan's
    HI-G13-02 claim of 'slice-2 clamps byte offsets').

  HI-G13-02 pins the measured code-point behavior; the plan's byte-offset
  expectation does not hold."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g13-01-charcodeat-byte-domain
  (testing "charCodeAt answers the UTF-8 byte, not the UTF-16 code unit"
    ;; "é" is U+00E9, UTF-8 bytes C3 A9
    (is (= 195 (.charCodeAt "héllo" 1)))
    (is (not= 233 (.charCodeAt "héllo" 1)))))

(deftest hi-g13-02-subs-codepoint-offsets
  (testing "subs slices by UTF-16 units (B1, as Clojure), not bytes"
    ;; (count "héllo") is 5 (UTF-16 units), not 6 (bytes)
    (is (= 5 (count "héllo")))
    (is (= "él" (subs "héllo" 1 3)))
    (is (= "é" (subs "héllo" 1 2)))
    (is (= "😀" (subs "a😀b" 1 3)))))   ;; UTF-16 units, as Clojure (B1): U+1F600 is two

(deftest hi-g13-03-ascii-parity
  (testing "on pure-ASCII receivers the methods agree with JS UTF-16 results"
    (is (= 97 (.charCodeAt "abc" 0)))
    (is (= 1 (.indexOf "abc" "b")))
    (is (true? (.includes "abc" "b")))
    (is (= "bc" (.substring "abc" 1)))
    (is (= "abc" (.toLowerCase "ABC")))
    (is (= 2 (.lastIndexOf "aba" "a")))
    (is (true? (.endsWith "ab" "b")))
    (is (= "baa" (.replace "aaa" "a" "b")))
    (is (= "ab" (.slice "abc" 0 2)))))

;; A user namespace's 2-arg String indexOf is the JDK's since D69 (analyzer.vs, the String dot-form arms): a char index,
;; paired with .substring's char view — this case read the host leg's byte index (3) until 2026-12-04. The byte view is
;; a language namespace's (js.String's, A1's rule).
(deftest hi-g13-04-indexof-char-index
  (testing "indexOf answers a char index, as Clojure's"
    ;; "l" first occurs at UTF-16 unit offset 2 (UTF-8 byte offset 3)
    (is (= 2 (.indexOf "héllo" "l")))
    (is (= "llo" (.substring "héllo" (.indexOf "héllo" "l"))))))
