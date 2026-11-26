(ns vs.base.net.bytes
  "vs.base.net.bytes (was vs.net.bytes; the base, retiring — its callers move onto the binary, vs.bin: John's layering and
   U1b, INSPECT-SIMULATOR-PLAN; the public vs.net.bytes is eve.net.bytes's facade) — binary values on this leg, as byte strings (eve's doc/network-atoms/IMPL-PLAN.md §9 A2, measured):
   `count` / `nth` / `subs` see UTF-8 characters, only `.-length` / `.charCodeAt` see bytes, `str` re-encodes binary
   pieces as text and loses bytes; the faithful rows are vs.core/rt-byte (one byte as a string) and vs.core/rt-bytes
   (two byte strings joined). Everything here is built on those two: a balanced join, a byte-string from integers, a
   byte-wise slice, little-endian u32, hex, and a base64 codec whose cost is one small block per byte — not the
   per-byte vectors the earlier vs.net.coordinator codec paid (near 18 KB of slab per decoded byte)." {:vs/lang true})

(defn byte-string?
  "is x a byte string — a string-shaped leaf, whatever its lead byte types it as: the kernel's string form reads a leaf
   whose first byte is ':' as a keyword and one whose first byte is 0x01 as a symbol (IMPL-PLAN.md §9 A8 (a)), so a
   block image that starts with the HAMT node tag 0x01 is a byte string that answers `string?` false (measured
   2026-10-16: a {:n 1} node image typed clojure.lang.Symbol). A byte vector (a sequence of 0..255) is not one"
  [x]
  (or (string? x) (symbol? x) (keyword? x)))

(defn len "the number of bytes" [s] (.-length s))
(defn at "the byte at i" [s i] (.charCodeAt s i))

(defn- join-range [pieces from to]
  (let [k (- to from)]
    (cond (<= k 0) ""
          (= k 1) (nth pieces from)
          :else (let [h (+ from (quot k 2))]
                  (vs.core/rt-bytes (join-range pieces from h) (join-range pieces h to))))))

(defn join
  "the byte string of the vector of byte strings `pieces`, joined in order (a balanced tree of rt-bytes over index
   ranges of the one vector — a subvec per level copied the vector: measured 720 wasm pages, ~46 MB, to join the 2,000
   one-byte pieces of a 2 KB blob, against 0 this way; IMPL-PLAN.md §9 A9 (k))"
  [pieces]
  (let [v (if (vector? pieces) pieces (vec pieces))]
    (join-range v 0 (count v))))

(defn u8 "one byte" [n] (vs.core/rt-byte (bit-and n 255)))

