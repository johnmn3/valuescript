;; Concurrent lazy-seq forcing stress — P0-15 regression test.
;;
;; lazy_realize -> eval_ir pops class-6 pool blocks for IR_CALL_N arg
;; staging; two workers forcing lazy seqs concurrently must not pop the
;; same block and corrupt each other's evaluator scratch. Each worker
;; forces distinct lazy seqs and verifies exact contents.
;;
;; Serial:   vs compile test_lazy_forcing.vs -o t.wasm
;;           wasmtime run -W exceptions=y -W shared-memory=y t.wasm
;;           (thread-future runs inline)
;; Parallel: transform with vs/wasm-threads/transform.py, run under a
;;           mesh host with --workers 4.
(ns test-lazy-forcing
  (:require [vs.thread :refer [thread-future thread-join]]))

;; A 4-element lazy seq; each step is a call form so realization runs
;; eval_ir's IR_CALL_N path (the pool user).
(defn make-lazy [seed]
  (lazy-seq
    (cons (+ seed 0)
      (lazy-seq
        (cons (+ seed 10)
          (lazy-seq
            (cons (+ seed 20)
              (lazy-seq
                (cons (+ seed 30) nil)))))))))

(defn check-lazy [s seed]
  (and (= (nth s 0) seed)
       (= (nth s 1) (+ seed 10))
       (= (nth s 2) (+ seed 20))
       (= (nth s 3) (+ seed 30))
       (= (count s) 4)))

;; One worker: force two distinct seqs fully (nth forces realization),
;; verify exact contents, answer 1/0.
(defn worker [base]
  (let [a (make-lazy base)
        b (make-lazy (+ base 50))]
    (nth a 3) (nth b 3)
    (if (and (check-lazy a base) (check-lazy b (+ base 50))) 1 0)))

(def futures
  (loop [i 0 futs []]
    (if (>= i 4)
      futs
      (let [base (* i 100)]
        (recur (inc i) (conj futs (thread-future (fn [] (worker base)))))))))

(def total
  (reduce (fn [n fut] (+ n (thread-join fut))) 0 futures))

(println (str "workers-ok=" total "/4"))
(if (= total 4)
  (println "PASS: 8 lazy seqs forced concurrently, all verified")
  (println "FAIL: concurrent lazy-seq forcing mismatch"))
