(ns vs.toolchain.bake
  "bake — the cut: the frozen compiler pair linked with the kernel, the runtime closure and the six WAT modules into
   the hostless template every landing starts from. The bake runs with its flags of record
   (--host-trap-stubs --own-memory --named-traps --closures-clo-remove --slab-io-map-arms --slab-io-map-remove --gap-throws), run
   compiled, with vs/ preopened as `/`. The six WAT modules arrive as wabt 1.0.39 assembled them from the WAT their
   wasm-DSL ports emit (src/vs/kernel/wasm/<module>.vs — VS-DSL phase 2); `vs/toolchain/bake-cut` drives the steps.

   Bytes are strings of one character per byte. A leaf the program owns (`__vs-rt-strleaf`) is written in place by
   `__vs-rt-strput`, which copies a string's bytes raw; `str` never joins bytes (it drops a piece whose first byte is
   0x01). Loops over bytes carry integers only: a persistent collection costs kilobytes an operation on this runtime.
   The modules are read by vs.toolchain.wasm, the files by vs.file."
  (:require [vs.toolchain.wasm :as wasm]
            [vs.file :as file]))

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

;; ── wasm modules, as the reader parses them (vs.toolchain.wasm) ──────────────────────────────────────────────────
;; The bake's view of an input module: the reader's parse (:wasm), its code and function-type tables (:bodies — entry,
;; body start, body end — and :ftypes, int arrays), and the facts the stages read by index: :types [raw type entry …]
;; · :imports [[mod nm 0 ti] …] (the function imports) · :mem [mod nm 2 flags min max] · :globals [[raw refs-global?]
;; …] · :exports [[nm kind idx] …] · :tags [[attr ti] …] (the tag section, which the reader locates and does not read).

(defn- byte-index
  "the byte index of the first `pat` in the byte string s, or -1"
  [s pat]
  (let [i (__vs-rt-str-find s pat 0)] (if (nil? i) -1 i)))

(defn- byte-last-index
  "the byte index of the last `pat` in the byte string s, or -1"
  [s pat]
  (let [k (.-length pat)]
    (loop [i (- (.-length s) k)] (cond (< i 0) -1 (= (.slice s i (+ i k)) pat) i :else (recur (dec i))))))

(defn- range-text [s r] (.slice s (first r) (second r)))

(defn- global-refs?
  "the global entry [a b) of s initializes from another global"
  [s a b]
  (loop [q (+ a 2)]
    (let [op (.charCodeAt s q)]
      (cond (= op 11) false
            (or (= op 65) (= op 66)) (recur (wasm/leb-end s (inc q)))
            (= op 67) (recur (+ q 5))
            (= op 68) (recur (+ q 9))
            (= op 35) true
            :else (throw (ex-info (str "bake: global init op " op) {}))))))

(defn- read-tags
  "the tag section's entries at p of s (the reader locates the section and does not read it) -> [[attr ti] …]"
  [s p]
  (let [n (wasm/uleb s p)]
    (loop [k 0 q (wasm/leb-end s p) out []]
      (if (= k n) out (recur (inc k) (wasm/leb-end s (inc q)) (conj out [(.charCodeAt s q) (wasm/uleb s (inc q))]))))))

(defn read-module
  "module `label` in the byte string s, refused past the bake's input contract: an import other than a function or the
   memory, a data / datacount / start section, a table / elem section unless `tables?` (the runtime closure source;
   closures.wat, whose one table is the dispatch table the cut fills, dispatch-table!)"
  [label s tables?]
  (let [m (wasm/parse s)
        sec (fn [id] (wasm/section m id))]
    (when (and (not tables?) (or (sec 4) (sec 9)))
      (throw (ex-info (str "bake: " label ": table/elem present — unsupported by the boot bake") {})))
    (when (or (sec 11) (sec 12) (sec 8))
      (throw (ex-info (str "bake: " label ": data/datacount/start present — unsupported input") {})))
    (let [foreign (some (fn [x] (when (not (or (= 0 (:kind x)) (= 2 (:kind x)))) (:kind x))) (:imports m))]
      (when (some? foreign) (throw (ex-info (str "bake: " label ": import kind " foreign " unsupported here") {}))))
    (let [imports (:imports m) xs (:exports m) tags (sec 13)]
      {:label label :bytes s :wasm m :bodies (:bodies m) :ftypes (:ftypes m)
       :types (mapv (fn [t] (range-text s (wasm/type-range m t))) (range (:ntypes m)))
       :imports (vec (keep (fn [x] (when (= 0 (:kind x)) [(range-text s (:module x)) (range-text s (:name x)) 0 (:type x)])) imports))
       :mem (some (fn [x] (when (= 2 (:kind x)) [(range-text s (:module x)) (range-text s (:name x)) 2 (:flags x) (:min x) (:max x)])) imports)
       :globals (mapv (fn [g] (let [r (wasm/global-range m g)] [(range-text s r) (global-refs? s (first r) (second r))])) (range (:nglobals m)))
       ;; the export table's six slots an export: name start, name end, kind, index, entry start, entry end
       :exports (mapv (fn [i] [(wasm/export-name m i) (vs.core/aget xs (+ (* 6 i) 2)) (vs.core/aget xs (+ (* 6 i) 3))]) (range (:nexports m)))
       :tags (if tags (read-tags s (first tags)) [])})))

(defn n-imports [m] (count (:imports m)))
(defn n-bodies [m] (quot (vs.core/alength (:bodies m)) 3))
(defn func-type "the type of body d" [m d] (vs.core/aget (:ftypes m) (+ (n-imports m) d)))
(defn body-start "past body d's size: its locals" [m d] (vs.core/aget (:bodies m) (+ (* 3 d) 1)))
(defn body-end [m d] (vs.core/aget (:bodies m) (+ (* 3 d) 2)))
(defn body "body d's bytes, its locals first" [m d] (.slice (:bytes m) (body-start m d) (body-end m d)))
(defn code-start "past body d's locals, in the module" [m d] (wasm/code-start (:wasm m) (+ (n-imports m) d)))

(defn type-params
  "the parameter count of a raw type entry"
  [t]
  (wasm/uleb t 1))

(defn type-results [t] (let [np (wasm/uleb t 1) q (+ (wasm/leb-end t 1) np)] (wasm/uleb t q)))

(defn func-exports
  "the function exports of m as [name idx] pairs, in section order"
  [m]
  (vec (keep (fn [e] (when (= (nth e 1) 0) [(first e) (nth e 2)])) (:exports m))))

(defn step
  "past the instruction at p of s — the reader's one decoder; an instruction it does not carry is refused (the JS
   bake's walk throws there)"
  [s p]
  (let [e (wasm/instr-end s p)] (when (< e 0) (throw (ex-info (str "bake: an instruction the walk does not carry, opcode " (.charCodeAt s p) " at " p) {}))) e))

(defn fold-refs
  "folds (f acc kind v) over the function (:func — call, ref.func), global (:global) and call_indirect type (:type)
   immediates of body d, in order (a function value takes at most three arguments on this runtime)"
  [m d f init]
  (let [s (:bytes m)
        r (wasm/reduce-sites (:wasm m) (+ (n-imports m) d)
                          (fn [acc kind p] (if (or (= kind :func) (= kind :global) (= kind :type)) (f acc kind (wasm/uleb s p)) acc))
                          init)]
    (when (nil? r) (throw (ex-info (str "bake: " (:label m) " body " d " does not walk to its end") {})))
    r))

(defn- span
  "copies s[c, e) to out at o; the next output position"
  [out o s c e]
  (put-str out o (.slice s c e)))

(defn rewrite-body
  "body d of m, its locals first, with each immediate (f kind v) replaces: kinds :func (call, ref.func), :global
   (global.get / .set; a byte string replaces a global.get whole — the const inline), :blocktype (a block / loop / if
   / try_table type index), :i32 (an i32.const), :type (a call_indirect's: closures.wat's, through its dispatch table;
   every other caller refuses it), :table. nil or v
   keeps the immediate's bytes"
  [m d f]
  (let [s (:bytes m) a (body-start m d) b (body-end m d)
        out (leaf (+ 16 (* 3 (- b a))))
        at (vs.core/int-array 2)]   ; [the next byte of s to copy, the next position of out]
    (vs.core/aset at 0 a)
    (when (nil? (wasm/reduce-sites (:wasm m) (+ (n-imports m) d)
                                (fn [at kind p]
                                  (let [v (wasm/site-value (:wasm m) kind p) r (f kind v)]
                                    (cond
                                      (or (nil? r) (= r v)) at
                                      (string? r)
                                      (if (= (.charCodeAt s (dec p)) 35)
                                        (do (vs.core/aset at 1 (put-str out (span out (vs.core/aget at 1) s (vs.core/aget at 0) (dec p)) r)) (vs.core/aset at 0 (wasm/leb-end s p)) at)
                                        (throw (ex-info (str "bake: global.set " v " cannot be const-inlined") {})))
                                      :else
                                      (let [o (span out (vs.core/aget at 1) s (vs.core/aget at 0) p)]
                                        (vs.core/aset at 1 (if (or (= kind :i32) (= kind :blocktype)) (put-sleb out o r) (put-uleb out o r)))
                                        (vs.core/aset at 0 (wasm/leb-end s p))
                                        at))))
                                at))
      (throw (ex-info (str "bake: " (:label m) " body " d " does not walk to its end") {})))
    (.slice out 0 (span out (vs.core/aget at 1) s (vs.core/aget at 0) b))))

;; ── the inputs, and THE INTERN LAYOUT REPAIR ──────────────────────────────────────────────────────────────────────

(def wasm-dir "src/vs/kernel/wasm/")

(defn fail [msg] (throw (ex-info (str "bake: " msg) {})))

(defn index-where [v pred]
  (let [n (count v)] (loop [i 0] (cond (= i n) -1 (pred (nth v i)) i :else (recur (inc i))))))

(defn- leaf-stride [img] (* 16 (quot (+ img 23) 16)))

(defn repair-interns
  "the interned strings as [offset string], ascending, with THE INTERN LAYOUT REPAIR: from the
   first entry that overlaps its predecessor or sits more than 16 regions past it, every entry is renumbered at
   STRING_LEAF stride past the last one kept -> {:rows :remap {old new} :repair {…} or nil}"
  [rows]
  (let [n (count rows)
        off (fn [i] (first (nth rows i)))
        img (fn [i] (+ 24 (.-length (second (nth rows i)))))
        found (loop [i 1]
                (if (>= i n)
                  nil
                  (let [prev-end (+ (off (dec i)) (img (dec i)))]
                    (cond (< (off i) prev-end) [i (str "overlap at " (off i) " (previous block ends " prev-end ")")]
                          (> (- (off i) prev-end) 16777216)
                          [i (str "outlier at " (off i) ", " (- (off i) prev-end) " B past the previous block")]
                          :else (recur (inc i))))))]
    (if (nil? found)
      {:rows rows :remap {} :repair nil}
      (let [cut (first found)
            at0 (+ (off (dec cut)) (img (dec cut)))
            from (- (+ at0 1024) (mod at0 16))
            moved (loop [i cut at from m {}]
                    (if (< i n) (recur (inc i) (+ at (leaf-stride (img i))) (assoc m (off i) at)) [m at]))
            remap (first moved)]
        {:rows (mapv (fn [i] (if (< i cut) (nth rows i) [(get remap (off i)) (second (nth rows i))])) (range n))
         :remap remap
         :repair {:moved (- n cut) :from from :to (second moved) :cause (second found) :kept cut}}))))

;; program-runtime's fallbacks into vs.core, applied as member VALUES by name (closures.wat clo-value-invoke3, §C5):
;; `bake.<name>` is the name's leaf, and the invoke.d3 chain has a value arm on it. The pair interns neither name, so
;; the cut does (value-interns); unlike a Z3-v value, no var row names it — it is the kernel's, not a program's value
(def kernel-value-names ["vs.core/-c2-get3" "vs.core/coll-nth-total"])

;; THE HOST-CALLED KERNEL EXPORTS (L02 C6/C7/C9, L03 C2, L05 C12): the four thread-id setters the hosts call on every instance,
;; the two the link keeps for the host (the return-queue drain, the worker-exit hook), and the four keystream functions. Nothing in the cut calls the
;; setters but the program runtime's `alloc_set_current_thread_id` row, so they are neither roots of the kernel closure
;; nor rows of the symbol table unless the bake makes them so: THE LINK finds each by `st_find` on an override row
;; (kind 3, the bare name, any arity), exports a setter only when its row is found, keeps all six through
;; lk_host_roots, and a plain program link's driver calls `alloc_set_current_thread_id` with main's id (1) before its
;; first try_table. MEASURED on the landed builder (chain7, 0915803d0): valuescript.symtab and valuescript-core.symtab
;; carry none of the six keys, so no linked program exports a setter and no driver emits the call — main's allocator id
;; read 0 at program start in every linked program (alloc_thread_id_test `main-id-is-one-at-program-start`).
;; L17 mesh rows (l05-c12-ks-flag, measured 2026-10-16 on the c27 builder): the keystream surface joins the list. boot.vs's
;; lk_host_roots keeps ks_sync / ks_enable / ks_enabled / ks_disable and the link's export writer exports ks_sync "when the
;; core carries it" -- but it finds it by `st_find` on an override row, and with no row here the symbol tables carried none
;; of the four (valuescript-core.symtab: no row keyed ks_*), so every program link exported seven names and the mesh
;; transform's sidecar read `ks_sync: false` ("no ks_sync export in this link; the keystream flag is not synced on workers").
(def host-kernel-exports
  ["vec_set_current_thread_id" "vec_transient_set_current_thread_id" "sarr_set_current_thread_id"
   "alloc_set_current_thread_id" "rq_drain" "alloc_release_thread_pages"
   "ks_sync" "ks_enable" "ks_enabled" "ks_disable"])

;; THE HOST-CALLED PORT EXPORTS (model-migration U2.1, 2026-10-30): a port module's export no other module imports and no row
;; names is neither a root of the cut nor of THE LINK's walk ($lk_live: `_start`, the table, every successor-table row), so
;; the link stubs it. MEASURED on the hooked probe pair f2bd75f1172f880d (U2.2a, dynamic-link-abi.md §10a): no function
;; read or CAS'd cell 664 — vars.vs's `vr-row-alloc` (THE ROW WORD a loader takes a row from) was stubbed, its `f<i>`
;; export a stub. Each entry is [the WAT module's label, its export]: an override row (kind 3, the bare name, any arity),
;; as the host-called kernel exports have, so the walk keeps it and a loader finds its index by name in the symtab.
(def host-port-exports [["vars" "vr-row-alloc"]])

(defn- value-interns
  "past the last interned leaf (rows: [off text], ascending), a leaf for each name of `names` the name table ix does not
   hold -> [[off text] …]. They are data and `bake.*` constants (value-off) only: name-off does not read them, so no
   name-keyed leg or dispatcher gains an arm"
  [rows ix names]
  (let [want (vec (filter (fn [nm] (< (str-pos ix nm) 0)) names))
        lr (last rows)]
    (loop [i 0 at (+ (first lr) (leaf-stride (+ 24 (.-length (second lr))))) out []]
      (if (= i (count want))
        out
        (recur (inc i) (+ at (leaf-stride (+ 24 (.-length (nth want i))))) (conj out [at (nth want i)]))))))

(defn- dispatch-table!
  "closures.wat's one table is the closure dispatch table (§C5): one funcref table of exactly four entries (min 4, no
   max or max 4) and no elem segment — the cut writes it and fills it with invoke.d0-d3 (emit-module)"
  [m]
  (let [s (:bytes m) tab (wasm/section (:wasm m) 4)]
    (when (wasm/section (:wasm m) 9) (fail "closures.wat fills a table itself (an elem segment) — the cut fills the dispatch table"))
    (when (nil? tab) (fail "closures.wat declares no dispatch table — §C5's entries invoke.d0-d3 have no home"))
    (let [p (first tab) q (wasm/leb-end s p) fl (.charCodeAt s (inc q)) mn-at (+ q 2)]
      (when (or (not= (wasm/uleb s p) 1) (not= (.charCodeAt s q) 112) (> fl 1) (not= (wasm/uleb s mn-at) 4)
                (and (= fl 1) (not= (wasm/uleb s (wasm/leb-end s mn-at)) 4)))
        (fail "closures.wat's dispatch table is not one funcref table of four entries (§C5)")))))

(defn- global-free [m]
  (when (> (count (:globals m)) 0)
    (fail "boot.wat / slab-io.wat / vars.wat / program-runtime.wat / interpreter.wat must stay global-free")))

(defn- const-globals
  "closures.wat's globals, each an immutable i32 constant, as the bytes of its init expression (the inline image)"
  [m]
  (mapv (fn [g]
          (let [raw (first g)]
            (when (not= (.charCodeAt raw 0) 127) (fail "closures global is not i32 — cannot be const-inlined"))
            (when (not= (.charCodeAt raw 1) 0) (fail "closures global is MUTABLE — cannot be const-inlined"))
            (when (not= (.charCodeAt raw 2) 65) (fail "closures global has a non-i32.const init — cannot be const-inlined"))
            (when (not= (wasm/leb-end raw 3) (dec (.-length raw))) (fail "closures global has a multi-op init expression"))
            (.slice raw 2 (dec (.-length raw)))))
        (:globals m)))

;; ── THE TEMPLATE WITHOUT THE FROZEN PAIR (Act 4 (A)(ii)) ─────────────────────────────────────────────────────────────
;; The cut no longer reads vs1_node.wasm, its manifest, ground.json or leg-names.json. It builds the template's `vs1`
;; module itself: the leg ABI (the imports every ground arm, leg row and dispatcher is keyed by, in the frozen pair's
;; order) and one trapping STUB MEMBER per corpus name the kernel ports or the bake's own plans resolve to a member,
;; and (D6-107) per def of THE SERVING TABLE (toolchain/serving-table.py, derived from the records tree — the member
;; set the frozen pair's member table used to name, so the dispatchers' member/alias arms come from the records,
;; not from a previous pair) —
;; THE LINK's $lk_repoint supersedes each stub with its stream record's def, as it superseded the frozen members. The
;; tables come from program_runtime's context record (A-RECORDS: `link ground` / `link guard` / `link leg`), and the
;; interned names are the bake's own: every name a dispatcher arm, a bake thunk or a member value compares.
;; ADMISSION (D6-110): the table admits only the names listed in toolchain/serving-names.txt — the members the
;; compile side resolves by name that the stub template lacks. An unrestricted table interned all 5,352 corpus
;; defs (~10.6k canonical leaves) and pairlink died at the link's 8,192 canonical-leaf cap (boot die 116).

(declare section-bytes name-bytes vec-bytes member-value-names)

(def pair-abi-imports
  "the leg ABI as [module name params], every one (i32^params) -> i32, in the frozen pair's import order"
  [["h" "c0" 2] ["h" "c1" 3] ["h" "c2" 4] ["h" "g" 2] ["h" "n0" 1] ["h" "n1" 2] ["h" "n2" 3]
   ["u" "f0" 1] ["u" "f1" 2] ["u" "f2" 3] ["u" "f3" 4] ["u" "f4" 5] ["u" "tr" 1] ["u" "f5" 6] ["u" "f6" 7]
   ["k" "vj" 2] ["u" "m1" 2] ["u" "mp" 3] ["u" "r1" 4] ["u" "mn" 4]
   ["u" "W0" 1] ["u" "W1" 2] ["u" "W2" 3] ["u" "W3" 4] ["u" "C0" 1] ["u" "C1" 2] ["u" "C2" 3] ["u" "C3" 4] ["u" "C4" 5]
   ["k" "amc" 1] ["h" "Y" 2] ["h" "V" 1]])

