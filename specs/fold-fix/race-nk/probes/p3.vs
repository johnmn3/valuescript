;; PROBE p3 (measuring aid): the cost of reading a file through wasi/pread! alone, no scan.
;;   vs-mesh p3.threads.wasm --workers 1 -- <file> <block-bytes>
(ns readprobe)
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def bs (parse-long (nth args 1 "8388608")))
(def w (mmap/reserve! (+ bs 65536)))
(defn rd [fd size]
  (loop [pos 0 n 0]
    (if (< pos size)
      (let [want (min bs (- size pos)) got (wasi/pread! fd pos w want)]
        (if (= got want) (recur (+ pos got) (inc n)) -1))
      n)))
(def fd (wasi/open file))
(def size (wasi/file-size fd))
(def t0 (System/nanoTime))
(def n1 (rd fd size))
(def t1 (System/nanoTime))
(def n2 (rd fd size))
(def t2 (System/nanoTime))
(println "READ size" size "bs" bs "calls" n1 "first-ms" (quot (- t1 t0) 1000) "us second" (quot (- t2 t1) 1000) "us")
