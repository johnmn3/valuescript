(ns vs.base.bin
  "vs.base.bin — THE BINARY's operations in VS's own implementation (John's layering, 2026-11-26: VS libraries and
   adapters require vs.base.*; programs and tests the vs.* facades — vs.bin re-exports these beside eve.bin's). A run of
   bytes is ValueScript's core `binary` (B1): an immutable value, its count its byte count in every namespace, its byte
   at i (binary-ubyte b i), 0..255. This namespace is what vs.base.net.bytes offered over BYTE STRINGS — the workaround
   from before the binary (U1b, docs/chicory-selfhost/U1b-BYTE-STRINGS-INVENTORY.md) — over the binary, with the same
   names, so a library moves by its require and by handing binaries where it handed byte strings.

   The kernel's rows read a binary in place where they have a binary arm (CP30: the crypto and base64 rows; the block,
   slot and header rows' -bin twins). A byte string still reaching here (a host frame, an older caller) is taken by
   `bin`, one copy at the edge.

     (bin x)                     x as a binary: a binary itself; a byte string's bytes; a vector of 0..255; nil empty
     (len b) (at b i)            the byte count; the byte at i, 0..255
     (of-ints v) (ints b)        a sequence of integers (each mod 256) ⇄ a binary
     (u8 n) (u32le n)            one byte; four little-endian bytes (mod 2^32)
     (join bs)                   one binary of the binaries (or byte strings) bs, in order
     (slice b from to)           the bytes [from, to) — one kernel cut (rt-bin-sub)
     (read-u32le b off) (read-i32le b off)   the little-endian u32 / i32 at off
     (zero-at? b off n)          are the n bytes at off all zero
     (hex b) (hex-at b off n)    lower-case hex of b; of the n bytes at off, read in place
     (unhex h)                   the binary of hex text (either case)
     (to-b64 b) (from-b64 s)     base64 text ⇄ a binary, the kernel's rows (a character outside the alphabets is skipped)
     (compare a b)               -1 / 0 / 1, unsigned lexicographic, a shorter run first
     (bytes? x)                  is x a binary" {:vs/lang true}
  (:refer-clojure :exclude [compare]))

(defn bytes? "is x a binary" [x] (binary? x))

(defn bin
  "x as a binary: a binary itself; a byte string's bytes (one copy: rt-bin-of); a sequence of 0..255; nil empty"
  [x]
  (cond (nil? x) (binary)
        (binary? x) x
        (string? x) (vs.core/rt-bin-of x)
        (or (symbol? x) (keyword? x)) (vs.core/rt-bin-of x)   ; a byte string whose lead byte types it (':' / 0x01)
        :else (apply binary (map (fn [n] (bit-and n 255)) x))))

(defn len "the number of bytes (a byte string's too: its byte length, not its chars)" [b] (if (string? b) (.-length b) (count b)))
(defn at "the byte at i, 0..255" [b i] (binary-ubyte b i))

(defn of-ints "the binary of a sequence of integers, each taken mod 256" [v]
  (apply binary (map (fn [n] (bit-and n 255)) v)))

(defn ints "the bytes as a vector of 0..255 (a byte string is taken)" [b]
  (let [b (bin b) n (count b)] (loop [i 0 acc (transient [])] (if (< i n) (recur (inc i) (conj! acc (binary-ubyte b i))) (persistent! acc)))))

(defn u8 "one byte, as a binary" [n] (binary (bit-and n 255)))
(defn u32le "the four little-endian bytes of n (mod 2^32), as a binary" [n]
  (binary (bit-and n 255) (bit-and (unsigned-bit-shift-right n 8) 255) (bit-and (unsigned-bit-shift-right n 16) 255)
          (bit-and (unsigned-bit-shift-right n 24) 255)))

