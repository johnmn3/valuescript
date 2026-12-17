(ns vs.tool.speed-probe
  "speed-probe <file> — THE SPEED GATE's fixed probe (toolchain/speed-gate; Act 4 G2, D4-11): the file's sha256, lowercase
   hex, by the per-byte `.vs` loop vs.toolchain.sha256 was before Act 4 U4.1 (626cfb8c15, byte for byte below the ns
   form) — a scalar loop on purpose: it times the code a builder emits for `.charCodeAt`, int arrays, bit ops and recur.
   The library itself now calls the kernel's sha256 row, which would time nothing of the builder's. Never change the body:
   two landings' gates compare the same program. MEASURED (U4.1, f581bf023): over 1,000,000 B, compiled by
   84f500c18547ac32 35.23 s, by the lineage builder 3a88fb7b77 4.63 s.

   Unit N (2026-12-12) re-spelled the body once, when the language-namespace marker left: the marked model's bit ops
   were 32-bit and its `(bit-or x 0)` an i32, the language's are 64-bit. A word is an i32 by `(int …)` (i32.wrap_i64),
   masked to its unsigned 32 bits before an unsigned shift or a rotation; the message's length is byte-count. The same
   digest (toolchain/speed-gate KNOWN), the same loops; its speed is not the old body's, so the landing that carries it
   re-calibrates the gate's BYTES.")

(def ^:private k-table
  (let [ks [1116352408 1899447441 -1245643825 -373957723 961987163 1508970993 -1841331548 -1424204075
            -670586216 310598401 607225278 1426881987 1925078388 -2132889090 -1680079193 -1046744716
            -459576895 -272742522 264347078 604807628 770255983 1249150122 1555081692 1996064986
            -1740746414 -1473132947 -1341970488 -1084653625 -958395405 -710438585 113926993 338241895
            666307205 773529912 1294757372 1396182291 1695183700 1986661051 -2117940946 -1838011259
            -1564481375 -1474664885 -1035236496 -949202525 -778901479 -694614492 -200395387 275423344
            430227734 506948616 659060556 883997877 958139571 1322822218 1537002063 1747873779
            1955562222 2024104815 -2067236844 -1933114872 -1866530822 -1538233109 -1090935817 -965641998]
        a (int-array 64)]
    (loop [i 0] (when (< i 64) (aset a i (nth ks i)) (recur (+ i 1))))
    a))

(def ^:private hex-digits "0123456789abcdef")

(defn- msg-byte
  "byte k of the padded message of s (n bytes, total padded length len)"
  [s n len k]
  (cond (< k n) (.charCodeAt s k)
        (= k n) 128
        (< k (- len 8)) 0
        :else (let [j (- k (- len 8))                         ; the bit length, big-endian, in the last 8 bytes:
                    x (if (< j 4) (quot n 536870912) (int (* n 8)))]   ; its high word, then its low word
                (bit-and (unsigned-bit-shift-right x (* 8 (- 3 (rem j 4)))) 255))))

(defn hex
  "the sha256 of the bytes of s, lowercase hex (FIPS 180-4 6.2.2): per 64-byte block the schedule W in an int array,
   the eight working words in one loop's bindings"
  [s]
  (let [n (vs.core/byte-count s) len (* 64 (quot (+ n 72) 64)) w (int-array 64) h (int-array 8)]
    (aset h 0 1779033703) (aset h 1 -1150833019) (aset h 2 1013904242) (aset h 3 -1521486534)
    (aset h 4 1359893119) (aset h 5 -1694144372) (aset h 6 528734635) (aset h 7 1541459225)
    (loop [base 0]
      (when (< base len)
        (if (<= (+ base 64) n)                                ; a block of the message: its bytes read inline
          (loop [t 0]
            (when (< t 16)
              (let [p (+ base (* 4 t))]
                (aset w t (int (bit-or (bit-or (bit-shift-left (.charCodeAt s p) 24) (bit-shift-left (.charCodeAt s (+ p 1)) 16))
                                       (bit-or (bit-shift-left (.charCodeAt s (+ p 2)) 8) (.charCodeAt s (+ p 3)))))))
              (recur (+ t 1))))
          (loop [t 0]                                         ; a block of the padding
            (when (< t 16)
              (let [p (+ base (* 4 t))]
                (aset w t (int (bit-or (bit-or (bit-shift-left (msg-byte s n len p) 24) (bit-shift-left (msg-byte s n len (+ p 1)) 16))
                                       (bit-or (bit-shift-left (msg-byte s n len (+ p 2)) 8) (msg-byte s n len (+ p 3)))))))
              (recur (+ t 1)))))
        (loop [t 16]
          (when (< t 64)
            (let [x (bit-and (aget w (- t 15)) 4294967295) y (bit-and (aget w (- t 2)) 4294967295)
                  s0 (int (bit-xor (bit-xor (bit-or (unsigned-bit-shift-right x 7) (bit-shift-left x 25))
                                            (bit-or (unsigned-bit-shift-right x 18) (bit-shift-left x 14)))
                                   (unsigned-bit-shift-right x 3)))
                  s1 (int (bit-xor (bit-xor (bit-or (unsigned-bit-shift-right y 17) (bit-shift-left y 15))
                                            (bit-or (unsigned-bit-shift-right y 19) (bit-shift-left y 13)))
                                   (unsigned-bit-shift-right y 10)))]
              (aset w t (int (+ (+ (aget w (- t 16)) s0) (+ (aget w (- t 7)) s1)))))
            (recur (+ t 1))))
        (loop [t 0 a (aget h 0) b (aget h 1) c (aget h 2) d (aget h 3) e (aget h 4) f (aget h 5) g (aget h 6) hh (aget h 7)]
          (if (< t 64)
            (let [eu (bit-and e 4294967295) au (bit-and a 4294967295)
                  s1 (int (bit-xor (bit-xor (bit-or (unsigned-bit-shift-right eu 6) (bit-shift-left eu 26))
                                            (bit-or (unsigned-bit-shift-right eu 11) (bit-shift-left eu 21)))
                                   (bit-or (unsigned-bit-shift-right eu 25) (bit-shift-left eu 7))))
                  ch (bit-xor (bit-and e f) (bit-and (bit-xor e -1) g))
                  t1 (int (+ (+ (+ hh s1) (+ ch (aget k-table t))) (aget w t)))
                  s0 (int (bit-xor (bit-xor (bit-or (unsigned-bit-shift-right au 2) (bit-shift-left au 30))
                                            (bit-or (unsigned-bit-shift-right au 13) (bit-shift-left au 19)))
                                   (bit-or (unsigned-bit-shift-right au 22) (bit-shift-left au 10))))
                  mj (bit-xor (bit-xor (bit-and a b) (bit-and a c)) (bit-and b c))
                  t2 (int (+ s0 mj))]
              (recur (+ t 1) (int (+ t1 t2)) a b c (int (+ d t1)) e f g))
            (do (aset h 0 (int (+ (aget h 0) a))) (aset h 1 (int (+ (aget h 1) b)))
                (aset h 2 (int (+ (aget h 2) c))) (aset h 3 (int (+ (aget h 3) d)))
                (aset h 4 (int (+ (aget h 4) e))) (aset h 5 (int (+ (aget h 5) f)))
                (aset h 6 (int (+ (aget h 6) g))) (aset h 7 (int (+ (aget h 7) hh))))))
        (recur (+ base 64))))
    (let [out (make-array 64)]
      (loop [i 0]
        (when (< i 64)
          (let [x (unsigned-bit-shift-right (aget h (quot i 8)) (* 4 (- 7 (rem i 8))))]
            (aset out i (subs hex-digits (bit-and x 15) (+ (bit-and x 15) 1))))
          (recur (+ i 1))))
      (apply str out))))

(println (hex (slurp (first *command-line-args*))))
