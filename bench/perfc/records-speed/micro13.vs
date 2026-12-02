(ns vs.bench.records-micro13
  "micro6 <sources-list> — split-forms two ways over real sources (each path a line): A the records tool's loop, its
   transient vector a loop variable; B the same scan with only numbers in the loop, each span conj!'d onto a transient
   kept in a one-slot array by a call. Prints `MICRO <op> <files> <ms> <spans>`; B's spans must equal A's. Run as micro.vs is."
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn- now [] (System/currentTimeMillis))

(defn- alnum? [c]
  (or (and (<= 48 c) (<= c 57)) (and (<= 65 c) (<= c 90)) (and (<= 97 c) (<= c 122))
      (contains? #{170 178 179 181 185 186 188 189 190} c) (and (>= c 192) (not= c 215) (not= c 247))))

(defn- find-nl [t i] (let [j (str/index-of t "\n" i)] (if (nil? j) -1 j)))

(defn- split-a [t]
  (let [n (count t)]
    (loop [i 0 depth 0 start -1 out (transient [])]
      (if (>= i n)
        (persistent! (if (>= start 0) (conj! out [start n]) out))
        (let [c (.charCodeAt t i)]
          (cond
            (= c 0x3b) (recur (let [j (find-nl t i)] (if (< j 0) n j)) depth start out)
            (= c 0x22)
            (let [s (if (< start 0) i start)
                  e (+ 1 (loop [q (+ i 1)] (if (>= q n) q (let [d (.charCodeAt t q)] (cond (= d 0x22) q (= d 0x5c) (recur (+ q 2)) :else (recur (+ q 1)))))))]
              (if (= depth 0) (recur e depth -1 (conj! out [s (min e n)])) (recur e depth s out)))
            (= c 0x5c)
            (let [s (if (< start 0) i start) e (loop [q (+ i 2)] (if (and (< q n) (alnum? (.charCodeAt t q))) (recur (+ q 1)) q))]
              (if (= depth 0) (recur e depth -1 (conj! out [s (min e n)])) (recur e depth s out)))
            (or (= c 0x28) (= c 0x5b) (= c 0x7b)) (recur (+ i 1) (+ depth 1) (if (< start 0) i start) out)
            (or (= c 0x29) (= c 0x5d) (= c 0x7d))
            (let [d (- depth 1)] (if (and (= d 0) (>= start 0)) (recur (+ i 1) d -1 (conj! out [start (+ i 1)])) (recur (+ i 1) d start out)))
            (and (not= depth 0) (>= start 0)) (recur (+ i 1) depth start out)
            (or (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 32)) (= c 133) (= c 160) (= c 0x2c))
            (if (>= start 0) (recur (+ i 1) depth -1 (conj! out [start i])) (recur (+ i 1) depth start out))
            :else (recur (+ i 1) depth (if (< start 0) i start) out)))))))

(defn- emit! [cell s e] (aset cell 0 (conj! (aget cell 0) [s e])) -1)

(defn- split-b [t]
  (let [n (count t) cell (make-array 1)]
    (aset cell 0 (transient []))
    (loop [i 0 depth 0 start -1]
      (if (>= i n)
        (do (when (>= start 0) (emit! cell start n)) (persistent! (aget cell 0)))
        (let [c (.charCodeAt t i)]
          (cond
            (= c 0x3b) (recur (let [j (find-nl t i)] (if (< j 0) n j)) depth start)
            (= c 0x22)
            (let [s (if (< start 0) i start)
                  e (+ 1 (loop [q (+ i 1)] (if (>= q n) q (let [d (.charCodeAt t q)] (cond (= d 0x22) q (= d 0x5c) (recur (+ q 2)) :else (recur (+ q 1)))))))]
              (if (= depth 0) (recur e depth (emit! cell s (if (< e n) e n))) (recur e depth s)))
            (= c 0x5c)
            (let [s (if (< start 0) i start) e (loop [q (+ i 2)] (if (and (< q n) (alnum? (.charCodeAt t q))) (recur (+ q 1)) q))]
              (if (= depth 0) (recur e depth (emit! cell s (if (< e n) e n))) (recur e depth s)))
            (or (= c 0x28) (= c 0x5b) (= c 0x7b)) (recur (+ i 1) (+ depth 1) (if (< start 0) i start))
            (or (= c 0x29) (= c 0x5d) (= c 0x7d))
            (let [d (- depth 1)] (if (and (= d 0) (>= start 0)) (recur (+ i 1) d (emit! cell start (+ i 1))) (recur (+ i 1) d start)))
            (and (not= depth 0) (>= start 0)) (recur (+ i 1) depth start)
            (or (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 32)) (= c 133) (= c 160) (= c 0x2c))
            (if (>= start 0) (recur (+ i 1) depth (emit! cell start i)) (recur (+ i 1) depth start))
            :else (recur (+ i 1) depth (if (< start 0) i start))))))))


(defn- form-end
  "inside a form: from p at depth d (>= 1), the position just past the closer that brings the depth to 0, n when the
   text ends first. Typed throughout: if / cond on < and >= only, no let, and, or or = (each puts the loop on the
   boxed path, ~0.4-1 us a byte; bench/perfc/records-speed/micro12.vs)"
  [t n p d]
  (let [n (+ n 0)]
    (loop [i (+ p 0) depth (+ d 0)]
      (if (>= i n)
        n
        (cond
          (< (.charCodeAt t i) 34) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 35)                                   ;; " a string: past its closing quote
          (recur (+ 1 (loop [q (+ i 1)]
                        (if (>= q n) q
                            (if (< (.charCodeAt t q) 34) (recur (+ q 1))
                                (if (< (.charCodeAt t q) 35) q
                                    (if (< (.charCodeAt t q) 92) (recur (+ q 1))
                                        (if (< (.charCodeAt t q) 93) (recur (+ q 2)) (recur (+ q 1)))))))))
                 depth)
          (< (.charCodeAt t i) 40) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 41) (recur (+ i 1) (+ depth 1))        ;; (
          (< (.charCodeAt t i) 42) (if (< depth 2) (+ i 1) (recur (+ i 1) (- depth 1)))   ;; )
          (< (.charCodeAt t i) 59) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 60)                                   ;; ; a comment: to its newline
          (recur (loop [q i] (if (>= q n) q (if (< (.charCodeAt t q) 10) (recur (+ q 1)) (if (< (.charCodeAt t q) 11) q (recur (+ q 1))))))
                 depth)
          (< (.charCodeAt t i) 91) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 92) (recur (+ i 1) (+ depth 1))        ;; [
          (< (.charCodeAt t i) 93)                                   ;; \ a char: the byte after it, then its alphanumerics
          (recur (loop [q (+ i 2)]
                   (if (>= q n) q
                       (if (cond (< (.charCodeAt t q) 48) false (< (.charCodeAt t q) 58) true (< (.charCodeAt t q) 65) false
                                 (< (.charCodeAt t q) 91) true (< (.charCodeAt t q) 97) false (< (.charCodeAt t q) 123) true
                                 (< (.charCodeAt t q) 170) false (< (.charCodeAt t q) 171) true (< (.charCodeAt t q) 178) false
                                 (< (.charCodeAt t q) 180) true (< (.charCodeAt t q) 181) false (< (.charCodeAt t q) 182) true
                                 (< (.charCodeAt t q) 185) false (< (.charCodeAt t q) 187) true (< (.charCodeAt t q) 188) false
                                 (< (.charCodeAt t q) 191) true (< (.charCodeAt t q) 192) false (< (.charCodeAt t q) 215) true
                                 (< (.charCodeAt t q) 216) false (< (.charCodeAt t q) 247) true (< (.charCodeAt t q) 248) false
                                 :else true)
                         (recur (+ q 1)) q)))
                 depth)
          (< (.charCodeAt t i) 93) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 94) (if (< depth 2) (+ i 1) (recur (+ i 1) (- depth 1)))   ;; ]
          (< (.charCodeAt t i) 123) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 124) (recur (+ i 1) (+ depth 1))       ;; {
          (< (.charCodeAt t i) 125) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 126) (if (< depth 2) (+ i 1) (recur (+ i 1) (- depth 1)))  ;; }
          :else (recur (+ i 1) depth))))))

