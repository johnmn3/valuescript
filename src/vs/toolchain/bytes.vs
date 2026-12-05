(ns vs.toolchain.bytes
  "The byte layer of vs.toolchain.bake — bytes as strings of one character per byte, LEB128, the stable sort, the
   string tables and the JSON reader — for the tools that need only it (vs.toolchain.manifest, vs.toolchain.seal).
   `vs compile` compiles every form of a program's require closure in one process, and with all of vs.toolchain.bake
   in it manifest.vs's closure (532 forms) filled the 2 GiB slab: exit 120, the pair dump's headroom check. This
   layer is 52 forms of bake's 329.

   Everything below the ns form is bake.vs's `;; ── bytes` section through `jget`, byte for byte; vs/toolchain/chain's
   cut stage refuses a tree where the two differ. Change it there first, then copy it here.")

;; ── bytes ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- byte-table
  "the 256 byte values as one string, byte b at index b (`byte`, vs/docs/abi.md)"
  []
  (let [t (__vs-rt-strleaf 256)]
    (loop [b 0]
      (when (< b 256)
        (__vs-rt-strput t b (vs.core/byte b))
        (recur (inc b))))
    t))

(def byte-state (atom nil))   ;; [the byte table, 4,096 zero bytes], set once by `init-bytes!`
(def byte-strs (vs.core/make-array 256))   ;; the 256 one-byte strings, filled once by `init-bytes!` (an `aget` where a `subs` costs ~126 B)

(defn init-bytes!
  "builds the byte table, the one-byte strings and a block of zeros"
  []
  (let [t (byte-table)
        z (__vs-rt-strleaf 4096)
        zb (.slice t 0 1)]
    (loop [b 0] (when (< b 256) (vs.core/aset byte-strs b (.slice t b (inc b))) (recur (inc b))))
    (loop [p 0] (when (< p 4096) (__vs-rt-strput z p zb) (recur (inc p))))
    (reset! byte-state [t z])))

(defn byte-str [b] (vs.core/aget byte-strs b))

(defn put8
  "writes byte b at p of the leaf buf; the next position"
  [buf p b]
  (__vs-rt-strput buf p (byte-str b)))

(defn put-str [buf p s] (__vs-rt-strput buf p s))

(defn leaf
  "a fresh leaf of n bytes; every byte must be written before it is read"
  [n]
  (__vs-rt-strleaf n))

(defn put-zeros
  "n zero bytes at p; the next position"
  [buf p n]
  (let [z (second @byte-state)]
    (loop [p p n n]
      (cond (= n 0) p
            (>= n 4096) (recur (put-str buf p z) (- n 4096))
            :else (put-str buf p (.slice z 0 n))))))

(defn zeros [n] (let [z (leaf n)] (put-zeros z 0 n) z))

(defn join-bytes
  "the byte strings of `parts` (a seq), one after another, in one leaf"
  [parts]
  (let [n (reduce (fn [a s] (+ a (.-length s))) 0 parts)
        out (leaf n)]
    (reduce (fn [p s] (put-str out p s)) 0 parts)
    out))

(defn bytes-of-ints
  "the byte string of a seq of byte values"
  [bs]
  (let [n (count bs) out (leaf n)]
    (reduce (fn [p b] (put8 out p b)) 0 bs)
    out))

(defn i32-of
  "an integer in [-2^31, 2^32) as a signed i32 (the bit ops take no other)"
  [v]
  (if (>= v 2147483648) (- v 4294967296) v))

(defn put-i32
  "v as four little-endian bytes at p (v signed or unsigned 32-bit); the next position"
  [buf p v]
  (let [v (i32-of v)
        p (put8 buf p (bit-and v 255))
        p (put8 buf p (bit-and (unsigned-bit-shift-right v 8) 255))
        p (put8 buf p (bit-and (unsigned-bit-shift-right v 16) 255))]
    (put8 buf p (bit-and (unsigned-bit-shift-right v 24) 255))))

(defn put-u16 [buf p v]
  (put8 buf (put8 buf p (bit-and v 255)) (bit-and (unsigned-bit-shift-right v 8) 255)))

(defn u16-at [s p] (+ (.charCodeAt s p) (* 256 (.charCodeAt s (inc p)))))

(defn u32-at
  "the unsigned little-endian u32 at p"
  [s p]
  (+ (+ (.charCodeAt s p) (* 256 (.charCodeAt s (+ p 1))))
     (+ (* 65536 (.charCodeAt s (+ p 2))) (* 16777216 (.charCodeAt s (+ p 3))))))

