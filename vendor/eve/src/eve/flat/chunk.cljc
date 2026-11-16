(ns eve.flat.chunk
  "The packed flat form (FORMAT-V1.md): one value as one 64 KiB-target
   chunk of bytes — header, symbol table, shape table, type table, then
   nodes with children before their parents and the root last — read in
   place by the handle types in this namespace, never by whole-chunk
   decode. Lane C1 of doc/flat/IMPL-PLAN.md, with lane X1's
   ClojureScript side transplanted into this same file: ONE
   implementation in .cljc (operator directive, 2026-11-12); host
   differences (byte arrays vs Uint8Array/DataView, BigInt i64 math,
   the handle protocol surfaces) live in reader conditionals, and the
   byte layout is the host-independent contract of FORMAT-V1 §2–5 —
   one value packs to the same bytes on the JVM and on Node (X1.2)."
  (:require [eve.codec :as codec]
            [eve.encoding :as enc]
            #?(:clj [eve.crypto :as crypto]
               :cljs [eve.crypto :as crypto])
            [eve.deftype-proto.data :as d]
            [eve.flat.source :as source]
            [eve.platform :as platform])
  #?(:clj (:import [java.util Arrays HashMap ArrayList])))

#?(:clj (set! *warn-on-reflection* true))

(defn- host-bytes?
  "x is a host byte array (the JVM's [B): the test the flat writer and
   reader use wherever a value itself might be chunk bytes. Jank has
   no Class/forName: its byte arrays are the completion's arrays whose
   eve.encoding subtype is 2 (the byte kinds), discriminated through
   the portable encoding surface."
  [x]
  #?(:jank (boolean (and (enc/host-array? x)
                         (let [sb (enc/array-subtype+bytes x)]
                           (and sb (= 2 (nth sb 0))))))
     :clj (instance? (Class/forName "[B") x)
     :cljs (instance? js/Uint8Array x)
     :default false))

(defn- flat-bytes-of-plain
  "A plain value's flat (eve.codec) bytes — the digest's input for a
   value that is not a chunk node. One name per host codec: the JVM
   codec's value->eve-bytes; the JS codec carries the same bytes
   under serialize-flat-element (its value->eve-bytes throws — the
   X1 finding). The codec adapter's own host variation, surfaced
   once, here."
  [v]
  #?(:cljs (codec/serialize-flat-element v)
     :default (codec/value->eve-bytes v)))

(defn- byte-len
  "The length of a host byte array (a Uint8Array on ClojureScript)."
  ^long [bs]
  #?(:cljs (.-length bs) :default (alength bs)))

;; ---------------------------------------------------------------------------
;; byte primitives (little-endian, absolute offsets from the chunk's start)
;; The JVM reads a byte array with bit ops; ClojureScript reads a
;; Uint8Array (values already unsigned) with arithmetic — a u32 and a
;; varint do not fit CLJS's 32-bit bit ops — plus a DataView for the
;; float and i64 widths. Same bytes, host substrates.
;; ---------------------------------------------------------------------------

#?(:clj (do
(defn- ru8 ^long [^bytes b ^long i] (bit-and (long (aget b (int i))) 0xFF))
(defn- ru16 ^long [^bytes b ^long i] (bit-or (ru8 b i) (bit-shift-left (ru8 b (inc i)) 8)))
(defn- ru32 ^long [^bytes b ^long i] (bit-or (ru16 b i) (bit-shift-left (ru16 b (+ i 2)) 16)))
(defn- ri32 ^long [^bytes b ^long i] (long (unchecked-int (ru32 b i))))
(defn- ri64 ^long [^bytes b ^long i] (bit-or (ru32 b i) (bit-shift-left (ru32 b (+ i 4)) 32)))
(defn- rf64 ^double [^bytes b ^long i] #?(:jank (enc/long-bits->double (ri64 b i)) :default (Double/longBitsToDouble (ri64 b i))))
(defn- rf32 ^double [^bytes b ^long i] #?(:jank (enc/int-bits->float (unchecked-int (ru32 b i))) :default (Float/intBitsToFloat (unchecked-int (ru32 b i)))))

(defn- rvarint
  "[value next-pos] — unsigned LEB128."
  [^bytes b ^long i]
  (loop [i i sh 0 v 0]
    (let [x (ru8 b i)]
      (if (< x 128) [(bit-or v (bit-shift-left x sh)) (inc i)]
          (recur (inc i) (+ sh 7) (bit-or v (bit-shift-left (bit-and x 127) sh)))))))

(defn- varint-len ^long [^long v]
  (loop [v v n 1] (if (< v 128) n (recur (unsigned-bit-shift-right v 7) (inc n)))))

(defn- ba-copy-of
  "java.util.Arrays/copyOf's semantics (zero-padded grow, truncating
   shrink) spelled with the portable eve.encoding surface, so the
   writer's buffer growth reads the same on hosts with no
   java.util.Arrays (jank, ClojureCLR)."
  ^bytes [^bytes b ^long n]
  (let [nb (byte-array (int n))]
    (enc/arraycopy b 0 nb 0 (int (min (alength b) n)))
    nb))
))

#?(:cljs (do
(defn- ru8 [^js/Uint8Array b i] (aget b i))
(defn- ru16 [^js/Uint8Array b i] (+ (aget b i) (* 256 (aget b (inc i)))))
(defn- ru32 [^js/Uint8Array b i]
  ;; arithmetic, not bit ops: a u32 does not fit a CLJS 32-bit bit-op
  (+ (ru16 b i) (* 65536 (ru16 b (+ i 2)))))
(defn- ri32 [^js/Uint8Array b i] (unchecked-int (ru32 b i)))
(defn- ri64
  "The i64 at i as a js/BigInt (exact past 2^53)."
  [^js/DataView dv i]
  (.getBigInt64 dv i true))
(defn- rf64 [^js/DataView dv i] (.getFloat64 dv i true))
(defn- rf32 [^js/DataView dv i] (.getFloat32 dv i true))

(defn- rvarint
  "[value next-pos] — unsigned LEB128, accumulated arithmetically
   (CLJS bit ops are 32-bit). Chunk offsets stay under 2^32, counts
   under 2^53, so a JS number is exact."
  [^js/Uint8Array b i]
  (loop [i i mul 1 v 0]
    (let [x (aget b i)]
      (if (< x 128) [(+ v (* (bit-and x 127) mul)) (inc i)]
          (recur (inc i) (* mul 128) (+ v (* (bit-and x 127) mul)))))))

(defn- varint-len [v]
  (loop [v v n 1] (if (< v 128) n (recur (quot v 128) (inc n)))))

(defn- dv-of
  "A DataView over the whole of Uint8Array b (its buffer, its offset)."
  [^js/Uint8Array b]
  (js/DataView. (.-buffer b) (.-byteOffset b) (.-byteLength b)))

;; i64 math on this host runs in BigInt space: an i64 does not fit a
;; JS number. Used by the buffer, the column planner and the reader.
(defn- bigint? [x] (= (js* "typeof ~{}" x) "bigint"))
(defn- bi [x] (if (bigint? x) x (js/BigInt x)))
(defn- bi< [a b] (js* "~{} < ~{}" (bi a) (bi b)))
(defn- bi<= [a b] (js* "~{} <= ~{}" (bi a) (bi b)))
(defn- bi= [a b] (js* "~{} === ~{}" (bi a) (bi b)))
(defn- bi- [a b] (js* "~{} - ~{}" (bi a) (bi b)))
(defn- bi+ [a b] (js* "~{} + ~{}" (bi a) (bi b)))
(defn- num [x] (if (bigint? x) (js/Number x) x))))

;; The buf-* writer calls used throughout this file are declared here
;; and defined once both Buf realizations exist (below, after the cljs
;; Buf): on the JVM their bodies are the IBuf interface calls, on bb /
;; glojure / jank the IBuf protocol fns, on cljs the Buf methods.
;; Member-call syntax (.u8 w …) is not portable: jank's completion
;; objects have no native members, so its analyzer rejects (.i64 w …)
;; outright, and the protocol hosts dispatch through the fns anyway.
(declare buf-raw buf-pos buf-seek buf-u8 buf-u16 buf-u32 buf-i64
         buf-f64 buf-varint buf-bytes buf-off buf-patchU32)

#?(:clj (do
;; IBuf is a definterface on the JVM (primitive signatures — the
;; writer's inner loops) and a defprotocol on bb, glojure and jank,
;; whose compilers have no definterface. A protocol generates the same
;; method surface; every call site below goes through the buf-* fns,
;; the one spelling both dispatches share. The byte-block method is
;; putBytes, not bytes: this namespace's public (bytes [h]) fn would
;; clobber the protocol var of that name on the protocol hosts.
#?@(:jank [(defprotocol IBuf
             (raw [_]) (pos [_]) (seek [_ p]) (u8 [_ v]) (u16 [_ v])
             (u32 [_ v]) (i64 [_ v]) (f64 [_ v]) (varint [_ v])
             (putBytes [_ src off n]) (off [_ v]) (patchU32 [_ at v]))]
    :bb [(defprotocol IBuf
           (raw [_]) (pos [_]) (seek [_ p]) (u8 [_ v]) (u16 [_ v])
           (u32 [_ v]) (i64 [_ v]) (f64 [_ v]) (varint [_ v])
           (putBytes [_ src off n]) (off [_ v]) (patchU32 [_ at v]))]
    :glj [(defprotocol IBuf
            (raw [_]) (pos [_]) (seek [_ p]) (u8 [_ v]) (u16 [_ v])
            (u32 [_ v]) (i64 [_ v]) (f64 [_ v]) (varint [_ v])
            (putBytes [_ src off n]) (off [_ v]) (patchU32 [_ at v]))]
    :clj [(definterface IBuf
            (^bytes raw [])
            (^long pos [])
            (seek [^long p])
            (u8 [^long v])
            (u16 [^long v])
            (u32 [^long v])
            (i64 [^long v])
            (f64 [^double v])
            (varint [^long v])
            (putBytes [^bytes src ^long off ^long n])
            (off [^long v])
            (patchU32 [^long at ^long v]))])

;; glojure's Buf: its deftype compiles set! of a mutable field to
;; vreset! on the field's VALUE, but the constructor stores raw
;; values — the shared text's first seek dies on an int64 that is
;; not a volatile (measured, heron #48 re-run 6). So on glj the two
;; mutable fields hold volatiles from construction and every method
;; works through them; the method surface and byte layout are the
;; shared text's, unchanged.
#?(:glj (do
(deftype Buf [b p ^long width]
  IBuf
  (raw [_] @b)
  (pos [_] @p)
  (seek [_ np] (vreset! p np))
  (u8 [_ v] (when (>= @p (alength @b)) (vreset! b (ba-copy-of @b (* 2 (alength @b)))))
    (aset @b (int @p) (unchecked-byte v)) (vreset! p (inc @p)))
  (u16 [this v] (buf-u8 this v) (buf-u8 this (bit-shift-right v 8)))
  (u32 [this v] (buf-u16 this v) (buf-u16 this (bit-shift-right v 16)))
  (i64 [this v] (buf-u32 this v) (buf-u32 this (bit-shift-right v 32)))
  (f64 [this v] (buf-i64 this #?(:jank (enc/double->long-bits v) :default (Double/doubleToRawLongBits v))))
  (varint [this v]
    (loop [v v]
      (if (< v 128) (buf-u8 this v)
          (do (buf-u8 this (bit-or (bit-and v 127) 128)) (recur (unsigned-bit-shift-right v 7))))))
  (putBytes [_ src off n]
    (when (> (+ @p n) (alength @b)) (vreset! b (ba-copy-of @b (max (+ @p n) (* 2 (alength @b))))))
    (enc/arraycopy src off @b @p n) (vreset! p (+ @p n)))
  (off [this v] (if (== width 2) (buf-u16 this v) (buf-u32 this v)))
  (patchU32 [_ at v]
    (aset @b (int at) (unchecked-byte v))
    (aset @b (int (+ at 1)) (unchecked-byte (bit-shift-right v 8)))
    (aset @b (int (+ at 2)) (unchecked-byte (bit-shift-right v 16)))
    (aset @b (int (+ at 3)) (unchecked-byte (bit-shift-right v 24)))))

(defn- buf ^Buf [^long start ^long width]
  (let [b (Buf. (volatile! (byte-array (max 256 (+ start 256)))) (volatile! start) width)]
    (buf-seek b start) b)))
:default (do
(deftype Buf [^:unsynchronized-mutable ^bytes b
              ^:unsynchronized-mutable ^long p
              ^long width]
  IBuf
  (raw [_] b)
  (pos [_] p)
  (seek [_ np] (set! p np))
  (u8 [_ v] (when (>= p (alength b)) (set! b (ba-copy-of b (* 2 (alength b)))))
    (aset b (int p) (unchecked-byte v)) (set! p (inc p)))
  (u16 [this v] (buf-u8 this v) (buf-u8 this (bit-shift-right v 8)))
  (u32 [this v] (buf-u16 this v) (buf-u16 this (bit-shift-right v 16)))
  (i64 [this v] (buf-u32 this v) (buf-u32 this (bit-shift-right v 32)))
  (f64 [this v] (buf-i64 this #?(:jank (enc/double->long-bits v) :default (Double/doubleToRawLongBits v))))
  (varint [this v]
    (loop [v v]
      (if (< v 128) (buf-u8 this v)
          (do (buf-u8 this (bit-or (bit-and v 127) 128)) (recur (unsigned-bit-shift-right v 7))))))
  (putBytes [_ src off n]
    (when (> (+ p n) (alength b)) (set! b (ba-copy-of b (max (+ p n) (* 2 (alength b))))))
    (enc/arraycopy src off b p n) (set! p (+ p n)))
  (off [this v] (if (== width 2) (buf-u16 this v) (buf-u32 this v)))
  (patchU32 [_ at v]
    (aset b (int at) (unchecked-byte v))
    (aset b (int (+ at 1)) (unchecked-byte (bit-shift-right v 8)))
    (aset b (int (+ at 2)) (unchecked-byte (bit-shift-right v 16)))
    (aset b (int (+ at 3)) (unchecked-byte (bit-shift-right v 24)))))

(defn- buf ^Buf [^long start ^long width]
  (let [b (Buf. (byte-array (max 256 (+ start 256))) start width)]
    (buf-seek b start) b))))
))

;; The writer's buffer on ClojureScript: the same method surface the
;; shared writer calls (.u8/.u16/.u32/.i64/.f64/.varint/.bytes/.off/
;; .pos/.seek/.raw/.patchU32), over a growable Uint8Array + DataView.
;; The position field is `p`, as on the JVM, so it cannot collide with
;; the pos method. f32 is this host's spelling of the JVM's
;; float-bits-through-u32 write of column kind 8.
#?(:cljs (do
(deftype Buf [^:mutable b ^:mutable dv ^:mutable p width]
  Object
  (grow [_ need]
    (when (< (.-length b) need)
      (let [nb (js/Uint8Array. (max (* 2 (.-length b)) need))]
        (.set nb b)
        (set! b nb)
        (set! dv (js/DataView. (.-buffer nb))))))
  (raw [_] b)
  (pos [_] p)
  (seek [_ np] (set! p np))
  (u8 [this v]
    (when (>= p (.-length b)) (.grow this (* 2 (.-length b))))
    (aset b p (bit-and v 0xFF))
    (set! p (inc p)))
  (u16 [this v] (.u8 this v) (.u8 this (bit-shift-right (bit-and v 0xFFFF) 8)))
  (u32 [this v]
    (.grow this (+ p 4))
    (.setUint32 dv p (bit-and v 0xFFFFFFFF) true)
    (set! p (+ p 4)))
  (i64 [this v]
    (.grow this (+ p 8))
    (.setBigInt64 dv p (bi v) true)
    (set! p (+ p 8)))
  (f64 [this v]
    (.grow this (+ p 8))
    (.setFloat64 dv p v true)
    (set! p (+ p 8)))
  (f32 [this v]
    (.grow this (+ p 4))
    (.setFloat32 dv p v true)
    (set! p (+ p 4)))
  (varint [this v]
    (loop [v v]
      (if (< v 128) (.u8 this v)
          (do (.u8 this (bit-or (bit-and v 127) 128))
              (recur (quot v 128))))))
  (putBytes [this src off n]
    (.grow this (+ p n))
    (.set b (.subarray src off (+ off n)) p)
    (set! p (+ p n)))
  (off [this v] (if (== width 2) (.u16 this v) (.u32 this v)))
  (patchU32 [_ at v]
    (.setUint32 dv at (bit-and v 0xFFFFFFFF) true)))

(defn- buf [start width]
  (let [b (js/Uint8Array. (max 1024 (+ start 256)))]
    (->Buf b (js/DataView. (.-buffer b)) start width)))))