(def value-stub-members
  "the stub members the bake's value plans name, [name params]: the kernel values (kernel-value-names) and the Z3-v
   member values (member-value-names, each its tail's `vs-` member). Every one has a stream record."
  [["vs.core/-c2-get3" 3] ["vs.core/coll-nth-total" 3]
   ["vs.core/vs-assoc" 4] ["vs.core/vs-conj" 2] ["vs.core/vs-disj" 2] ["vs.core/vs-dissoc" 2] ["vs.core/vs-pop" 1]
   ["vs.core/vs-js-obj" 1] ["vs.jit.wasm-numtype/arg-int32?" 2] ["vs.jit.wasm-numtype/arg-numeric?" 2]
   ["vs.jit.wasm-numtype/arg-fold-safe-lit?" 2] ["vs.core/vs-pr-str" 1] ["vs.core/vs-first" 1]])

;; the variadic stubs (memberSigs "r": the last param is the rest vector)
(def stub-member-sigs [["vs.core/vs-assoc" "r"] ["vs.core/vs-conj" "r"] ["vs.core/vs-disj" "r"] ["vs.core/vs-dissoc" "r"]
                       ["vs.core/vs-js-obj" "r"]])

;; the interned region's first leaf: where the frozen pair's snapshot began (its internedStrings' lowest offset), kept so
;; the image's layout below the region is unchanged
(def interned-base 16867120)

(defn- i32-fn-type [n] (join-bytes (concat [(byte-str 96) (uleb n)] (repeat n (byte-str 127)) [(uleb 1) (byte-str 127)])))

(defn- stub-template
  "the template's `vs1` module: the leg ABI imported, the memory imported shared (1 page, max 32768), and one
   `unreachable` member per [name params] of `stubs`, exported under its name"
  [stubs]
  (let [nt (inc (reduce (fn [a e] (max a (second e))) 7 stubs))
        types (vec-bytes (mapv i32-fn-type (range nt)))
        imp (fn [mod nm desc] (join-bytes [(name-bytes mod) (name-bytes nm) desc]))
        imports (vec-bytes (concat [(imp "env" "memory" (join-bytes [(byte-str 2) (byte-str 3) (uleb 1) (uleb 32768)]))]
                                   (map (fn [e] (imp (nth e 0) (nth e 1) (join-bytes [(byte-str 0) (uleb (nth e 2))]))) pair-abi-imports)))
        nimp (count pair-abi-imports)
        funcs (vec-bytes (mapv (fn [e] (uleb (second e))) stubs))
        exports (vec-bytes (map-indexed (fn [j e] (join-bytes [(name-bytes (first e)) (byte-str 0) (uleb (+ nimp j))])) stubs))
        code (vec-bytes (mapv (fn [_] (join-bytes [(uleb 3) (byte-str 0) (byte-str 0) (byte-str 11)])) stubs))]
    (join-bytes [(join-bytes (map byte-str [0 97 115 109 1 0 0 0]))
                 (section-bytes 1 types) (section-bytes 2 imports) (section-bytes 3 funcs)
                 (section-bytes 7 exports) (section-bytes 10 code)])))

(defn- boot-stubs
  "boot's `compiler.*` imports — the driver's calls into the corpus — as [name params]; each must be (i32^n) -> i32"
  [bt]
  (vec (keep (fn [im]
               (when (= (first im) "compiler")
                 (let [t (nth (:types bt) (nth im 3))]
                   (when (not= (type-results t) 1) (fail (str "boot imports compiler." (second im) " with " (type-results t) " results")))
                   [(second im) (type-params t)])))
             (:imports bt))))

(defn- split-on
  "the pieces of s between the bytes equal to code k, empty pieces kept (no 3-arg indexOf: the tool compile's
   reflective leg trips on it)"
  [s k]
  (let [n (.-length s)]
    (loop [i 0 start 0 out []]
      (cond (= i n) (conj out (.slice s start n))
            (= (.charCodeAt s i) k) (recur (inc i) (inc i) (conj out (.slice s start i)))
            :else (recur (inc i) start out)))))

(defn- text-lines "the lines of s, without their newlines" [s] (let [v (split-on s 10)] (if (= (last v) "") (pop v) v)))

(defn- words [s] (vec (filter (fn [w] (> (.-length w) 0)) (split-on s 32))))

(def tables-record "records/vs.kernel.wasm.program-runtime/module-form/record")

(defn- read-tables
  "program_runtime's context record (A-RECORDS) as the ground table and the leg names, in the shapes ground.json and
   leg-names.json gave: {:rows [[key value] …] :guards [[name spec] …] :legs {code name} :byname {code k} :direct {code k}}.
   A line is `link <kind> <field> …`, its why after `  # ` (not read); a guard token is a number, a named guard, or
   an inline spec `term=i+j,…`"
  [path]
  (let [data (vec (keep (fn [l]
                          (let [h (byte-index l "  # ") f (words (if (< h 0) l (.slice l 0 h)))]
                            (when (and (> (count f) 2) (= (first f) "link")) [(nth f 1) (subvec f 2)])))
                        (text-lines (file/read-file path))))
        guards (vec (keep (fn [d] (when (= (first d) "guard") (second d))) data))
        guard-names (set (map first guards))
        spec (fn [tok]
               (cond (every? (fn [ch] (and (>= (.charCodeAt ch 0) 48) (<= (.charCodeAt ch 0) 57))) (map str tok)) (decimal tok)
                     (contains? guard-names tok) tok
                     :else (mapv (fn [t] (let [e (byte-index t "=")] [(.slice t 0 e) (mapv decimal (split-on (.slice t (inc e)) 43))]))
                                 (split-on tok 44))))
        rows (vec (keep (fn [d] (when (= (first d) "ground")
                                  (let [f (second d)]
                                    (vec (concat [["leg" (nth f 0)] ["name" (nth f 1)] ["target" (nth f 2)]]
                                                 (when (> (count f) 3) [["guard" (spec (nth f 3))]]))))))
                        data))
        legs (filter (fn [d] (= (first d) "leg")) data)]
    (when (empty? rows) (fail (str path ": no `link ground` lines — the ground table rides program_runtime's context record")))
    {:rows rows
     :guards (mapv (fn [g] [(first g) (spec (second g))]) guards)
     :legs (into {} (keep (fn [d] (let [f (second d)] (when (= (count f) 2) [(nth f 0) (nth f 1)]))) legs))
     :byname (into {} (keep (fn [d] (let [f (second d)] (when (and (= (count f) 3) (= (nth f 2) "byname")) [(nth f 0) (decimal (nth f 1))]))) legs))
     :direct (into {} (keep (fn [d] (let [f (second d)] (when (and (= (count f) 3) (= (nth f 2) "direct")) [(nth f 0) (decimal (nth f 1))]))) legs))}))

(def serving-table-path ".work/bake-cut/serving.tsv")

(defn- serving-rows
  "THE SERVING TABLE (D6-107): the corpus record defs the pair can be asked to serve by name — only the
   names toolchain/serving-names.txt admits (D6-110) — as [name params sig] rows from
   toolchain/serving-table.py, staged into the bake scratch by bake-cut / byform-cut. The classic bake
   read these members from the frozen pair's member table; (A) derives them from the records. A missing
   table is a staging defect, never an empty serving set."
  []
  (let [txt (file/read-file serving-table-path)]
    (when (nil? txt) (fail (str "no serving table at " serving-table-path " — bake-cut stages it from the records tree (toolchain/serving-table.py)")))
    (vec (keep (fn [ln]
                 (when (> (.-length ln) 0)
                   (let [f (split-on ln 9)]
                     [(nth f 0) (decimal (nth f 1)) (nth f 3)])))
               (text-lines txt)))))

(defn- serving-bare
  "the bare name a serving def answers to under the alias rules the passes apply: prog--<bare>--<n>,
   -c2-<bare><n>, vs-<bare>, else the tail itself (self-contained: it sits before the file's own
   starts-with? / digits? defns and may not call them)"
  [nm]
  (let [t (.slice nm (inc (byte-last-index nm "/")))
        pre? (fn [p] (and (>= (.-length t) (.-length p)) (= (.slice t 0 (.-length p)) p)))
        dig? (fn [ch] (and (>= ch 48) (<= ch 57)))]
    (cond (pre? "prog--") (let [b (.slice t 5) ix (byte-last-index b "--")] (if (>= ix 0) (.slice b 0 ix) b))
          (pre? "-c2-") (let [b (.slice t 4) n (.-length b)] (loop [i n] (if (and (> i 0) (dig? (.charCodeAt b (dec i)))) (recur (dec i)) (.slice b 0 i))))
          (pre? "vs-") (.slice t 3)
          :else t)))

(defn- stub-union
  "the template's stub members, in precedence order: boot's corpus imports (a member boot imports is
   held at the import's own arity), then the value plans' members (value-stub-members), then THE
   SERVING TABLE's defs (D6-107). A later row naming a member an earlier row holds is dropped at the
   same arity and is a defect at a different one."
  [boot value serving]
  (loop [rows (concat value serving) taken (into {} (map (fn [e] [(first e) (second e)]) boot)) out (vec boot)]
    (if (empty? rows)
      out
      (let [e (first rows) prev (get taken (first e))]
        (cond (nil? prev) (recur (rest rows) (assoc taken (first e) (second e)) (conj out e))
              (= prev (second e)) (recur (rest rows) taken out)
              :else (fail (str "stub arity clash on " (first e) ": held at " prev ", a later plan names " (second e))))))))

(defn- bake-interns
  "the names the bake interns, sorted, as [offset text] at leaf stride from interned-base: every ground row's name,
   every `bake.*` thunk name the kernel ports import, every Z3-v member value's name, and (D6-107) every
   serving def's qualified name and the bare name it answers to — never a kernel value name
   (value-interns lays those past the last)"
  [tables wats serving]
  (let [thunks (mapcat (fn [m] (keep (fn [im] (when (= (first im) "bake") (second im))) (:imports m))) wats)
        kv (set kernel-value-names)
        names (sort-strings (vec (set (filter (fn [s] (and (> (.-length s) 0) (not (contains? kv s))))
                                              (concat (map (fn [r] (jget r "name")) (:rows tables)) thunks member-value-names
                                                      (map (fn [r] (nth r 0)) serving)
                                                      (map (fn [r] (serving-bare (nth r 0))) serving))))))]
    (loop [i 0 at interned-base out []]
      (if (= i (count names))
        out
        (recur (inc i) (+ at (leaf-stride (+ 24 (.-length (nth names i))))) (conj out [at (nth names i)]))))))

(defn load-inputs
  "the pair, its manifest, the kernel and runtime modules, the leg names, the ground rows and the six WATs as wabt
   assembled them (`wat-dir`/<name>.wasm: boot slab-io vars program-runtime interpreter closures), then mesh"
  [wat-dir]
  (do
    (init-bytes!)
    (let [kn (read-module "kernel" (file/read-file (str wasm-dir "kernel.wasm")) true)
          rt (read-module "runtime" (file/read-file (str wasm-dir "runtime.wasm")) true)
          ;; closures.wat declares the closure dispatch table (§C5), which the cut writes and fills (dispatch-table!)
          wat (fn [label nm] (read-module label (file/read-file (str wat-dir "/" nm ".wasm")) (= label "closures")))
          bt (wat "boot" "boot") pr (wat "program-runtime" "program-runtime")
          serving (serving-rows)
          ;; the template's members (stub-template, stub-union): boot's corpus imports, then the value
          ;; plans' members, then THE SERVING TABLE's defs (D6-107) — the pair holds a member ONCE, so
          ;; the template does too: the earliest plan's stub wins, a later stub of the same name at a
          ;; different arity is a defect, not a duplicate to keep
          vs1 (read-module "vs1" (stub-template (stub-union (boot-stubs bt) value-stub-members
                                                             (mapv (fn [r] [(nth r 0) (nth r 1)]) serving))) false)
          ;; no frozen pair, so no manifest: no closure sources or members, no callee table
          man "{}"
          top {}
          field (fn [k] nil)
          tables (read-tables tables-record)
          legs-doc [["legs" (vec (:legs tables))] ["byname" (vec (:byname tables))] ["direct" (vec (:direct tables))]]
          iv (repair-interns (bake-interns tables [bt pr] serving))
          gd {:rows (:rows tables) :guards (:guards tables)}
          sigs (vec (concat stub-member-sigs (keep (fn [r] (when (not= (nth r 2) "-") [(nth r 0) (nth r 2)])) serving)))
          excluded (let [x (field "mkcloExcluded")] (if x x []))
          src-at (get top "mkcloSources")
          src-entries (if src-at (json-entries man src-at) [])
          c {:vs1 vs1 :kn kn :rt rt :manifest man :callee-at (get top "calleeNames")
             :bt bt :slab-io (wat "slab-io" "slab-io") :vars (wat "vars" "vars") :program-runtime pr
             :closures (wat "closures" "closures")
             ;; THE MESH MODULE (docs/mesh-in-the-link.md item 2): the worker mesh's primitives, the sixth port module —
             ;; its program/ rows bound as the other ports' are, a row program-runtime does not export (a corpus
             ;; helper the template need not carry) and its link/ inputs bound to the link stubs (synthesize-constants),
             ;; its globals appended past the template's, its tag the boot's. No row of the cut names it: THE LINK's
             ;; walk drops it from every program a mesh link does not root
             :mesh (wat "mesh" "mesh")
             :interned (:rows iv) :remap (:remap iv) :repair (:repair iv)
             ;; the pair's interned strings, as name-off, the aliases, the named trips and the data read them
             :interned-all (:rows iv)
             :mkclo-sources (mapv (fn [e] [(first e) nil]) src-entries)
             ;; an excluded cid constructs through its u.C<capc> leg, capc its recorded source's slot count
             :excluded-capc (mapv (fn [e]
                                    (let [at (some (fn [x] (when (= (first x) (first e)) (second x))) src-entries)
                                          slots (when at (jget (json-read man at) "s"))]
                                      (when (not (vector? slots)) (fail (str "--closures-clo-remove: excluded cid " (first e) " has no recorded source/slots")))
                                      (count slots)))
                                  excluded)
             :mkclo-members (field "mkcloMembers")
             :mkclo-excluded excluded
             :member-sigs (zipmap (map first sigs) (map second sigs))
             :legs (into {} (jget legs-doc "legs")) :byname (into {} (jget legs-doc "byname"))
             :direct (into {} (jget legs-doc "direct"))
             :ground-doc gd}]
      (when (> (n-imports kn) 0) (fail "kernel.wasm has func imports — boot-bake assumes none"))
      (doseq [k [:bt :slab-io :vars :program-runtime]] (global-free (get c k)))
      (dispatch-table! (:closures c))
      (assoc c :closures-globals (const-globals (:closures c))))))

;; ── import resolution ─────────────────────────────────────────────────────────────────────────────────────────────

(defn tail-of [nm] (.slice nm (inc (byte-last-index nm "/"))))

(defn- member-sig-leaf
  "the pair's defined functions' [params results], two bytes each"
  [vs1]
  (let [n (n-bodies vs1) out (leaf (* 2 n))]
    (loop [d 0]
      (when (< d n)
        (let [t (nth (:types vs1) (func-type vs1 d))]
          (put8 out (* 2 d) (type-params t)) (put8 out (inc (* 2 d)) (type-results t))
          (recur (inc d)))))
    out))

(defn- export-table [m] (let [fe (func-exports m)] {:fe fe :ix (str-index (mapv first fe))}))

(defn- table-export [t nm] (let [p (str-pos (:ix t) nm)] (if (< p 0) nil (second (nth (:fe t) p)))))

(defn index-exports
  "the tables every later step reads: the pair's function exports by name and by name tail, and each function index's
   (last) export name; the kernel's, the runtime's and each WAT's exports by name; the interned strings by text"
  [c]
  (let [vs1 (:vs1 c) fe (func-exports vs1) nfun (+ (n-imports vs1) (n-bodies vs1))
        name-pos (zeros (* 2 nfun))
        name-ix (str-index (mapv second (:interned-all c)))
        values (value-interns (:interned-all c) name-ix kernel-value-names)]
    (loop [k 0] (when (< k (count fe)) (put-u16 name-pos (* 2 (second (nth fe k))) (inc k)) (recur (inc k))))
    (assoc c
           :vs1-fe fe
           :vs1-ix (str-index (mapv first fe))
           :tail-ix (str-index (mapv (fn [e] (tail-of (first e))) fe))
           :name-pos name-pos
           :kn-exp (export-table (:kn c))
           :rt-exp (export-table (:rt c))
           :name-ix name-ix
           :value-leaves values
           :value-ix (str-index (mapv second values))
           :wat-exp (into {} (map (fn [k] [k (export-table (get c k))]) [:bt :slab-io :vars :program-runtime :closures :mesh]))
           :sig (member-sig-leaf vs1))))

(defn vs1-export "the pair's function index exported as nm, or nil" [c nm]
  (let [p (str-pos (:vs1-ix c) nm)] (if (< p 0) nil (second (nth (:vs1-fe c) p)))))

(defn vs1-name "the (last) export name of the pair's function index idx, or nil" [c idx]
  (let [v (u16-at (:name-pos c) (* 2 idx))] (if (= v 0) nil (first (nth (:vs1-fe c) (dec v))))))

(defn last-export-name? "nm is the last export name of its function" [c nm]
  (let [p (str-pos (:vs1-ix c) nm)] (and (>= p 0) (= (u16-at (:name-pos c) (* 2 (second (nth (:vs1-fe c) p)))) (inc p)))))

(defn by-tail "the pair's function indices exported under a name whose tail (past the last `/`) is t, in export order" [c t]
  (map (fn [p] (second (nth (:vs1-fe c) p))) (str-group (:tail-ix c) t)))

(defn has-tail? [c t] (>= (str-pos (:tail-ix c) t) 0))

(defn name-off "the baked offset of the interned string s, or nil" [c s]
  (let [p (str-pos (:name-ix c) s)] (if (< p 0) nil (first (nth (:interned-all c) p)))))

(defn value-off "the baked offset of a kernel value name's own leaf (value-interns), or nil" [c s]
  (let [p (str-pos (:value-ix c) s)] (if (< p 0) nil (first (nth (:value-leaves c) p)))))

(defn kn-export [c nm] (table-export (:kn-exp c) nm))
(defn rt-export [c nm] (table-export (:rt-exp c) nm))

(defn member-params [c idx] (.charCodeAt (:sig c) (* 2 (- idx (n-imports (:vs1 c))))))
(defn member-results [c idx] (.charCodeAt (:sig c) (inc (* 2 (- idx (n-imports (:vs1 c)))))))
(defn import-params [c i] (type-params (nth (:types (:vs1 c)) (nth (nth (:imports (:vs1 c)) i) 3))))
(defn import-key [c i] (let [im (nth (:imports (:vs1 c)) i)] (str (first im) "." (second im))))

(defn- export-idx [m nm]
  (let [e (some (fn [x] (when (and (= (first x) nm) (= (nth x 1) 0)) x)) (:exports m))]
    (if e (nth e 2) nil)))

(defn wat-export
  "the function export nm of the WAT module under key k (:bt :slab-io :vars :program-runtime :closures), or nil"
  [c k nm]
  (table-export (get (:wat-exp c) k) nm))

(defn- resolve-one
  "one WAT import (module mod, name nm, type ti) -> [its resolution, acc]"
  [c acc m mod nm ti]
  (cond
    (or (= mod "wasi_snapshot_preview1") (= mod "wasi"))
    (let [raw (nth (:types m) ti) w (:wasi acc)
          hit (index-where w (fn [x] (and (= (nth x 0) mod) (= (nth x 1) nm) (= (nth x 4) raw))))]
      (if (>= hit 0)
        [{:kind :wasi :rank hit} acc]
        [{:kind :wasi :rank (count w)} (assoc acc :wasi (conj w [mod nm ti (:label m) raw]))]))
    (= mod "bake")
    (let [off (or (name-off c nm) (value-off c nm))]
      (when (nil? off) (fail (str "bake." nm " is not an interned name in this pair, nor a kernel value name")))
      [{:kind :bk :rank (count (:bk acc))} (assoc acc :bk (conj (:bk acc) [(:label m) ti off nm]))])
    ;; THE LINK STUBS (mesh.vs's link/ inputs, and a mesh program/ row program-runtime does not export): a synthesized
    ;; body each, past the `bake.*` constants (synthesize-constants) — THE LINK writes the mesh link's own (the globals
    ;; image), and a corpus row the template does not carry (vs.core/prog-h-future-cancelled-throw) traps if reached
    (or (= mod "link") (and (= mod "program") (= (:label m) "mesh") (nil? (wat-export c :program-runtime nm))))
    [{:kind :link :rank (count (:link acc))} (assoc acc :link (conj (:link acc) [(:label m) ti (str mod "/" nm)]))]
    (= mod "program") [{:kind :sib :sib :program-runtime :nm nm} acc]
    (= mod "vars") [{:kind :sib :sib :vars :nm nm} acc]
    (= mod "closures") [{:kind :sib :sib :closures :nm nm} acc]
    (= mod "kernel")
    (let [t (kn-export c nm)] (if (nil? t) (fail (str "kernel." nm " not a kernel export")) [{:kind :kn :idx t} acc]))
    (= mod "runtime")
    (let [t (rt-export c nm)] (if (nil? t) (fail (str "runtime." nm " not a runtime export")) [{:kind :rt :idx t} acc]))
    (= mod "compiler")
    (let [t (vs1-export c nm)]
      (if (nil? t) (fail (str "compiler." nm " not an export of the pair")) [{:kind :vs1 :idx t} acc]))
    :else (fail (str (:label m) " import namespace " mod " unsupported"))))

(defn resolve-wat-imports
  "every WAT's function imports resolved, the WATs in link order (boot slab-io vars program-runtime interpreter
   closures mesh): :res {label [resolution …]}, the WASI floor :wasi (deduplicated by module, name and type — a set of
   capabilities, each row [mod nm ti label raw-type]), the `bake.*` constants :bk [label ti off nm], the link stubs
   :link [label ti name]"
  [c]
  (let [acc (reduce (fn [acc k]
                      (let [m (get c k) n (n-imports m)]
                        (loop [i 0 acc acc out ()]
                          (if (= i n)
                            (assoc-in acc [:res (:label m)] (vec (reverse-list out)))
                            (let [im (nth (:imports m) i)
                                  r (resolve-one c acc m (nth im 0) (nth im 1) (nth im 3))]
                              (recur (inc i) (second r) (cons (first r) out)))))))
                    {:wasi [] :bk [] :link [] :res {}}
                    [:bt :slab-io :vars :program-runtime :closures :mesh])]
    (merge c acc)))

;; ── the closure plan (closures.wat §C6b) ──────────────────────────────────────────────────────────────────────────

(defn- entry-int [o k] (let [v (jget o k)] (if (number? v) v 0)))

(defn plan-closures
  "THE BAKE-TIME TOTALITY ASSERTION: mkcloSources == mkcloMembers ⊎ mkcloExcluded (disjoint, total), every excluded
   cid dispositioned, every emitted cid interned and naming a member of the pair at the §C3 flattened signature
   (paramc = capc + argc, or capc + nfixed + 1 for a variadic entry, and one result) -> :closures-plan, one entry a cid
   {:cid :off :member :exp :capc :argc :nfixed :variadic}, and :closures-link: closures.wat links only over a member map
   (the manifest probe). A manifest with no mkcloMembers, or none in it, is not checked here: its applyval
   legs stay host legs to the census, and the precondition guard after it refuses (P1, P2)"
  [c]
  (if (empty? (:mkclo-members c))
    ;; no member map: closures.wat links over an empty one exactly when the template mints no closure either (the
    ;; template without the frozen pair, (A)(ii)); sources with no members stay refused by the guard (P1, P2)
    (assoc c :closures-plan [] :closures-link (empty? (:mkclo-sources c)))
    (let [src (mapv first (:mkclo-sources c))
          mem (:mkclo-members c)
          exc (:mkclo-excluded c)
          src-set (set src) mem-set (set (map first mem)) exc-set (set (map first exc))
          bad (concat (filter (fn [k] (not (or (contains? mem-set k) (contains? exc-set k)))) src)
                      (filter (fn [k] (contains? exc-set k)) (map first mem))
                      (filter (fn [k] (not (contains? src-set k))) (map first mem))
                      (filter (fn [k] (not (contains? src-set k))) (map first exc)))]
      (when (seq bad)
        (fail (str "--closures-emitter-arm REFUSED — the mint-set partition is not TOTAL (§C6b): " (first bad))))
      (doseq [e exc]
        (let [o (second e)]
          (when (or (nil? o) (empty? (str (jget o "reason"))) (empty? (str (jget o "disposition"))))
            (fail (str "--closures-emitter-arm REFUSED — excluded cid " (first e) " carries no written disposition")))))
      (let [plan (mapv (fn [e]
                         (let [cid (first e) o (second e)
                               member (jget o "member")
                               off (name-off c cid)
                               exp (vs1-export c member)
                               va (= true (jget o "variadic"))
                               nfixed (if va (entry-int o "nfixed") (entry-int o "argc"))
                               capc (entry-int o "capc")
                               want-p (+ capc nfixed (if va 1 0))]
                           (when (nil? off) (fail (str "NOT INTERNED " cid " — the chain compares an interned offset")))
                           (when (nil? exp) (fail (str "NO MEMBER " cid " -> " member " is not a vs1 export")))
                           (when (not (and (>= nfixed 0) (<= nfixed 2))) (fail (str "ARGC " nfixed " " cid " — outside {0,1,2} (§C3)")))
                           (when (not (and (= (member-params c exp) want-p) (= (member-results c exp) 1)))
                             (fail (str "SIG " cid " -> " member " is not (" want-p ")->1 (§C3)")))
                           (when (not= (+ capc nfixed (if va 1 0)) (entry-int o "paramc"))
                             (fail (str cid ": paramc " (entry-int o "paramc") " != capc + argc (§C3)")))
                           {:cid cid :off off :member member :exp exp :capc capc :argc (if va -1 (entry-int o "argc"))
                            :nfixed nfixed :variadic va}))
                       mem)]
        (assoc c :closures-plan plan :closures-link true)))))