(defn i32-at [s p] (i32-of (u32-at s p)))

(defn i32-bytes [v] (let [b (leaf 4)] (put-i32 b 0 v) b))

(defn reverse-list [l] (loop [l l out ()] (if (empty? l) out (recur (rest l) (cons (first l) out)))))

;; ── LEB128 ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn uleb-len [n] (loop [n n k 1] (if (< n 128) k (recur (quot n 128) (inc k)))))

(defn put-uleb [buf p n]
  (loop [n n p p]
    (if (< n 128) (put8 buf p n) (recur (quot n 128) (put8 buf p (+ 128 (mod n 128)))))))

(defn uleb [n] (let [b (leaf (uleb-len n))] (put-uleb b 0 n) b))

(defn- sleb-last? [n b] (let [m (quot (- n b) 128)] (or (and (= m 0) (< b 64)) (and (= m -1) (>= b 64)))))

(defn sleb-len [n]
  (loop [n n k 1]
    (let [b (mod n 128)]
      (if (sleb-last? n b) k (recur (quot (- n b) 128) (inc k))))))

(defn put-sleb [buf p n]
  (loop [n n p p]
    (let [b (mod n 128)]
      (if (sleb-last? n b) (put8 buf p b) (recur (quot (- n b) 128) (put8 buf p (+ b 128)))))))

(defn sleb [n] (let [b (leaf (sleb-len n))] (put-sleb b 0 n) b))

;; ── byte order, and the stable sort ───────────────────────────────────────────────────────────────────────────────

(defn cmp-bytes
  "-1 / 0 / 1: a against b, byte by byte, a prefix first"
  [a b]
  (let [na (.-length a) nb (.-length b)]
    (loop [i 0]
      (cond (= i na) (if (= i nb) 0 -1)
            (= i nb) 1
            :else (let [x (.charCodeAt a i) y (.charCodeAt b i)]
                    (cond (< x y) -1 (> x y) 1 :else (recur (inc i))))))))

(defn- lesser [a b] (if (< a b) a b))

(defn sort-indices
  "the indices 0..n-1 in the order (before? i j) puts them (a stable merge sort over two int-arrays) -> an int-array"
  [before? n]
  (let [a (vs.core/int-array n) b (vs.core/int-array n)]
    (loop [i 0] (when (< i n) (vs.core/aset a i i) (recur (inc i))))
    (loop [src a dst b w 1]
      (if (>= w n)
        src
        (do (loop [lo 0]
              (when (< lo n)
                (let [mid (lesser (+ lo w) n) hi (lesser (+ lo (* 2 w)) n)]
                  (loop [i lo j mid k lo]
                    (when (< k hi)
                      (if (and (< j hi) (or (>= i mid) (before? (vs.core/aget src j) (vs.core/aget src i))))
                        (do (vs.core/aset dst k (vs.core/aget src j)) (recur i (inc j) (inc k)))
                        (do (vs.core/aset dst k (vs.core/aget src i)) (recur (inc i) j (inc k))))))
                  (recur hi))))
            (recur dst src (* 2 w)))))))

(defn sort-by-index
  "the vector v sorted by before? (stable)"
  [before? v]
  (let [n (count v)]
    (if (< n 2)
      v
      (let [o (sort-indices (fn [i j] (before? (nth v i) (nth v j))) n)] (mapv (fn [k] (nth v (vs.core/aget o k))) (range n))))))

(defn sort-strings [v] (sort-by-index (fn [x y] (< (cmp-bytes x y) 0)) v))

(defn sort-ints [v] (sort-by-index (fn [x y] (< x y)) v))

