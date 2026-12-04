;; gaps: TL-01 · constraints: L16/C5
(ns tl-01e-blob-large-payload-test
  "tl-01e blob-large-payload-chunked-roundtrip — a 16 MB deterministic payload
   stores and loads with matching digests: chunked transfer handles large
   payloads with no OOM and no trap on the linked program.

   RED, measured 2026-10-14 on the committed builder (the integration tip 14a2dffdc2): `vs test tl_01e` is
   WALLED(run trap) — and the same trap at 65,536 bytes, 1 MiB and 4 MiB: the frames name `vs.net.s3-sign/-schedule`
   under `vs.net.blob-io/sha256-hex` (blob_io.vs `sha256-hex` hashes through s3-sign's pure-`.vs` SHA-256, whose message
   schedule `conj`s per block with no collector), not the size of the payload alone (round 2, bisected: at 64 KB ONE hash returns; the SECOND `b/sha256Hex` after the round trip ends `out of memory: no memory left in the slab, building a vector` — README of this directory, "tl_01e: the exact red"). The producer fix is L14's file:
   `sha256-hex` over the KERNEL's SHA-256 (`vs.crypto/sha256-hex`, L16 C6, once a builder carries its rows). A second
   defect is this file's own and is fixed here: the first version's fake platform grew a persistent vector with
   `(swap! slab-mem into (repeat size 0))` — a 16 M-element vector copied per write — so the platform is now one
   preallocated array written in place. The payload is the fixture LCG, inlined (this file lives apart from
   tl_fixtures.vs). Carries `;; vs-test-timeout: 300`: the 16 MB round-trip is the heaviest tl-01 test.
   Lives in vs/test-xfail/tests-and-ledgers/ until it is green; then it moves back to vs/test/vs/ (with tl_fixtures)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.net.blob-io :as b]))

;; vs-test-timeout: 300

(defn- prng-byte-string
  "n deterministic pseudo-random bytes (tl_fixtures.vs's LCG) as a byte string, built in 4 KB pieces"
  [seed n]
  (let [piece (fn [s0 k]
                (loop [s s0 i 0 acc []]
                  (if (>= i k)
                    [s (apply str (map (fn [b] (vs.core/byte b)) acc))]
                    (let [s2 (mod (+ (* 1103515245 s) 12345) 2147483648)]
                      (recur s2 (inc i) (conj acc (bit-and (quot s2 65536) 255)))))))]
    (loop [s seed left n pieces []]
      (if (<= left 0)
        (apply str pieces)
        (let [k (min 4096 left) [s2 p] (piece s k)]
          (recur s2 (- left k) (conj pieces p)))))))

;; the platform's memory: ONE array, written in place (allocBlock hands out consecutive offsets)
(def ^:private slab-mem (atom nil))
(def ^:private slab-top (atom 0))

(defn- fake-platform [capacity]
  (reset! slab-mem (make-array capacity))
  (reset! slab-top 0)
  {"allocBlock" (fn [_slab size] (let [off (deref slab-top)] (swap! slab-top + size) off))
   "writeBytes" (fn [_slab off _len bytes]
                  (let [a (deref slab-mem)]
                    (loop [i 0 s (seq bytes)]
                      (when s (aset a (+ off i) (first s)) (recur (inc i) (next s))))))
   "readBytes"  (fn [_slab off _dummy size]
                  (let [a (deref slab-mem)] (mapv (fn [i] (aget a (+ off i))) (range size))))})

(deftest tl-01e-blob-large-payload-chunked-roundtrip
  (testing "16 MB deterministic payload round-trips with matching digests"
    (let [n (* 16 1024 1024)]
      (b/installPlatform (fake-platform n))
      (let [payload (prng-byte-string 2026 n)
            before (b/sha256Hex payload)
            offset (b/loadBlobIntoSlab nil before (seq payload))
            back (b/readBlockBytes nil offset (count payload))]
        (is (= (seq payload) (seq back)) "bytes identical: no truncation")
        (is (= before (b/sha256Hex (apply str back))) "digests match: no corruption")))))