(def ^:private -tables
  "[the 256 one-byte strings, the 256 two-character lower-case hex texts], byte b at index b — built on first use (a
   top-level def's init runs as the compiler evaluates it; vs.crypto's -byte-strs are built the same way). The rows
   below write them into ONE leaf (vs.core/rt-strleaf + rt-strput: the kernel copies a piece's bytes in place) instead
   of a vector of pieces and a join tree: MEASURED 2026-10-26 (a chat app's CPU profiles),
   of-ints 8–19 ms of each chat post on each side, most of it the vector the pieces were collected
   in — every vector block is sealed with its SHA-256 as it is built"
  (atom nil))

(defn- -table [k]
  (nth (or (deref -tables)
           (reset! -tables [(mapv (fn [b] (vs.core/rt-byte b)) (range 256))
                            (mapv (fn [b] (str (.charAt "0123456789abcdef" (quot b 16))
                                               (.charAt "0123456789abcdef" (mod b 16))))
                                  (range 256))]))
       k))

(defn of-ints
  "the byte string of a sequence of integers, each taken mod 256 (0..255 as given)"
  [v]
  (let [v (if (vector? v) v (vec v))
        n (count v)]
    (if (zero? n)
      ""
      (let [t (-table 0)
            out (vs.core/rt-strleaf n)]
        (loop [i 0]
          (when (< i n)
            (vs.core/rt-strput out i (nth t (bit-and (nth v i) 255)))
            (recur (inc i))))
        (vs.core/rt-strleaf-done out)))))   ;; V17: sealed by its builder

(defn ints "the bytes as a vector of 0..255" [s]
  (let [n (len s)]
    (loop [i 0 acc (transient [])]
      (if (< i n) (recur (inc i) (conj! acc (at s i))) (persistent! acc)))))

(defn slice
  "the bytes [from, to) of s, a byte string"
  [s from to]
  (join (mapv (fn [i] (vs.core/rt-byte (at s i))) (range from (min to (len s))))))

(defn u32le "the four little-endian bytes of n (mod 2^32)" [n]
  (join [(u8 n) (u8 (bit-shift-right n 8)) (u8 (bit-shift-right n 16)) (u8 (bit-shift-right n 24))]))

(defn read-u32le "the unsigned little-endian u32 at off" [s off]
  (+ (at s off) (* 256 (at s (+ off 1))) (* 65536 (at s (+ off 2))) (* 16777216 (at s (+ off 3)))))

(defn read-i32le "the signed little-endian i32 at off" [s off]
  (let [u (read-u32le s off)] (if (>= u 2147483648) (- u 4294967296) u)))

(def ^:private HEX "0123456789abcdef")
(def ^:private HEXV (zipmap (map (fn [i] (.charCodeAt HEX i)) (range 16)) (range 16)))
(def ^:private HEXV-UP (zipmap (map (fn [i] (.charCodeAt "0123456789ABCDEF" i)) (range 16)) (range 16)))

(defn hex-at
  "the lower-case hex text of the n bytes of s at off — read in place, no slice built (a slice is one small block per
   byte, IMPL-PLAN.md §9 A2; the walker reads every slot's band this way), written into one leaf as of-ints is"
  [s off n]
  (if (<= n 0)
    ""
    (let [t (-table 1)
          out (vs.core/rt-strleaf (* 2 n))]
      (loop [i 0]
        (when (< i n)
          (vs.core/rt-strput out (* 2 i) (nth t (at s (+ off i))))
          (recur (inc i))))
      (vs.core/rt-strleaf-done out))))   ;; V17: sealed by its builder

(defn hex "the lower-case hex text of the bytes" [s] (hex-at s 0 (len s)))

(defn zero-at? "are the n bytes of s at off all zero" [s off n]
  (loop [i off] (cond (>= i (+ off n)) true (zero? (at s i)) (recur (inc i)) :else false)))

(defn unhex "the bytes of hex text (either case)" [h]
  (let [v (fn [c] (let [x (get HEXV c)] (if (nil? x) (get HEXV-UP c) x)))
        n (quot (len h) 2)]
    (join (mapv (fn [i] (vs.core/rt-byte (+ (* 16 (v (at h (* 2 i)))) (v (at h (+ 1 (* 2 i))))))) (range n)))))

;; ── base64 (RFC 4648; `-` `_` read too; every other character outside the alphabet skipped on decode) ───────────
(def ^:private B64 "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
(def ^:private B64V (merge (zipmap (map (fn [i] (.charCodeAt B64 i)) (range 64)) (range 64)) {45 62 95 63}))

(def ^:private ENC-SLICE 61440)   ;; bytes: a multiple of 3, so the slices' texts concatenate to the whole's
(def ^:private DEC-SLICE 81920)   ;; characters: a multiple of 4, the 61,440 bytes of a clean text

(defn- group-b64
  "the 4 base64 characters of the 1-3 bytes of s at i (n its length), '=' padded (RFC 4648 §4)"
  [s i n]
  (let [r (- n i)
        b0 (at s i)
        b1 (if (> r 1) (at s (+ i 1)) 0)
        b2 (if (> r 2) (at s (+ i 2)) 0)
        c0 (bit-shift-right b0 2)
        c1 (bit-or (bit-shift-left (bit-and b0 3) 4) (bit-shift-right b1 4))
        c2 (bit-or (bit-shift-left (bit-and b1 15) 2) (bit-shift-right b2 6))
        c3 (bit-and b2 63)]
    (str (.charAt B64 c0) (.charAt B64 c1)
         (if (> r 1) (.charAt B64 c2) "=")
         (if (> r 2) (.charAt B64 c3) "="))))

(defn- slice-b64
  "the base64 text of the byte string s by the kernel's encoder (vs.core/rt-b64-encode: eve_page_b64_chunk over its
   flat bytes); a string the row does not take (it answers nil for a value below the slab header) by its groups"
  [s]
  (or (vs.core/rt-b64-encode s)
      (let [n (len s)] (join (mapv (fn [i] (group-b64 s i n)) (range 0 n 3))))))

(defn to-b64
  "the base64 text of the byte string s (the standard alphabet, '=' padded): the kernel's encoder over 61,440-byte
   slices (vs.core/rt-ssub), whose texts concatenate to the whole's. The codec it replaced built one 4-character string
   a 3-byte group and faulted on a 4-5 MiB body (B0 2:10 PM ET 2026-10-24: B3's run 3, B4's pp-build3)"
  [s]
  (let [n (len s)]
    (cond (zero? n) ""
          (<= n ENC-SLICE) (slice-b64 s)
          :else (join (mapv (fn [a] (slice-b64 (vs.core/rt-ssub s a (min n (+ a ENC-SLICE))))) (range 0 n ENC-SLICE))))))

(defn- decode-chars
  "RFC 4648's reading, a character at a time: every character outside both alphabets skipped ('=' and whitespace
   included), the bits past the last whole byte dropped"
  [s]
  (let [n (len s)]
    (loop [i 0 acc 0 bits 0 pieces (transient [])]
      (if (>= i n)
        (join (persistent! pieces))
        (let [v (get B64V (at s i))]
          (if (nil? v)
            (recur (inc i) acc bits pieces)
            (let [acc (bit-or (bit-shift-left acc 6) v) bits (+ bits 6)]
              (if (>= bits 8)
                (let [bits (- bits 8)]
                  (recur (inc i) (bit-and acc (dec (bit-shift-left 1 bits))) bits
                         (conj! pieces (vs.core/rt-byte (bit-and (bit-shift-right acc bits) 255)))))
                (recur (inc i) acc bits pieces)))))))))