;; ── the pair's imports that die in the hostless cut ───────────────────────────────────────────────────────────────

(def slab-io-map-legs {"u.m1" {:arr 0 :name 1 :shape :elem} "u.mc" {:arr 0 :name 1 :shape :cap :cap 2}
})

(def clo-legs (set ["u.C0" "u.C1" "u.C2" "u.C3" "u.C4"]))
(def applyval-legs (set ["u.W0" "u.W1" "u.W2" "u.W3"]))

(def ungrounded-consumers ["vs.ir/__vs-irVec" "vs.ir/quote-coll-wrap" "vs.ir/__vs-emitBindingsRaw"
                           "vs.ir/__vs-emitCatchesRaw" "vs.ir/__vs-irFnMulti" "vs.analyzer/__vs-jsConcat"])

(defn- first-import [c key] (index-where (:imports (:vs1 c)) (fn [im] (= (str (first im) "." (second im)) key))))

(defn- call-sites
  "every call site of the function indices in fs over the pair's bodies, in order: [def f at], `at` the immediate's
   offset in the pair (one walk of the whole code section)"
  [c fs]
  (let [vs1 (:vs1 c) nb (n-bodies vs1) s (:bytes vs1) nimp (n-imports vs1)]
    (loop [d 0 out ()]
      (if (= d nb)
        (reverse-list out)
        (let [out (wasm/reduce-sites (:wasm vs1) (+ nimp d)
                                  (fn [acc kind p] (if (= kind :func)
                                                     (let [v (wasm/uleb s p)] (if (some (fn [f] (= f v)) fs) (cons [d v p] acc) acc))
                                                     acc))
                                  out)]
          (when (nil? out) (fail (str "pair body " d " does not walk to its end")))
          (recur (inc d) out))))))

(defn plan-removals
  "the pair's function imports the hostless cut resolves in-module -> :removed {import index -> {:kind …}}: u.tr ->
   slab-io's tr · k.vj -> the slab vector builder's push · k.amc -> program-runtime's amc · h.V -> vars' vr-get · the
   slab-io map legs -> their synthesized arms · u.C0-C4 -> closures' clo<k> · u.W0-W3 ->
   clo-invoke<k> · h.n1 / h.n2 dropped at zero call sites. Also :slab-io-map, :clo and :applyval, the plans."
  [c]
  (let [vs1 (:vs1 c) imps (:imports vs1) nimp (count imps)
        program-runtime-exp (fn [nm] (export-idx (:program-runtime c) nm))
        slab-io-tr (export-idx (:slab-io c) "tr")
        vr-get (export-idx (:vars c) "vr-get")
        _ (when (nil? slab-io-tr) (fail "slab-io.wat exports no tr"))
        _ (when (or (nil? vr-get) (nil? (export-idx (:vars c) "vr-set"))) (fail "vars.wat must export vr-get + vr-set"))
        kn-conj (kn-export c "vec_conj_off")
        _ (when (nil? kn-conj) (fail "kernel exports no vec_conj_off"))
        removed (loop [i 0 m {}]
                  (if (= i nimp)
                    m
                    (let [k (import-key c i)]
                      (recur (inc i)
                             (cond
                               (= k "u.tr") (assoc m i {:kind :slab-io :exp slab-io-tr})
                               (= k "k.vj") (let [e (or (program-runtime-exp "accpush") (program-runtime-exp "vjl"))]
                                              (assoc m i (if e {:kind :program-runtime :exp e} {:kind :kn :idx kn-conj})))
                               (= k "k.amc") (let [e (program-runtime-exp "amc")] (if e (assoc m i {:kind :program-runtime :exp e}) m))
                               (= k "h.V") (assoc m i {:kind :vars :exp vr-get})
                               :else m)))))
        ;; the slab-io map legs: every member whose full name is interned and whose arity the leg can call, an arm of its own:
        ;; the core's walk prunes an arm by the one name it compares (boot.wat $lk_keycomp)
        slab-io-fe (:vs1-fe c)
        slab-io-map (vec (keep (fn [i]
                            (let [leg (get slab-io-map-legs (import-key c i))]
                              (when leg
                                {:key (import-key c i) :imp i :leg leg
                                 ;; a leg no template body calls has no arms (the template without the frozen pair)
                                 :called (seq (call-sites c [i]))
                                 :arms (vec (keep (fn [e]
                                                    (let [nm (first e) exp (second e) off (name-off c nm)
                                                          p (member-params c exp)]
                                                      (when (and off (= (member-results c exp) 1)
                                                                 (cond (= (:shape leg) :elem) (= p 1)
                                                                       (= (:shape leg) :cap) (= p 2)
                                                                       :else (>= p 1)))
                                                        {:nm nm :off off :exp exp :arity p})))
                                                  (if (seq (call-sites c [i])) slab-io-fe [])))})))
                          (range nimp)))
        _ (let [miss (if (some :called slab-io-map) (filter (fn [nm] (nil? (vs1-export c nm))) ungrounded-consumers) [])]
            (when (seq miss) (fail (str "--slab-io-map-remove REFUSED — the map-result consumers are not grounded in-module: " (first miss)))))
        removed (reduce (fn [m p] (assoc m (:imp p) {:kind :slab-io-map})) removed slab-io-map)
        ;; (the u.r1 reduce leg's arm is DELETED — D6-69 item 1: vs.reader/vs-find-max-arg's fold is a
        ;; native loop now, so no member imports u.r1 and there is no fold left to synthesize)
        hn (mapv (fn [k] (first-import c k)) ["h.n0" "h.n1" "h.n2"])
        _ (when (some (fn [i] (< i 0)) hn) (fail "--closures-hn-decl-drop REFUSED — h.n0 / h.n1 / h.n2 not all declared"))
        sites-of (let [all (call-sites c hn)] (fn [f] (filter (fn [x] (= (second x) f)) all)))
        ;; u.C0-C4 -> clo0-clo4 (signatures byte-identical, or the licence is void); every leg free under the posture
        closures (:closures c)
        clo (vec (keep (fn [i]
                         (let [k (import-key c i)]
                           (when (contains? clo-legs k)
                             (let [nm (str "clo" (.slice k 3)) idx (export-idx closures nm)]
                               (when (nil? idx) (fail (str "--closures-clo-remove: closures.wat exports no " nm)))
                               (when (not= (nth (:types vs1) (nth (nth imps i) 3))
                                           (nth (:types closures) (func-type closures (- idx (n-imports closures)))))
                                 (fail (str "--closures-clo-remove REFUSED — signature mismatch " k " vs closures/" nm)))
                               {:key k :imp i :nm nm :exp idx}))))
                       (range nimp)))
        ;; every leg is free under the posture (P3 and P4 grounded by --host-trap-stubs) but a leg an excluded cid
        ;; still constructs through, which stays the host route
        held (set (map (fn [capc] (str "u.C" capc)) (:excluded-capc c)))
        _ (when (and (seq clo) (every? (fn [p] (contains? held (:key p))) clo))
            (fail "--closures-clo-remove REFUSED — every u.C leg is held; nothing to remove"))
        clo (vec (filter (fn [p] (not (contains? held (:key p)))) clo))
        removed (reduce (fn [m p] (assoc m (:imp p) {:kind :closures :exp (:exp p)})) removed clo)
        applyval (vec (keep (fn [i]
                              (let [k (import-key c i)]
                                (when (contains? applyval-legs k)
                                  (let [nm (str "clo-invoke" (.slice k 3)) idx (export-idx closures nm)]
                                    (when (nil? idx) (fail (str "closures-applyval: closures.wat exports no " nm)))
                                    (when (not= (nth (:types vs1) (nth (nth imps i) 3))
                                                (nth (:types closures) (func-type closures (- idx (n-imports closures)))))
                                      (fail (str "closures-applyval REFUSED — signature mismatch " k " vs closures/" nm)))
                                    (when (contains? removed i) (fail (str "closures-applyval: " k " already resolved by another arm")))
                                    {:key k :imp i :nm nm :exp idx}))))
                            (range nimp)))
        _ (when (not= (count applyval) 4) (fail "closures-applyval: expected u.W0 u.W1 u.W2 u.W3 declared by the pair"))
        removed (reduce (fn [m p] (assoc m (:imp p) {:kind :closures :exp (:exp p)})) removed applyval)
        ;; h.n0-n2: a declaration drops only at zero call sites
        removed (reduce (fn [m i] (if (empty? (sites-of i)) (assoc m i {:kind :decl}) m)) removed hn)]
    (assoc c :removed removed :slab-io-map slab-io-map :clo clo :applyval applyval)))

;; ── the closures linked in, and the function index space ─────────────────────────────────────────────────────────

(def host-leg-modules (set ["u" "h" "k" "r"]))

(def member-value-names ["assoc" "conj" "disj" "dissoc" "pop" "vs.core/js-obj"
                      "vs.jit.wasm-numtype/arg-int32?" "vs.jit.wasm-numtype/arg-numeric?"
                      "vs.jit.wasm-numtype/arg-fold-safe-lit?"
                      ;; program-runtime's fallbacks into vs.core, reached as values (bake.pr-str / bake.first): the
                      ;; runtime applies them through invoke.d1 instead of importing the members
                      "pr-str" "first"])

(def slab-io-map-kn-ops ["vec_create" "vec_count" "vec_nth_off" "vec_conj_off" "read_block_type_tag"])

(defn- marks [n] (zeros n))
(defn- marked? [bm i] (= 1 (.charCodeAt bm i)))

(defn- marked-list "the marked indices, ascending" [bm]
  (let [n (.-length bm)] (loop [i (dec n) out ()] (if (< i 0) (vec out) (recur (dec i) (if (marked? bm i) (cons i out) out))))))

(defn- body-calls
  "the functions body d of m calls or takes a ref.func of (a call_indirect refused), in order"
  [m d why]
  (reverse-list (fold-refs m d (fn [acc kind v]
                                 (cond (= kind :func) (cons v acc)
                                       (= kind :type) (fail why)
                                       :else acc))
                           ())))

(defn- body-globals [m d] (reverse-list (fold-refs m d (fn [acc kind v] (if (= kind :global) (cons v acc) acc)) ())))

(defn- rank-leaf
  "index -> base + its rank among `included` (ascending), -1 elsewhere, over n indices, four bytes each"
  [n included base]
  (let [out (leaf (* 4 n))]
    (loop [i 0] (when (< i n) (put-i32 out (* 4 i) -1) (recur (inc i))))
    (loop [r 0] (when (< r (count included)) (put-i32 out (* 4 (nth included r)) (+ base r)) (recur (inc r))))
    out))

(defn rank-at [lf i] (i32-at lf (* 4 i)))

(defn plan-closures-linked
  "the runtime closure (from program-runtime's and the interpreter's runtime imports), the member-fn VALUES plan (Z3-v)
   and the kernel's values (kernel-value-names), the kernel closure (from every kernel target), and the kernel and
   runtime globals those bodies read -> :rt-included :kn-included (ascending) :kn-globals :rt-globals :members-plan :kv-plan
   :slab-io-map-kn :va-kn"
  [c]
  (let [rt (:rt c) kn (:kn c) rt-nimp (n-imports rt)
        rt-roots (map :idx (filter (fn [r] (= (:kind r) :rt)) (concat (get (:res c) "program-runtime") (get (:res c) "interpreter"))))
        rt-bm (marks (+ rt-nimp (n-bodies rt)))
        rt-kn (loop [stack rt-roots targets ()]
                (if (empty? stack)
                  targets
                  (let [f (first stack) stack (rest stack)]
                    (cond
                      (< f rt-nimp)
                      (let [im (nth (:imports rt) f)]
                        (when (= (first im) "host") (fail (str "runtime closure reaches host." (second im) " — that body cannot be hostless")))
                        (let [t (kn-export c (second im))]
                          (when (nil? t) (fail (str "runtime import " (first im) "." (second im) " not a kernel export")))
                          (recur stack (cons t targets))))
                      (marked? rt-bm f) (recur stack targets)
                      :else (do (put8 rt-bm f 1)
                                (recur (reduce (fn [st g] (cons g st)) stack
                                               (body-calls rt (- f rt-nimp) "runtime closure call_indirect — that body cannot be boot-baked"))
                                       targets))))))
        rt-included (marked-list rt-bm)
        slab-io-map-kn (mapv (fn [nm] (let [t (kn-export c nm)] (when (nil? t) (fail (str "--slab-io-map-arms needs kernel export " nm))) t))
                        slab-io-map-kn-ops)
        members-plan (mapv (fn [name]
                         (let [off (name-off c name)
                               _ (when (nil? off) (fail (str "Z3-v: " name " is not an interned name in this pair")))
                               t (tail-of name)
                               cands (concat (by-tail c t) (by-tail c (str "vs-" t)))
                               _ (when (not= (count cands) 1) (fail (str "Z3-v: " name " resolves to " (count cands) " exports")))
                               exp (first cands)
                               member (vs1-name c exp)
                               p (member-params c exp)
                               sig (get (:member-sigs c) member)]
                           (when (not= (member-results c exp) 1) (fail (str "Z3-v: " member " returns more than one result")))
                           (when (and (some? sig) (not= sig "r")) (fail (str "Z3-v: " member " has memberSigs '" sig "'")))
                           {:name name :off off :member member :exp exp :paramc p
                            :nfixed (if (= sig "r") (dec p) p) :variadic (= sig "r")}))
                       member-value-names)
        _ (doseq [v members-plan]
            (when (some (fn [p] (= (:off p) (:off v))) (:closures-plan c))
              (fail (str "Z3-v: " (:name v) "'s cid offset collides with a minted cid"))))
        ;; the kernel's values (kernel-value-names): each the member its name exports, plain, at clo-value-invoke3's
        ;; arity — a value arm in the d3 chain, its cid the name's leaf
        kv-plan (mapv (fn [name]
                        (let [off (value-off c name)
                              _ (when (nil? off) (fail (str "kernel value " name ": no leaf (value-interns) — the pair interns the name")))
                              exp (vs1-export c name)
                              _ (when (nil? exp) (fail (str "kernel value " name ": the pair exports no member of that name")))
                              member (vs1-name c exp)
                              p (member-params c exp)
                              sig (get (:member-sigs c) member)]
                          (when (not= (member-results c exp) 1) (fail (str "kernel value " member " returns more than one result")))
                          (when (not (or (nil? sig) (= sig ""))) (fail (str "kernel value " member " has memberSigs '" sig "'")))
                          (when (not= p 3) (fail (str "kernel value " member " takes " p " params — clo-value-invoke3 applies three")))
                          {:name name :off off :member member :exp exp :paramc p :nfixed p :variadic false}))
                      kernel-value-names)
        _ (doseq [v kv-plan]
            (when (or (some (fn [p] (= (:off p) (:off v))) (:closures-plan c)) (some (fn [p] (= (:off p) (:off v))) members-plan))
              (fail (str "kernel value " (:name v) "'s cid offset collides with a minted cid or a Z3-v value"))))
        host-kn (mapv (fn [nm] (let [t (kn-export c nm)] (when (nil? t) (fail (str "host-called kernel export " nm " is not a kernel export"))) t))
                      host-kernel-exports)
        va-kn (if (or (some :variadic (:closures-plan c)) (some :variadic members-plan))
                (mapv (fn [nm] (let [t (kn-export c nm)] (when (nil? t) (fail (str "§C3-v variadic arm needs kernel export " nm))) t))
                      ["vec_create" "vec_conj_off"])
                [])
        kn-roots (reduce (fn [st g] (cons g st)) () (concat (map :idx (filter (fn [r] (= (:kind r) :kn)) (mapcat (fn [l] (get (:res c) l)) ["boot" "slab-io" "vars" "program-runtime" "interpreter" "closures" "mesh"])))
                         (map :idx (filter (fn [r] (= (:kind r) :kn)) (vals (:removed c))))
                         slab-io-map-kn va-kn rt-kn host-kn))
        kn-bm (marks (n-bodies kn))
        _ (loop [stack kn-roots]
            (when (seq stack)
              (let [f (first stack) stack (rest stack)]
                (if (marked? kn-bm f)
                  (recur stack)
                  (do (put8 kn-bm f 1)
                      (recur (reduce (fn [st g] (if (marked? kn-bm g) st (cons g st))) stack
                                     (body-calls kn f "kernel call_indirect"))))))))
        kn-included (marked-list kn-bm)
        used-globals (fn [m included off]
                       (let [bm (marks (count (:globals m)))]
                         (doseq [f included] (doseq [g (body-globals m (- f off))] (put8 bm g 1)))
                         (marked-list bm)))
        kn-globals (used-globals kn kn-included 0)
        rt-globals (used-globals rt rt-included rt-nimp)
        n-vs1-globals (count (:globals (:vs1 c)))]
    (doseq [g kn-globals] (when (second (nth (:globals kn) g)) (fail (str "kernel global " g " init references another global"))))
    (doseq [g rt-globals] (when (second (nth (:globals rt) g)) (fail (str "runtime global " g " init references another global"))))
    (assoc c :rt-included rt-included :kn-included kn-included :kn-globals kn-globals :rt-globals rt-globals
             :members-plan members-plan :kv-plan kv-plan :slab-io-map-kn slab-io-map-kn :va-kn va-kn
             :kn-global-rank (rank-leaf (count (:globals kn)) kn-globals n-vs1-globals)
             :rt-global-rank (rank-leaf (count (:globals rt)) rt-globals (+ n-vs1-globals (count kn-globals)))
             ;; mesh's globals follow the runtime's in the cut's global section (emit-module)
             :mesh-global-base (+ n-vs1-globals (count kn-globals) (count rt-globals)))))

(defn plan-index-space
  "the function index space of the cut, in order: the kept imports (none under the trap stubs), the WASI floor, the
   pair's bodies, the kernel closure, the runtime closure, boot, slab-io, vars, program-runtime, the interpreter,
   closures, mesh, one trap stub per surviving host leg, then the synthesized bodies (dispatchers, …) from :dispatch-base"
  [c]
  (let [vs1 (:vs1 c) imps (:imports vs1) nimp (count imps)
        trap-legs (vec (filter (fn [i] (and (not (contains? (:removed c) i))
                                            (contains? host-leg-modules (first (nth imps i)))))
                               (range nimp)))
        kept (vec (filter (fn [i] (and (not (contains? (:removed c) i)) (not (some (fn [t] (= t i)) trap-legs)))) (range nimp)))
        n-kept (count kept) w (count (:wasi c)) ndef (n-bodies vs1)
        kn-base (+ n-kept w ndef)
        rt-base (+ kn-base (count (:kn-included c)))
        bt-base (+ rt-base (count (:rt-included c)))
        slab-io-base (+ bt-base (n-bodies (:bt c)))
        vars-base (+ slab-io-base (n-bodies (:slab-io c)))
        program-runtime-base (+ vars-base (n-bodies (:vars c)))
        closures-base (+ program-runtime-base (n-bodies (:program-runtime c)))
        mesh-base (+ closures-base (n-bodies (:closures c)))
        trap-base (+ mesh-base (n-bodies (:mesh c)))]
    (assoc c :trap-legs trap-legs :kept kept :n-kept n-kept :w w
             :kn-base kn-base :rt-base rt-base :bt-base bt-base :slab-io-base slab-io-base :vars-base vars-base :program-runtime-base program-runtime-base
             :closures-base closures-base :mesh-base mesh-base :trap-base trap-base :dispatch-base (+ trap-base (count trap-legs))
             :kn-rank (rank-leaf (n-bodies (:kn c)) (:kn-included c) kn-base)
             :rt-rank (rank-leaf (+ (n-imports (:rt c)) (n-bodies (:rt c))) (:rt-included c) rt-base)
             :trap-rank (rank-leaf nimp trap-legs trap-base))))

;; ── instruction bytes ─────────────────────────────────────────────────────────────────────────────────────────────

(defn op [b] (byte-str b))
(defn op-u [b n] (join-bytes [(byte-str b) (uleb n)]))
(defn local-get [i] (op-u 32 i))
(defn local-set [i] (op-u 33 i))
(defn i32-const [v] (join-bytes [(byte-str 65) (sleb v)]))
(defn call-op [f] (op-u 16 f))
(defn load-op [off] (join-bytes [(byte-str 40) (byte-str 2) (uleb off)]))
;; the one-byte and two-byte constants are ASCII: `char` makes them before the byte table exists, `str` its text (a
;; char is its own value class, UP1 A1 — join-bytes counts strings; none starts with 0x01)
(def if-void (str (char 4) (char 64)))
(def block-void (str (char 2) (char 64)))
(def loop-void (str (char 3) (char 64)))
(def end-op (str (char 11)))
(def return-op (str (char 15)))
(def unreachable-op (str (char 0)))
(def eq-op (str (char 70)))
(def eqz-op (str (char 69)))
(def gt-s-op (str (char 74)))
(def lt-s-op (str (char 72)))
(def lt-u-op (str (char 73)))
(def shl-op (str (char 116)))
(def or-op (str (char 114)))
(defn- one-i32-local [] (join-bytes [(byte-str 1) (byte-str 1) (byte-str 127)]))
(def no-locals (str (char 0)))

;; ── the function index space, as maps from each module's own indices ──────────────────────────────────────────────

(defn map-kn-func [c f]
  (let [t (rank-at (:kn-rank c) f)] (when (< t 0) (fail (str "kn func " f " not in closure"))) t))

(defn map-rt-func [c f]
  (let [rt (:rt c)]
    (if (< f (n-imports rt))
      (let [im (nth (:imports rt) f)]
        (when (= (first im) "host") (fail (str "runtime host." (second im) " reached the output map")))
        (map-kn-func c (kn-export c (second im))))
      (let [t (rank-at (:rt-rank c) f)] (when (< t 0) (fail (str "rt func " f " not in closure"))) t))))

(defn host-leg-idx [c i]
  (let [t (rank-at (:trap-rank c) i)] (if (>= t 0) t (index-where (:kept c) (fn [k] (= k i))))))

