;; vs-test-timeout: 300
(ns b1-binary-test
  "B1 (docs/binary-native.md §5): the binary value — a flat run of bytes, immutable, = another binary of the same
   bytes and never = text, hashed by its bytes, a byte read SIGNED as Clojure reads a byte[] (the oracle:
   (vec (.getBytes \"é€\" \"UTF-8\")) is [-61 -87 -30 -126 -84] in Clojure 1.12.0), unsigned through binary-ubyte; and
   the non-UTF-8 round trip: slurp-bytes reads a file's bytes as they are and spit writes a binary back verbatim. The
   driver (docs/binary-native.md §7) holds the file this test writes to the same bytes written by printf, by sha256sum."
  (:require [clojure.test :refer [deftest is]]))

(deftest b1-binary-class
  (let [b (binary "AB")]
    (is (binary? b))
    (is (not (binary? "AB")))
    (is (not (string? b)))
    (is (not (bytes? b)))
    (is (= 2 (count b)))
    (is (= 0 (count (binary))))))

(deftest b1-binary-equality-never-text
  (is (= (binary "AB") (binary "A" "B")))
  (is (= (binary "AB") (binary 65 66)))
  (is (= (binary "AB") (binary (binary "A") "B")))
  (is (not= (binary "AB") "AB"))
  (is (not= "AB" (binary "AB")))
  (is (not= (binary "AB") (binary "AC")))
  (is (= (binary) (binary ""))))

(deftest b1-binary-hash-by-content
  (is (= (hash (binary "AB")) (hash (binary "A" "B"))))
  (is (= (hash (binary "AB")) (hash (binary 65 66))))
  (is (not= (hash (binary "AB")) (hash "AB"))))

(deftest b1-binary-key-by-content
  ;; program-runtime $bin_key (2026-12-05): a binary as a map or set KEY keys by its bytes, apart from every text.
  ;; MEASURED before (valuescript c1a5c28be): it keyed by identity, so the first `get` answered nil
  (is (= 1 (get {(binary "abcdef") 1} (binary "abc" "def"))))
  (is (contains? #{(binary 1 2 3)} (binary 1 2 3)))
  (is (= 1 (count (conj #{(binary "x")} (binary "x")))))
  (is (= 2 (count {(binary "AB") 1 "AB" 2})) "a binary and the text of its bytes are two keys")
  (is (nil? (get {"AB" 1} (binary "AB"))))
  (is (nil? (get {(binary "AB") 1} "AB")))
  (let [k (first (keys {(binary 0 255 8) :v}))]
    (is (binary? k) "keys answers a binary")
    (is (= (binary 0 255 8) k)))
  (let [t (str (char 8) "abc")]
    (is (= 1 (get {t 1} t)) "a text led by the binary key's tag byte keys as text")
    (is (string? (first (keys {t 1})))))
  (is (= 0 (get (assoc (into {} (map (fn [i] [(binary i) i])) (range 40)) (binary 0) 0) (binary 0)))))

(deftest b1-binary-signed-bytes
  (let [b (binary "é€")]
    (is (= 5 (count b)))
    (is (= [-61 -87 -30 -126 -84] (mapv #(nth b %) (range 5))))
    (is (= [195 169 226 130 172] (mapv #(binary-ubyte b %) (range 5))))
    (is (= -1 (nth (binary 255) 0)))
    (is (= 127 (nth (binary 127) 0)))
    (is (= -128 (nth (binary 128) 0)))
    ;; a 0x01 lead and bytes past 0x7f are bytes of a binary, joined by `binary`, never by str's text path
    (is (= [1 -56 65] (mapv #(nth (binary 1 200 "A") %) (range 3))))
    (is (= 3 (count (binary (binary 1) (binary 200) "A"))))
    (is (= :none (nth b 5 :none)))
    (is (= :threw (try (nth b 5) (catch Exception _ :threw))))))

(deftest b1-binary-round-trip
  ;; a 0x01 lead (the symbol carrier's byte), NULs, 0xFF, C3 28 (a cut 2-byte sequence), a lone 0x80, a lone surrogate's
  ;; 3 bytes ED A0 80 and the high half's ED A0 BD followed by the low half's ED B8 80 — none of it text, all of it kept
  (let [nasty (binary 1 0 255 195 40 128 0xED 0xA0 0x80 "AB" 0 0xED 0xA0 0xBD 0xED 0xB8 0x80)]
    (is (= 18 (count nasty)))
    (spit "b1_binary_round_trip.bin" nasty)
    (let [back (slurp-bytes "b1_binary_round_trip.bin")]
      (is (binary? back))
      (is (= nasty back))
      (is (= 18 (count back)))
      (is (= [1 0 -1 -61 40 -128] (mapv #(nth back %) (range 6))))
      (is (= [237 184 128] (mapv #(binary-ubyte back %) [15 16 17]))))))
