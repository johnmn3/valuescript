(ns vs.bench.records-walk2
  "walk2 <list-file> — walk.vs and the flat walk (flat-offsets) side by side: read every module the list names (one path a line),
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


(defn- flat-offsets
  "the memory immediates of the instructions [p be) of s, summed (a stand-in for the record's set): ONE loop, one byte an
   iteration — mode 0 at an instruction, 1 skipping n LEBs, 2 the memarg's align LEB, 3 its offset LEB (r, m)"
  [s p be acc]
  (let [oc op-class]
    (loop [p p mode 0 n 0 r 0 m 1 acc acc]
      (if (>= p be)
        acc
        (let [c (.charCodeAt s p)]
          (cond
            (= mode 0)
            (if (and (>= c 0x28) (<= c 0x3e))
              (recur (inc p) 2 0 0 1 acc)
              (let [k (aget oc c)]
                (cond (= k 0) (recur (inc p) 0 0 0 1 acc)
                      (= k 1) (recur (inc p) 1 1 0 1 acc)
                      (= k 2) (recur (inc p) 1 2 0 1 acc)
                      (= c 0xfe) (let [q (step s p) sub (wasm/uleb s (inc p)) rr (wasm/leb-end s (inc p))]
                                   (if (= sub 3) (recur q 0 0 0 1 acc) (recur q 0 0 0 1 (+ acc (wasm/uleb s (wasm/leb-end s rr))))))
                      :else (recur (step s p) 0 0 0 1 acc))))
            (= mode 1) (if (< c 128) (if (= n 1) (recur (inc p) 0 0 0 1 acc) (recur (inc p) 1 (dec n) 0 1 acc)) (recur (inc p) 1 n 0 1 acc))
            (= mode 2) (if (< c 128) (recur (inc p) 3 0 0 1 acc) (recur (inc p) 2 0 0 1 acc))
            :else (if (< c 128) (recur (inc p) 0 0 0 1 (+ acc (+ r (* c m)))) (recur (inc p) 3 0 (+ r (* (- c 128) m)) (* m 128) acc))))))))

(defn- flat-walk [s]
  (reduce (fn [acc [id a e]] (if (not= id 10) acc (each-body s a e (fn [acc _ is be] (flat-offsets s is be acc)) acc))) 0 (sections s)))
(defn- headers [s] (reduce (fn [acc [id a e]] (if (not= id 10) acc (each-body s a e (fn [acc _ is be] (inc acc)) acc))) 0 (sections s)))

(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        t (now)
        mods (mapv (fn [p] (wasi/path-read p)) paths)
        bytes (reduce + 0 (map count mods))]
    (println (str "WALK read " (count mods) " " (- (now) t) " ms " bytes " bytes"))
    (let [t (now) n (reduce + 0 (map headers mods))] (println (str "WALK headers " (count mods) " " (- (now) t) " ms " n " bodies")))
    (let [t (now) n (reduce + 0 (map count-instrs mods))] (println (str "WALK instrs " (count mods) " " (- (now) t) " ms " n " instructions")))
    (let [t (now) n (reduce + 0 (map flat-walk mods))] (println (str "WALK flat " (count mods) " " (- (now) t) " ms " n " offset-sum")))
    0))

(System/exit (bench))
