(ns vs.bin
  "vs.bin — THE BINARY, the one public bytes API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1, rows L6/L8,
   §Bytes): a run of bytes as a value of its own — eve.bin's Bin, FORMAT-V1's 0x28 scalar, the same value on every eve
   host — over ValueScript's own binary, the core's `binary` (B1, binary-native.md §7), which is the host's byte array
   here (eve's flat-io adapter: on VS, eve's host bytes are B1 binaries).

     count / nth (signed) / seq       the core's, on a binary
     (ubyte b i)                      the byte at i, unsigned
     (slice b from [to])              another view of the same bytes, no copy
     (compare a b)                    unsigned lexicographic, a shorter run first
     (of-bytes bs) (->bytes b)        the edges: a host byte array (a B1 binary here) in, one copy; out, the B1
     (eve b)                          b as eve's binary (eve.bin's Bin over the B1, no copy): what eve's byte API takes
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
            [vs.base.bin :as vb]))   ; VS's own binary operations (the layering: the facade over eve and vs.base)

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
(defn ubyte "the byte at i of binary x, unsigned 0..255" [x i] (if (binary? x) (binary-ubyte x i) (b/ubyte x i)))
(defn of-bytes "the binary of host bytes bs — on VS the host's bytes ARE binaries: itself" [bs] (if (binary? bs) bs (b/of-bytes bs)))
(defn ->bytes
  "binary x as the core's binary (B1) — a B1 itself; eve's Bin over a B1 chunk (eve's flat-io chunk on VS is one) the
   chunk when the Bin views all of it, else the kernel's cut of the viewed bytes (one copy); a Bin viewing a domain's
   block its bytes copied once. (eve.bin/->bytes answers eve.encoding's byte array, which is no B1: the vs.base.bin
   operations below read B1s.)"
  [x]
  (cond (binary? x) x
        (b/bin? x) (let [c (.-c x) off (.-off x) n (b/length x)]
                     (if (binary? c)
                       (if (and (zero? off) (= n (count c))) c (vs.core/rt-bin-sub c off (+ off n)))
                       (binary (b/->bytes x))))
        :else (b/->bytes x)))
(defn eve
  "binary x as eve's binary (eve.bin's Bin), what eve.net, eve.crypto and eve.aegis take and answer since eve's U2
   (2026-12-09: no vector of 0..255 crosses eve's byte API): a B1 viewed in place (no copy), eve's Bin as itself; nil
   as nil"
  [x]
  (cond (nil? x) nil
        (b/bin? x) x
        :else (let [x (if (binary? x) x (vb/bin x))] (b/view-bytes x 0 (count x)))))

;; the binary's operations: vs.base.bin's (VS's own, no eve) over the core binary; an eve Bin through ->bytes
(defn len "the number of bytes of binary x" [x] (if (binary? x) (count x) (b/length x)))
(defn at "the byte at i of binary x, unsigned 0..255" [x i] (ubyte x i))
(defn slice "the binary of bytes [from, to) of x" ([x from] (slice x from (len x))) ([x from to] (vb/slice (->bytes x) from to)))
(defn compare "-1 / 0 / 1: binary a against binary b, unsigned lexicographic, a shorter run first on a common prefix" [a b]
  (vb/compare (->bytes a) (->bytes b)))
(defn hex "lower-case hex text of binary x" [x] (vb/hex (->bytes x)))
(defn hex-at "the lower-case hex text of the n bytes of binary x at off, read in place" [x off n] (vb/hex-at (->bytes x) off n))
(defn unhex "the binary of hex text h (either case)" [h] (vb/unhex h))
(defn to-b64 "base64 text of binary x" [x] (vb/to-b64 (->bytes x)))
(defn from-b64 "the binary of base64 text s" [s] (vb/from-b64 s))
(defn join "one binary of the binaries xs, in order (one copy)" [xs] (vb/join (mapv (fn [x] (if (binary? x) x (->bytes x))) xs)))
(defn of-ints "the binary of a sequence of integers, each taken mod 256" [v] (vb/of-ints v))
(defn ints "the bytes of binary x as a vector of 0..255" [x] (vb/ints (->bytes x)))
(defn u8 "one byte, as a binary" [n] (vb/u8 n))
(defn u32le "the four little-endian bytes of n (mod 2^32), as a binary" [n] (vb/u32le n))
(defn read-u32le "the unsigned little-endian u32 at off of binary x" [x off] (vb/read-u32le (->bytes x) off))
(defn read-i32le "the signed little-endian i32 at off of binary x" [x off] (vb/read-i32le (->bytes x) off))
(defn zero-at? "are the n bytes of binary x at off all zero" [x off n] (vb/zero-at? (->bytes x) off n))