(defn- split-d [t]
  (let [n (count t)]
    (loop [i 0 depth 0 start -1 out (transient [])]
      (if (>= i n)
        (persistent! (if (>= start 0) (conj! out [start n]) out))
        (let [c (.charCodeAt t i)]
          (cond
            (= c 0x3b) (recur (let [j (find-nl t i)] (if (< j 0) n j)) depth start out)
            (= c 0x22)
            (let [s (if (< start 0) i start)
                  e (+ 1 (loop [q (+ i 1)] (if (>= q n) q (let [d (.charCodeAt t q)] (cond (= d 0x22) q (= d 0x5c) (recur (+ q 2)) :else (recur (+ q 1)))))))]
              (if (= depth 0) (recur e depth -1 (conj! out [s (min e n)])) (recur e depth s out)))
            (= c 0x5c)
            (let [s (if (< start 0) i start) e (loop [q (+ i 2)] (if (and (< q n) (alnum? (.charCodeAt t q))) (recur (+ q 1)) q))]
              (if (= depth 0) (recur e depth -1 (conj! out [s (min e n)])) (recur e depth s out)))
            (or (= c 0x28) (= c 0x5b) (= c 0x7b))
            (if (= depth 0)
              (let [s (if (< start 0) i start) e (form-end t n (+ i 1) 1)] (recur e 0 -1 (conj! out [s e])))
              (recur (+ i 1) (+ depth 1) (if (< start 0) i start) out))
            (or (= c 0x29) (= c 0x5d) (= c 0x7d))
            (let [d (- depth 1)] (if (and (= d 0) (>= start 0)) (recur (+ i 1) d -1 (conj! out [start (+ i 1)])) (recur (+ i 1) d start out)))
            (and (not= depth 0) (>= start 0)) (recur (+ i 1) depth start out)
            (or (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 32)) (= c 133) (= c 160) (= c 0x2c))
            (if (>= start 0) (recur (+ i 1) depth -1 (conj! out [start i])) (recur (+ i 1) depth start out))
            :else (recur (+ i 1) depth (if (< start 0) i start) out)))))))
(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        texts (vec (keep (fn [p] (let [r (wasi/path-read p)] (when-not (number? r) r))) paths))
        bytes (reduce + 0 (map count texts))]
    (println (str "MICRO-FILES " (count texts) " " bytes " bytes"))
    (let [t (now) a (mapv split-a texts)] (println (str "MICRO split-a " (count texts) " " (- (now) t) " ms " (reduce + 0 (map count a))))
         (let [t (now) b (mapv split-d texts)] (println (str "MICRO split-d " (count texts) " " (- (now) t) " ms " (reduce + 0 (map count b))))
              (println (str "MICRO-CHECK-D " (= a b)))))
    0))

(System/exit (bench))
