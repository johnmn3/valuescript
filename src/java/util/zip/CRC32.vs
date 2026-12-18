(ns java.util.zip.CRC32
  "java.util.zip.CRC32 — the JDK's CRC-32 checksum, bit for bit (IEEE 802.3: the reflected polynomial 0xEDB88320,
   initial value and final xor 0xFFFFFFFF; zlib's crc32). update(int b), update(byte[] b), update(byte[] b, int off,
   int len), getValue (the 32-bit value as a long, in [0, 2^32)) and reset follow the JDK's code: each update inverts
   the value, walks the bytes through the 256-entry table, and inverts it back.

   Clojure code reaches it as (java.util.zip.CRC32.): eve.crc32's :clj arm, the arm a ValueScript read selects, so
   eve.jlog's record checksums ran through it. MEASURED before (2026-12-03 1:14 AM ET, test/vs/eve_disk_jlog_test.vs
   under vs-eve-host on the pair ff7d2555465f66ff): `No matching ctor found for class java.util.zip.CRC32 taking 0
   args`, every journaled commit refused.

   The value is held unsigned, in [0, 2^32), as a long (a double until unit N; each helper is exact on
   both): a shift right by 8 is a quot by 256, and each xor is taken
   over the two operands' signed 32-bit forms (java.util.Date's -hash does the same) and brought back unsigned.

   The instance is mutable: {:vs-type \"java.util.zip.CRC32\" :state <atom value>}." {:vs/lang true}
  (:require [vs.interop :as i]))

(def -p32 4294967296)

(defn -s32 "u in [0, 2^32) as its signed 32-bit form" [u] (if (>= u 2147483648) (- u -p32) u))

(defn -u32 "a signed 32-bit s as its unsigned form" [s] (if (< s 0) (+ s -p32) s))

(defn -xor "a ^ b over two values in [0, 2^32)" [a b] (-u32 (bit-xor (-s32 a) (-s32 b))))

(def -table
  "the reflected polynomial's 256 entries, each in [0, 2^32)"
  (vec (for [n (range 256)]
         (loop [c n k 0]
           (if (< k 8)
             (recur (if (= 0 (mod c 2)) (quot c 2) (-xor 3988292384 (quot c 2))) (inc k))
             c)))))

(defn -walk
  "the JDK's update over bytes off .. off+len of byte array b from value crc -> the value after it"
  [crc b off len]
  (let [end (+ off len)]
    (loop [c (- 4294967295 crc) k off]
      (if (< k end)
        (recur (-xor (nth -table (bit-xor (mod c 256) (bit-and (aget b k) 255))) (quot c 256)) (inc k))
        (- 4294967295 c)))))

(defn -range!
  "the JDK's bounds check, then the walk into this's value"
  [this b off len]
  (when (or (< off 0) (< len 0) (> (+ off len) (alength b)))
    (i/throw! "java.lang.ArrayIndexOutOfBoundsException" nil))
  (swap! (get this :state) (fn [crc] (-walk crc b off len)))
  nil)

(defn -byte!
  "update(int b): the low 8 bits of b"
  [this x]
  (swap! (get this :state)
         (fn [crc] (let [c (- 4294967295 crc)]
                     (- 4294967295 (-xor (nth -table (bit-xor (mod c 256) (bit-and x 255))) (quot c 256))))))
  nil)

(i/register-class! "java.util.zip.CRC32"
  {:super "java.lang.Object"
   :interfaces ["java.util.zip.Checksum"]
   :ctor (fn [] (i/new-object "java.util.zip.CRC32" {:state (atom 0)}))
   :methods
   {"update"   (fn
                 ([this x] (if (number? x) (-byte! this x) (-range! this x 0 (alength x))))
                 ([this b off len] (-range! this b off len)))
    "getValue" (fn [this] (deref (get this :state)))
    "reset"    (fn [this] (reset! (get this :state) 0) nil)}})
