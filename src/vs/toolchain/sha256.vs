(ns vs.toolchain.sha256
  "vs.toolchain.sha256 — the sha256 of a binary (the core's value) or a byte string, lowercase hex: the kernel's own
   digest (kernel/wasm/sha256.vs, reached through the `vs.core/rt-crypto-sha256` row of program_runtime.vs, as
   vs.crypto/sha256 reaches it), which hashes a string leaf or a binary in place (a binary's digest is a binary: its
   32 bytes are read through one view), then its 32 bytes as 64 hex digits. MEASURED (Act 4 U4.1, 2026-10-30): the
   per-byte `.vs` loop this replaces ran 29 KB/s, linear in bytes (296 s for the 8,557,974-byte builder); digests
   equal to `sha256sum`'s." {:vs/lang true})

(def ^:private hex-digits "0123456789abcdef")

(def ^:private hex-pairs
  ;; the two hex digits of each byte, built once: a digest's hex is 32 lookups, not 64 subs (MEASURED 2026-11-24:
  ;; the subs cost ~0.25 ms a digest — 3.8 s of records.vs's 15,261 record digests)
  (let [a (make-array 256)]
    (dotimes [b 256]
      (aset a b (str (subs hex-digits (unsigned-bit-shift-right b 4) (+ (unsigned-bit-shift-right b 4) 1))
                     (subs hex-digits (bit-and b 15) (+ (bit-and b 15) 1)))))
    a))

(defn hex
  "the sha256 of the bytes of s (a binary or a byte string), lowercase hex (FIPS 180-4)"
  [s]
  ;; the digits joined by a loop, not (apply str …): member code passes no fn of core as a value (vs.cost.infer's kit
  ;; header says why; MEASURED on pair P4 of ts/unit-7, 2026-12-14: `(reduce + …)` in vs.meter.schedule stopped
  ;; `WALLED(run: form 49 +)`)
  (let [d (vs.core/rt-crypto-sha256 s) d (if (binary? d) (vs.core/rt-bin-str d) d)]
    (loop [i 0 acc ""]
      (if (< i 32)
        (recur (+ i 1) (str acc (aget hex-pairs (bit-and (.charCodeAt d i) 255))))
        acc))))