(defn map-vs1-func
  "a pair function index in the cut: a removed import to its in-module replacement, an import the bake dispatches to
   its dispatcher, any other import to its trap stub (or kept import), a body to its place after the imports"
  [c f]
  (let [vs1 (:vs1 c) nimp (n-imports vs1)]
    (if (>= f nimp)
      (+ (- f nimp) (:n-kept c) (:w c))
      (let [rm (get (:removed c) f)]
        (if rm
          (let [k (:kind rm)]
            (cond
              (= k :kn) (map-kn-func c (:idx rm))
              (= k :slab-io) (+ (:slab-io-base c) (- (:exp rm) (n-imports (:slab-io c))))
              (= k :program-runtime) (+ (:program-runtime-base c) (- (:exp rm) (n-imports (:program-runtime c))))
              (= k :slab-io-map)
              (let [d (get (:dispatch c) f)]
                (when (nil? d) (fail (str (name k) " leg " f " removed but no dispatch body synthesized")))
                (+ (:dispatch-base c) d))
              (= k :closures) (+ (:closures-base c) (- (:exp rm) (n-imports (:closures c))))
              (= k :decl) (fail (str (import-key c f) " was DECLARATION-DROPPED but a call site reached the index map"))
              :else (+ (:vars-base c) (- (:exp rm) (n-imports (:vars c))))))
          (let [d (get (:dispatch c) f)]
            (if (some? d) (+ (:dispatch-base c) d) (host-leg-idx c f))))))))

(def sib-base {:vars :vars-base :program-runtime :program-runtime-base :closures :closures-base :mesh :mesh-base})

(defn sib-export [c sib nm]
  (let [m (get c sib) idx (wat-export c sib nm)]
    (when (nil? idx) (fail (str (name sib) " WAT exports no " nm)))
    (+ (get c (get sib-base sib)) (- idx (n-imports m)))))

(def wat-keys {"boot" :bt "slab-io" :slab-io "vars" :vars "program-runtime" :program-runtime "closures" :closures "mesh" :mesh})
(def wat-base {"boot" :bt-base "slab-io" :slab-io-base "vars" :vars-base "program-runtime" :program-runtime-base "closures" :closures-base
               "mesh" :mesh-base})

(defn map-wat-func
  "a function index of the WAT module labelled lab, in the cut"
  [c lab f]
  (let [m (get c (get wat-keys lab)) nimp (n-imports m)]
    (if (>= f nimp)
      (+ (get c (get wat-base lab)) (- f nimp))
      (let [r (nth (get (:res c) lab) f) k (:kind r)]
        (cond
          (= k :wasi) (+ (:n-kept c) (:rank r))
          (= k :kn) (map-kn-func c (:idx r))
          (= k :rt) (map-rt-func c (:idx r))
          (= k :sib) (sib-export c (:sib r) (:nm r))
          (= k :bk) (+ (:bk-base c) (:rank r))
          (= k :link) (+ (:link-base c) (:rank r))
          :else (map-vs1-func c (:idx r)))))))

(defn plan-type-bases
  "where each module's types start in the cut's type section: the pair's, then the kernel's, the runtime's, boot,
   slab-io, vars, program-runtime, the interpreter, closures, mesh -> :type-base {label base}"
  [c]
  (let [order [[:vs1 "vs1"] [:kn "kernel"] [:rt "runtime"] [:bt "boot"] [:slab-io "slab-io"] [:vars "vars"] [:program-runtime "program-runtime"] [:closures "closures"]
               [:mesh "mesh"]]]
    (assoc c :type-base (loop [k 0 base 0 m {}]
                          (if (= k (count order))
                            m
                            (let [[key l] (nth order k)] (recur (inc k) (+ base (count (:types (get c key)))) (assoc m l base))))))))

(defn map-type [c lab t] (+ (get (:type-base c) lab) t))

(defn program-runtime-target [c nm]
  (let [e (wat-export c :program-runtime nm)]
    (when (nil? e) (fail (str "program-runtime.wat exports no " nm)))
    (map-wat-func c "program-runtime" e)))

;; ── program-runtime dispatch synthesis: a by-name dispatcher per call-by-name leg ───────────────────────────────
;; Each dispatcher compares the leg's interned-name operand against every arm's baked offset and forwards the call:
;; the GROUND rows (ground.json — program-runtime's twins, each behind its guard), then every member of the pair whose
;; full name is interned and whose plain signature fits the leg, then the bare-name aliases and the mis-qualified
;; bridge spellings; the tail calls the leg's trap stub.

(def member-excluded-tails (set ["__vs-defMeta" "__vs_defMeta" "__vs-throwErr" "__vs_throwErr"]))
(defn member-excluded? [nm] (contains? member-excluded-tails (tail-of nm)))
(defn sig-plain? [c nm] (let [s (get (:member-sigs c) nm)] (or (nil? s) (= s ""))))
(defn starts-with? [s pre] (and (>= (.-length s) (.-length pre)) (= (.slice s 0 (.-length pre)) pre)))

(def c2-alias-members
  "the explicit `-c2-` spellings beside the `-c2-<bare><arity>` rule (the roster's `members`)"
  {"nth" ["-c2-nth2" "-c2-nth3"] "conj" ["-c2-conj2" "-c2-conj-vals"] "get" ["-c2-get2" "-c2-get3"]
   "vector" ["-c2-vector0" "-c2-vector1" "-c2-vector2" "-c2-vector4"] "assoc" ["-c2-assoc3"]
   "hash-map" ["-c2-hash-map0" "-c2-hash-map4"] "hash-set" ["-c2-hash-set0"]})

(defn- digits? [s] (every? (fn [i] (let [ch (.charCodeAt s i)] (and (>= ch 48) (<= ch 57)))) (range (.-length s))))

(defn- distinct-ordered
  "xs without repeats, first occurrences in order (a short list: a persistent set costs ~21 KB an element here)"
  [xs]
  (reverse-list (reduce (fn [out x] (if (some (fn [y] (= y x)) out) out (cons x out))) () xs)))

(defn- c2-alias-cands [c bare]
  (let [pre (str "-c2-" bare)
        rule (mapcat (fn [t] (if (and (starts-with? t pre) (digits? (.slice t (.-length pre)))) (by-tail c t) []))
                     (:c2-tails c))
        roster (mapcat (fn [m] (by-tail c m)) (get c2-alias-members bare []))]
    (concat rule roster)))

(defn plan-names
  "the name sets the dispatchers read: the GROUND rows by leg (a named guard to its spec), the bare interned names
   (sorted; a `__vs` name only when the pair exports that tail), the mis-qualified bridge spellings (sorted), the
   `-c2-` tails in first-export order"
  [c]
  (let [doc (:ground-doc c)
        guards (into {} (:guards doc))
        ground (reduce (fn [m r]
                         (let [g (jget r "guard")
                               g (if (string? g)
                                   (let [x (get guards g)] (when (nil? x) (fail (str "ground.json: " (jget r "leg") " " (jget r "name") " names no guard " g))) x)
                                   g)
                               leg (jget r "leg")]
                           (assoc m leg (conj (get m leg []) [(jget r "name") (jget r "target") g]))))
                       {} (:rows doc))
        strs (map second (:interned c))
        bare (sort-strings (vec (filter (fn [s] (and (> (.-length s) 0) (< (byte-index s "/") 0)
                                                     (or (not (starts-with? s "__vs")) (has-tail? c s))))
                                        strs)))
        misq (sort-strings (vec (filter (fn [s] (and (>= (byte-index s "/") 0) (starts-with? (tail-of s) "__vs")
                                                     (not (last-export-name? c s))))
                                        strs)))
        c2-tails (vec (distinct-ordered (filter (fn [t] (starts-with? t "-c2-")) (map (fn [e] (tail-of (first e))) (:vs1-fe c)))))]
    (let [c (assoc c :ground ground :c2-tails c2-tails)
          fe (:vs1-fe c)
          facts (leaf (* 5 (count fe)))]
      (loop [k 0]
        (when (< k (count fe))
          (let [nm (first (nth fe k)) off (name-off c nm)]
            (put-i32 facts (* 5 k) (if (nil? off) -1 off))
            (put8 facts (+ 4 (* 5 k)) (+ (if (member-excluded? nm) 1 0) (if (sig-plain? c nm) 2 0)))
            (recur (inc k)))))
      (assoc c :member-facts facts
               :bare (mapv (fn [b] [b (name-off c b) (member-excluded? b)
                                    (distinct-ordered (concat (by-tail c b) (by-tail c (str "vs-" b)) (c2-alias-cands c b)))])
                           bare)
               :misq (mapv (fn [m] [m (name-off c m) (member-excluded? m) (distinct-ordered (by-tail c (tail-of m)))]) misq)))))

(defn- guard-terms
  "a guard spec -> its terms, outermost first: every `pos` local is a positive offset, every `str` local a kernel
   string, every `nil` local 0 (a number n is the legacy {pos [n] str [n]})"
  [c g]
  (let [g (if (number? g) [["pos" [g]] ["str" [g]]] g)
        str-is (map-kn-func c (kn-export c "string_is_string"))
        terms (concat (map (fn [i] (join-bytes [(local-get i) (i32-const 0) gt-s-op])) (or (jget g "pos") []))
                      (map (fn [i] (join-bytes [(local-get i) (call-op str-is)])) (or (jget g "str") []))
                      (map (fn [i] (join-bytes [(local-get i) eqz-op])) (or (jget g "nil") [])))]
    (when (empty? terms) (fail "guard spec has no terms"))
    terms))

(defn- plain-member?
  "the export at position k of the pair's function exports is interned, not excluded, plain-signed"
  [c k]
  (let [fl (.charCodeAt (:member-facts c) (+ 4 (* 5 k)))]
    (and (>= (i32-at (:member-facts c) (* 5 k)) 0) (= (bit-and fl 1) 0) (= (bit-and fl 2) 2))))

(defn- alias-arms
  "the alias pass over [name off excluded? candidates] rows: an arm where exactly one candidate fits (arity and a plain
   signature) -> [armed arms]"
  [c rows armed fits?]
  (loop [rs (seq rows) armed armed out ()]
    (if (empty? rs)
      [armed (reverse-list out)]
      (let [[nm off excl cands] (first rs)]
        (if (or (contains? armed nm) excl)
          (recur (rest rs) armed out)
          (let [ok (filter (fn [e] (and (fits? e) (sig-plain? c (vs1-name c e)))) cands)]
            (if (= (count ok) 1)
              (recur (rest rs) (conj armed nm) (cons {:nm nm :off off :target (first ok) :member true :alias true} out))
              (recur (rest rs) armed out))))))))

(defn- leg-arms
  "the arms of the dispatcher for pair import i (P params): GROUND rows, then (a u.f<n> leg) the members, the bare
   aliases and the mis-qualified bridges -> [arm …], each {:nm :off :target :guard :member :alias}"
  [c i key uf? p]
  (let [ground-arms (keep (fn [[nm target g]] (let [off (name-off c nm)] (when off {:nm nm :off off :target target :guard g})))
                          (get (:ground c) key []))
        fits? (fn [e] (and (= (member-params c e) (dec p)) (= (member-results c e) 1)))]
    (if (not uf?)
      (vec ground-arms)
      (let [fe (:vs1-fe c)
            members (loop [k 0 armed (set (map :nm ground-arms)) out ()]
                      (if (= k (count fe))
                        [armed (reverse-list out)]
                        (let [[nm e] (nth fe k)]
                          (if (and (plain-member? c k) (fits? e) (not (contains? armed nm)))
                            (recur (inc k) (conj armed nm) (cons {:nm nm :off (i32-at (:member-facts c) (* 5 k)) :target e :member true} out))
                            (recur (inc k) armed out)))))
            bare (alias-arms c (:bare c) (first members) fits?)
            misq (alias-arms c (:misq c) (first bare) fits?)]
        (vec (concat ground-arms (second members) (second bare) (second misq)))))))

(defn- dispatcher-body
  "the dispatcher for pair import i: each arm `(if (i32.eq name off) (… (return (call target args))))`, a guarded arm
   nested behind its terms; for a host leg (h.*) the same arms again with the name compared by TEXT (program-runtime's
   leafeq, the link's own name-arm compare) in place of i32.eq; the tail passes every param to the leg's trap stub.
   leafeq, not a compare of its own: THE LINK's core walk reads `i32.eq` and `call leafeq` as an arm's comparand, so the
   name never becomes a value (boot.vs $lk_comparand, §5.9) — MEASURED with a compare of its own (program-runtime's
   leg:text-eq, 2026-11-17): the landing's core walk took the coarse fallback, `E 1480 31988 1 0`, and byform-land refused.
   THE TEXT ARMS (the macro lane U2, 2026-11-17): a linked program's name operand is the baked leaf (THE LINK relocates
   it by text), so its call is taken by an identity arm and never reaches them. A record THE SESSION loads keeps the
   compile heap's leaf of the same text (no link relocates it), which no identity arm matches: before, every method call
   of loaded code fell to the trap and threw its name (MEASURED, image 013a4daf: probes/cc3's loaded .indexOf,
   .toLowerCase, .startsWith; cc1's .charCodeAt; three of eve.flat.chunk's E rows)"
  [c i p arms]
  (let [h? (= (first (nth (:imports (:vs1 c)) i)) "h")
        name-idx (if h? 1 0)
        args (if h? (cons 0 (range 2 p)) (range 1 p))
        arm-bytes (fn [a cmp]
                    (let [inner (if (= (:target a) ":trap")
                                  [unreachable-op]
                                  (concat (map local-get args)
                                          [(call-op (if (:member a) (map-vs1-func c (:target a)) (program-runtime-target c (:target a)))) return-op]))
                          block (if (nil? (:guard a))
                                  inner
                                  (reduce (fn [blk t] (concat [t if-void] blk [end-op])) inner (reverse-list (seq (guard-terms c (:guard a))))))]
                      (join-bytes (concat [(local-get name-idx) (i32-const (:off a)) cmp if-void] block [end-op]))))
        text-eq (if h? (call-op (program-runtime-target c "leafeq")) nil)]
    (join-bytes (concat [no-locals] (map (fn [a] (arm-bytes a eq-op)) arms)
                        (if h? (map (fn [a] (arm-bytes a text-eq)) arms) [])
                        (map local-get (range p)) [(call-op (host-leg-idx c i)) end-op]))))

;; the slab-io map legs (u.m1 / u.mc): per armed member, an in-module map over the collection operand — a box wrapper
;; unwrapped by its INT32 typekey, then a builder handle, a FORM, or (the +256 tag, tested last) a kernel T_VEC — its
;; results pushed into a slab vector builder; outside that domain the removed leg traps
(def tk-forms [1986356000 1818850164 1835102240 1936028704])   ;; 'vec ' 'list' 'map ' 'set '

(defn- slab-io-ctx [c plan]
  (let [p (import-params c (:imp plan))]
    {:leg (:leg plan) :li p :ln (+ p 1) :lo (+ p 2) :le (+ p 3) :lv (+ p 4)
     :acc-new (call-op (program-runtime-target c "accnew")) :acc-push (call-op (program-runtime-target c "accpush")) :fnth (call-op (program-runtime-target c "fnth"))
     :tag (call-op (map-kn-func c (kn-export c "read_block_type_tag")))
     :vcount (call-op (map-kn-func c (kn-export c "vec_count")))
     :vnth (call-op (map-kn-func c (kn-export c "vec_nth_off")))}))

(defn- slab-io-loop-body [c z nth-of arm]
  (let [leg (:leg z)]
    (concat [(local-get (:li z)) (local-get (:ln z)) (op 78) (op-u 13 1)] nth-of [(local-set (:le z))]
            (concat [(local-get (:lo z)) (local-get (:le z))]
                    (if (= (:shape leg) :cap) [(local-get (:cap leg))] [])
                    [(call-op (map-vs1-func c (:exp arm))) (:acc-push z) (local-set (:lo z))])
            [(local-get (:li z)) (i32-const 1) (op 106) (local-set (:li z)) (op-u 12 0)])))

(defn- slab-io-build
  "n = <count>; out = a fresh builder; i = 0; loop: el = <nth>; out = push(out, member(el …)); return out"
  [c z cnt nth-of arm]
  (concat cnt [(local-set (:ln z)) (:acc-new z) (local-set (:lo z)) (i32-const 0) (local-set (:li z)) block-void loop-void]
          (slab-io-loop-body c z nth-of arm)
          [end-op end-op (local-get (:lo z)) return-op]))

(defn- big-offset? [l] [(local-get l) (i32-const 65536) (op 79) if-void])

(defn- slab-io-form-at [lv]
  (mapcat (fn [k] (concat [(local-get lv) (load-op 0) (i32-const (nth tk-forms k)) eq-op] (if (> k 0) [(op 114)] []))) (range 4)))

(defn- slab-io-arm [c z arm]
  (let [leg (:leg z) lv (:lv z) li (:li z) shl (op 116) add (op 106)
        resolve-v (concat [(local-get (:arr leg)) (local-set lv)] (big-offset? lv)
                          [(local-get lv) (load-op 0) (i32-const -791621423) eq-op if-void
                           (local-get lv) (load-op 16) (local-set lv) end-op end-op])
        accb (concat (big-offset? lv) [(local-get lv) (load-op 0) (i32-const 1111704385) eq-op if-void]
                     (slab-io-build c z [(local-get lv) (load-op 28)]
                               [(local-get lv) (load-op 24) (local-get li) (i32-const 2) shl add (load-op 24)] arm)
                     [end-op end-op])
        form (concat (big-offset? lv) (slab-io-form-at lv) [if-void]
                     (slab-io-build c z [(local-get lv) (load-op 16)] [(local-get lv) (local-get li) (i32-const 2) shl add (load-op 24)] arm)
                     [end-op end-op])
        vec-leg (concat (big-offset? lv) [(local-get lv) (:tag z) (i32-const 18) eq-op if-void]
                        (slab-io-build c z [(local-get lv) (:vcount z)] [(local-get lv) (local-get li) (:vnth z)] arm)
                        [end-op end-op])]
    (join-bytes (concat [(local-get (:name leg)) (i32-const (:off arm)) eq-op if-void
                         (local-get (:arr leg)) (i32-const 0) gt-s-op if-void]
                        resolve-v accb form vec-leg [end-op end-op]))))

(defn- slab-io-map-body [c plan]
  (let [z (slab-io-ctx c plan) i (:imp plan) p (import-params c i)
        tail (if (contains? (:removed c) i) [unreachable-op] (concat (map local-get (range p)) [(call-op (host-leg-idx c i))]))]
    (join-bytes (concat [(bytes-of-ints [1 5 127])] (map (fn [arm] (slab-io-arm c z arm)) (:arms plan)) tail [end-op]))))

(defn synthesize-dispatch
  "the dispatchers, in order: one per call-by-name leg the pair keeps (GROUND rows or a u.f<n>), then the slab-io map legs,
   then the slab-io dispatch -> :dispatch-bodies [[bytes type] …], :dispatch {import -> rank}, :sym-arms (the u.f<n> arms, one
   `arm` row each)"
  [c]
  (let [vs1 (:vs1 c) nimp (n-imports vs1) base (:dispatch-base c)
        program-runtime (loop [i 0 bodies () disp {} arms-out ()]
             (if (= i nimp)
               [(reverse-list bodies) disp (reverse-list arms-out)]
               (let [im (nth (:imports vs1) i) key (import-key c i)
                     uf? (and (= (first im) "u") (= (.-length (second im)) 2) (= (.slice (second im) 0 1) "f") (digits? (.slice (second im) 1)))]
                 (if (or (contains? (:removed c) i) (and (nil? (get (:ground c) key)) (not uf?)))
                   (recur (inc i) bodies disp arms-out)
                   (let [p (import-params c i) arms (leg-arms c i key uf? p)]
                     (if (empty? arms)
                       (recur (inc i) bodies disp arms-out)
                       (let [rank (count disp)
                             b (dispatcher-body c i p arms)
                             rows (if uf? (map (fn [a] {:nm (:nm a) :off (:off a) :n (dec p) :disp (+ base rank)
                                                         :guarded (some? (:guard a)) :member (true? (:member a))
                                                         :alias (true? (:alias a)) :trap (= (:target a) ":trap")})
                                               arms)
                                      [])]
                         (recur (inc i) (cons [b (nth im 3)] bodies) (assoc disp i rank) (reduce (fn [l r] (cons r l)) arms-out rows)))))))))
        [bodies disp sym-arms] program-runtime
        c (assoc c :dispatch disp)
        slab-io (reduce (fn [[bodies disp] plan]
                     (if (empty? (:arms plan))
                       [bodies disp]
                       [(conj bodies [(slab-io-map-body c plan) (nth (nth (:imports vs1) (:imp plan)) 3)]) (assoc disp (:imp plan) (count bodies))]))
                   [(vec bodies) disp] (:slab-io-map c))
        [bodies disp] slab-io]
    (assoc c :dispatch-bodies bodies :dispatch disp :sym-arms sym-arms)))

;; ── closures §C5: the cid -> member dispatch, one compare chain per invoke arity ──────────────────────────────────────

