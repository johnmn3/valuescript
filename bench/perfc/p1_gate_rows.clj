;; p1_gate_rows — Perf-C wave 8, unit P1 (M5, the generic paths): THE HAND GATE (RUNBOOK §The loop step 1). Each
;; "hand-" row is the shape the change should make the compiler emit, written as an ordinary program and timed on the
;; shipped pair, beside the generic row it would replace (prim_rows.clj's). Same harness as prim_rows.clj.
;;   VS:   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p1_gate_rows.clj 100000
(ns perfc.p1-gate-rows)

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defrecord R [a b])
(deftype S [a b])                       ;; a deftype: already one struct block (macros.vs -leg-slab?, L20)
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [x] 1)
(defmethod mm :b [x] 2)

;; (a) records — generic: a typed hash map; hand: the struct block a deftype already is
(defn record-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b (R. i 2)))) acc)))
(defn hand-struct-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.-b (S. i 2)))) acc)))
(defn record-field [n] (let [r (R. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc))))
(defn record-field-dot [n] (let [r (R. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.-a r))) acc))))
(defn hand-struct-field [n] (let [s (S. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.-a s))) acc))))

;; (b) keywords — generic: = and a keyword-invoke; hand: identity
(defn kw-eq [n] (let [k :a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc))))
(defn hand-kw-identical [n] (let [k :a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? k :a) (inc acc) acc)) acc))))
(defn kw-lookup [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc))))
(defn kw-get [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m :b))) acc))))
(defn kw-mapcall [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (m :b))) acc))))

;; (c) dispatch — generic: a protocol call / a multimethod; hand: the cached (type → method) call made direct
(defn pm-t1 [t x] (+ x (.-k t)))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn hand-direct-method [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm-t1 t i))) acc))))
(defn mm-a [x] 1)
(defn mm-b [x] 2)
(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))
(defn hand-mm-cached [n]
  (let [a {:kind :a} b {:kind :b}]
    (loop [i 0 acc 0]
      (if (< i n)
        (let [x (if (even? i) a b) d (:kind x)]
          (recur (inc i) (+ acc (if (identical? d :a) (mm-a x) (mm-b x)))))
        acc))))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn -main [& args]
  (let [n (parse-long (first args))]
    (row "record-new" n #(record-new n))
    (row "hand-struct-new" n #(hand-struct-new n))
    (row "record-field" n #(record-field n))
    (row "record-field-dot" n #(record-field-dot n))
    (row "hand-struct-field" n #(hand-struct-field n))
    (row "kw-eq" n #(kw-eq n))
    (row "hand-kw-identical" n #(hand-kw-identical n))
    (row "kw-lookup" n #(kw-lookup n))
    (row "kw-get" n #(kw-get n))
    (row "kw-mapcall" n #(kw-mapcall n))
    (row "protocol-mono" n #(protocol-mono n))
    (row "hand-direct-method" n #(hand-direct-method n))
    (row "multimethod-call" n #(multimethod-call n))
    (row "hand-mm-cached" n #(hand-mm-cached n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
