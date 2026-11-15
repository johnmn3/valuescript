(ns vs.toolchain.sha256
  "vs.toolchain.sha256 — the sha256 of a byte string, lowercase hex: the kernel's own digest (kernel/wasm/sha256.vs,
   reached through the `vs.core/rt-crypto-sha256` row of program_runtime.vs, as vs.crypto/sha256 reaches it), which
   hashes a string leaf in place, then its 32 bytes as 64 hex digits. MEASURED (Act 4 U4.1, 2026-10-30): the per-byte
   `.vs` loop this replaces ran 29 KB/s, linear in bytes (296 s for the 8,557,974-byte builder); digests equal to
   `sha256sum`'s." {:vs/lang true})

(def ^:private hex-digits "0123456789abcdef")

(defn hex
  "the sha256 of the bytes of s, lowercase hex (FIPS 180-4)"
  [s]
  (let [d (vs.core/rt-crypto-sha256 s) out (make-array 64)]
    (loop [i 0]
      (when (< i 32)
        (let [b (bit-and (.charCodeAt d i) 255)]
          (aset out (* 2 i) (subs hex-digits (unsigned-bit-shift-right b 4) (+ (unsigned-bit-shift-right b 4) 1)))
          (aset out (+ (* 2 i) 1) (subs hex-digits (bit-and b 15) (+ (bit-and b 15) 1))))
        (recur (+ i 1))))
    (apply str out)))
