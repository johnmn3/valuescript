(ns census.stages
  (:require [clojure.string :as str]))
;; Where each c12 probe's allocations go: allocations a unit of one stage at a time, over inputs made before the count
;; starts. args: <n>

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [r (f)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(defn row [label n f]
  (let [[r a] (measure f)]
    (println (format "%-34s %8.2f  %s" label (/ (double a) n) (pr-str r)))))

(defn each [n f] (loop [i 0 t 0] (if (< i n) (recur (inc i) (+ t (count (f i)))) t)))

(let [n (long (parse-long (first *command-line-args*)))
      lines (mapv (fn [i] (str/join "," [i (* i i) (str "id-" (mod i 97)) (if (even? i) "even" "odd")])) (range n))
      kvs (mapv #(str "k" (mod % 9) "=" (- (mod (* % 7919) 2001) 1000)) (range n))
      text (str/join ";" kvs)
      parts (mapv #(str/split % #"=") kvs)]
  (println "-- str_join_build")
  (row "str 2 pieces" n #(each n (fn [i] (str "id-" (mod i 97)))))
  (row "str 7 pieces (the line)" n
       #(each n (fn [i] (str i "," (* i i) "," "id-" (mod i 97) "," (if (even? i) "even" "odd")))))
  (row "str/join of a literal vector" n
       #(each n (fn [i] (str/join "," [i (* i i) (str "id-" (mod i 97)) (if (even? i) "even" "odd")]))))
  (row "apply str (interpose nl lines)" n #(count (apply str (interpose "\n" lines))))
  (row "str/join nl lines" n #(count (str/join "\n" lines)))
  (row "str/upper-case text" n #(count (str/upper-case text)))
  (println "-- split_parse")
  (row "str of the pair" n #(each n (fn [i] (str "k" (mod i 9) "=" (- (mod (* i 7919) 2001) 1000)))))
  (row "str/join ; kvs" n #(count (str/join ";" kvs)))
  (row "str/split text #;" n #(count (str/split text #";")))
  (row "str/split kv #=" n #(each n (fn [i] (str/split (nth kvs i) #"="))))
  (row "reduce update fnil parse-long" n
       #(count (reduce (fn [m [k v]] (update m k (fnil + 0) (parse-long v))) {} parts)))
  (println "-- format_pad")
  (row "format %08d" n #(each n (fn [i] (format "%08d" i))))
  (row "format %-6s" n #(each n (fn [i] (format "%-6s" "r1"))))
  (row "format %10.2f" n #(each n (fn [i] (format "%10.2f" (/ (mod (* i 7919) 100000) 7.0)))))
  (row "format %x" n #(each n (fn [i] (format "%x" i))))
  (row "format, the row" n
       #(each n (fn [i] (format "%08d|%-6s|%10.2f|%x" i (str "r" (mod i 1000)) (/ (mod (* i 7919) 100000) 7.0) i)))))
