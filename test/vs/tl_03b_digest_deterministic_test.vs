;; gaps: TL-03 · constraints: L16/C6
(ns tl-03b-digest-deterministic-test
  "tl-03b digest-deterministic-and-sensitive — the digest is deterministic and
   input-sensitive (avalanche sanity). Same public surface as tl-03a:
   `vs.ir/ir-sha-hex` (see the tl-03a docstring: the kernel's own SHA-256 is
   `vs.crypto`'s, crypto_kat_test.vs)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.ir :as ir]))

(deftest tl-03b-digest-deterministic-and-sensitive
  (testing "same input digests identically on repeat calls"
    (is (= (ir/ir-sha-hex "msg") (ir/ir-sha-hex "msg"))))
  (testing "a one-byte input change changes the digest (avalanche sanity)"
    (let [d1 (ir/ir-sha-hex "msg")
          d2 (ir/ir-sha-hex "msg!")]
      (is (not= d1 d2))
      (is (= 64 (count d1)) "digest is 64 hex chars")
      (is (= 64 (count d2))))))