(defn- chain-body
  "invoke.d<k>, of type ti in the cut (closures.wat's $d<k>t, its dispatch table's entry k): THE LINK's row prologue
   (boot.wat $lk_rowpro — a cid below 65536 is a link's funcref-table row R, applied through entry 4R + k: the cut
   mints no row, and a link that rewrites the chain puts its own in front), then per planned closure of arity k,
   `(if (i32.eq cid off) (return (call member caps… args…)))` — the captures through clo-cap-at, a variadic cid's
   trailing args packed into a fresh kernel vec, a member-fn VALUE (Z3-v, and the kernel's: kernel-value-names) at its
   own arity (a rest member at every k >= nfixed); the tail traps (§C4). Where the pair keeps its u.C<k> host leg, a
   plain arm whose captures hold a host handle (a negative i32) declines the call to that leg (Q8)"
  [c k ti cap-at vec-new vec-conj decline]
  (let [plan (:closures-plan c) scratch (+ k 2)
        prologue (join-bytes (concat [(local-get 0) (i32-const 65536) lt-u-op if-void] (map local-get (range (+ k 2)))
                                     [(local-get 0) (i32-const 2) shl-op (i32-const k) or-op (op-u 17 ti) (byte-str 0)
                                      return-op end-op]))
        arm (fn [p pieces] (join-bytes (concat [(local-get 0) (i32-const (:off p)) eq-op if-void] pieces
                                                [(call-op (map-vs1-func c (:exp p))) return-op end-op])))
        caps (fn [p] (mapcat (fn [i] [(local-get 1) (i32-const i) (call-op cap-at)]) (range (:capc p))))
        fixed (fn [n] (map (fn [i] (local-get (+ 2 i))) (range n)))
        packed (fn [p] (when (< vec-new 0) (fail "a variadic arm needs the kernel's vec_create / vec_conj_off"))
                 (concat [(call-op vec-new)] (mapcat (fn [i] [(local-get (+ 2 i)) (call-op vec-conj)]) (range (:nfixed p) k))))
        guard (fn [p] (if (and (>= decline 0) (> (:capc p) 0))
                        (concat [(i32-const 0) (local-set scratch)]
                                (mapcat (fn [i] [(local-get 1) (i32-const i) (call-op cap-at) (i32-const 0) lt-s-op
                                                 (local-get scratch) or-op (local-set scratch)])
                                        (range (:capc p)))
                                [(local-get scratch) if-void (local-get 1)] (fixed k) [(call-op decline) return-op end-op])
                        []))
        guarded? (and (>= decline 0) (some (fn [p] (and (= (:argc p) k) (> (:capc p) 0))) plan))
        variadic (map (fn [p] (arm p (concat (caps p) (fixed (:nfixed p)) (packed p))))
                      (filter (fn [p] (and (:variadic p) (<= (:nfixed p) k))) plan))
        values (map (fn [p] (arm p (concat (fixed (:nfixed p)) (if (:variadic p) (packed p) []))))
                    (filter (fn [p] (if (:variadic p) (<= (:nfixed p) k) (= (:paramc p) k))) (concat (:members-plan c) (:kv-plan c))))
        plain (map (fn [p] (arm p (concat (guard p) (caps p) (fixed k))))
                   (filter (fn [p] (and (not (:variadic p)) (= (:argc p) k))) plan))]
    (join-bytes (concat [(if guarded? (one-i32-local) no-locals) prologue] variadic values plain [unreachable-op end-op]))))

(defn- chain-type?
  "the raw type text t is (i32 × n) -> i32 (n < 128): closures.wat's $d<k>t, n = k + 2"
  [t n]
  (and (= (.-length t) (+ n 4)) (= (.charCodeAt t 0) 96) (= (.charCodeAt t 1) n)
       (every? (fn [i] (= (.charCodeAt t (+ 2 i)) 127)) (range n))
       (= (.charCodeAt t (+ n 2)) 1) (= (.charCodeAt t (+ n 3)) 127)))

(defn synthesize-chains
  "invoke.d0-d3 appended to the dispatch bodies, each of closures.wat's $d<k>t: the dispatch table's four entries
   (emit-module) -> :invoke-idx {\"d<k>\" funcidx}"
  [c]
  (let [closures (:closures c) vs1 (:vs1 c)
        cap-at (let [e (wat-export c :closures "clo-cap-at")] (when (nil? e) (fail "closures.wat exports no clo-cap-at (§C2 accessor)"))
                 (+ (:closures-base c) (- e (n-imports closures))))
        vec-new (if (seq (:va-kn c)) (map-kn-func c (first (:va-kn c))) -1)
        vec-conj (if (seq (:va-kn c)) (map-kn-func c (second (:va-kn c))) -1)
        planned (set (map :cid (:closures-plan c)))
        armed (set (map :cid (filter (fn [p] (if (:variadic p) (<= (:nfixed p) 3) (<= (:argc p) 3))) (:closures-plan c))))]
    (when (not= (count planned) (count armed)) (fail "invoke chains do not reach every planned cid — §C6 partial chain"))
    (loop [k 0 bodies (:dispatch-bodies c) idx {}]
      (if (= k 4)
        (assoc c :dispatch-bodies bodies :invoke-idx idx)
        (let [nm (str "d" k)
              ti (index-where (:types closures) (fn [t] (chain-type? t (+ k 2))))
              uc (index-where (:imports vs1) (fn [im] (and (= (first im) "u") (= (second im) (str "C" k)))))
              decline (if (and (>= uc 0) (not (contains? (:removed c) uc)) (some (fn [i] (= i uc)) (:kept c)))
                        (host-leg-idx c uc)
                        -1)]
          (when (< ti 0) (fail (str "closures.wat declares no type $d" k "t — §C5's dispatch entry " k " has no type")))
          (recur (inc k)
                 (conj bodies [(chain-body c k (map-type c "closures" ti) cap-at vec-new vec-conj decline) (map-type c "closures" ti)])
                 (assoc idx nm (+ (:dispatch-base c) (count bodies)))))))))

;; ── the synthesized constants: `bake.*` offsets, the def literals ────────────────────────────────────────────────────

(defn- def-ws? [ch] (or (= ch 32) (= ch 9) (= ch 10) (= ch 13) (= ch 12) (= ch 11)))

(defn- skip-ws [s p] (let [n (.-length s)] (loop [p p] (if (and (< p n) (def-ws? (.charCodeAt s p))) (recur (inc p)) p))))

(defn- token-end
  "past a run of characters that are neither whitespace nor a paren"
  [s p]
  (let [n (.-length s)]
    (loop [p p] (if (and (< p n) (let [ch (.charCodeAt s p)] (not (or (def-ws? ch) (= ch 40) (= ch 41))))) (recur (inc p)) p))))

(defn- hex-char? [ch] (or (and (>= ch 48) (<= ch 57)) (and (>= ch 97) (<= ch 102)) (and (>= ch 65) (<= ch 70))))

(defn- close-after? [s e] (let [w (skip-ws s e)] (and (< w (.-length s)) (= (.charCodeAt s w) 41))))

(defn- literal-end
  "past `-?(0x[hex]+|[0-9]+)` at p when a `\\s*)` follows it, else -1 (a JS regex's reading, backtracking included)"
  [s p]
  (let [n (.-length s) q (if (and (< p n) (= (.charCodeAt s p) 45)) (inc p) p)
        hex-e (if (and (< (inc q) n) (= (.charCodeAt s q) 48) (= (.charCodeAt s (inc q)) 120))
                (loop [e (+ q 2)] (if (and (< e n) (hex-char? (.charCodeAt s e))) (recur (inc e)) e))
                -1)
        dec-e (loop [e q] (if (and (< e n) (let [ch (.charCodeAt s e)] (and (>= ch 48) (<= ch 57)))) (recur (inc e)) e))]
    (cond (and (> hex-e (+ q 2)) (close-after? s hex-e)) hex-e
          (and (> dec-e q) (close-after? s dec-e)) dec-e
          :else -1)))

(defn- literal-value
  "Number(text) | 0 — a negative hex spelling is NaN, so 0"
  [s p e]
  (let [neg? (= (.charCodeAt s p) 45) q (if neg? (inc p) p)
        hex? (and (> (- e q) 1) (= (.charCodeAt s (inc q)) 120))
        v (if hex?
            (if neg? 0 (loop [i (+ q 2) v 0] (if (< i e) (recur (inc i) (+ (* v 16) (let [ch (.charCodeAt s i)] (cond (<= ch 57) (- ch 48) (>= ch 97) (- ch 87) :else (- ch 55))))) v)))
            (loop [i q v 0] (if (< i e) (recur (inc i) (+ (* v 10) (- (.charCodeAt s i) 48))) v)))
        v (if neg? (- 0 v) v)
        w (mod v 4294967296)]
    (if (>= w 2147483648) (- w 4294967296) w)))

(defn- line-starts
  "the offsets where a line of s starts with `head` and a whitespace character, ascending (the sources' lines end
   in \\n alone)"
  [s head]
  (let [n (.-length s) h (.-length head) pat (str "\n" head)
        ws-after? (fn [p] (and (< (+ p h) n) (def-ws? (.charCodeAt s (+ p h)))))]
    (loop [p 0 out (if (and (>= n h) (= (.slice s 0 h) head) (ws-after? 0)) (list 0) ())]
      (let [i (__vs-rt-str-find s pat p)]
        (if (nil? i)
          (reverse-list out)
          (recur (inc i) (if (ws-after? (inc i)) (cons (inc i) out) out)))))))

(def def-literal-sources ["reader.vs" "ir.vs" "analyzer_scope.vs" "macros.vs" "analyzer.vs" "core.vs"
                          "jit/wasm_numtype.vs" "jit/wasm_builder.vs" "jit_wasm.vs" "jit/runtime_abi.vs"
                          "compiler_utils.vs" "wasm/backend.vs" "wasm/encode.vs"])

(defn def-literal-forms
  "a source's top-level `(def NAME <int>)` forms, then its `(def NAME (atom <int>))` forms, each [ns/NAME value atom?]"
  [src]
  (let [n (.-length src)
        ns (some (fn [at] (let [p (skip-ws src (+ at 3)) e (token-end src p)] (when (> e p) (.slice src p e))))
                 (line-starts src "(ns"))
        _ (when (nil? ns) (fail "def-literals: a source has no (ns …) form"))
        forms (keep (fn [at]
                      (let [p (skip-ws src (+ at 4)) ne (token-end src p) v (skip-ws src ne)]
                        (when (and (> ne p) (> v ne))
                          (if (and (<= (+ v 5) n) (= (.slice src v (+ v 5)) "(atom"))
                            (let [lp (skip-ws src (+ v 5)) le (if (> lp (+ v 5)) (literal-end src lp) -1)]
                              (when (and (>= le 0) (let [w (skip-ws src (inc (skip-ws src le)))] (and (< w n) (= (.charCodeAt src w) 41))))
                                [(str ns "/" (.slice src p ne)) (literal-value src lp le) true]))
                            (let [le (literal-end src v)]
                              (when (>= le 0) [(str ns "/" (.slice src p ne)) (literal-value src v le) false]))))))
                    (line-starts src "(def"))]
    (concat (filter (fn [f] (not (nth f 2))) forms) (filter (fn [f] (nth f 2)) forms))))

(defn plan-def-literals
  "the corpus's literal defs, qualified by their file's ns -> :def-literals [[name value atom?] …] (a name the
   interpreter bakes as a `bake.*` constant is skipped: the boot tier installs it)"
  [c]
  (let [boot-keys (set (map (fn [b] (nth b 3)) (filter (fn [b] (= (first b) "interpreter")) (:bk c))))]
    (assoc c :def-literals
           (vec (mapcat (fn [rel] (filter (fn [f] (not (contains? boot-keys (first f)))) (def-literal-forms (file/read-file (str "src/vs/" rel)))))
                        def-literal-sources)))))

(defn synthesize-constants
  "the `bake.*` constant bodies (each `(i32.const <baked offset>)`), then THE LINK STUBS (resolve-one: mesh.vs's link/
   inputs and its program/ rows program-runtime does not export; a void one an empty body, THE LINK writes the mesh
   link's own; one with a result `unreachable`) -> :bk-base :link-base :const-bodies [[bytes type] …]"
  [c]
  (let [bk-base (+ (:dispatch-base c) (count (:dispatch-bodies c)))
        bk (mapv (fn [b] [(join-bytes [no-locals (i32-const (nth b 2)) end-op]) (map-type c (nth b 0) (nth b 1))]) (:bk c))
        lk (mapv (fn [b] (let [m (get c (get wat-keys (nth b 0))) t (nth (:types m) (nth b 1))]
                           [(join-bytes (if (= (type-results t) 0) [no-locals end-op] [no-locals unreachable-op end-op]))
                            (map-type c (nth b 0) (nth b 1))]))
                 (:link c))]
    (assoc c :bk-base bk-base :link-base (+ bk-base (count bk)) :const-bodies (vec (concat bk lk)))))

;; ── THE MEMBER-BODY REDIRECTS: a pair member's body forwards to a program-runtime or kernel function ──────────────

(def member-redirects
  "[member arm unless]: the pair member whose body becomes `(call program/<arm> (local.get 0) …)` — a wall by
   construction in the pair (a slab rep it lacks, a host read, a host capability) or a faster arm; a row is retired
   when the pair exports its `unless` member (a bake then carries the .vs twin)"
  [["vs.ir/quote-coll-wrap" "qcollwrap"]              ; the encoded-quote wrapper has no slab rep
   ["vs.core/-c2-hash-map0" "khm0"]                  ; the empty hash map is the kernel's empty HAMT root
   ["vs.macros/-js-fn?" "jsfnp"]                     ; the JS Function instance test: a fn value is a 'clo ' block
   ["vs.core/vs-println" "vsprintln"]                ; the console sink, as fd_write on the WASI floor
   ["vs.ir/__vs-irFnMulti" "irfnmulti"]              ; a non-nil selfSlot needs the fn-meta slab rep
   ["vs.jit.wasm-builder/__vs-wb-len" "wblen"]       ; the module byte store is the 'WBUF' slab record
   ["vs.jit.wasm-builder/__vs-wb-patch" "wbpatch"]
   ["vs.jit.wasm-builder/__vs-wb-f64" "wbf64"]
   ["vs.jit-wasm/__vs-w-multi-maxarity" "wbgmm" "vs.jit-wasm/__vs-w-mb-set-multi"]
   ["vs.jit-wasm/__vs-w-func-multimax" "wbgfmm" "vs.jit-wasm/__vs-w-mb-set-func-multimax"]
   ["vs.jit-wasm/__vs-w4-closed-count" "w4cc"]       ; the IRFn meta's closedOver, read exactly
   ["vs.jit-wasm/__vs-w-closed-at" "w4ca"]
   ["vs.core/-c2-nth2" "nth2"]                       ; nth over builder handles and FORMs, first
   ["vs.jit-wasm/intern-closure-cid" "cidfix"]])      ; the closure cid's disambiguator

(defn- program-runtime-arity [c e]
  (let [program-runtime (:program-runtime c) t (nth (:types program-runtime) (func-type program-runtime (- e (n-imports program-runtime))))] [(type-params t) (type-results t)]))

(defn- table-redirects [c]
  (let [nimp (n-imports (:vs1 c))]
    (vec (keep (fn [row]
                 (let [exp (vs1-export c (nth row 0)) e (wat-export c :program-runtime (nth row 1))
                       unless (if (> (count row) 2) (nth row 2) nil)]
                   (when (and exp e (= (member-results c exp) 1) (= (second (program-runtime-arity c e)) 1)
                              (= (member-params c exp) (first (program-runtime-arity c e))) (<= (member-params c exp) 4)
                              (not (and unless (vs1-export c unless))))
                     [(- exp nimp) (member-params c exp) (map-wat-func c "program-runtime" e)])))
               member-redirects))))

(defn- literal-ctor-redirect
  "the non-empty literal's ctor (the pair's in-module vec_create) -> program/accnew, anchored on w8-scanread-callees:
   its first callee an unexported ()->i32 body, every other one the pair's k.vj (resolved into program-runtime)"
  [c redirects]
  (let [vs1 (:vs1 c) nimp (n-imports vs1)
        anchor (vs1-export c "vs.jit-wasm/w8-scanread-callees")
        e (wat-export c :program-runtime "accnew")
        vj (index-where (:imports vs1) (fn [im] (and (= (first im) "k") (= (second im) "vj"))))]
    (when (and anchor e (>= vj 0) (= :program-runtime (:kind (get (:removed c) vj))))
      (let [callees (reverse-list (fold-refs vs1 (- anchor nimp) (fn [acc kind v] (if (= kind :func) (cons v acc) acc)) ()))]
        (when (and (seq callees) (seq (rest callees))
                   (let [vc (first callees)]
                     (and (>= vc nimp) (= (member-params c vc) 0) (= (member-results c vc) 1) (nil? (vs1-name c vc))
                          (every? (fn [x] (= x vj)) (rest callees))
                          (not (some (fn [r] (= (first r) (- vc nimp))) redirects)))))
          [(- (first callees) nimp) 0 (map-wat-func c "program-runtime" e)])))))

(defn- blank
  "a body with its call, ref.func and global immediates 0 — the shape two copies of one function share"
  [m d]
  (rewrite-body m d (fn [kind v] (if (or (= kind :func) (= kind :global)) 0 nil))))

(defn- calls-in [m d] (reverse-list (fold-refs m d (fn [acc kind v] (if (= kind :func) (cons v acc) acc)) ())))

(def frgn-const 1313296966)   ; 'FRGN' — the foreign-run header tag alloc.vs's scan steps over unread

(defn- body-has-i32?
  "body d of m carries the i32.const v"
  [m d v]
  (let [r (wasm/reduce-sites (:wasm m) (+ (n-imports m) d)
                             (fn [acc kind p] (if (and (= kind :i32) (= (wasm/site-value (:wasm m) kind p) v)) true acc))
                             false)]
    (when (nil? r) (throw (ex-info (str "bake: " (:label m) " body " d " does not walk to its end") {})))
    r))

(defn- alloc-block-redirect-structural
  "the pair's in-module alloc_block -> the kernel's, when the shape anchor cannot fire: the kernel's alloc_block
   is a thread dispatcher over two paths now, so no pair body is its blanked copy. Anchored instead on the pair's
   scan_pages_for_free, the stale half of the pair's allocator: the scan is the one 1-param pair body that
   (a) is called by exactly one pair body, (b) has no blanked twin in the kernel — the kernel's scan was
   rewritten around foreign runs and takes the run as a second parameter — and (c) calls a pair body whose
   unique blanked twin in the kernel is a callee of the dispatcher or of one of its paths (an allocator helper
   both vintages still share). The pair's alloc_block is the scan's one caller, required 1-param / 1-result and
   unique. Fires only when the kernel's allocator is the armed vintage (a body in the dispatcher's two-level
   callee set carries the FRGN tag); retired when the pair's scan gains a kernel twin or the anchor is not
   unique."
  [c ka]
  (let [vs1 (:vs1 c) kn (:kn c) nimp (n-imports vs1) nb (n-bodies vs1) nkb (n-bodies kn)
        paths (vec (filter (fn [p] (< p nkb)) (calls-in kn ka)))
        near (set (concat paths (mapcat (fn [p] (calls-in kn p)) paths)))]
    (when (some (fn [k] (body-has-i32? kn k frgn-const)) near)
      (let [kblanks (mapv (fn [k] (blank kn k)) (range nkb))
            near-blanks (vec (keep (fn [k] (let [b (nth kblanks k)]
                                             (when (= 1 (count (filter (fn [k2] (= (nth kblanks k2) b)) (range nkb))))
                                               [b k])))
                                   near))
            twins (mapv (fn [d] (let [b (blank vs1 d)]
                                  (some (fn [e] (when (= (first e) b) (second e))) near-blanks)))
                        (range nb))
            near-twins (set (filter (fn [d] (let [k (nth twins d)] (and (some? k) (contains? near k)))) (range nb)))
            indeg (let [a (vs.core/int-array nb) seen (vs.core/int-array nb)]
                    (loop [d 0]
                      (when (< d nb)
                        (doseq [v (calls-in vs1 d)]
                          (let [t (- v nimp)]
                            (when (and (>= t 0) (not= (vs.core/aget seen t) (inc d)))
                              (vs.core/aset seen t (inc d)) (vs.core/aset a t (inc (vs.core/aget a t))))))
                        (recur (inc d))))
                    a)
            scans (vec (filter (fn [s] (and (= (member-params c (+ nimp s)) 1) (= (vs.core/aget indeg s) 1) (nil? (nth twins s))
                                            (some (fn [v] (contains? near-twins (- v nimp))) (calls-in vs1 s))))
                               (range nb)))]
        (when (= (count scans) 1)
          (let [s (first scans)
                ds (vec (filter (fn [d] (and (= (member-params c (+ nimp d)) 1) (= (member-results c (+ nimp d)) 1)
                                              (some (fn [v] (= v (+ nimp s))) (calls-in vs1 d))))
                                (range nb)))]
            (when (= (count ds) 1) [(first ds) 1 (map-kn-func c ka)])))))))

(defn- alloc-block-redirect
  "the pair's in-module alloc_block -> the kernel's (alloc.vs next-fit), anchored by shape: the one 1-param member
   whose blanked body is the kernel alloc_block's; retired when every callee already has the kernel callee's shape.
   When no pair body is the kernel alloc_block's blanked copy — the kernel's alloc_block is a thread dispatcher
   over two paths now — the anchor falls to alloc-block-redirect-structural, on the pair's stale scan."
  [c]
  (let [vs1 (:vs1 c) kn (:kn c) nimp (n-imports vs1) nb (n-bodies vs1)
        ka (kn-export c "alloc_block")]
    (when (and ka (>= (rank-at (:kn-rank c) ka) 0))
      (let [shape (blank kn ka)
            cs (- (code-start kn ka) (body-start kn ka)) head (.slice shape 0 cs)
            hits (loop [d 0 out ()]
                   (if (= d nb) out
                       (recur (inc d) (if (and (= (member-params c (+ nimp d)) 1)
                                               (>= (- (body-end vs1 d) (body-start vs1 d)) (.-length shape))
                                               (let [a (body-start vs1 d)] (and (= (.slice (:bytes vs1) a (+ a cs)) head) (= (blank vs1 d) shape))))
                                        (cons d out) out))))]
        (if (= (count hits) 1)
          (let [d (first hits) kc (calls-in kn ka) pc (vec (calls-in vs1 d))
                stale (loop [i 0 ks kc n 0]
                        (if (empty? ks)
                          n
                          (recur (inc i) (rest ks)
                                 (if (or (>= i (count pc)) (< (nth pc i) nimp)
                                         (not= (blank kn (first ks)) (blank vs1 (- (nth pc i) nimp))))
                                   (inc n) n))))]
            (when (> stale 0) [d 1 (map-kn-func c ka)]))
          (when (= (count hits) 0) (alloc-block-redirect-structural c ka)))))))

(defn plan-redirects
  "-> :redirects [[def params target] …]: the table's rows, the literal ctor, the pair's alloc_block"
  [c]
  (let [rows (table-redirects c)
        rows (let [r (literal-ctor-redirect c rows)] (if r (conj rows r) rows))
        rows (let [r (alloc-block-redirect c)] (if r (conj rows r) rows))]
    (assoc c :redirects rows)))

;; ── THE RAW-USE REPAIR: a boxed sibling result under a raw use ────────────────────────────────────────────────────
;; The pair boxes a member's result at its return (`call <box_i32>` / `call <box_bool>`) while the same emitter uses a
;; direct sibling call's result raw (`i32.eqz`, a compare, arithmetic). A `call program/canonraw` after each such value
;; decodes a boxed one and leaves any other i32 alone. The boxed set and the sites are recomputed from the bytes at
;; every cut. The same pass turns a member's emitter-shaped INT32 unbox (`i32.const 16 ; i32.add ; i32.load 2 0`, and
;; the discriminated form) into `call program/uzp ; nop …` in place.

(defn- uleb-into
  "decodes the unsigned LEB128 at p into a[k] -> the offset past it"
  [a k s p]
  (loop [p p scale 1 v 0]
    (let [b (.charCodeAt s p)]
      (if (< b 128)
        (do (vs.core/aset a k (+ v (* b scale))) (inc p))
        (recur (inc p) (* scale 128) (+ v (* (- b 128) scale)))))))

(defn- scan-into
  "the instructions of body s (past its locals) into the flat arrays from slot k: opcode, immediate (a call's or a
   ref.func's function, a local or global index, an i32.const value; else 0) and end offset in s -> the next free slot"
  [ops imms ends k s cs]
  (let [n (.-length s)]
    (loop [p cs k k depth 1]
      (cond
        (= depth 0) (if (= p n) k (fail "a body's instructions end before its last byte"))
        (>= p n) (fail "a body's instructions run past its end")
        :else
        (let [op (.charCodeAt s p)
              e (cond (or (= op 16) (= op 210) (and (>= op 32) (<= op 36))) (uleb-into imms k s (inc p))
                      (= op 65) (do (vs.core/aset imms k (wasm/sleb s (inc p))) (wasm/leb-end s (inc p)))
                      (and (>= op 69) (<= op 196)) (do (vs.core/aset imms k 0) (inc p))
                      :else (do (vs.core/aset imms k 0) (step s p)))]
          (vs.core/aset ops k op)
          (vs.core/aset ends k e)
          (recur e (inc k) (cond (or (= op 2) (= op 3) (= op 4) (= op 31)) (inc depth) (= op 11) (dec depth) :else depth)))))))

