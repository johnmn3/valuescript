;; Retention probe 3: the lazy (map f lines) path. Which f, which consumer, and whether a scope toss frees it.
;;   wasmtime run ... --dir DATA::/ p3_lazy.wasm /r50000.txt <exp>
(ns p3-lazy
  (:require [clojure.string :as str] [vs.memstat :as m]))

(defn snap [tag]
  (let [c (m/classes) bs (m/block-sizes) live (:live c) c15 (m/c15)
        lb (reduce + 0 (map * (take 15 live) (take 15 bs)))]
    (println "SNAP" tag "regions" (vs.core/rt-region-ctr) "live-bytes" (+ lb (nth c15 2))
             "live" (take 15 live) "total" (take 15 (:total c)))))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def exp (second args))

(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) 1]))

(defn one [l] 1)
(defn pair [l] [l 1])
(defn sub3 [l] (subs l 0 3))
(defn cnt [k _] (inc k))

;; the reduce inside a defn: when it returns, does its scope's toss free the cells?
(defn red-in-fn [lines] (reduce cnt 0 (map parse-line lines)))
;; the seq walked by loop/next inside a defn: the loop rebinds s each step (the head is the initial binding only)
(defn loop-in-fn [lines] (loop [s (map parse-line lines) k 0] (if (seq s) (recur (next s) (inc k)) k)))
;; a lazy-seq written by hand (no map), parse-line per cell
(defn my-map [f s] (lazy-seq (when-let [s (seq s)] (cons (f (first s)) (my-map f (rest s))))))
;; the transducer spelling: no lazy seq at all
(defn xf-in-fn [lines] (transduce (map parse-line) cnt 0 lines))

(def lines (str/split-lines (slurp file)))
(snap "split")
(def result
  (case exp
    "one" (reduce cnt 0 (map one lines))
    "pair" (reduce cnt 0 (map pair lines))
    "sub3" (reduce cnt 0 (map sub3 lines))
    "parse" (reduce cnt 0 (map parse-line lines))
    "red-in-fn" (red-in-fn lines)
    "loop-in-fn" (loop-in-fn lines)
    "my-map" (reduce cnt 0 (my-map parse-line lines))
    "xf-in-fn" (xf-in-fn lines)
    "seq-of-vec" (reduce cnt 0 (seq lines))
    "twice" (do (red-in-fn lines) (snap "twice-mid") (red-in-fn lines))
    0))
(snap exp)
(println "RESULT" exp result)
