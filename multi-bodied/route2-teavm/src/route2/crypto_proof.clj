(ns route2.crypto-proof
  "G5 proof body: eve.crypto on the :teavm seat against Eve's own
   vectors — eve/test/eve/net/crypto_test.cljc's standards (FIPS-197
   C.3 through the CTR keystream, SP 800-38A F.5.5, RFC 4231 TC1/TC2/
   TC6 plus the empty-key HMAC) and the xxh3 fixture's lengths
   (eve/test/eve/fixtures/xxh3-vectors.edn, the kernel's own hashes,
   data (mod (+ (* i 31) (* len 7)) 256)); random-bytes held to
   crypto_test.cljc's own lines (exact counts, 0..255, two draws
   differ, spread). Prints CRYPTO lines and one CRYPTO-PROOF verdict;
   the host runner reads the verdict."
  (:gen-class)
  (:require [eve.crypto :as prim]))

(defn- hex [bs]
  (apply str (map (fn [b] (format "%02x" (bit-and b 255))) bs)))

(defn- unhex [s]
  (mapv (fn [i] (Integer/parseInt (subs s (* 2 i) (+ (* 2 i) 2)) 16)) (range (quot (count s) 2))))

(defn- utf8 [s] (mapv (fn [c] (int c)) s))

(defn- check [label ok detail]
  (println (str "CRYPTO " label " " (if ok "OK" "FAIL") (when detail (str " " detail))))
  ok)

(def ^:private xxh3-lengths
  ;; every path: len0, 1-3, 4-8, 9-16, 17-128, 129-240, long
  [[0 "99aa06d3014798d86001c324468d497f"]
   [1 "495b62073ef70ca44c5cca45d0f4811f"]
   [2 "eb6869bf5e391478338ef3d8f7a41887"]
   [3 "054775e41114f4e149a740f94f19d203"]
   [4 "b7b17da007d56078f7cf9f0f300f3d34"]
   [5 "165e3ba969b63d8c23b62d5983479e04"]
   [8 "a4382d4f2bbf6d6927da15dc99d93233"]
   [9 "e7e5f0a249ade155c3b0b1587f64d45b"]
   [16 "ba0bed77dd607c9a9db5077f7f844480"]
   [17 "a633458a3544194108cbe6b372192661"]
   [32 "680153e036f617b3ef7e9698afa86884"]
   [64 "63d6ea4ce0ff3948f034c16e592d2336"]
   [100 "1367beedcc1ace649fdcff372b1c6048"]
   [128 "fbfd6295032ebee0d1aa5246ad21d87a"]
   [129 "66941d38043f64a25b21a0af0fc9f32f"]
   [200 "b97521ddfd39ef0487d8db2794729bc5"]
   [240 "08db8cbd9a4b8251f696ee5868633cb0"]
   [241 "277389283b54789745ffc6e183531eb8"]
   [300 "005c9de8e2e797aa697699df011aabf1"]
   [512 "7739d0207416c9660b1844eecde6b4d7"]
   [1024 "65165ebd1d6233bf4986ea1c273817c6"]
   [1025 "70a4eb1b9691d77fc09fdfbc398c7d82"]
   [4096 "20cb17a3c7d96f47c90052126f9618dc"]
   [10000 "fd1cae3b55868b6a583bb3cf67fa3b2a"]])

(defn- run []
  (let [results
        [(check "sha256-abc"
                (= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                   (hex (prim/sha256 (utf8 "abc")))) nil)
         (check "sha256-empty"
                (= "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
                   (hex (prim/sha256 []))) nil)
         (check "hmac-rfc4231-tc1"
                (= "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
                   (hex (prim/hmac-sha256 (vec (repeat 20 11)) (utf8 "Hi There")))) nil)
         (check "hmac-rfc4231-tc2"
                (= "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
                   (hex (prim/hmac-sha256 (utf8 "Jefe") (utf8 "what do ya want for nothing?")))) nil)
         (check "hmac-rfc4231-tc6-long-key"
                (= "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"
                   (hex (prim/hmac-sha256 (vec (repeat 131 170))
                                          (utf8 "Test Using Larger Than Block-Size Key - Hash Key First")))) nil)
         (check "hmac-empty-key"
                (= "b613679a0814d9ec772f95d778c35fc5ff1697c493715653c6c712144292c5ad"
                   (hex (prim/hmac-sha256 [] []))) nil)
         (check "aes-fips197-c3"
                (= "8ea2b7ca516745bfeafc49904b496089"
                   (hex (prim/aes256-ctr (vec (range 32))
                                         (unhex "00112233445566778899aabbccddeeff")
                                         (vec (repeat 16 0))))) nil)
         (let [key (unhex "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
               iv (unhex "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
               pt (unhex "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51")
               ct (prim/aes256-ctr key iv pt)
               big (mapv (fn [i] (mod (* i 7) 256)) (range 200))]
           [(check "aes-sp800-38a-f5.5"
                   (= "601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5" (hex ct)) nil)
            (check "aes-roundtrip-200"
                   (= big (prim/aes256-ctr key iv (prim/aes256-ctr key iv big))) nil)
            (check "aes-partial-5"
                   (= 5 (count (prim/aes256-ctr key iv [1 2 3 4 5]))) nil)])
         (check "xxh3-kat-empty"
                (= "99aa06d3014798d86001c324468d497f" (hex (prim/xxh3-128 []))) nil)
         (check "xxh3-kat-abc"
                (= "06b05ab6733a618578af5f94892f3950" (hex (prim/xxh3-128 (utf8 "abc")))) nil)
         (check "xxh3-fixture-lengths"
                (every? (fn [[n want]]
                          (let [data (mapv (fn [i] (mod (+ (* i 31) (* n 7)) 256)) (range n))]
                            (= want (hex (prim/xxh3-128 data)))))
                        xxh3-lengths)
                (str (count xxh3-lengths) " lengths"))
         (let [a (prim/random-bytes 64)
               b (prim/random-bytes 64)
               big (prim/random-bytes 70000)]
           [(check "random-counts"
                   (and (= 0 (count (prim/random-bytes 0)))
                        (= 1 (count (prim/random-bytes 1)))
                        (= 64 (count a))
                        (= 70000 (count big))) nil)
            (check "random-range"
                   (every? (fn [x] (and (integer? x) (<= 0 x 255))) a) nil)
            (check "random-two-draws-differ" (not= a b) nil)
            (check "random-spread" (< 250 (count (distinct big))) nil)])]
        flat (vec (flatten results))
        passed (count (filter true? flat))]
    (println (str "CRYPTO-PROOF " (if (= passed (count flat)) "PASS" "FAIL")
                  " " passed "/" (count flat)))
    (flush)))

(defn -main [& _] (run))