(defn scan-pair
  "every pair body scanned once into three flat arrays — body d's instructions at slots [(vs.core/aget at d), (vs.core/aget at (inc
   d))) — with the per-body flags the passes over them share -> {:op :imm :end :at :bad (1: the body does not decode)
   :prod :cut :mark :frames :cand}"
  [vs1]
  (let [nb (n-bodies vs1) cap (- (body-end vs1 (dec nb)) (body-start vs1 0))
        ops (vs.core/int-array cap) imms (vs.core/int-array cap) ends (vs.core/int-array cap) at (vs.core/int-array (inc nb)) bad (vs.core/int-array nb)
        longest (loop [d 0 k 0 top 0]
                  (vs.core/aset at d k)
                  (if (= d nb)
                    top
                    (let [k2 (try (scan-into ops imms ends k (body vs1 d) (- (code-start vs1 d) (body-start vs1 d))) (catch :default e -1))]
                      (if (< k2 0)
                        (do (vs.core/aset bad d 1) (recur (inc d) k top))
                        (recur (inc d) k2 (if (> (- k2 k) top) (- k2 k) top))))))]
    {:op ops :imm imms :end ends :at at :bad bad
     :prod (vs.core/int-array longest) :cut (vs.core/int-array longest) :mark (vs.core/int-array longest) :frames (vs.core/int-array (inc longest))
     :cand (vs.core/int-array 65536)}))

(defn plan-scan
  "the pair's bodies scanned (the walk: each instruction's op, immediate and end; a body that does not decode is :bad)
   -> :scan (A2, D9-18: what remains of the raw-use repair's plan — the repair itself decided no byte on the (ii) tree)"
  [c]
  (assoc c :scan (scan-pair (:vs1 c))))

(defn- start-of
  "where instruction k of the body scanned from slot base starts (cs: past its locals)"
  [ends base cs k]
  (if (= k 0) cs (vs.core/aget ends (+ base (dec k)))))

;; ── every body of the cut, in function-index order past the imports ───────────────────────────────────────────────

(defn- redirect-body [r]
  (join-bytes (concat [no-locals] (map (fn [k] (local-get k)) (range (nth r 1))) [(call-op (nth r 2)) end-op])))

(defn- vs1-import-targets
  "each pair import's index in the cut, or -2 where the index map refuses it (the refusal is raised at a call site)"
  [c]
  (let [nimp (n-imports (:vs1 c)) out (vs.core/int-array nimp)]
    (loop [i 0] (when (< i nimp) (vs.core/aset out i (try (map-vs1-func c i) (catch :default e -2))) (recur (inc i))))
    out))

(defn- emit-vs1-body
  "pair body d (s its bytes) in the cut, from its scan: each call's and ref.func's function through the import
   targets or its place past the imports, and an interned operand the layout repair moved to its new offset; an
   immediate that does not change keeps its bytes. `x`: {:targets :remap :lo :hi} (A2, D9-18: the raw-use repair's
   arms are deleted — the A1 census read 0 sites on the (ii) tree and the cut byte-identical without the stage)"
  [c x d s]
  (let [w (:scan c) ops (:op w) imms (:imm w) ends (:end w)
        targets (:targets x) remap (:remap x) lo (:lo x) hi (:hi x)
        nimp (n-imports (:vs1 c)) off (+ (:n-kept c) (:w c))
        base (vs.core/aget (:at w) d) n (- (vs.core/aget (:at w) (inc d)) base) cs (- (code-start (:vs1 c) d) (body-start (:vs1 c) d)) len (.-length s)
        out (leaf (+ 16 (* 5 len)))]
    ;; cur: the first byte of s not yet copied to out (at o)
    (loop [k 0 cur 0 o 0]
      (if (= k n)
        (.slice out 0 (if (< cur len) (span out o s cur len) o))
        (let [b (+ base k) op (vs.core/aget ops b)]
          (cond
            (or (= op 16) (= op 210))
            (let [v (vs.core/aget imms b)
                  t (if (>= v nimp) (+ (- v nimp) off) (let [t (vs.core/aget targets v)] (if (= t -2) (map-vs1-func c v) t)))]
              (if (= t v)
                (recur (inc k) cur o)
                (recur (inc k) (vs.core/aget ends b) (put-uleb out (span out o s cur (inc (start-of ends base cs k))) t))))
            (= op 65)
            (let [v (vs.core/aget imms b) t (if (and (>= v lo) (<= v hi)) (get remap v) nil)]
              (if (or (nil? t) (= t v))
                (recur (inc k) cur o)
                (recur (inc k) (vs.core/aget ends b) (put-sleb out (span out o s cur (inc (start-of ends base cs k))) t))))
            :else (recur (inc k) cur o)))))))

(defn- rewrite-vs1
  "the pair's bodies: a redirected member's forwarder, else the body through the index map -> [bodies (an array) 0 0 0]
   (the raw-use repair's three counts, 0 since A2 deleted it: D9-18)"
  [c]
  (let [vs1 (:vs1 c) nimp (n-imports vs1) nb (n-bodies vs1)
        targets (vs1-import-targets c)
        remap (:remap c) lo (if (empty? remap) 0 (reduce min (keys remap))) hi (if (empty? remap) -1 (reduce max (keys remap)))
        x {:targets targets :remap remap :lo lo :hi hi}
        redirect-of (let [m (vs.core/int-array nb)]
                      (loop [k 0] (when (< k (count (:redirects c)))
                                    (let [d (first (nth (:redirects c) k))] (when (= (vs.core/aget m d) 0) (vs.core/aset m d (inc k))))
                                    (recur (inc k))))
                      m)]
    (let [out (vs.core/make-array nb) bad (:bad (:scan c))]
      (loop [d 0]
        (if (= d nb)
          [out 0 0 0]
          (let [r (vs.core/aget redirect-of d)]
            (if (> r 0)
              (do (vs.core/aset out d (redirect-body (nth (:redirects c) (dec r)))) (recur (inc d)))
              (let [s (body vs1 d)]
                (when (= (vs.core/aget bad d) 1) (fail (str "pair body " d " does not decode — the walk refuses it")))
                (vs.core/aset out d (emit-vs1-body c x d s))
                (recur (inc d))))))))))

(defn array-of
  "the items of arrays, one after another, in one array (a string a list or vector holds is sealed by a sha256 of its
   bytes, and one past 8,192 B is refused: bodies ride arrays)"
  [parts]
  (let [a (vs.core/make-array (reduce + 0 (map vs.core/alength parts)))]
    (loop [k 0 ps (seq parts)]
      (if ps
        (let [x (first ps) n (vs.core/alength x)]
          (loop [i 0] (when (< i n) (vs.core/aset a (+ k i) (vs.core/aget x i)) (recur (inc i))))
          (recur (+ k n) (next ps)))
        a))))

(defn- rewrite-module
  "the bodies of module m at body indices ds (a seq) through f -> an array"
  [m ds f]
  (let [out (vs.core/make-array (count ds))]
    (loop [ds (seq ds) k 0] (when ds (vs.core/aset out k (rewrite-body m (first ds) f)) (recur (next ds) (inc k))))
    out))

(defn- array-of-seq [xs] (let [a (vs.core/make-array (count xs))] (loop [xs (seq xs) k 0] (when xs (vs.core/aset a k (first xs)) (recur (next xs) (inc k)))) a))

(defn- rewrite-closures
  "the kernel closure's bodies, then the runtime closure's -> [kernel runtime] (lists)"
  [c]
  (let [kn (:kn c) rt (:rt c) rt-nimp (n-imports rt)]
    [(rewrite-module kn (:kn-included c)
                     (fn [kind v]
                       (cond (= kind :func) (map-kn-func c v)
                             (= kind :global) (let [t (rank-at (:kn-global-rank c) v)] (when (< t 0) (fail (str "kn global " v " unmapped"))) t)
                             (= kind :blocktype) (map-type c "kernel" v)
                             (= kind :type) (fail "kernel call_indirect")
                             :else nil)))
     (rewrite-module rt (map (fn [f] (- f rt-nimp)) (:rt-included c))
                     (fn [kind v]
                       (cond (= kind :func) (map-rt-func c v)
                             (= kind :global) (let [t (rank-at (:rt-global-rank c) v)] (when (< t 0) (fail (str "rt global " v " unmapped"))) t)
                             (= kind :blocktype) (map-type c "runtime" v)
                             (= kind :type) (fail "runtime closure call_indirect — that body cannot be boot-baked")
                             :else nil)))]))

(defn- rewrite-wats
  "the six WATs' bodies, boot to closures (closures.wat's global.get const-inlined; its call_indirect, through its
   dispatch table — the cut's table 0, §C5 — typed in the cut's type space) -> a vector of lists"
  [c]
  (mapv (fn [wat]
          (let [k (first wat) lab (second wat) m (get c k)]
            (rewrite-module m (range (n-bodies m))
                            (fn [kind v]
                              (cond (= kind :func) (map-wat-func c lab v)
                                    (= kind :global) (cond (= k :closures) (nth (:closures-globals c) v)
                                                           (= k :mesh) (+ (:mesh-global-base c) v)
                                                           :else (fail (str lab " WAT has no globals")))
                                    (= kind :blocktype) (map-type c lab v)
                                    (= kind :type) (if (= k :closures) (map-type c lab v) (fail (str lab " WAT call_indirect")))
                                    :else nil)))))
        [[:bt "boot"] [:slab-io "slab-io"] [:vars "vars"] [:program-runtime "program-runtime"] [:closures "closures"] [:mesh "mesh"]]))

(defn assemble-bodies
  "every body of the cut in order: the pair's, the kernel closure's, the runtime closure's, the six WATs', one trap
   stub per surviving host leg, the synthesized ones -> :out-bodies (an array) :raw-use {:sites :bodies :unboxes}"
  [c vs1 closures wats]
  (let [trap (join-bytes [no-locals unreachable-op end-op])
        traps (let [a (vs.core/make-array (count (:trap-legs c)))] (loop [k 0] (when (< k (vs.core/alength a)) (vs.core/aset a k trap) (recur (inc k)))) a)]
    (assoc c :out-bodies (array-of (concat [(first vs1)] closures wats
                                           [traps (array-of-seq (map first (:dispatch-bodies c)))
                                            (array-of-seq (map first (:const-bodies c)))]))
             :raw-use {:sites (nth vs1 1) :bodies (nth vs1 2) :unboxes (nth vs1 3)})))

(defn rewrite-bodies [c] (assemble-bodies c (rewrite-vs1 c) (rewrite-closures c) (rewrite-wats c)))


;; ── THE NAMED TRAPS (--named-traps --gap-throws): a trap leg names the host callee it reached ─────────────────────

(defn- throw-body
  "`i32.const off ; throw 0` (no locals): throws the boot's $gap tag with off as its payload"
  [off]
  (let [b (leaf (+ 5 (sleb-len off)))]
    (put8 b (put8 b (put8 b (put-sleb b (put8 b (put8 b 0 0) 65) off) 8) 0) 11)
    b))