;; ── string tables: a key's position by open addressing over a leaf ───────────────────────────────────────────────
;; A persistent map costs ~21 KB an entry to build here; a table of two-byte slots costs ~2 KB. A repeated key keeps
;; its last position (a JS Map's `set`), and `str-group` keeps every position of a key, in order.

(defn- str-hash [s]
  (let [n (.-length s)]
    (loop [i (if (> n 12) (- n 12) 0) h n] (if (< i n) (recur (inc i) (mod (+ (* h 31) (.charCodeAt s i)) 65521)) h))))

(defn str-index
  "the positions of the strings of the vector ks: {:keys ks :slots :size :prev}; a slot holds position + 1, :prev a
   position's previous occurrence + 1"
  [ks]
  (let [n (count ks)
        size (loop [z 16] (if (< z (* 2 n)) (recur (* 2 z)) z))
        slots (vs.core/int-array size)
        prev (vs.core/int-array (+ n 1))]
    (loop [i 0]
      (when (< i n)
        (let [k (nth ks i)]
          (loop [j (mod (str-hash k) size)]
            (let [v (vs.core/aget slots j)]
              (cond (= v 0) (vs.core/aset slots j (inc i))
                    (= (nth ks (dec v)) k) (do (vs.core/aset prev i v) (vs.core/aset slots j (inc i)))
                    :else (recur (mod (inc j) size)))))
          (recur (inc i)))))
    {:keys ks :slots slots :size size :prev prev}))

(defn str-pos
  "the (last) position of k in the table, or -1"
  [ix k]
  (let [size (:size ix) slots (:slots ix) ks (:keys ix)]
    (loop [j (mod (str-hash k) size)]
      (let [v (vs.core/aget slots j)]
        (cond (= v 0) -1
              (= (nth ks (dec v)) k) (dec v)
              :else (recur (mod (inc j) size)))))))

(defn str-group
  "every position of k in the table, first to last"
  [ix k]
  (let [prev (:prev ix)]
    (loop [pos (str-pos ix k) out ()]
      (if (< pos 0) out (recur (dec (vs.core/aget prev pos)) (cons pos out))))))

;; ── JSON: read the inputs, write the manifest ─────────────────────────────────────────────────────────────────────

;; An object reads as a vector of [key value] pairs in the file's order (JSON.stringify's, which is the order the JS
;; bake iterated: integer keys ascending, the rest as inserted); `jget` finds a key in one.

(defn- json-ws [s p]
  (let [n (.-length s)]
    (loop [p p]
      (if (and (< p n) (let [c (.charCodeAt s p)] (or (= c 32) (= c 10) (= c 13) (= c 9)))) (recur (inc p)) p))))

(defn- json-str-end
  "past the closing quote of the string whose opening quote is at p"
  [s p]
  (loop [p (inc p)]
    (let [c (.charCodeAt s p)]
      (cond (= c 34) (inc p) (= c 92) (recur (+ p 2)) :else (recur (inc p))))))

(defn json-skip
  "past the value at p (whitespace before it skipped)"
  [s p]
  (let [p (json-ws s p) c (.charCodeAt s p)]
    (cond
      (= c 34) (json-str-end s p)
      (or (= c 123) (= c 91))
      (loop [p (json-ws s (inc p))]
        (let [d (.charCodeAt s p)]
          (cond (or (= d 125) (= d 93)) (inc p)
                (= d 44) (recur (json-ws s (inc p)))
                (= d 58) (recur (json-ws s (inc p)))
                :else (recur (json-ws s (json-skip s p))))))
      :else
      (loop [p p]
        (let [d (.charCodeAt s p)]
          (if (or (= d 44) (= d 125) (= d 93) (= d 32) (= d 10) (= d 13) (= d 9)) p (recur (inc p))))))))

(defn- hex-digit [c] (cond (<= 48 c 57) (- c 48) (<= 97 c 102) (- c 87) :else (- c 55)))

(defn- hex4 [s p] (+ (* 4096 (hex-digit (.charCodeAt s p))) (* 256 (hex-digit (.charCodeAt s (+ p 1))))
                     (* 16 (hex-digit (.charCodeAt s (+ p 2)))) (hex-digit (.charCodeAt s (+ p 3)))))

(defn- utf8-bytes
  "the UTF-8 bytes of the code point u (a lone surrogate as its 3-byte form)"
  [u]
  (cond (< u 128) (byte-str u)
        (< u 2048) (bytes-of-ints [(+ 192 (quot u 64)) (+ 128 (mod u 64))])
        (< u 65536) (bytes-of-ints [(+ 224 (quot u 4096)) (+ 128 (mod (quot u 64) 64)) (+ 128 (mod u 64))])
        :else (bytes-of-ints [(+ 240 (quot u 262144)) (+ 128 (mod (quot u 4096) 64)) (+ 128 (mod (quot u 64) 64))
                              (+ 128 (mod u 64))])))

