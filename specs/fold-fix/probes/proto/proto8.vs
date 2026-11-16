(ns proto8 (:require [clojure.string :as str]))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))
(def text (wasi/path-read file))
(def nb (vs.core/rt-text-bytes text))
(def lim (vs.core/line-range-lim text nb))
;; E: three params — the leaf, the line's start, the count; hi read from the leaf inside
(defn skip-e [leaf p0 n0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (vs.core/rt-text-bytes leaf))
        n (long n0)]
    (loop [q (long p0) k 0]
      (if (< k n)
        (if (< q hi)
          (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k))
          (inc hi))
        q))))
(def te (System/nanoTime))
(def ee (skip-e text 0 500000))
(println "S-E three params, hi from the leaf: ms" (ms te) "end" ee)
;; F: the chunks cut by a second defn that calls E once a chunk
(defn chunks-f [leaf lim0 n]
  (let [hi (vs.core/rt-text-bytes leaf)]
    (loop [p 0 acc []]
      (if (< p lim0)
        (let [e (skip-e leaf p n)]
          (recur e (conj acc (vs.core/line-range leaf p (min e hi) (min e lim0)))))
        acc))))
(def tf (System/nanoTime))
(def cf (chunks-f text lim 20000))
(println "S-F 20000-line chunks through E: ms" (ms tf) "chunks" (count cf))
(def tg (System/nanoTime))
(def cg (chunks-f text lim 1))
(println "S-G 1-line chunks through E (500000 calls): ms" (ms tg) "chunks" (count cg))
