(ns fh.two (:require [vs.memstat :as m]))
;; flat-heap probe 2 — A MEASUREMENT INSTRUMENT (see fh1.vs). What a leaf chunk costs where the system asks for its
;; content identity (an atom's slot, a parent's slot, =), what a pack walk written in the language costs, and what
;; one edit of the persistent form costs — the baselines the flat-heap spikes are compared with.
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
(defn build-maps [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v {:id i :name "station" :score (* 1.5 i) :active true})) (persistent! v))))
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
(def maps (build-maps 10000))
(def maps2 (build-maps 10000))
(def maps3 (build-maps 10000))
(def c64a (build-flat 4096))
(def c64b (build-flat 4096))
(def c160 (build-flat 10000))
(def small-a "station")
(def small-b "stationb")
(def vec-a [1 2 3])
(def vec-b [1 2 4])
(println "FH|built")

(defn once [what f]
  (m/lap!)
  (let [t0 (now) r (f) t1 (now)]
    (row what 1 (- t1 t0) (m/lap!) r)))
(defn time-row [what f x n]
  (f x 20)
  (m/lap!)
  (let [t0 (now) r (f x n) t1 (now)]
    (row what n (- t1 t0) (m/lap!) r)))
(defn time-row2 [what f x y n]
  (f x y 20)
  (m/lap!)
  (let [t0 (now) r (f x y n) t1 (now)]
    (row what n (- t1 t0) (m/lap!) r)))

(once "FIRST hash of a fresh 10,000-map vector" (fn [] (hash maps3)))
(once "SECOND hash of the same vector" (fn [] (hash maps3)))
(once "FIRST = of two separately built 10,000-map vectors" (fn [] (if (= maps maps2) 1 0)))
(once "SECOND = of the same two vectors" (fn [] (if (= maps maps2) 1 0)))

;; ---- SHA-256 of one chunk's bytes (the kernel's own row) ----
(defn shas [s k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (nil? (vs.core/rt-crypto-sha256 s)) acc (inc acc))) acc)))
(time-row "sha256 of a 65,536-B leaf (kernel row)" shas c64a 200)
(time-row "sha256 of a 160,000-B leaf (kernel row)" shas c160 100)

;; ---- an atom's slot: reset! between two values (each write makes the new value's slot image) ----
(def a (atom nil))
(defn flips [x y k] (loop [i 0] (if (< i k) (do (reset! a x) (reset! a y) (recur (inc i))) (* 2 i))))
(time-row2 "reset! of an atom between two 65,536-B leaf chunks (per reset!)" flips c64a c64b 100)
(time-row2 "reset! of an atom between two 7/8-byte strings (per reset!)" flips small-a small-b 2000)
(time-row2 "reset! of an atom between two 3-item vectors (per reset!)" flips vec-a vec-b 2000)
(time-row2 "reset! of an atom between two 10,000-map vectors (per reset!)" flips maps maps2 2000)

;; ---- a parent's slot: embedding a value by reference in a persistent map ----
(defn embeds [m x k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (nil? (assoc m :k x)) acc (inc acc))) acc)))
(def m0 {:a 1})
(time-row2 "assoc of a 65,536-B leaf chunk into a 1-key map" embeds m0 c64a 200)
(time-row2 "assoc of a 7-byte string into a 1-key map" embeds m0 small-a 2000)
(time-row2 "assoc of the 10,000-map vector into a 1-key map" embeds m0 maps 2000)

;; ---- equality ----
(defn eqs [x y k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (= x y) (inc acc) acc)) acc)))
(time-row2 "= of two separately built 10,000-map vectors (after the first)" eqs maps maps2 2000)
(time-row2 "= of two 65,536-B leaf chunks with equal bytes" eqs c64a c64b 200)
(time-row2 "= of a 65,536-B leaf chunk with itself" eqs c64a c64a 2000)
(defn hashes [x k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (nil? (hash x)) acc (inc acc))) acc)))
(time-row "hash of the 10,000-map vector (after the first)" hashes maps 2000)

;; ---- a pack walk written in the language: every record of the persistent vector read and appended to a leaf ----
(defn pack-rows [v a n]
  (loop [i 0 p a]
    (if (< i n)
      (let [r (nth v i)]
        (mmap/i32! p (:id r))
        (mmap/u8! (+ p 4) (if (:active r) 1 0))
        (mmap/u8! (+ p 5) (.-length (:name r)))
        (mmap/f64! (+ p 8) (:score r))
        (recur (inc i) (+ p 16)))
      i)))
(defn pack [v n]
  (let [s (vs.core/rt-strleaf (* 16 n))]
    (pack-rows v (+ (vs.core/rt-addr s) 24) n)
    s))
(def sink (atom nil))
(defn pack-row [what n]
  (pack maps 200)
  (reset! sink nil) (m/lap!)
  (let [t0 (now) v (pack maps n) t1 (now)]
    (reset! sink v)
    (row what n (- t1 t0) (m/lap!) 1)))
(pack-row "pack walk in .vs: 10,000 maps read (4 keys) and appended to one leaf" 10000)

;; ---- one edit of the persistent form ----
(defn edits [v k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (nil? (assoc-in v [(bit-and (* i 7919) 8191) :score] 2.5)) acc (inc acc))) acc)))
(time-row "assoc-in of one field of one of 10,000 maps (persistent path copy)" edits maps 500)
(def am (atom maps))
(defn swaps [k] (loop [i 0] (if (< i k) (do (swap! am assoc-in [(bit-and (* i 7919) 8191) :score] 2.5) (recur (inc i))) i)))
(defn swap-row [what k]
  (swaps 20)
  (m/lap!)
  (let [t0 (now) r (swaps k) t1 (now)]
    (row what k (- t1 t0) (m/lap!) r)))
(swap-row "swap! assoc-in of one field of one of 10,000 maps held by an atom" 500)
;; the flat stand-in for the same edit: the new 16-B row appended and one root word rewritten (no sharing structure)
(defn appends [a k] (loop [i 0 p (+ a 65536)] (if (< i k) (do (mmap/i32! p i) (mmap/i64! (+ p 8) 5) (mmap/i32! a (+ i 1)) (recur (inc i) (+ p 16))) i)))
(def w (mmap/reserve! 1048576))
(time-row "append of one 16-B row and a root word into a buffer (memory arms)" appends w 20000)
(println "FH|done part 2")
