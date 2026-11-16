(ns mb1 (:require [clojure.string :as str]))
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

(defn count-nl [leaf hi0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24)) hi (long hi0)]
    (loop [q 0 k 0] (if (< q hi) (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k)) k))))
(defn count-nl-scan [leaf hi0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24)) hi (long hi0)]
    (loop [q 0 k 0] (if (< q hi) (recur (inc (vs.core/rt-scan16 base q hi 10)) (inc k)) k))))
(defn sum-bytes [leaf hi0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24)) hi (long hi0)]
    (loop [q 0 a 0] (if (< q hi) (recur (inc q) (bit-xor a (mmap/u8 (+ base q)))) a))))
(defn sum-i64 [leaf hi0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24)) hi (long hi0)]
    (loop [q 0 a 0] (if (< q hi) (recur (+ q 8) (bit-xor a (mmap/i64 (+ base q)))) a))))
(def t0 (System/nanoTime))
(def text (slurp file))
(def t1 (System/nanoTime))
(def text2 (slurp file))
(def t2 (System/nanoTime))
(def nb (vs.core/rt-text-bytes text))
(def t3 (System/nanoTime))
(def c1 (count-nl text nb))
(def t4 (System/nanoTime))
(def c2 0)
(def t5 (System/nanoTime))
(def x1 (sum-bytes text nb))
(def t6 (System/nanoTime))
(def x2 (sum-i64 text (- nb 8)))
(def t7 (System/nanoTime))
(def w (mmap/reserve! 278536))
(def t8 (System/nanoTime))
(def nn (fold-rows__t text 0 nb w))
(def t9 (System/nanoTime))
(println "bytes" nb "nl" c1 c2 "x" x1 x2 "names" nn)
(println "slurp1-ms" (ms t0 t1) "slurp2-ms" (ms t1 t2) "textbytes-ms" (ms t2 t3))
(println "count-nl-ms" (ms t3 t4) "ns/B" (/ (- t4 t3) (double nb)))
(println "count-nl-scan16-ms" (ms t4 t5) "ns/B" (/ (- t5 t4) (double nb)))
(println "xor-u8-ms" (ms t5 t6) "ns/B" (/ (- t6 t5) (double nb)))
(println "xor-i64-ms" (ms t6 t7) "ns/B" (/ (- t7 t6) (double nb)))
(println "fold-rows-whole-ms" (ms t8 t9) "ns/row" (/ (- t9 t8) (double c1)) "ns/B" (/ (- t9 t8) (double nb)))
