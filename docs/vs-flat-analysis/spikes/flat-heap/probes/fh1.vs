(ns fh.one (:require [vs.memstat :as m]))
;; flat-heap probe 1 — A MEASUREMENT INSTRUMENT, not a format and not a design.
;; One kernel LEAF block (a STRING_LEAF from vs.core/rt-strleaf: 16-B type CID, length @16, payload @24) stands in for
;; "a flat chunk as one counted leaf block": the allocator hands it out once, the tally counts it as a leaf, an atom
;; can hold it, and its payload is read and written by the memory arms. It is not Eve's EVS1 chunk (no symbol table,
;; no shapes, no digest slot), and its content identity today is the string tier's (SHA-256 of the bytes at every
;; slot store) — which is one of the things this probe prices.
(defn now [] (System/nanoTime))
(defn cls-str [lap]
  (loop [c 0 acc ""]
    (if (< c 15)
      (recur (inc c) (if (pos? (nth lap c)) (str acc " c" c ":" (nth lap c) "/" (nth lap (+ 16 c))) acc))
      (str acc " c15:+" (nth lap 32) "-" (nth lap 33) "B"))))
(defn blocks [lap] (loop [c 0 a 0] (if (< c 15) (recur (inc c) (+ a (nth lap c))) a)))
(defn row [what n dt lap r]
  (let [ab (m/lap-bytes lap) a (nth ab 0) fr (nth ab 1)]
    (println (str "FH|" what "|n=" n "|ns/op x10=" (quot (* 10 dt) n) "|B alloc/op x10=" (quot (* 10 a) n)
                  "|B kept/op x10=" (quot (* 10 (- a fr)) n) "|blocks/op x100=" (quot (* 100 (blocks lap)) n)
                  "|r=" r "|" (cls-str lap)))))

(deftype Rec [^:int32 ident ^:float64 score ^:boolean active])
(defn build-maps [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v {:id i :name "station" :score (* 1.5 i) :active true})) (persistent! v))))
(defn build-recs [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v (Rec. i (* 1.5 i) true))) (persistent! v))))
;; the flat stand-in: 16 bytes a record, row-major, appended in order into ONE leaf block
;; [ident i32 @0][active u8 @4][name code u8 @5][pad @6][score in halves i64 @8]
(defn fill-rows [a n]
  (loop [i 0 p a]
    (if (< i n)
      (do (mmap/i32! p i) (mmap/u8! (+ p 4) 1) (mmap/u8! (+ p 5) 7) (mmap/i64! (+ p 8) (* 3 i))
          (recur (inc i) (+ p 16)))
      i)))
(defn build-flat [n]
  (let [s (vs.core/rt-strleaf (* 16 n))]
    (fill-rows (+ (vs.core/rt-addr s) 24) n)
    s))
(defn scan-id [a n] (loop [i 0 s 0 p a] (if (< i n) (recur (inc i) (+ s (mmap/i32 p)) (+ p 16)) s)))
(defn scan-score [a n] (loop [i 0 s 0 p a] (if (< i n) (recur (inc i) (+ s (mmap/i64 (+ p 8))) (+ p 16)) s)))
(defn point-id [a n] (loop [i 0 s 0 b a] (if (< i n) (recur (inc i) (+ s (mmap/i32 (+ b (* 16 (bit-and (* i 7919) 8191))))) b) s)))

(def sink (atom nil))
(defn build-row [what f n]
  (f 200)
  (reset! sink nil) (m/lap!)
  (let [t0 (now) v (f n) t1 (now)]
    (reset! sink v)
    (row what n (- t1 t0) (m/lap!) (if (nil? v) 0 1))))

(build-row "construct: vector of 4-key maps (persistent)" build-maps 10000)
(def maps @sink)
(build-row "construct: vector of fixed-layout structs" build-recs 10000)
(def recs @sink)
(build-row "construct: ONE leaf block, 16-B rows appended by memory arms" build-flat 10000)
(def flat @sink)
(def fa (+ (vs.core/rt-addr flat) 24))

(defn time-row [what f x n]
  (f x 2000)
  (m/lap!)
  (let [t0 (now) r (f x n) t1 (now)]
    (row what n (- t1 t0) (m/lap!) r)))
(time-row "scan: i32 field of every row of the leaf chunk" scan-id fa 10000)
(time-row "scan: i64 field of every row of the leaf chunk" scan-score fa 10000)
(time-row "point read: i32 field of a pseudo-random row of the leaf chunk" point-id fa 200000)

;; ---- what the allocator charges for one chunk, by size (alloc + the scope's free), no payload written ----
(defn churn [sz k] (loop [i 0 acc 0] (if (< i k) (let [s (vs.core/rt-strleaf sz)] (recur (inc i) (if (nil? s) acc (inc acc)))) acc)))
(defn churn-row [sz k]
  (churn sz 50)
  (m/lap!)
  (let [t0 (now) r (churn sz k) t1 (now)]
    (row (str "alloc + free of one leaf block, payload " sz " B") k (- t1 t0) (m/lap!) r)))
(churn-row 8 4000)
(churn-row 100 4000)
(churn-row 1000 4000)
(churn-row 4000 4000)
(churn-row 10000 4000)
(churn-row 16384 2000)
(churn-row 65536 2000)
(churn-row 262144 1000)
(churn-row 900000 400)

;; ---- memory.copy of one chunk ----
(def w (mmap/reserve! 2097152))
(defn copies [src k] (loop [i 0 d w s src] (if (< i k) (do (mmap/copy! d s 65536) (recur (inc i) d s)) i)))
(time-row "memory.copy of 65,536 B (one chunk's bytes)" copies fa 2000)

;; ---- the tally and a leaf chunk: built, held by an atom, let go — is the block given back? ----
(def b (atom nil))
(def c (atom 0))
(defn lifecycle [n] (reset! b (build-flat n)) (reset! b nil) 0)
(defn tick [k] (loop [i 0] (if (< i k) (do (reset! c i) (recur (inc i))) i)))
(def c15-0 (m/c15))
(lifecycle 10000)
(tick 8)
(def c15-1 (m/c15))
(println (str "FH|leaf chunk lifecycle (build 160,000 B in one leaf, reset! into an atom, reset! nil, 8 more writes)|class-15 census before " c15-0 "|after " c15-1))
(lifecycle 10000)
(lifecycle 10000)
(lifecycle 10000)
(tick 8)
(println (str "FH|after three more lifecycles|class-15 census " (m/c15)))

;; ---- an atom holding a flat leaf against an atom holding the persistent vector ----
(defn derefs [a k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (nil? @a) acc (inc acc))) acc)))
(def af (atom flat))
(def am (atom maps))
(time-row "deref of an atom holding the 160,000-B leaf chunk" derefs af 20000)
(time-row "deref of an atom holding the 10,000-map vector" derefs am 20000)
(def as (atom "station"))
(time-row "deref of an atom holding a 7-byte string" derefs as 20000)
(println "FH|done part 1")
