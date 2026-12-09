(ns vs-bin-test
  "vs.bin, the public bytes API over the B1 binary (docs/binary-native.md §7; U1b inventory item 4: hex, unhex, to-b64,
   from-b64, join and u32le called nil or refused a binary before 49709b0b53 / c4935a4412, with no test). Every
   operation over bytes >= 0x80; expected values are Python's bytes.hex / base64 / struct.pack('<I') over the same
   bytes. join is a byte join: a 0x01 lead byte and a split surrogate pair (ED A0 80 | ED B0 80) cross it verbatim,
   where `str` (a text join) would drop or rewrite them."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.bin :as bin]
            [vs.net.bytes :as nb]))

(def B (bin/from-b64 "aMOpbGxv/wA="))   ; 68 c3 a9 6c 6c 6f ff 00

(deftest vs-bin-codecs
  (is (binary? B) "from-b64 answers a binary")
  (is (= 8 (bin/len B)))
  (is (= "68c3a96c6c6fff00" (bin/hex B)) "bytes.hex")
  (is (= "aMOpbGxv/wA=" (bin/to-b64 B)) "base64.b64encode")
  (is (= B (bin/unhex "68C3A96C6C6FFF00")) "unhex, either case")
  (is (binary? (bin/unhex "00ff")))
  (is (= "" (bin/hex (bin/from-b64 ""))))
  (is (= "c3a9" (bin/hex-at B 1 2)) "hex-at reads in place"))

(deftest vs-bin-bytes
  (is (= 255 (bin/at B 6)) "at: unsigned")
  (is (= 255 (bin/ubyte B 6)))
  (is (= -1 (nth B 6)) "nth: signed, as Clojure reads a byte[]")
  (is (= [104 195 169 108 108 111 255 0] (bin/ints B)))
  (is (= B (bin/of-ints [104 195 169 108 108 111 -1 256])) "of-ints takes each mod 256")
  (is (= "a96c6c" (bin/hex (bin/slice B 2 5))))
  (is (= "ff00" (bin/hex (bin/slice B 6))))
  (is (= "" (bin/hex (bin/slice B 5 2))) "an empty cut")
  (is (bin/zero-at? B 7 1))
  (is (not (bin/zero-at? B 6 2)))
  (is (bin/bin? B))
  (is (identical? B (bin/of-bytes B)) "on VS a host byte array IS a binary")
  (is (identical? B (bin/->bytes B))))

(deftest vs-bin-eve
  ;; eve's byte API takes eve.bin's Bin since eve's U2 (2026-12-09): vs.bin/eve views a B1 as one, ->bytes answers the B1
  ;; under it, and every vs.bin operation reads either
  (let [e (bin/eve B)]
    (is (bin/bin? e))
    (is (not (binary? e)) "eve's Bin, not the core's B1")
    (is (identical? e (bin/eve e)) "eve's binary as itself")
    (is (nil? (bin/eve nil)))
    (is (= 8 (bin/len e)) "the length from eve.bin's field (count is no size of a Bin on VS)")
    (is (identical? B (bin/->bytes e)) "a whole view: the B1 it views, no copy")
    (is (= "68c3a96c6c6fff00" (bin/hex e)))
    (is (= 255 (bin/ubyte e 6)))
    (is (= "a96c6c" (bin/hex (nb/slice e 2 5))) "a part view: the kernel's cut of the viewed bytes")
    (is (= (bin/slice B 2 5) (bin/->bytes (nb/slice e 2 5))))
    (is (= "68c3a96c6c6fff00" (nb/hex (bin/eve [104 195 169 108 108 111 255 0]))) "a sequence of 0..255 made eve's binary")))

(deftest vs-bin-words
  (is (= "efbeadde" (bin/hex (bin/u32le 3735928559))) "struct.pack('<I', 0xdeadbeef)")
  (is (= "ffffffff" (bin/hex (bin/u32le -1))) "mod 2^32")
  (is (= 3735928559 (bin/read-u32le (bin/u32le 3735928559) 0)))
  (is (= -1 (bin/read-i32le (bin/unhex "ffffffff") 0)))
  (is (= "02" (bin/hex (bin/u8 258))) "u8: one byte, mod 256"))

(deftest vs-bin-join
  (testing "a byte join"
    (is (= "68c3a96c6c6fff00010203" (bin/hex (bin/join [B (bin/of-ints [1 2]) (bin/of-ints [3])]))))
    (is (binary? (bin/join [])))
    (is (= 0 (bin/len (bin/join []))))
    (is (= "0102" (bin/hex (bin/join [(bin/of-ints [1]) (bin/of-ints [2])]))) "a 0x01 lead byte is kept")
    (is (= "eda080edb080" (bin/hex (bin/join [(bin/unhex "eda080") (bin/unhex "edb080")])))
        "a split surrogate pair crosses verbatim")))

(deftest vs-bin-compare
  (is (= -1 (bin/compare (bin/unhex "7f") (bin/unhex "80"))) "unsigned")
  (is (= 1 (bin/compare (bin/unhex "ff") (bin/unhex "00ff"))))
  (is (= -1 (bin/compare (bin/unhex "00") (bin/unhex "0000"))) "a shorter run first")
  (is (= 0 (bin/compare B (bin/unhex "68c3a96c6c6fff00")))))
