(def NAMES 131088)
(defn fmt-tenths [v]
  (let [neg (neg? v)
        a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))
(defn round-div [a b]
  (let [neg (neg? a)
        a (if neg (- a) a)
        q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))
(def dst (mmap/reserve! 1))
(defn ws [w]
  (loop [i 0
         out []]
    (if (>= i 4096)
      out
      (let [cnt (mmap/i32 (+ (+ w (* 32 i)) 12))]
        (recur (inc i)
               (if (> cnt 0)
                 (conj out (str (mmap/bytes (+ (+ w NAMES) (mmap/i32 (+ (+ w (* 32 i)) 20))) (mmap/i32 (+ (+ w (* 32 i)) 16)))
                            "="
                            (fmt-tenths (mmap/i32 (+ (+ w (* 32 i)) 4))) "/"
                            (fmt-tenths (round-div (mmap/i64 (+ (+ w (* 32 i)) 24)) cnt)) "/"
                            (fmt-tenths (mmap/i32 (+ (+ w (* 32 i)) 8)))))
                 out))))))
(defn g [] (ws dst))
(def e (g))
(println (count e))
