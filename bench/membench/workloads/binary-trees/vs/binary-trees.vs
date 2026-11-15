;; binary-trees — Benchmarks Game task, written from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful.
;;
;; Same algorithm as the C reference (../c/binary-trees.c). A tree node
;; is a 2-element vector [left right]; a leaf is [nil nil] — one slab
;; block allocation per node, exactly the value the slab gives the
;; program; no pool, arena, or free list exists to reach for in VS.
;; Run on both hosts: wasmtime (compiled) and Node (vs run).
(ns binary-trees)

(defn make-tree [depth]
  (if (<= depth 0)
    [nil nil]
    [(make-tree (dec depth)) (make-tree (dec depth))]))

(defn item-check [node]
  (if (nil? (first node))
    1
    (+ 1 (item-check (first node)) (item-check (second node)))))

(def args (filter #(not= "--" %) *command-line-args*))
(def n (if (first args) (parse-long (first args)) 21))
(def min-depth 4)
(def max-depth (if (> (+ min-depth 2) n) (+ min-depth 2) n))
(def stretch-depth (inc max-depth))

(println (str "stretch tree of depth " stretch-depth
              "\t check: " (item-check (make-tree stretch-depth))))

(def long-lived (make-tree max-depth))

(loop [depth min-depth]
  (when (<= depth max-depth)
    (let [iterations (bit-shift-left 1 (+ (- max-depth depth) min-depth))
          check (loop [i 0 sum 0]
                  (if (< i iterations)
                    (recur (inc i) (+ sum (item-check (make-tree depth))))
                    sum))]
      (println (str iterations "\t trees of depth " depth "\t check: " check))
      (recur (+ depth 2)))))

(println (str "long lived tree of depth " max-depth
              "\t check: " (item-check long-lived)))
