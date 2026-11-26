(ns vs.bin
  "vs.bin — THE BINARY, the one public bytes API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1, rows L6/L8,
   §Bytes): a run of bytes as a value of its own — eve.bin's Bin, FORMAT-V1's 0x28 scalar, the same value on every eve
   host — over ValueScript's own binary, the core's `binary` (B1, binary-native.md §7), which is the host's byte array
   here (eve's flat-io adapter: on VS, eve's host bytes are B1 binaries).

     count / nth (signed) / seq       the core's, on a binary
     (ubyte b i)                      the byte at i, unsigned
     (slice b from [to])              another view of the same bytes, no copy
     (compare a b)                    unsigned lexicographic, a shorter run first
     (of-bytes bs) (->bytes b)        the edges: a host byte array (a B1 binary here) in, one copy; out, one copy
     (view c off n) (own b) (run b)   eve.bin's views, the escape copy, the run a writer copies
     (hex b) (unhex s)                lower-case hex text ⇄ a binary
     (to-b64 b) (from-b64 s)          base64 text ⇄ a binary
     (join bs)                        one binary of the binaries bs, in order
     (u32le n) (read-u32le b off)     a little-endian u32 as 4 bytes; the u32 at off

   What vs.net.bytes offered over byte strings (the workaround before the binary: its own ns doc) is here over
   binaries; vs.net.bytes's callers move to this namespace (§Bytes). A program names vs.bin, never eve.bin."
  (:refer-clojure :exclude [compare])
  (:require [eve.bin :as b]
            [eve.encoding :as enc]))

;; eve.bin
(def bin? b/bin?)
(def ubyte b/ubyte)
(def view b/view)
(def view-bytes b/view-bytes)
(def slab-view b/slab-view)
(def slab-view? b/slab-view?)
(def pin-of b/pin-of)
(def pinned b/pinned)
(def ->bytes b/->bytes)
(def of-bytes b/of-bytes)
(def own b/own)
(def run b/run)
(def slice b/slice)
(def scalar-bytes b/scalar-bytes)
(def compare b/compare)

;; what vs.net.bytes offered, over binaries (eve.encoding's codec slot: the host's own hex and base64)
(defn hex "lower-case hex text of binary x" [x] (enc/bytes->hex (b/->bytes x)))
(defn unhex "the binary of hex text h (either case)" [h] (b/of-bytes (enc/hex->bytes h)))
(defn to-b64 "base64 text of binary x" [x] (enc/bytes->b64 (b/->bytes x)))
(defn from-b64 "the binary of base64 text s" [s] (b/of-bytes (enc/b64->bytes s)))
(defn join "one binary of the binaries xs, in order" [xs] (b/of-bytes (apply binary (map b/->bytes xs))))
(defn u32le "the four little-endian bytes of n (mod 2^32), as a binary" [n]
  (b/of-bytes (binary (bit-and n 255) (bit-and (bit-shift-right n 8) 255) (bit-and (bit-shift-right n 16) 255)
                      (bit-and (bit-shift-right n 24) 255))))
(defn read-u32le "the unsigned little-endian u32 at off of binary x" [x off]
  (+ (ubyte x off) (* 256 (ubyte x (+ off 1))) (* 65536 (ubyte x (+ off 2))) (* 16777216 (ubyte x (+ off 3)))))
