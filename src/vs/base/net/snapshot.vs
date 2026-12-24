(ns vs.base.net.snapshot
  "vs.base.net.snapshot (was vs.net.snapshot; that facade over eve.net.snapshot was deleted in U4 — no source required it — and a program names eve.net.snapshot or this namespace: John's layering, INSPECT-SIMULATOR-PLAN U1 L8) — the atom's root blob (P5, eve's doc/network-atoms/WIRE.md §7): `VSNP` — magic u32 LE 0x56534E50,
   entry count u32 LE, then per top-level entry [klen u32 LE][key][vlen u32 LE][value], each key and value in the
   kernel's serial form (vs/src/vs/kernel/wasm/eve.vs serialize_value_write): nil is empty; false / true / an int32 /
   a float64 / a string-shaped value are [0xEE 0xDB][tag][payload] (tags 1 2 3 4, 5 short string ≤ 255 bytes with a
   u8 length, 6 long with a u32 LE length; a keyword's bytes carry its ':' lead byte, a symbol's a 0x01 — string.vs);
   a collection is its 64-byte slot, the ExtCID core (vs.core/rt-slot-text) with
   the page CID and inner offset zeroed — the \"reference by content\" form (CID 0, VERSION 3 @22, FLAGS active @24,
   SHA-256 @32) the kernel's eve_slot_resolve reads as not resident, so a reader faults it in by SHA (P8). The slot's
   widths and offsets are the program runtime's (vs.core/rt-extcid-*), the kernel's one definition.
   The root key is the SHA-256 hex of the whole blob.

   Written in-language over the binary (vs.base.bin; U4: was vs.net.bytes's byte strings, IMPL-PLAN.md §9 A2): the
   kernel's serializer is not a program
   row, and the forms are a dozen lines. A value the kernel refuses to serialize (a char, a long outside int32, a
   number outside the int32 / float64 kinds) throws here as there (its -2). The lead-byte rule means a string that
   starts with ':' or 0x01 reads back as a keyword or symbol — the kernel form's own ambiguity (A8)." {:vs/lang true}
  (:require [vs.base.bin :as bytes]   ; the binary (U1b): serial forms are binaries, read in place (U4)
            [vs.net.s3-sign :as s3]))

(def MAGIC 0x56534E50)   ;; the bytes 50 4E 53 56, little-endian
(def TAG-FALSE 1)
(def TAG-TRUE 2)
(def TAG-INT32 3)
(def TAG-FLOAT64 4)
(def TAG-STR-SHORT 5)
(def TAG-STR-LONG 6)
(def SLOT-SIZE (vs.core/rt-extcid-core))
(def masked (vs.core/rt-extcid-version-off))   ;; the bytes before VERSION are zero on the wire: the page CID and the inner offset
(def -FLAGS-OFF (vs.core/rt-extcid-flags-off))
(def -SHA-OFF (vs.core/rt-extcid-sha-off))
(def -SHA-SIZE (vs.core/rt-extcid-sha-size))

(defn- tagged [tag payload]
  (bytes/join [(bytes/of-ints [0xEE 0xDB tag]) payload]))

(defn- string-form
  "payload (a byte string: the value's bytes, lead byte included) as the short or long string form"
  [payload]
  (let [n (bytes/len payload)]
    (if (<= n 255)
      (tagged TAG-STR-SHORT (bytes/join [(bytes/u8 n) payload]))
      (tagged TAG-STR-LONG (bytes/join [(bytes/u32le n) payload])))))

(defn collection? [v]
  (or (map? v) (vector? v) (set? v) (list? v) (seq? v)))

(defn masked-slot
  "v's 64-byte slot with its page CID and inner offset zeroed: the reference by content"
  [v]
  (let [b (bytes/from-b64 (vs.core/rt-slot-text v))]
    (bytes/join [(bytes/of-ints (repeat masked 0)) (bytes/slice b masked SLOT-SIZE)])))

(defn slot
  "the 64-byte slot that names a block by its key alone — CID 0, inner offset 0, VERSION 3 @22, FLAGS ACTIVE @24, the
   key @32 (64 hex digits), the rest zero: the reference by content a snapshot carries, which eve_slot_resolve answers
   through the kernel's SHA table or as the by-key fault (P8)"
  [key-hex]
  (bytes/join [(bytes/of-ints (repeat masked 0)) (bytes/u8 (vs.core/rt-extcid-version))
               (bytes/of-ints (repeat (- -FLAGS-OFF masked 1) 0)) (bytes/u32le (vs.core/rt-extcid-f-active))
               (bytes/of-ints (repeat (- -SHA-OFF -FLAGS-OFF 4) 0)) (bytes/unhex key-hex)
               (bytes/of-ints (repeat (- SLOT-SIZE -SHA-OFF -SHA-SIZE) 0))]))

(defn slot-sha
  "the SHA-256 hex a slot (64 bytes: a binary, or a byte string) carries at its SHA offset (32)"
  [slot]
  (bytes/hex-at (bytes/bin slot) -SHA-OFF -SHA-SIZE))

