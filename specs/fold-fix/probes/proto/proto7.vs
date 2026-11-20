(ns proto7 (:require [clojure.string :as str]))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))
(def text (wasi/path-read file))
(def nb (vs.core/rt-text-bytes text))
(def lim (vs.core/line-range-lim text nb))
;; A: typed by (long ...) casts — P1's shape
(defn skip-a [leaf p0 hi0 n0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24)) hi (long hi0) n (long n0)]
    (loop [q (long p0) k 0]
      (if (< k n)
        (if (< q hi)
          (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k))
          (+ hi 1))
        q))))
(def ta (System/nanoTime))
(def ea (skip-a text 0 nb 500000))
(println "S-A typed by casts: ms" (ms ta) "end" ea)
;; B: the shape I wrote in core.vs — no casts
(defn skip-b [leaf p hi n]
  (let [base (+ (vs.core/rt-addr leaf) 24)]
    (loop [q p k 0]
      (if (< k n)
        (if (< q hi)
          (recur (+ q 1) (if (= (mmap/u8 (+ base q)) 10) (+ k 1) k))
          (+ hi 1))
        q))))
(def tb (System/nanoTime))
(def eb (skip-b text 0 nb 20000))
(println "S-B no casts, 20000 lines only: ms" (ms tb) "end" eb)
;; C: one helper that cuts every chunk — the typed skip loop inside the loop that conjs the LineRanges
(defn chunks-c [leaf lim0 n0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (vs.core/rt-text-bytes leaf))
        lim (long lim0)
        n (long n0)]
    (loop [p 0 acc []]
      (if (< p lim)
        (let [e (loop [q p k 0]
                  (if (< k n)
                    (if (< q hi)
                      (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k))
                      (inc hi))
                    q))]
          (recur e (conj acc (vs.core/line-range leaf p (min e hi) (min e lim)))))
        acc))))
(def tc (System/nanoTime))
(def cc (chunks-c text lim 20000))
(println "S-C one helper, 20000-line chunks: ms" (ms tc) "chunks" (count cc))
;; D: the core cutter as built in pair 2
(def td (System/nanoTime))
(def cd (vs.core/prog-h-fold-line-chunks text 250000))
(println "S-D vs.core/prog-h-fold-line-chunks (pair 2's): ms" (ms td) "chunks" (count cd))
