(ns l06-par-equals-serial
  "L06 C1 (mesh leg): for every parallel-safe transducer and every
   size, =>> / => / pmap / pmap-sync answer the serial reference's elements in order -- printed one `l06-c1 <name>
   n=<n> ok=<true|false>` line per case, so the harness compares the untransformed run (plain wasmtime) with the
   --workers 2 and --workers 4 runs line by line; `l06-c1 spawned=<k>` is the engine's dispatch count (>= 2 under the
   mesh), `l06-c1 on-worker=<true|false>` whether a chunk fn ran on a worker (the worker half of
   test/core-census/cc_misc_03_test.vs, L09's CC-MISC-03: true under the mesh, false serial)."
  (:require [vs.thread :refer [thread-worker?]]))

(defn l06-data [seed n]
  (loop [x seed i 0 acc []]
    (if (< i n)
      (let [x2 (mod (+ (* 1103515245 x) 12345) 2147483648)]
        (recur x2 (inc i) (conj acc (mod x2 1000))))
      acc)))

(def sizes [1 2 1023 1024 1025 10000])

(defn say [nm n ok] (println (str "l06-c1 " nm " n=" n " ok=" ok)))

(js/kr.par_reset)
(doseq [n sizes]
  (let [d (l06-data 1 n)]
    (say "map" n (= (vec (x>> d (map inc))) (vec (=>> d (map inc)))))
    (say "filter" n (= (vec (x>> d (filter odd?))) (vec (=>> d (filter odd?)))))
    (say "remove" n (= (vec (x>> d (remove odd?))) (vec (=>> d (remove odd?)))))
    (say "keep" n (= (vec (x>> d (keep #(when (odd? %) (* 2 %))))) (vec (=>> d (keep #(when (odd? %) (* 2 %)))))))
    (say "mapcat" n (= (vec (x>> d (mapcat (fn [x] [x x])))) (vec (=>> d (mapcat (fn [x] [x x]))))))
    (say "cat" n (= (vec (x>> (map vector d) cat)) (vec (=>> (map vector d) cat))))
    (say "replace" n (= (vec (x>> d (replace {1 :one 2 :two}))) (vec (=>> d (replace {1 :one 2 :two})))))
    (say "thread-first" n (= (vec (x> d (map inc) (filter odd?))) (vec (=> d (map inc) (filter odd?)))))
    (say "pmap" n (= (vec (map inc d)) (vec (pmap inc d))))
    (say "pmap-sync" n (= (mapv inc d) (pmap-sync inc d)))))
(say "auto-par-distinct" 2048 (= (vec (distinct (map inc (range 2048)))) (vec (auto-par>> (range 2048) (map inc) (distinct)))))
(say "auto-par-take" 100000 (= (vec (take 100 (map inc (range 100000)))) (vec (auto-par>> (range 100000) (map inc) (take 100)))))
(say "par-xf-apply" 4096 (= (vec (sequence (comp (map inc) (filter odd?)) (range 4096)))
                            (vec (par-xf-apply (comp (map inc) (filter odd?)) (range 4096)))))
(println (str "l06-c1 on-worker=" (boolean (some true? (pmap-sync (fn [c] (thread-worker?)) (range 4096))))))
(println (str "l06-c1 spawned=" (js/kr.par_spawned)))