;; The one portable spelling of the writer calls (declared above),
;; as gated leaf fns in the style of rf64 above: on the JVM the body
;; is the IBuf interface call, on cljs the Buf method call, and on the
;; protocol hosts the protocol fn call — the only dispatch those hosts
;; have (jank's completion objects have no native members at all).
(defn- buf-raw [w] #?(:jank (raw w) :bb (raw w) :glj (raw w) :default (.raw w)))
(defn- buf-pos [w] #?(:jank (pos w) :bb (pos w) :glj (pos w) :default (.pos w)))
(defn- buf-seek [w p] #?(:jank (seek w p) :bb (seek w p) :glj (seek w p) :default (.seek w p)))
(defn- buf-u8 [w v] #?(:jank (u8 w v) :bb (u8 w v) :glj (u8 w v) :default (.u8 w v)))
(defn- buf-u16 [w v] #?(:jank (u16 w v) :bb (u16 w v) :glj (u16 w v) :default (.u16 w v)))
(defn- buf-u32 [w v] #?(:jank (u32 w v) :bb (u32 w v) :glj (u32 w v) :default (.u32 w v)))
(defn- buf-i64 [w v] #?(:jank (i64 w v) :bb (i64 w v) :glj (i64 w v) :default (.i64 w v)))
(defn- buf-f64 [w v] #?(:jank (f64 w v) :bb (f64 w v) :glj (f64 w v) :default (.f64 w v)))
(defn- buf-varint [w v] #?(:jank (varint w v) :bb (varint w v) :glj (varint w v) :default (.varint w v)))
(defn- buf-bytes [w src off n] #?(:jank (putBytes w src off n) :bb (putBytes w src off n) :glj (putBytes w src off n) :default (.putBytes w src off n)))
(defn- buf-off [w v] #?(:jank (off w v) :bb (off w v) :glj (off w v) :default (.off w v)))
(defn- buf-patchU32 [w at v] #?(:jank (patchU32 w at v) :bb (patchU32 w at v) :glj (patchU32 w at v) :default (.patchU32 w at v)))

(defn- align! [^Buf w ^long a]
  (loop [] (when-not (zero? (rem (buf-pos w) a)) (buf-u8 w 0) (recur))))

(defn- off-at ^long [^bytes b ^long i wide?]
  (if wide? (ru32 b i) (ru16 b i)))

;; ---------------------------------------------------------------------------
;; scalars — Eve's bytes without the two magic bytes (FORMAT-V1 §3)
;; ---------------------------------------------------------------------------

#?(:clj (def ^:private MAGIC (byte-array [(unchecked-byte 0xEE) (unchecked-byte 0xDB)]))
   :cljs (do (def ^:private MAGIC-0 0xEE)
             (def ^:private MAGIC-1 0xDB)))

#?(:clj (do
(defn scalar-body
  "x's Eve bytes without the magic prefix; nil is the single byte 0x00,
   a byte array the 0x28 node of §3. A reference (tag 0x15) is refused."
  ^bytes [x]
  (cond
    (nil? x) (byte-array 1)
    (host-bytes? x)
    (let [^bytes bs x n (alength bs)
          out (byte-array (+ 1 (varint-len n) n))]
      (aset out 0 (unchecked-byte 0x28))
      (loop [i 1 v n]
        (if (< v 128) (aset out (int i) (unchecked-byte v))
            (do (aset out (int i) (unchecked-byte (bit-or (bit-and v 127) 128)))
                (recur (inc i) (unsigned-bit-shift-right v 7)))))
      (enc/arraycopy bs 0 out (+ 1 (varint-len n)) n)
      out)
    :else
    (let [^bytes bs (codec/value->eve-bytes x)]
      (when (and (> (alength bs) 2) (== 0x15 (bit-and (aget bs 2) 0xFF)))
        (throw (ex-info "flat chunk: a value held by reference cannot be packed"
                        {:type ::unwritable :value x})))
      (enc/copy-of-range bs 2 (alength bs)))))
))

;; On ClojureScript the scalar body is sourced from the JS codec's flat
;; element writer (serialize-flat-element — the JS codec has no
;; value->eve-bytes, and its flat form is the same bytes on every host),
;; so scalar identity is Eve's existing cross-host contract.
#?(:cljs (do
(defn scalar-body
  "x's Eve bytes without the magic prefix; nil is the single byte 0x00,
   a Uint8Array the 0x28 node of §3. A reference (tag 0x15) is refused.
   Mirrors the JVM scalar-body, sourced from the JS codec's flat
   element writer (the same bytes on every host)."
  [x]
  (cond
    (nil? x) (js/Uint8Array.of 0)
    (instance? js/Uint8Array x)
    (let [n (.-length x)
          out (js/Uint8Array. (+ 1 (varint-len n) n))]
      (aset out 0 0x28)
      (loop [i 1 v n]
        (if (< v 128) (aset out i v)
            (do (aset out i (bit-or (bit-and v 127) 128))
                (recur (inc i) (quot v 128)))))
      (.set out x (+ 1 (varint-len n)))
      out)
    :else
    (let [bs (codec/serialize-flat-element x)
          ;; the flat element carries the two magic bytes, as the JVM's
          ;; value->eve-bytes does; the JVM body strips them, and so
          ;; does this
          strip (if (and (> (.-length bs) 2)
                         (== MAGIC-0 (aget bs 0)) (== MAGIC-1 (aget bs 1)))
                  2 0)
          body (.subarray bs strip)]
      (when (and (pos? (.-length body)) (== 0x15 (aget body 0)))
        (throw (ex-info "flat chunk: a value held by reference cannot be packed"
                        {:type :eve.flat.chunk/unwritable :value x})))
      (js/Uint8Array. body))))
))

(defn- scalar-len
  "Byte length of the Eve scalar body at i of b (tag + payload)."
  ^long [^bytes b ^long i]
  (let [t (ru8 b i)]
    (case (int t)
      0x00 1
      (0x01 0x02) 1
      0x03 5
      (0x04 0x0E 0x0F) 9
      (0x05 0x07 0x0C) (+ 2 (ru8 b (inc i)))
      (0x06 0x08) (+ 5 (ru32 b (inc i)))
      (0x09 0x0D) (let [nl (ru8 b (inc i))] (+ 3 nl (ru8 b (+ i 2 nl))))
      0x0A (let [nl (ru32 b (inc i))] (+ 9 nl (ru32 b (+ i 5 nl))))
      0x0B 17
      0x14 3
      0x16 (+ 5 (ru32 b (inc i)))
      0x17 (let [n1 (ru32 b (inc i))] (+ 9 n1 (ru32 b (+ i 5 n1))))
      0x18 (+ 9 (ru32 b (+ i 5)))
      0x1B (+ 6 (ru32 b (+ i 2)))
      0x28 (let [[n p] (rvarint b (inc i))] (+ (- p i) n))
      (throw (ex-info "flat chunk: a scalar tag this reader does not size"
                      {:type ::bad-tag :tag t :offset i})))))

(defn- scalar-at
  "The plain value of the scalar body at i of b."
  [b i]
  (let [t (ru8 b i)]
    (cond
      (== t 0x00) nil
      (== t 0x28) (let [[n p] (rvarint b (inc i))]
                    #?(:clj (enc/copy-of-range b p (+ p n))
                       :cljs (js/Uint8Array. (.subarray b p (+ p n)))))
      :else (let [n (scalar-len b i)
                  bs #?(:clj (let [bs (byte-array (+ 2 n))]
                               (aset bs 0 (aget MAGIC 0)) (aset bs 1 (aget MAGIC 1))
                               (enc/arraycopy b i bs 2 n)
                               bs)
                        :cljs (let [bs (js/Uint8Array. (+ 2 n))]
                                (aset bs 0 MAGIC-0) (aset bs 1 MAGIC-1)
                                (.set bs (.subarray b i (+ i n)) 2)
                                bs))]
              (codec/decode nil bs)))))

(defn- key-bytes
  "Eve's canonical key bytes of a plain key value (ascending order is
   d/compare-bytes over these)."
  ^bytes [k]
  (codec/encode-key k))

;; ---------------------------------------------------------------------------
;; reps — the writer's input tree. Plain values convert to reps; the chunk
;; handles of part 3 convert back, so re-packing a flat is a rep walk.
;; ---------------------------------------------------------------------------

(deftype BytesVal [^bytes bs])
(deftype TypedVal [tkey fp fields])   ;; fields: array-map field-keyword -> rep, declaration order
(deftype MetaVal [inner meta-rep]
  Object
  ;; A rep carrying metadata prints as the value it wraps: reps surface
  ;; in error messages and debug prints, and the default Object print
  ;; (eve.flat.chunk.MetaVal@hash) hides the value entirely.
  (toString [_] (pr-str inner)))

(defprotocol IFlatHandle
  (-rep [h] "this handle's value as a rep, metadata included")
  (-chunk-bytes [h] "the bytes of the chunk this handle reads"))

;; The typed-value machinery is the JVM's (class reflection, §6); on
;; ClojureScript, on jank (whose analyzer has no class reflection to
;; read it with) and on glojure (whose record class is not a
;; java.lang.Class) a record packs as its field map in v1: no type
;; table is written on those hosts (the generated sisters are H5's).
#?(:jank (do) :glj (do) :clj (do
(defn- type-key-of
  "The \"ns/Type\" key of a record class (FORMAT-V1 §6)."
  ^String [^Class c]
  (let [n (.getName c) i (.lastIndexOf n ".")]
    (if (neg? i) n (str (subs n 0 i) "/" (subs n (inc i))))))

(defn- record-basis
  "A defrecord class's field keywords in declaration order, or nil."
  [^Class c]
  (try (let [m (.getMethod c "getBasis" (into-array Class []))]
         (vec (.invoke m nil (object-array 0))))
       (catch Throwable _ nil)))

(defn- fingerprint
  "The 64-bit layout fingerprint of §6: a hash over the type key, the
   field names and the field value classes, in declaration order."
  ^long [tkey fields]
  (let [s (pr-str [tkey (mapv (fn [[k v]] [k (cond (instance? TypedVal v) [:type (.-tkey ^TypedVal v)]
                                                   (instance? BytesVal v) :bytes
                                                   (coll? v) :coll
                                                   :else (class v))]) fields)])
        digest (java.security.MessageDigest/getInstance "SHA-256")
        bs (.digest digest (.getBytes ^String s "UTF-8"))]
    (loop [i 0 acc 0]
      (if (== i 8) acc (recur (inc i) (bit-or (bit-shift-left acc 8) (bit-and (aget bs (int i)) 0xFF)))))))
))

(declare to-rep)

;; Converters for values that are neither plain data nor flat handles:
;; (fn [value] -> rep or nil). The generated sister registers one for
;; eve-deftype instances (eve.flat.sister, lane H5): an instance of a
;; type with a sister registration packs as that type's typed rep.
(defonce ^:private rep-converters (atom []))

(defn register-rep-converter!
  "Register a rep converter, consulted by to-rep (and pack) for any value
   the plain branches do not claim. Answers f."
  [f]
  (swap! rep-converters conj f)
  f)

(defn- convert-rep
  "The first registered converter's rep for v, or nil."
  [v]
  (some (fn [f] (f v)) @rep-converters))

;; Nominal converters: for values whose NOMINAL type is their flat
;; form. A sister-registered record is the case in point: it is
;; map-shaped, so to-rep's plain map branch would pack its content
;; and lose the type before the converter above is ever consulted.
;; A nominal converter is consulted BEFORE the plain collection
;; branches and answers nil for every value it does not claim, so
;; plain data and the collection types pack exactly as they do
;; without one.
(defonce ^:private nominal-rep-converters (atom []))

(defn register-nominal-rep-converter!
  "Register a nominal rep converter, consulted by to-rep before the
   plain collection branches. Answers f."
  [f]
  (swap! nominal-rep-converters conj f)
  f)

(defn- convert-nominal-rep
  "The first registered nominal converter's rep for v, or nil."
  [v]
  (some (fn [f] (f v)) @nominal-rep-converters))

#?(:jank (do) :glj (do) :clj (do
(defn- typed-rep [v]
  (let [c (class v) tkey (type-key-of c)
        ;; a record's field keys are keywords; the class basis names
        ;; them as symbols -- one enumeration, keyword form, basis order
        basis (mapv (fn [f] (keyword (name f))) (or (record-basis c) []))
        fields (reduce (fn [m k] (assoc m k (to-rep (get v k)))) (array-map)
                       (distinct (concat basis (keys v))))]
    (TypedVal. tkey (fingerprint tkey fields) fields)))
))

(defn to-rep
  "A plain value (or a flat handle) as a rep tree."
  [v]
  (let [nom (convert-nominal-rep v)
        rep (cond
              (satisfies? IFlatHandle v) (-rep v)
              (some? nom) nom
              (host-bytes? v) (BytesVal. v)
              #?@(:jank [] :glj [] :clj [(record? v) (typed-rep v)])
              (map? v) (into {} (map (fn [[k val]] [(to-rep k) (to-rep val)])) v)
              (set? v) (into #{} (map to-rep) v)
              (vector? v) (mapv to-rep v)
              (sequential? v) (apply list (map to-rep v))
              :else (or (convert-rep v) v))
        m #?(:clj (when (instance? clojure.lang.IObj v) (meta v))
             :cljs (when (satisfies? IMeta v) (meta v)))]
    (if m
      (MetaVal. rep (to-rep m))
      rep)))

;; ---------------------------------------------------------------------------
;; the scan — symbol table, shapes, types for one chunk (FORMAT-V1 §4, §6)
;; ---------------------------------------------------------------------------

#?(:clj (defn- utf8-bytes ^bytes [s] (enc/utf8-bytes s))
   :cljs (defn- utf8-bytes [s] (.encode (js/TextEncoder.) s)))

(defn- sort-by-key-bytes
  "xs sorted by Eve's canonical order: ascending encoded key bytes.
   A rep with no key bytes (a byte array inside a collection key) falls
   back to its printed form, so the order stays deterministic. Keyed
   and unkeyed reps sort in one byte space (lane C1's scheme; the
   CLJS development vehicle prefixed a flag byte instead — the
   divergence is finding F-A in doc/flat/X1-STATUS.md, and this
   shared form follows the JVM pin on both hosts)."
  [xs]
  (mapv second (sort-by first d/compare-bytes
                        (map (fn [x] [(try (key-bytes x)
                                           (catch #?(:clj Throwable :cljs :default) _
                                             (utf8-bytes (pr-str x)))) x]) xs))))

(defn- shaped-keys
  "The canonical key list of rep map m when every key may live in a shape
   (keyword, symbol or string), else nil."
  [m]
  (when (every? (fn [k] (or (keyword? k) (symbol? k) (string? k))) (keys m))
    (sort-by-key-bytes (keys m))))

(declare scan!)

;; The scan's algorithm is one: counts by [total uses, key uses],
;; symbol codes by descending use (ties by string), shapes and types
;; in first-met order. The accumulator substrate is the host's — a
;; java.util.HashMap of long arrays on the JVM, volatile maps on
;; ClojureScript, atoms of persistent maps on jank and on glojure
;; (whose analyzers have no java.util to read the JVM text with) — so the
;; walk is written once per host. (The JVM text carries the F-E
;; repair: entries are sorted as entries, not mapped to vectors
;; first.)
#?(:jank (do) :glj (do) :clj (do
(defn- scan-map! [m ^HashMap counts ^HashMap shapes ^HashMap types]
  (doseq [[k v] m] (scan! k counts shapes types true) (scan! v counts shapes types false))
  (when-let [ks (shaped-keys m)]
    (when-not (.containsKey shapes [nil ks]) (.put shapes [nil ks] (.size shapes)))))

(defn- scan!
  [rep ^HashMap counts ^HashMap shapes ^HashMap types key?]
  (cond
    (or (keyword? rep) (symbol? rep) (string? rep))
    (let [^longs c (or (.get counts rep) (let [c (long-array 2)] (.put counts rep c) c))]
      (aset c 0 (inc (aget c 0)))
      (when key? (aset c 1 (inc (aget c 1)))))
    (instance? MetaVal rep)
    (do (scan! (.-inner ^MetaVal rep) counts shapes types key?)
        (scan! (.-meta-rep ^MetaVal rep) counts shapes types false))
    (instance? TypedVal rep)
    (let [tv ^TypedVal rep tk [(.-tkey tv) (.-fp tv)]]
      (when-not (.containsKey types tk) (.put types tk (.size types)))
      (doseq [[k v] (.-fields tv)] (scan! k counts shapes types true) (scan! v counts shapes types false))
      (let [ks (sort-by-key-bytes (keys (.-fields tv)))]
        (when-not (.containsKey shapes [(.get types tk) ks])
          (.put shapes [(.get types tk) ks] (.size shapes)))))
    (map? rep) (scan-map! rep counts shapes types)
    (coll? rep) (doseq [e rep] (scan! e counts shapes types false))
    :else nil))

(defn- field-class
  "A type-table field class from the first instance's rep (§6):
   [:prim subtype] [:ref type-index] [:ser]. Subtype codes are Eve's
   typed-array codes where the value has one, else 0 (a general scalar)."
  [rep types]
  (cond
    (instance? TypedVal rep) [:ref (.get types [(.-tkey ^TypedVal rep) (.-fp ^TypedVal rep)])]
    (instance? BytesVal rep) [:prim 1]
    (instance? MetaVal rep) (field-class (.-inner ^MetaVal rep) types)
    (coll? rep) [:ser 0]
    :else [:prim (cond (instance? Double rep) 9
                       (instance? Float rep) 8
                       (instance? Long rep) 10
                       (instance? Integer rep) 6
                       (instance? Boolean rep) 0
                       :else 0)]))

(defn- scan
  "The chunk context for rep: symbol codes, shapes, types."
  [rep]
  (let [counts (HashMap.) shapes (HashMap.) types (HashMap.)]
    (scan! rep counts shapes types false)
    (let [member? (fn [e] (let [k (key e) ^longs c (val e)]
                            (or (keyword? k) (symbol? k) (>= (aget c 0) 2) (pos? (aget c 1)))))
          syms (->> (filter member? counts)
                    (sort-by (fn [e] [(- (aget ^longs (val e) 0)) (str (key e))]))
                    (mapv key))
          shape-list (mapv (fn [[k _]] {:t (first k) :ks (second k)})
                           (sort-by second (map (fn [e] [(key e) (val e)]) shapes)))
          type-list (mapv (fn [[tk _]] {:key (first tk) :fp (second tk)})
                          (sort-by second (map (fn [e] [(key e) (val e)]) types)))]
      ;; field classes need one instance per type; find them in the rep
      (let [instances (HashMap.)]
        (letfn [(find! [r]
                  (cond (instance? TypedVal r)
                        (let [tv ^TypedVal r tk [(.-tkey tv) (.-fp tv)]]
                          (when-not (.containsKey instances tk) (.put instances tk tv))
                          (doseq [[_ v] (.-fields tv)] (find! v)))
                        (instance? MetaVal r) (find! (.-inner ^MetaVal r))
                        (coll? r) (doseq [e r] (find! e))
                        (map? r) (doseq [[_ v] r] (find! v))
                        :else nil))]
          (find! rep))
        {:sym (zipmap syms (range)) :syms syms
         :shapes (zipmap (map (fn [s] [(:t s) (:ks s)]) shape-list) (range))
         :shape-list shape-list
         :types (zipmap (map (fn [t] [(:key t) (:fp t)]) type-list) (range))
         :type-list (mapv (fn [t]
                            (let [tv (.get instances [(:key t) (:fp t)])]
                              (assoc t :fields
                                     (mapv (fn [k] {:name k
                                                    :class (field-class (get (.-fields ^TypedVal tv) k) types)})
                                           (sort-by-key-bytes (keys (.-fields ^TypedVal tv)))))))
                          type-list)}))))
))

#?(:jank (do
(defn- scan!
  [rep counts shapes key?]
  (cond
    (or (keyword? rep) (symbol? rep) (string? rep))
    (let [c (or (get @counts rep) [0 0])
          c [(inc (nth c 0)) (if key? (inc (nth c 1)) (nth c 1))]]
      (swap! counts assoc rep c))

    (instance? MetaVal rep)
    (do (scan! (.-inner rep) counts shapes key?)
        (scan! (.-meta-rep rep) counts shapes false))

    (map? rep)
    (do (doseq [[k v] rep] (scan! k counts shapes true) (scan! v counts shapes false))
        (when-let [ks (shaped-keys rep)]
          (when-not (contains? @shapes [nil ks])
            (swap! shapes assoc [nil ks] (count @shapes)))))

    (coll? rep) (doseq [e rep] (scan! e counts shapes false))
    :else nil))

(defn- scan
  "The chunk context for rep: symbol codes, shapes. No type table on
   this host in v1 (records pack as field maps, as on ClojureScript),
   so :types is empty and :type-list []."
  [rep]
  (let [counts (atom {}) shapes (atom {})]
    (scan! rep counts shapes false)
    (let [member? (fn [[k c]] (or (keyword? k) (symbol? k)
                                  (>= (nth c 0) 2) (pos? (nth c 1))))
          syms (->> (filter member? @counts)
                    (sort-by (fn [[k c]] [(- (nth c 0)) (str k)]))
                    (mapv key))
          shape-list (mapv (fn [[k _]] {:t (first k) :ks (second k)})
                           (sort-by second (map (fn [e] [(key e) (val e)]) @shapes)))]
      {:sym (zipmap syms (range)) :syms syms
       :shapes (zipmap (map (fn [s] [(:t s) (:ks s)]) shape-list) (range))
       :shape-list shape-list
       :types {} :type-list []})))
))

;; glojure takes the jank text verbatim: the same walk on the same
;; substrate (atoms of persistent maps), no type table in v1.
#?(:glj (do
(defn- scan!
  [rep counts shapes key?]
  (cond
    (or (keyword? rep) (symbol? rep) (string? rep))
    (let [c (or (get @counts rep) [0 0])
          c [(inc (nth c 0)) (if key? (inc (nth c 1)) (nth c 1))]]
      (swap! counts assoc rep c))

    (instance? MetaVal rep)
    (do (scan! (.-inner rep) counts shapes key?)
        (scan! (.-meta-rep rep) counts shapes false))

    (map? rep)
    (do (doseq [[k v] rep] (scan! k counts shapes true) (scan! v counts shapes false))
        (when-let [ks (shaped-keys rep)]
          (when-not (contains? @shapes [nil ks])
            (swap! shapes assoc [nil ks] (count @shapes)))))

    (coll? rep) (doseq [e rep] (scan! e counts shapes false))
    :else nil))

(defn- scan
  "The chunk context for rep: symbol codes, shapes. No type table on
   this host in v1 (records pack as field maps, as on ClojureScript),
   so :types is empty and :type-list []."
  [rep]
  (let [counts (atom {}) shapes (atom {})]
    (scan! rep counts shapes false)
    (let [member? (fn [[k c]] (or (keyword? k) (symbol? k)
                                  (>= (nth c 0) 2) (pos? (nth c 1))))
          syms (->> (filter member? @counts)
                    (sort-by (fn [[k c]] [(- (nth c 0)) (str k)]))
                    (mapv key))
          shape-list (mapv (fn [[k _]] {:t (first k) :ks (second k)})
                           (sort-by second (map (fn [e] [(key e) (val e)]) @shapes)))]
      {:sym (zipmap syms (range)) :syms syms
       :shapes (zipmap (map (fn [s] [(:t s) (:ks s)]) shape-list) (range))
       :shape-list shape-list
       :types {} :type-list []})))
))

