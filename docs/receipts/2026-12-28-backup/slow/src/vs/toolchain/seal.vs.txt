(ns vs.toolchain.seal
  "The seal: a module's symbol table image (its own `symtab -` output) sealed beside it as `<stem>.symtab`, and the
   checks a sealed sidecar must pass (vs/docs/abi.md) — the symtab tool's seal and verify (vs/toolchain/symtab.vs),
   with §4.5's module digest. Reading a table's rows is vs.toolchain.symtab's.

   The sidecar: `VSYMSEAL` · version u32 (1) · the module's size u32 · its sha256 (32 bytes) · the image's size u32 ·
   the image. The image: a 192-byte header (magic `VSYM`, version, flags 1 gen-0 · 2 probe, image size, nrows, rows
   off, nalias, alias off, pool off, pool size, nfunc, nimp, ntype, own segment, digest lo/hi @56, …), then 24-byte rows
   (key off u32 · key len u16 · kind u8 · n u8 · funcidx i32 · typeidx u16 · params u8 · sig u8 · flags u32 · extra
   u32) and the pool their keys point into.

   Every reader here takes its bytes as a binary (the core's value) or a byte string: a binary is read through ONE
   string view (`view`; the core has no binary sub-range row yet), in place. `seal-bytes` and `module-digest` answer
   byte strings: their callers write them through the file arms (wasi/path-write takes a string)."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]))

(defn- view "a binary's one string view (rt-bin-str, one copy); a byte string as it is" [x]
  (if (binary? x) (vs.core/rt-bin-str x) x))

(defn flag-names
  "the table flags by name: `gen-0`, `probe`, joined by `+`; `none` when neither is set"
  [flags]
  (let [ns (concat (if (= 1 (bit-and flags 1)) ["gen-0"] []) (if (= 2 (bit-and flags 2)) ["probe"] []))]
    (if (empty? ns) "none" (apply str (interpose "+" ns)))))

;; ── the image ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn image-refusal
  "nil when img (a binary or a byte string) is a table image (`VSYM`, version 1, its header's size its own); else the
   reason it is refused"
  [x]
  (let [img (view x)]
    (cond
      (or (< (vs.core/byte-count img) 192) (not= (vs.core/byte-subs img 0 4) "VSYM")) "not a vs-symtab image (no VSYM magic)"
      (not= (b/u32-at img 4) 1) (str "vs-symtab version " (b/u32-at img 4) " is not 1")
      (not= (b/u32-at img 12) (vs.core/byte-count img)) (str "the image is " (vs.core/byte-count img) " B, its header says " (b/u32-at img 12))
      :else nil)))

(defn image-flags [img] (b/u32-at (view img) 8))
(defn image-rows [img] (b/u32-at (view img) 16))

;; ── the sidecar ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- hex-value [c] (if (<= c 57) (- c 48) (- c 87)))

(defn hex-bytes
  "the 32 bytes a sha256's 64 lowercase hex digits spell"
  [h]
  (b/bytes-of-ints (map (fn [i] (+ (* 16 (hex-value (.charCodeAt h (* 2 i)))) (hex-value (.charCodeAt h (inc (* 2 i))))))
                        (range 32))))

(defn bytes-hex [s] (apply str (map (fn [i] (wasm/hex2 (.charCodeAt s i))) (range (vs.core/byte-count s)))))

(defn seal-bytes
  "the sealed sidecar (a byte string) of a module of msize bytes whose sha256 is sha (hex), holding the table image img
   (a binary or a byte string)"
  [msize sha x]
  (b/init-bytes!)
  (let [img (view x) hdr (b/zeros 52)]
    (b/put-str hdr 0 "VSYMSEAL") (b/put-i32 hdr 8 1) (b/put-i32 hdr 12 msize) (b/put-str hdr 16 (hex-bytes sha))
    (b/put-i32 hdr 48 (vs.core/byte-count img))
    (b/join-bytes [hdr img])))

