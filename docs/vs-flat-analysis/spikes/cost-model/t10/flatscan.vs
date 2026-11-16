(ns cm.flatscan (:require [vs.memstat :as m]))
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
;; A MEASUREMENT INSTRUMENT, not a format: 8,192 records {:id i :name "station" :score (* 1.5 i) :active true} held three
;; ways — a vector of maps, a vector of fixed-layout structs, and one packed table in a reserved memory window with a
;; root of column offsets — and one field read per iteration from each, written the way today's compiler types it.
;; The packed table: [n:i32][off-id:i32][off-score:i32][off-score2:i32][off-active:i32] then the columns
;; id i32 · score f64 · score2 i64 (the score in halves, a fixed-point long) · active u8. 21 bytes a record.
;; It proves what a flat-shaped read costs from ordinary VS source today. It is not Eve's EVS1 container: no type key,
;; no digest, no strings, no checked gate, and the window is not a value.
(deftype Rec [^:int32 ident ^:float64 score ^:boolean active])
(def N 8192)
(defn build-maps [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v {:id i :name "station" :score (* 1.5 i) :active true})) (persistent! v))))
(defn build-recs [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v (Rec. i (* 1.5 i) true))) (persistent! v))))
(defn build-flat [w n]
  (let [oid 20 osc (+ 20 (* 4 n)) os2 (+ osc (* 8 n)) oac (+ os2 (* 8 n))]
    (mmap/i32! w n) (mmap/i32! (+ w 4) oid) (mmap/i32! (+ w 8) osc) (mmap/i32! (+ w 12) os2) (mmap/i32! (+ w 16) oac)
    (loop [i 0]
      (when (< i n)
        (mmap/i32! (+ w (+ oid (* 4 i))) i)
        (mmap/f64! (+ w (+ osc (* 8 i))) (* 1.5 i))
        (mmap/i64! (+ w (+ os2 (* 8 i))) (* 3 i))
        (mmap/u8! (+ w (+ oac i)) 1)
        (recur (inc i))))
    w))
;; helpers, defined before their callers (templates)
(defn col-off [b c] (mmap/i32 (+ b (* 4 c))))
(defn i32-at [b off r] (mmap/i32 (+ b (+ off (* 4 r)))))
(defn i64-at [b off r] (mmap/i64 (+ b (+ off (* 8 r)))))

;; ---- packed ----
(defn F-col-i32   [b0 n] (loop [i 0 s 0 b b0 o (mmap/i32 (+ b0 4))] (if (< i n) (recur (inc i) (+ s (mmap/i32 (+ b (+ o (* 4 (bit-and i 8191)))))) b o) s)))
(defn F-slot-i32  [b0 n] (loop [i 0 s 0 b b0] (if (< i n) (recur (inc i) (+ s (mmap/i32 (+ b (+ (mmap/i32 (+ b 4)) (* 4 (bit-and i 8191)))))) b) s)))
(defn F-help-i32  [b0 n] (loop [i 0 s 0 b b0] (if (< i n) (let [r (bit-and i 8191) o (col-off b 1) x (i32-at b o r)] (recur (inc i) (+ s x) b)) s)))
(defn F-nest-i32  [b0 n] (loop [i 0 s 0 b b0] (if (< i n) (recur (inc i) (+ s (i32-at b (col-off b 1) (bit-and i 8191))) b) s)))
(defn F-col-i64   [b0 n] (loop [i 0 s 0 b b0 o (mmap/i32 (+ b0 12))] (if (< i n) (recur (inc i) (+ s (mmap/i64 (+ b (+ o (* 8 (bit-and i 8191)))))) b o) s)))
(defn F-col-f64   [b0 n] (loop [i 0 s 0.0 b b0 o (mmap/i32 (+ b0 8))] (if (< i n) (recur (inc i) (+ s (mmap/f64 (+ b (+ o (* 8 (bit-and i 8191)))))) b o) s)))
(defn F-col-u8    [b0 n] (loop [i 0 s 0 b b0 o (mmap/i32 (+ b0 16))] (if (< i n) (recur (inc i) (if (= (mmap/u8 (+ b (+ o (bit-and i 8191)))) 1) (inc s) s) b o) s)))
(defn F-two       [b0 n] (loop [i 0 s 0 b b0 o1 (mmap/i32 (+ b0 4)) o2 (mmap/i32 (+ b0 12))] (if (< i n) (let [r (bit-and i 8191)] (recur (inc i) (+ s (+ (mmap/i32 (+ b (+ o1 (* 4 r)))) (mmap/i64 (+ b (+ o2 (* 8 r)))))) b o1 o2)) s)))
;; ---- persistent, each in its best shape today (a let-bound index) ----
(defn P-map-id    [v n] (loop [i 0 s 0] (if (< i n) (let [r (bit-and i 8191)] (recur (inc i) (+ s (:id (nth v r))))) s)))
(defn P-map-score [v n] (loop [i 0 s 0.0] (if (< i n) (let [r (bit-and i 8191)] (recur (inc i) (+ s (:score (nth v r))))) s)))
(defn P-rec-id    [v n] (loop [i 0 s 0] (if (< i n) (let [r (bit-and i 8191)] (recur (inc i) (+ s (.-ident (nth v r))))) s)))
(defn P-rec-score [v n] (loop [i 0 s 0.0] (if (< i n) (let [r (bit-and i 8191)] (recur (inc i) (+ s (.-score (nth v r))))) s)))
(defn P-rec-active [v n] (loop [i 0 s 0] (if (< i n) (let [r (bit-and i 8191)] (recur (inc i) (if (.-active (nth v r)) (inc s) s))) s)))

(def sink (atom nil))
(defn mem [what f]
  (reset! sink nil) (m/lap!)
  (reset! sink (f N))
  (let [lap (m/lap!) ab (m/lap-bytes lap)]
    (println (str "MEM|" what "|" N "|alloc " (nth ab 0) " B|kept " (- (nth ab 0) (nth ab 1)) " B|kept/record " (quot (- (nth ab 0) (nth ab 1)) N)))))
(mem "vector of 4-key maps" build-maps)
(def maps @sink)
(mem "vector of structs (int32, float64, boolean)" build-recs)
(def recs @sink)
(def w (build-flat (mmap/reserve! 262144) N))
(println (str "MEM|packed table in a reserved window|" N "|" (+ 20 (* 21 N)) " B by construction|kept/record 21"))

(let [n 200000]
  (bench "packed: i32 column, its offset read once" F-col-i32 w n)
  (bench "packed: i32 field through the root's offset slot, every read" F-slot-i32 w n)
  (bench "packed: the same through helper fns, let around the recur" F-help-i32 w n)
  (bench "packed: the same through helper fns, nested" F-nest-i32 w n)
  (bench "packed: i64 column (fixed-point score)" F-col-i64 w n)
  (bench "packed: f64 column" F-col-f64 w n)
  (bench "packed: u8 column as a test" F-col-u8 w n)
  (bench "packed: two fields of the row (i32 + i64)" F-two w n)
  (bench "maps: (:id (nth v r)) + sum" P-map-id maps n)
  (bench "maps: (:score (nth v r)) + double sum" P-map-score maps n)
  (bench "structs: int32 field of (nth v r) + sum" P-rec-id recs n)
  (bench "structs: float64 field of (nth v r) + double sum" P-rec-score recs n)
  (bench "structs: boolean field of (nth v r) as a test" P-rec-active recs n))