(defn- name-dispatcher
  "(param $off i32): `(if (i32.eq $off <off>) (call $TRIP!<name>))` per interned name, then the unknown-name trip:
   `local.get 0 ; throw 0` — the operand ITSELF is the boot's $gap payload, the name the leg was handed, so the run's
   trip reads `RUN-TRIP form <k> <name>` (UP1 B2, FINDINGS #23). It called TRIP!__UNKNOWN_NAME_OFFSET__ (`i32.const 0 ;
   throw 0`), and leg!trip, handed 0, wrote `?`: MEASURED on the A4+A3+DSL landing ae40f68, `(parse-uuid \"x\")` (a roster
   name with no body) reached it through `HOST-LEG!utility.call-by-name-1`. That body stays, unreached, so every
   TRIP!<name> keeps its index"
  [trips]
  (let [n (loop [i 0 t 6]
            (if (= i (vs.core/alength trips)) t
                (let [r (vs.core/aget trips i)] (recur (inc i) (+ t 8 (sleb-len (first r)) (uleb-len (nth r 2)))))))
        b (leaf n)
        p (loop [i 0 p (put8 b 0 0)]
            (if (= i (vs.core/alength trips))
              p
              (let [r (vs.core/aget trips i)
                    p (put-sleb b (put8 b (put8 b (put8 b p 32) 0) 65) (first r))
                    p (put-uleb b (put8 b (put8 b (put8 b (put8 b p 70) 4) 64) 16) (nth r 2))]
                (recur (inc i) (put8 b p 11)))))]
    (put8 b (put8 b (put8 b (put8 b (put8 b p 32) 0) 8) 0) 11)
    b))

(defn plan-named-traps
  "the TRIP! bodies, appended past every other body, and every trap stub rewritten in :out-bodies: a leg with a
   name operand (an h.* leg's comes after its receiver, but h.V's and h.Y's) calls the dispatcher over it, then
   traps; a nameless one throws its leg name's leaf, whose offset the data layout decides -> :types (every
   module's, then void->void and i32->void) :ty-void :named-rep :named-trips (an array of [off name idx])
   :named-bodies (an array of [bytes type]) :leaf-throws [[body text] …]"
  [c]
  (let [vs1 (:vs1 c) off (+ (:n-kept c) (:w c)) ob (:out-bodies c)
        types (vec (mapcat (fn [k] (:types (get c k))) [:vs1 :kn :rt :bt :slab-io :vars :program-runtime :closures :mesh]))
        ty-void (count types)
        rep (+ off (vs.core/alength ob))
        named (vec (filter (fn [r] (> (.-length (second r)) 0)) (:interned c)))
        trips (let [a (vs.core/make-array (count named))]
                (loop [k 0] (when (< k (vs.core/alength a)) (let [r (nth named k)] (vs.core/aset a k [(first r) (second r) (+ rep 2 k)])) (recur (inc k))))
                a)
        trap-at (- (:trap-base c) off)
        throws (loop [r 0 legs (seq (:trap-legs c)) out []]
                 (if legs
                   (let [im (nth (:imports vs1) (first legs)) mod (first im) nm (second im)
                         ni (if (and (= mod "h") (not= nm "V") (not= nm "Y")) 1 0)
                         np (.charCodeAt (nth (:types vs1) (nth im 3)) 1)]
                     (if (> np ni)
                       (do (vs.core/aset ob (+ trap-at r) (join-bytes [no-locals (local-get ni) (call-op rep) unreachable-op end-op]))
                           (recur (inc r) (next legs) out))
                       (do (vs.core/aset ob (+ trap-at r) (throw-body 0))
                           (recur (inc r) (next legs) (conj out [(+ trap-at r) (let [code (str mod "." nm)] (get (:legs c) code code))])))))
                   out))
        etl nil ;; :interpreter module retired (convergence step 2); its TRIP export is gone
        throws (if etl (conj throws [(- (map-wat-func c "interpreter" etl) off) "vs.jit/emit-top-level"]) throws)
        bodies (let [a (vs.core/make-array (+ 2 (vs.core/alength trips)))]
                 (vs.core/aset a 0 [(name-dispatcher trips) (inc ty-void)])
                 (vs.core/aset a 1 [(throw-body 0) ty-void])
                 (loop [k 0] (when (< k (vs.core/alength trips)) (vs.core/aset a (+ k 2) [(throw-body (first (vs.core/aget trips k))) ty-void]) (recur (inc k))))
                 a)]
    (assoc c :types (conj (conj types (bytes-of-ints [96 0 0])) (bytes-of-ints [96 1 127 0]))
             :ty-void ty-void :named-rep rep :named-trips trips :named-bodies bodies :leaf-throws throws)))

(defn tag-payload
  "the tag section's payload: the one tag of the merged module, the boot's (tag $gap (param i32)) with its type
   relocated — every WAT that throws declares the same type as its own tag 0, so its `throw 0` binds to it"
  [c]
  (let [tags (:tags (:bt c))]
    (when (not= (count tags) 1) (fail (str "boot.wat declares " (count tags) " tags — the merge emits exactly one")))
    (let [t (first tags) ty (nth (:types (:bt c)) (second t))]
      (doseq [k [:vars :program-runtime :slab-io :mesh]]
        (doseq [x (:tags (get c k))]
          (when (not= (nth (:types (get c k)) (second x)) ty)
            (fail (str (name k) " declares a tag whose type differs from the boot's — the single-tag merge would mis-bind its throw")))))
      (join-bytes [(uleb 1) (byte-str (first t)) (uleb (map-type c "boot" (second t)))]))))

(defn function-types
  "every function's type in the cut by function index — the kept imports, the WASI floor, the bodies in order ->
   :func-types (an int-array) :n-imported"
  [c]
  (let [vs1 (:vs1 c) imps (:imports vs1) kn (:kn c) rt (:rt c) rt-nimp (n-imports rt)
        nfun (+ (:n-kept c) (:w c) (vs.core/alength (:out-bodies c)) (vs.core/alength (:named-bodies c)))
        out (vs.core/int-array nfun)
        k (reduce (fn [k i] (vs.core/aset out k (nth (nth imps i) 3)) (inc k)) 0 (:kept c))
        k (reduce (fn [k x] (vs.core/aset out k (map-type c (nth x 3) (nth x 2))) (inc k)) k (:wasi c))
        k (loop [d 0 k k] (if (= d (n-bodies vs1)) k (do (vs.core/aset out k (func-type vs1 d)) (recur (inc d) (inc k)))))
        k (reduce (fn [k f] (vs.core/aset out k (map-type c "kernel" (func-type kn f))) (inc k)) k (:kn-included c))
        k (reduce (fn [k f] (vs.core/aset out k (map-type c "runtime" (func-type rt (- f rt-nimp)))) (inc k)) k (:rt-included c))
        k (reduce (fn [k wat]
                    (let [m (get c (first wat)) lab (second wat)]
                      (loop [d 0 k k] (if (= d (n-bodies m)) k (do (vs.core/aset out k (map-type c lab (func-type m d))) (recur (inc d) (inc k)))))))
                  k [[:bt "boot"] [:slab-io "slab-io"] [:vars "vars"] [:program-runtime "program-runtime"] [:closures "closures"] [:mesh "mesh"]])
        k (reduce (fn [k i] (vs.core/aset out k (nth (nth imps i) 3)) (inc k)) k (:trap-legs c))
        k (reduce (fn [k b] (vs.core/aset out k (second b)) (inc k)) k (:dispatch-bodies c))
        k (reduce (fn [k b] (vs.core/aset out k (second b)) (inc k)) k (:const-bodies c))
        k (loop [i 0 k k] (if (= i (vs.core/alength (:named-bodies c))) k (do (vs.core/aset out k (second (vs.core/aget (:named-bodies c) i))) (recur (inc i) (inc k)))))]
    (when (not= k nfun) (fail (str "function types: " k " of " nfun " functions typed")))
    (assoc c :func-types out :n-imported (+ (:n-kept c) (:w c)))))

;; ── THE SYMBOL TABLE `vs-symtab` (vs/docs/abi.md) ────────────────────────────────────────
;; Every symbol fact THE LINK takes about this cut, from the same structures the sections are written from. A row:
;; [key kind n fi sig flags extra leg-name]; kinds member 1 · closure 2 · override 3 · ground 4 · leg 5 · arm 6 · var 7 ·
;; arity 8.

(def sym-slots ["boot-init" "link.main" "link.init" "trip" "leaf.buf" "leaf.intern" "rest.new" "rest.conj" "fnth"
                "leafeq" "clo-cap-at" "invoke.d0" "invoke.d1" "invoke.d2" "invoke.d3" "clo-new" "clo-cid" "var.value"
                "core.main"])

(defn- arity-suffix
  "n of a name ending `/<digits>` when n < 255, else 255"
  [nm]
  (let [i (byte-last-index nm "/")]
    (if (and (>= i 0) (< (inc i) (.-length nm)) (digits? (.slice nm (inc i))))
      (min (decimal (.slice nm (inc i))) 255)
      255)))

(defn- wat-fn
  "the cut index of the WAT function exported as nm, or -1"
  [c k lab nm]
  (let [e (wat-export c k nm)] (if e (map-wat-func c lab e) -1)))

(defn- closure-extra
  "a closure row's extra: its captures, and its arity in the next byte (mkcloMembers)"
  [m]
  (+ (entry-int m "capc") (* 256 (entry-int m "argc"))))

(defn- uf-code? [code] (and (= (.-length code) 4) (starts-with? code "u.f") (digits? (.slice code 3))))

;; ── THE DECLARED ARITY SETS (F18b): core.vs's `;;@arity` lines -> the `arity` rows ──────────────────────────────────
;; A core name's whole arity set, as Clojure has it, so THE LINK can tell a call at an arity the name does not have
;; (Clojure's arity error) from one VS does not implement (a trip): boot.wat $st_arity_ok.

(defn- pow2 [k] (loop [k k p 1] (if (= k 0) p (recur (dec k) (* p 2)))))

(defn- arity-spec
  "an `;;@arity` spec — ascending fixed arities, comma-separated, the last of them `N+` when the name takes any count
   from N on — as [sig extra]: the fixed arities a bitmask in extra's bits 0-23, N in its bits 24-31 with sig 1 (rest);
   nil when s spells no spec"
  [s]
  (let [n (.-length s)]
    (loop [i 0 v -1 prev -1 mask 0]
      (if (= i n)
        (if (and (> v prev) (< v 24)) [0 (+ mask (pow2 v))] nil)
        (let [ch (.charCodeAt s i)]
          (cond (and (>= ch 48) (<= ch 57)) (recur (inc i) (+ (* (max v 0) 10) (- ch 48)) prev mask)
                (= ch 44) (if (and (> v prev) (< v 24)) (recur (inc i) -1 v (+ mask (pow2 v))) nil)
                (= ch 43) (if (and (= (inc i) n) (> v prev) (< v 128)) [1 (+ mask (* v 16777216))] nil)
                :else nil))))))

(defn plan-arity-decls
  "core.vs's declared arity sets: the `<name> <spec>` pairs of every line that starts `;;@arity` -> :arity-decls [[name
   sig extra] …] (arity-spec); refused when a line leaves a name without its spec, a spec does not read, or a name
   reads as a spec. Two declarations of one name are refused by symtab-image (two rows of one kind for one key)"
  [c]
  (let [src (file/read-file "src/vs/core.vs")
        n (.-length src)
        toks (vec (mapcat (fn [p]
                            (let [e (let [i (__vs-rt-str-find src "\n" p)] (if (nil? i) n i))]
                              (loop [q (skip-ws src (+ p 8)) out []]
                                (if (>= q e)
                                  out
                                  (let [t (token-end src q)] (recur (skip-ws src t) (conj out (.slice src q t))))))))
                          (line-starts src ";;@arity")))]
    (when (odd? (count toks)) (fail (str "core.vs ;;@arity: " (count toks) " tokens — a name without its arity spec")))
    (assoc c :arity-decls
           (mapv (fn [i]
                   (let [nm (nth toks (* 2 i)) sp (nth toks (inc (* 2 i))) a (arity-spec sp)]
                     (when (nil? a) (fail (str "core.vs ;;@arity: " nm " has the spec `" sp "`, which does not read")))
                     (when (some? (arity-spec nm)) (fail (str "core.vs ;;@arity: the name `" nm "` reads as a spec")))
                     [nm (nth a 0) (nth a 1)]))
                 (range (quot (count toks) 2))))))

(defn symtab-rows
  "the pair's exports (member / closure rows), program-runtime's `prog:` overrides, the host-called kernel exports'
   override rows (host-kernel-exports), the unguarded GROUND rows of
   u.f0-u.f8 (the first of a name and arity wins), the legs (bound by $lk_prog's precedence: program-runtime's leg,
   a call-by-name arity, the pair's dispatcher), the dispatcher arms, the var rows, core.vs's declared arity sets
   (plan-arity-decls) -> :sym-rows :sym-slots"
  [c]
  (let [legs (:legs c) byname (:byname c) direct (:direct c)
        mk (let [ms (:mkclo-members c)] (zipmap (map (fn [e] (jget (second e) "member")) ms) (map second ms)))
        members (mapv (fn [e]
                        (let [nm (first e) fi (map-vs1-func c (second e))]
                          (if (starts-with? nm "vs.clo/")
                            (let [m (get mk nm)]
                              [nm 2 255 fi 0 (if m 0 32) (if m (closure-extra m) 0) nil])
                            (let [s (get (:member-sigs c) nm)]
                              [nm 1 255 fi (cond (= s "r") 1 (= s "m") 2 (= s "mu") 2 :else 0) (if (= s "mu") 1 0) 0 nil]))))
                      (:vs1-fe c))
        program-runtime-fn (mapv (fn [e] [(first e) (map-wat-func c "program-runtime" (second e))]) (func-exports (:program-runtime c)))
        program-runtime-at (fn [nm] (let [e (some (fn [x] (when (= (first x) nm) x)) program-runtime-fn)] (if e (second e) -1)))
        overrides (vec (keep (fn [e] (when (starts-with? (first e) "prog:")
                                       [(.slice (first e) 5) 3 (arity-suffix (first e)) (second e) 0 0 0 nil]))
                             program-runtime-fn))
        ;; the host-called kernel exports (host-kernel-exports): override rows, bare name, any arity -> the cut index
        host-rows (mapv (fn [nm] [nm 3 255 (map-kn-func c (kn-export c nm)) 0 0 0 nil]) host-kernel-exports)
        ;; the host-called port exports (host-port-exports): the same row shape, the export's index in the cut
        host-port-rows (mapv (fn [e]
                               (let [lab (first e) nm (second e) i (export-idx (get c (get wat-keys lab)) nm)]
                                 (when (nil? i) (fail (str "host-called port export " nm " is not an export of " lab ".wat")))
                                 [nm 3 255 (map-wat-func c lab i) 0 0 0 nil]))
                             host-port-exports)
        ;; THE MESH ROWS (docs/mesh-in-the-link.md items 2, 6, 7): override rows (kind 3) that name the mesh module's
        ;; functions for THE LINK — `mesh:<member>` each hook's primitive, `mesh:<name>` each host export (vs_thread_init
        ;; …), `mesh-link:<input>` the two link stubs a mesh link writes, and `mesh-global:<name>` (no function: -1, the
        ;; global's index in the cut at +20) the three globals whose init a mesh link writes. A pair link roots every row
        ;; with a function (the builder carries the module); a program link roots them only under `mesh` ($lk_mesh_roots)
        mesh-rows (vec (concat
                         (keep (fn [e] (when (= (nth e 1) 0)
                                         [(if (starts-with? (first e) "mesh:") (first e) (str "mesh:" (first e))) 3 255
                                          (map-wat-func c "mesh" (nth e 2)) 0 0 0 nil]))
                               (:exports (:mesh c)))
                         (keep-indexed (fn [r b] (when (= (nth b 2) "link/image-publish") ["mesh-link:image-publish" 3 255 (+ (:link-base c) r) 0 0 0 nil]))
                                       (:link c))
                         (keep-indexed (fn [r b] (when (= (nth b 2) "link/image-adopt") ["mesh-link:image-adopt" 3 255 (+ (:link-base c) r) 0 0 0 nil]))
                                       (:link c))
                         (map-indexed (fn [k nm] [(str "mesh-global:" nm) 3 255 -1 0 0 (+ (:mesh-global-base c) k) nil])
                                      ["vs_tcb_base" "vs_tcb_bump" "vs_image_n"])))
        grounds (loop [n 0 out [] seen #{}]
                  (if (> n 8)
                    out
                    (let [[out seen] (reduce (fn [acc r]
                                               (let [nm (nth r 0) k (str n " " nm)]
                                                 (if (or (some? (nth r 2)) (= (nth r 1) ":trap") (member-excluded? nm) (contains? (second acc) k))
                                                   acc
                                                   [(conj (first acc) [nm 4 n (program-runtime-target c (nth r 1)) 0 0 0 nil]) (conj (second acc) k)])))
                                             [out seen] (get (:ground c) (str "u.f" n) []))]
                      (recur (inc n) out seen))))
        disp (reduce (fn [m e] (let [im (nth (:imports (:vs1 c)) (first e)) code (str (first im) "." (second im))]
                                 (assoc m (get legs code code) (+ (:dispatch-base c) (second e)))))
                     {} (:dispatch c))
        leg-names (set (vals legs))
        codes (sort-strings (vec (set (concat (keys legs) (keys byname) (keys direct)
                                              (keep (fn [e] (let [nm (first e)] (when (and (starts-with? nm "leg:") (not (contains? leg-names (.slice nm 4)))) (.slice nm 4))))
                                                    program-runtime-fn)))))
        leg-rows (mapv (fn [code]
                         (let [spelled (if (and (contains? legs code) (not (uf-code? code))) (get legs code) code)
                               prog (program-runtime-at (str "leg:" spelled))
                               k (let [b (get byname code)] (if (some? b) b (get direct code)))
                               row (fn [bind fi k] [code 5 255 fi 0 (+ (* bind 65536) (* k 16777216)) 0 (get legs code code)])]
                           (cond (>= prog 0) (row 1 prog 0)
                                 (some? k) (row (if (contains? direct code) 4 3) (let [d (get disp (let [u (str "u.f" k)] (get legs u u)))] (if d d -1)) k)
                                 (contains? disp spelled) (row 2 (get disp spelled) 0)
                                 :else (row 0 -1 0))))
                       codes)
        _ (when (not (some (fn [r] (and (= (nth r 0) "k.vp") (= 1 (quot (nth r 5) 65536)))) leg-rows))
            (fail "vs-symtab: no program leg serves k.vp — the bake refuses (§5.2: the k.vj -> k.vp retarget reads it)"))
        arms (mapv (fn [a] [(:nm a) 6 (:n a) (:disp a) 0
                            (+ (if (:guarded a) 64 0) (if (:member a) 128 0) (if (:alias a) 256 0) (if (:trap a) 512 0)) 0 nil])
                   (:sym-arms c))
        vars (vec (concat (map (fn [d] [(nth d 0) 7 255 -1 (if (nth d 2) 1 0) 0 (nth d 1) nil]) (:def-literals c))
                          (map (fn [v] [(:name v) 7 255 -1 2 0 (:off v) nil]) (:members-plan c))))
        arities (mapv (fn [d] [(nth d 0) 8 255 -1 (nth d 1) 0 (nth d 2) nil]) (:arity-decls c))
        slots {"boot-init" (wat-fn c :bt "boot" "boot-init") "link.main" (wat-fn c :bt "boot" "_start") "link.init" -1
               "core.main" (wat-fn c :bt "boot" "core-main") "trip" (program-runtime-at "leg!trip") "leaf.buf" (program-runtime-at "leg!buf")
               "leaf.intern" (program-runtime-at "leg!intern") "var.value" (wat-fn c :vars "vars" "var-value") "rest.new" (program-runtime-at "rest:new")
               "rest.conj" (program-runtime-at "rest:conj") "fnth" (program-runtime-at "fnth") "leafeq" (program-runtime-at "leafeq")
               "clo-cap-at" (wat-fn c :closures "closures" "clo-cap-at") "clo-new" (wat-fn c :closures "closures" "clo-new")
               "clo-cid" (wat-fn c :closures "closures" "clo-cid")
               "invoke.d0" (get (:invoke-idx c) "d0" -1) "invoke.d1" (get (:invoke-idx c) "d1" -1)
               "invoke.d2" (get (:invoke-idx c) "d2" -1) "invoke.d3" (get (:invoke-idx c) "d3" -1)}
        unfilled (filter (fn [s] (and (not= s "link.init") (< (get slots s) 0))) sym-slots)]
    (when (seq unfilled) (fail (str "vs-symtab: slot(s) " (apply str (interpose " " unfilled)) " cannot be filled — the bake refuses (§5.4)")))
    (assoc c :sym-rows (vec (concat members overrides host-rows host-port-rows mesh-rows grounds leg-rows arms vars arities)) :sym-slots slots)))

(defn alias-spans
  "the alias spans [o l] of a member or closure key `vs.…/<tail>`: the tail; past a `vs-` prefix; past a `-c2-`
   prefix, the tail with its trailing digits cut one by one"
  [b]
  (let [n (.-length b) t (inc (byte-last-index b "/")) tl (- n t)
        spans [[t tl]]
        spans (if (and (> tl 3) (= (.slice b t (+ t 3)) "vs-")) (conj spans [(+ t 3) (- tl 3)]) spans)]
    (if (and (> tl 4) (= (.slice b t (+ t 4)) "-c2-"))
      (loop [e n spans spans]
        (if (<= e (+ t 4))
          spans
          (let [spans (conj spans [(+ t 4) (- e t 4)])]
            (if (let [ch (.charCodeAt b (dec e))] (or (< ch 48) (> ch 57))) spans (recur (dec e) spans)))))
      spans)))

(defn symtab-image
  "the table's image (§4.3): a 192-byte header, 24-byte rows sorted by (key bytes, kind, n), the alias index (8-byte
   entries sorted by their bytes, then row), the pool (every key and leg name once, in row order) -> :sym-image
   :sym-count; the header's binding fields (the digest, the counts, the segment index) are written at emit"
  [c]
  (let [rows0 (:sym-rows c) n (count rows0)
        keys (vs.core/make-array n) kinds (vs.core/int-array n) ns (vs.core/int-array n)
        _ (loop [i 0] (when (< i n) (let [r (nth rows0 i)] (vs.core/aset keys i (nth r 0)) (vs.core/aset kinds i (nth r 1)) (vs.core/aset ns i (nth r 2))) (recur (inc i))))
        order (sort-indices (fn [i j] (let [d (cmp-bytes (vs.core/aget keys i) (vs.core/aget keys j))]
                                        (cond (< d 0) true (> d 0) false
                                              (not= (vs.core/aget kinds i) (vs.core/aget kinds j)) (< (vs.core/aget kinds i) (vs.core/aget kinds j))
                                              :else (< (vs.core/aget ns i) (vs.core/aget ns j)))))
                            n)
        rows (mapv (fn [k] (nth rows0 (vs.core/aget order k))) (range n))
        _ (loop [i 1]
            (when (< i n)
              (let [a (nth rows (dec i)) b (nth rows i)]
                (when (and (= (nth a 1) (nth b 1)) (= (nth a 2) (nth b 2)) (= (nth a 0) (nth b 0)))
                  (fail (str "vs-symtab: two rows of kind " (nth a 1) " for " (nth a 0) "/" (nth a 2)))))
              (recur (inc i))))
        _ (when (> n 65535) (fail "vs-symtab: more rows than an alias entry can index"))
        ;; the pool: each row's key, then its leg name, the first occurrence of a text stored once
        strs (vec (mapcat (fn [r] (if (nth r 7) [(nth r 0) (nth r 7)] [(nth r 0)])) rows))
        prev (:prev (str-index strs))
        at (vs.core/int-array (count strs))
        plen (loop [i 0 plen 0]
               (if (= i (count strs))
                 plen
                 (let [p (vs.core/aget prev i)]
                   (if (= p 0)
                     (do (vs.core/aset at i plen) (recur (inc i) (+ plen (.-length (nth strs i)))))
                     (do (vs.core/aset at i (vs.core/aget at (dec p))) (recur (inc i) plen))))))
        key-at (vs.core/int-array n) leg-at (vs.core/int-array n)
        _ (loop [ri 0 q 0]
            (when (< ri n)
              (vs.core/aset key-at ri (vs.core/aget at q))
              (if (nth (nth rows ri) 7)
                (do (vs.core/aset leg-at ri (vs.core/aget at (inc q))) (recur (inc ri) (+ q 2)))
                (recur (inc ri) (inc q)))))
        ;; the alias entries: at most a key's length of them per row
        cap (loop [ri 0 t 0] (if (= ri n) t (recur (inc ri) (+ t 2 (.-length (nth (nth rows ri) 0))))))
        a-bytes (vs.core/make-array cap) a-ri (vs.core/int-array cap) a-o (vs.core/int-array cap) a-l (vs.core/int-array cap)
        na (loop [ri 0 k 0]
             (if (= ri n)
               k
               (let [r (nth rows ri) key (nth r 0)]
                 (if (and (or (= (nth r 1) 1) (= (nth r 1) 2)) (starts-with? key "vs."))
                   (recur (inc ri) (reduce (fn [k sp] (vs.core/aset a-o k (nth sp 0)) (vs.core/aset a-l k (nth sp 1)) (vs.core/aset a-ri k ri)
                                             (vs.core/aset a-bytes k (.slice key (nth sp 0) (+ (nth sp 0) (nth sp 1)))) (inc k))
                                           k (alias-spans key)))
                   (recur (inc ri) k)))))
        a-order (sort-indices (fn [i j] (let [d (cmp-bytes (vs.core/aget a-bytes i) (vs.core/aget a-bytes j))]
                                          (if (not= d 0) (< d 0) (< (vs.core/aget a-ri i) (vs.core/aget a-ri j)))))
                              na)
        rows-off 192 alias-off (+ 192 (* 24 n)) pool-off (+ alias-off (* 8 na))
        size (* 16 (quot (+ pool-off plen 15) 16))
        img (zeros size)
        slots (:sym-slots c) types (:types c) ftypes (:func-types c)]
    (put-i32 img 0 1297699670) (put-i32 img 4 1) (put-i32 img 8 1) (put-i32 img 12 size) (put-i32 img 16 n)
    (put-i32 img 20 rows-off) (put-i32 img 24 na) (put-i32 img 28 alias-off) (put-i32 img 32 pool-off) (put-i32 img 36 plen)
    (loop [i 0] (when (< i (count sym-slots))
                  (put-i32 img (if (< i 15) (+ 64 (* 4 i)) (+ 108 (* 4 i))) (get slots (nth sym-slots i))) (recur (inc i))))
    (loop [k 0] (when (< k 9) (put-i32 img (+ 128 (* 4 k)) -1) (recur (inc k))))
    (loop [i 0]
      (when (< i n)
        (let [r (nth rows i) o (+ rows-off (* 24 i)) fi (nth r 3) leg (nth r 7)
              ti (if (>= fi 0) (vs.core/aget ftypes fi) 65535)]
          (put-i32 img o (vs.core/aget key-at i)) (put-u16 img (+ o 4) (.-length (nth r 0))) (put8 img (+ o 6) (nth r 1))
          (put8 img (+ o 7) (bit-and (nth r 2) 255)) (put-i32 img (+ o 8) fi) (put-u16 img (+ o 12) ti)
          (put8 img (+ o 14) (bit-and (if leg (.-length leg) (if (= ti 65535) 0 (type-params (nth types ti)))) 255))
          (put8 img (+ o 15) (nth r 4)) (put-i32 img (+ o 16) (nth r 5)) (put-i32 img (+ o 20) (if leg (vs.core/aget leg-at i) (nth r 6))))
        (recur (inc i))))
    (loop [p 0]
      (when (< p na)
        (let [k (vs.core/aget a-order p) o (+ alias-off (* 8 p))]
          (put-i32 img o (+ (vs.core/aget key-at (vs.core/aget a-ri k)) (vs.core/aget a-o k))) (put-u16 img (+ o 4) (vs.core/aget a-l k)) (put-u16 img (+ o 6) (vs.core/aget a-ri k)))
        (recur (inc p))))
    (loop [i 0] (when (< i (count strs)) (when (= (vs.core/aget prev i) 0) (put-str img (+ pool-off (vs.core/aget at i)) (nth strs i))) (recur (inc i))))
    (loop [o 0] (when (< o size) (when (= (u32-at img o) 2610732338) (fail (str "vs-symtab: the image holds the STRING_LEAF magic at +" o))) (recur (+ o 16))))
    (assoc c :sym-image img :sym-count n)))

;; ── THE DATA SEGMENTS (Z3-b): every interned string, the core-name roster, the name leaves, the symbol table ──────

(def string-leaf-magic 2610732338)   ; the STRING_LEAF CID's first four bytes, little-endian
(defn- align16 [n] (* 16 (quot (+ n 15) 16)))

(defn- put-leaf-image
  "the STRING_LEAF image of s at p of buf — the CID (16 bytes), the length (i32), four zero bytes, the bytes — the
   next position"
  [buf p cid s]
  (put-str buf (put-i32 buf (put-i32 buf (put-str buf p cid) (.-length s)) 0) s))

(defn- interned-runs
  "the interned strings' leaves at their offsets, in runs merged across gaps of at most 4,096 zero bytes -> [[off
   bytes] …] and the frontier (the end of the last leaf)"
  [rows cid]
  (let [n (count rows)
        _ (loop [i 1]
            (when (< i n)
              (let [a (nth rows (dec i)) b (nth rows i)]
                (when (< (first b) (+ (first a) 24 (.-length (second a))))
                  (fail (str "interned blocks overlap: " (first a) "+" (+ 24 (.-length (second a))) " > " (first b)
                             " — a hostless bake segments every interned block at its manifest offset"))))
              (recur (inc i))))
        ;; the runs: [first-row last-row] with each row's leaf ending at most 4,096 bytes before the next begins
        runs (loop [i 1 start 0 out []]
               (if (>= i n)
                 (conj out [start (dec n)])
                 (let [a (nth rows (dec i)) b (nth rows i)]
                   (if (<= (- (first b) (+ (first a) 24 (.-length (second a)))) 4096)
                     (recur (inc i) start out)
                     (recur (inc i) i (conj out [start (dec i)]))))))
        segs (mapv (fn [run]
                     (let [off (first (nth rows (first run))) last-row (nth rows (second run))
                           buf (zeros (- (+ (first last-row) 24 (.-length (second last-row))) off))]
                       (loop [i (first run)] (when (<= i (second run)) (let [r (nth rows i)] (put-leaf-image buf (- (first r) off) cid (second r))) (recur (inc i))))
                       [off buf]))
                   runs)
        last-row (nth rows (dec n))]
    [segs (+ (first last-row) 24 (.-length (second last-row)))]))

(defn- line-ends-with-comment-or-nothing?
  "past p on its line of s: only whitespace, then nothing or a `;` comment"
  [s p]
  (let [n (.-length s) q (loop [q p] (if (and (< q n) (let [ch (.charCodeAt s q)] (or (= ch 32) (= ch 9) (= ch 13) (= ch 12) (= ch 11)))) (recur (inc q)) q))]
    (or (>= q n) (= (.charCodeAt s q) 10) (= (.charCodeAt s q) 59))))

(defn- string-literal-end
  "past the string literal opening at p of s (a backslash escapes the next character), or -1"
  [s p]
  (let [n (.-length s)]
    (loop [q (inc p)]
      (cond (>= q n) -1
            (= (.charCodeAt s q) 92) (recur (+ q 2))
            (= (.charCodeAt s q) 34) (inc q)
            :else (recur (inc q))))))

(defn- plain-name
  "the text of a roster literal s[p+1, e-1) — the rosters carry plain names, an escape is refused"
  [s p e]
  (let [t (.slice s (inc p) (dec e))]
    (when (>= (byte-index t "\\") 0) (fail (str "a roster name carries an escape (" t ") — the bake reads plain names")))
    t))

(defn- skip-ws-line [s p e] (loop [p p] (if (and (< p e) (def-ws? (.charCodeAt s p))) (recur (inc p)) p)))

(defn- core-var-names
  "core_vars.vs's core-var-table: the one string literal on each of its lines (a comment may follow)"
  []
  (let [cv (file/read-file "src/vs/core_vars.vs")
        a (__vs-rt-str-find cv "(def core-var-table" 0)
        _ (when (nil? a) (fail "core_vars.vs: core-var-table not found"))
        b (__vs-rt-str-find cv "\n   ])" a)
        _ (when (nil? b) (fail "core_vars.vs: core-var-table not found"))]
    (loop [p a out []]
      (if (>= p b)
        out
        (let [nl (__vs-rt-str-find cv "\n" p) le (if (nil? nl) b (min nl b))
              q (skip-ws-line cv p le)
              hit (when (and (< q le) (= (.charCodeAt cv q) 34))
                    (let [e (string-literal-end cv q)] (when (and (> e 0) (<= e le) (line-ends-with-comment-or-nothing? cv e)) (plain-name cv q e))))]
          (recur (inc le) (if hit (conj out hit) out)))))))

(defn- hex-value [s p e] (loop [i p v 0] (if (< i e) (recur (inc i) (+ (* v 16) (let [ch (.charCodeAt s i)] (cond (<= ch 57) (- ch 48) (>= ch 97) (- ch 87) :else (- ch 55))))) v)))