(defn- kernel-tail
  "the kernel decoder's bytes for the last slice t, or nil when they could differ from decode-chars': the row
   (vs.core/rt-b64-decode: eve_b64_decode) answers nil for a character outside both alphabets that is not whitespace,
   and stops at the first '='. Its answer is taken when its length is that of every character before the trailing '='
   and whitespace being in the alphabet — then it read the same characters decode-chars reads"
  [t]
  (let [e (loop [e (len t)] (if (and (pos? e) (<= (at t (dec e)) 32)) (recur (dec e)) e))
        p (cond (and (>= e 2) (= 61 (at t (- e 1))) (= 61 (at t (- e 2)))) 2
                (and (>= e 1) (= 61 (at t (- e 1)))) 1
                :else 0)
        r (vs.core/rt-b64-decode t)]
    (when (and (some? r) (= (len r) (quot (* 6 (- e p)) 8))) r)))

(defn from-b64
  "the byte string base64 text names (RFC 4648, the standard and the URL alphabets; every other character skipped, '='
   and whitespace included); nil is empty. A clean text — every 81,920-character slice but the last all alphabet, the
   last alphabet, then '=' padding and whitespace — is read by the kernel's decoder slice by slice (vs.core/rt-ssub,
   vs.core/rt-b64-decode), which reads it exactly as decode-chars does; any other text by decode-chars, as before. The
   per-character codec faulted on a 4-5 MiB body (B0 2:10 PM ET 2026-10-24)"
  [t]
  (let [s (if (nil? t) "" t)
        n (len s)]
    (if (zero? n)
      ""
      (let [parts (loop [a 0 acc []]
                    (if (>= a n)
                      acc
                      (let [z (min n (+ a DEC-SLICE))
                            piece (if (and (zero? a) (= z n)) s (vs.core/rt-ssub s a z))
                            r (if (= z n)
                                (kernel-tail piece)
                                (let [r (vs.core/rt-b64-decode piece)] (when (and (some? r) (= (len r) ENC-SLICE)) r)))]
                        (if (nil? r) nil (recur z (conj acc r))))))]
        (if (some? parts) (join parts) (decode-chars s))))))
