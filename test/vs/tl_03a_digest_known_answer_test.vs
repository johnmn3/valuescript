;; gaps: TL-03 · constraints: L16/C6
(ns tl-03a-digest-known-answer-test
  "tl-03a digest-known-answer-vector — FIPS 180-4 test vectors against the
   actual public digest surface.

   Gap TL-03: the kernel ships aes.vs / digest_module.vs / aead_module.vs as
   raw-memory WAT codegen (wasm/defn exports like `sha256 [msg_off msg_len
   out_off]`). This file pins the one digest that was .vs-callable before
   L16 C6, `vs.ir/ir-sha-hex` ('the buffer's bytes, sha256, lowercase hex'; a
   native hasher, separate from the kernel's). The KERNEL's SHA-256 and AES
   are `vs.crypto`'s (vs/src/vs/crypto.vs), held to FIPS 180-4 / SP 800-38A
   by vs/test-xf*/tests-and-ledgers/crypto_kat_test.vs (and, kernel-direct,
   by vs/test/test-ledger/kernel_direct_crypto.py: tl-03f).

   A wrong-but-deterministic digest would pass every round-trip test and
   silently corrupt CIDs — hence known-answer vectors, not round-trips."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.ir :as ir]))

(deftest tl-03a-digest-known-answer-vector
  (testing "SHA-256 of \"abc\" matches the FIPS 180-4 vector"
    (is (= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
           (ir/ir-sha-hex "abc"))))
  (testing "SHA-256 of the empty string matches the FIPS 180-4 vector"
    (is (= "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
           (ir/ir-sha-hex "")))))
