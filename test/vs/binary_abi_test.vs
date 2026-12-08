(ns binary-abi-test
  "The binary ABI's conformance battery (vs/docs/abi.md): a binary value is an ordinary string, byte-addressed —
   `.-length` bytes long, `.charCodeAt` its byte, `.slice` its byte span (`.substring` is the JDK's char-indexed method in a user namespace, docs/abi.md, c6283; UP1 A1: `count` / `subs` / `nth` read a
   string's chars at the application level; a byte that begins no UTF-8 sequence is a char of its own).
   Every EVE host that claims the ABI runs this file unmodified, so it asserts only what the ABI
   promises on every host: `byte`, `bytes`, the readers over binary payloads, `spit` -> `slurp` round trips, the edge
   bytes 0x00 0x01 0x7F 0x80 0xC0 0xC1 0xF5 0xFE 0xFF, and the capability audit's binary probes. It writes
   probe_binary_abi*.bin into the working directory (both .gitignore files ignore /probe_*)."
  (:require [clojure.test :refer [deftest testing is]]))
;; UP1 A2: a user namespace's `byte` is Clojure's checked cast; the one-byte string of vs/docs/abi.md §Bytes is
;; `vs.core/byte` (MEASURED on chain s6: (byte 233) threw "Value out of range for byte: 233")

(def edge [0 1 127 128 192 193 245 254 255])

(defn- codes [s]
  (mapv (fn [i] (.charCodeAt s i)) (range (.-length s))))

(defn- thrown
  "[:returned] when f returns, else [:thrown <the Throwable's class> <its message>] (vs/docs/abi.md §Exceptions)"
  [f]
  (try (do (f) [:returned]) (catch Exception e [:thrown (:vs-type e) (ex-message e)])))

(defn- round-trip [path s]
  (spit path s)
  (slurp path))

(def all-bytes (apply bytes (map vs.core/byte (range 256))))

;; Integers past i32 are bound here, outside `is`, which quotes its form: on the ValueScript wasm host a quoted number
;; past i32 traps the compile (`(quote 4294967296)`), and so does the constant `(* 1e308 10.0)` — two compiler defects
;; not part of the ABI. The values and their expected bytes are the ABI's.
(def wide [2147483647 2147483648 -2147483648 4294967295 4294967296 1099511627775 4503599627370497
           1152921504606846976 1e20 -1e20])
(def wide-bytes [255 0 0 255 0 255 1 0 0 0])
(defn- times [a b] (* a b))
(def inf (times 1e308 10.0))

(deftest byte-origination
  (testing "every byte value is a one-byte string holding it"
    (is (= (vec (range 256)) (mapv (fn [b] (.charCodeAt (vs.core/byte b) 0)) (range 256))))
    (is (every? (fn [b] (= 1 (.-length (vs.core/byte b)))) (range 256)))
    (is (every? (fn [b] (= [b] (codes (vs.core/byte b)))) edge)))
  (testing "masking, never range-checked: n & 0xFF over every integer"
    (is (= [0] (codes (vs.core/byte 256))))
    (is (= [1] (codes (vs.core/byte 257))))
    (is (= [255] (codes (vs.core/byte -1))))
    (is (= [0] (codes (vs.core/byte -256))))
    (is (= [127] (codes (vs.core/byte -129))))
    (is (= wide-bytes (mapv (fn [n] (.charCodeAt (vs.core/byte n) 0)) wide)))
    (is (every? (fn [n] (= 1 (.-length (vs.core/byte n)))) wide)))
  (testing "an integral double is an integer"
    (is (= [65] (codes (vs.core/byte 65.0))))
    (is (= [5] (codes (vs.core/byte (/ 10 2)))))
    (is (= [3] (codes (vs.core/byte (* 1.5 2)))))
    (is (= [255] (codes (vs.core/byte -1.0)))))
  (testing "anything else is refused: a non-integral number an IllegalArgumentException, nil a NullPointerException,
            any other value a ClassCastException — the message the argument's str"
    (do
      (is (= [:thrown "java.lang.IllegalArgumentException" "1.5"] (thrown (fn [] (vs.core/byte 1.5)))))
      (is (= [:thrown "java.lang.IllegalArgumentException" "-0.5"] (thrown (fn [] (vs.core/byte -0.5)))))
      (is (= [:thrown "java.lang.IllegalArgumentException" "Infinity"] (thrown (fn [] (vs.core/byte inf)))))
      (is (= :thrown (first (thrown (fn [] (vs.core/byte (- inf inf)))))))
      (is (= [:thrown "java.lang.NullPointerException" nil] (thrown (fn [] (vs.core/byte nil)))))
      (is (= [:thrown "java.lang.ClassCastException" "A"] (thrown (fn [] (vs.core/byte "A")))))
      (is (= [:thrown "java.lang.ClassCastException" (str :k)] (thrown (fn [] (vs.core/byte :k))))))))

(deftest bytes-composition
  (testing "no pieces, one piece, empty pieces"
    (is (= "" (bytes)))
    (is (= 0 (.-length (bytes))))
    (is (= [0] (codes (bytes (vs.core/byte 0)))))
    (is (= [7] (codes (bytes "" (vs.core/byte 7) ""))))
    (is (= "" (bytes "" ""))))
  (testing "every direct arity up to eight, verbatim"
    (is (= [0 1] (codes (bytes (vs.core/byte 0) (vs.core/byte 1)))))
    (is (= [0 1 127] (codes (bytes (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 127)))))
    (is (= [0 1 127 128] (codes (bytes (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 127) (vs.core/byte 128)))))
    (is (= [0 1 127 128 192] (codes (bytes (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 127) (vs.core/byte 128) (vs.core/byte 192)))))
    (is (= [0 1 127 128 192 193] (codes (bytes (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 127) (vs.core/byte 128) (vs.core/byte 192) (vs.core/byte 193)))))
    (is (= [0 1 127 128 192 193 245]
           (codes (bytes (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 127) (vs.core/byte 128) (vs.core/byte 192) (vs.core/byte 193) (vs.core/byte 245)))))
    (is (= [0 1 127 128 192 193 245 255]
           (codes (bytes (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 127) (vs.core/byte 128) (vs.core/byte 192) (vs.core/byte 193) (vs.core/byte 245) (vs.core/byte 255))))))
  (testing "a 0x01-led piece is data, joined as it is"
    (is (= [1 97 98] (codes (bytes (vs.core/byte 1) "ab"))))
    (is (= 3 (.-length (bytes (vs.core/byte 1) "ab"))))
    (is (= [97 1 0 98] (codes (bytes "a" (bytes (vs.core/byte 1) (vs.core/byte 0)) "b")))))
  (testing "high-bit-leading sequences, overlong and out-of-range UTF-8 among them"
    (is (= [255 254 120] (codes (bytes (vs.core/byte 255) (vs.core/byte 254) "x"))))
    (is (= [192 128] (codes (bytes (vs.core/byte 192) (vs.core/byte 128)))))
    (is (= [193 191] (codes (bytes (vs.core/byte 193) (vs.core/byte 191)))))
    (is (= [245 128 128 128] (codes (bytes (vs.core/byte 245) (vs.core/byte 128) (vs.core/byte 128) (vs.core/byte 128))))))
  (testing "text and byte pieces mixed: text is its UTF-8 bytes"
    (is (= [195 169 0 97 255] (codes (bytes "é" (vs.core/byte 0) "a" (vs.core/byte 255)))))
    (is (= [226 130 172 1] (codes (bytes (str (char 8364)) (vs.core/byte 1)))))   ;; a char is no string piece (UP1 A1): its text is
    (is (= "abcd" (bytes "ab" "cd"))))
  (testing "apply joins any number of pieces, a leading piece too"
    (is (= "" (apply bytes [])))
    (is (= [9] (codes (apply bytes [(vs.core/byte 9)]))))
    (is (= [9 8] (codes (apply bytes [(vs.core/byte 9) (vs.core/byte 8)]))))
    (is (= [9 8 7] (codes (apply bytes [(vs.core/byte 9) (vs.core/byte 8) (vs.core/byte 7)]))))
    (is (= [9 8 7 6 5] (codes (apply bytes [(vs.core/byte 9) (vs.core/byte 8) (vs.core/byte 7) (vs.core/byte 6) (vs.core/byte 5)]))))
    (is (= [9 8 7 6 5] (codes (apply bytes (vs.core/byte 9) [(vs.core/byte 8) (vs.core/byte 7) (vs.core/byte 6) (vs.core/byte 5)]))))
    (is (= (vec (range 256)) (codes all-bytes)))
    (is (= 300 (count (apply bytes (repeat 300 (vs.core/byte 255))))))
    (is (= 16000 (count (apply bytes (repeat 2000 "abcdefgh"))))))
  (testing "a piece that is not a string is refused: nil a NullPointerException, any other value a ClassCastException"
    (is (= [:thrown "java.lang.ClassCastException" "65"] (thrown (fn [] (bytes "a" 65)))))
    (is (= [:thrown "java.lang.NullPointerException" nil] (thrown (fn [] (bytes nil)))))
    (is (= [:thrown "java.lang.ClassCastException" "1"] (thrown (fn [] (apply bytes ["a" 1 "b" "c" "d"])))))))

(deftest readers
  (testing ".-length is the byte count; count is the char count (UP1 A1)"
    (is (= 2 (.-length (bytes (vs.core/byte 0) (vs.core/byte 255)))))
    (is (= 256 (.-length all-bytes)))
    (is (= 2 (.-length (str (char 233)))))
    (is (= 1 (count (str (char 233)))))
    (is (= 256 (count all-bytes))))                          ;; no byte of it begins a UTF-8 sequence: 256 chars
  (testing ".charCodeAt is the byte, 0-255"
    (is (every? (fn [b] (= b (.charCodeAt all-bytes b))) edge))
    (is (= 195 (.charCodeAt (str (char 233)) 0))))
  (testing ".slice slices bytes exactly, through a UTF-8 character too; in a user namespace .substring and subs slice chars (docs/abi.md: the byte view is .slice in every namespace, .substring the JDK's here, c6283)"
    (is (= [2 255] (codes (.slice (bytes (vs.core/byte 1) (vs.core/byte 2) (vs.core/byte 255) (vs.core/byte 0)) 1 3))))
    (is (= [255 0] (codes (.slice (bytes (vs.core/byte 1) (vs.core/byte 2) (vs.core/byte 255) (vs.core/byte 0)) 2 4))))
    (is (= [195] (codes (.slice "é" 0 1))))
    (is (= [169] (codes (.slice "é" 1 2))))
    (is (= "é" (.substring "é" 0 1)))
    (is (= "" (.substring "é" 1)))
    (is (= "é" (subs "é" 0 1)))
    (is (= edge (mapv (fn [b] (.charCodeAt (.slice all-bytes b (inc b)) 0)) edge))))
  (testing "= is byte-for-byte equality"
    (is (= (vs.core/byte 255) (subs (bytes (vs.core/byte 0) (vs.core/byte 255)) 1)))
    (is (= (bytes (vs.core/byte 1) (vs.core/byte 2)) (bytes (vs.core/byte 1) (vs.core/byte 2))))
    (is (not= (vs.core/byte 0) (vs.core/byte 1)))
    (is (not= (bytes (vs.core/byte 1) "a") "a"))))

(deftest writing
  (testing "spit writes a string's bytes verbatim, slurp reads them back"
    (is (every? (fn [b] (= [b] (codes (round-trip "probe_binary_abi.bin" (vs.core/byte b))))) edge))
    (is (= [1 97 98] (codes (round-trip "probe_binary_abi.bin" (bytes (vs.core/byte 1) "ab")))))
    (is (= [0 120] (codes (round-trip "probe_binary_abi.bin" (bytes (vs.core/byte 0) "x")))))
    (is (= all-bytes (round-trip "probe_binary_abi-256.bin" all-bytes)))
    (is (= "" (round-trip "probe_binary_abi.bin" ""))))
  (testing "a payload past the small-string ceiling"
    (let [big (apply bytes (repeat 1500 (bytes (vs.core/byte 1) (vs.core/byte 0) (vs.core/byte 255) "abcde")))]
      (is (= 12000 (.-length big)))
      (is (= big (round-trip "probe_binary_abi-big.bin" big)))))
  (testing "any other value is written as str renders it"
    (is (= "42" (round-trip "probe_binary_abi.bin" 42)))
    (is (= "[1 2]" (round-trip "probe_binary_abi.bin" [1 2])))
    (is (= "" (round-trip "probe_binary_abi.bin" nil)))))

(deftest str-and-char-unchanged
  (is (= "a1:k" (str "a" 1 :k)))
  (is (= "ab" (str 'ab)))
  (is (= "" (str nil)))
  (is (= "A" (str (char 65))))                        ;; a char is its own value class (UP1 A1); its text is UTF-8
  (is (= [195 169] (codes (str (char 233)))))
  (is (= [195 191] (codes (str (char 255))))))

(deftest audit-probes
  (testing "the capability audit's binary rows"
    (is (= 66 (.charCodeAt "ABC" 1)))
    (is (= 5 (count "hello")))
    (is (= "el" (subs "hello" 1 3)))
    (is (= 4 (.-length (apply bytes (repeat 4 (vs.core/byte 0))))))
    (is (= 0 (.charCodeAt (apply bytes (repeat 4 (vs.core/byte 0))) 0))))
  (testing "the rows that were once gaps"
    (is (= [255] (codes (vs.core/byte 255))))
    (is (= "ab" (bytes "a" "b")))
    (is (= 1 (.-length (round-trip "probe_binary_abi.bin" (vs.core/byte 1)))))
    (is (= 3 (.-length (round-trip "probe_binary_abi.bin" (bytes "a" (vs.core/byte 0) "b"))))))
  (testing "a raw file's bytes, written and read back"
    (let [raw (bytes (vs.core/byte 0) (vs.core/byte 255) (vs.core/byte 192) (vs.core/byte 193) (vs.core/byte 1) (vs.core/byte 128))]
      (is (= [0 255 192 193 1 128] (codes (round-trip "probe_binary_abi-raw.bin" raw))))
      (spit "probe_binary_abi-raw2.bin" (slurp "probe_binary_abi-raw.bin"))
      (is (= raw (slurp "probe_binary_abi-raw2.bin"))))))
