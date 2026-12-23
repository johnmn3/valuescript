(ns vs-crypto-kdf-test
  "vs.crypto's MACs, KDFs and comparison, their results binaries (U4; atom.broker G4, 2026-12-08: the broker's Tigris signing,
   password hashing and hash comparison called these names and nothing defined them). Published vectors: RFC 4231
   (HMAC-SHA256 test cases 1, 2, 3, 6, 7), RFC 7914 §11 (PBKDF2-HMAC-SHA256, c = 1) and §12 (scrypt test vector 1);
   one small-cost scrypt (N = 64, r = 8, the broker's block size) against Python's hashlib.scrypt. The broker's own
   cost (N = 16384, r = 8, RFC 7914 test vector 3) is measured outside the suite (its receipt)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.host :as host]
            [vs.bin :as bin]
            [vs.crypto :as c]))

(defn- hex [x] (c/bytes->hex x))

(deftest rfc4231-hmac-sha256
  (is (= "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
         (c/hmac-sha256-hex (vec (repeat 20 0x0b)) "Hi There")) "test case 1")
  (is (= "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
         (c/hmac-sha256-hex "Jefe" "what do ya want for nothing?")) "test case 2")
  (is (= "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"
         (c/hmac-sha256-hex (vec (repeat 20 0xaa)) (vec (repeat 50 0xdd)))) "test case 3")
  (is (= "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"
         (c/hmac-sha256-hex (vec (repeat 131 0xaa)) "Test Using Larger Than Block-Size Key - Hash Key First"))
      "test case 6: a key past the block is hashed first")
  (is (= "9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2"
         (c/hmac-sha256-hex (vec (repeat 131 0xaa))
                            (str "This is a test using a larger than block-size key and a larger than block-size data. "
                                 "The key needs to be hashed before being used by the HMAC algorithm.")))
      "test case 7")
  (is (= 64 (count (c/hmac-sha256-hex "k" "m"))) "the MAC is 32 bytes, 64 hex digits")
  (is (binary? (c/hmac-sha256-bytes "k" "m")) "the MAC is a binary (U4)")
  (is (= (c/hmac-sha256-hex "k" "m") (c/hmac-sha256-hex (binary "k") (binary "m"))) "binaries in, the same MAC"))

(deftest rfc7914-pbkdf2-hmac-sha256
  (is (= (str "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc"
              "49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783")
         (hex (c/pbkdf2-hmac-sha256 "passwd" "salt" 1 64))) "§11, c = 1, two blocks")
  (is (= "55ac046e56e3089fec1691c22544b605"
         (hex (c/pbkdf2-hmac-sha256 "passwd" "salt" 1 16))) "a length short of a block is the prefix"))

(deftest rfc7914-scrypt
  (is (= (str "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442"
              "fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906")
         (hex (c/scrypt "" "" 16 1 1 64))) "§12 test vector 1")
  (is (= "c020d2d67f679c8779d2c99fe5816123aded6eff7d347340a858fc34ce8b01b9"
         (hex (c/scrypt "pw" "0123456789abcdef0123456789abcdef" 64 8 1 32)))
      "N = 64, r = 8, p = 1 (hashlib.scrypt): the broker's salt shape (32 hex digits) and block size")
  (testing "n must be a power of two above 1"
    (is (thrown? Exception (c/scrypt "p" "s" 15 1 1 16)))
    (is (thrown? Exception (c/scrypt "p" "s" 1 1 1 16)))))

(deftest constant-time-equal
  (is (true? (c/constant-time-equal? "abc123" "abc123")))
  (is (false? (c/constant-time-equal? "abc123" "abc124")) "the last byte differs")
  (is (false? (c/constant-time-equal? "abc123" "xbc123")) "the first byte differs")
  (is (false? (c/constant-time-equal? "abc" "abc1")) "a prefix is not equal")
  (is (false? (c/constant-time-equal? "abc1" "abc")))
  (is (true? (c/constant-time-equal? "" "")))
  (is (true? (c/constant-time-equal? [1 2 255] (c/byte-string [1 2 255]))) "bytes in either form"))

(deftest entropy-is-the-random-source
  ;; no host serves this suite, so it installs vs.host/random-source (the seam a program without a host uses)
  (let [asked (atom [])]
    (reset! host/random-source (fn [n] (swap! asked conj n) (subs "00ff7f80a1b2c3d4e5f60718293a4b5c" 0 (* 2 n))))
    (is (= "00ff7f80" (c/random-hex 4)))
    (let [r (c/random-bytes 6)]
      ;; eve's binary since eve's U2 (2026-12-09): what eve.crypto's rows take, a vector of 0..255 no longer
      (is (and (bin/bin? r) (not (binary? r))) "eve's binary (eve.bin's Bin), not the core's B1")
      (is (= [0 255 127 128 161 178] (bin/ints r)) "the bytes of the drawn hex"))
    (is (= [4 6] @asked))
    (reset! host/random-source nil)))

(deftest byte-vector-of-each-form
  (is (= [97 98 99] (c/byte-vector "abc")))
  (is (= [0 255 1] (c/byte-vector [0 255 1])))
  (is (= [] (c/byte-vector ""))))