(defn read-sidecar
  "a sealed sidecar's bytes (a binary or a byte string) -> {:msize :sha256 (hex) :img (a byte string)}; throws the
   reason it is refused (no `VSYMSEAL`, another version, a size its header does not say)"
  [path x]
  (let [s (view x)]
    (when (or (< (vs.core/byte-count s) 52) (not= (vs.core/byte-subs s 0 8) "VSYMSEAL"))
      (throw (ex-info (str path ": not a sealed sidecar (no VSYMSEAL magic)") {})))
    (when (not= (b/u32-at s 8) 1) (throw (ex-info (str path ": sidecar version " (b/u32-at s 8) " is not 1") {})))
    (let [n (b/u32-at s 48)]
      (when (not= (vs.core/byte-count s) (+ 52 n)) (throw (ex-info (str path ": the sidecar is " (vs.core/byte-count s) " B, its header says 52 + " n) {})))
      {:msize (b/u32-at s 12) :sha256 (bytes-hex (vs.core/byte-subs s 16 48)) :img (vs.core/byte-subs s 52)})))

;; ── the module digest (§4.5): FNV-1a-64 over the type, import, function and code sections' payloads ─────────────

(defn- section-range
  "the content [start end] of the first section with id sid in the module bytes m, or [0 0]"
  [m sid]
  (let [n (vs.core/byte-count m)]
    (loop [p 8]
      (if (>= p n)
        [0 0]
        (let [q (wasm/leb-end m (inc p)) e (+ q (wasm/uleb m (inc p)))]
          (if (= (.charCodeAt m p) sid) [q e] (recur e)))))))

(defn module-digest
  "§4.5's digest of the module bytes x (a binary or a byte string) as its 8 little-endian bytes, a byte string (the
   order the image stores it at 56). The 64-bit
   state is eight byte limbs carried as loop locals (an array write costs slab, a local nothing); one step is h ^= x,
   h *= 2^40 + 0x1b3 (mod 2^64): limb i gains 0x1b3 × limb i and limb i-5, then the carries. The carries are shifts
   and masks, not `quot` / `mod` by 256 (the same values: every limb and partial product is non-negative): MEASURED (Act 4
   T-SHIP-P, the 8,557,974-byte builder) 188 s -> 38 s by the tool pair 3967, 210 s -> 35 s by 84f500c1, the same digest"
  [x]
  (let [m (view x) rs (vec (mapcat (fn [sid] (section-range m sid)) [1 2 3 10]))]
    (loop [k 0 p (nth rs 0) e (nth rs 1)
           a0 0x25 a1 0x23 a2 0x22 a3 0x84 a4 0xe4 a5 0x9c a6 0xf2 a7 0xcb]
      (cond
        (< p e)
        (let [x0 (bit-xor a0 (.charCodeAt m p))
              r0 (* x0 435)
              r1 (+ (* a1 435) (unsigned-bit-shift-right r0 8))
              r2 (+ (* a2 435) (unsigned-bit-shift-right r1 8))
              r3 (+ (* a3 435) (unsigned-bit-shift-right r2 8))
              r4 (+ (* a4 435) (unsigned-bit-shift-right r3 8))
              r5 (+ (* a5 435) x0 (unsigned-bit-shift-right r4 8))
              r6 (+ (* a6 435) a1 (unsigned-bit-shift-right r5 8))
              r7 (+ (* a7 435) a2 (unsigned-bit-shift-right r6 8))]
          (recur k (inc p) e (bit-and r0 255) (bit-and r1 255) (bit-and r2 255) (bit-and r3 255) (bit-and r4 255) (bit-and r5 255) (bit-and r6 255) (bit-and r7 255)))
        (< k 3)
        (recur (inc k) (nth rs (* 2 (inc k))) (nth rs (inc (* 2 (inc k)))) a0 a1 a2 a3 a4 a5 a6 a7)
        :else
        (do (b/init-bytes!) (b/bytes-of-ints [a0 a1 a2 a3 a4 a5 a6 a7]))))))

(defn digest-hex
  "8 little-endian digest bytes as a digest prints: 16 hex digits, most significant first"
  [d]
  (apply str (map (fn [i] (wasm/hex2 (.charCodeAt d (- 7 i)))) (range 8))))
