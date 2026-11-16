(ns proto9 (:require [clojure.string :as str]))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))
(def text (wasi/path-read file))
(def nb (vs.core/rt-text-bytes text))
(def lim (vs.core/line-range-lim text nb))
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
;; H: the chunks cut by a defn that is HANDED the skip fn (a value: the call cannot be inlined)
(defn chunks-h [skip leaf lim0 n]
  (let [hi (vs.core/rt-text-bytes leaf)]
    (loop [p 0 acc []]
      (if (< p lim0)
        (let [e (skip leaf p n)]
          (recur e (conj acc (vs.core/line-range leaf p (min e hi) (min e lim0)))))
        acc))))
(def th (System/nanoTime))
(def ch (chunks-h skip-e text lim 20000))
(println "S-H 20000-line chunks, skip handed over as a value: ms" (ms th) "chunks" (count ch))
(def th2 (System/nanoTime))
(def ch2 (chunks-h skip-e text lim 250000))
(println "S-H2 250000-line chunks, same: ms" (ms th2) "chunks" (count ch2))
;; I: the core cutter's shape through vs.core (what a core row calling the value would do): rt-call through apply
(def ti (System/nanoTime))
(def ei (apply skip-e [text 0 500000]))
(println "S-I skip through apply (its own frame, boxed operands): ms" (ms ti) "end" ei)
