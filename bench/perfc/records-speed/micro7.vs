(ns vs.bench.records-micro7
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


(defn- scan-forms
  "split-forms' scan with no call in its loop: each span's [start end) into the int-array buf (two ints a span) ->
   the number of spans"
  [t n buf]
  (let [n (+ n 0)]
    (loop [i 0 depth 0 start -1 k 0]
      (if (>= i n)
        (if (>= start 0) (do (aset buf (* 2 k) start) (aset buf (+ 1 (* 2 k)) n) (+ k 1)) k)
        (let [c (.charCodeAt t i)]
          (cond
            (= c 0x3b) (recur (loop [q i] (if (or (>= q n) (= (.charCodeAt t q) 10)) q (recur (+ q 1)))) depth start k)
            (= c 0x22)
            (let [s (if (< start 0) i start)
                  e (+ 1 (loop [q (+ i 1)] (if (>= q n) q (let [d (.charCodeAt t q)] (if (= d 0x22) q (if (= d 0x5c) (recur (+ q 2)) (recur (+ q 1))))))))]
              (if (= depth 0)
                (do (aset buf (* 2 k) s) (aset buf (+ 1 (* 2 k)) (if (< e n) e n)) (recur e depth -1 (+ k 1)))
                (recur e depth s k)))
            (= c 0x5c)
            (let [s (if (< start 0) i start)
                  e (loop [q (+ i 2)]
                      (if (< q n)
                        (let [d (.charCodeAt t q)]
                          (if (or (and (>= d 48) (<= d 57)) (and (>= d 65) (<= d 90)) (and (>= d 97) (<= d 122))
                                  (= d 170) (= d 178) (= d 179) (= d 181) (= d 185) (= d 186) (= d 188) (= d 189) (= d 190)
                                  (and (>= d 192) (not= d 215) (not= d 247)))
                            (recur (+ q 1)) q))
                        q))]
              (if (= depth 0)
                (do (aset buf (* 2 k) s) (aset buf (+ 1 (* 2 k)) (if (< e n) e n)) (recur e depth -1 (+ k 1)))
                (recur e depth s k)))
            (or (= c 0x28) (= c 0x5b) (= c 0x7b)) (recur (+ i 1) (+ depth 1) (if (< start 0) i start) k)
            (or (= c 0x29) (= c 0x5d) (= c 0x7d))
            (let [d (- depth 1)]
              (if (and (= d 0) (>= start 0))
                (do (aset buf (* 2 k) start) (aset buf (+ 1 (* 2 k)) (+ i 1)) (recur (+ i 1) d -1 (+ k 1)))
                (recur (+ i 1) d start k)))
            (and (not= depth 0) (>= start 0)) (recur (+ i 1) depth start k)
            (or (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 32)) (= c 133) (= c 160) (= c 0x2c))
            (if (>= start 0)
              (do (aset buf (* 2 k) start) (aset buf (+ 1 (* 2 k)) i) (recur (+ i 1) depth -1 (+ k 1)))
              (recur (+ i 1) depth start k))
            :else (recur (+ i 1) depth (if (< start 0) i start) k)))))))

(defn- split-c [t]
  (let [n (count t) buf (int-array (+ 2 n)) k (scan-forms t n buf)]
    (persistent! (reduce (fn [out j] (conj! out [(aget buf (* 2 j)) (aget buf (+ 1 (* 2 j)))])) (transient []) (range k)))))
(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        texts (vec (keep (fn [p] (let [r (wasi/path-read p)] (when-not (number? r) r))) paths))
        bytes (reduce + 0 (map count texts))]
    (println (str "MICRO-FILES " (count texts) " " bytes " bytes"))
    (let [t (now) a (mapv split-a texts)] (println (str "MICRO split-a " (count texts) " " (- (now) t) " ms " (reduce + 0 (map count a))))
         (let [t (now) b (mapv split-b texts)] (println (str "MICRO split-b " (count texts) " " (- (now) t) " ms " (reduce + 0 (map count b))))
              (println (str "MICRO-CHECK " (= a b))))
         (let [t (now) c (mapv split-c texts)] (println (str "MICRO split-c " (count texts) " " (- (now) t) " ms " (reduce + 0 (map count c)))) (println (str "MICRO-CHECK-C " (= a c)))))
    0))

(System/exit (bench))