(defn- piece [x] (if (binary? x) (vs.core/rt-bin-str x) x))
(defn join
  "one binary of the binaries (or byte strings) bs, in order: ONE copy of the total (the kernel's byte join, pbytes_all,
   behind the core's variadic bytes) — the core's variadic `binary` folds rt-bytes left, a copy of the growing body per
   piece (MEASURED: eve_wire_test's 64 MB pages map trapped encoding through it)"
  [bs]
  ;; one leaf of the total, each piece put once (a user namespace's `bytes` is core.clj's byte-array cast, not the
  ;; language's variadic join)
  (if (empty? bs)
    (binary)
    (let [ps (mapv piece bs)
          out (__vs-rt-strleaf (reduce (fn [a p] (+ a (.-length p))) 0 ps))]
      (reduce (fn [at p] (__vs-rt-strput out at p)) 0 ps)
      (vs.core/rt-bin-of (vs.core/rt-strleaf-done out)))))

(defn slice
  "the bytes [from, to) of b (to clamped to the length): the kernel's rt-bin-sub row (CP31), one copy of those bytes
   only — before it, this copied b whole to a string view per call"
  [b from to]
  (let [b (bin b) to (min to (count b))]
    (if (<= to from) (binary) (vs.core/rt-bin-sub b from to))))

(defn read-u32le "the unsigned little-endian u32 at off" [b off]
  (+ (binary-ubyte b off) (* 256 (binary-ubyte b (+ off 1))) (* 65536 (binary-ubyte b (+ off 2)))
     (* 16777216 (binary-ubyte b (+ off 3)))))
(defn read-i32le "the signed little-endian i32 at off" [b off]
  (let [u (read-u32le b off)] (if (>= u 2147483648) (- u 4294967296) u)))

(defn zero-at? "are the n bytes at off all zero" [b off n]
  (loop [i off] (cond (>= i (+ off n)) true (zero? (binary-ubyte b i)) (recur (inc i)) :else false)))

(def ^:private HEX2
  (let [h "0123456789abcdef"] (vec (for [x (range 256)] (str (subs h (quot x 16) (inc (quot x 16))) (subs h (mod x 16) (inc (mod x 16))))))))
(defn hex-at "the lower-case hex text of the n bytes at off, read in place" [b off n]
  (loop [i off acc (transient [])] (if (< i (+ off n)) (recur (inc i) (conj! acc (nth HEX2 (binary-ubyte b i)))) (apply str (persistent! acc)))))
(defn hex "the lower-case hex text of b" [b] (let [b (bin b)] (hex-at b 0 (count b))))

(defn- hexval [c] (cond (and (>= c 48) (<= c 57)) (- c 48) (and (>= c 97) (<= c 102)) (- c 87) (and (>= c 65) (<= c 70)) (- c 55) :else 0))
(defn unhex "the binary of hex text h (either case)" [h]
  (let [n (quot (.-length h) 2)]
    (loop [i 0 acc (transient [])]
      (if (< i n)
        (recur (inc i) (conj! acc (+ (* 16 (hexval (.charCodeAt h (* 2 i)))) (hexval (.charCodeAt h (inc (* 2 i)))))))
        (apply binary (persistent! acc))))))

(defn to-b64 "the base64 text of b (the kernel's row reads the binary in place)" [b] (vs.core/rt-b64-encode (bin b)))

(defn- b64-body
  "how many characters of the text s stand before its trailing '=' (two at most) and whitespace"
  [s]
  (let [e (loop [e (.-length s)] (if (and (pos? e) (<= (.charCodeAt s (dec e)) 32)) (recur (dec e)) e))]
    (cond (and (>= e 2) (= 61 (.charCodeAt s (- e 1))) (= 61 (.charCodeAt s (- e 2)))) (- e 2)
          (and (>= e 1) (= 61 (.charCodeAt s (- e 1)))) (- e 1)
          :else e)))

(defn- b64-only
  "the characters of s in base64's two alphabets, in order: '=', whitespace and every other character dropped"
  [s]
  (let [n (.-length s)]
    (loop [i 0 acc (transient [])]
      (if (< i n)
        (let [c (.charCodeAt s i)]
          (recur (inc i) (if (or (and (>= c 97) (<= c 122)) (and (>= c 65) (<= c 90)) (and (>= c 47) (<= c 57))
                                 (= c 43) (= c 45) (= c 95))
                           (conj! acc c)
                           acc)))
        (vs.core/rt-bin-str (of-ints (persistent! acc)))))))

(defn from-b64
  "the binary base64 text names (RFC 4648, the standard and the URL alphabets, padded or not; every other character
   skipped, '=' and whitespace included); nil and \"\" are empty. The kernel's row reads the text in one pass; it answers nil
   for a character it does not know and stops at the first '=', so its answer is taken when it has the bytes of every
   character before the trailing '=' and whitespace, and any other text is read again with those characters dropped —
   vs.base.net.bytes/from-b64's reading, which U4's callers moved here from"
  [s]
  (if (or (nil? s) (= s ""))
    (binary)
    (let [r (vs.core/rt-b64-decode-bin s)]
      (if (and (some? r) (= (count r) (quot (* 6 (b64-body s)) 8)))
        r
        (let [t (b64-only s)] (if (= t "") (binary) (vs.core/rt-b64-decode-bin t)))))))

(defn compare "-1 / 0 / 1: a against b, unsigned lexicographic, a shorter run first on a common prefix" [a b]
  (let [na (count a) nb (count b) m (min na nb)]
    (loop [i 0]
      (if (< i m)
        (let [x (binary-ubyte a i) y (binary-ubyte b i)] (cond (< x y) -1 (> x y) 1 :else (recur (inc i))))
        (cond (< na nb) -1 (> na nb) 1 :else 0)))))
