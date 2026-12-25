(ns vs.base.wire
  "vs.base.wire (was vs.net.eve-wire; the base — a program names vs.wire, the facade over eve.wire that keeps these names: John's layering, INSPECT-SIMULATOR-PLAN U1 L8) — vs.net.eve-wire — eve's flat EVE form (eve's doc/unification/FORMAT-DECISIONS.md §2-§4) over the binary: the wire
   every aegis body travels in (B2's publication). One value, all
   integers little-endian, every form led by the magic 0xEE 0xDB:
     nil zero bytes · false 01 · true 02 · int32 03 i32 · int64 0F i64 · string 05 u8 length · bytes (≤ 255) or
     06 u32 length · bytes (a string's bytes are any bytes: UTF-8, hex, base64, binary) · keyword 07 u8 length · name
     (08 u32) · namespaced keyword 09 u8 · ns · u8 · name (0A u32 · ns · u32 · name) · map ED count u32 · per entry
     klen u32 · key · vlen u32 · value, the entries in ascending order of their encoded key bytes (unsigned, a shorter
     prefix first) · set EE count u32 · per element len u32 · element, in ascending order of their bytes · vector EF
     count u32 · per element len u32 · element (a list or a seq is written as a vector).
   Byte for byte what eve's JVM / bb codec writes for the same values (eve.codec value->eve-bytes,
   eve's adapters/codec/byte-array/src/eve/codec.cljc), pinned by vs/test/vs/eve_wire_test.vs against its bytes. The
   other forms of eve's format (doubles, chars, instants, UUIDs, symbols, big numbers, slab pointers) are refused here
   by name: none of them travels on this wire.

     (encode v)   the bytes of v (a binary)
     (decode s)   the value the bytes s (a binary, or a byte string) encode (one value filling them); throws on bytes that
                  are not this form

   Written in-language over the binary (vs.base.bin) like vs.base.net.snapshot: the bytes decoded are a binary (a byte
   string handed in is taken as one, one copy at the edge) read in place; a decoded string is its field's bytes cut by
   the kernel's sub-range row (vs.base.bin/slice) and viewed as text (vs.core/rt-bin-str); an encoded body is one binary
   its pieces are copied into once (vs.base.bin/join). The kernel's string form reads a byte string
   whose first byte is ':' as a keyword and one whose first byte is 0x01 as a symbol (IMPL-PLAN.md §9 A8): such a
   string decodes typed that way, the kernel form's own ambiguity." {:vs/lang true}
  (:require [vs.base.bin :as bytes]))

(def ^:private I32-MIN -2147483648)
(def ^:private I32-MAX 2147483647)
(def ^:private TWO32 4294967296)
(def TAG-MAP 237)
(def TAG-SET 238)
(def TAG-VEC 239)

;; ── encoding ─────────────────────────────────────────────────────────────────────────────────────────────────────
;; ONE COPY (B0 5:27 PM ET 2026-10-24): every value's pieces — its heads, its u32 lengths, its strings as they are — go
;; into one vector, and the body is `(apply bytes pieces)`, one leaf of the total length that each piece is copied into
;; once (program_runtime.vs pbytes_all / pconcat_tab). A framed element's length is computed from the value (enc-len),
;; never by building it. The balanced join this replaced copied every byte once per level of its tree and once more per
;; enclosing value: run 7's broker trapped encoding a /deref past ~35.7 MB of pages (alloc_sized's multi-region claim
;; past the slab's end). Small keys and set elements are encoded whole, to sort them by their bytes.
(defn- head [tag] (bytes/of-ints [238 219 tag]))

(defn- enc-int [n]
  (if (and (>= n I32-MIN) (<= n I32-MAX))
    (bytes/join [(head 3) (bytes/u32le (if (neg? n) (+ n TWO32) n))])
    (let [lo (mod n TWO32) hi (quot (- n lo) TWO32)]
      (bytes/join [(head 15) (bytes/u32le lo) (bytes/u32le (if (neg? hi) (+ hi TWO32) hi))]))))

(defn- cmp-bytes
  "unsigned lexicographic order of two binaries, a shorter prefix first (eve's d/compare-bytes)"
  [x y]
  (let [n (min (bytes/len x) (bytes/len y))]
    (loop [i 0]
      (if (< i n)
        (let [p (bytes/at x i) q (bytes/at y i)] (if (= p q) (recur (inc i)) (- p q)))
        (- (bytes/len x) (bytes/len y))))))

(defn- refuse [v] (throw (ex-info (str "eve-wire: no form on this wire for " (pr-str v)) {:value v})))

(defn- sized-len "a string form's length: a u8 length (≤ 255 bytes) or a u32 one" [n] (if (<= n 255) (+ 4 n) (+ 7 n)))

(defn- enc-len
  "the length of v's encoding (encode's dispatch, its sizes), nothing built"
  [v]
  (cond (nil? v) 0
        (true? v) 3
        (false? v) 3
        (keyword? v) (let [ns (namespace v) z (bytes/len (name v))]
                       (if (nil? ns)
                         (sized-len z)
                         (let [a (bytes/len ns)] (if (and (<= a 255) (<= z 255)) (+ 5 a z) (+ 11 a z)))))
        (or (string? v) (binary? v)) (sized-len (bytes/len v))   ; a binary rides the string form (its bytes)
        (integer? v) (if (and (>= v I32-MIN) (<= v I32-MAX)) 7 11)
        (map? v) (reduce (fn [t [k x]] (+ t 8 (enc-len k) (enc-len x))) 7 v)
        (or (set? v) (vector? v) (seq? v) (list? v)) (reduce (fn [t x] (+ t 4 (enc-len x))) 7 v)
        :else (refuse v)))

(defn- sized!
  "a string form's pieces: the head with a u8 length, or the next tag's head with a u32 one, then the bytes as they are"
  [acc short-tag s]
  (let [n (bytes/len s)]
    (if (<= n 255)
      (conj! (conj! acc (bytes/of-ints [238 219 short-tag n])) s)
      (conj! (conj! (conj! acc (head (inc short-tag))) (bytes/u32le n)) s))))

(declare encode)

(defn- emit!
  "acc (a transient vector) with v's pieces appended, in encode's order"
  [acc v]
  (cond (nil? v) acc
        (true? v) (conj! acc (head 2))
        (false? v) (conj! acc (head 1))
        (keyword? v) (let [ns (namespace v) nm (name v)]
                       (if (nil? ns)
                         (sized! acc 7 nm)
                         (let [a (bytes/len ns) z (bytes/len nm)]
                           (if (and (<= a 255) (<= z 255))
                             (-> acc (conj! (bytes/of-ints [238 219 9 a])) (conj! ns) (conj! (bytes/u8 z)) (conj! nm))
                             (-> acc (conj! (head 10)) (conj! (bytes/u32le a)) (conj! ns) (conj! (bytes/u32le z))
                                 (conj! nm))))))
        (or (string? v) (binary? v)) (sized! acc 5 v)
        (integer? v) (conj! acc (enc-int v))
        (map? v) (reduce (fn [acc [kb x]]
                           (emit! (-> acc (conj! (bytes/u32le (bytes/len kb))) (conj! kb) (conj! (bytes/u32le (enc-len x))))
                                  x))
                         (-> acc (conj! (head TAG-MAP)) (conj! (bytes/u32le (count v))))
                         (sort (fn [p q] (cmp-bytes (first p) (first q))) (map (fn [[k x]] [(encode k) x]) v)))
        (set? v) (reduce (fn [acc e] (-> acc (conj! (bytes/u32le (bytes/len e))) (conj! e)))
                         (-> acc (conj! (head TAG-SET)) (conj! (bytes/u32le (count v))))
                         (sort cmp-bytes (map encode v)))
        (or (vector? v) (seq? v) (list? v)) (reduce (fn [acc x] (emit! (conj! acc (bytes/u32le (enc-len x))) x))
                                                    (-> acc (conj! (head TAG-VEC)) (conj! (bytes/u32le (count v))))
                                                    v)
        :else (refuse v)))

(defn encode
  "the eve-wire bytes of v (a binary): nil, booleans, integers, strings, keywords, maps, sets, vectors, lists —
   its pieces gathered, then copied once into one leaf"
  [v]
  ;; a binary (U1b: was a byte string): the pieces (binaries and the strings' own bytes) copied once into one
  (if (nil? v) (binary) (bytes/join (persistent! (emit! (transient []) v)))))   ; vs.base.bin/join: one copy

;; ── decoding ─────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- sub
  "the text of the bytes [a, z) of the binary s: one cut (rt-bin-sub), one string view of it"
  [s a z]
  (when (> z (bytes/len s)) (throw (ex-info "eve-wire: a length runs past the bytes" {:at a :to z})))
  (vs.core/rt-bin-str (bytes/slice s a z)))

(declare decode-at)

(defn- elements
  "the per × count framed values of the form at a (count at a+3, the first frame at a+7), within [a, end)"
  [s a end per]
  (let [n (* per (bytes/read-u32le s (+ a 3)))]
    (loop [p (+ a 7) i 0 acc []]
      (if (>= i n)
        (if (= p end) acc (throw (ex-info "eve-wire: bytes past a collection's last element" {:at p})))
        (let [len (bytes/read-u32le s p) q (+ p 4)]
          (when (> (+ q len) end) (throw (ex-info "eve-wire: an element runs past its collection" {:at p})))
          (recur (+ q len) (inc i) (conj acc (decode-at s q len))))))))

(defn- text [s a n-off w]
  (let [n (if (= w 1) (bytes/at s n-off) (bytes/read-u32le s n-off)) from (+ n-off w)]
    [(sub s from (+ from n)) (+ from n)]))

(defn- whole [s a n [v end]]
  (if (= end (+ a n)) v (throw (ex-info "eve-wire: bytes past a value" {:at end}))))

(defn- decode-at
  "the value of the n bytes of s at a"
  [s a n]
  (cond
    (zero? n) nil
    (not (and (>= n 3) (= 238 (bytes/at s a)) (= 219 (bytes/at s (inc a)))))
    (throw (ex-info "eve-wire: no 0xEE 0xDB magic" {:at a}))
    :else
    (let [tag (bytes/at s (+ a 2)) end (+ a n)]
      (case tag
        1 (whole s a n [false (+ a 3)])
        2 (whole s a n [true (+ a 3)])
        3 (whole s a n [(bytes/read-i32le s (+ a 3)) (+ a 7)])
        15 (whole s a n [(+ (bytes/read-u32le s (+ a 3)) (* TWO32 (bytes/read-i32le s (+ a 7)))) (+ a 11)])
        5 (whole s a n (text s a (+ a 3) 1))
        6 (whole s a n (text s a (+ a 3) 4))
        7 (let [[t e] (text s a (+ a 3) 1)] (whole s a n [(keyword t) e]))
        8 (let [[t e] (text s a (+ a 3) 4)] (whole s a n [(keyword t) e]))
        9 (let [[ns e] (text s a (+ a 3) 1) [nm e2] (text s a e 1)] (whole s a n [(keyword ns nm) e2]))
        10 (let [[ns e] (text s a (+ a 3) 4) [nm e2] (text s a e 4)] (whole s a n [(keyword ns nm) e2]))
        237 (apply hash-map (elements s a end 2))
        238 (set (elements s a end 1))
        239 (elements s a end 1)
        (throw (ex-info (str "eve-wire: tag " tag " is not on this wire") {:tag tag :at a}))))))

(defn decode
  "the value the eve-wire bytes s encode (one value filling them)"
  [s]
  ;; the bytes are read in place as a binary (a byte string handed in: one copy at the edge, vs.base.bin/bin). A text
  ;; field is cut by the kernel's sub-range row, a copy of that field only (rt-bin-sub, CP31) — before that row, a cut
  ;; copied the whole body per field (MEASURED: a 64 MB pages map trapped decoding that way), so this read a string view
  (let [s (bytes/bin s)]
    (decode-at s 0 (bytes/len s))))