(defn serialize-value
  "the kernel serial form of v, a binary; throws for a kind the kernel does not serialize"
  [v]
  (cond
    (nil? v) (binary)
    (false? v) (tagged TAG-FALSE "")
    (true? v) (tagged TAG-TRUE "")
    (collection? v) (masked-slot v)
    (keyword? v) (string-form (str v))                                     ;; ":name" / ":ns/name" — the lead byte is the ':'
    (symbol? v) (string-form (bytes/join [(bytes/u8 1) (str v)]))         ;; 0x01 then the name
    (string? v) (string-form v)
    ;; the box KIND decides, as the kernel's serializer does (eve.vs: the FLOAT64 / INT32 / LONG CIDs):
    ;; vs.core/num-float? reads the box (a language namespace's integer? answered true for a whole-valued double —
    ;; measured 2026-10-16, (integer? 1e300) — so the box is read, not the predicate)
    (vs.core/num-float? v) (tagged TAG-FLOAT64 (bytes/join [(bytes/u32le (vs.core/rt-litbits-lo v)) (bytes/u32le (vs.core/rt-litbits-hi v))]))
    (integer? v) (if (and (>= v -2147483648) (<= v 2147483647))
                   (tagged TAG-INT32 (bytes/u32le v))
                   (throw (ex-info (str "snapshot: a long outside int32 is not serializable: " v) {:value v})))
    :else (throw (ex-info (str "snapshot: not serializable: " (pr-str v)) {:value v}))))

(defn- text "the bytes [a, z) of the binary b as a string: one cut (rt-bin-sub), one string view" [b a z]
  (vs.core/rt-bin-str (bytes/slice b a z)))

(defn- within
  "to, the end a length inside the binary b names; refused past b's own end. MEASURED before (2026-12-24, wasmtime, one
   byte of a six-entry blob changed): the byte-string reader answered 24 of the damaged lengths with whatever memory lay
   after the blob, and the clamped cut took 16 more as if they were whole"
  [b to]
  (if (> to (bytes/len b))
    (throw (ex-info (str "snapshot: a length past the end (" to " of " (bytes/len b) " bytes)") {:end to :len (bytes/len b)}))
    to))

(defn- string-value
  "the value of a string-shaped payload (the binary b's bytes [a, z)): a keyword for a ':' lead byte, a symbol for
   0x01, else the string"
  [b a z]
  (cond (<= z a) ""
        (= 58 (bytes/at b a)) (keyword (text b (inc a) z))
        (= 1 (bytes/at b a)) (symbol (text b (inc a) z))
        :else (text b a z)))

(defn deserialize-value
  "the value of a serial form (a binary, or a byte string); a 64-byte slot resolves through vs.core/rt-slot-value — this
   slab's page, an adopted one, or a fault served by the installed tier"
  [s]
  (let [s (bytes/bin s)   ; read in place (a byte string handed in: one copy at the edge)
        n (bytes/len s)]
    (cond
      (zero? n) nil
      (and (= n SLOT-SIZE) (not (and (= 0xEE (bytes/at s 0)) (= 0xDB (bytes/at s 1)))))
      (vs.core/rt-slot-value s)   ; CP30: the slot's 64 bytes as a binary, no base64 hop (U1b)
      (or (< n 3) (not= 0xEE (bytes/at s 0)) (not= 0xDB (bytes/at s 1)))
      (throw (ex-info (str "snapshot: not a serial form (" n " bytes)") {:len n}))
      :else
      (let [tag (bytes/at s 2)]
        (cond
          (= tag TAG-FALSE) false
          (= tag TAG-TRUE) true
          (= tag TAG-INT32) (bytes/read-i32le s 3)
          (= tag TAG-FLOAT64) (vs.core/rt-dbl-bits (bytes/read-i32le s 7) (bytes/read-i32le s 3))
          (= tag TAG-STR-SHORT) (string-value s 4 (within s (+ 4 (bytes/at s 3))))
          (= tag TAG-STR-LONG) (string-value s 7 (within s (+ 7 (bytes/read-u32le s 3))))
          :else (throw (ex-info (str "snapshot: unknown tag " tag) {:tag tag})))))))

(defn snapshot-serialize
  "the VSNP blob of a map m (the atom's value), a binary"
  [m]
  (when (not (map? m))
    (throw (ex-info (str "snapshot: the atom's value must be a map, not " (pr-str (type m))) {:value m})))
  (let [entries (reduce (fn [acc [k v]]
                          (let [kb (serialize-value k) vb (serialize-value v)]
                            (conj acc (bytes/u32le (bytes/len kb)) kb (bytes/u32le (bytes/len vb)) vb)))
                        [] m)]
    (bytes/join (into [(bytes/u32le MAGIC) (bytes/u32le (count m))] entries))))

(defn snapshot-deserialize
  "the map a VSNP blob names; {} for an empty, short or foreign blob (VSv1's reading)"
  [b]
  (let [b (when (some? b) (bytes/bin b))]   ; the blob as a binary, its entries cut by the kernel's sub-range row
  (if (or (nil? b) (< (bytes/len b) 8) (not= MAGIC (bytes/read-u32le b 0)))
    {}
    (let [n (bytes/read-u32le b 4)]
      (loop [i 0 off 8 m {}]
        (if (>= i n)
          m
          (let [klen (bytes/read-u32le b off)
                kb (bytes/slice b (+ off 4) (within b (+ off 4 klen)))
                vlen (bytes/read-u32le b (+ off 4 klen))
                vb (bytes/slice b (+ off 8 klen) (within b (+ off 8 klen vlen)))]
            (recur (inc i) (+ off 8 klen vlen) (assoc m (deserialize-value kb) (deserialize-value vb))))))))))

(defn root-key
  "the atom's root key: the SHA-256 hex of its blob"
  [blob]
  (bytes/hex (vs.core/rt-crypto-sha256 blob)))   ;; the kernel's digest: no slab (§9 A2)
