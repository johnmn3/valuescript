(ns crypto-xxh3-row-test
  "The kernel's XXH3-128 row, vs.core/rt-crypto-xxh3-128 (program_runtime.vs rt_crypto_xxh3_128, the sha256 row's
   shape): the 16-byte digest, big-endian high 64 bits first — the network atom's block ADDRESS (eve
   doc/network-atoms/WIRE.md §5, the v2 wire, operator decision 2026-12-07). A binary in, a binary out; a byte string
   in, a byte string out. The expected digests are xxhash's (the kernel's own vectors, xxhash.vs:23-24) and a
   pure-Python XXH3-128 (atom.broker atom-broker/services/atom-broker/test/hosts/xxh3_128.py, checked against eve on
   lengths 0-5000); each also equals eve's portable eve.net.xxh3, which the row replaces on VS (MEASURED 2026-12-08,
   the wasmtime leg: 6.4-7.0 ms a call on 300 bytes)."
  (:require [clojure.test :refer [deftest is]]
            [vs.base.net.bytes :as nb]
            [eve.net.xxh3 :as px]))

(defn- hex [x] (nb/hex (if (binary? x) (vs.core/rt-bin-str x) x)))
(defn- pattern [n] (map (fn [i] (mod (* 31 i) 256)) (range n)))
(def BYTES (binary (vs.core/rt-b64-decode "aMOpbGxv/wA=")))   ; 68 c3 a9 6c 6c 6f ff 00

(deftest the-row-answers-xxh3-128
  (is (= "06b05ab6733a618578af5f94892f3950" (hex (vs.core/rt-crypto-xxh3-128 "abc"))) "xxhash.vs:24, a byte string")
  (let [d (vs.core/rt-crypto-xxh3-128 BYTES)]
    (is (binary? d) "a binary in, a binary out")
    (is (= 16 (count d)))
    (is (= "1a24ae65e3d13203d6abbebad307c658" (hex d)))
    (is (= (hex d) (hex (vs.core/rt-crypto-xxh3-128 (vs.core/rt-bin-str BYTES)))) "the same bytes as a byte string"))
  (is (= "320613493e6e923ca880f8420d0185ca" (hex (vs.core/rt-crypto-xxh3-128 (apply binary (pattern 300)))))
      "129..240 bytes: the mid-size path")
  (is (= "f6e945758ea543410a7cfc99058d2466" (hex (vs.core/rt-crypto-xxh3-128 (apply binary (pattern 1129)))))
      "past 240 bytes: the long path, stripes across a block"))

(deftest the-row-is-eve-portable-xxh3
  (doseq [n [0 1 3 4 8 9 16 17 128 129 240 241 1024 1025 4096]]
    (let [v (vec (pattern n))]
      ;; px/xxh3-128 answers a vector of 0..255, which nb/hex (a byte string's .charCodeAt) does not read: its hex twin
      (is (= (px/xxh3-128-hex v) (hex (vs.core/rt-crypto-xxh3-128 (apply binary v))))
          (str n " bytes: the kernel row and eve.net.xxh3")))))
