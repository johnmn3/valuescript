(ns cm.everead2 (:require [vs.memstat :as m]))
(defn now [] (System/nanoTime))
(defn cls-str [lap]
  (loop [c 0 acc ""]
    (if (< c 15)
      (recur (inc c) (if (pos? (nth lap c)) (str acc " c" c ":" (nth lap c) "/" (nth lap (+ 16 c))) acc))
      (if (pos? (nth lap 32)) (str acc " c15:+" (nth lap 32) "B") acc))))
(defn report [what n dt lap r]
  (let [ab (m/lap-bytes lap) a (nth ab 0) fr (nth ab 1)]
    (println (str "CM|" what "|" n "|" (quot (* 10 dt) n) "|" (quot (* 10 a) n) "|" (quot (* 10 (- a fr)) n) "|" r "|" (cls-str lap)))))
(defn bench [what f v n]
  (f v 2000)
  (m/lap!)
  (let [t0 (now) r (f v n) t1 (now) lap (m/lap!)]
    (report what n (- t1 t0) lap r)))
;; The same readers respelled, over the same bytes.
;; U — the JVM branch's bodies with the hints and casts taken off
(defn- uu8  [b i] (bit-and (aget b i) 0xFF))
(defn- uu16 [b i] (bit-or (uu8 b i) (bit-shift-left (uu8 b (inc i)) 8)))
(defn- uu32 [b i] (bit-or (uu16 b i) (bit-shift-left (uu16 b (+ i 2)) 16)))
(defn- ui64 [b i] (bit-or (uu32 b i) (bit-shift-left (uu32 b (+ i 4)) 32)))
;; C — the CLJS branch's spelling, verbatim but for the js hints (chunk.cljc:94-98)
(defn- cu8  [b i] (aget b i))
(defn- cu16 [b i] (+ (aget b i) (* 256 (aget b (inc i)))))
(defn- cu32 [b i] (+ (cu16 b i) (* 65536 (cu16 b (+ i 2)))))

(defn U-u8  [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (uu8 b j)))) s)))
(defn U-u16 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (uu16 b j)))) s)))
(defn U-u32 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (uu32 b j)))) s)))
(defn U-i64 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (bit-and (ui64 b j) 65535)))) s)))
(defn C-u8  [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (cu8 b j)))) s)))
(defn C-u16 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (cu16 b j)))) s)))
(defn C-u32 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (cu32 b j)))) s)))
;; the raw row: (aget b j) of a byte array, its value only nil-tested
(defn G-aget [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (aget b j)) s (inc s)))) s)))
;; M — the memory arms over a reserved window holding the same bytes; the address a parameter, carried as a loop local
(defn M-u8  [b0 n] (loop [i 0 s 0 b b0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (mmap/u8 (+ b j))) b)) s)))
(defn M-u16 [b0 n] (loop [i 0 s 0 b b0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (mmap/u16 (+ b j))) b)) s)))
(defn M-u32 [b0 n] (loop [i 0 s 0 b b0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (mmap/i32 (+ b j))) b)) s)))
(defn M-i64 [b0 n] (loop [i 0 s 0 b b0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (bit-and (mmap/i64 (+ b j)) 65535)) b)) s)))

(defn fill [k f] (let [a (byte-array k)] (loop [i 0] (when (< i k) (aset-byte a i (f i)) (recur (inc i)))) a))
(defn fillw [w k f] (loop [i 0] (if (< i k) (do (mmap/u8! (+ w i) (f i)) (recur (inc i))) w)))
(let [n 200000
      pos (fn [i] (bit-and (* i 7) 127))
      bpos (fill 4096 pos)
      bneg (fill 4096 (fn [i] (- (bit-and (* i 7) 127) 128)))
      w (fillw (mmap/reserve! 65536) 4096 pos)]
  (bench "(aget b j) of a byte-array, nil-tested: bytes 0..127" G-aget bpos n)
  (bench "(aget b j) of a byte-array, nil-tested: bytes -128..-1" G-aget bneg n)
  (bench "unhinted ru8: bytes 0..127" U-u8 bpos n)
  (bench "unhinted ru8: bytes -128..-1" U-u8 bneg n)
  (bench "unhinted ru16" U-u16 bpos n)
  (bench "unhinted ru32" U-u32 bpos n)
  (bench "unhinted ri64 (low 16 bits summed)" U-i64 bpos n)
  (bench "CLJS-branch spelling ru8" C-u8 bpos n)
  (bench "CLJS-branch spelling ru16" C-u16 bpos n)
  (bench "CLJS-branch spelling ru32" C-u32 bpos n)
  (bench "memory arm u8" M-u8 w n)
  (bench "memory arm u16" M-u16 w n)
  (bench "memory arm i32 (the u32)" M-u32 w n)
  (bench "memory arm i64 (low 16 bits summed)" M-i64 w n))
