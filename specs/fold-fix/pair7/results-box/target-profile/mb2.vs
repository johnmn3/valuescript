(ns mb2 (:require [clojure.string :as str]))
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn ms [a b] (/ (double (- b a)) 1000000.0))
(defn skip-lines__t [leaf p0 hi0 n0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long hi0)
        n (long n0)]
    (loop [q (long p0) k 0]
      (if (< k n)
        (if (< q hi)
          (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k))
          hi)
        q))))

(defn fold-rows__t [leaf lo0 hi0 w0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long hi0)
        w (long w0)]
    (loop [p (long lo0) ents 0]
      (if (< p hi)
        (let [;; the `;` of this line and the name's hash in one pass: (sc << 28) + hash, or -1 (a newline first, or none)
              sh (loop [q p a 0]
                   (if (< q hi)
                     (if (= (mmap/u8 (+ base q)) 59)
                       (+ (bit-shift-left q 28) a)
                       (if (= (mmap/u8 (+ base q)) 10)
                         -1
                         (recur (inc q) (bit-and (+ (- (bit-shift-left a 5) a) (mmap/u8 (+ base q))) 268435455))))
                     -1))]
          (if (< sh 0)
            -1
            (let [sc (bit-shift-right sh 28)
                  h (bit-and sh 268435455)
                  d (if (= (mmap/u8 (+ base (inc sc))) 45) (+ sc 2) (inc sc))
                  ;; the `.` after one to fifteen digits, or -1
                  dot (loop [q d]
                        (if (< q hi)
                          (if (= (mmap/u8 (+ base q)) 46)
                            q
                            (if (< (mmap/u8 (+ base q)) 48)
                              -1
                              (if (< 57 (mmap/u8 (+ base q))) -1 (recur (inc q)))))
                          -1))]
              (if (if (< dot 0) true (if (= dot d) true (< 15 (- dot d))))
                -1
                (let [ip (loop [q d a 0] (if (< q dot) (recur (inc q) (+ (* a 10) (- (mmap/u8 (+ base q)) 48))) a))
                      f (if (< (inc dot) hi) (- (mmap/u8 (+ base (inc dot))) 48) -1)
                      ;; the row's end: the byte after the one fraction digit is \n, or \r then \n, or the text's end
                      le (if (< (+ dot 2) hi)
                           (if (= (mmap/u8 (+ base (+ dot 2))) 10)
                             (+ dot 2)
                             (if (= (mmap/u8 (+ base (+ dot 2))) 13)
                               (if (< (+ dot 3) hi) (if (= (mmap/u8 (+ base (+ dot 3))) 10) (+ dot 3) -1) -1)
                               -1))
                           (+ dot 2))]
                  (if (if (< f 0) true (if (< 9 f) true (< le 0)))
                    -1
                    (let [tv (+ (* ip 10) f)
                          t (if (= d (inc sc)) tv (- 0 tv))
                          klen (- sc p)
                          ;; this key's slot: its own, or the first empty one of its probe run
                          i (loop [i (bit-and h 4095)]
                              (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 48))) 0)
                                i
                                (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 16))) h)
                                  (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 8))) klen)
                                    (if (= 1 (loop [k 0]
                                               (if (< k klen)
                                                 (if (= (mmap/u8 (+ base (+ (mmap/i64 (+ w (bit-shift-left i 6))) k)))
                                                        (mmap/u8 (+ base (+ p k))))
                                                   (recur (inc k))
                                                   0)
                                                 1)))
                                      i
                                      (recur (bit-and (inc i) 4095)))
                                    (recur (bit-and (inc i) 4095)))
                                  (recur (bit-and (inc i) 4095)))))
                          s (+ w (bit-shift-left i 6))]
                      (if (= (mmap/i64 (+ s 48)) 0)
                        (if (< ents 2047)
                          (do (mmap/i64! (+ w (+ 262144 (bit-shift-left ents 3))) i)
                              (mmap/i64! (+ w 278528) (inc ents))
                              (mmap/i64! s p)
                              (mmap/i64! (+ s 8) klen)
                              (mmap/i64! (+ s 16) h)
                              (mmap/i64! (+ s 24) t)
                              (mmap/i64! (+ s 32) t)
                              (mmap/i64! (+ s 40) t)
                              (mmap/i64! (+ s 48) 1)
                              (recur (inc le) (inc ents)))
                          -1)
                        (do (if (< t (mmap/i64 (+ s 24))) (mmap/i64! (+ s 24) t) nil)
                            (mmap/i64! (+ s 32) (+ (mmap/i64 (+ s 32)) t))
                            (if (< (mmap/i64 (+ s 40)) t) (mmap/i64! (+ s 40) t) nil)
                            (mmap/i64! (+ s 48) (inc (mmap/i64 (+ s 48))))
                            (recur (inc le) ents))))))))))
        ents))))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(defn table-map__t [leaf w]
  (let [n (mmap/i64 (+ w 278528))]
    (loop [k 0 m (transient {})]
      (if (< k n)
        (let [s (+ w (* 64 (mmap/i64 (+ w (+ 262144 (* k 8))))))
              ks (mmap/i64 s)
              m2 (assoc! m
                         (vs.core/bw-view leaf ks (+ ks (mmap/i64 (+ s 8))))
                         [(mmap/i64 (+ s 24)) (mmap/i64 (+ s 32)) (mmap/i64 (+ s 40)) (mmap/i64 (+ s 48))])]
          (mmap/i64! (+ s 48) 0)
          (recur (inc k) m2))
        (do (mmap/i64! (+ w 278528) 0)
            (persistent! m))))))

(def text (slurp file))
(def nb (vs.core/rt-text-bytes text))
(def e1 (skip-lines__t text 0 nb 250000))
(def e2 (skip-lines__t text e1 nb 250000))
(def w1 (mmap/reserve! 278536))
(def w2 (mmap/reserve! 278536))
(def t0 (System/nanoTime))
(def n1 (fold-rows__t text 0 e1 w1))
(def t1 (System/nanoTime))
(def m1 (table-map__t text w1))
(def t2 (System/nanoTime))
(def n2 (fold-rows__t text e1 e2 w2))
(def m2 (table-map__t text w2))
(def t3 (System/nanoTime))
(def m12 (merge-stats m1 m2))
(def t4 (System/nanoTime))
(def m0 (merge-stats {} m1))
(def t5 (System/nanoTime))
(def fs (loop [i 0 m {}] (if (< i 10) (recur (inc i) (merge-stats m m1)) m)))
(def t6 (System/nanoTime))
(def pm (reduce merge-stats {} (pmap (fn [x] x) [m1 m2 m1 m2 m1 m2 m1 m2 m1 m2])))
(def t7 (System/nanoTime))
(def pm2 (doall (pmap (fn [r] (inc r)) [1 2 3 4 5 6 7 8 9 10])))
(def t8 (System/nanoTime))
(println "names" n1 n2 (count m1) (count m12))
(println "fold-rows-250k-ms" (ms t0 t1) "table-map-ms" (ms t1 t2) "merge(m1,m2)-ms" (ms t3 t4) "merge({},m1)-ms" (ms t4 t5) "10 merges-ms" (ms t5 t6))
(println "pmap-identity-10maps+merge-ms" (ms t6 t7) "pmap-10-trivial-ms" (ms t7 t8))