(defn- core-band-names
  "intern.vs's `[\"name\" 0xID]` rows whose id is in the core band 0x01-0xFF"
  []
  (let [iv (file/read-file "src/vs/intern.vs") n (.-length iv)]
    (loop [p 0 out []]
      (let [i (__vs-rt-str-find iv "[\"" p)]
        (if (nil? i)
          out
          (let [e (string-literal-end iv (inc i))
                w (if (> e 0) (loop [q e] (if (and (< q n) (def-ws? (.charCodeAt iv q))) (recur (inc q)) q)) -1)
                hx (if (and (> w e) (< (inc w) n) (= (.charCodeAt iv w) 48) (= (.charCodeAt iv (inc w)) 120)) (+ w 2) -1)
                he (if (> hx 0) (loop [q hx] (if (and (< q n) (hex-char? (.charCodeAt iv q))) (recur (inc q)) q)) -1)]
            (if (and (> he hx) (> hx 0) (< he n) (= (.charCodeAt iv he) 93))
              (let [id (hex-value iv hx he)]
                (recur (inc he) (if (and (>= id 1) (<= id 255)) (conj out (plain-name iv (inc i) e)) out)))
              (recur (inc i) out))))))))

(defn- roster
  "the analyzer's core-name roster: the core band (sorted) first, then the rest of core_vars.vs ∪ the band (sorted)
   -> [names band-count]"
  []
  (let [cv (core-var-names) band (core-band-names)]
    (when (or (< (count cv) 300) (< (count band) 200))
      (fail (str "core-name roster too small: core_vars " (count cv) ", intern core band " (count band))))
    (let [bands (sort-strings (vec (set band))) in-band (set band)
          rest (sort-strings (vec (filter (fn [x] (not (contains? in-band x))) (set (concat cv band)))))]
      [(vec (concat bands rest)) (count bands)])))

(defn- canonical-leaves
  "THE LINK's canonical leaves ($lk_canon): the first 16-aligned STRING_LEAF with each text, active segments in order
   -> {:texts :addrs (arrays, in scan order) :ix (the texts' string table over the first n)}"
  [segs]
  (let [cap (reduce + 0 (map (fn [s] (inc (quot (.-length (second s)) 16))) segs))
        texts (vs.core/make-array cap) addrs (vs.core/int-array cap)
        n (loop [si 0 k 0]
            (if (= si (count segs))
              k
              (let [seg (nth segs si) off (first seg) buf (second seg) len (.-length buf)]
                (recur (inc si)
                       (loop [a (align16 off) k k]
                         (if (> (+ a 24) (+ off len))
                           k
                           (let [o (- a off) l (i32-at buf (+ o 16))]
                             (if (and (= (u32-at buf o) string-leaf-magic) (>= l 0) (<= l 4096) (<= (+ o 24 l) len))
                               (do (vs.core/aset texts k (.slice buf (+ o 24) (+ o 24 l))) (vs.core/aset addrs k a) (recur (+ a 16) (inc k)))
                               (recur (+ a 16) k)))))))))]
    {:texts texts :addrs addrs :ix (str-index (mapv (fn [i] (vs.core/aget texts i)) (range n)))}))

(defn- first-of
  "the address of the first canonical leaf with text t, or -1"
  [canon t]
  (let [ix (:ix canon) p (str-pos ix t)]
    (if (< p 0) -1 (loop [p p] (let [q (vs.core/aget (:prev ix) p)] (if (= q 0) (vs.core/aget (:addrs canon) p) (recur (dec q))))))))

(defn data-segments
  "the data the cut carries, in section order: the region seed, every interned string's leaf (the kernel values' own
   last, value-interns), the core-name roster with its table rooted at cell 508, the leaves of the leg and trap names
   the pair does not intern, the symbol table rooted at cell 65508 -> :segments (a vector of [off bytes])
   :frontier-end :region-seed :sym-segment; the nameless trap stubs now throw their leg name's canonical leaf"
  [c]
  (let [cid (bytes-of-ints [50 157 156 155 154 153 152 151 170 170 170 170 170 170 170 170])
        [segs frontier] (interned-runs (vec (concat (:interned-all c) (:value-leaves c))) cid)
        ;; the roster, past the interned frontier
        [names nband] (roster)
        roster-at (+ (align16 frontier) 16)
        offs (loop [i 0 at roster-at out []] (if (= i (count names)) out (recur (inc i) (+ at (align16 (+ 24 (.-length (nth names i))))) (conj out at))))
        table-at (+ (last offs) (align16 (+ 24 (.-length (last names)))))
        rbuf (zeros (- (+ table-at 8 (* 4 (count names))) roster-at))
        _ (loop [i 0] (when (< i (count names)) (put-leaf-image rbuf (- (nth offs i) roster-at) cid (nth names i)) (recur (inc i))))
        _ (let [p (put-i32 rbuf (put-i32 rbuf (- table-at roster-at) (count names)) nband)]
            (loop [i 0 p p] (when (< i (count names)) (recur (inc i) (put-i32 rbuf p (nth offs i))))))
        segs (conj (conj segs [roster-at rbuf]) [508 (i32-bytes table-at)])
        frontier (+ table-at 8 (* 4 (count names)))
        ;; the leg and trap names every trap needs a leaf of
        texts (vec (set (concat (vals (:legs c)) ["vs.jit/emit-top-level"])))
        canon (canonical-leaves segs)
        want (sort-strings (vec (filter (fn [t] (< (first-of canon t) 0)) texts)))
        name-at (+ (align16 frontier) 16)
        [segs frontier-names]
        (if (empty? want)
          [segs name-at]
          (let [ends (loop [i 0 at name-at out []] (if (= i (count want)) out (recur (inc i) (+ at (align16 (+ 24 (.-length (nth want i))))) (conj out (+ at (align16 (+ 24 (.-length (nth want i)))))))))
                end (last ends)
                buf (zeros (- end name-at))]
            (loop [i 0 at name-at] (when (< i (count want)) (put-leaf-image buf (- at name-at) cid (nth want i)) (recur (inc i) (nth ends i))))
            [(conj segs [name-at buf]) end]))
        canon (if (empty? want) canon (canonical-leaves segs))
        missing (filter (fn [t] (< (first-of canon t) 0)) texts)
        _ (when (seq missing) (fail (str "vs-symtab: no baked leaf for " (apply str (interpose " " missing)) " — the bake refuses (§8.3)")))
        stale (filter (fn [a] (not= (first-of canon (:nm a)) (:off a))) (:sym-arms c))
        _ (when (seq stale) (fail (str "vs-symtab: " (count stale) " dispatcher arm(s) compare a leaf that is not the canonical one — the bake refuses (§5.5)")))
        _ (doseq [t (:leaf-throws c)] (vs.core/aset (:out-bodies c) (first t) (throw-body (first-of canon (second t)))))
        sym-off (+ (align16 frontier-names) 16)
        img (:sym-image c)
        segs (conj (conj segs [sym-off img]) [65508 (i32-bytes sym-off)])
        frontier (+ sym-off (.-length img))
        seed (inc (quot (- frontier 65536) 1048576))]
    (assoc c :segments (vec (concat [[0 (i32-bytes seed)]] segs)) :frontier-end frontier :region-seed seed
             :sym-segment (- (count segs) 1) :roster-count (count names))))

;; ── EMIT: the module, the binding digest, the names ──────────────────────────────────────────────────────────────

(defn- section-bytes [id payload] (join-bytes [(byte-str id) (uleb (.-length payload)) payload]))
(defn- name-bytes [s] (join-bytes [(uleb (.-length s)) s]))
(defn- vec-bytes [items] (join-bytes (concat [(uleb (count items))] items)))

(defn fnv64
  "FNV-1a-64 over the byte strings, as two unsigned 32-bit halves [lo hi] (§4.5, the binding digest) — the state in
   four 16-bit limbs, so every step stays a small integer"
  [parts]
  (loop [ps (seq parts) l0 8997 l1 33826 l2 40164 l3 52210]
    (if ps
      (let [s (first ps) n (.-length s)
            st (loop [i 0 l0 l0 l1 l1 l2 l2 l3 l3]
                 (if (= i n)
                   [l0 l1 l2 l3]
                   (let [x (bit-xor l0 (.charCodeAt s i))
                         t0 (* x 435)
                         t1 (+ (* l1 435) (unsigned-bit-shift-right t0 16))
                         t2 (+ (* l2 435) (unsigned-bit-shift-right t1 16) (bit-shift-left (bit-and x 255) 8))
                         t3 (+ (* l3 435) (unsigned-bit-shift-right t2 16) (unsigned-bit-shift-right x 8) (bit-shift-left (bit-and l1 255) 8))]
                     (recur (inc i) (bit-and t0 65535) (bit-and t1 65535) (bit-and t2 65535) (bit-and t3 65535)))))]
        (recur (next ps) (nth st 0) (nth st 1) (nth st 2) (nth st 3)))
      [(+ l0 (* 65536 l1)) (+ l2 (* 65536 l3))])))

(defn- code-payload
  "the code section's payload: the body count, then each body behind its length"
  [bodies named]
  (let [nb (vs.core/alength bodies) nn (vs.core/alength named)
        size (loop [i 0 t (uleb-len (+ nb nn))]
               (cond (< i nb) (recur (inc i) (let [l (.-length (vs.core/aget bodies i))] (+ t (uleb-len l) l)))
                     (< i (+ nb nn)) (recur (inc i) (let [l (.-length (first (vs.core/aget named (- i nb))))] (+ t (uleb-len l) l)))
                     :else t))
        out (leaf size)]
    (loop [i 0 p (put-uleb out 0 (+ nb nn))]
      (cond (< i nb) (let [b (vs.core/aget bodies i)] (recur (inc i) (put-str out (put-uleb out p (.-length b)) b)))
            (< i (+ nb nn)) (let [b (first (vs.core/aget named (- i nb)))] (recur (inc i) (put-str out (put-uleb out p (.-length b)) b)))
            :else out))))

(defn- dispatch-sections
  "closures.wat's dispatch table (§C5) in the cut, THE LINK's own shape (boot.wat $lk_tshape): the table section, one
   funcref table with min = max = 4, and the elem section, one active segment on table 0 at `i32.const 0` over
   invoke.d0-d3 -> [table payload, elem payload]"
  [c]
  (let [entries (mapv (fn [k] (let [f (get (:invoke-idx c) k)] (when (nil? f) (fail (str "invoke." k " was never synthesized — the dispatch table has no entry for it"))) (uleb f)))
                      ["d0" "d1" "d2" "d3"])]
    [(vec-bytes [(join-bytes [(byte-str 112) (byte-str 1) (uleb 4) (uleb 4)])])
     (vec-bytes [(join-bytes [(byte-str 0) (byte-str 65) (byte-str 0) end-op (vec-bytes entries)])])]))

(defn emit-module
  "the cut's bytes: the type, import, function, table, memory, tag, global, export, elem, code and data sections, in
   that order (the table and its elem: closures.wat's dispatch table, dispatch-sections); the symbol table's header
   bound to the type, import, function and code payloads (their digest and counts) before the data section carries it
   -> :module :memory {:module :name :min :max :shared}"
  [c]
  (let [vs1 (:vs1 c) imps (:imports vs1) mem (:mem vs1)
        type-pay (vec-bytes (:types c))
        imports (concat (map (fn [i] (let [im (nth imps i)] (join-bytes [(name-bytes (first im)) (name-bytes (second im)) (byte-str 0) (uleb (nth im 3))])))
                             (:kept c))
                        (map (fn [x] (join-bytes [(name-bytes (nth x 0)) (name-bytes (nth x 1)) (byte-str 0) (uleb (map-type c (nth x 3) (nth x 2)))]))
                             (:wasi c)))
        import-pay (vec-bytes (vec imports))
        ft (:func-types c) nimp (:n-imported c)
        func-pay (let [n (- (vs.core/alength ft) nimp) size (loop [i 0 t (uleb-len n)] (if (= i n) t (recur (inc i) (+ t (uleb-len (vs.core/aget ft (+ nimp i)))))))
                       out (leaf size)]
                   (loop [i 0 p (put-uleb out 0 n)] (if (= i n) out (recur (inc i) (put-uleb out p (vs.core/aget ft (+ nimp i)))))))
        code-pay (code-payload (:out-bodies c) (:named-bodies c))
        mn (nth mem 4) mx (nth mem 5) fl (nth mem 3)
        mem-min (max mn (+ 2 (quot (+ (:frontier-end c) 65535) 65536)))
        limits (if (nil? mx) (join-bytes [(byte-str fl) (uleb mem-min)]) (join-bytes [(byte-str fl) (uleb mem-min) (uleb mx)]))
        globals (vec (concat (map first (:globals vs1))
                             (map (fn [g] (first (nth (:globals (:kn c)) g))) (:kn-globals c))
                             (map (fn [g] (first (nth (:globals (:rt c)) g))) (:rt-globals c))
                             ;; mesh's own (its per-instance state and the three THE LINK writes the init of), last:
                             ;; rewrite-wats maps its global k to :mesh-global-base + k
                             ;; the three THE LINK writes (vs_tcb_base, vs_tcb_bump, vs_image_n: mesh.vs's first three,
                             ;; `i32 (i32.const 0)`) carry their 0 as a five-byte LEB, so a mesh link writes the value in
                             ;; place, the section's length unchanged ($lk_mesh_patch)
                             (map-indexed (fn [k g] (if (< k 3)
                                                      (if (= (first g) (bytes-of-ints [127 0 65 0 11]))
                                                        (bytes-of-ints [127 0 65 128 128 128 128 0 11])
                                                        (fail (str "mesh global " k " is not `i32 (i32.const 0)` — THE LINK writes its init")))
                                                      (first g)))
                                          (:globals (:mesh c)))))
        start (wat-export c :bt "_start")
        _ (when (nil? start) (fail "boot.wat exports no _start"))
        exports [(join-bytes [(name-bytes "memory") (byte-str 2) (uleb 0)])
                 (join-bytes [(name-bytes "_start") (byte-str 0) (uleb (map-wat-func c "boot" start))])]
        digest (fnv64 [type-pay import-pay func-pay code-pay])
        img (:sym-image c)]
    (put-i32 img 40 (vs.core/alength ft)) (put-i32 img 44 nimp) (put-i32 img 48 (count (:types c)))
    (put-i32 img 52 (:sym-segment c)) (put-i32 img 56 (first digest)) (put-i32 img 60 (second digest))
    (let [data-pay (vec-bytes (mapv (fn [s] (join-bytes [(uleb 0) (byte-str 65) (sleb (first s)) end-op (uleb (.-length (second s))) (second s)]))
                                    (:segments c)))
          [table-pay elem-pay] (dispatch-sections c)]
      (assoc c :module (join-bytes [(bytes-of-ints [0 97 115 109 1 0 0 0])
                                    (section-bytes 1 type-pay) (section-bytes 2 import-pay) (section-bytes 3 func-pay)
                                    (section-bytes 4 table-pay)
                                    (section-bytes 5 (vec-bytes [limits])) (section-bytes 13 (tag-payload c))
                                    (section-bytes 6 (vec-bytes globals)) (section-bytes 7 (vec-bytes exports))
                                    (section-bytes 9 elem-pay)
                                    (section-bytes 10 code-pay) (section-bytes 11 data-pay)])
               :memory {:module (nth mem 0) :name (nth mem 1) :min mem-min :max mx :shared (= 2 (bit-and fl 2))}))))

(defn- hex2 [b] (let [d "0123456789abcdef"] (str (.slice d (quot b 16) (inc (quot b 16))) (.slice d (mod b 16) (inc (mod b 16))))))

(defn- name-line
  "a name as one `.names` line carries it: a control byte written as its escape — \\n \\r \\t \\b \\f, any other as
   \\u00xx — and every other byte as it is. A TRIP body is named by its interned string, which may be a newline or a
   tab: MEASURED, five lines of the landed valuescript.names were split by such names"
  [s]
  (let [n (.-length s)]
    (if (loop [i 0] (cond (= i n) true (< (.charCodeAt s i) 32) false :else (recur (inc i))))
      s
      (apply str (map (fn [i] (let [b (.charCodeAt s i)]
                                (cond (= b 10) "\\n" (= b 13) "\\r" (= b 9) "\\t" (= b 8) "\\b" (= b 12) "\\f"
                                      (< b 32) (str "\\u00" (hex2 b))
                                      :else (.slice s i (inc i)))))
                      (range n))))))

(defn names-text
  "`<funcidx>\\t<name>\\n` for every function the full export list names (its first name wins) — the pair's exports,
   _start, slab-io/tr, the var registry's, program-runtime's, the interpreter's, closures.wat's, the invoke chains,
   the leg dispatchers — then the TRIP bodies and the trap legs by their own names, by index"
  [c]
  (let [nfun (vs.core/alength (:func-types c)) names (vs.core/make-array nfun)
        first! (fn [idx nm] (when (nil? (vs.core/aget names idx)) (vs.core/aset names idx nm)))
        wat-names (fn [k lab prefix] (doseq [e (func-exports (get c k))] (first! (map-wat-func c lab (second e)) (str prefix (first e)))))
        legs (:legs c) imps (:imports (:vs1 c))]
    (doseq [e (:vs1-fe c)] (first! (map-vs1-func c (second e)) (first e)))
    (first! (wat-fn c :bt "boot" "_start") "_start")
    (first! (wat-fn c :slab-io "slab-io" "tr") "slab-io/tr")
    (first! (wat-fn c :vars "vars" "vr-get") "vars/vr-get")
    (first! (wat-fn c :vars "vars" "vr-set") "vars/vr-set")
    (wat-names :program-runtime "program-runtime" "program/")
    (let [f (wat-fn c :vars "vars" "vr-find-str")] (when (>= f 0) (first! f "vars/vr-find-str")))
    (wat-names :closures "closures" "closures/")
    (wat-names :mesh "mesh" "mesh/")
    (doseq [d (range (n-bodies (:mesh c)))] (first! (+ (:mesh-base c) d) (str "mesh/f" d)))
    (loop [r 0 ls (seq (:link c))] (when ls (first! (+ (:link-base c) r) (str "link-stub/" (nth (first ls) 2))) (recur (inc r) (next ls))))
    (doseq [k ["d0" "d1" "d2" "d3"]] (first! (get (:invoke-idx c) k) (str "invoke/" k)))
    (doseq [e (sort-by-index (fn [a b] (< (second a) (second b))) (vec (:dispatch c)))]
      (let [im (nth imps (first e)) code (str (first im) "." (second im))]
        (first! (+ (:dispatch-base c) (second e)) (str "leg:" (get legs code code)))))
    (vs.core/aset names (:named-rep c) "TRIP-DISPATCH")
    (vs.core/aset names (inc (:named-rep c)) "TRIP!__UNKNOWN_NAME_OFFSET__")
    (let [trips (:named-trips c)] (loop [i 0] (when (< i (vs.core/alength trips)) (let [t (vs.core/aget trips i)] (vs.core/aset names (nth t 2) (str "TRIP!" (name-line (nth t 1))))) (recur (inc i)))))
    (loop [r 0 ls (seq (:trap-legs c))]
      (when ls
        (let [im (nth imps (first ls)) code (str (first im) "." (second im))]
          (vs.core/aset names (+ (:trap-base c) r) (str "HOST-LEG!" (get legs code code))))
        (recur (inc r) (next ls))))
    (join-bytes (keep (fn [i] (let [nm (vs.core/aget names i)] (when nm (str i "\t" nm "\n")))) (range nfun)))))

;; ── THE CENSUS: where each closure the pair mints goes, and the RESULT-ABI disposition gate ───────────────────────
;; An abstract-stack walk of every pair body (the call-site census).
;; A stack slot holds a known i32 constant, an opaque value, or a closure marker: the result of a
;; `u.C<k>` call, keyed by its cid — the name its first operand's offset has in the manifest's `calleeNames`. A marker
;; rides the stack, the locals (markers only — a constant never rides a local) and a block's one result (the then-branch's
;; included), and is reported where it is consumed: as an argument to a host import, a hand-off unless the import is
;; resolved in-module before the closure legs (u.tr k.vj k.amc h.V, the slab-io map legs, u.W0-3) or the callee name
;; operand is an early member arm of its `u.f<n>` leg; or as the function's result, the RESULT-ABI class. Under the
;; posture (--host-trap-stubs) a handoff traps in-module, so the census decides no byte of the cut: it prints the report
;; and REFUSES a RESULT-ABI member with no written disposition below.
;;
;; The walk's machine is one int array (no allocation an instruction): [0, 16) the state — 0 the stack height, 1 the open
;; blocks, 2 dead (1 past a br / return / unreachable), 3 the marker locals, 4 the function signatures' base, 5 the type
;; signatures' base, 6 the import kinds' base, 7 the import count, 8 the type count, 9 the function count — then the
;; stack (tags at 16, values at 16400; a tag is 0 opaque, 1 a constant, 2 a marker whose value is its row), the open
;; blocks' snapshots of the stack at their entry (tags at 32784, values at 49168), the open blocks (six slots each at
;; 65552: snapshot start, snapshot length, params, results, dead at entry, the then-branch's marker or -1), the marker
;; locals (indices at 90128, rows at 94224), and from 98320 [params results] per function, [params results] per type and
;; per import its kind (0 a host leg, 1 a closure mint, 2 resolved in-module).

(defn- link-guard
  "the precondition guard's ALL-FIVE half, after the census: with no member map closures.wat is not
   linked (P2) and no minted cid has an invocable member (P1), so the clo-remove refuses, its lines printed whole"
  [c]
  (when (not (:closures-link c))
    (println "--closures-clo-remove REFUSED — 2 ALL-FIVE precondition(s) are ungrounded.")
    (println "  P1 [blocks ALL FIVE] — the manifest carries no mkcloMembers: no minted cid has an invocable member")
    (println "  P2 [blocks ALL FIVE] — closures.wat is not linked: it links only over the member map")
    (fail "--closures-clo-remove REFUSED: 2 ALL-FIVE precondition(s) are ungrounded (P1, P2), named above"))
  c)

;; ── the program: `assemble <wat-dir> <out.wasm>` (the vs.tool.bake shim; the link step's template, U4.4 (i)) ──

(defn- plan
  "stages 1-10: the inputs, the resolution, the removals (A2, D9-18: the census is deleted — it decided no byte, A1), the link guard, the closures, the index space, the names, the synthesized bodies"
  [wat-dir]
  (let [c (-> (load-inputs wat-dir) index-exports resolve-wat-imports plan-closures plan-removals)
        c (link-guard c)]
    (-> c plan-closures-linked plan-index-space plan-type-bases plan-names synthesize-dispatch synthesize-chains
        plan-def-literals synthesize-constants)))

(defn assemble
  "U4.4 (i) A3 (D9-18): the cut's template in ONE process and in memory — the plan once, every body rewritten, then the
   named traps, the symbol table, the data and the module -> {:module <bytes> :names <text>}: the template byform-link
   builds every link (via bake-cut and the vs.tool.bake shim's `assemble` verb; U4.4 (i))"
  [wat-dir]
  (let [c (-> (plan wat-dir) plan-redirects plan-scan rewrite-bodies
              plan-named-traps function-types plan-arity-decls symtab-rows symtab-image data-segments emit-module)]
    {:module (:module c) :names (names-text c)}))
