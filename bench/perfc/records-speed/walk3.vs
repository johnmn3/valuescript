(ns vs.bench.records-walk3
  "walk3 <list-file> — the byte read in a closure against the same read on a fn parameter, then walk.vs's split: read every module the list names (one path a line),
   then walk each one's code bodies for memory immediates as vs.toolchain.records mem-offsets walks them, then only the
   section and body headers. Prints `WALK <phase> <modules> <ms> <bytes>`. Run as micro.vs is."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.wasm :as wasm]))

(defn- now [] (System/currentTimeMillis))

(def ^:private op-class
  (let [a (int-array 256)]
    (dotimes [i 256]
      (aset a i (cond (or (<= i 0x01) (= i 0x05) (= i 0x0b) (= i 0x0f) (= i 0x1a) (= i 0x1b) (= i 0xd1) (= i 0x0a) (= i 0x19) (<= 0x45 i 0xc4)) 0
                      (or (= i 0x0c) (= i 0x0d) (= i 0x07) (= i 0x18) (= i 0x08) (= i 0x09) (<= 0x20 i 0x26) (= i 0x41) (= i 0x42)
                          (= i 0x10) (= i 0x12) (= i 0xd2)) 1
                      (or (<= 0x28 i 0x3e) (= i 0x11) (= i 0x13)) 2
                      :else 9)))
    a))

(defn- step [s p]
  (let [op (.charCodeAt s p) c (aget op-class op)]
    (cond (= c 0) (inc p)
          (= c 1) (wasm/leb-end s (inc p))
          (= c 2) (wasm/leb-end s (wasm/leb-end s (inc p)))
          :else (wasm/instr-end s p))))

(defn- sections [s]
  (let [n (count s)]
    (loop [p 8 out []]
      (if (>= p n) out
          (let [sz (wasm/uleb s (inc p)) q (wasm/leb-end s (inc p))]
            (recur (+ q sz) (conj out [(.charCodeAt s p) q (+ q sz)])))))))

(defn- each-body [s a e f acc]
  (let [cnt (wasm/uleb s a)]
    (loop [k 0 p (wasm/leb-end s a) acc acc]
      (if (= k cnt) acc
          (let [sz (wasm/uleb s p) bs (wasm/leb-end s p) be (+ bs sz)
                nl (wasm/uleb s bs)
                is (loop [j 0 q (wasm/leb-end s bs)] (if (< j nl) (recur (inc j) (inc (wasm/leb-end s q))) q))]
            (recur (inc k) be (f acc bs is be)))))))

(defn- count-instrs
  "the instructions of every body: the walk alone, counted"
  [s]
  (let [oc op-class]
    (reduce (fn [acc [id a e]]
              (if (not= id 10) acc
                  (each-body s a e (fn [acc _ is be]
                                     (loop [p is acc acc]
                                       (if (>= p be) acc
                                           (let [op (.charCodeAt s p) c (aget oc op)]
                                             (recur (cond (= c 0) (inc p)
                                                          (= c 1) (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))
                                                          (= c 2) (let [q (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))]
                                                                    (loop [q q] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q)))))
                                                          :else (step s p))
                                                    (inc acc))))))
                             acc)))
            0 (sections s))))


(defn- body-instrs
  "count-instrs' inner walk as a top-level fn: the string is this fn's own parameter"
  [s is be acc]
  (let [oc op-class]
    (loop [p is acc acc]
      (if (>= p be) acc
          (let [op (.charCodeAt s p) c (aget oc op)]
            (recur (cond (= c 0) (inc p)
                         (= c 1) (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))
                         (= c 2) (let [q (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))]
                                   (loop [q q] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q)))))
                         :else (step s p))
                   (inc acc)))))))

(defn- count-instrs2 [s]
  (reduce (fn [acc [id a e]] (if (not= id 10) acc (each-body s a e (fn [acc _ is be] (body-instrs s is be acc)) acc))) 0 (sections s)))

(defn- byte-sum-param [s] (let [n (count s)] (loop [i 0 x 0] (if (< i n) (recur (inc i) (+ x (.charCodeAt s i))) x))))
(defn- byte-sum-closure [s] (let [n (count s) f (fn [] (loop [i 0 x 0] (if (< i n) (recur (inc i) (+ x (.charCodeAt s i))) x)))] (f)))

(defn- op-class-of
  "op-class's value for op, by comparisons on the byte (no table read)"
  [i]
  (cond (or (<= i 0x01) (= i 0x05) (= i 0x0b) (= i 0x0f) (= i 0x1a) (= i 0x1b) (= i 0xd1) (= i 0x0a) (= i 0x19) (and (>= i 0x45) (<= i 0xc4))) 0
        (or (= i 0x0c) (= i 0x0d) (= i 0x07) (= i 0x18) (= i 0x08) (= i 0x09) (and (>= i 0x20) (<= i 0x26)) (= i 0x41) (= i 0x42)
            (= i 0x10) (= i 0x12) (= i 0xd2)) 1
        (or (and (>= i 0x28) (<= i 0x3e)) (= i 0x11) (= i 0x13)) 2
        :else 9))

