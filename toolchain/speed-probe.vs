(ns vs.tool.speed-probe
  "speed-probe <file> — THE SPEED GATE's fixed probe (toolchain/speed-gate; Act 4 G2, D4-11): the file's sha256, lowercase
   hex, by the per-byte `.vs` loop vs.toolchain.sha256 was before Act 4 U4.1 (626cfb8c15, byte for byte below the ns
   form) — a scalar loop on purpose: it times the code a builder emits for `.charCodeAt`, int arrays, bit ops and recur.
   The library itself now calls the kernel's sha256 row, which would time nothing of the builder's. Never change the body:
   two landings' gates compare the same program. MEASURED (U4.1, f581bf023): over 1,000,000 B, compiled by
   84f500c18547ac32 35.23 s, by the lineage builder 3a88fb7b77 4.63 s. K6 (2026-12-05): the body was ported to the Clojure
   model (a user namespace: 64-bit bit ops, overflow-checked longs) with its 32-bit words made explicit (`rotr`, `u32`,
   `unchecked-int`) and the same digest, so a baseline recorded before the port timed a different program.")

(defn- u32 "x as an unsigned 32-bit word" [x] (bit-and x 0xffffffff))

(defn- rotr "the 32-bit word x rotated right by n, unsigned" [x n]
  (bit-and (bit-or (unsigned-bit-shift-right (u32 x) n) (bit-shift-left x (- 32 n))) 0xffffffff))

(def ^:private k-table
  (let [ks [1116352408 1899447441 -1245643825 -373957723 961987163 1508970993 -1841331548 -1424204075
            -670586216 310598401 607225278 1426881987 1925078388 -2132889090 -1680079193 -1046744716
            -459576895 -272742522 264347078 604807628 770255983 1249150122 1555081692 1996064986
            -1740746414 -1473132947 -1341970488 -1084653625 -958395405 -710438585 113926993 338241895
            666307205 773529912 1294757372 1396182291 1695183700 1986661051 -2117940946 -1838011259
            -1564481375 -1474664885 -1035236496 -949202525 -778901479 -694614492 -200395387 275423344
            430227734 506948616 659060556 883997877 958139571 1322822218 1537002063 1747873779
            1955562222 2024104815 -2067236844 -1933114872 -1866530822 -1538233109 -1090935817 -965641998]
        a (vs.core/int-array 64)]
    (loop [i 0] (when (< i 64) (vs.core/aset a i (nth ks i)) (recur (+ i 1))))
    a))

(def ^:private hex-digits "0123456789abcdef")

(defn- msg-byte
  "byte k of the padded message of s (n bytes, total padded length len)"
  [s n len k]
  (cond (< k n) (.charCodeAt s k)
        (= k n) 128
        (< k (- len 8)) 0
        :else (let [j (- k (- len 8))                         ; the bit length, big-endian, in the last 8 bytes:
                    x (if (< j 4) (quot n 536870912) (u32 (* n 8)))]   ; its high word, then its low word
                (bit-and (unsigned-bit-shift-right x (* 8 (- 3 (rem j 4)))) 255))))

(defn hex
  "the sha256 of the bytes of s, lowercase hex (FIPS 180-4 6.2.2): per 64-byte block the schedule W in an int array,
   the eight working words in one loop's bindings"
  [s]
  (let [n (.-length s) len (* 64 (quot (+ n 72) 64)) w (vs.core/int-array 64) h (vs.core/int-array 8)]
    (vs.core/aset h 0 1779033703) (vs.core/aset h 1 -1150833019) (vs.core/aset h 2 1013904242) (vs.core/aset h 3 -1521486534)
    (vs.core/aset h 4 1359893119) (vs.core/aset h 5 -1694144372) (vs.core/aset h 6 528734635) (vs.core/aset h 7 1541459225)
    (loop [base 0]
      (when (< base len)
        (if (<= (+ base 64) n)                                ; a block of the message: its bytes read inline
          (loop [t 0]
            (when (< t 16)
              (let [p (+ base (* 4 t))]
                (vs.core/aset w t (unchecked-int (bit-or (bit-or (bit-shift-left (.charCodeAt s p) 24) (bit-shift-left (.charCodeAt s (+ p 1)) 16))
                                                 (bit-or (bit-shift-left (.charCodeAt s (+ p 2)) 8) (.charCodeAt s (+ p 3)))))))
              (recur (+ t 1))))
          (loop [t 0]                                         ; a block of the padding
            (when (< t 16)
              (let [p (+ base (* 4 t))]
                (vs.core/aset w t (unchecked-int (bit-or (bit-or (bit-shift-left (msg-byte s n len p) 24) (bit-shift-left (msg-byte s n len (+ p 1)) 16))
                                                 (bit-or (bit-shift-left (msg-byte s n len (+ p 2)) 8) (msg-byte s n len (+ p 3)))))))
              (recur (+ t 1)))))
        (loop [t 16]
          (when (< t 64)
            (let [x (vs.core/aget w (- t 15)) y (vs.core/aget w (- t 2))
                  s0 (bit-xor (bit-xor (rotr x 7) (rotr x 18)) (unsigned-bit-shift-right (u32 x) 3))
                  s1 (bit-xor (bit-xor (rotr y 17) (rotr y 19)) (unsigned-bit-shift-right (u32 y) 10))]
              (vs.core/aset w t (unchecked-int (+ (+ (vs.core/aget w (- t 16)) s0) (+ (vs.core/aget w (- t 7)) s1)))))
            (recur (+ t 1))))
        (loop [t 0 a (vs.core/aget h 0) b (vs.core/aget h 1) c (vs.core/aget h 2) d (vs.core/aget h 3) e (vs.core/aget h 4) f (vs.core/aget h 5) g (vs.core/aget h 6) hh (vs.core/aget h 7)]
          (if (< t 64)
            (let [s1 (bit-xor (bit-xor (rotr e 6) (rotr e 11)) (rotr e 25))
                  ch (bit-xor (bit-and e f) (bit-and (bit-xor e -1) g))
                  t1 (unchecked-int (+ (+ (+ hh s1) (+ ch (vs.core/aget k-table t))) (vs.core/aget w t)))
                  s0 (bit-xor (bit-xor (rotr a 2) (rotr a 13)) (rotr a 22))
                  mj (bit-xor (bit-xor (bit-and a b) (bit-and a c)) (bit-and b c))
                  t2 (unchecked-int (+ s0 mj))]
              (recur (+ t 1) (unchecked-int (+ t1 t2)) a b c (unchecked-int (+ d t1)) e f g))
            (do (vs.core/aset h 0 (unchecked-int (+ (vs.core/aget h 0) a))) (vs.core/aset h 1 (unchecked-int (+ (vs.core/aget h 1) b)))
                (vs.core/aset h 2 (unchecked-int (+ (vs.core/aget h 2) c))) (vs.core/aset h 3 (unchecked-int (+ (vs.core/aget h 3) d)))
                (vs.core/aset h 4 (unchecked-int (+ (vs.core/aget h 4) e))) (vs.core/aset h 5 (unchecked-int (+ (vs.core/aget h 5) f)))
                (vs.core/aset h 6 (unchecked-int (+ (vs.core/aget h 6) g))) (vs.core/aset h 7 (unchecked-int (+ (vs.core/aget h 7) hh))))))
        (recur (+ base 64))))
    (let [out (vs.core/make-array 64)]
      (loop [i 0]
        (when (< i 64)
          (let [x (unsigned-bit-shift-right (u32 (vs.core/aget h (quot i 8))) (* 4 (- 7 (rem i 8))))]
            (vs.core/aset out i (subs hex-digits (bit-and x 15) (+ (bit-and x 15) 1))))
          (recur (+ i 1))))
      (apply str out))))

(println (hex (slurp (first *command-line-args*))))
