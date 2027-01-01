(ns a3)
(defn once [f] (let [t (System/nanoTime)] (f) (quot (- (System/nanoTime) t) 1000)))
(defn allocs [f] (vs.core/start-alloc-tracking) (f) (reduce + (map :allocs (vs.core/stop-alloc-tracking))))
(defn row [nm f] (f) (println nm :allocs (allocs f) :us (mapv (fn [_] (once f)) (range 7))))
(doseq [n [1000 65536 1000000]]
  (let [b (byte-array n)]
    (dotimes [i n] (aset b i (unchecked-byte (+ 97 (rem i 26)))))
    (row (str n " all") #(String. b "UTF-8"))
    (row (str n " half") #(String. b 0 (quot n 2) "UTF-8"))
    (row (str n " last100") #(String. b (- n 100) 100 "UTF-8"))))