(defn json-str
  "the string whose opening quote is at p, its escapes decoded (\\u as UTF-8)"
  [s p]
  (let [e (json-str-end s p)
        slash (let [i (__vs-rt-str-find s "\\" (inc p))] (if (and i (< i (dec e))) i -1))]
    (if (< slash 0)
      (.slice s (inc p) (dec e))
      (loop [q (inc p) parts ()]
        (if (>= q (dec e))
          (join-bytes (reverse-list parts))
          (let [c (.charCodeAt s q)]
            (if (not= c 92)
              (let [nxt (let [i (__vs-rt-str-find s "\\" q)] (if (or (nil? i) (>= i (dec e))) (dec e) i))]
                (recur nxt (cons (.slice s q nxt) parts)))
              (let [d (.charCodeAt s (inc q))]
                (cond
                  (= d 117)
                  (let [u (hex4 s (+ q 2))]
                    (if (and (>= u 55296) (<= u 56319) (= (.charCodeAt s (+ q 6)) 92))
                      (let [lo (hex4 s (+ q 8))]
                        (recur (+ q 12) (cons (utf8-bytes (+ 65536 (* 1024 (- u 55296)) (- lo 56320))) parts)))
                      (recur (+ q 6) (cons (utf8-bytes u) parts))))
                  :else
                  (recur (+ q 2) (cons (str (cond (= d 110) (char 10) (= d 116) (char 9) (= d 114) (char 13)
                                                  (= d 98) (char 8) (= d 102) (char 12) :else (char d)))
                                       parts)))))))))))

(defn- json-num "the integer s spells over [p, e): decimal digits after an optional `-`" [s p e]
  (let [neg? (and (< p e) (= (.charCodeAt s p) 45))]
    (loop [q (if neg? (inc p) p) v 0]
      (if (< q e) (recur (inc q) (+ (* v 10) (- (.charCodeAt s q) 48))) (if neg? (- 0 v) v)))))

(defn- decimal "the integer s spells (a JSON offset key, a name's arity suffix)" [s] (json-num s 0 (.-length s)))

(defn json-read
  "the value at p: a string, a number (integers only), true / false / nil, a vector, or an object as [key value] pairs"
  [s p]
  (let [p (json-ws s p) c (.charCodeAt s p)]
    (cond
      (= c 34) (json-str s p)
      (= c 91)
      (loop [q (json-ws s (inc p)) out ()]
        (let [d (.charCodeAt s q)]
          (cond (= d 93) (vec (reverse-list out))
                (= d 44) (recur (json-ws s (inc q)) out)
                :else (recur (json-ws s (json-skip s q)) (cons (json-read s q) out)))))
      (= c 123)
      (loop [q (json-ws s (inc p)) out ()]
        (let [d (.charCodeAt s q)]
          (cond (= d 125) (vec (reverse-list out))
                (= d 44) (recur (json-ws s (inc q)) out)
                :else (let [k (json-str s q)
                            v-at (json-ws s (inc (json-ws s (json-str-end s q))))]
                        (recur (json-ws s (json-skip s v-at)) (cons [k (json-read s v-at)] out))))))
      (= c 116) true
      (= c 102) false
      (= c 110) nil
      :else (json-num s p (json-skip s p)))))

(defn json-field-at
  "the position of the value of top-level key k in the object at p, or nil (the other values are skipped, not read)"
  [s p k]
  (let [p (json-ws s p)]
    (loop [q (json-ws s (inc p))]
      (let [d (.charCodeAt s q)]
        (cond (= d 125) nil
              (= d 44) (recur (json-ws s (inc q)))
              :else (let [key (json-str s q)
                          v-at (json-ws s (inc (json-ws s (json-str-end s q))))]
                      (if (= key k) v-at (recur (json-ws s (json-skip s v-at))))))))))

(defn json-entries
  "the [key value-position] pairs of the object at p, values skipped, not read"
  [s p]
  (let [p (json-ws s p)]
    (loop [q (json-ws s (inc p)) out ()]
      (let [d (.charCodeAt s q)]
        (cond (= d 125) (vec (reverse-list out))
              (= d 44) (recur (json-ws s (inc q)) out)
              :else (let [k (json-str s q)
                          v-at (json-ws s (inc (json-ws s (json-str-end s q))))]
                      (recur (json-ws s (json-skip s v-at)) (cons [k v-at] out))))))))

(defn json-array-positions
  "the positions of the values of the array at p"
  [s p]
  (let [p (json-ws s p)]
    (loop [q (json-ws s (inc p)) out ()]
      (let [d (.charCodeAt s q)]
        (cond (= d 93) (vec (reverse-list out))
              (= d 44) (recur (json-ws s (inc q)) out)
              :else (recur (json-ws s (json-skip s q)) (cons q out)))))))

(defn json-read-keys
  "the object at p read as [key value] pairs, only for the keys in the set ks (the other values skipped)"
  [s p ks]
  (vec (keep (fn [e] (when (contains? ks (first e)) [(first e) (json-read s (second e))])) (json-entries s p))))

(defn jget
  "the value of key k in an object read as [key value] pairs, or nil"
  [obj k]
  (some (fn [e] (when (= (first e) k) (second e))) obj))
