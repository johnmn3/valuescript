(ns vs.toolchain.invs-engine
  "vs.toolchain.invs-engine — the in-VS execution point's engine for COMPILED legs (W7, IMPL-PLAN §3.7 / §5 W7-C):
   a WebAssembly core-module interpreter written in ValueScript, run in-guest. It extends the stand-in engine of
   vs.toolchain.invs-runner (the MVP i32 slice) to the module `bin/vs compile` links: i32 / i64 / f64 (and the f32
   conversions), linear memory with passive data (memory.init / data.drop / memory.copy / memory.fill / grow),
   the threads proposal's atomics (one thread: plain loads, stores and read-modify-writes), the exception-handling
   proposal's try_table / throw (catch and catch_all), call_indirect over the funcref table, globals, br_table.
   An opcode outside that surface is refused BY NAME (:invs-engine/unsupported-op), never guessed.

   The host is the runner's: every wasi_snapshot_preview1 import a leg calls goes first through (:gate host),
   which the runner builds from the leg's grant (a call the grant does not cover is refused by name), then to the
   host map's effects (:write :read :clock :random :args :env). The engine itself has no effects.

   Not a language-marked namespace: a compiled leg's i64 arithmetic is 64-bit two's complement, which the language
   namespaces' number rows do not carry (their bitwise ops are 32-bit). i32 values are kept as signed longs,
   i64 as longs, f64 as doubles, f32 as doubles rounded to binary32.

   Representation (MEASURED on this box under wasmtime 45: an array slot read ~0.5 us, a write ~0.7 us, a string
   byte read ~40 ns, a static call a few ns, a closure call ~1 us, `case` linear at ~0.2 us an arm — so dispatch
   is a tree of `if`s and the top of the operand stack lives in a loop variable):
     memory   one object array of 32-bit words (signed), byte ops through shifts; bytes past the end trap
     stack    one object array: a frame's locals at fp, its operands above them; the top operand is the loop's t
     control  one object array of packed labels: target pc | height << 21 | arity << 41 | kind << 47
              (kind 0 block/if, 1 loop, 2 try_table); a function's own label sits at its control base
     code     executed in place from the module bytes; a function's block ends, elses and try_table catches are
              found once, on its first call"
  (:require [vs.toolchain.bytes :as b]))

;; ── numbers ──────────────────────────────────────────────────────────────────────────────────────────────

(defn- w32 [x] (let [y (bit-and x 4294967295)] (if (> y 2147483647) (- y 4294967296) y)))
(defn- u32 [x] (bit-and x 4294967295))
(defn- b2i [b] (if b 1 0))

(defn- fail [type msg data] (throw (ex-info msg (assoc data :type type))))
(defn- trap [msg] (throw (ex-info (str "wasm trap: " msg) {:type :invs-engine/trap :trap msg})))
(defn- unsupported [what] (fail :invs-engine/unsupported-op (str "invs-engine: " what " is outside the engine") {:op what}))

(defn- nan? [d] (not (or (< d 1.0) (>= d 1.0))))
(defn- neg-zero? [d] (and (zero? d) (= "-0.0" (str d))))

(declare rint-d sget sput! zero-leaf wr8! ld32 st32!)

(defn- pow2-table
  "2^k for k in [-1074, 1023], at index k + 1074 (each exact)"
  []
  (let [a (make-array 2098)]
    (aset a 1074 1.0)
    (loop [k 1] (when (<= k 1023) (aset a (+ 1074 k) (* 2.0 (aget a (+ 1073 k)))) (recur (inc k))))
    (loop [k -1] (when (>= k -1074) (aset a (+ 1074 k) (/ (aget a (+ 1075 k)) 2.0)) (recur (dec k))))
    a))

(defn- p2-index
  "the largest index i with P[i] <= a, for a finite a > 0"
  [P a]
  (loop [lo 0 hi 2097]
    (if (>= lo hi) lo
        (let [mid (quot (+ lo hi 1) 2)] (if (<= (aget P mid) a) (recur mid hi) (recur lo (dec mid)))))))

