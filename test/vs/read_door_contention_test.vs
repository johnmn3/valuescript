;; read_door_contention_test.vs — what a thread remembers between reads (program_runtime.vs THE READ, ONE DOOR, 2026-12-25)
;; is its own, and what it rests on is every thread's: a multimethod's method table, a record's type. One thread redefines a
;; method, then publishes the number the method now answers; every other thread reads the number first and calls second, so a
;; call that answers a smaller number answered from a table already replaced. `vs test` runs the futures on one thread, in
;; the order they are made, and pins only the last answers; the race itself is the mesh's.
;; Run it there: a program that calls (clojure.test/run-tests) over this file, `vs run` (a thread a core)
(ns vs.test.read-door-contention-test
  (:require [clojure.test :refer [deftest is]]))

(defmulti rc-m (fn [x] (:kind x)))
(defmethod rc-m :a [_] 0)
(defmethod rc-m :b [_] :b)
(defrecord RcP [kind n])
(defn rc-call [x] (rc-m x))
(defn rc-kind [x] (:kind x))
(defn rc-n [x] (:n x))

(deftest a-method-redefined-on-one-thread-is-seen-on-every-other
  (let [seen (atom 0) done (atom false) up (atom 0)
        writer (fn []
                 ;; until every reader is calling; bounded, since on one thread the readers run after the writer
                 (loop [spin 0] (when (and (< @up 3) (< spin 3000000)) (recur (inc spin))))
                 (loop [i 1]
                   (when (<= i 400)
                     (defmethod rc-m :a [_] i)
                     (reset! seen i)
                     (recur (inc i))))
                 (reset! done true) :written)
        reader (fn []
                 (swap! up inc)
                 (let [m {:kind :a} b {:kind :b} r (->RcP :a 5)]
                   (loop [calls 0 stale 0]
                     (let [over @done at-least @seen v (rc-call m) w (rc-call r) ok (= :b (rc-call b))
                           bad (if (and ok (>= v at-least) (>= w at-least)) stale (inc stale))]
                       (if over [bad calls (rc-call m)] (recur (inc calls) bad))))))]
    (let [w (future (writer)) r1 (future (reader)) r2 (future (reader)) r3 (future (reader))]
      (is (= :written @w))
      (println "calls while the method was being redefined:" (mapv (fn [r] (second @r)) [r1 r2 r3]))
      (is (= [0 400] (let [[bad _ v] @r1] [bad v])))
      (is (= [0 400] (let [[bad _ v] @r2] [bad v])))
      (is (= [0 400] (let [[bad _ v] @r3] [bad v]))))))

(deftest fields-and-keywords-read-on-every-thread
  (let [ps (mapv (fn [i] (->RcP (if (odd? i) :odd :even) i)) (range 64))
        ms (mapv (fn [i] {:kind (if (odd? i) :odd :even) :n i (keyword (str "x" i)) i}) (range 64))
        work (fn [seed]
               (loop [i 0 bad 0]
                 (if (= i 20000)
                   bad
                   (let [j (mod (+ seed (* 7 i)) 64) p (nth ps j) m (nth ms j) k (if (odd? j) :odd :even)]
                     (recur (inc i)
                            (if (and (= k (rc-kind p)) (= k (rc-kind m)) (= j (rc-n p)) (= j (rc-n m))) bad (inc bad)))))))
        fs [(future (work 1)) (future (work 2)) (future (work 3)) (future (work 4))]]
    (is (= [0 0 0 0] (mapv deref fs)))))
