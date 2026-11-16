(ns cm.everead (:require [vs.memstat :as m]))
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
;; Eve's flat byte readers, the JVM branch, VERBATIM (eve src/eve/flat/chunk.cljc:63-67 at 67fbb79bf; VS reads a #? as
;; a .cljc file with the :clj feature, src/vs/reader.vs:1603-1617, so this is the branch VS compiles).
(defn- ru8 ^long [^bytes b ^long i] (bit-and (long (aget b (int i))) 0xFF))
(defn- ru16 ^long [^bytes b ^long i] (bit-or (ru8 b i) (bit-shift-left (ru8 b (inc i)) 8)))
(defn- ru32 ^long [^bytes b ^long i] (bit-or (ru16 b i) (bit-shift-left (ru16 b (+ i 2)) 16)))
(defn- ri32 ^long [^bytes b ^long i] (long (unchecked-int (ru32 b i))))
(defn- ri64 ^long [^bytes b ^long i] (bit-or (ru32 b i) (bit-shift-left (ru32 b (+ i 4)) 32)))

(defn A-ru8  [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (ru8 b j)))) s)))
(defn A-ru16 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (ru16 b j)))) s)))
(defn A-ru32 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (ru32 b j)))) s)))
(defn A-ri32 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (ri32 b j)))) s)))
(defn A-ri64 [b n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (bit-and (ri64 b j) 65535)))) s)))

(defn fill [k f] (let [a (byte-array k)] (loop [i 0] (when (< i k) (aset-byte a i (f i)) (recur (inc i)))) a))
(let [n 20000
      bpos (fill 4096 (fn [i] (bit-and (* i 7) 127)))
      bneg (fill 4096 (fn [i] (- (bit-and (* i 7) 127) 128)))]
  (bench "Eve ru8, JVM branch verbatim: bytes 0..127" A-ru8 bpos n)
  (bench "Eve ru8, JVM branch verbatim: bytes -128..-1" A-ru8 bneg n)
  (bench "Eve ru16, JVM branch verbatim" A-ru16 bpos n)
  (bench "Eve ru32, JVM branch verbatim" A-ru32 bpos n)
  (bench "Eve ri32, JVM branch verbatim" A-ri32 bpos n)
  (bench "Eve ri64, JVM branch verbatim (low 16 bits summed)" A-ri64 bpos n))