(defn- bits->f64 [P n]
  (let [e (bit-and (unsigned-bit-shift-right n 52) 2047)
        m (bit-and n 4503599627370495)
        v (cond (= e 2047) (if (zero? m) ##Inf ##NaN)
                (zero? e) (* (double m) (aget P 0))
                :else (* (double (+ m 4503599627370496)) (aget P (dec e))))]
    (if (neg? n) (* -1.0 v) v)))

(defn- f64->bits [P d]
  (if (nan? d)
    9221120237041090560
    (let [neg (or (< d 0.0) (neg-zero? d))
          a (if (< d 0.0) (- 0.0 d) d)
          b (cond (zero? a) 0
                  (> a 1.7976931348623157E308) 9218868437227405312
                  :else (let [k (p2-index P a)]
                          (if (< k 52)
                            (long (/ a (aget P 0)))
                            (bit-or (bit-shift-left (- k 51) 52)
                                    (long (* (- (/ a (aget P k)) 1.0) 4503599627370496.0))))))]
      (if neg (bit-or b -9223372036854775808) b))))

(defn- f32r
  "x rounded to binary32 (ties to even), as a double"
  [P x]
  (if (or (nan? x) (zero? x) (> x 1.7976931348623157E308) (< x -1.7976931348623157E308))
    x
    (let [a (if (< x 0.0) (- 0.0 x) x)
          r (if (>= a 3.4028235677973366E38)
              ##Inf
              (let [e2 (- (p2-index P a) 1074)
                    q (aget P (+ 1074 (if (< e2 -126) -149 (- e2 23))))]
                (* (rint-d (/ a q)) q)))]
      (if (< x 0.0) (* -1.0 r) r))))

(defn- bits->f32 [P n]
  (let [n (u32 n)
        e (bit-and (unsigned-bit-shift-right n 23) 255)
        m (bit-and n 8388607)
        v (cond (= e 255) (if (zero? m) ##Inf ##NaN)
                (zero? e) (* (double m) (aget P (+ 1074 -149)))
                :else (* (double (+ m 8388608)) (aget P (+ 1074 (- e 150)))))]
    (if (> n 2147483647) (* -1.0 v) v)))

(defn- f32->bits [P d]
  (if (nan? d)
    2143289344
    (let [neg (or (< d 0.0) (neg-zero? d))
          a (if (< d 0.0) (- 0.0 d) d)
          b (cond (zero? a) 0
                  (> a 3.4028234663852886E38) 2139095040
                  :else (let [k (- (p2-index P a) 1074)]
                          (if (< k -126)
                            (long (/ a (aget P (+ 1074 -149))))
                            (bit-or (bit-shift-left (+ k 127) 23)
                                    (long (* (- (/ a (aget P (+ 1074 k))) 1.0) 8388608.0))))))]
      (w32 (if neg (bit-or b 2147483648) b)))))

(defn- clz32 [x] (let [u (u32 x)] (if (zero? u) 32 (loop [n 0 v u] (if (> v 2147483647) n (recur (inc n) (bit-shift-left v 1)))))))
(defn- ctz32 [x] (let [u (u32 x)] (if (zero? u) 32 (loop [n 0 v u] (if (= 1 (bit-and v 1)) n (recur (inc n) (unsigned-bit-shift-right v 1)))))))
(defn- pop32 [x] (loop [n 0 v (u32 x)] (if (zero? v) n (recur (+ n (bit-and v 1)) (unsigned-bit-shift-right v 1)))))
(defn- clz64 [x] (if (zero? x) 64 (loop [n 0 v x] (if (neg? v) n (recur (inc n) (bit-shift-left v 1))))))
(defn- ctz64 [x] (if (zero? x) 64 (loop [n 0 v x] (if (= 1 (bit-and v 1)) n (recur (inc n) (unsigned-bit-shift-right v 1))))))
(defn- pop64 [x] (loop [n 0 v x] (if (zero? v) n (recur (+ n (bit-and v 1)) (unsigned-bit-shift-right v 1)))))

(defn- ult64 [a b] (< (bit-xor a -9223372036854775808) (bit-xor b -9223372036854775808)))

(defn- udiv64 [a b]
  (cond (zero? b) (trap "integer divide by zero")
        (neg? b) (if (ult64 a b) 0 1)
        (>= a 0) (quot a b)
        :else (let [q (bit-shift-left (quot (unsigned-bit-shift-right a 1) b) 1)
                    r (unchecked-subtract a (unchecked-multiply q b))]
                (if (ult64 r b) q (inc q)))))

(defn- urem64 [a b] (unchecked-subtract a (unchecked-multiply (udiv64 a b) b)))

(defn- rotl32 [a b] (let [k (bit-and b 31) u (u32 a)] (w32 (bit-or (bit-shift-left u k) (unsigned-bit-shift-right u (- 32 k))))))
(defn- rotr32 [a b] (let [k (bit-and b 31) u (u32 a)] (w32 (bit-or (unsigned-bit-shift-right u k) (bit-shift-left u (- 32 k))))))
(defn- rotl64 [a b] (let [k (bit-and b 63)] (if (zero? k) a (bit-or (bit-shift-left a k) (unsigned-bit-shift-right a (- 64 k))))))
(defn- rotr64 [a b] (let [k (bit-and b 63)] (if (zero? k) a (bit-or (unsigned-bit-shift-right a k) (bit-shift-left a (- 64 k))))))

(defn- floor-d [a] (if (zero? a) a (let [d (double (long a))] (if (> d a) (- d 1.0) d))))
(defn- ceil-d [a] (if (zero? a) a (let [d (double (long a))] (if (< d a) (+ d 1.0) d))))
(defn- rint-d [a]
  (let [fl (floor-d a) df (- a fl)]
    (cond (> df 0.5) (+ fl 1.0) (< df 0.5) fl
          :else (if (zero? (bit-and (long fl) 1)) fl (+ fl 1.0)))))
(defn- sqrt-d [a]
  (if (or (zero? a) (nan? a) (> a 1.7976931348623157E308)) a
      (loop [x (if (> a 1.0) (/ a 2.0) 1.0) i 0]
        (let [y (* 0.5 (+ x (/ a x)))] (if (or (= y x) (> i 2000)) y (recur y (inc i)))))))

(defn- fmin [a b]
  (cond (nan? a) a (nan? b) b
        (and (zero? a) (zero? b)) (if (or (neg-zero? a) (neg-zero? b)) -0.0 0.0)
        (< a b) a :else b))
(defn- fmax [a b]
  (cond (nan? a) a (nan? b) b
        (and (zero? a) (zero? b)) (if (and (neg-zero? a) (neg-zero? b)) -0.0 0.0)
        (> a b) a :else b))
(defn- fdiv [a b]
  (if (zero? b)
    (cond (or (nan? a) (zero? a)) ##NaN
          (= (neg-zero? b) (< a 0.0)) ##Inf
          :else ##-Inf)
    (/ a b)))
(defn- ftrunc [a] (if (or (nan? a) (> a 4503599627370496.0) (< a -4503599627370496.0)) a (let [r (if (< a 0.0) (ceil-d a) (floor-d a))] (if (and (zero? r) (< a 0.0)) -0.0 r))))
(defn- fceil [a] (if (or (nan? a) (> a 4503599627370496.0) (< a -4503599627370496.0)) a (let [r (ceil-d a)] (if (and (zero? r) (< a 0.0)) -0.0 r))))
(defn- ffloor [a] (if (or (nan? a) (> a 4503599627370496.0) (< a -4503599627370496.0)) a (floor-d a)))
(defn- fnearest [a] (if (or (nan? a) (> a 4503599627370496.0) (< a -4503599627370496.0)) a (let [r (rint-d a)] (if (and (zero? r) (< a 0.0)) -0.0 r))))
(defn- fabs [a] (if (or (< a 0.0) (neg-zero? a)) (* -1.0 a) a))
(defn- fsqrt [a] (if (< a 0.0) ##NaN (sqrt-d a)))

(defn- trunc-check [a lo hi]
  (cond (nan? a) (trap "invalid conversion to integer")
        (or (<= a lo) (>= a hi)) (trap "integer overflow")
        :else (long (ftrunc a))))

(defn- trunc-sat [a lo hi lov hiv]
  (cond (nan? a) 0 (<= a lo) lov (>= a hi) hiv :else (long (ftrunc a))))

(defn- u64->f64 [a]
  (if (>= a 0) (double a)
      (* 2.0 (double (bit-or (unsigned-bit-shift-right a 1) (bit-and a 1))))))

(defn- f64->u64 [a]
  (if (>= a 9.223372036854775808E18)
    (unchecked-add (long (- a 9.223372036854775808E18)) -9223372036854775808)
    (long a)))

(defn- trunc-u64 [a]
  (cond (nan? a) (trap "invalid conversion to integer")
        (or (<= a -1.0) (>= a 1.8446744073709551616E19)) (trap "integer overflow")
        :else (f64->u64 (ftrunc a))))

(defn- sat-u64 [a] (cond (nan? a) 0 (<= a -1.0) 0 (>= a 1.8446744073709551616E19) -1 :else (f64->u64 (ftrunc a))))

(defn- num1
  "a unary numeric opcode applied to a"
  [P op a]
  (if (< op 0x99)
    (cond (= op 0x45) (b2i (zero? a))
          (= op 0x50) (b2i (zero? a))
          (= op 0x67) (clz32 a) (= op 0x68) (ctz32 a) (= op 0x69) (pop32 a)
          (= op 0x79) (clz64 a) (= op 0x7a) (ctz64 a) (= op 0x7b) (pop64 a)
          (= op 0x8b) (fabs a) (= op 0x8c) (* -1.0 a) (= op 0x8d) (fceil a) (= op 0x8e) (ffloor a)
          (= op 0x8f) (ftrunc a) (= op 0x90) (fnearest a) (= op 0x91) (f32r P (fsqrt a))
          :else (unsupported (str "opcode " op)))
    (if (< op 0xb0)
      (cond (= op 0x99) (fabs a) (= op 0x9a) (* -1.0 a) (= op 0x9b) (fceil a) (= op 0x9c) (ffloor a)
            (= op 0x9d) (ftrunc a) (= op 0x9e) (fnearest a) (= op 0x9f) (fsqrt a)
            (= op 0xa7) (w32 a)
            (= op 0xa8) (trunc-check a -2147483649.0 2147483648.0)
            (= op 0xa9) (w32 (trunc-check a -1.0 4294967296.0))
            (= op 0xaa) (trunc-check a -2147483649.0 2147483648.0)
            (= op 0xab) (w32 (trunc-check a -1.0 4294967296.0))
            (= op 0xac) a
            (= op 0xad) (u32 a)
            (= op 0xae) (trunc-check a -9.223372036854777856E18 9.223372036854775808E18)
            (= op 0xaf) (trunc-u64 a)
            :else (unsupported (str "opcode " op)))
      (cond (= op 0xb0) (trunc-check a -9.223372036854777856E18 9.223372036854775808E18)
            (= op 0xb1) (trunc-u64 a)
            (= op 0xb2) (f32r P (double a)) (= op 0xb3) (f32r P (double (u32 a)))
            (= op 0xb4) (f32r P (double a)) (= op 0xb5) (f32r P (u64->f64 a))
            (= op 0xb6) (f32r P a)
            (= op 0xb7) (double a) (= op 0xb8) (double (u32 a))
            (= op 0xb9) (double a) (= op 0xba) (u64->f64 a)
            (= op 0xbb) a
            (= op 0xbc) (f32->bits P a) (= op 0xbd) (f64->bits P a)
            (= op 0xbe) (bits->f32 P a) (= op 0xbf) (bits->f64 P a)
            (= op 0xc0) (let [v (bit-and a 255)] (if (> v 127) (- v 256) v))
            (= op 0xc1) (let [v (bit-and a 65535)] (if (> v 32767) (- v 65536) v))
            (= op 0xc2) (let [v (bit-and a 255)] (if (> v 127) (- v 256) v))
            (= op 0xc3) (let [v (bit-and a 65535)] (if (> v 32767) (- v 65536) v))
            (= op 0xc4) (w32 a)
            :else (unsupported (str "opcode " op))))))

(defn- sat1
  "0xfc 0..7, the saturating truncations"
  [sub a]
  (cond (= sub 0) (trunc-sat a -2147483649.0 2147483648.0 -2147483648 2147483647)
        (= sub 1) (w32 (trunc-sat a -1.0 4294967296.0 0 4294967295))
        (= sub 2) (trunc-sat a -2147483649.0 2147483648.0 -2147483648 2147483647)
        (= sub 3) (w32 (trunc-sat a -1.0 4294967296.0 0 4294967295))
        (= sub 4) (trunc-sat a -9.223372036854777856E18 9.223372036854775808E18 -9223372036854775808 9223372036854775807)
        (= sub 5) (sat-u64 a)
        (= sub 6) (trunc-sat a -9.223372036854777856E18 9.223372036854775808E18 -9223372036854775808 9223372036854775807)
        :else (sat-u64 a)))

(defn- i32bin [op a b]
  (if (< op 0x6a)
    (cond (= op 0x46) (b2i (= a b)) (= op 0x47) (b2i (not= a b))
          (= op 0x48) (b2i (< a b)) (= op 0x49) (b2i (< (u32 a) (u32 b)))
          (= op 0x4a) (b2i (> a b)) (= op 0x4b) (b2i (> (u32 a) (u32 b)))
          (= op 0x4c) (b2i (<= a b)) (= op 0x4d) (b2i (<= (u32 a) (u32 b)))
          (= op 0x4e) (b2i (>= a b)) :else (b2i (>= (u32 a) (u32 b))))
    (if (< op 0x71)
      (cond (= op 0x6a) (w32 (+ a b)) (= op 0x6b) (w32 (- a b)) (= op 0x6c) (w32 (* a b))
            (= op 0x6d) (cond (zero? b) (trap "integer divide by zero")
                              (and (= a -2147483648) (= b -1)) (trap "integer overflow")
                              :else (quot a b))
            (= op 0x6e) (if (zero? b) (trap "integer divide by zero") (w32 (quot (u32 a) (u32 b))))
            (= op 0x6f) (if (zero? b) (trap "integer divide by zero") (rem a b))
            :else (if (zero? b) (trap "integer divide by zero") (w32 (rem (u32 a) (u32 b)))))
      (cond (= op 0x71) (bit-and a b) (= op 0x72) (bit-or a b) (= op 0x73) (bit-xor a b)
            (= op 0x74) (w32 (bit-shift-left a (bit-and b 31)))
            (= op 0x75) (bit-shift-right a (bit-and b 31))
            (= op 0x76) (w32 (unsigned-bit-shift-right (u32 a) (bit-and b 31)))
            (= op 0x77) (rotl32 a b)
            :else (rotr32 a b)))))

(defn- i64bin [op a b]
  (if (< op 0x7c)
    (cond (= op 0x51) (b2i (= a b)) (= op 0x52) (b2i (not= a b))
          (= op 0x53) (b2i (< a b)) (= op 0x54) (b2i (ult64 a b))
          (= op 0x55) (b2i (> a b)) (= op 0x56) (b2i (ult64 b a))
          (= op 0x57) (b2i (<= a b)) (= op 0x58) (b2i (not (ult64 b a)))
          (= op 0x59) (b2i (>= a b)) :else (b2i (not (ult64 a b))))
    (cond (= op 0x7c) (unchecked-add a b) (= op 0x7d) (unchecked-subtract a b) (= op 0x7e) (unchecked-multiply a b)
          (= op 0x7f) (cond (zero? b) (trap "integer divide by zero")
                            (and (= a -9223372036854775808) (= b -1)) (trap "integer overflow")
                            :else (quot a b))
          (= op 0x80) (udiv64 a b)
          (= op 0x81) (cond (zero? b) (trap "integer divide by zero") (= b -1) 0 :else (rem a b))
          (= op 0x82) (urem64 a b)
          (= op 0x83) (bit-and a b) (= op 0x84) (bit-or a b) (= op 0x85) (bit-xor a b)
          (= op 0x86) (bit-shift-left a (bit-and b 63))
          (= op 0x87) (bit-shift-right a (bit-and b 63))
          (= op 0x88) (unsigned-bit-shift-right a (bit-and b 63))
          (= op 0x89) (rotl64 a b)
          :else (rotr64 a b))))

(defn- fbin [P op a b]
  (cond (= op 0x61) (b2i (and (<= a b) (>= a b))) (= op 0x62) (b2i (not (and (<= a b) (>= a b))))
        (= op 0x63) (b2i (< a b)) (= op 0x64) (b2i (> a b)) (= op 0x65) (b2i (<= a b)) (= op 0x66) (b2i (>= a b))
        (= op 0x5b) (b2i (and (<= a b) (>= a b))) (= op 0x5c) (b2i (not (and (<= a b) (>= a b))))
        (= op 0x5d) (b2i (< a b)) (= op 0x5e) (b2i (> a b)) (= op 0x5f) (b2i (<= a b)) (= op 0x60) (b2i (>= a b))
        (= op 0xa0) (+ a b) (= op 0xa1) (- a b) (= op 0xa2) (* a b) (= op 0xa3) (fdiv a b)
        (= op 0xa4) (fmin a b) (= op 0xa5) (fmax a b)
        (= op 0xa6) (if (or (< b 0.0) (neg-zero? b)) (* -1.0 (fabs a)) (fabs a))
        (= op 0x92) (f32r P (+ a b)) (= op 0x93) (f32r P (- a b)) (= op 0x94) (f32r P (* a b))
        (= op 0x95) (f32r P (fdiv a b)) (= op 0x96) (fmin a b) (= op 0x97) (fmax a b)
        (= op 0x98) (if (or (< b 0.0) (neg-zero? b)) (* -1.0 (fabs a)) (fabs a))
        :else (unsupported (str "opcode " op))))

(defn- num2 [P op a b]
  (cond (< op 0x51) (i32bin op a b)
        (< op 0x5b) (i64bin op a b)
        (< op 0x67) (fbin P op a b)
        (< op 0x79) (i32bin op a b)
        (< op 0x8b) (i64bin op a b)
        :else (fbin P op a b)))

(defn- unary-op? [op]
  (or (= op 0x45) (= op 0x50) (and (>= op 0x67) (<= op 0x69)) (and (>= op 0x79) (<= op 0x7b))
      (and (>= op 0x8b) (<= op 0x91)) (and (>= op 0x99) (<= op 0x9f)) (>= op 0xa7)))

;; ── bytes of the module ──────────────────────────────────────────────────────────────────────────────────

(defn- leb-end [s p] (loop [p p] (if (< (.charCodeAt s p) 128) (inc p) (recur (inc p)))))

(defn- uleb [s p]
  (loop [p p r 0 sh 0]
    (let [b (.charCodeAt s p) r (bit-or r (bit-shift-left (bit-and b 127) sh))]
      (if (< b 128) r (recur (inc p) r (+ sh 7))))))

(defn- sleb [s p]
  (loop [p p r 0 sh 0]
    (let [b (.charCodeAt s p) r (bit-or r (bit-shift-left (bit-and b 127) sh)) sh (+ sh 7)]
      (if (< b 128)
        (if (and (< sh 64) (not (zero? (bit-and b 64)))) (bit-or r (bit-shift-left -1 sh)) r)
        (recur (inc p) r sh)))))

(defn- le64 [s p]
  (loop [i 7 r 0] (if (< i 0) r (recur (dec i) (bit-or (bit-shift-left r 8) (.charCodeAt s (+ p i)))))))

(defn- le32 [s p]
  (w32 (bit-or (.charCodeAt s p) (bit-shift-left (.charCodeAt s (+ p 1)) 8)
               (bit-shift-left (.charCodeAt s (+ p 2)) 16) (bit-shift-left (.charCodeAt s (+ p 3)) 24))))

(defn- name-at [s p n] (apply str (map (fn [i] (char (.charCodeAt s (+ p i)))) (range n))))

(def ^:private op-names
  {0x06 "try (legacy)" 0x07 "catch (legacy)" 0x09 "rethrow (legacy)" 0x0a "throw_ref" 0x12 "return_call"
   0x13 "return_call_indirect" 0x14 "call_ref" 0x18 "delegate (legacy)" 0x19 "catch_all (legacy)"
   0x25 "table.get" 0x26 "table.set" 0xfd "the SIMD prefix 0xfd" 0xfb "the GC prefix 0xfb"})

(defn- op-name [op] (or (get op-names op) (str "opcode " op)))

(defn- imm-end
  "the position after the immediates of the instruction whose opcode op was read at p - 1"
  [s op p]
  (cond (or (= op 0x02) (= op 0x03) (= op 0x04)) (leb-end s p)
        (or (= op 0x0c) (= op 0x0d) (= op 0x10) (= op 0x08) (= op 0xd2)
            (and (>= op 0x20) (<= op 0x24))) (leb-end s p)
        (= op 0x0e) (let [n (uleb s p)] (loop [i 0 q (leb-end s p)] (if (> i n) q (recur (inc i) (leb-end s q)))))
        (= op 0x11) (leb-end s (leb-end s p))
        (and (>= op 0x28) (<= op 0x3e)) (leb-end s (leb-end s p))
        (or (= op 0x3f) (= op 0x40)) (leb-end s p)
        (= op 0x41) (leb-end s p)
        (= op 0x42) (leb-end s p)
        (= op 0x43) (+ p 4)
        (= op 0x44) (+ p 8)
        (= op 0xd0) (leb-end s p)
        (= op 0x1c) (let [n (uleb s p)] (+ (leb-end s p) n))
        (= op 0x1f) (let [q (leb-end s p) n (uleb s q)]
                      (loop [i 0 q (leb-end s q)]
                        (if (= i n) q
                            (let [k (.charCodeAt s q)]
                              (recur (inc i) (if (< k 2) (leb-end s (leb-end s (inc q))) (leb-end s (inc q))))))))
        (= op 0xfc) (let [sub (uleb s p) q (leb-end s p)]
                      (cond (< sub 8) q
                            (= sub 8) (leb-end s (leb-end s q))
                            (= sub 9) (leb-end s q)
                            (= sub 10) (leb-end s (leb-end s q))
                            (= sub 11) (leb-end s q)
                            :else (unsupported (str "0xfc " sub))))
        (= op 0xfe) (let [sub (uleb s p) q (leb-end s p)]
                      (if (= sub 3) (inc q) (leb-end s (leb-end s q))))
        (or (= op 0x00) (= op 0x01) (= op 0x05) (= op 0x0b) (= op 0x0f) (= op 0x1a) (= op 0x1b) (= op 0xd1)
            (and (>= op 0x45) (<= op 0xc4))) p
        :else (unsupported (op-name op))))

(defn- catches-at
  "the catch clauses of the try_table whose opcode is at pc: [[kind tag label] ...]"
  [s pc]
  (let [q (leb-end s (inc pc)) n (uleb s q)]
    (loop [i 0 q (leb-end s q) out []]
      (if (= i n) out
          (let [k (.charCodeAt s q)]
            (if (< k 2)
              (let [tag (uleb s (inc q)) q2 (leb-end s (inc q))]
                (recur (inc i) (leb-end s q2) (conj out [k tag (uleb s q2)])))
              (recur (inc i) (leb-end s (inc q)) (conj out [k -1 (uleb s (inc q))]))))))))

(defn- scan!
  "one pass over a body [cs, end): each block / loop / if / try_table start gets the position after its end
   (ends), each if its else (elses), each try_table end byte its catches (elses). -> true when it has try_table"
  [s cs end ends elses]
  (loop [p cs stk () tries false]
    (if (>= p end)
      tries
      (let [op (.charCodeAt s p) q (imm-end s op (inc p))]
        (cond (or (= op 0x02) (= op 0x03) (= op 0x04) (= op 0x1f)) (recur q (cons p stk) (or tries (= op 0x1f)))
              (= op 0x05) (do (aset elses (- (first stk) cs) p) (recur q stk tries))
              (= op 0x0b) (if (empty? stk)
                            (recur q stk tries)
                            (let [b (first stk)]
                              (aset ends (- b cs) q)
                              (when (= 0x1f (.charCodeAt s b)) (aset elses (- p cs) (catches-at s b)))
                              (recur q (rest stk) tries)))
              :else (recur q stk tries))))))

;; ── the module ───────────────────────────────────────────────────────────────────────────────────────────

(defn- sections [s n]
  (when-not (and (= 0 (.charCodeAt s 0)) (= 0x61 (.charCodeAt s 1)) (= 0x73 (.charCodeAt s 2)) (= 0x6d (.charCodeAt s 3)))
    (fail :invs-engine/not-a-module "invs-engine: not a WebAssembly module" {}))
  (loop [p 8 out {}]
    (if (>= p n) out
        (let [id (.charCodeAt s p) sz (uleb s (inc p)) c (leb-end s (inc p))]
          (recur (+ c sz) (if (= id 0) out (assoc out id c)))))))

(defn- const-expr [E s p]
  (let [op (.charCodeAt s p)]
    (cond (= op 0x41) (w32 (sleb s (inc p)))
          (= op 0x42) (sleb s (inc p))
          (= op 0x44) (bits->f64 (aget E 16) (le64 s (inc p)))
          (= op 0x43) (bits->f32 (aget E 16) (le32 s (inc p)))
          (= op 0x23) (sget (aget E 3) (aget E 25) (uleb s (inc p)))
          (= op 0xd0) nil
          (= op 0xd2) (uleb s (inc p))
          :else (unsupported (str "constant expression " (op-name op))))))


(defn instantiate
  "parse module bytes s (n bytes long) and build its instance under host -> the engine state E. host:
   {:gate (fn [import-name]) :write (fn [fd byte-vec] errno) :read (fn [fd n] byte-vec) :clock (fn [id] ns)
    :random (fn [n] byte-vec) :args [str ...] :env [\"K=V\" ...]}"
  [s n host]
  (let [E (make-array 28)
        BS (let [a (make-array 256)] (dotimes [k 256] (aset a k (b/byte-str k))) a)
        _ (aset E 24 BS)
        secs (sections s n)
        P (pow2-table)
        _ (aset E 16 P)
        ;; types
        tp (get secs 1)
        ntypes (if tp (uleb s tp) 0)
        tnp (make-array (max 1 ntypes)) tnr (make-array (max 1 ntypes)) tsig (make-array (max 1 ntypes))
        _ (loop [i 0 p (if tp (leb-end s tp) 0)]
            (when (< i ntypes)
              (when-not (= 0x60 (.charCodeAt s p)) (unsupported "a non-function type (GC proposal)"))
              (let [np (uleb s (inc p)) q (leb-end s (inc p))
                    ps (vec (map (fn [k] (.charCodeAt s (+ q k))) (range np)))
                    q (+ q np) nr (uleb s q) q2 (leb-end s q)
                    rs (vec (map (fn [k] (.charCodeAt s (+ q2 k))) (range nr)))]
                (aset tnp i np) (aset tnr i nr) (aset tsig i [ps rs])
                (recur (inc i) (+ q2 nr)))))
        ;; imports
        ip (get secs 2)
        nimports (if ip (uleb s ip) 0)
        imports (loop [i 0 p (if ip (leb-end s ip) 0) out []]
                  (if (= i nimports) out
                      (let [ml (uleb s p) p1 (leb-end s p) mo (name-at s p1 ml)
                            p2 (+ p1 ml) nl (uleb s p2) p3 (leb-end s p2) nm (name-at s p3 nl)
                            p4 (+ p3 nl) kind (.charCodeAt s p4)]
                        (when-not (= kind 0) (unsupported (str "a non-function import " mo " " nm)))
                        (recur (inc i) (leb-end s (inc p4)) (conj out [mo nm (uleb s (inc p4))])))))
        nimp (count imports)
        ;; functions
        fp (get secs 3)
        ndef (if fp (uleb s fp) 0)
        nf (+ nimp ndef)
        ftype (make-array (max 1 nf))
        _ (dotimes [i nimp] (aset ftype i (nth (nth imports i) 2)))
        _ (loop [i 0 p (if fp (leb-end s fp) 0)]
            (when (< i ndef) (aset ftype (+ nimp i) (uleb s p)) (recur (inc i) (leb-end s p))))
        ;; code
        cp (get secs 10)
        bstart (make-array (max 1 ndef)) bend (make-array (max 1 ndef))
        _ (loop [i 0 p (if cp (leb-end s cp) 0)]
            (when (< i ndef)
              (let [sz (uleb s p) b (leb-end s p)]
                (aset bstart i b) (aset bend i (+ b sz))
                (recur (inc i) (+ b sz)))))
        ;; memory
        mp (get secs 5)
        mflag (if mp (.charCodeAt s (leb-end s mp)) 0)
        mmin (if mp (uleb s (inc (leb-end s mp))) 0)
        mmax (if (and mp (= 1 (bit-and mflag 1))) (uleb s (leb-end s (inc (leb-end s mp)))) 65536)
        mem (zero-leaf BS (* mmin 65536))
        ;; tags
        gp (get secs 13)
        ntags (if gp (uleb s gp) 0)
        tags (loop [i 0 p (if gp (leb-end s gp) 0) out []]
               (if (= i ntags) out (recur (inc i) (leb-end s (inc p)) (conj out (uleb s (inc p))))))
        ;; data
        dp (get secs 11)
        ndata (if dp (uleb s dp) 0)
        dstart (make-array (max 1 ndata)) dlen (make-array (max 1 ndata))
        actives (loop [i 0 p (if dp (leb-end s dp) 0) out []]
                  (if (= i ndata) out
                      (let [fl (uleb s p) p1 (leb-end s p)]
                        (cond (= fl 1) (let [ln (uleb s p1) b (leb-end s p1)]
                                         (aset dstart i b) (aset dlen i ln) (recur (inc i) (+ b ln) out))
                              (or (= fl 0) (= fl 2))
                              (let [p1 (if (= fl 2) (leb-end s p1) p1)
                                    e (loop [q p1] (if (= 0x0b (.charCodeAt s q)) (inc q) (recur (imm-end s (.charCodeAt s q) (inc q)))))
                                    ln (uleb s e) b (leb-end s e)]
                                (aset dstart i b) (aset dlen i ln)
                                (recur (inc i) (+ b ln) (conj out [i p1])))
                              :else (unsupported (str "data segment flag " fl))))))
        st (zero-leaf BS (* 9 1000000)) sd (double-array 1000000)
        ctl (zero-leaf BS (* 7 500000))]
    (aset E 0 s) (aset E 1 mem) (aset E 2 (* mmin 65536)) (aset E 5 st) (aset E 6 ctl) (aset E 26 sd) (aset E 27 (* mmin 65536))
    (aset E 7 (make-array (max 1 nf))) (aset E 8 ftype) (aset E 9 tnp) (aset E 10 tnr) (aset E 11 nimp)
    (aset E 12 host) (aset E 13 imports) (aset E 14 dstart) (aset E 15 dlen) (aset E 17 tsig) (aset E 18 tags)
    (aset E 19 mmax) (aset E 20 bstart) (aset E 21 bend)
    ;; globals (an init may read an earlier global)
    (let [glp (get secs 6) ng (if glp (uleb s glp) 0) gl (zero-leaf BS (* 9 (max 1 ng))) gd (double-array (max 1 ng))]
      (aset E 3 gl) (aset E 25 gd)
      (loop [i 0 p (if glp (leb-end s glp) 0)]
        (when (< i ng)
          (let [e (+ p 2)]
            (sput! BS gl gd i (const-expr E s e))
            (recur (inc i) (loop [q e] (if (= 0x0b (.charCodeAt s q)) (inc q) (recur (imm-end s (.charCodeAt s q) (inc q))))))))))
    ;; table + active element segments
    (let [tbp (get secs 4)
          tmin (if tbp (let [q (inc (leb-end s tbp))] (uleb s (inc q))) 0)
          tbl (make-array (max 1 tmin))
          ep (get secs 9)
          ne (if ep (uleb s ep) 0)]
      (aset E 4 tbl) (aset E 22 tmin)
      (loop [i 0 p (if ep (leb-end s ep) 0)]
        (when (< i ne)
          (let [fl (uleb s p)]
            (when-not (= fl 0) (unsupported (str "element segment flag " fl)))
            (let [off (const-expr E s (inc p))
                  q (loop [q (inc p)] (if (= 0x0b (.charCodeAt s q)) (inc q) (recur (imm-end s (.charCodeAt s q) (inc q)))))
                  k (uleb s q)]
              (recur (inc i)
                     (loop [j 0 r (leb-end s q)]
                       (if (= j k) r
                           (do (when (>= (+ off j) tmin) (trap "out of bounds table access"))
                               (aset tbl (+ off j) (uleb s r)) (recur (inc j) (leb-end s r)))))))))))
    ;; active data segments
    (doseq [[i p1] actives]
      (let [off (u32 (const-expr E s p1))]
        (when (> (+ off (aget dlen i)) (aget E 2)) (trap "out of bounds memory access"))
        (dotimes [k (aget dlen i)]
          (wr8! BS mem (+ off k) (.charCodeAt s (+ (aget dstart i) k))))
        (aset dlen i 0)))
    ;; the start export
    (let [xp (get secs 7) nx (if xp (uleb s xp) 0)]
      (aset E 23 (loop [i 0 p (if xp (leb-end s xp) 0) out {}]
                   (if (= i nx) out
                       (let [ln (uleb s p) p1 (leb-end s p) nm (name-at s p1 ln) k (.charCodeAt s (+ p1 ln))]
                         (recur (inc i) (leb-end s (+ p1 ln 1)) (if (= k 0) (assoc out nm (uleb s (+ p1 ln 1))) out)))))))
    E))

;; ── memory ───────────────────────────────────────────────────────────────────────────────────────────────

;; Every mutable store is a string leaf (__vs-rt-strleaf / __vs-rt-strput / .charCodeAt): MEASURED here, an object
;; array's aset leaves a block in the slab per write that nothing frees (10M writes: +700 MB) and a typed array's
;; write costs ~1.7 us, while a leaf's byte read is ~40 ns and a byte put of a ready one-byte string ~60 ns.
;; Byte 0 of every leaf is left unused (a put at byte 0 leads the leaf, the runtime's lead rule).

(defn- rd8 [mem a] (.charCodeAt mem (inc a)))

(defn- wr8! [BS mem a v] (__vs-rt-strput mem (inc a) (aget BS (bit-and v 255))))

(defn- chk [msz a n] (when (or (< a 0) (> (+ a n) msz)) (trap "out of bounds memory access")))

(defn- ld32 [mem a]
  (let [p (inc a)]
    (w32 (bit-or (.charCodeAt mem p) (bit-shift-left (.charCodeAt mem (+ p 1)) 8)
                 (bit-shift-left (.charCodeAt mem (+ p 2)) 16) (bit-shift-left (.charCodeAt mem (+ p 3)) 24)))))

(defn- ld64 [mem a] (bit-or (u32 (ld32 mem a)) (bit-shift-left (ld32 mem (+ a 4)) 32)))

(defn- st32! [BS mem a v]
  (let [p (inc a)]
    (__vs-rt-strput mem p (aget BS (bit-and v 255)))
    (__vs-rt-strput mem (+ p 1) (aget BS (bit-and (bit-shift-right v 8) 255)))
    (__vs-rt-strput mem (+ p 2) (aget BS (bit-and (bit-shift-right v 16) 255)))
    (__vs-rt-strput mem (+ p 3) (aget BS (bit-and (bit-shift-right v 24) 255)))))

(defn- st64! [BS mem a v] (st32! BS mem a v) (st32! BS mem (+ a 4) (bit-shift-right v 32)))

;; operand / local / global slots: 9 bytes at 1 + 9i — a tag (0 i32, 1 f64 in the double array D, 2 i64, 3 null)
;; then the value's bytes, little-endian

(defn- sput! [BS S D i v]
  (let [b (+ 1 (* 9 i))]
    (cond (double? v) (do (__vs-rt-strput S b (aget BS 1)) (aset D i v))
          (nil? v) (__vs-rt-strput S b (aget BS 3))
          (and (< v 2147483648) (>= v -2147483648))
          (do (__vs-rt-strput S b (aget BS 0))
              (__vs-rt-strput S (+ b 1) (aget BS (bit-and v 255)))
              (__vs-rt-strput S (+ b 2) (aget BS (bit-and (bit-shift-right v 8) 255)))
              (__vs-rt-strput S (+ b 3) (aget BS (bit-and (bit-shift-right v 16) 255)))
              (__vs-rt-strput S (+ b 4) (aget BS (bit-and (bit-shift-right v 24) 255))))
          :else
          (do (__vs-rt-strput S b (aget BS 2))
              (loop [k 0] (when (< k 8) (__vs-rt-strput S (+ b 1 k) (aget BS (bit-and (bit-shift-right v (* 8 k)) 255))) (recur (inc k))))))))

(defn- sget [S D i]
  (let [b (+ 1 (* 9 i)) tg (.charCodeAt S b)]
    (cond (= tg 0) (w32 (bit-or (.charCodeAt S (+ b 1)) (bit-shift-left (.charCodeAt S (+ b 2)) 8)
                                (bit-shift-left (.charCodeAt S (+ b 3)) 16) (bit-shift-left (.charCodeAt S (+ b 4)) 24)))
          (= tg 1) (aget D i)
          (= tg 2) (loop [k 7 r 0] (if (< k 0) r (recur (dec k) (bit-or (bit-shift-left r 8) (.charCodeAt S (+ b 1 k))))))
          :else nil)))

;; control labels: 7 bytes at 1 + 7i (a label is below 2^49)
(defn- cput! [BS C i e]
  (let [b (+ 1 (* 7 i))]
    (loop [k 0] (when (< k 7) (__vs-rt-strput C (+ b k) (aget BS (bit-and (bit-shift-right e (* 8 k)) 255))) (recur (inc k))))))

(defn- cget [C i]
  (let [b (+ 1 (* 7 i))]
    (loop [k 6 r 0] (if (< k 0) r (recur (dec k) (bit-or (bit-shift-left r 8) (.charCodeAt C (+ b k))))))))

(defn- zero-leaf
  "a leaf of n bytes (plus the unused byte 0), all zero"
  [BS n]
  (let [z (__vs-rt-strleaf 4096) m (__vs-rt-strleaf (inc n)) zb (aget BS 0)]
    (loop [i 0] (when (< i 4096) (__vs-rt-strput z i zb) (recur (inc i))))
    (__vs-rt-strput m 0 zb)
    (loop [p 1] (cond (>= p (inc n)) nil
                      (<= (+ p 4096) (inc n)) (do (__vs-rt-strput m p z) (recur (+ p 4096)))
                      :else (do (__vs-rt-strput m p zb) (recur (inc p)))))
    m))

(defn- load-op [P mem msz op a]
  (cond (= op 0x28) (do (chk msz a 4) (ld32 mem a))
        (= op 0x29) (do (chk msz a 8) (ld64 mem a))
        (= op 0x2a) (do (chk msz a 4) (bits->f32 P (ld32 mem a)))
        (= op 0x2b) (do (chk msz a 8) (bits->f64 P (ld64 mem a)))
        (= op 0x2c) (do (chk msz a 1) (let [b (rd8 mem a)] (if (> b 127) (- b 256) b)))
        (= op 0x2d) (do (chk msz a 1) (rd8 mem a))
        (= op 0x2e) (do (chk msz a 2) (let [h (bit-or (rd8 mem a) (bit-shift-left (rd8 mem (inc a)) 8))] (if (> h 32767) (- h 65536) h)))
        (= op 0x2f) (do (chk msz a 2) (bit-or (rd8 mem a) (bit-shift-left (rd8 mem (inc a)) 8)))
        (= op 0x30) (do (chk msz a 1) (let [b (rd8 mem a)] (if (> b 127) (- b 256) b)))
        (= op 0x31) (do (chk msz a 1) (rd8 mem a))
        (= op 0x32) (do (chk msz a 2) (let [h (bit-or (rd8 mem a) (bit-shift-left (rd8 mem (inc a)) 8))] (if (> h 32767) (- h 65536) h)))
        (= op 0x33) (do (chk msz a 2) (bit-or (rd8 mem a) (bit-shift-left (rd8 mem (inc a)) 8)))
        (= op 0x34) (do (chk msz a 4) (ld32 mem a))
        :else (do (chk msz a 4) (u32 (ld32 mem a)))))

(defn- store-op! [P BS mem msz op a v]
  (cond (= op 0x36) (do (chk msz a 4) (st32! BS mem a v))
        (= op 0x37) (do (chk msz a 8) (st64! BS mem a v))
        (= op 0x38) (do (chk msz a 4) (st32! BS mem a (f32->bits P v)))
        (= op 0x39) (do (chk msz a 8) (st64! BS mem a (f64->bits P v)))
        (or (= op 0x3a) (= op 0x3c)) (do (chk msz a 1) (wr8! BS mem a v))
        (or (= op 0x3b) (= op 0x3d)) (do (chk msz a 2) (wr8! BS mem a v) (wr8! BS mem (inc a) (bit-shift-right v 8)))
        :else (do (chk msz a 4) (st32! BS mem a v))))

(defn- grow!
  "memory.grow: within the leaf's capacity (slot 27, bytes) only the size moves — the bytes past it are zero; past it a
   new leaf of twice the need (capped at the max) takes the old bytes. A replaced leaf is never freed (the slab frees
   only what an atom's write replaces), so capacity doubles: the compiled leg's runtime grows a page at a time."
  [E delta]
  (let [msz (aget E 2) old (quot msz 65536) nw (+ old delta)]
    (if (or (< delta 0) (> nw (aget E 19)))
      -1
      (do (when (> delta 0)
            (when (> (* nw 65536) (aget E 27))
              (let [cap (* 65536 (min (aget E 19) (max nw (* 2 old) 16)))
                    m1 (zero-leaf (aget E 24) cap)
                    m0 (aget E 1) BS (aget E 24)]
                (loop [p 1] (when (<= p msz) (__vs-rt-strput m1 p (aget BS (.charCodeAt m0 p))) (recur (inc p))))
                (aset E 1 m1) (aset E 27 cap)))
            (aset E 2 (* nw 65536)))
          old))))

(defn- mem-copy! [BS mem dst src n]
  (if (<= dst src)
    (loop [i 0] (when (< i n) (wr8! BS mem (+ dst i) (rd8 mem (+ src i))) (recur (inc i))))
    (loop [i (dec n)] (when (>= i 0) (wr8! BS mem (+ dst i) (rd8 mem (+ src i))) (recur (dec i))))))

(defn- mem-fill! [BS mem dst v n]
  (let [c (aget BS (bit-and v 255))]
    (loop [i 0] (when (< i n) (__vs-rt-strput mem (+ dst i 1) c) (recur (inc i))))))

(defn- mem-init! [E BS mem msz seg dst src n]
  (let [s (aget E 0) ln (aget (aget E 15) seg) b (aget (aget E 14) seg)]
    (when (or (> (+ src n) ln) (> (+ dst n) msz)) (trap "out of bounds memory access"))
    (loop [i 0] (when (< i n) (wr8! BS mem (+ dst i) (.charCodeAt s (+ b src i))) (recur (inc i))))))

(defn- atomic-op!
  "0xfe sub at effective address a; v the operand (and expected e for cmpxchg) -> the value pushed"
  [P BS mem msz sub a v e]
  (cond (= sub 0x10) (load-op P mem msz 0x28 a) (= sub 0x11) (load-op P mem msz 0x29 a)
        (= sub 0x12) (load-op P mem msz 0x2d a) (= sub 0x13) (load-op P mem msz 0x2f a)
        (= sub 0x14) (load-op P mem msz 0x31 a) (= sub 0x15) (load-op P mem msz 0x33 a)
        (= sub 0x16) (load-op P mem msz 0x35 a)
        :else
        (let [wide (or (= sub 0x1f) (= sub 0x26) (= sub 0x2d) (= sub 0x34) (= sub 0x3b) (= sub 0x42) (= sub 0x49))
              old (if wide (do (chk msz a 8) (ld64 mem a)) (do (chk msz a 4) (ld32 mem a)))
              nv (cond (= sub 0x1e) (w32 (+ old v)) (= sub 0x1f) (unchecked-add old v)
                       (= sub 0x25) (w32 (- old v)) (= sub 0x26) (unchecked-subtract old v)
                       (or (= sub 0x2c) (= sub 0x2d)) (bit-and old v)
                       (or (= sub 0x33) (= sub 0x34)) (bit-or old v)
                       (or (= sub 0x3a) (= sub 0x3b)) (bit-xor old v)
                       (or (= sub 0x41) (= sub 0x42)) v
                       (or (= sub 0x48) (= sub 0x49)) (if (= old e) v old)
                       :else (unsupported (str "atomic 0xfe " sub)))]
          (if wide (st64! BS mem a nv) (st32! BS mem a nv))
          old)))

;; ── the host (wasi_snapshot_preview1) ────────────────────────────────────────────────────────────────────

(defn- str-bytes [x] (vec (map (fn [i] (.charCodeAt x i)) (range (vs.core/byte-count x)))))   ;; every byte: `count` counts chars (UN §2.6)

(defn- put-strings! [BS mem ptrs buf strs]
  (loop [i 0 b buf ss strs]
    (when (seq ss)
      (let [bs (str-bytes (first ss))]
        (st32! BS mem (+ ptrs (* 4 i)) b)
        (dotimes [k (count bs)] (wr8! BS mem (+ b k) (nth bs k)))
        (wr8! BS mem (+ b (count bs)) 0)
        (recur (inc i) (+ b (count bs) 1) (rest ss))))))

(defn- iovec-bytes [mem iovs n]
  (loop [i 0 out []]
    (if (= i n) out
        (let [p (u32 (ld32 mem (+ iovs (* 8 i)))) ln (u32 (ld32 mem (+ iovs (* 8 i) 4)))]
          (recur (inc i) (loop [k 0 o out] (if (= k ln) o (recur (inc k) (conj o (rd8 mem (+ p k)))))))))))

(defn- host-call
  "serve import g with the n args at st[fp...]: the gate first (a call the grant does not cover refuses
   by name), then the effect -> the i32 errno (or nil for a void import)"
  [E g fp n]
  (let [st (aget E 5) host (aget E 12) [mo nm _] (nth (aget E 13) g)
        sd (aget E 26) BS (aget E 24)
        arg (fn [i] (sget st sd (+ fp i)))
        mem (aget E 1)]
    (when-not (= mo "wasi_snapshot_preview1")
      (fail :invs-engine/no-host-binding (str "invs-engine: no host binding for " mo " " nm) {:module mo :name nm}))
    ((:gate host) nm)
    (cond
      (= nm "fd_write") (let [bs (iovec-bytes mem (u32 (arg 1)) (u32 (arg 2)))
                              errno ((:write host) (arg 0) bs)]
                          (when (zero? errno) (st32! BS mem (u32 (arg 3)) (count bs)))
                          errno)
      (= nm "fd_read") (let [want (loop [i 0 t 0] (if (= i (u32 (arg 2))) t (recur (inc i) (+ t (u32 (ld32 mem (+ (u32 (arg 1)) (* 8 i) 4)))))))
                             bs ((:read host) (arg 0) want)]
                         (if (nil? bs) 8
                             (do (loop [i 0 k 0]
                                   (when (and (< i (u32 (arg 2))) (< k (count bs)))
                                     (let [p (u32 (ld32 mem (+ (u32 (arg 1)) (* 8 i)))) ln (u32 (ld32 mem (+ (u32 (arg 1)) (* 8 i) 4)))
                                           m (min ln (- (count bs) k))]
                                       (dotimes [j m] (wr8! BS mem (+ p j) (nth bs (+ k j))))
                                       (recur (inc i) (+ k m)))))
                                 (st32! BS mem (u32 (arg 3)) (count bs))
                                 0)))
      (= nm "args_sizes_get") (let [as (:args host)]
                                (st32! BS mem (u32 (arg 0)) (count as))
                                (st32! BS mem (u32 (arg 1)) (reduce + 0 (map (fn [x] (inc (count x))) as))) 0)
      (= nm "args_get") (do (put-strings! BS mem (u32 (arg 0)) (u32 (arg 1)) (:args host)) 0)
      (= nm "environ_sizes_get") (let [as (:env host)]
                                   (st32! BS mem (u32 (arg 0)) (count as))
                                   (st32! BS mem (u32 (arg 1)) (reduce + 0 (map (fn [x] (inc (count x))) as))) 0)
      (= nm "environ_get") (do (put-strings! BS mem (u32 (arg 0)) (u32 (arg 1)) (:env host)) 0)
      (= nm "clock_time_get") (do (st64! BS mem (u32 (arg 2)) ((:clock host) (arg 0))) 0)
      (= nm "random_get") (let [bs ((:random host) (u32 (arg 1)))]
                            (dotimes [k (count bs)] (wr8! BS mem (+ (u32 (arg 0)) k) (nth bs k))) 0)
      (= nm "proc_exit") (throw (ex-info "proc_exit" {:invs-engine/exit (arg 0)}))
      (= nm "sched_yield") 0
      (= nm "poll_oneoff") 52
      (or (= nm "fd_prestat_get") (= nm "fd_prestat_dir_name") (= nm "fd_close") (= nm "fd_filestat_get")
          (= nm "path_open") (= nm "fd_pread") (= nm "fd_pwrite") (= nm "path_filestat_get")
          (= nm "path_create_directory") (= nm "path_unlink_file") (= nm "path_remove_directory")
          (= nm "path_rename") (= nm "fd_readdir") (= nm "fd_seek") (= nm "fd_fdstat_get")) 8
      :else (fail :invs-engine/no-host-binding (str "invs-engine: no host binding for wasi_snapshot_preview1 " nm)
                  {:module mo :name nm}))))

;; ── functions ────────────────────────────────────────────────────────────────────────────────────────────

(defn- build-meta [E f]
  (let [s (aget E 0) i (- f (aget E 11)) bs (aget (aget E 20) i) be (aget (aget E 21) i)
        ti (aget (aget E 8) f) np (aget (aget E 9) ti) nr (aget (aget E 10) ti)
        ng (uleb s bs)
        [zs cs] (loop [g 0 p (leb-end s bs) zs []]
                  (if (= g ng) [zs p]
                      (let [k (uleb s p) q (leb-end s p) vt (.charCodeAt s q)
                            z (if (or (= vt 0x7c) (= vt 0x7d)) 0.0 (if (or (= vt 0x7f) (= vt 0x7e)) 0 nil))]
                        (recur (inc g) (inc q) (into zs (repeat k z))))))
        lz (make-array (max 1 (count zs)))
        _ (dotimes [k (count zs)] (aset lz k (nth zs k)))
        ends (make-array (max 1 (- be cs))) elses (make-array (max 1 (- be cs)))
        tries (scan! s cs be ends elses)
        m (make-array 10)]
    (aset m 0 cs) (aset m 1 be) (aset m 2 np) (aset m 3 nr) (aset m 4 (+ np (count zs))) (aset m 5 lz)
    (aset m 6 ends) (aset m 7 elses) (aset m 8 tries) (aset m 9 (count zs))
    m))

(defn- meta! [E f]
  (let [fms (aget E 7) m (aget fms f)]
    (if m m (let [m (build-meta E f)] (aset fms f m) m))))

(defn- bt-info
  "the block type at p -> np | nr << 8 | (the position after it) << 16"
  [E s p]
  (let [b (.charCodeAt s p)]
    (cond (= b 64) (bit-shift-left (inc p) 16)
          (and (> b 64) (< b 128)) (bit-or 256 (bit-shift-left (inc p) 16))
          :else (let [ti (sleb s p)]
                  (bit-or (aget (aget E 9) ti) (bit-shift-left (aget (aget E 10) ti) 8) (bit-shift-left (leb-end s p) 16))))))

(defn- branch
  "branch to the label at control index ei (not the function's) with the operand stack at sp (t on top), frame
   operands based at sb -> target | sp' << 21 | csp' << 42, bit-not'd when the label's arity is 0 (t is then st[sp'])"
  [BS st sd ctl ei sp sb]
  (let [e (cget ctl ei) tgt (bit-and e 2097151) h (bit-and (bit-shift-right e 21) 1048575)
        a (bit-and (bit-shift-right e 41) 63) kind (bit-shift-right e 47)
        ncsp (if (= kind 1) (inc ei) ei)
        nsp (+ sb h a)]
    (when (> a 1)
      (let [src (- sp a -1) dst (+ sb h 1)]
        (when-not (= src dst) (loop [i 0] (when (< i (dec a)) (sput! BS st sd (+ dst i) (sget st sd (+ src i))) (recur (inc i)))))))
    (let [x (bit-or tgt (bit-shift-left nsp 21) (bit-shift-left ncsp 42))]
      (if (zero? a) (bit-not x) x))))

(defn- ret-vals [BS st sd sp t nr fp]
  (cond (= nr 0) nil
        (= nr 1) t
        :else (do (sput! BS st sd sp t)
                  (let [src (- sp nr -1)] (loop [i 0] (when (< i nr) (sput! BS st sd (+ fp i) (sget st sd (+ src i))) (recur (inc i)))))
                  nil)))

(defn- handle-exn
  "a wasm exception (tag, payload) in a frame: the innermost try_table that catches it -> [pc sp t csp], pc -1 for
   a catch that branches to the function's own label (a return); nil when no try_table of the frame catches it"
  [BS fm st sd ctl csp cb sb sp t tag payload]
  (let [cs (aget fm 0) elses (aget fm 7)]
    (loop [i (dec csp)]
      (when (> i cb)
        (let [e (cget ctl i)]
          (if-not (= 2 (bit-shift-right e 47))
            (recur (dec i))
            (let [tgt (bit-and e 2097151)
                  cl (first (filter (fn [[k tg _]] (or (and (< k 2) (= tg tag)) (>= k 2))) (aget elses (- (dec tgt) cs))))]
              (if (nil? cl)
                (recur (dec i))
                (let [[k _ label] cl]
                  (when (odd? k) (unsupported (if (= k 1) "catch_ref" "catch_all_ref")))
                  (let [h (bit-and (bit-shift-right e 21) 1048575)
                        nsp0 (+ sb h)
                        t0 (if (= nsp0 sp) t (sget st sd nsp0))
                        [nsp nt] (if (= k 0)
                                   (loop [q nsp0 tt t0 ps payload]
                                     (if (empty? ps) [q tt] (do (sput! BS st sd q tt) (recur (inc q) (first ps) (rest ps)))))
                                   [nsp0 t0])
                        ei (- i 1 label)]
                    (if (= ei cb)
                      [-1 nsp nt i]
                      (let [x (branch BS st sd ctl ei nsp sb)
                            y (if (neg? x) (bit-not x) x)
                            npc (bit-and y 2097151) bsp (bit-and (bit-shift-right y 21) 2097151) bcsp (bit-shift-right y 42)]
                        [npc bsp (if (and (neg? x) (not= bsp nsp)) (sget st sd bsp) nt) bcsp]))))))))))))

(declare exec)

(defn- guarded-exec [E g fp cb]
  (try (exec E g fp cb)
       (catch :default e
         (let [d (ex-data e)]
           (if (and d (:invs-engine/exn d)) [(:tag d) (:payload d)] (throw e))))))

(defn- pop-payload
  "the n values on top of the stack, in order -> [payload sp' t']"
  [st sd sp t n]
  (if (zero? n) [[] sp t]
      [(conj (vec (map (fn [i] (sget st sd i)) (range (- sp n -1) sp))) t) (- sp n) (sget st sd (- sp n))]))

(defn exec
  "run defined function f with its frame at fp (its params already in st[fp...]) and its control base cb -> its
   result (nil for none; more than one are left in st[fp...])"
  [E f fp cb]
  (let [s (aget E 0) st (aget E 5) ctl (aget E 6) gl (aget E 3) P (aget E 16)
        BS (aget E 24) sd (aget E 26) gd (aget E 25)
        fm (meta! E f) cs (aget fm 0) nr (aget fm 3) nl (aget fm 4) lz (aget fm 5)
        ends (aget fm 6) elses (aget fm 7) guarded (aget fm 8) nz (aget fm 9)
        np (aget fm 2) sb (+ fp nl)
        ftype (aget E 8) tnp (aget E 9) tnr (aget E 10) nimp (aget E 11)]
    (when (> sb 1900000) (trap "call stack exhausted"))
    (loop [i 0] (when (< i nz) (sput! BS st sd (+ fp np i) (aget lz i)) (recur (inc i))))
    (cput! BS ctl cb (bit-or (aget fm 1) (bit-shift-left nr 41)))
    (loop [pc cs sp sb t nil csp (inc cb) mem (aget E 1) msz (aget E 2)]
      (let [op (.charCodeAt s pc)]
        (if (< op 0x1a)
          ;; ── control ──
          (cond
            (= op 0x10)
            (let [g (uleb s (inc pc)) npc (leb-end s (inc pc))
                  tg (aget ftype g) n (aget tnp tg) r (aget tnr tg)]
              (sput! BS st sd sp t)
              (let [fp2 (- sp n -1)
                    ret (cond (< g nimp) (host-call E g fp2 n)
                              guarded (guarded-exec E g fp2 csp)
                              :else (exec E g fp2 csp))]
                (if (and guarded (vector? ret))
                  (let [[tag payload] ret
                        h (handle-exn BS fm st sd ctl csp cb sb (dec fp2) (sget st sd (dec fp2)) tag payload)]
                    (cond (nil? h) (throw (ex-info "wasm exception" {:invs-engine/exn true :tag tag :payload payload}))
                          (neg? (nth h 0)) (ret-vals BS st sd (nth h 1) (nth h 2) nr fp)
                          :else (recur (nth h 0) (nth h 1) (nth h 2) (nth h 3) (aget E 1) (aget E 2))))
                  (cond (= r 0) (recur npc (dec fp2) (sget st sd (dec fp2)) csp (aget E 1) (aget E 2))
                        (= r 1) (recur npc fp2 ret csp (aget E 1) (aget E 2))
                        :else (recur npc (+ fp2 r -1) (sget st sd (+ fp2 r -1)) csp (aget E 1) (aget E 2))))))

            (= op 0x0b)
            (if (= (dec csp) cb)
              (ret-vals BS st sd sp t nr fp)
              (recur (inc pc) sp t (dec csp) mem msz))

            (= op 0x04)
            (let [bi (bt-info E s (inc pc)) bnp (bit-and bi 255) bnr (bit-and (bit-shift-right bi 8) 255)
                  npc (bit-shift-right bi 16)
                  c t sp1 (dec sp) t1 (sget st sd (dec sp))
                  h (- sp1 sb bnp)]
              (if (zero? c)
                (let [el (aget elses (- pc cs))]
                  (if (nil? el)
                    (recur (aget ends (- pc cs)) sp1 t1 csp mem msz)
                    (do (cput! BS ctl csp (bit-or (aget ends (- pc cs)) (bit-shift-left h 21) (bit-shift-left bnr 41)))
                        (recur (inc el) sp1 t1 (inc csp) mem msz))))
                (do (cput! BS ctl csp (bit-or (aget ends (- pc cs)) (bit-shift-left h 21) (bit-shift-left bnr 41)))
                    (recur npc sp1 t1 (inc csp) mem msz))))

            (= op 0x02)
            (let [bi (bt-info E s (inc pc)) bnp (bit-and bi 255) bnr (bit-and (bit-shift-right bi 8) 255)]
              (cput! BS ctl csp (bit-or (aget ends (- pc cs)) (bit-shift-left (- sp sb bnp) 21) (bit-shift-left bnr 41)))
              (recur (bit-shift-right bi 16) sp t (inc csp) mem msz))

            (= op 0x03)
            (let [bi (bt-info E s (inc pc)) bnp (bit-and bi 255) npc (bit-shift-right bi 16)]
              (cput! BS ctl csp (bit-or npc (bit-shift-left (- sp sb bnp) 21) (bit-shift-left bnp 41) (bit-shift-left 1 47)))
              (recur npc sp t (inc csp) mem msz))

            (= op 0x05)
            (recur (bit-and (cget ctl (dec csp)) 2097151) sp t (dec csp) mem msz)

            (or (= op 0x0c) (= op 0x0d) (= op 0x0e) (= op 0x0f))
            (let [[d sp t] (cond (= op 0x0c) [(uleb s (inc pc)) sp t]
                                 (= op 0x0d) [(if (zero? t) -1 (uleb s (inc pc))) (dec sp) (sget st sd (dec sp))]
                                 (= op 0x0e) (let [n (uleb s (inc pc)) i (u32 t) k (if (< i n) i n)]
                                               [(loop [j 0 q (leb-end s (inc pc))] (if (= j k) (uleb s q) (recur (inc j) (leb-end s q))))
                                                (dec sp) (sget st sd (dec sp))])
                                 :else [(- csp 1 cb) sp t])]
              (cond (neg? d) (recur (leb-end s (inc pc)) sp t csp mem msz)
                    (= (- csp 1 d) cb) (ret-vals BS st sd sp t nr fp)
                    :else (let [x (branch BS st sd ctl (- csp 1 d) sp sb)
                                y (if (neg? x) (bit-not x) x)
                                nsp (bit-and (bit-shift-right y 21) 2097151)]
                            (recur (bit-and y 2097151) nsp (if (and (neg? x) (not= nsp sp)) (sget st sd nsp) t)
                                   (bit-shift-right y 42) mem msz))))

            (= op 0x11)
            (let [ti (uleb s (inc pc)) q (leb-end s (inc pc)) npc (leb-end s q)
                  tbl (aget E 4) i (u32 t) sp (dec sp) t (sget st sd sp)]
              (when (>= i (aget E 22)) (trap "undefined element"))
              (let [g (aget tbl i)]
                (when (nil? g) (trap "uninitialized element"))
                (when-not (= (aget (aget E 17) (aget ftype g)) (aget (aget E 17) ti)) (trap "indirect call type mismatch"))
                (let [n (aget tnp ti) r (aget tnr ti)]
                  (sput! BS st sd sp t)
                  (let [fp2 (- sp n -1)
                        ret (cond (< g nimp) (host-call E g fp2 n)
                                  guarded (guarded-exec E g fp2 csp)
                                  :else (exec E g fp2 csp))]
                    (if (and guarded (vector? ret))
                      (let [[tag payload] ret
                            h (handle-exn BS fm st sd ctl csp cb sb (dec fp2) (sget st sd (dec fp2)) tag payload)]
                        (cond (nil? h) (throw (ex-info "wasm exception" {:invs-engine/exn true :tag tag :payload payload}))
                              (neg? (nth h 0)) (ret-vals BS st sd (nth h 1) (nth h 2) nr fp)
                              :else (recur (nth h 0) (nth h 1) (nth h 2) (nth h 3) (aget E 1) (aget E 2))))
                      (cond (= r 0) (recur npc (dec fp2) (sget st sd (dec fp2)) csp (aget E 1) (aget E 2))
                            (= r 1) (recur npc fp2 ret csp (aget E 1) (aget E 2))
                            :else (recur npc (+ fp2 r -1) (sget st sd (+ fp2 r -1)) csp (aget E 1) (aget E 2))))))))

            (= op 0x08)
            (let [tag (uleb s (inc pc))
                  [payload sp t] (pop-payload st sd sp t (aget tnp (nth (aget E 18) tag)))
                  h (handle-exn BS fm st sd ctl csp cb sb sp t tag payload)]
              (cond (nil? h) (throw (ex-info "wasm exception" {:invs-engine/exn true :tag tag :payload payload}))
                    (neg? (nth h 0)) (ret-vals BS st sd (nth h 1) (nth h 2) nr fp)
                    :else (recur (nth h 0) (nth h 1) (nth h 2) (nth h 3) mem msz)))

            (= op 0x00) (trap "unreachable")
            (= op 0x01) (recur (inc pc) sp t csp mem msz)
            :else (unsupported (op-name op)))

          (if (< op 0x28)
            (cond
              (= op 0x20)
              (let [b (.charCodeAt s (inc pc))]
                (sput! BS st sd sp t)
                (if (< b 128)
                  (recur (+ pc 2) (inc sp) (sget st sd (+ fp b)) csp mem msz)
                  (recur (leb-end s (inc pc)) (inc sp) (sget st sd (+ fp (uleb s (inc pc)))) csp mem msz)))
              (= op 0x21)
              (let [b (.charCodeAt s (inc pc))]
                (if (< b 128)
                  (do (sput! BS st sd (+ fp b) t) (recur (+ pc 2) (dec sp) (sget st sd (dec sp)) csp mem msz))
                  (do (sput! BS st sd (+ fp (uleb s (inc pc))) t) (recur (leb-end s (inc pc)) (dec sp) (sget st sd (dec sp)) csp mem msz))))
              (= op 0x22)
              (let [b (.charCodeAt s (inc pc))]
                (if (< b 128)
                  (do (sput! BS st sd (+ fp b) t) (recur (+ pc 2) sp t csp mem msz))
                  (do (sput! BS st sd (+ fp (uleb s (inc pc))) t) (recur (leb-end s (inc pc)) sp t csp mem msz))))
              (= op 0x23)
              (do (sput! BS st sd sp t) (recur (leb-end s (inc pc)) (inc sp) (sget gl gd (uleb s (inc pc))) csp mem msz))
              (= op 0x24)
              (do (sput! BS gl gd (uleb s (inc pc)) t) (recur (leb-end s (inc pc)) (dec sp) (sget st sd (dec sp)) csp mem msz))
              (= op 0x1a) (recur (inc pc) (dec sp) (sget st sd (dec sp)) csp mem msz)
              (or (= op 0x1b) (= op 0x1c))
              (let [npc (if (= op 0x1b) (inc pc) (imm-end s op (inc pc)))
                    b (sget st sd (dec sp)) a (sget st sd (- sp 2))]
                (recur npc (- sp 2) (if (zero? t) b a) csp mem msz))
              (= op 0x1f)
              (let [bi (bt-info E s (inc pc)) bnp (bit-and bi 255) bnr (bit-and (bit-shift-right bi 8) 255)]
                (cput! BS ctl csp (bit-or (aget ends (- pc cs)) (bit-shift-left (- sp sb bnp) 21) (bit-shift-left bnr 41) (bit-shift-left 2 47)))
                (recur (imm-end s op (inc pc)) sp t (inc csp) mem msz))
              :else (unsupported (op-name op)))

            (if (< op 0x45)
              (cond
                (= op 0x41)
                (let [b (.charCodeAt s (inc pc))]
                  (sput! BS st sd sp t)
                  (cond (< b 64) (recur (+ pc 2) (inc sp) b csp mem msz)
                        (< b 128) (recur (+ pc 2) (inc sp) (- b 128) csp mem msz)
                        :else (recur (leb-end s (inc pc)) (inc sp) (w32 (sleb s (inc pc))) csp mem msz)))
                (= op 0x28)
                (let [q (leb-end s (inc pc)) off (uleb s q) npc (leb-end s q) a (+ (u32 t) off)]
                  (if (and (zero? (bit-and a 3)) (<= (+ a 4) msz))
                    (recur npc sp (ld32 mem a) csp mem msz)
                    (recur npc sp (load-op P mem msz op a) csp mem msz)))
                (< op 0x36)
                (let [q (leb-end s (inc pc)) off (uleb s q) npc (leb-end s q)]
                  (recur npc sp (load-op P mem msz op (+ (u32 t) off)) csp mem msz))
                (< op 0x3f)
                (let [q (leb-end s (inc pc)) off (uleb s q) npc (leb-end s q)
                      a (+ (u32 (sget st sd (dec sp))) off)]
                  (if (and (= op 0x36) (zero? (bit-and a 3)) (<= (+ a 4) msz))
                    (st32! BS mem a t)
                    (store-op! P BS mem msz op a t))
                  (recur npc (- sp 2) (sget st sd (- sp 2)) csp mem msz))
                (= op 0x3f)
                (do (sput! BS st sd sp t) (recur (+ pc 2) (inc sp) (quot msz 65536) csp mem msz))
                (= op 0x40)
                (let [r (grow! E t)] (recur (+ pc 2) sp r csp (aget E 1) (aget E 2)))
                (= op 0x42)
                (do (sput! BS st sd sp t) (recur (leb-end s (inc pc)) (inc sp) (sleb s (inc pc)) csp mem msz))
                (= op 0x44)
                (do (sput! BS st sd sp t) (recur (+ pc 9) (inc sp) (bits->f64 P (le64 s (inc pc))) csp mem msz))
                (= op 0x43)
                (do (sput! BS st sd sp t) (recur (+ pc 5) (inc sp) (bits->f32 P (le32 s (inc pc))) csp mem msz))
                :else (unsupported (op-name op)))

              (if (< op 0xc5)
                (cond
                  (= op 0x46) (recur (inc pc) (dec sp) (if (= (sget st sd (dec sp)) t) 1 0) csp mem msz)
                  (= op 0x6a) (recur (inc pc) (dec sp) (w32 (+ (sget st sd (dec sp)) t)) csp mem msz)
                  (= op 0x71) (recur (inc pc) (dec sp) (bit-and (sget st sd (dec sp)) t) csp mem msz)
                  (= op 0x45) (recur (inc pc) sp (if (zero? t) 1 0) csp mem msz)
                  (unary-op? op) (recur (inc pc) sp (num1 P op t) csp mem msz)
                  :else (recur (inc pc) (dec sp) (num2 P op (sget st sd (dec sp)) t) csp mem msz))

                (cond
                  (= op 0xfc)
                  (let [sub (uleb s (inc pc)) q (leb-end s (inc pc))]
                    (cond (< sub 8) (recur q sp (sat1 sub t) csp mem msz)
                          (= sub 8) (let [seg (uleb s q) npc (leb-end s (leb-end s q))]
                                      (mem-init! E BS mem msz seg (u32 (sget st sd (- sp 2))) (u32 (sget st sd (dec sp))) (u32 t))
                                      (recur npc (- sp 3) (sget st sd (- sp 3)) csp mem msz))
                          (= sub 9) (do (aset (aget E 15) (uleb s q) 0) (recur (leb-end s q) sp t csp mem msz))
                          (= sub 10) (let [dst (u32 (sget st sd (- sp 2))) src (u32 (sget st sd (dec sp))) n (u32 t)]
                                       (when (or (> (+ src n) msz) (> (+ dst n) msz)) (trap "out of bounds memory access"))
                                       (mem-copy! BS mem dst src n)
                                       (recur (leb-end s (leb-end s q)) (- sp 3) (sget st sd (- sp 3)) csp mem msz))
                          (= sub 11) (let [dst (u32 (sget st sd (- sp 2))) v (sget st sd (dec sp)) n (u32 t)]
                                       (when (> (+ dst n) msz) (trap "out of bounds memory access"))
                                       (mem-fill! BS mem dst v n)
                                       (recur (leb-end s q) (- sp 3) (sget st sd (- sp 3)) csp mem msz))
                          :else (unsupported (str "0xfc " sub))))
                  (= op 0xfe)
                  (let [sub (uleb s (inc pc)) q (leb-end s (inc pc))]
                    (cond (= sub 3) (recur (inc q) sp t csp mem msz)
                          (< sub 3) (unsupported (str "atomic wait/notify 0xfe " sub))
                          :else
                          (let [off (uleb s (leb-end s q)) npc (leb-end s (leb-end s q))]
                            (cond (< sub 0x17) (recur npc sp (atomic-op! P BS mem msz sub (+ (u32 t) off) nil nil) csp mem msz)
                                  (< sub 0x1e) (let [a (+ (u32 (sget st sd (dec sp))) off)]
                                                 (store-op! P BS mem msz (get {0x17 0x36 0x18 0x37 0x19 0x3a 0x1a 0x3b 0x1b 0x3c 0x1c 0x3d 0x1d 0x3e} sub) a t)
                                                 (recur npc (- sp 2) (sget st sd (- sp 2)) csp mem msz))
                                  (< sub 0x48) (let [a (+ (u32 (sget st sd (dec sp))) off)]
                                                 (recur npc (dec sp) (atomic-op! P BS mem msz sub a t nil) csp mem msz))
                                  :else (let [a (+ (u32 (sget st sd (- sp 2))) off)]
                                          (recur npc (- sp 2) (atomic-op! P BS mem msz sub a t (sget st sd (dec sp))) csp mem msz))))))
                  (= op 0xd0) (do (sput! BS st sd sp t) (recur (leb-end s (inc pc)) (inc sp) nil csp mem msz))
                  (= op 0xd1) (recur (inc pc) sp (if (nil? t) 1 0) csp mem msz)
                  (= op 0xd2) (do (sput! BS st sd sp t) (recur (leb-end s (inc pc)) (inc sp) (uleb s (inc pc)) csp mem msz))
                  :else (unsupported (op-name op)))))))))))

(defn run-start
  "run the instance's _start export -> {:exit code}; a wasm trap or an engine refusal propagates"
  [E]
  (let [g (get (aget E 23) "_start")]
    (when (nil? g) (fail :invs-engine/no-export "invs-engine: the leg exports no _start" {}))
    (try (exec E g 0 0) {:exit 0}
         (catch :default e
           (let [d (ex-data e)]
             (cond (and d (contains? d :invs-engine/exit)) {:exit (:invs-engine/exit d)}
                   (and d (:invs-engine/exn d)) (fail :invs-engine/uncaught (str "uncaught wasm exception, tag " (:tag d)) {:tag (:tag d)})
                   :else (throw e)))))))
