(ns vs.toolchain.sha256
  "vs.toolchain.sha256 — the sha256 of a byte string, lowercase hex: the kernel's own digest (kernel/wasm/sha256.vs,
   reached through the `vs.core/rt-crypto-sha256` row of program_runtime.vs, as vs.crypto/sha256 reaches it), which
   hashes a string leaf in place, then its 32 bytes as 64 hex digits. MEASURED (Act 4 U4.1, 2026-10-30): the per-byte
   `.vs` loop this replaces ran 29 KB/s, linear in bytes (296 s for the 8,557,974-byte builder); digests equal to
   `sha256sum`'s." {:vs/lang true}
  (:require [vs.net.bytes :as vb]))

(def ^:private hex-digits "0123456789abcdef")

(def ^:private hex-pairs
  ;; the two hex digits of each byte, built once: a digest's hex is 32 lookups, not 64 subs (MEASURED 2026-11-24:
  ;; the subs cost ~0.25 ms a digest — 3.8 s of records.vs's 15,261 record digests)
  (let [a (make-array 256)]
    (dotimes [b 256]
      (aset a b (str (subs hex-digits (unsigned-bit-shift-right b 4) (+ (unsigned-bit-shift-right b 4) 1))
                     (subs hex-digits (bit-and b 15) (+ (bit-and b 15) 1)))))
    a))

(defn hex-of-digest
  "the 64 lowercase hex digits of a 32-byte digest (the rt-crypto-sha256 row's answer as a byte string)"
  [d]
  (let [out (make-array 32)]
    (loop [i 0]
      (when (< i 32)
        (aset out i (aget hex-pairs (bit-and (.charCodeAt d i) 255)))
        (recur (+ i 1))))
    (apply str out)))

(defn hex
  "the sha256 of the bytes of s, lowercase hex (FIPS 180-4)"
  [s]
  (hex-of-digest (vs.core/rt-crypto-sha256 s)))

(defn hex-of-segments
  "the sha256 of the concatenation of the byte strings segs, lowercase hex: the segments are staged as one
   balanced rope (vs.net.bytes/join — no leaf copy) and hashed by the same kernel row, so the digest equals
   (hex (vs.toolchain.bytes/join-bytes segs)) without materializing the joined leaf. MEASURED 2026-11-27 over
   the records checker's 17,610 records: digest-identical to the joined leaf on every record, at parity in
   time; the eve.crypto byte-vector boundary for the same feed measured 1.8x, so the checker feeds its cut
   segments at this layer (the vendored eve.crypto streaming API serves eve's own consumers)"
  [segs]
  (hex-of-digest (vs.core/rt-crypto-sha256 (vb/join segs))))
