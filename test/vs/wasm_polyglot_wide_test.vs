;; LANE INTEROP-2 — shapes.wit's `describe` (every WIT scalar in one call: 12 core params) through :require-wit, in
;; Rust, C and Go (vs/test/vs/wasm/polyglot/). Apart from wasm_polyglot_test.vs because a core export of twelve params
;; takes two paths no other shape does: the analyzer's variadic core fn (A9 — an anonymous fn of nine fixed params or
;; more is no `apply` target) and THE LINK's foreign spread site "S &12" (L5 — a call of seven args or more).
(ns wasm-polyglot-wide-test
  (:require [clojure.test :refer [deftest is testing]])
  (:require-wit [polyglot.rust :as rs
                 :from "wasm/polyglot/rust/shapes-rust.wasm"
                 :wit "wasm/polyglot/shapes.wit"]
                [polyglot.c :as cc
                 :from "wasm/polyglot/c/shapes-c.wasm"
                 :wit "wasm/polyglot/shapes.wit"]
                [polyglot.go :as go
                 :from "wasm/polyglot/go/shapes-go.wasm"
                 :wit "wasm/polyglot/shapes.wit"]))

(deftest every-scalar-in-one-call
  (testing "rust"
    (is (= "255 -128 65535 -32768 4294967295 -2147483648 18446744073709551615 -9223372036854775808 1.5 2.25 true é"
           (rs/describe 255 -128 65535 -32768 4294967295 -2147483648 18446744073709551615N -9223372036854775808 1.5 2.25 true \é))))
  (testing "c"
    (is (= "255 -128 65535 -32768 4294967295 -2147483648 18446744073709551615 -9223372036854775808 1.5 2.25 true U+00E9"
           (cc/describe 255 -128 65535 -32768 4294967295 -2147483648 18446744073709551615N -9223372036854775808 1.5 2.25 true \é))))
  (testing "go"
    (is (= "255 -128 65535 -32768 4294967295 -2147483648 18446744073709551615 -9223372036854775808 1.5 2.25 true U+00E9"
           (go/describe 255 -128 65535 -32768 4294967295 -2147483648 18446744073709551615N -9223372036854775808 1.5 2.25 true \é)))))