#?(:cljs (do
(defn- scan!
  [rep counts shapes key?]
  (cond
    (or (keyword? rep) (symbol? rep) (string? rep))
    (let [c (or (get @counts rep) [0 0])
          c [(inc (nth c 0)) (if key? (inc (nth c 1)) (nth c 1))]]
      (vswap! counts assoc rep c))

    (instance? MetaVal rep)
    (do (scan! (.-inner rep) counts shapes key?)
        (scan! (.-meta-rep rep) counts shapes false))

    (map? rep)
    (do (doseq [[k v] rep] (scan! k counts shapes true) (scan! v counts shapes false))
        (when-let [ks (shaped-keys rep)]
          (when-not (contains? @shapes [nil ks])
            (vswap! shapes assoc [nil ks] (count @shapes)))))

    (coll? rep) (doseq [e rep] (scan! e counts shapes false))
    :else nil))

(defn- scan
  "The chunk context for rep: symbol codes, shapes. No type table on
   this host in v1, so :types is empty and :type-list []."
  [rep]
  (let [counts (volatile! {}) shapes (volatile! {})]
    (scan! rep counts shapes false)
    (let [member? (fn [[k c]] (or (keyword? k) (symbol? k)
                                  (>= (nth c 0) 2) (pos? (nth c 1))))
          syms (->> (filter member? @counts)
                    (sort-by (fn [[k c]] [(- (nth c 0)) (str k)]))
                    (mapv key))
          shape-list (mapv (fn [[k _]] {:t (first k) :ks (second k)})
                           (sort-by second (map (fn [e] [(key e) (val e)]) @shapes)))]
      {:sym (zipmap syms (range)) :syms syms
       :shapes (zipmap (map (fn [s] [(:t s) (:ks s)]) shape-list) (range))
       :shape-list shape-list
       :types {} :type-list []})))
))

;; ---------------------------------------------------------------------------
;; columns (FORMAT-V1 §5). A plan is {:kind k} with :base/:width for the
;; narrowed kind and :base-plan/:runs for run-end.
;; ---------------------------------------------------------------------------

#?(:clj (do
(defn- plain-integer? [x]
  (and (integer? x) (not (instance? clojure.lang.BigInt x))
       (not (instance? java.math.BigInteger x)) (not (instance? java.math.BigDecimal x))))
)
   :cljs (do
(defn- plain-integer?
  "An integer on this host: a js/BigInt, or an integral JS number
   (Eve's CLJS number model writes those as integers, as its scalar
   codec does). NaN and the infinities are not integers."
  [x]
  (or (bigint? x)
      (and (number? x) (== x (js/Math.floor x)) (js/isFinite x))))

(defn- val=
  "Column-value equality: integers compare in BigInt space, so a
   js/BigInt and an integral number of the same value are one value."
  [a b]
  (if (or (bigint? a) (bigint? b))
    (and (plain-integer? a) (plain-integer? b) (bi= a b))
    (= a b)))
))

