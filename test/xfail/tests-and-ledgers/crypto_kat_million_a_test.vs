;; gaps: TL-03 · constraints: L16/C6
(ns crypto-kat-million-a-test
  "L16 C6 (TL-03) — FIPS 180-4's long example: SHA-256 of 1,000,000 x \"a\" is
   cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0, from the kernel's sha256 (one call over the whole
   message: the one-shot runs the streaming hasher, so no padding buffer bounds it). Its own file: the message, its
   byte array and the byte string `vs.crypto` marshals are megabytes a program never frees, so it runs alone in its heap.
   Lives in vs/test-xfail/tests-and-ledgers/ with crypto_kat_test.vs until a builder carries the rows."
  (:require [clojure.test :refer [deftest is]]
            [vs.crypto :as crypto]))

(defn- million-a
  "1,000,000 x \"a\": a thousand 1,000-character strings joined in one call (not a million-piece build)"
  []
  (apply str (repeat 1000 (apply str (repeat 1000 "a")))))

(deftest sha256-fips-million-a
  (let [s (million-a)]
    (is (= 1000000 (count s)))
    (is (= "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0" (crypto/sha256-hex (.getBytes s))))))
