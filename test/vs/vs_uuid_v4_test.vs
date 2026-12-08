(ns vs-uuid-v4-test
  "vs.uuid/v4's text (atom.broker G4, 2026-12-08): v4-of-hex sets the version nibble to 4 and the variant bits to 10
   (RFC 9562 §5.4) over 32 hex digits of the host's CSPRNG. v4 itself draws from vs.host/random-hex (family `random`),
   which a host serves; this suite runs under no host, so it installs its own source in vs.host/random-source (the seam
   a program without a host uses) to check what v4 draws."
  (:require [clojure.test :refer [deftest is]]
            [vs.host :as host]
            [vs.uuid :as uuid]))

(deftest v4-text
  (is (= "00112233-4455-4677-8899-aabbccddeeff" (uuid/v4-of-hex "00112233445566778899aabbccddeeff")))
  (is (= "ffffffff-ffff-4fff-bfff-ffffffffffff" (uuid/v4-of-hex "ffffffffffffffffffffffffffffffff")))
  (is (= "00000000-0000-4000-8000-000000000000" (uuid/v4-of-hex "00000000000000000000000000000000")))
  (is (= "abcdef01-2345-4789-abcd-ef0123456789" (uuid/v4-of-hex "ABCDEF0123456789ABCDEF0123456789")) "either case in"))

(deftest v4-draws-16-bytes-of-the-random-source
  (let [asked (atom [])]
    (reset! host/random-source (fn [n] (swap! asked conj n) (apply str (repeat (* 2 n) "7"))))
    (is (= "77777777-7777-4777-b777-777777777777" (uuid/v4)) "16 bytes of 7s: version 4, variant 10 (7 -> b)")
    (is (= [16] @asked) "one draw of 16 bytes")
    (reset! host/random-source nil)))