(defn- runs-of
  "[[value run-length] ...] over consecutive distinct values."
  [vals]
  (reduce (fn [rs v]
            (if (and (seq rs) (#?(:clj = :cljs val=) v (first (peek rs))))
              (conj (pop rs) [v (inc (second (peek rs)))])
              (conj rs [v 1])))
          [] vals))

;; The planner's integer arithmetic, per host. On the JVM the range
;; is computed with promotion (-'): at the C1 pin it was (- mx mn),
;; which throws ArithmeticException on a full-range i64 column
;; (finding F-C) — the plan the decision tree prescribes was
;; unreachable for exactly the columns kind 10 exists for. On
;; ClojureScript the math is BigInt throughout and cannot overflow.
#?(:clj (do
(defn- col-min [present] (reduce min (map long present)))
(defn- col-max [present] (reduce max (map long present)))
(defn- col-range [mn mx] (-' mx mn))
(defn- ile [a b] (<= a b))
(def ^:private I32-MIN #?(:jank -2147483648 :default Integer/MIN_VALUE))
(def ^:private I32-MAX #?(:jank 2147483647 :default Integer/MAX_VALUE)))
   :cljs (do
(def ^:private INT32-MIN (js/BigInt "-2147483648"))
(def ^:private INT32-MAX (js/BigInt "2147483647"))
(defn- col-min [present] (reduce (fn [a b] (if (bi< b a) b a)) (map bi present)))
(defn- col-max [present] (reduce (fn [a b] (if (bi< a b) b a)) (map bi present)))
(defn- col-range [mn mx] (bi- mx mn))
(defn- ile [a b] (bi<= a b))
(def ^:private I32-MIN INT32-MIN)
(def ^:private I32-MAX INT32-MAX)))

(defn- column-plan
  "The §5 column plan for scalar reps vals (nils allowed), or nil.
   One decision tree on both hosts (lane C1's, including its gate on
   the width-4 narrowing — finding F-B: the CLJS vehicle narrowed
   whenever the range fit u32; here width 4 is reached only inside
   the I32-MIN branch, as at the pin); only the integer arithmetic
   under it is the host's."
  [cx vals]
  (let [present (filterv some? vals) n (count vals)]
    (when (seq present)
      (let [base
            (cond
              (every? boolean? present) {:kind 16}
              (every? plain-integer? present)
              (let [mn (col-min present) mx (col-max present)
                    range (col-range mn mx)]
                (cond
                  (and (>= n 16) (ile range 255)) {:kind 22 :base mn :width 1}
                  (and (>= n 16) (ile range 65535)) {:kind 22 :base mn :width 2}
                  (ile I32-MIN mn) (if (ile mx I32-MAX)
                                     {:kind 6}
                                     (if (and (>= n 16) (ile range 4294967295))
                                       {:kind 22 :base mn :width 4}
                                       {:kind 10}))
                  :else {:kind 10}))
              #?@(:jank [(every? number? present) {:kind 9}]
                  :clj [(every? #(instance? Float %) present) {:kind 8}
                        (every? #(instance? Double %) present) {:kind 9}]
                  ;; no Float on this host: the numbers that are not
                  ;; integers are doubles (kind 9), as on the JVM
                  :cljs [(every? number? present) {:kind 9}])
              (every? #(contains? (:sym cx) %) present)
              {:kind (if (< (reduce max (map #(get (:sym cx) %) present)) 256) 17 18)}
              (every? string? present) {:kind 19}
              :else nil)]
        (when base
          (if (and (contains? #{6 10 17 18} (:kind base)) (>= n 32)
                   (<= (count (runs-of vals)) (max 2 (quot n 16))))
            {:kind 23 :base-plan base :runs (runs-of vals)}
            base))))))

(declare write-node!)

(defn- write-column!
  "Column bytes for plan over vals. node-offsets is required for kind 20
   (the element nodes are written by the caller, children first)."
  [w cx plan vals node-offsets]
  (let [n (count vals) kind (:kind plan) nils? (boolean (some nil? vals))]
    (buf-u8 w (bit-or kind (if nils? 0x80 0)))
    (when nils?
      (dotimes [i (quot (+ n 7) 8)]
        (buf-u8 w (reduce (fn [acc j] (let [idx (+ (* i 8) j)]
                                     (if (and (< idx n) (some? (nth vals idx)))
                                       (bit-or acc (bit-shift-left 1 j)) acc)))
                       0 (range 8)))))
    (case (int kind)
      16 (dotimes [i (quot (+ n 7) 8)]
           (buf-u8 w (reduce (fn [acc j] (let [idx (+ (* i 8) j)]
                                        (if (and (< idx n) (nth vals idx))
                                          (bit-or acc (bit-shift-left 1 j)) acc)))
                          0 (range 8))))
      6 (do (align! w 4) (doseq [v vals] (buf-u32 w #?(:clj (long (or v 0)) :cljs (num (or v 0))))))
      10 (do (align! w 8) (doseq [v vals] (buf-i64 w #?(:clj (long (or v 0)) :cljs (or v 0)))))
      #?@(:jank [8 (do (align! w 4) (doseq [v vals] (buf-u32 w (enc/float->int-bits (float (or v 0.0))))))]
          :clj [8 (do (align! w 4) (doseq [v vals] (buf-u32 w (Float/floatToRawIntBits (float (or v 0.0))))))]
          :cljs [8 (do (align! w 4) (doseq [v vals] (.f32 w (or v 0.0))))])
      9 (do (align! w 8) (doseq [v vals] (buf-f64 w #?(:clj (double (or v 0.0)) :cljs (or v 0.0)))))
      17 (doseq [v vals] (buf-u8 w (if (nil? v) 0 (get (:sym cx) v))))
      18 (doseq [v vals] (buf-u16 w (if (nil? v) 0 (get (:sym cx) v))))
      19 (let [bs #?(:clj (mapv (fn [v] (if (nil? v) (byte-array 0) (enc/utf8-bytes v))) vals)
                     :cljs (let [enc (js/TextEncoder.)]
                             (mapv (fn [v] (if (nil? v) (js/Uint8Array. 0) (.encode enc v))) vals)))]
           (align! w 4)
           (reduce (fn [acc b] (buf-u32 w acc) (+ acc (alength b))) 0 bs)
           (buf-u32 w (reduce + (map alength bs)))
           (doseq [b bs] (buf-bytes w b 0 (alength b))))
      20 (doseq [o node-offsets] (buf-off w o))
      22 (let [base (:base plan) width (:width plan)]
           (buf-i64 w base) (buf-u8 w width) (align! w width)
           (doseq [v vals]
             (let [x #?(:clj (- (long (or v base)) base)
                        :cljs (js/Number (bi- (bi (or v base)) base)))]
               (case (int width) 1 (buf-u8 w x) 2 (buf-u16 w x) 4 (buf-u32 w x)))))
      23 (let [runs (:runs plan) base-plan (:base-plan plan)]
           (buf-varint w (count runs))
           (write-column! w cx (assoc base-plan :kind (:kind base-plan))
                          (mapv first runs) nil)
           (reduce (fn [end [_ len]] (buf-u32 w (+ end len)) (+ end len)) 0 runs))
      (throw (ex-info "flat chunk: no writer for column kind" {:kind kind})))))

;; ---------------------------------------------------------------------------
;; nodes (FORMAT-V1 §4): children before parents, root last, offsets
;; absolute and one width per chunk.
;; ---------------------------------------------------------------------------

(defn- write-offsets-node!
  "Tag, head bytes written by head!, then n width-offsets of children
   (already written by child-offsets, a vector of their offsets)."
  ^long [^Buf w tag head! child-offsets]
  (let [s (buf-pos w)]
    (buf-u8 w tag)
    (head!)
    (doseq [o child-offsets] (buf-off w (long o)))
    s))

(defn- write-map-node!
  ^long [^Buf w cx shape-idx fields]
  (let [ks (:ks (nth (:shape-list cx) shape-idx))
        offs (mapv (fn [k] (write-node! w cx (get fields k))) ks)]
    (write-offsets-node! w 0x21 #(buf-varint w shape-idx) offs)))

(defn- columnable-map-rows?
  "A BATCH: >= 2 rows, all plain maps of one shape, or all TypedVals of
   one type. Answers the shape index, or nil."
  [cx rows]
  (when (and (>= (count rows) 2)
             (or (every? map? rows) (every? #(instance? TypedVal %) rows)))
    (let [idxs (map (fn [r]
                      #?(:clj (if (instance? TypedVal r)
                                (get (:shapes cx) [(get (:types cx) [(.-tkey ^TypedVal r) (.-fp ^TypedVal r)])
                                                   (sort-by-key-bytes (keys (.-fields ^TypedVal r)))])
                                (when-let [ks (shaped-keys r)] (get (:shapes cx) [nil ks])))
                         :cljs (when-let [ks (shaped-keys r)] (get (:shapes cx) [nil ks]))))
                    rows)]
      (when (and (every? some? idxs) (apply = idxs)) (first idxs)))))

(defn- write-batch!
  ^long [^Buf w cx shape-idx rows]
  (let [ks (:ks (nth (:shape-list cx) shape-idx)) n (count rows)
        col-offsets
        (mapv (fn [k]
                (let [vals #?(:clj (mapv (fn [r] (if (instance? TypedVal r)
                                                   (get (.-fields ^TypedVal r) k)
                                                   (get r k))) rows)
                              :cljs (mapv (fn [r] (get r k)) rows))
                      nested (columnable-map-rows? cx vals)
                      plan (when-not nested (column-plan cx vals))]
                  (cond
                    nested ;; a struct column (§5 kind 21): the field's own batch, then [21][its offset]
                    (let [boff (write-batch! w cx nested vals)
                          s (buf-pos w)]
                      (buf-u8 w 21) (buf-off w boff) s)
                    plan
                    (let [s (buf-pos w)] (write-column! w cx plan vals nil) s)
                    :else
                    (let [offs (mapv (fn [v] (write-node! w cx v)) vals)
                          s (buf-pos w)]
                      (write-column! w cx {:kind 20} vals offs) s))))
              ks)
        s (buf-pos w)]
    (buf-u8 w 0x26) (buf-varint w shape-idx) (buf-varint w n)
    (doseq [o col-offsets] (buf-off w (long o)))
    s))

(defn- write-keys-node!
  "A VEC or COL node over already-sorted scalar-or-node elements."
  ^long [^Buf w cx elems]
  (let [plan (when (every? (fn [e] (or (nil? e) (not (coll? e)))) elems)
               (column-plan cx elems))]
    (if plan
      (let [s (buf-pos w)]
        (buf-u8 w 0x23) (buf-varint w (count elems)) (write-column! w cx plan elems nil) s)
      (let [offs (mapv (fn [e] (write-node! w cx e)) elems)]
        (write-offsets-node! w 0x22 #(buf-varint w (count elems)) offs)))))

(defn- write-node!
  ^long [^Buf w cx rep]
  (cond
    (nil? rep) (let [s (buf-pos w)] (buf-u8 w 0) s)

    (instance? BytesVal rep)
    (let [s (buf-pos w) body (scalar-body (.-bs ^BytesVal rep))]
      (buf-bytes w body 0 (alength body)) s)

    (instance? MetaVal rep)
    (let [mv ^MetaVal rep
          vo (write-node! w cx (.-inner mv))
          mo (write-node! w cx (.-meta-rep mv))
          s (buf-pos w)]
      (buf-u8 w 0x29) (buf-off w vo) (buf-off w mo) s)

    #?@(:clj [(instance? TypedVal rep)
              (let [tv ^TypedVal rep
                    tidx (get (:types cx) [(.-tkey tv) (.-fp tv)])
                    sidx (get (:shapes cx) [tidx (sort-by-key-bytes (keys (.-fields tv)))])]
                (write-map-node! w cx sidx (.-fields tv)))])

    (map? rep)
    (if-let [ks (shaped-keys rep)]
      (write-map-node! w cx (get (:shapes cx) [nil ks]) rep)
      (let [es (mapv (fn [[k v]] [(try (key-bytes k) (catch #?(:clj Throwable :cljs :default) _ nil)) k v]) rep)
            es (sort (fn [a b] (if (and (first a) (first b))
                                 (d/compare-bytes (first a) (first b))
                                 (compare (pr-str (second a)) (pr-str (second b))))) es)
            n (count es)
            keys-off (write-keys-node! w cx (mapv second es))
            vals (mapv #(nth % 2) es)
            plan (column-plan cx vals)
            vals-off (if plan
                       (let [s (buf-pos w)] (buf-u8 w 0x23) (buf-varint w n)
                         (write-column! w cx plan vals nil) s)
                       (let [offs (mapv (fn [v] (write-node! w cx v)) vals)]
                         (write-offsets-node! w 0x22 #(buf-varint w n) offs)))
            s (buf-pos w)]
        (buf-u8 w 0x27) (buf-varint w n) (buf-off w keys-off) (buf-off w vals-off) s))

    (set? rep)
    (let [elems (sort-by-key-bytes (vec rep))
          keys-off (write-keys-node! w cx elems)
          s (buf-pos w)]
      ;; the sort above orders by the reps' own key bytes; elements that
      ;; are not scalars have no key bytes and keep set order — sets of
      ;; collections are the documented weak case (see C1-STATUS)
      (buf-u8 w 0x24) (buf-varint w (count elems)) (buf-off w keys-off) s)

    (vector? rep)
    (let [bidx (columnable-map-rows? cx rep)]
      (cond
        bidx (write-batch! w cx bidx rep)
        :else
        (let [plan (when (every? (fn [e] (or (nil? e) (not (coll? e)) (instance? BytesVal e))) rep)
                     ;; byte arrays have no §5 column; exclude them
                     (when-not (some #(instance? BytesVal %) rep) (column-plan cx rep)))]
          (if plan
            (let [s (buf-pos w)]
              (buf-u8 w 0x23) (buf-varint w (count rep)) (write-column! w cx plan rep nil) s)
            (let [offs (mapv (fn [e] (write-node! w cx e)) rep)]
              (write-offsets-node! w 0x22 #(buf-varint w (count rep)) offs))))))

    (sequential? rep)
    (let [offs (mapv (fn [e] (write-node! w cx e)) rep)]
      (write-offsets-node! w 0x25 #(buf-varint w (count rep)) offs))

    :else
    (let [s (buf-pos w)
          code (get (:sym cx) rep)]
      (if (some? code)
        (do (buf-u8 w 0x20) (buf-varint w (long code)))
        (let [body (scalar-body rep)] (buf-bytes w body 0 (alength body))))
      s)))

;; ---------------------------------------------------------------------------
;; the tables and the chunk (FORMAT-V1 §2, §4, §6)
;; ---------------------------------------------------------------------------

(defn- write-symtab! [^Buf w cx]
  (let [syms (:syms cx) n (count syms) start (buf-pos w)]
    (dotimes [_ (inc n)] (buf-off w 0))
    (let [entries (buf-pos w)]
      (dotimes [i n]
        (let [at (+ start (* i (.-width ^Buf w)))]
          ;; patch offset i (relative to entries) at its slot
          (let [saved (buf-pos w)]
            (buf-seek w at)
            (buf-off w (- saved entries))
            (buf-seek w saved)))
        (let [body (scalar-body (nth syms i))] (buf-bytes w body 0 (alength body))))
      (let [saved (buf-pos w)]
        (buf-seek w (+ start (* n (.-width ^Buf w))))
        (buf-off w (- saved entries))
        (buf-seek w saved)))))

(defn- write-shapetab! [^Buf w cx]
  (let [shapes (:shape-list cx) n (count shapes) start (buf-pos w)]
    (dotimes [_ (inc n)] (buf-off w 0))
    (let [entries (buf-pos w)
          patch (fn [i]
                  (let [saved (buf-pos w)]
                    (buf-seek w (+ start (* i (.-width ^Buf w))))
                    (buf-off w (- saved entries))
                    (buf-seek w saved)))]
      (dotimes [i n]
        (patch i)
        (let [{:keys [t ks]} (nth shapes i)]
          (buf-varint w (count ks))
          (buf-varint w (if (nil? t) 0 (inc (long t))))
          (doseq [k ks] (buf-varint w (long (get (:sym cx) k))))))
      (patch n))))

(defn- write-typetab! [^Buf w cx]
  (let [types (:type-list cx)]
    (buf-varint w (count types))
    (doseq [{:keys [key fp fields]} types]
      (let [kb #?(:clj (enc/utf8-bytes key)
                  :cljs (.encode (js/TextEncoder.) key))]
        (buf-varint w (alength kb)) (buf-bytes w kb 0 (alength kb))
        (buf-i64 w (long fp))
        (buf-varint w (count fields))
        (doseq [{:keys [name class]} fields]
          (buf-varint w (long (get (:sym cx) name)))
          (let [[cls arg] class]
            (buf-u8 w (case cls :prim 0 :ref 1 :ser 2))
            (buf-varint w (long (or arg 0)))))))))

(def ^:private CHUNK-TARGET 65535)

(declare header-ctx handle-digest node-hasheq*)

(defn- build-chunk
  "rep -> the chunk's bytes, per FORMAT-V1 §2. Width attempt u16, then
   u32 (the WIDE flag) when the padded total passes the target.
   Every chunk carries the root recipe (R12): flag bit 1 and a
   40-byte slot after the header — [hasheq i32][digest 32 bytes]
   [pad] — hq an explicit hasheq when a caller insists on one;
   normally nil, and the slot's hasheq is latched from the
   finished chunk's own walk (node-hasheq*), NEVER from the
   source object's host hash: a recipe must be a function of
   the chunk's content alone, or a repack of the same value in
   another representation (a twin sister, a generic record)
   latches a different word and byte-identity — and hash
   equality across representations — breaks. The digest is
   computed over the finished chunk the same way. The tables
   are offset-addressed, so a reader that predates recipes
   skips the slot."
  ^bytes [cx rep hq]
  (loop [width 2]
    (let [w (buf 0 width)]
      (dotimes [_ 32] (buf-u8 w 0))
      (dotimes [_ 40] (buf-u8 w 0))
      (let [symtab (buf-pos w)]
        (write-symtab! w cx)
        (let [shapetab (buf-pos w)]
          (write-shapetab! w cx)
          (let [typetab (if (seq (:type-list cx)) (buf-pos w) 0)]
            (when (pos? typetab) (write-typetab! w cx))
            (let [root (write-node! w cx rep)
                  len (buf-pos w)
                  padded (bit-and (+ len 7) (bit-not 7))]
              (if (and (== width 2) (> padded CHUNK-TARGET))
                (recur 4)
                (do (loop [i len] (when (< i padded) (buf-u8 w 0) (recur (inc i))))
                    (buf-seek w 0)
                    (buf-bytes w #?(:clj (byte-array [(unchecked-byte 0x45) (unchecked-byte 0x56)
                                                   (unchecked-byte 0x53) (unchecked-byte 0x31)])
                                 :cljs (js/Uint8Array.of 0x45 0x56 0x53 0x31)) 0 4)
                    (buf-u8 w 1)                       ;; version
                    (buf-u8 w 0)                       ;; kind: packed
                    (buf-u16 w (bit-or (if (== width 4) 1 0)
                                    2
                                    (if (pos? typetab) 4 0)))
                    (buf-u32 w padded)
                    (buf-u32 w root)
                    (buf-u16 w (count (:syms cx)))
                    (buf-u16 w (count (:shape-list cx)))
                    (buf-u32 w symtab)
                    (buf-u32 w shapetab)
                    (buf-u32 w typetab)
                    (let [out #?(:clj (ba-copy-of (buf-raw w) padded)
                                 :cljs (js/Uint8Array. (.subarray (buf-raw w) 0 padded)))
                          hqv (int (or hq
                                       (try (node-hasheq* (header-ctx out false) root)
                                            (catch #?(:clj Throwable :cljs :default) _ nil))
                                       -2147483648))]
                      (doseq [i (range 4)]
                        (aset out (+ 32 i)
                              #?(:clj (unchecked-byte (bit-and (bit-shift-right hqv (* 8 i)) 0xFF))
                                 :cljs (bit-and (bit-shift-right hqv (* 8 i)) 0xFF))))
                      (when-let [dg (try (handle-digest (header-ctx out false) root)
                                         (catch #?(:clj Throwable :cljs :default) _ nil))]
                        (doseq [i (range 32)]
                          (aset out (+ 36 i)
                                #?(:clj (unchecked-byte (nth dg i))
                                   :cljs (nth dg i)))))
                      out))))))))))

(defn- pack-rep
  (^bytes [rep] (build-chunk (scan rep) rep nil))
  (^bytes [rep hq] (build-chunk (scan rep) rep hq)))

(declare open)

(defn pack
  "A plain value as a flat: the handle reading its packed chunk.
   A scalar is never a flat value — it is itself (FORMAT-V1 §2).
   A value a rep converter claims (a registered eve-deftype instance)
   packs as its type."
  [v]
  (if (or (nil? v) (and (not (coll? v))
                        #?@(:clj [(not (record? v))
                                  (not (host-bytes? v))]
                            :cljs [(not (instance? js/Uint8Array v))])
                        (nil? (convert-rep v))))
    v
    (open (pack-rep (to-rep v)))))

(defn pack-all
  "Values packed into chunks of at most 65,535 bytes: a vector of chunk
   byte arrays, each chunk's root the vector of its values. A chunk
   seals when the next value would pass the target; one oversize value
   makes one wide chunk (FORMAT-V1 §2, C1.3). The seal test is exact —
   a candidate prefix is encoded in full and its length measured —
   but the longest fitting prefix is found by binary search over
   prefix lengths, so a chunk costs O(log n) full encodes, not one
   full encode per row against a chunk-sized accumulator. Encoded
   length is not strictly non-decreasing in prefix length (a vector
   of maps switches representation as it grows), so the search can in
   principle stop a row or two short of the longest fitting prefix;
   every emitted chunk is a prefix that was itself measured fitting
   (or the lone oversize row), so the size cap always holds."
  [values]
  (let [rows (vec values)]
    (if (empty? rows)
      [(pack-rep (to-rep []))]
      (let [reps (mapv to-rep rows)
            n (count reps)
            fits? (fn [from k]
                    (<= (alength (pack-rep (subvec reps from (+ from k))))
                        CHUNK-TARGET))]
        (loop [from 0 out []]
          (if (== from n)
            out
            (let [remaining (- n from)
                  k (if (fits? from remaining)
                      remaining
                      ;; largest k in [1, remaining) measured fitting;
                      ;; lo only ever takes a measured-fitting count,
                      ;; or the lone-row floor (the oversize rule)
                      (loop [lo 1 hi remaining]
                        (if (>= lo hi)
                          lo
                          (let [mid (quot (+ lo hi 1) 2)]
                            (if (fits? from mid)
                              (recur mid hi)
                              (recur lo (dec mid)))))))]
              (recur (+ from k)
                     (conj out (pack-rep (subvec reps from (+ from k))))))))))))

;; ---------------------------------------------------------------------------
;; reading: the chunk context and in-place node access (FORMAT-V1 §2, §10)
;; ---------------------------------------------------------------------------

#?(:clj (deftype Ctx [^bytes b ^long root wide?
                      syms shapes types ^clojure.lang.Atom decodes
                      rhq rdigest ^clojure.lang.Atom plans])
   ;; on ClojureScript the context also carries a DataView over b
   ;; for the float and i64 widths
   :cljs (deftype Ctx [b dv root wide? syms shapes types decodes rhq rdigest plans]))

(defn- parse-symtab [^bytes b ^long at ^long nsym wide?]
  (let [w (if wide? 4 2)
        entries (+ at (* w (inc nsym)))]
    (mapv (fn [i] (scalar-at b (+ entries (off-at b (+ at (* w i)) wide?)))) (range nsym))))

(defn- parse-shapetab [^bytes b at nshape wide? syms]
  (let [w (if wide? 4 2)
        entries (+ at (* w (inc nshape)))]
    (mapv (fn [i]
            (let [p (+ entries (off-at b (+ at (* w i)) wide?))
                  [n p] (rvarint b p)
                  [t p] (rvarint b p)]
              (loop [j 0 p p ks []]
                (if (== j n)
                  {:t (when (pos? t) (dec t)) :ks ks}
                  (let [[c p] (rvarint b p)] (recur (inc j) p (conj ks (nth syms c))))))))
          (range nshape))))

(defn- parse-typetab [^bytes b ^long at]
  (if (zero? at)
    []
    (let [[nt p] (rvarint b at)]
      (loop [i 0 p p out []]
        (if (== i nt)
          out
          (let [[kl p] (rvarint b p)
                tkey #?(:cljs (.decode (js/TextDecoder.) (.subarray b p (+ p kl)))
                        :default (enc/utf8-string b p kl)) p (+ p kl)
                fp #?(:clj (ri64 b p) :cljs (ri64 (dv-of b) p)) p (+ p 8)
                [nf p] (rvarint b p)
                [fields p] (loop [j 0 p p fs []]
                             (if (== j nf)
                               [fs p]
                               (let [[_code p] (rvarint b p)
                                     cls (ru8 b p) p (inc p)
                                     [_arg p] (rvarint b p)]
                                 (recur (inc j) p (conj fs {:class (case (int cls) 0 :prim 1 :ref :ser)})))))]
            (recur (inc i) p (conj out {:key tkey :fp fp :fields fields}))))))))

(defn- header-ctx
  "The Ctx for chunk bytes bs. checked? enforces the §10 header door:
   magic, version, length = the bytes given, table offsets in range."
  [^bytes bs checked?]
  (let [n (alength (or bs (byte-array 0)))]
    (when (< n 32) (throw (ex-info "flat chunk: shorter than a header" {:type ::short})))
    (when-not (and (== 0x45 (ru8 bs 0)) (== 0x56 (ru8 bs 1)) (== 0x53 (ru8 bs 2)) (== 0x31 (ru8 bs 3)))
      (throw (ex-info "flat chunk: bad magic" {:type ::bad-magic})))
    (let [version (ru8 bs 4) kind (ru8 bs 5) flags (ru16 bs 6)
          length (ru32 bs 8) root (ru32 bs 12)
          nsym (ru16 bs 16) nshape (ru16 bs 18)
          symtab (ru32 bs 20) shapetab (ru32 bs 24) typetab (ru32 bs 28)
          wide? (pos? (bit-and flags 1))]
      (when (> version 1) (throw (ex-info "flat chunk: version above this reader's" {:type ::bad-version :version version})))
      (when-not (== kind 0) (throw (ex-info "flat chunk: not a packed chunk" {:type ::bad-kind :kind kind})))
      (when (pos? (bit-and flags 0xFF00))
        (throw (ex-info "flat chunk: a required feature this reader lacks" {:type ::required-feature :flags flags})))
      (when checked?
        (when-not (== length n)
          (throw (ex-info "flat chunk: header length is not the bytes given" {:type ::bad-length :length length :given n})))
        ;; §10: table offsets are range-checked only — they are NOT
        ;; aligned (§2–§5 lay the tables out contiguously). An
        ;; alignment demand here refuses the writer's own chunks;
        ;; eve.flat.check's door range-checks only. (F3FIX claim 2,
        ;; reconciled from the release lineage; this tree predated it.)
        (doseq [[nm off] [["symtab" symtab] ["shapetab" shapetab] ["typetab" typetab] ["root" root]]]
          (when (and (pos? off) (>= off length))
            (throw (ex-info "flat chunk: a table offset out of range" {:type ::bad-offset :table nm :offset off})))))
      (let [syms (parse-symtab bs symtab nsym wide?)
            shapes (parse-shapetab bs shapetab nshape wide? syms)
            types (parse-typetab bs typetab)
            ;; the root recipe (R12): flag bit 1, a 40-byte slot
            ;; at offset 32 — [hasheq i32][digest 32 bytes][pad].
            ;; The tables are offset-addressed, so a reader that
            ;; predates recipes skips the slot without knowing.
            recipe? (pos? (bit-and flags 2))
            rhq (when recipe?
                  (let [u (ru32 bs 32)]
                    (when (not (== u 2147483648))
                      (int (if (>= u 2147483648) (- u 4294967296) u)))))
            rdigest (when recipe?
                      (let [dg (mapv (fn [i] (ru8 bs (+ 36 i))) (range 32))]
                        (when (some pos? dg) dg)))]
        #?(:clj (Ctx. bs root wide? syms shapes types (atom 0) rhq rdigest (atom {}))
           :cljs (->Ctx bs (dv-of bs) root wide? syms shapes types (atom 0) rhq rdigest (atom {})))))))

;; --- columns, parsed -----------------------------------------------

(defn- parse-column
  "The column at p holding n values: {:kind :n :valid off|nil :data off
   :end off} plus kind extras (:base/:width, :values-col/:ends/:runs,
   :batch-off for struct)."
  [^bytes b ^long p ^long n wide?]
  (let [raw (ru8 b p) nils? (>= raw 128) kind (bit-and raw 0x7F)
        q (inc p)
        valid (when nils? q)
        q (if nils? (+ q (quot (+ n 7) 8)) q)]
    (case (int kind)
      16 {:kind 16 :n n :valid valid :data q :end (+ q (quot (+ n 7) 8))}
      6 (let [d (bit-and (+ q 3) (bit-not 3))] {:kind 6 :n n :valid valid :data d :end (+ d (* 4 n))})
      10 (let [d (bit-and (+ q 7) (bit-not 7))] {:kind 10 :n n :valid valid :data d :end (+ d (* 8 n))})
      8 (let [d (bit-and (+ q 3) (bit-not 3))] {:kind 8 :n n :valid valid :data d :end (+ d (* 4 n))})
      9 (let [d (bit-and (+ q 7) (bit-not 7))] {:kind 9 :n n :valid valid :data d :end (+ d (* 8 n))})
      17 {:kind 17 :n n :valid valid :data q :end (+ q n)}
      18 {:kind 18 :n n :valid valid :data q :end (+ q (* 2 n))}
      19 (let [d (bit-and (+ q 3) (bit-not 3))
               total (ru32 b (+ d (* 4 n)))]
           {:kind 19 :n n :valid valid :data d :end (+ d (* 4 (inc n)) total)})
      20 {:kind 20 :n n :valid valid :data q :end (+ q (* (if wide? 4 2) n))}
      21 {:kind 21 :n n :valid valid :batch-off (off-at b q wide?) :end (+ q (if wide? 4 2))}
      22 (let [base (ri64 b q) width (ru8 b (+ q 8))
               d (bit-and (+ q 9 (dec width)) (bit-not (dec width)))]
           {:kind 22 :n n :valid valid :base base :width width :data d :end (+ d (* width n))})
      23 (let [[runs q2] (rvarint b q)
               vc (parse-column b q2 runs wide?)
               ends (:end vc)]
           {:kind 23 :n n :valid valid :runs runs :values-col vc :ends ends
            :end (+ ends (* 4 runs))})
      (throw (ex-info "flat chunk: unknown column kind" {:type ::bad-column :kind kind})))))

(declare read-value row-handle)

#?(:clj (do
(defprotocol IAttachMeta
  "Attach metadata without routing through clojure.lang.IObj: the
   map/set proxy classes do not satisfy IObj in every classloader
   world a source-loaded namespace runs in (measured 2026-11-12:
   (instance? IObj flat-map) is false under clojure.main source
   loading, so clojure.core/with-meta silently drops map metadata)."
  (-attach-meta [h m])
  (-hmeta [h]))
))

#?(:cljs (do
(def ^:private I64-SAFE (js/BigInt "9007199254740991"))
(def ^:private I64-SAFE-NEG (js/BigInt "-9007199254740991"))
(def ^:private utf8-decoder (js/TextDecoder. "utf-8"))
(def ^:private utf8-encoder (js/TextEncoder.))
(defn- i64->host
  "A BigInt cell as a host value: a JS number while exactly
   representable, the BigInt itself past that (X1.3)."
  [v]
  (if (and (bi<= I64-SAFE-NEG v) (bi<= v I64-SAFE)) (js/Number v) v))
))

(defn- col-at
  "Row i of a parsed column: a scalar, or a handle for kinds 20/21."
  [^Ctx ctx col ^long i]
  (let [^bytes b (.-b ctx)]
    (if (and (:valid col) (zero? (bit-and (ru8 b (+ (long (:valid col)) (quot i 8)))
                                           (bit-shift-left 1 (rem i 8)))))
      nil
      (case (int (:kind col))
        16 (not (zero? (bit-and (ru8 b (+ (long (:data col)) (quot i 8)))
                                (bit-shift-left 1 (rem i 8)))))
        6 (ri32 b (+ (long (:data col)) (* 4 i)))
        10 #?(:clj (ri64 b (+ (long (:data col)) (* 8 i)))
               :cljs (i64->host (ri64 b (+ (long (:data col)) (* 8 i)))))
        8 #?(:jank (enc/int-bits->float (unchecked-int (ru32 b (+ (long (:data col)) (* 4 i)))))
               :clj (Float/intBitsToFloat (unchecked-int (ru32 b (+ (long (:data col)) (* 4 i)))))
               :cljs (rf32 (dv-of b) (+ (long (:data col)) (* 4 i))))
        9 #?(:clj (rf64 b (+ (long (:data col)) (* 8 i)))
               :cljs (rf64 (dv-of b) (+ (long (:data col)) (* 8 i))))
        17 (nth (.-syms ctx) (ru8 b (+ (long (:data col)) i)))
        18 (nth (.-syms ctx) (ru16 b (+ (long (:data col)) (* 2 i))))
        19 (let [d (long (:data col)) o (ru32 b (+ d (* 4 i))) e (ru32 b (+ d (* 4 (inc i))))]
             #?(:cljs (.decode utf8-decoder
                               (.subarray b (+ d (* 4 (inc (long (:n col)))) o)
                                          (+ d (* 4 (inc (long (:n col)))) e)))
                :default (enc/utf8-string b (+ d (* 4 (inc (long (:n col)))) o) (- e o))))
        20 (read-value ctx (off-at b (+ (long (:data col)) (* (if (.-wide? ctx) 4 2) i)) (.-wide? ctx)))
        21 (row-handle ctx (long (:batch-off col)) i)
        22 (let [d (long (:data col)) width (long (:width col))]
             #?(:clj (+ (long (:base col))
                        (case (int width)
                          1 (ru8 b (+ d i))
                          2 (ru16 b (+ d (* 2 i)))
                          4 (ru32 b (+ d (* 4 i)))))
                :cljs (i64->host (bi+ (:base col)
                                      (case (int width)
                                        1 (ru8 b (+ d i))
                                        2 (ru16 b (+ d (* 2 i)))
                                        4 (ru32 b (+ d (* 4 i))))))))
        23 (let [ends (long (:ends col)) runs (long (:runs col))
                 ;; binary search: the first end > i
                 r (loop [lo 0 hi (dec runs)]
                     (if (== lo hi) lo
                         (let [mid (quot (+ lo hi) 2)]
                           (if (> (ru32 b (+ ends (* 4 mid))) i)
                             (recur lo mid)
                             (recur (inc mid) hi)))))]
             (col-at ctx (:values-col col) r))
        (throw (ex-info "flat chunk: unknown column kind" {:kind (:kind col)}))))))

;; --- node parts ------------------------------------------------------

(defn- tag-at ^long [^Ctx ctx ^long off] (ru8 (.-b ctx) off))
(defn- width-of ^long [^Ctx ctx] (if (.-wide? ctx) 4 2))

(defn- seq-parts
  "VEC (0x22) / LIST (0x25): [n varint][offsets]. [n offsets-pos]"
  [^Ctx ctx ^long off]
  (let [[n p] (rvarint (.-b ctx) (inc off))] [n p]))

(defn- col-parts
  "COL (0x23): [n varint][column]. The parsed column."
  [^Ctx ctx ^long off]
  (let [^bytes b (.-b ctx) [n p] (rvarint b (inc off))]
    (parse-column b p n (.-wide? ctx))))

(defn- map-parts
  "MAP (0x21): [shape varint][offsets]. [shape-index offsets-pos]"
  [^Ctx ctx ^long off]
  (let [[s p] (rvarint (.-b ctx) (inc off))] [s p]))

(defn- kmap-parts
  "KMAP (0x27): [n varint][keys offset][values offset]."
  [^Ctx ctx ^long off]
  (let [^bytes b (.-b ctx) [n p] (rvarint b (inc off)) w (width-of ctx)]
    [n (off-at b p (.-wide? ctx)) (off-at b (+ p w) (.-wide? ctx))]))

(defn- set-parts
  "SET (0x24): [n varint][keys offset]."
  [^Ctx ctx ^long off]
  (let [^bytes b (.-b ctx) [n p] (rvarint b (inc off))]
    [n (off-at b p (.-wide? ctx))]))

(declare batch-parts*)

(defn- batch-parts
  "BATCH (0x26): [shape varint][n varint][column offsets].
   Memoized in the Ctx's plans (the field plan, R12): a
   batch's parts and its shape's column layout are parsed
   once per chunk, not once per row."
  [^Ctx ctx ^long off]
  (or (get @(.-plans ctx) off)
      (let [p (batch-parts* ctx off)]
        (swap! (.-plans ctx) assoc off p)
        p)))

(defn- batch-parts*
  [^Ctx ctx ^long off]
  (let [^bytes b (.-b ctx) [s p] (rvarint b (inc off)) [n p] (rvarint b p)]
    {:shape s :n n :cols-pos p
     :cols (delay (let [sh (nth (.-shapes ctx) s)]
                    (mapv (fn [c]
                            (parse-column b (off-at b (+ p (* (width-of ctx) c)) (.-wide? ctx)) n (.-wide? ctx)))
                          (range (count (:ks sh))))))}))

(defn- elem-at
  "Element i of the VEC/COL/LIST node at off: a scalar or a handle."
  [^Ctx ctx ^long off ^long i]
  (let [t (tag-at ctx off)]
    (cond
      (== t 0x23) (col-at ctx (col-parts ctx off) i)
      (or (== t 0x22) (== t 0x25))
      (let [[_ p] (seq-parts ctx off)]
        (read-value ctx (off-at (.-b ctx) (+ p (* (width-of ctx) i)) (.-wide? ctx))))
      :else (throw (ex-info "flat chunk: not a sequential node" {:tag t :offset off})))))

(defn- elem-count ^long [^Ctx ctx ^long off]
  (let [t (tag-at ctx off)]
    (cond
      (== t 0x23) (long (:n (col-parts ctx off)))
      (or (== t 0x22) (== t 0x25)) (long (first (seq-parts ctx off)))
      (== t 0x26) (long (:n (batch-parts ctx off)))
      :else (throw (ex-info "flat chunk: not a sequential node" {:tag t :offset off})))))

(defn- seq-of-node
  "A lazy seq of read-value over the sequential node at off, or nil
   when the node is empty. The outer seq matters on ClojureScript:
   cljs.core/seq returns an ISeqable's -seq verbatim, so a raw
   (map ...) — an empty LazySeq object, not nil — would walk one
   phantom nil through map/reduce. (On the JVM, LazySeq.seq()
   normalizes this itself.)"
  [^Ctx ctx ^long off]
  (let [n (elem-count ctx off)]
    (seq (map (fn [i] (elem-at ctx off i)) (range n)))))

;; --- equality and hash over nodes (FORMAT-V1 §8) ----------------------

(declare flat-emit! sym-entry-bytes emit-flat-value! emit-framed! emit-i32le sha-vec handle-digest node-equiv-walk digest-of handle-ctx handle-off eve-digest)

(defn- rep-hasheq ^long [x]
  ;; clojure.core/hash IS hasheq over Eve values (and Murmur3's
  ;; hashLong over longs) on every host; the bare `hasheq` var is
  ;; not resolvable under bb's core.
  (hash x))

(declare node-hasheq*)

(defn- node-hasheq
  "eve.platform's fold, computed over the node at off without
   materializing the value: hash-ordered for sequentials,
   hash-unordered of [k v] entries for maps, hash-unordered for
   sets — as a slab value's would be. (clojure.lang.Murmur3's own
   folds compute the same values, but the class is not resolvable
   on every :clj host — bb's SCI has no Murmur3 — so the fold goes
   through eve.platform, whose eve.core folds every host has.)"
  ^long [^Ctx ctx ^long off]
  (if (and (== off (.-root ctx)) (some? (.-rhq ctx)))
    ;; the root recipe (R12): the hasheq latched at pack time
    (long (.-rhq ctx))
    (node-hasheq* ctx off)))

(defn- node-hasheq*
  ^long [^Ctx ctx ^long off]
  (let [t (tag-at ctx off)]
    (cond
      (or (== t 0x22) (== t 0x25) (== t 0x23))
      (platform/hash-ordered (seq-of-node ctx off))
      (== t 0x26)
      (platform/hash-ordered (map (fn [i] (row-handle ctx off i)) (range (long (:n (batch-parts ctx off))))))
      (== t 0x21)
      (let [[s p] (map-parts ctx off) sh (nth (.-shapes ctx) s) ks (:ks sh) w (width-of ctx)]
        (platform/hash-unordered
         (map (fn [i] [(nth ks i)
                       (read-value ctx (off-at (.-b ctx) (+ p (* w i)) (.-wide? ctx)))])
              (range (count ks)))))
      (== t 0x27)
      (let [[n ko vo] (kmap-parts ctx off)]
        (platform/hash-unordered
         (map (fn [i] [(elem-at ctx ko i) (elem-at ctx vo i)]) (range n))))
      (== t 0x24)
      (let [[n ko] (set-parts ctx off)]
        (platform/hash-unordered (map (fn [i] (elem-at ctx ko i)) (range n))))
      (== t 0x29)
      (let [w (width-of ctx) vo (off-at (.-b ctx) (+ off 1) (.-wide? ctx))]
        (node-hasheq ctx vo))
      :else (rep-hasheq (read-value ctx off)))))

(defn- entries-of-node
  "[[key value] ...] of the map node at off (MAP, KMAP, or a row's map)."
  [^Ctx ctx ^long off]
  (let [t (tag-at ctx off)]
    (cond
      (== t 0x21)
      (let [[s p] (map-parts ctx off) sh (nth (.-shapes ctx) s) w (width-of ctx)]
        (mapv (fn [i] [(nth (:ks sh) i)
                      (read-value ctx (off-at (.-b ctx) (+ p (* w i)) (.-wide? ctx)))])
              (range (count (:ks sh)))))
      (== t 0x27)
      (let [[n ko vo] (kmap-parts ctx off)]
        (mapv (fn [i] [(elem-at ctx ko i) (elem-at ctx vo i)]) (range n)))
      :else (throw (ex-info "flat chunk: not a map node" {:tag t :offset off})))))

(defn- key-equiv
  "Key comparison for map lookups: clojure.core/=, which is
   Util/equiv on the JVM and equiv over the value model on every
   other host."
  [a b]
  (= a b))

(defn- lookup-node
  "The value for k in the map node at off, or nf. Keys are compared by
   equiv against the decoded key (shapes are small; a KMAP's key column
   is walked — the documented weak case, FORMAT-V1 §12)."
  [^Ctx ctx ^long off k nf]
  (let [t (tag-at ctx off)]
    (cond
      (== t 0x21)
      (let [[s p] (map-parts ctx off) sh (nth (.-shapes ctx) s) ks (:ks sh)
            i (loop [i 0] (cond (== i (count ks)) -1
                                (key-equiv k (nth ks i)) i
                                :else (recur (inc i))))]
        (if (neg? i) nf (read-value ctx (off-at (.-b ctx) (+ p (* (width-of ctx) i)) (.-wide? ctx)))))
      (== t 0x27)
      (let [[n ko _] (kmap-parts ctx off)]
        (loop [i 0]
          (cond (== i n) nf
                (key-equiv k (elem-at ctx ko i)) (elem-at ctx (nth (kmap-parts ctx off) 2) i)
                :else (recur (inc i)))))
      :else nf)))

(declare node-equiv)

(defn- equiv-any
  "equiv between two read values (either may be a handle or plain):
   digests first per the format's equality section, scalar leaves by
   their Eve bytes (so the float edges follow the digest, not host
   number equiv), else a walk."
  [a b]
  (cond
    (satisfies? IFlatHandle a) (node-equiv (handle-ctx a) (handle-off a) b)
    (satisfies? IFlatHandle b) (node-equiv (handle-ctx b) (handle-off b) a)
    (and (not (coll? a)) (not (coll? b))
         (not (host-bytes? a)) (not (host-bytes? b)))
    (let [ba (try (flat-bytes-of-plain a) (catch #?(:clj Throwable :cljs :default) _ nil))
          bb (try (flat-bytes-of-plain b) (catch #?(:clj Throwable :cljs :default) _ nil))]
      (if (and ba bb) (enc/bytes= ba bb) (= a b)))
    (host-bytes? a)
    (and (host-bytes? b) (enc/bytes= a b))
    :else (= a b)))

(defn- node-equiv
  "equiv between the node at off and any other value: digest first
   when both sides have one (a plain value's digest is Eve's own
   digest of it), else an element walk in the other side's own terms."
  [^Ctx ctx ^long off other]
  (cond
    (nil? other) false
    :else
    (let [da (handle-digest ctx off)
          db (if (satisfies? IFlatHandle other) (digest-of other) (eve-digest other))]
      (if (and da db)
        (= da db)
        (node-equiv-walk ctx off other)))))

(defn- node-equiv-walk [^Ctx ctx ^long off other]
  (let [t (tag-at ctx off)]
    (cond
      (or (== t 0x22) (== t 0x25) (== t 0x23) (== t 0x26))
      (and (sequential? other) (not (map? other)) (not (set? other))
           (== (elem-count ctx off) (count other))
           (loop [i 0 xs (seq other)]
             (cond (nil? xs) true
                   (equiv-any (if (== t 0x26) (row-handle ctx off i) (elem-at ctx off i)) (first xs))
                   (recur (inc i) (next xs))
                   :else false)))
      (or (== t 0x21) (== t 0x27))
      (and (map? other)
           (== (count (entries-of-node ctx off)) (count other))
           (every? (fn [[k v]] (and (contains? other k) (equiv-any v (get other k))))
                   (entries-of-node ctx off)))
      (== t 0x24)
      (and (set? other)
           (let [[n ko] (set-parts ctx off)]
             (and (== n (count other))
                  (loop [i 0] (cond (== i n) true
                                    (some (fn [e] (equiv-any (elem-at ctx ko i) e)) other) (recur (inc i))
                                    :else false)))))
      (== t 0x29)
      (node-equiv ctx (off-at (.-b ctx) (+ off 1) (.-wide? ctx)) other)
      :else (= (read-value ctx off) other))))

;; --- the content digest: SHA-256 over Eve's flat bytes (FORMAT-V1 §8),
;; --- re-emitted from the packed nodes without building host collections


;; The emit/digest machinery — ONE implementation for every host
;; (trunk merge, Nov 14 2026): the walk runs over the chunk's own
;; Buf, whose buf-* surface every host realizes, so the emitted
;; bytes are the raw buffer's written prefix everywhere. It exists
;; on ClojureScript too: this is what gives the CLJS handles their
;; content digest, and with it the digest-first equality the JVM
;; handles always had. (Before the merge this walk existed twice —
;; a ByteArrayOutputStream copy for the JVM and this Buf copy for
;; jank — and not at all on CLJS.)

(defn- bytes-range
  "bs[start..end) as a fresh host byte array."
  [bs start end]
  #?(:cljs (.slice bs start end) :default (enc/copy-of-range bs start end)))

(defn- buf-bytes-out
  "A Buf accumulator's written prefix as a fresh host byte array."
  [w]
  (bytes-range (buf-raw w) 0 (buf-pos w)))

(defn- emit-magic! [out]
  #?(:cljs (do (buf-u8 out MAGIC-0) (buf-u8 out MAGIC-1))
     :default (buf-bytes out MAGIC 0 2)))

(defn flat-emit!
  "Write the flat (eve.codec) bytes of the node at off into out."
  [ctx off out]
  (let [b (.-b ctx) t (tag-at ctx off)]
    (cond
      (== t 0x00) nil
      (== t 0x20) (let [[c _] (rvarint b (inc off)) eb (sym-entry-bytes ctx c)]
                    (emit-magic! out) (buf-bytes out eb 0 (byte-len eb)))
      (or (== t 0x21) (== t 0x27))
      (let [es (entries-of-node ctx off)]
        (emit-magic! out) (buf-u8 out 0xED) (emit-i32le out (count es))
        (doseq [[k v] es] (emit-framed! out k) (emit-framed! out v)))
      (or (== t 0x22) (== t 0x25) (== t 0x23))
      (do (emit-magic! out) (buf-u8 out 0xEF) (emit-i32le out (elem-count ctx off))
          (doseq [x (seq-of-node ctx off)] (emit-framed! out x)))
      (== t 0x26)
      (let [bp (batch-parts ctx off) sh (nth (.-shapes ctx) (:shape bp)) cols @(:cols bp)]
        (emit-magic! out) (buf-u8 out 0xEF) (emit-i32le out (:n bp))
        (doseq [i (range (:n bp))]
          (let [tmp (buf 0 256)]
            (emit-magic! tmp) (buf-u8 tmp 0xED) (emit-i32le tmp (count (:ks sh)))
            (doseq [c (range (count (:ks sh)))]
              (emit-framed! tmp (nth (:ks sh) c))
              (emit-framed! tmp (col-at ctx (nth cols c) i)))
            (let [bs (buf-bytes-out tmp)]
              (emit-i32le out (byte-len bs)) (buf-bytes out bs 0 (byte-len bs))))))
      (== t 0x24)
      (let [[n ko] (set-parts ctx off)
            parts (mapv (fn [i] (let [tmp (buf 0 256)]
                                  (emit-flat-value! tmp (elem-at ctx ko i))
                                  (buf-bytes-out tmp)))
                        (range n))
            parts (sort d/compare-bytes parts)]
        (emit-magic! out) (buf-u8 out 0xEE) (emit-i32le out n)
        (doseq [p parts] (emit-i32le out (byte-len p)) (buf-bytes out p 0 (byte-len p))))
      (== t 0x29) (flat-emit! ctx (off-at b (+ off 1) (.-wide? ctx)) out)
      (== t 0x2A) (let [[_ p] (rvarint b (+ off 2))]
                    (flat-emit! ctx (off-at b p (.-wide? ctx)) out))
      :else (let [n (scalar-len b off)]
              (emit-magic! out) (buf-bytes out b off n)))))

(defn- handle-digest
  "The content digest of the node at off, or nil when any leaf has none
   (a value Eve cannot digest: the walk decides equality instead)."
  [ctx off]
  (or (when (and (== off (.-root ctx)) (some? (.-rdigest ctx)))
        ;; the root recipe (R12): the digest latched at pack time
        (.-rdigest ctx))
      (try (let [out (buf 0 256)]
             (flat-emit! ctx off out)
             (sha-vec (buf-bytes-out out)))
           (catch #?(:clj Throwable :cljs :default) _ nil))))

;; --- read-value --------------------------------------------------------

(defn- sha-vec
  "SHA-256 of bs as a vector of unsigned byte ints — eve.digest's own
   pipeline (eve.crypto takes and returns byte vectors)."
  [bs]
  (mapv (fn [b] (bit-and b 0xFF))
        (crypto/sha256 #?(:cljs (mapv (fn [i] (aget bs i)) (range (.-length bs)))
                          :default (mapv (fn [b] (bit-and b 0xFF)) bs)))))

(defn eve-digest
  "Eve's content digest of a plain value, or nil when it has none."
  [v]
  (try (sha-vec (flat-bytes-of-plain v)) (catch #?(:clj Throwable :cljs :default) _ nil)))

(defn- emit-i32le [out v]
  (buf-u8 out (bit-and v 0xFF)) (buf-u8 out (bit-and (bit-shift-right v 8) 0xFF))
  (buf-u8 out (bit-and (bit-shift-right v 16) 0xFF)) (buf-u8 out (bit-and (bit-shift-right v 24) 0xFF)))

(declare emit-flat-any!)

(defn- emit-flat-value!
  [out x]
  (emit-flat-any! out x))

(defn- emit-framed!
  [out x]
  (let [tmp (buf 0 256)]
    (emit-flat-value! tmp x)
    (let [bs (buf-bytes-out tmp)]
      (emit-i32le out (byte-len bs)) (buf-bytes out bs 0 (byte-len bs)))))

(defn- sym-entry-bytes
  "The stored scalar bytes of symbol code c (no magic)."
  [ctx c]
  (let [b (.-b ctx) symtab (ru32 b 20) nsym (ru16 b 16) w (width-of ctx)
        entries (+ symtab (* w (inc nsym)))
        start (+ entries (off-at b (+ symtab (* w c)) (.-wide? ctx)))
        end (+ entries (off-at b (+ symtab (* w (inc c))) (.-wide? ctx)))]
    (bytes-range b start end)))

(def ^:private type-registry
  "Type key + fingerprint pairs this reader has a sister for (§6), each
   mapped to its sister factory — (fn [field-source] -> sister), the
   generated Type__sister (eve.flat.source/IFieldSource in,
   eve.flat.source/ISister out) — or nil for a type registered
   without one. Anything else typed reads as a generic record."
  (atom {}))

(defn register-type!
  "Register a type (its \"ns/Type\" key and layout fingerprint) as one
   this reader has: its instances then read as records, not generic
   records. The 3-arity also registers the type's generated sister
   factory: its instances and batch rows then read as sisters.
   Answers the [key fingerprint] pair."
  ([tkey fp] (register-type! tkey fp nil))
  ([tkey fp factory]
   (swap! type-registry assoc [tkey fp] factory)
   [tkey fp]))

(defn- sister-factory
  "The sister factory registered for [tkey fp], or nil."
  [tkey fp]
  (get @type-registry [tkey fp]))

(declare ->FlatVec ->FlatColVec ->FlatList ->FlatSet ->FlatMap
         ->FlatBatch ->FlatRow ->FlatRecord ->FlatTagged
         handle-ctx handle-off
         lookup-node entries-of-node row-lookup row-entries)

;; --- the field sources a generated sister reads through (lane H5) ----

#?(:clj (do
(deftype RecordSource [^Ctx ctx ^long off]
  source/IFieldSource
  (-field [_ k] (lookup-node ctx off k nil))
  (-field-map [_] (into (array-map) (entries-of-node ctx off)))
  (-source-bytes [_] (.-b ctx)))

(deftype RowSource [^Ctx ctx ^long off ^long row]
  source/IFieldSource
  (-field [_ k] (row-lookup ctx off row k nil))
  (-field-map [_] (into (array-map) (row-entries ctx off row)))
  (-source-bytes [_] (.-b ctx)))
))

(declare materialize)

(defn- plain-tag?
  "A node tag the whole-value decode walk (materialize) decodes:
   the collection tags, META and the pointer tag."
  [^long t]
  (or (<= 0x21 t 0x27) (== t 0x29) (== t 0x2A)))

(defn read-value
  "The value of the node at off: a plain scalar, or a handle reading in
   place. A META node attaches its metadata to the inner handle.
   On glojure there are no flat handles (the ->Flat* factories throw
   there by design), so a collection node reads as its plain value
   through materialize — the one whole-value decode walk, on every
   host. Scalars read as themselves on every host."
  [^Ctx ctx ^long off]
  (let [^bytes b (.-b ctx) t (tag-at ctx off)]
    (cond
      #?@(:glj [(plain-tag? t) (materialize ctx off)]
          :default [])
      (== t 0x20) (let [[c _] (rvarint b (inc off))] (nth (.-syms ctx) c))
      (== t 0x21)
      (let [[s _] (map-parts ctx off) sh (nth (.-shapes ctx) s)]
        (if-let [ti (:t sh)]
          (let [ty (nth (.-types ctx) ti)]
            #?(:clj (if-let [f (sister-factory (:key ty) (:fp ty))]
                      (f (->RecordSource ctx off))
                      (if (contains? @type-registry [(:key ty) (:fp ty)])
                        (->FlatRecord ctx off nil nil nil (:key ty) (:fp ty))
                        (->FlatTagged ctx off nil nil nil (:key ty) (:fp ty))))
               :cljs (if (contains? @type-registry [(:key ty) (:fp ty)])
                       (->FlatRecord ctx off nil nil nil (:key ty) (:fp ty))
                       (->FlatTagged ctx off nil nil nil (:key ty) (:fp ty)))))
          (->FlatMap ctx off nil nil nil)))
      (== t 0x22) (->FlatVec ctx off nil nil nil)
      (== t 0x23) (->FlatColVec ctx off nil nil nil)
      (== t 0x24) (->FlatSet ctx off nil nil nil)
      (== t 0x25) (->FlatList ctx off nil nil nil)
      (== t 0x26) (->FlatBatch ctx off nil nil nil)
      (== t 0x27) (->FlatMap ctx off nil nil nil)
      (== t 0x29)
      (let [w (width-of ctx)
            vo (off-at b (+ off 1) (.-wide? ctx))
            mo (off-at b (+ off 1 w) (.-wide? ctx))
            inner (read-value ctx vo)]
        #?(:clj (if (satisfies? IAttachMeta inner)
                  (-attach-meta inner (read-value ctx mo))
                  inner)
           :cljs (if (instance? clojure.lang.IObj inner)
                   (with-meta inner (read-value ctx mo))
                   inner)))
      (== t 0x2A)
      (let [[c p] (rvarint b (+ off 2))
            vo (off-at b p (.-wide? ctx))]
        (->FlatTagged ctx vo nil nil nil (str (nth (.-syms ctx) c)) -1))
      (== t 0x2C)
      (throw (ex-info "flat chunk: a cross-chunk reference in a lone chunk (the directory is C3's)"
                      {:type ::cross-chunk-ref :offset off}))
      :else (scalar-at b off))))

(defn row-handle
  "Row i of the BATCH node at off, as a map handle — or as the row
   type's generated sister, when a factory is registered for the
   batch's type (lane H5, :clj; no sister factories register on
   ClojureScript in v1)."
  [^Ctx ctx ^long off ^long i]
  #?(:clj (let [bp (batch-parts ctx off) sh (nth (.-shapes ctx) (:shape bp))]
            (if-let [ti (:t sh)]
              (let [ty (nth (.-types ctx) ti)]
                (if-let [f (sister-factory (:key ty) (:fp ty))]
                  (f (->RowSource ctx off i))
                  (->FlatRow ctx off i nil nil nil)))
              (->FlatRow ctx off i nil nil nil)))
     :cljs (->FlatRow ctx off i nil nil nil)))

;; --- handle plumbing ----------------------------------------------------

(defprotocol IHandlePos (-hctx [h]) (-hoff [h]))
(defn handle-ctx [h] (-hctx h))
(defn handle-off [h] (-hoff h))

(defprotocol IFlatDigest (-digest [h]))
(defn digest-of [h] (-digest h))

(defprotocol IRecordInfo (-tkey [h]) (-fp [h]))

(defprotocol IRowHandle (-row-index [h]))

(defprotocol IGenericRecord)

#?(:clj (do
(defprotocol IMapSource
  (-entries [h] "[[key value] ...] with values as scalars or handles")
  (-lookup [h k nf])
  (-mcount [h])
  (-assoc-entry [h k v])
  (-dissoc-entry [h k]))
))

(defn rep-of
  "A read value (scalar or handle) as a rep."
  [x]
  (if (satisfies? IFlatHandle x) (-rep x) (to-rep x)))

;; emit-flat-any! and the rep helpers — one implementation for every
;; host (trunk merge, Nov 14 2026; before, a JVM copy and a jank copy
;; differed only in the byte sink, and ClojureScript had neither).
;; The map-shaped emission dispatches on the host's map-source
;; surface: IMapSource on the JVM; on ClojureScript a batch row
;; (IRowHandle) emits as its column entries, and a plain map-node
;; handle emits through flat-emit! directly, as it does on the JVM
;; through the IFlatHandle arm below.

(defn emit-flat-any!
  "The flat bytes of any read value x into out (see emit-flat-value!)."
  [out x]
  (cond
    (nil? x) nil
    ;; a map handle (a batch row included) emits as its entries — the
    ;; same bytes its node emits, since entries come in canonical order
    #?@(:clj [(satisfies? IMapSource x)
              (let [es (-entries x)]
                (emit-magic! out) (buf-u8 out 0xED) (emit-i32le out (count es))
                (doseq [[k v] es] (emit-framed! out k) (emit-framed! out v)))]
        :cljs [(satisfies? IRowHandle x)
               (let [es (row-entries (handle-ctx x) (handle-off x) (-row-index x))]
                 (emit-magic! out) (buf-u8 out 0xED) (emit-i32le out (count es))
                 (doseq [[k v] es] (emit-framed! out k) (emit-framed! out v)))])
    (satisfies? IFlatHandle x) (flat-emit! (handle-ctx x) (handle-off x) out)
    :else (let [bs (flat-bytes-of-plain x)] (buf-bytes out bs 0 (byte-len bs)))))

(defn- row-digest-of [h]
  (try (let [out (buf 0 256)]
         (emit-flat-any! out h)
         (sha-vec (buf-bytes-out out)))
       (catch #?(:clj Throwable :cljs :default) _ nil)))

(defn- vec-rep-of [ctx off]
  (mapv (fn [i] (rep-of (elem-at ctx off i))) (range (elem-count ctx off))))

(defn- list-rep-of [ctx off]
  (apply list (map (fn [i] (rep-of (elem-at ctx off i))) (range (elem-count ctx off)))))

(defn- batch-rep-of [ctx off]
  (mapv (fn [i] (rep-of (row-handle ctx off i))) (range (elem-count ctx off))))

(defn- batch-seq-of [ctx off]
  (map (fn [i] (row-handle ctx off i)) (range (elem-count ctx off))))

(defn- entries-rep-of
  "The rep of a map-shaped value from its [[k v] ...] entries."
  [entries]
  (into {} (map (fn [[k v]] [(rep-of k) (rep-of v)])) entries))

(defn- record-entries-rep
  "The rep of a typed value: a TypedVal over its entries' reps."
  [tkey fp entries]
  (TypedVal. tkey fp
             (reduce (fn [m [k v]] (assoc m k (rep-of v))) (array-map) entries)))

(defn- map-rep-of [h]
  (entries-rep-of (-entries h)))

(defn- entries-hasheq-of
  "hash-unordered over [[k v] ...] entries — a map-shaped value's
   hasheq, as a plain map's would be computed."
  ^long [entries]
  (platform/hash-unordered
   (map (fn [[k v]] [k v]) entries)))

(defn- entries-hasheq ^long [h]
  (entries-hasheq-of (-entries h)))

(defn- entries-equiv
  "equiv of a map-shaped value (its [[k v] ...] entries) against any
   other value: a map of the same count whose every key is present
   with an equiv value."
  [entries other]
  (and (map? other)
       (== (count entries) (count other))
       (every? (fn [[k v]] (and (contains? other k) (equiv-any v (get other k))))
               entries)))

(defn- map-equiv-of [h other]
  (entries-equiv (-entries h) other))

(declare cons-flat assocN-flat pop-flat assoc-flat dissoc-flat
         disjoin-flat open bytes-of)

#?(:clj (do
;; On bb and glojure the handle macros below cannot run: SCI's
;; deftype takes only its emulated interfaces (not IReduce,
;; IPersistentVector, Indexed, IPersistentStack), and glojure has
;; neither those nor proxy-over-APersistentMap. On those hosts the
;; macros define only the ->Flat* factories, which throw: flat
;; values are a named gap there, while the rest of Eve — whose
;; load chain passes through this namespace — loads and runs.
;; The JVM gets the real handle types.
;;
;; The call sites are gated the same way and never invoke these
;; macros on :bb/:glj at all: glojure's loader reaches a call of a
;; macro defined in this same file and fails with "can't take
;; value of a macro" (its scan interns the macro var before the
;; definition evaluates). So on :bb/:glj the factories are plain
;; throwing defns written out at the call sites — the same shape
;; ->FlatSet already uses below.
#?@(:bb [(defmacro defseqhandle [tname & _]
           `(defn ~(symbol (str "->" tname)) [& ~'args]
              (throw (ex-info "eve.flat handles are not available on this host yet" {}))))]
    :glj [(defmacro defseqhandle [tname & _]
            `(defn ~(symbol (str "->" tname)) [& ~'args]
               (throw (ex-info "eve.flat handles are not available on this host yet" {}))))]
    :clj [(defmacro defseqhandle
  "A sequential handle over the node at off. nthf/countf/seqf/repf are
   fns of (ctx off) (nthf also takes i); flags pick the interfaces."
  [tname fields nthf countf seqf repf & {:keys [vector? stack? list?]}]
  (let [remake (map (fn [f] (if (= f 'mm) 'm f)) fields)
        mfields (mapv (fn [f] (if (#{'_h '_d} f)
                                (with-meta f {:unsynchronized-mutable true}) f)) fields)
        base-interfaces '[clojure.lang.IHashEq clojure.lang.IObj clojure.lang.Counted
                          clojure.lang.Seqable clojure.lang.IReduce clojure.lang.IReduceInit
                          clojure.lang.Indexed java.lang.Iterable
                          IFlatHandle IHandlePos IFlatDigest]
        interfaces (cond-> base-interfaces
                     vector? (into '[clojure.lang.IPersistentVector clojure.lang.Associative
                                     clojure.lang.ILookup clojure.lang.IPersistentStack])
                     list? (into '[clojure.lang.IPersistentList clojure.lang.IPersistentStack]))]
    `(deftype ~tname ~mfields
       ~@interfaces
       Object
       (equals [this# other#] (node-equiv ~'ctx ~'off other#))
       (hashCode [this#] (.hasheq this#))
       (toString [this#] (pr-str (-rep this#)))
       clojure.lang.IHashEq
       (hasheq [this#] (let [v# ~'_h] (if (some? v#) (long v#) (let [n# (node-hasheq ~'ctx ~'off)] (set! ~'_h n#) n#))))
       clojure.lang.IObj
       (meta [_#] ~'mm)
       (withMeta [_# m] (new ~tname ~@remake))
       IAttachMeta
       (-attach-meta [_# m] (new ~tname ~@remake))
       (-hmeta [_#] ~'mm)
       IFlatHandle
       (-rep [this#] (let [r# (~repf ~'ctx ~'off)]
                       (if (some? ~'mm) (MetaVal. r# (to-rep ~'mm)) r#)))
       (-chunk-bytes [_#] (.-b ~'ctx))
       IHandlePos
       (-hctx [_#] ~'ctx)
       (-hoff [_#] ~'off)
       IFlatDigest
       (-digest [this#] (let [d# ~'_d] (if (some? d#) (when-not (identical? d# ::none) d#) (let [v# (handle-digest ~'ctx ~'off)] (set! ~'_d (or v# ::none)) v#))))
       clojure.lang.Counted
       (count [_#] (~countf ~'ctx ~'off))
       clojure.lang.Seqable
       (seq [this#] (when (pos? (.count this#)) (~seqf ~'ctx ~'off)))
       clojure.lang.Indexed
       (nth [this# i#] (let [n# (.count this#)]
                         (if (and (<= 0 i#) (< i# n#)) (~nthf ~'ctx ~'off i#)
                             (throw (IndexOutOfBoundsException. (str i#))))))
       (nth [this# i# nf#] (let [n# (.count this#)]
                             (if (and (<= 0 i#) (< i# n#)) (~nthf ~'ctx ~'off i#) nf#)))
       clojure.lang.IReduce
       (reduce [this# f#] (reduce f# (seq this#)))
       clojure.lang.IReduceInit
       (reduce [this# f# init#] (reduce f# init# (seq this#)))
       java.lang.Iterable
       (iterator [this#] (clojure.lang.SeqIterator. (or (seq this#) ())))
       ~@(when vector?
           '[clojure.lang.IPersistentVector
             (length [this] (.count this))
             (assocN [this i v] (assocN-flat this i v))
             (cons [this v] (cons-flat this v))
             (pop [this] (pop-flat this))
             (peek [this] (when (pos? (.count this)) (nth this (dec (.count this)))))
             clojure.lang.Associative
             (assoc [this k v] (assocN-flat this (long k) v))
             (containsKey [this k] (and (integer? k) (<= 0 (long k)) (< (long k) (.count this))))
             (entryAt [this k] (when (.containsKey this k) (clojure.lang.MapEntry. k (nth this (long k)))))
             clojure.lang.ILookup
             (valAt [this k] (if (and (integer? k) (<= 0 (long k)) (< (long k) (.count this)))
                               (nth this (long k)) nil))
             (valAt [this k nf] (if (and (integer? k) (<= 0 (long k)) (< (long k) (.count this)))
                                  (nth this (long k)) nf))
             clojure.lang.IPersistentCollection
             (empty [_#] [])
             (equiv [this other] (node-equiv ctx off other))])
       ~@(when list?
           '[clojure.lang.IPersistentList
             (peek [this] (when (pos? (.count this)) (nth this 0)))
             (pop [this] (pop-flat this))
             clojure.lang.IPersistentCollection
             (cons [this v] (cons-flat this v))
             (empty [_#] ())
             (equiv [this other] (node-equiv ctx off other))]))))])

#?@(:bb [(defmacro defmapproxy [tname & _]
           `(defn ~(symbol (str "->" tname)) [& ~'args]
              (throw (ex-info "eve.flat handles are not available on this host yet" {}))))]
    :glj [(defmacro defmapproxy [tname & _]
            `(defn ~(symbol (str "->" tname)) [& ~'args]
               (throw (ex-info "eve.flat handles are not available on this host yet" {}))))]
    :clj [(defmacro defmapproxy
  "A map handle as a proxy over clojure.lang.APersistentMap. Plain
   Clojure maps dispatch equiv on the other side's runtime class
   (empirically, a minimal deftype IPersistentMap fails (.equiv plain
   flat) while APersistentMap.equals accepts any java.util.Map), so
   a flat map must BE an APersistentMap for (= plain flat) to
   hold. deftype cannot extend a class and gen-class classes do not
   materialize in a source-loaded namespace, so the handle is a proxy:
   the generated subclass closes over the node position. The macro
   defines the ->Flat* factory. State beyond the closure: one
   object array of two cache slots (hash, digest), seeded from the
   factory's _h/_d args. entries/lookup/count are forms over the field
   names (lookup's form may use k and nf); repf/digestf are fns of the
   handle, assocf/dissocf fns of (handle k v)/(handle k).
   Every protocol method is emitted twice, under its JVM-munged name
   (_lookup) and its source name (-lookup): the JVM's protocol dispatch
   invokes the munged name on a proxy, jolt's invokes the source name
   (measured 2026-11-15, heron RESULT #58); each host ignores the other
   spelling. toString is hand-rolled from the entries for the same
   reason: hosts that print a proxy through its toString (jolt) would
   recurse without bound on (pr-str this); the entries form prints the
   same text and terminates on every host."
  [tname fields entries lookup countf repf digestf assocf dissocf & {:keys [record? row? generic?]}]
  (let [factory (symbol (str "->" tname))
        ifaces (cond-> '[eve.flat.chunk.IFlatHandle eve.flat.chunk.IHandlePos
                         eve.flat.chunk.IFlatDigest eve.flat.chunk.IMapSource
                         eve.flat.chunk.IAttachMeta
                         clojure.lang.IReduce clojure.lang.IReduceInit]
                 record? (conj 'eve.flat.chunk.IRecordInfo)
                 row? (conj 'eve.flat.chunk.IRowHandle)
                 generic? (conj 'eve.flat.chunk.IGenericRecord))
        caches-sym (gensym "caches")
        wm-args (map (fn [f] (case f mm 'm _h (list 'aget caches-sym 0) _d (list 'aget caches-sym 1) f)) fields)
        extras (concat (when record? [(list '_tkey [] 'tkey) (list '-tkey [] 'tkey) (list '_fp [] 'fp) (list '-fp [] 'fp)])
                       (when row? [(list '_row_index [] 'row) (list '-row-index [] 'row)]))]
    `(defn ~factory [~@fields]
       (let [~caches-sym (object-array 2)]
         (when (some? ~'_h) (aset ~caches-sym 0 ~'_h))
         (when (some? ~'_d) (aset ~caches-sym 1 ~'_d))
         (proxy [clojure.lang.APersistentMap ~@ifaces] []
           (equals [other#] (map-equiv-of ~'this other#))
           (hashCode [] (.hasheq ~'this))
           (toString [] (str "{" (apply str (interpose ", " (map (fn [e#] (str (pr-str (nth e# 0)) " " (pr-str (nth e# 1)))) (-entries ~'this)))) "}"))
           (hasheq [] (let [v# (aget ~caches-sym 0)]
                        (if (some? v#) (long v#)
                            (let [n# (entries-hasheq ~'this)] (aset ~caches-sym 0 n#) n#))))
           (meta [] ~'mm)
           (withMeta [~'m] (~factory ~@wm-args))
           (~'_attach_meta [~'m] (~factory ~@wm-args))
           (~'-attach-meta [~'m] (~factory ~@wm-args))
           (~'_hmeta [] ~'mm)
           (~'-hmeta [] ~'mm)
           (_rep [] (let [r# (~repf ~'this)]
                      (if (some? ~'mm) (MetaVal. r# (to-rep ~'mm)) r#)))
           (-rep [] (let [r# (~repf ~'this)]
                      (if (some? ~'mm) (MetaVal. r# (to-rep ~'mm)) r#)))
           (_chunk_bytes [] (.-b ~'ctx))
           (-chunk-bytes [] (.-b ~'ctx))
           (_hctx [] ~'ctx)
           (-hctx [] ~'ctx)
           (_hoff [] ~'off)
           (-hoff [] ~'off)
           (_digest [] (let [d# (aget ~caches-sym 1)]
                         (if (some? d#) (when-not (identical? d# ::none) d#)
                             (let [v# (~digestf ~'this)] (aset ~caches-sym 1 (or v# ::none)) v#))))
           (-digest [] (let [d# (aget ~caches-sym 1)]
                         (if (some? d#) (when-not (identical? d# ::none) d#)
                             (let [v# (~digestf ~'this)] (aset ~caches-sym 1 (or v# ::none)) v#))))
           (_entries [] ~entries)
           (-entries [] ~entries)
           (_lookup [~'k ~'nf] ~lookup)
           (-lookup [~'k ~'nf] ~lookup)
           (_mcount [] ~countf)
           (-mcount [] ~countf)
           (_assoc_entry [k# v#] (~assocf ~'this k# v#))
           (-assoc-entry [k# v#] (~assocf ~'this k# v#))
           (_dissoc_entry [k#] (~dissocf ~'this k#))
           (-dissoc-entry [k#] (~dissocf ~'this k#))
           (count [] (-mcount ~'this))
           (seq [] (when (pos? (.count ~'this))
                     (seq (map (fn [e#] (clojure.lang.MapEntry. (nth e# 0) (nth e# 1))) (-entries ~'this)))))
           (iterator [] (clojure.lang.SeqIterator. (or (seq ~'this) ())))
           (reduce ([f#] (reduce f# (seq ~'this)))
                   ([f# init#] (reduce f# init# (seq ~'this))))
           (assoc [k# v#] (-assoc-entry ~'this k# v#))
           (assocEx [k# v#] (if (.containsKey ~'this k#)
                              (throw (Exception. "Key already present"))
                              (-assoc-entry ~'this k# v#)))
           (without [k#] (-dissoc-entry ~'this k#))
           (containsKey [k#] (not (identical? ::absent (-lookup ~'this k# ::absent))))
           (entryAt [k#] (let [v# (-lookup ~'this k# ::absent)]
                          (when-not (identical? ::absent v#) (clojure.lang.MapEntry. k# v#))))
           (valAt ([k#] (-lookup ~'this k# nil))
                  ([k# nf#] (-lookup ~'this k# nf#)))
           (cons [o#] (cond (instance? clojure.lang.MapEntry o#)
                            (-assoc-entry ~'this (.key ^clojure.lang.MapEntry o#) (.val ^clojure.lang.MapEntry o#))
                            (vector? o#)
                            (if (== 2 (count o#)) (-assoc-entry ~'this (nth o# 0) (nth o# 1))
                                (throw (IllegalArgumentException. "Vector arg to map conj must be a pair")))
                            (instance? java.util.Map o#)
                            (reduce (fn [mm# e#] (-assoc-entry mm# (.getKey ^java.util.Map$Entry e#) (.getValue ^java.util.Map$Entry e#)))
                                    ~'this (.entrySet ^java.util.Map o#))
                            :else
                            (reduce (fn [mm# e#] (-assoc-entry mm# (key e#) (val e#))) ~'this o#)))
           (empty [] {})
           (equiv [other#] (map-equiv-of ~'this other#))
           ~@extras)))))])

;; --- the sequential handles ----------------------------------------------

#?@(:jank [(defn ->FlatVec [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
           (defn ->FlatColVec [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
           (defn ->FlatList [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
           (defn ->FlatBatch [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :bb [(defn ->FlatVec [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
         (defn ->FlatColVec [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
         (defn ->FlatList [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
         (defn ->FlatBatch [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :glj [(defn ->FlatVec [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
          (defn ->FlatColVec [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
          (defn ->FlatList [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))
          (defn ->FlatBatch [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :default [(defseqhandle FlatVec [ctx off mm _h _d] elem-at elem-count seq-of-node vec-rep-of :vector? true)
              (defseqhandle FlatColVec [ctx off mm _h _d] elem-at elem-count seq-of-node vec-rep-of :vector? true)
              (defseqhandle FlatList [ctx off mm _h _d] elem-at elem-count seq-of-node list-rep-of :list? true)
              (defseqhandle FlatBatch [ctx off mm _h _d] row-handle elem-count batch-seq-of batch-rep-of :vector? true)])

;; FlatList implements IPersistentList but not ISeq, so the printer
;; has no method for it and falls back to Object/toString — every
;; other handle prints through its collection interface. Print the
;; rep, like the value itself prints. The FlatList class exists only
;; on the :default hosts (the :jank/:bb/:glj arms above stub the
;; handles), and bb's reader carries :clj alongside :bb, so this
;; defmethod is spliced away on the stub hosts explicitly.
#?@(:jank []
    :bb []
    :glj []
    :clj [(defmethod print-method FlatList [v ^java.io.Writer w]
            (.write w (pr-str (-rep v))))])

#?(:clj
   ;; MetaVal likewise: a rep element carrying metadata must print as
   ;; its value, not #object. (MetaVal is defined on every host.)
   (defmethod print-method MetaVal [v ^java.io.Writer w]
     (.write w (pr-str (.-inner ^MetaVal v)))))

;; --- the map handles --------------------------------------------------------

(defn- node-digest-of [h] (handle-digest (handle-ctx h) (handle-off h)))

(defn- record-rep-of [h]
  (record-entries-rep (-tkey h) (-fp h) (-entries h)))

#?@(:jank [(defn ->FlatMap [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :bb [(defn ->FlatMap [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :glj [(defn ->FlatMap [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :default [(defmapproxy FlatMap [ctx off mm _h _d]
                (entries-of-node ctx off)
                (lookup-node ctx off k nf)
                (count (entries-of-node ctx off))
                map-rep-of node-digest-of assoc-flat dissoc-flat)])

#?@(:jank [(defn ->FlatRecord [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :bb [(defn ->FlatRecord [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :glj [(defn ->FlatRecord [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :default [(defmapproxy FlatRecord [ctx off mm _h _d tkey fp]
                (entries-of-node ctx off)
                (lookup-node ctx off k nf)
                (count (entries-of-node ctx off))
                record-rep-of node-digest-of assoc-flat dissoc-flat
                :record? true)])

#?@(:jank [(defn ->FlatTagged [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :bb [(defn ->FlatTagged [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :glj [(defn ->FlatTagged [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :default [(defmapproxy FlatTagged [ctx off mm _h _d tkey fp]
                (entries-of-node ctx off)
                (lookup-node ctx off k nf)
                (count (entries-of-node ctx off))
                record-rep-of node-digest-of assoc-flat dissoc-flat
                :record? true :generic? true)])

;; a batch row: a map whose entries come from the batch's columns
(defn- row-entries [^Ctx ctx ^long boff ^long row]
  (let [bp (batch-parts ctx boff) sh (nth (.-shapes ctx) (:shape bp)) cols @(:cols bp)]
    (mapv (fn [c] [(nth (:ks sh) c) (col-at ctx (nth cols c) row)]) (range (count (:ks sh))))))

(defn- row-lookup [^Ctx ctx boff row k nf]
  (let [bp (batch-parts ctx boff) sh (nth (.-shapes ctx) (:shape bp)) ks (:ks sh)
        i (loop [i 0] (cond (== i (count ks)) -1 (= k (nth ks i)) i :else (recur (inc i))))]
    (if (neg? i) nf (col-at ctx (nth @(:cols bp) i) row))))

#?@(:jank [(defn ->FlatRow [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :bb [(defn ->FlatRow [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :glj [(defn ->FlatRow [& _] (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :default [(defmapproxy FlatRow [ctx off row mm _h _d]
                (row-entries ctx off row)
                (row-lookup ctx off row k nf)
                (count (row-entries ctx off row))
                map-rep-of row-digest-of assoc-flat dissoc-flat
                :row? true)])

;; --- the set handle ---------------------------------------------------------
;; a proxy over APersistentSet, for the same reason as the maps:
;; APersistentSet.equiv accepts only an APersistentSet on the other side.

(defn- set-elements [^Ctx ctx ^long off]
  (let [[n ko] (set-parts ctx off)]
    (mapv (fn [i] (elem-at ctx ko i)) (range n))))

#?@(:jank [(defn- ->FlatSet [& _]
             (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :bb [(defn- ->FlatSet [& _]
           (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :glj [(defn- ->FlatSet [& _]
            (throw (ex-info "eve.flat handles are not available on this host yet" {})))]
    :clj [(defn- ->FlatSet [ctx off mm _h _d]
  (let [caches (object-array 2)]
    (when (some? _h) (aset caches 0 _h))
    (when (some? _d) (aset caches 1 _d))
    (proxy [clojure.lang.APersistentSet
            eve.flat.chunk.IFlatHandle eve.flat.chunk.IHandlePos
            eve.flat.chunk.IFlatDigest eve.flat.chunk.IAttachMeta
            clojure.lang.IReduce clojure.lang.IReduceInit
            clojure.lang.IPersistentSet] [nil]
      (equals [other] (node-equiv ctx off other))
      (hashCode [] (.hasheq this))
      (toString [] (str "#{" (apply str (interpose " " (map pr-str (set-elements ctx off)))) "}"))
      (hasheq [] (let [v (aget caches 0)]
                   (if (some? v) (long v)
                       (let [n (node-hasheq ctx off)] (aset caches 0 n) n))))
      (meta [] mm)
      (withMeta [m] (->FlatSet ctx off m (aget caches 0) (aget caches 1)))
      (_attach_meta [m] (->FlatSet ctx off m (aget caches 0) (aget caches 1)))
      (-attach-meta [m] (->FlatSet ctx off m (aget caches 0) (aget caches 1)))
      (_hmeta [] mm)
      (-hmeta [] mm)
      (_rep [] (let [r (into #{} (map rep-of) (set-elements ctx off))]
                 (if (some? mm) (MetaVal. r (to-rep mm)) r)))
      (-rep [] (let [r (into #{} (map rep-of) (set-elements ctx off))]
                 (if (some? mm) (MetaVal. r (to-rep mm)) r)))
      (_chunk_bytes [] (.-b ctx))
      (-chunk-bytes [] (.-b ctx))
      (_hctx [] ctx)
      (-hctx [] ctx)
      (_hoff [] off)
      (-hoff [] off)
      (_digest [] (let [d (aget caches 1)]
                    (if (some? d) (when-not (identical? d ::none) d)
                        (let [v (handle-digest ctx off)] (aset caches 1 (or v ::none)) v))))
      (-digest [] (let [d (aget caches 1)]
                    (if (some? d) (when-not (identical? d ::none) d)
                        (let [v (handle-digest ctx off)] (aset caches 1 (or v ::none)) v))))
      (count [] (long (first (set-parts ctx off))))
      (seq [] (when (pos? (.count this)) (seq (set-elements ctx off))))
      (iterator [] (clojure.lang.SeqIterator. (or (seq this) ())))
      (reduce ([f] (reduce f (seq this)))
              ([f init] (reduce f init (seq this))))
      (disjoin [v] (disjoin-flat this v))
      (contains [v] (boolean (some (fn [e] (= e v)) (set-elements ctx off))))
      (get [v] (some (fn [e] (when (= e v) e)) (set-elements ctx off)))
      (cons [v] (cons-flat this v))
      (empty [] #{})
      (equiv [other] (node-equiv ctx off other)))))])
))

#?(:cljs (do
;; ---------------------------------------------------------------------------
;; The ClojureScript handles: the same node walks over the same layout,
;; answered through this host's collection protocols. Since the trunk
;; merge (Nov 14 2026) the walks are the shared ones — node-equiv
;; (digest-first), node-hasheq / entries-hasheq-of, the rep family,
;; handle-digest — exactly as the JVM handles call them; these
;; deftypes are only the host realization (the cljs protocol surface,
;; the ^:mutable hash/digest caches, MapEntry-shaped seqs). Before
;; the merge this block carried its own decode-based walks
;; (decode-all): equiv/hash paid a full decode per operation and a
;; typed value's rep came back a plain map with its metadata dropped.
;; Edits route to the same shared update path the JVM handles use
;; (cons-flat & friends below).
;; ---------------------------------------------------------------------------

(defn- node-seq-entries [ctx off]
  ;; seq-wrapped like seq-of-node: a CLJS -seq must answer nil, not an
  ;; empty LazySeq, for an empty node
  (seq (map (fn [[k v]] (first (seq (array-map k v)))) (entries-of-node ctx off))))

(deftype FlatVec [ctx off mm ^:mutable _h ^:mutable _d]
  IFlatHandle
  (-rep [_] (let [r (vec-rep-of ctx off)]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (handle-digest ctx off)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (elem-count ctx off))
  ILookup
  (-lookup [_ k] (if (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (elem-count ctx off)))
                   (elem-at ctx off (int k)) nil))
  (-lookup [_ k nf] (if (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (elem-count ctx off)))
                      (elem-at ctx off (int k)) nf))
  IAssociative
  (-assoc [_ n v] (assocN-flat _ n v))
  (-contains-key? [_ k] (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (elem-count ctx off))))
  ISeqable
  (-seq [_] (seq-of-node ctx off))
  ISequential
  IVector
  (-assoc-n [_ n v] (assocN-flat _ n v))
  IEquiv
  (-equiv [_ other] (node-equiv ctx off other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (node-hasheq ctx off)] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatVec ctx off m _h _d))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))

(deftype FlatColVec [ctx off mm ^:mutable _h ^:mutable _d]
  IFlatHandle
  (-rep [_] (let [r (vec-rep-of ctx off)]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (handle-digest ctx off)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (elem-count ctx off))
  ILookup
  (-lookup [_ k] (if (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (elem-count ctx off)))
                   (elem-at ctx off (int k)) nil))
  (-lookup [_ k nf] (if (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (elem-count ctx off)))
                      (elem-at ctx off (int k)) nf))
  IAssociative
  (-assoc [_ n v] (assocN-flat _ n v))
  (-contains-key? [_ k] (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (elem-count ctx off))))
  ISeqable
  (-seq [_] (seq-of-node ctx off))
  ISequential
  IVector
  (-assoc-n [_ n v] (assocN-flat _ n v))
  IEquiv
  (-equiv [_ other] (node-equiv ctx off other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (node-hasheq ctx off)] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatColVec ctx off m _h _d))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))

(deftype FlatList [ctx off mm ^:mutable _h ^:mutable _d]
  IFlatHandle
  (-rep [_] (let [r (list-rep-of ctx off)]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (handle-digest ctx off)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (elem-count ctx off))
  ISeqable
  (-seq [_] (seq-of-node ctx off))
  ISequential
  IList
  IStack
  (-peek [_] (when (pos? (elem-count ctx off)) (elem-at ctx off 0)))
  (-pop [_] (pop-flat _))
  IEquiv
  (-equiv [_ other] (node-equiv ctx off other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (node-hasheq ctx off)] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatList ctx off m _h _d))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))

(deftype FlatMap [ctx off mm ^:mutable _h ^:mutable _d]
  IFlatHandle
  (-rep [_] (let [r (entries-rep-of (entries-of-node ctx off))]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (handle-digest ctx off)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (count (entries-of-node ctx off)))
  ILookup
  (-lookup [_ k] (lookup-node ctx off k nil))
  (-lookup [_ k nf] (lookup-node ctx off k nf))
  IAssociative
  (-assoc [_ k v] (assoc-flat _ k v))
  (-contains-key? [_ k] (not (identical? ::absent (lookup-node ctx off k ::absent))))
  ISeqable
  (-seq [_] (node-seq-entries ctx off))
  IMap
  (-dissoc [_ k] (dissoc-flat _ k))
  IEquiv
  (-equiv [_ other] (entries-equiv (entries-of-node ctx off) other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (entries-hasheq-of (entries-of-node ctx off))] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatMap ctx off m _h _d))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))

(deftype FlatSet [ctx off mm ^:mutable _h ^:mutable _d]
  IFlatHandle
  (-rep [_] (let [r (into #{} (map rep-of) (set-elements ctx off))]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (handle-digest ctx off)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (first (set-parts ctx off)))
  ILookup
  (-lookup [_ k] (let [[n ko] (set-parts ctx off)]
                   (loop [i 0] (if (== i n) nil
                                   (let [e (elem-at ctx ko i)] (if (= k e) e (recur (inc i))))))))
  (-lookup [_ k nf] (let [[n ko] (set-parts ctx off)]
                      (loop [i 0] (if (== i n) nf
                                      (let [e (elem-at ctx ko i)] (if (= k e) e (recur (inc i))))))))
  ISeqable
  (-seq [_] (let [[n ko] (set-parts ctx off)]
              (seq (map (fn [i] (elem-at ctx ko i)) (range n)))))
  ISet
  (-disjoin [_ v] (disjoin-flat _ v))
  IEquiv
  (-equiv [_ other] (node-equiv ctx off other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (node-hasheq ctx off)] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatSet ctx off m _h _d))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))

(deftype FlatBatch [ctx off mm ^:mutable _h ^:mutable _d]
  IFlatHandle
  (-rep [_] (let [r (batch-rep-of ctx off)]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (handle-digest ctx off)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (:n (batch-parts ctx off)))
  ILookup
  (-lookup [_ k] (if (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (:n (batch-parts ctx off))))
                   (row-handle ctx off (int k)) nil))
  (-lookup [_ k nf] (if (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (:n (batch-parts ctx off))))
                      (row-handle ctx off (int k)) nf))
  IAssociative
  (-assoc [_ n v] (assocN-flat _ n v))
  (-contains-key? [_ k] (and (number? k) (== k (js/Math.floor k)) (<= 0 k) (< k (:n (batch-parts ctx off)))))
  ISeqable
  (-seq [_] (seq (batch-seq-of ctx off)))
  ISequential
  IVector
  (-assoc-n [_ n v] (assocN-flat _ n v))
  IEquiv
  (-equiv [_ other] (node-equiv ctx off other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (node-hasheq ctx off)] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatBatch ctx off m _h _d))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))

(deftype FlatRow [ctx off row mm ^:mutable _h ^:mutable _d]
  IFlatHandle
  (-rep [_] (let [r (entries-rep-of (row-entries ctx off row))]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IRowHandle
  (-row-index [_] row)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (row-digest-of _)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (count (:ks (nth (.-shapes ctx) (:shape (batch-parts ctx off))))))
  ILookup
  (-lookup [_ k] (row-lookup ctx off row k nil))
  (-lookup [_ k nf] (row-lookup ctx off row k nf))
  IAssociative
  (-assoc [_ k v] (assoc-flat _ k v))
  (-contains-key? [_ k] (not (identical? ::absent (row-lookup ctx off row k ::absent))))
  ISeqable
  (-seq [_] (seq (map (fn [[k v]] (first (seq (array-map k v)))) (row-entries ctx off row))))
  IMap
  (-dissoc [_ k] (dissoc-flat _ k))
  IEquiv
  (-equiv [_ other] (entries-equiv (row-entries ctx off row) other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (entries-hasheq-of (row-entries ctx off row))] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatRow ctx off row m _h _d))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))

(deftype FlatTagged [ctx off mm ^:mutable _h ^:mutable _d tkey fp]
  IRecordInfo
  (-tkey [_] tkey)
  (-fp [_] fp)
  IFlatHandle
  (-rep [_] (let [r (record-entries-rep tkey fp (entries-of-node ctx off))]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (handle-digest ctx off)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (count (entries-of-node ctx off)))
  ILookup
  (-lookup [_ k] (lookup-node ctx off k nil))
  (-lookup [_ k nf] (lookup-node ctx off k nf))
  IAssociative
  (-assoc [_ k v] (assoc-flat _ k v))
  (-contains-key? [_ k] (not (identical? ::absent (lookup-node ctx off k ::absent))))
  ISeqable
  (-seq [_] (node-seq-entries ctx off))
  IMap
  (-dissoc [_ k] (dissoc-flat _ k))
  IEquiv
  (-equiv [_ other] (entries-equiv (entries-of-node ctx off) other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (entries-hasheq-of (entries-of-node ctx off))] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatTagged ctx off m _h _d tkey fp))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))

(deftype FlatRecord [ctx off mm ^:mutable _h ^:mutable _d tkey fp]
  IRecordInfo
  (-tkey [_] tkey)
  (-fp [_] fp)
  IFlatHandle
  (-rep [_] (let [r (record-entries-rep tkey fp (entries-of-node ctx off))]
              (if (some? mm) (MetaVal. r (to-rep mm)) r)))
  (-chunk-bytes [_] (.-b ctx))
  IHandlePos
  (-hctx [_] ctx)
  (-hoff [_] off)
  IFlatDigest
  (-digest [_] (let [d _d]
                 (if (some? d) (when-not (identical? d ::none) d)
                     (let [v (handle-digest ctx off)] (set! _d (or v ::none)) v))))
  ICounted
  (-count [_] (count (entries-of-node ctx off)))
  ILookup
  (-lookup [_ k] (lookup-node ctx off k nil))
  (-lookup [_ k nf] (lookup-node ctx off k nf))
  IAssociative
  (-assoc [_ k v] (assoc-flat _ k v))
  (-contains-key? [_ k] (not (identical? ::absent (lookup-node ctx off k ::absent))))
  ISeqable
  (-seq [_] (node-seq-entries ctx off))
  IMap
  (-dissoc [_ k] (dissoc-flat _ k))
  IEquiv
  (-equiv [_ other] (entries-equiv (entries-of-node ctx off) other))
  IHash
  (-hash [_] (let [v _h]
               (if (some? v) v
                   (let [n (entries-hasheq-of (entries-of-node ctx off))] (set! _h n) n))))
  IMeta
  (-meta [_] mm)
  IWithMeta
  (-with-meta [_ m] (->FlatRecord ctx off m _h _d tkey fp))
  IPrintWithWriter
  (-pr-writer [_ w _] (-write w (pr-str (-rep _)))))
))

;; ---------------------------------------------------------------------------
;; ---------------------------------------------------------------------------
;; updates (C1.5): append new nodes and a new root past the old chunk's
;; length in a grown copy when the tables already cover the change;
;; otherwise re-pack. The old chunk's bytes are never mutated.
;; ---------------------------------------------------------------------------

(defn- writer-cx-of
  "A writer context (scan-shaped map) naming ctx's existing tables, so
   appended nodes resolve symbols and shapes to the codes already in
   the chunk."
  [^Ctx ctx]
  {:sym (zipmap (.-syms ctx) (range)) :syms (.-syms ctx)
   :shapes (zipmap (map (fn [s] [(:t s) (:ks s)]) (.-shapes ctx)) (range))
   :shape-list (.-shapes ctx)
   :types (zipmap (map (fn [t] [(:key t) (:fp t)]) (.-types ctx)) (range))
   :type-list (.-types ctx)})

(defn- rep-symbols
  "The symbol-table members a rep mentions."
  [rep acc]
  (cond
    (or (keyword? rep) (symbol? rep)) (conj acc rep)
    (instance? MetaVal rep) (rep-symbols (.-meta-rep ^MetaVal rep) (rep-symbols (.-inner ^MetaVal rep) acc))
    (instance? TypedVal rep) (reduce (fn [a [k v]] (rep-symbols v (conj a k))) acc (.-fields ^TypedVal rep))
    (map? rep) (reduce (fn [a [k v]] (rep-symbols v (rep-symbols k a))) acc rep)
    (coll? rep) (reduce (fn [a e] (rep-symbols e a)) acc rep)
    :else acc))

(defn- rep-has-map?
  "A plain map or typed value anywhere in rep — either may need a
   shape the chunk does not have."
  [rep]
  (cond
    (or (map? rep) (instance? TypedVal rep)) true
    (instance? MetaVal rep) (or (rep-has-map? (.-inner ^MetaVal rep)) (rep-has-map? (.-meta-rep ^MetaVal rep)))
    (coll? rep) (boolean (some rep-has-map? rep))
    :else false))

(defn- appendable?
  "Can rep's nodes be appended to ctx's chunk? Every symbol it mentions
   must already be tabled, and it may not need a new shape."
  [^Ctx ctx rep]
  (and (not (rep-has-map? rep))
       (every? (fn [s] (contains? (:sym (writer-cx-of ctx)) s)) (rep-symbols rep #{}))))

(defn- grown-buf
  "A Buf over a grown copy of ctx's bytes, positioned at the old length.
   Appends go here; the old array is untouched."
  ^Buf [^Ctx ctx]
  (let [old (.-b ctx) n #?(:clj (alength ^bytes old) :cljs (.-length old))]
    #?(:clj (Buf. (ba-copy-of old (+ n 65536)) n (if (.-wide? ctx) 4 2))
       :cljs (let [nb (js/Uint8Array. (+ n 65536))]
               (.set nb old)
               (->Buf nb (js/DataView. (.-buffer nb)) n (if (.-wide? ctx) 4 2))))))

(defn- finish-append
  "Pad the grown copy, patch its header length and root, and answer the
   handle for new-root in a Ctx sharing the old chunk's tables."
  [^Ctx ctx ^Buf w ^long new-root]
  (let [len (buf-pos w) padded (bit-and (+ len 7) (bit-not 7))]
    (loop [i len] (when (< i padded) (buf-u8 w 0) (recur (inc i))))
    (when (and (> padded CHUNK-TARGET) (not (.-wide? ctx)))
      (throw (ex-info "flat chunk: append past the u16 target" {:type ::append-overflow})))
    (buf-patchU32 w 8 padded)
    (buf-patchU32 w 12 new-root)
    ;; the recipe slot describes the ORIGINAL root: an appended
    ;; chunk must not carry it onto the new root
    (buf-seek w 6)
    (buf-u8 w (bit-and (ru8 (.-b ctx) 6) (bit-not 2)))
    (let [bs #?(:clj (ba-copy-of (buf-raw w) padded)
                :cljs (.slice (buf-raw w) 0 padded))
          nctx #?(:clj (Ctx. bs new-root (.-wide? ctx) (.-syms ctx) (.-shapes ctx)
                             (.-types ctx) (.-decodes ctx) nil nil (.-plans ctx))
                  :cljs (Ctx. bs (js/DataView. (.-buffer bs) (.-byteOffset bs) (.-byteLength bs))
                              new-root (.-wide? ctx) (.-syms ctx) (.-shapes ctx)
                              (.-types ctx) (.-decodes ctx) nil nil (.-plans ctx)))]
      (read-value nctx new-root))))

(defn- append-attempt
  "Run an append thunk; nil when it overflowed the u16 target, in which
   case the caller re-packs instead."
  [thunk]
  (try (thunk)
       (catch #?(:jank Throwable :clj clojure.lang.ExceptionInfo :cljs cljs.core/ExceptionInfo) e
         (when-not (= ::append-overflow (:type (ex-data e))) (throw e))
         nil)))

(defn- repack
  "The update path of last resort: apply f to the handle's rep and
   pack the result into a fresh chunk."
  [h f]
  (open (pack-rep (f (-rep h)))))

(defn- append-vec-node
  "A new VEC node over child-offsets, appended in w; its offset."
  ^long [^Buf w child-offsets]
  (write-offsets-node! w 0x22 #(buf-varint w (count child-offsets)) child-offsets))

(defn- child-offsets-of
  "The child offsets of the VEC node at off."
  [^Ctx ctx ^long off]
  (let [[n p] (seq-parts ctx off) w (width-of ctx)]
    (mapv (fn [i] (off-at (.-b ctx) (+ p (* w i)) (.-wide? ctx))) (range n))))

(defn cons-flat [h v]
  (let [ctx (handle-ctx h) off (handle-off h) t (tag-at ctx off) vr (to-rep v)]
    (cond
      ;; a vector: append the element node and a new VEC node over the
      ;; old children plus it — the COL case re-packs (columns are
      ;; contiguous), as do batches and sets handled below by rep
      (== t 0x22)
      (or (when (appendable? ctx vr)
            (append-attempt
             (fn [] (let [w (grown-buf ctx) cx (writer-cx-of ctx)
                          eo (write-node! w cx vr)
                          root (append-vec-node w (conj (child-offsets-of ctx off) eo))]
                      (finish-append ctx w root)))))
          (repack h (fn [r] (conj r vr))))
      ;; a list conses at the head: the elements are the same nodes in
      ;; the same order, so a new LIST node over the old children works
      (== t 0x25)
      (or (when (appendable? ctx vr)
            (append-attempt
             (fn [] (let [w (grown-buf ctx) cx (writer-cx-of ctx)
                          eo (write-node! w cx vr)
                          root (write-offsets-node! w 0x25 #(buf-varint w (inc (elem-count ctx off)))
                                                    (into [eo] (child-offsets-of ctx off)))]
                      (finish-append ctx w root)))))
          (repack h (fn [r] (conj r vr))))
      (== t 0x24) ;; a set: append the element, a new keys node, a new SET node
      (or (when (and (appendable? ctx vr)
                     (== (tag-at ctx (second (set-parts ctx off))) 0x22)
                     (not (boolean (some (fn [e] (key-equiv e v)) (set-elements ctx off)))))
            (append-attempt
             (fn [] (let [w (grown-buf ctx) cx (writer-cx-of ctx)
                          [n ko] (set-parts ctx off)
                          old-elems (mapv (fn [i] (elem-at ctx ko i)) (range n))
                          eo (write-node! w cx vr)
                          ;; new keys node: a VEC over old key offsets + the
                          ;; new one, in canonical order of key bytes
                          pairs (sort-by first d/compare-bytes
                                         (conj (mapv (fn [i e] [#?(:cljs (try (key-bytes e) (catch :default _ (.encode utf8-encoder (pr-str e))))
                                                                    :default (try (key-bytes e) (catch #?(:cljs :default :cljd dynamic :cljr Exception :lpy python/BaseException :clje _ :glj go/any :jank jank.runtime.object_ref :default Throwable) _ (enc/utf8-bytes (pr-str e)))))
                                                                (nth (child-offsets-of ctx ko) i)])
                                                     (range n) old-elems)
                                               [#?(:cljs (try (key-bytes v) (catch :default _ (.encode utf8-encoder (pr-str v))))
                                                    :default (try (key-bytes v) (catch #?(:cljs :default :cljd dynamic :cljr Exception :lpy python/BaseException :clje _ :glj go/any :jank jank.runtime.object_ref :default Throwable) _ (enc/utf8-bytes (pr-str v))))) eo]))
                          keys-off (append-vec-node w (mapv second pairs))
                          s (buf-pos w)]
                      (buf-u8 w 0x24) (buf-varint w (inc n)) (buf-off w keys-off)
                      (finish-append ctx w s)))))
          (repack h (fn [r] (conj r vr))))
      :else (repack h (fn [r] (conj r vr))))))

(defn assocN-flat [h i v]
  (let [ctx (handle-ctx h) off (handle-off h) t (tag-at ctx off) vr (to-rep v)
        n (elem-count ctx off)]
    (cond
      (or (< i 0) (> i n)) (throw (IndexOutOfBoundsException. (str i)))
      (== i n) (cons-flat h v)
      (== t 0x22)
      (or (when (appendable? ctx vr)
            (append-attempt
             (fn [] (let [w (grown-buf ctx) cx (writer-cx-of ctx)
                          eo (write-node! w cx vr)
                          root (append-vec-node w (assoc (child-offsets-of ctx off) i eo))]
                      (finish-append ctx w root)))))
          (repack h (fn [r] (assoc r i vr))))
      :else (repack h (fn [r] (assoc r i vr))))))

(defn pop-flat [h]
  (let [ctx (handle-ctx h) off (handle-off h) t (tag-at ctx off)]
    (cond
      (== t 0x22)
      (let [offs (child-offsets-of ctx off)]
        (if (empty? offs)
          (throw #?(:jank (ex-info "Can't pop empty vector" {})
                    :default (IllegalStateException. "Can't pop empty vector")))
          (or (append-attempt
               (fn [] (let [w (grown-buf ctx)
                            root (append-vec-node w (pop offs))]
                        (finish-append ctx w root))))
              (repack h (fn [r] (pop r))))))
      (== t 0x25)
      (let [offs (child-offsets-of ctx off)]
        (if (empty? offs)
          (throw #?(:jank (ex-info "Can't pop empty list" {})
                    :default (IllegalStateException. "Can't pop empty list")))
          (or (append-attempt
               (fn [] (let [w (grown-buf ctx)
                            root (write-offsets-node! w 0x25 #(buf-varint w (dec (count offs))) (subvec offs 1))]
                        (finish-append ctx w root))))
              (repack h (fn [r] (pop r))))))
      :else (repack h (fn [r] (pop r))))))

(defn assoc-flat [h k v]
  (let [ctx (handle-ctx h) off (handle-off h) t (tag-at ctx off) vr (to-rep v)]
    (cond
      ;; a row, a record, a tagged record: the rep path (a row's assoc
      ;; answers a plain flat map; a record stays a record)
      (or #?(:clj (satisfies? IRowHandle h) :cljs (instance? FlatRow h)) (satisfies? IRecordInfo h))
      (repack h (fn [r] (if (instance? TypedVal r)
                          (TypedVal. (.-tkey ^TypedVal r) (.-fp ^TypedVal r) (assoc (.-fields ^TypedVal r) k vr))
                          (assoc r k vr))))
      ;; a shaped MAP whose shape already holds k: append the value and
      ;; a new MAP node over the old offsets with one replaced
      (== t 0x21)
      (let [[s p] (map-parts ctx off) sh (nth (.-shapes ctx) s) ks (:ks sh)
            i (loop [i 0] (cond (== i (count ks)) -1 (key-equiv k (nth ks i)) i :else (recur (inc i))))]
        (or (when (and (not (neg? i)) (appendable? ctx vr))
              (append-attempt
               (fn [] (let [w (grown-buf ctx) cx (writer-cx-of ctx)
                            eo (write-node! w cx vr)
                            offs (mapv (fn [j] (off-at (.-b ctx) (+ p (* (width-of ctx) j)) (.-wide? ctx))) (range (count ks)))
                            root (write-offsets-node! w 0x21 #(buf-varint w s) (assoc offs i eo))]
                        (finish-append ctx w root)))))
            (repack h (fn [r] (assoc r (to-rep k) vr)))))
      :else (repack h (fn [r] (assoc r (to-rep k) vr))))))

(defn dissoc-flat [h k]
  (repack h (fn [r] (if (instance? TypedVal r)
                      (TypedVal. (.-tkey ^TypedVal r) (.-fp ^TypedVal r) (dissoc (.-fields ^TypedVal r) k))
                      (dissoc r (to-rep k))))))

(defn disjoin-flat [h v]
  (repack h (fn [r] (disj r (to-rep v)))))

;; ---------------------------------------------------------------------------
;; opening, unpacking, and the small public API
;; ---------------------------------------------------------------------------

(defn open
  "The handle reading the packed chunk in bs — the trusted door of
   FORMAT-V1 §10: the header is checked, the nodes are not."
  [^bytes bs]
  (let [ctx (header-ctx bs false)]
    (read-value ctx (.-root ctx))))

(defn open-checked
  "The untrusted door of §10 (header checks here; the deep node checks
   are lane C4's eve.flat.check, which this delegates to when present)."
  [^bytes bs]
  (let [ctx (header-ctx bs true)]
    (read-value ctx (.-root ctx))))

(defn chunk-bytes
  "The bytes of the chunk a flat handle reads."
  ^bytes [h]
  (cond
    (satisfies? IFlatHandle h) (-chunk-bytes h)
    (host-bytes? h) h
    :else (throw (ex-info "flat chunk: not a flat handle" {:type ::not-a-handle :value h}))))

(defn bytes-of
  "The bytes of a flat handle (alias kept for the eve.flat API)."
  ^bytes [h]
  (chunk-bytes h))

(defn bytes
  "The chunk bytes of a handle — the name the eve.flat API
   delegates to."
  [h]
  (chunk-bytes h))

(defn full-decodes
  "How many whole-chunk materializations handles over this chunk's
   context have run (C1.4's counter: protocol operations never run one)."
  ^long [h]
  @(.-decodes ^Ctx (handle-ctx h)))

(defn content-digest
  "The handle's content digest (FORMAT-V1 §8), or nil when it has none."
  [h]
  (digest-of h))

(defn generic-record?
  "Is h a generic record — a typed value this reader has no sister for?"
  [h]
  #?(:clj (satisfies? IGenericRecord h)
     :cljs (and (satisfies? IFlatHandle h)
                (== 0x2A (tag-at (handle-ctx h) (handle-off h))))))

(defn record-tag
  "The type key of a record or generic-record handle."
  [h]
  (when (satisfies? IRecordInfo h) (-tkey h)))

(declare materialize-row)

(declare unpack)

(defn- materialize
  "The plain value of the node at off — the one whole-value decode
   walk, on every host (before the trunk merge it was :clj-only and
   ClojureScript ran its own decode-all copy)."
  [^Ctx ctx ^long off]
  (let [t (tag-at ctx off)]
    (cond
      (or (== t 0x22) (== t 0x25))
      (let [xs (mapv (fn [i] (materialize ctx (nth (child-offsets-of ctx off) i)))
                     (range (elem-count ctx off)))]
        (if (== t 0x25) (apply list xs) xs))
      (== t 0x23) (let [col (col-parts ctx off) n (long (:n col))]
                    (mapv (fn [i] (let [x (col-at ctx col i)]
                                    (if (satisfies? IFlatHandle x) (unpack x) x)))
                          (range n)))
      (== t 0x26)
      (let [bp (batch-parts ctx off)]
        (mapv (fn [i] (materialize-row ctx off i)) (range (long (:n bp)))))
      (or (== t 0x21) (== t 0x27))
      (into {} (map (fn [[k v]] [k (if (satisfies? IFlatHandle v) (unpack v) v)]))
            (entries-of-node ctx off))
      (== t 0x24)
      (let [[n ko] (set-parts ctx off)]
        (into #{} (map (fn [i] (let [x (elem-at ctx ko i)]
                                 (if (satisfies? IFlatHandle x) (unpack x) x))))
              (range n)))
      (== t 0x29)
      (let [w (width-of ctx)
            vo (off-at (.-b ctx) (+ off 1) (.-wide? ctx))
            mo (off-at (.-b ctx) (+ off 1 w) (.-wide? ctx))
            inner (materialize ctx vo)]
        (if #?(:clj (instance? clojure.lang.IObj inner) :cljs (satisfies? IWithMeta inner))
          (with-meta inner (materialize ctx mo))
          inner))
      (== t 0x2A)
      (let [[_ p] (rvarint (.-b ctx) (+ off 2))]
        (materialize ctx (off-at (.-b ctx) p (.-wide? ctx))))
      :else (let [x (read-value ctx off)]
              (if (satisfies? IFlatHandle x) (unpack x) x)))))

(defn- materialize-row [^Ctx ctx ^long boff ^long row]
  (into {} (map (fn [[k v]] [k (if (satisfies? IFlatHandle v) (unpack v) v)]))
        (row-entries ctx boff row)))

(defn unpack
  "The plain value of a flat handle (or of chunk bytes): the
   whole-chunk decode C1.4's counter counts. A scalar is itself."
  [x]
  (cond
    (host-bytes? x)
    (if (and (>= (byte-len x) 4)
             (== 0x45 (aget x 0)) (== 0x56 (aget x 1))
             (== 0x53 (aget x 2)) (== 0x31 (aget x 3)))
      (unpack (open x))
      x)
    (satisfies? IFlatHandle x)
    (let [ctx (handle-ctx x)]
      (swap! (.-decodes ctx) inc)
      (let [v (if (satisfies? IRowHandle x)
                (materialize-row ctx (handle-off x) (-row-index x))
                (materialize ctx (handle-off x)))
            m (if (satisfies? IAttachMeta x) (-hmeta x) (meta x))]
        ;; the handle's offset is the value node; its meta lives on
        ;; the handle (read from the META wrapper), so re-apply it
        (if (and (some? m) #?(:clj (instance? clojure.lang.IObj v) :cljs (satisfies? IWithMeta v)))
          (with-meta v (if (satisfies? IFlatHandle m) (unpack m) m))
          v)))
    :else x))

;; --- the typed-array handoff (ClojureScript's zero-copy column view) --

#?(:cljs (do
(defn- column-typed-array [ctx col]
  (when (:valid col)
    (throw (ex-info "flat chunk: a column with a validity bitmap has no dense typed view"
                    {:type ::no-dense-view :kind (:kind col)})))
  (let [b (.-b ctx) buf (.-buffer b) base (+ (.-byteOffset b) (:data col)) n (:n col)]
    (case (:kind col)
      6 (js/Int32Array. buf base n)
      10 (js/BigInt64Array. buf base n)
      9 (js/Float64Array. buf base n)
      8 (js/Float32Array. buf base n)
      17 (js/Uint8Array. buf base n)
      18 (js/Uint16Array. buf base n)
      (throw (ex-info "flat chunk: no dense typed view for this column kind"
                      {:type ::no-dense-view :kind (:kind col)})))))

(defn column-view
  "The dense typed array over a column of a flat chunk — zero copy,
   a view on the chunk's own buffer (the Node form of the §5/§8
   zero-copy handoff at chunk scope). One argument: the root is a COL
   node. Two arguments: the root is a BATCH and field names a column.
   i64 comes back a js/BigInt64Array (exact past 2^53), f64 a
   js/Float64Array. Narrowed, run-end, utf-8, any and struct columns,
   and any column carrying a validity bitmap, refuse with a typed
   ex-info."
  ([h]
   (let [ctx (handle-ctx h) off (handle-off h)]
     (when-not (== (tag-at ctx off) 0x23)
       (throw (ex-info "flat chunk: not a column node" {:type ::not-a-column :tag (tag-at ctx off)})))
     (column-typed-array ctx (col-parts ctx off))))
  ([h field]
   (let [ctx (handle-ctx h) off (handle-off h)]
     (when-not (== (tag-at ctx off) 0x26)
       (throw (ex-info "flat chunk: not a batch node" {:type ::not-a-batch :tag (tag-at ctx off)})))
     (let [bp (batch-parts ctx off) sh (nth (.-shapes ctx) (:shape bp)) ks (:ks sh)
           i (loop [i 0] (cond (== i (count ks)) -1
                               (= field (nth ks i)) i
                               :else (recur (inc i))))]
       (when (neg? i)
         (throw (ex-info "flat chunk: no such field" {:type ::no-field :field field})))
       (column-typed-array ctx (nth @(:cols bp) i))))))
))