(defn- body-instrs-cmp
  "body-instrs with the class by comparisons inline (the common bytes first)"
  [s is be acc]
  (loop [p is acc acc]
    (if (>= p be) acc
        (let [op (.charCodeAt s p)]
          (recur (cond (and (>= op 0x45) (<= op 0xc4)) (inc p)
                       (or (and (>= op 0x20) (<= op 0x26)) (= op 0x41) (= op 0x10) (= op 0x0c) (= op 0x0d) (= op 0x42))
                       (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))
                       (and (>= op 0x28) (<= op 0x3e))
                       (let [q (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))]
                         (loop [q q] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q)))))
                       :else (let [c (op-class-of op)]
                               (cond (= c 0) (inc p)
                                     (= c 1) (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))
                                     (= c 2) (let [q (loop [q (inc p)] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q))))]
                                               (loop [q q] (if (< (.charCodeAt s q) 128) (inc q) (recur (inc q)))))
                                     :else (step s p))))
                 (inc acc))))))

(defn- count-instrs3 [s]
  (reduce (fn [acc [id a e]] (if (not= id 10) acc (each-body s a e (fn [acc _ is be] (body-instrs-cmp s is be acc)) acc))) 0 (sections s)))

(defn- lowbytes [s is be] (loop [p is n 0] (if (>= p be) n (recur (inc p) (if (< (.charCodeAt s p) 128) (inc n) n)))))
(defn- count-low [s]
  (reduce (fn [acc [id a e]] (if (not= id 10) acc (each-body s a e (fn [acc _ is be] (+ acc (lowbytes s is be))) acc))) 0 (sections s)))

(defn- lowbytes-long [s is be] (let [e (long be)] (loop [p (long is) n 0] (if (>= p e) n (recur (inc p) (if (< (.charCodeAt s p) 128) (inc n) n))))))
(defn- lowbytes-int [s is be] (let [e (int be)] (loop [p (int is) n 0] (if (>= p e) n (recur (inc p) (if (< (.charCodeAt s p) 128) (inc n) n))))))
(defn- lowbytes-plus [s is be] (let [e (+ be 0)] (loop [p (+ is 0) n 0] (if (>= p e) n (recur (inc p) (if (< (.charCodeAt s p) 128) (inc n) n))))))
(defn- lowbytes-count [s is be] (let [m (count s) e (min m be)] (loop [p (min m is) n 0] (if (>= p e) n (recur (inc p) (if (< (.charCodeAt s p) 128) (inc n) n))))))
(defn- count-low-v [f s]
  (reduce (fn [acc [id a e]] (if (not= id 10) acc (each-body s a e (fn [acc _ is be] (+ acc (f s is be))) acc))) 0 (sections s)))
(defn- headers [s] (reduce (fn [acc [id a e]] (if (not= id 10) acc (each-body s a e (fn [acc _ is be] (inc acc)) acc))) 0 (sections s)))

(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        t (now)
        mods (mapv (fn [p] (wasi/path-read p)) paths)
        bytes (reduce + 0 (map count mods))]
    (println (str "WALK read " (count mods) " " (- (now) t) " ms " bytes " bytes"))
    (let [t (now) n (reduce + 0 (map headers mods))] (println (str "WALK headers " (count mods) " " (- (now) t) " ms " n " bodies")))
    (let [t (now) n (reduce + 0 (map count-instrs mods))] (println (str "WALK instrs " (count mods) " " (- (now) t) " ms " n " instructions")))
    (let [t (now) n (reduce + 0 (map count-instrs2 mods))] (println (str "WALK instrs-param " (count mods) " " (- (now) t) " ms " n " instructions")))
    (let [t (now) n (reduce + 0 (map count-instrs3 mods))] (println (str "WALK instrs-cmp " (count mods) " " (- (now) t) " ms " n " instructions")))
    (let [t (now) n (reduce + 0 (map count-low mods))] (println (str "WALK lowbytes " (count mods) " " (- (now) t) " ms " n)))
    (doseq [[nm g] [["low-long" lowbytes-long] ["low-int" lowbytes-int] ["low-plus" lowbytes-plus] ["low-count" lowbytes-count]]] (let [t (now) n (reduce + 0 (map (fn [s] (count-low-v g s)) mods))] (println (str "WALK " nm " " (count mods) " " (- (now) t) " ms " n))))
    (let [t (now) n (reduce + 0 (map byte-sum-param mods))] (println (str "WALK bytesum-param " (count mods) " " (- (now) t) " ms " n)))
    (let [t (now) n (reduce + 0 (map byte-sum-closure mods))] (println (str "WALK bytesum-closure " (count mods) " " (- (now) t) " ms " n)))
    0))

(System/exit (bench))
