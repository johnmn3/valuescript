;; binary-trees — Benchmarks Game task, written from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful.
;;
;; Same algorithm as the C reference (../c/binary-trees.c). One object
;; allocation per node (a deftype instance), reclaimed by the GC when
;; the tree becomes unreachable — NO pool, arena, or free list, and no
;; GC tuning: default JVM + Clojure settings.
;;
;; Run: clojure -M binary_trees.clj [N]

(ns binary-trees)

(deftype Node [left right])

(defn make-tree [depth]
      (let [node (Node. nil nil)]
           (if (pos? depth)
               (Node. (make-tree (dec depth)) (make-tree (dec depth)))
               node)))

(defn item-check [^Node node]
      (if (nil? (.-left node))
          1
          ;; bench/jolt/binary_trees.clj also declares ns `binary-trees` (jolt's runner builds it by that name, membench
          ;; runs this file by path); clj-kondo merges the two, and jolt's copy has no item-check. It is defined right here
          #_{:clj-kondo/ignore [:unresolved-var]}
          (+ 1 (item-check (.-left node)) (item-check (.-right node)))))

(defn -main [& _]
      (let [min-depth 4
            arg (first *command-line-args*)
            n (if arg (Integer/parseInt arg) 21)
            max-depth (if (> (+ min-depth 2) n) (+ min-depth 2) n)
            stretch-depth (inc max-depth)
            tree (make-tree stretch-depth)]
           (printf "stretch tree of depth %d\t check: %d\n" stretch-depth (item-check tree))
           (let [long-lived (make-tree max-depth)]
                (loop [depth min-depth]
                      (when (<= depth max-depth)
                            (let [iterations (bit-shift-left 1 (+ (- max-depth depth) min-depth))
                                  check (loop [i 0 sum 0]
                                              (if (< i iterations)
                                                  (recur (inc i) (+ sum (item-check (make-tree depth))))
                                                  sum))]
                                 (printf "%d\t trees of depth %d\t check: %d\n" iterations depth check)
                                 (recur (+ depth 2)))))
                (printf "long lived tree of depth %d\t check: %d\n" max-depth (item-check long-lived)))
           (flush)))

(-main)
