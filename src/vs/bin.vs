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
   binaries; vs.net.bytes's callers move to this namespace (§Bytes). A program names vs.bin, never eve.bin.

   HOW (re-derived 2026-11-26, U1b): eve.bin's VS host byte type is eve.encoding's array, not the B1 binary, so the
   operations here run on the core's binary directly (binary-ubyte, count, the core's `binary`), reaching the kernel's
   rows through rt-bin-str / rt-bin-of (one copy each) until the rows take binaries (U1b step 2, landing with CP30);
   eve.bin's own API is passed through for eve's Bin values (its codec's, its slabs'). eve.encoding's codec slots are
   the kernel's base64 and a hex table since eve 6ab5ee7d.

     (len b) (at b i)                 the byte count; the byte at i, unsigned
     (of-ints v) (ints b)             a vector of 0..255 ⇄ a binary
     (hex-at b off n) (zero-at? b off n)   the hex of n bytes at off, in place; are they all zero
     (read-i32le b off)               the signed little-endian i32 at off

   With these, vs.bin covers what vs.base.net.bytes offers (U1b inventory: its retirement into this namespace)."
  (:refer-clojure :exclude [compare])
  (:require [eve.bin :as b]
            [vs.base.net.bytes :as nb]))

;; eve.bin, for eve's Bin values (its codec's decodes, its slab views)
(def view b/view)
(def view-bytes b/view-bytes)
(def slab-view b/slab-view)
(def slab-view? b/slab-view?)
(def pin-of b/pin-of)
(def pinned b/pinned)
(def own b/own)
(def run b/run)
(def scalar-bytes b/scalar-bytes)

;; the binary: the core's B1 value (and eve's Bin where eve.bin answers it)
(defn bin? "x is a binary: the core's, or eve's Bin" [x] (or (binary? x) (b/bin? x)))
(defn- bstr [x] (vs.core/rt-bin-str x))           ; the binary's bytes as the kernel rows read them (one copy)
(defn- ofstr [s] (vs.core/rt-bin-of s))           ; a binary of those bytes (one copy)
(defn ubyte "the byte at i of binary x, unsigned 0..255" [x i] (if (binary? x) (binary-ubyte x i) (b/ubyte x i)))
(defn of-bytes "the binary of host bytes bs — on VS the host's bytes ARE binaries: itself" [bs] (if (binary? bs) bs (b/of-bytes bs)))
(defn ->bytes "binary x as host bytes — on VS a binary: itself (eve's Bin: its bytes, one copy)" [x] (if (binary? x) x (b/->bytes x)))
(defn slice "the binary of bytes [from, to) of x" ([x from] (slice x from (count x))) ([x from to] (ofstr (vs.core/rt-ssub (bstr x) from (min to (count x))))))
(defn compare "-1 / 0 / 1: binary a against binary b, unsigned lexicographic, a shorter run first on a common prefix" [a b]
  (let [na (count a) nb* (count b) m (min na nb*)]
    (loop [i 0]
      (if (< i m)
        (let [x (ubyte a i) y (ubyte b i)] (cond (< x y) -1 (> x y) 1 :else (recur (inc i))))
        (cond (< na nb*) -1 (> na nb*) 1 :else 0)))))

;; what vs.net.bytes offered, over binaries
(defn hex "lower-case hex text of binary x" [x] (nb/hex (bstr x)))
(defn unhex "the binary of hex text h (either case)" [h] (ofstr (nb/unhex h)))
(defn to-b64 "base64 text of binary x" [x] (nb/to-b64 (bstr x)))
(defn from-b64 "the binary of base64 text s" [s] (ofstr (nb/from-b64 s)))
(defn join "one binary of the binaries xs, in order" [xs] (apply binary xs))
(defn u32le "the four little-endian bytes of n (mod 2^32), as a binary" [n]
  (binary (bit-and n 255) (bit-and (bit-shift-right n 8) 255) (bit-and (bit-shift-right n 16) 255)
          (bit-and (bit-shift-right n 24) 255)))
(defn read-u32le "the unsigned little-endian u32 at off of binary x" [x off]
  (+ (ubyte x off) (* 256 (ubyte x (+ off 1))) (* 65536 (ubyte x (+ off 2))) (* 16777216 (ubyte x (+ off 3)))))

;; the rest of what vs.base.net.bytes offers (U1b: its retirement into this namespace), on the binary
(defn len "the number of bytes of binary x" [x] (count x))
(defn at "the byte at i of binary x, unsigned 0..255" [x i] (ubyte x i))
(defn of-ints "the binary of a sequence of integers, each taken mod 256" [v] (ofstr (nb/of-ints v)))
(defn ints "the bytes of binary x as a vector of 0..255" [x]
  (let [n (count x)] (loop [i 0 acc (transient [])] (if (< i n) (recur (inc i) (conj! acc (ubyte x i))) (persistent! acc)))))
(def ^:private HEX2 (vec (for [b (range 256)] (str (nth "0123456789abcdef" (quot b 16)) (nth "0123456789abcdef" (mod b 16))))))
(defn hex-at "the lower-case hex text of the n bytes of binary x at off, read in place" [x off n]
  (loop [i off acc (transient [])] (if (< i (+ off n)) (recur (inc i) (conj! acc (nth HEX2 (ubyte x i)))) (apply str (persistent! acc)))))
(defn zero-at? "are the n bytes of binary x at off all zero" [x off n]
  (loop [i off] (cond (>= i (+ off n)) true (zero? (ubyte x i)) (recur (inc i)) :else false)))
(defn read-i32le "the signed little-endian i32 at off of binary x" [x off]
  (let [u (read-u32le x off)] (if (>= u 2147483648) (- u 4294967296) u)))
