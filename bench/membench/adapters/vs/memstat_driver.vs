;; VS adapter (flagship) — a bench driver on vs.memstat.
;;
;; The adapter pattern: (lap!) at phase boundaries gives the per-class
;; allocation flow (blocks allocated/freed per size class), (lap-bytes)
;; turns it into bytes, and (snapshot) gives the live census. The driver
;; prints SNAPSHOT lines (vs.memstat/json of a full snapshot) for the
;; runner to capture, plus one interim-contract record per case.
;;
;; Conformance cases, both predicted from the class census:
;; A vec of a cached small int is exactly the persistent-vector trie:
;; 32-way nodes are class-14 blocks of (block-sizes) bytes. n = 100,000:
;; leaves ceil(n/32) = 3,125, then 98, then 4, root 1 -> 3,228 nodes.
;; A vec of (range 100000) adds one class-3 int block per uncached
;; value; ints 0..4095 come from the shared box cache and allocate
;; nothing, so 100,000 - 4,096 = 95,904 int blocks are predicted.
;; Verdicts anchor on the live-census delta (blocks retained), with the
;; lap's allocated bytes reported alongside: allocations must cover the
;; retained bytes.
(ns membench-vs-adapter
  (:require [vs.memstat :as m]))

(def n 100000)

(defn trie-nodes [n]
  (loop [level (quot (+ n 31) 32) total 0]
    (if (<= level 1)
      (+ total 1)
      (recur (quot (+ level 31) 32) (+ total level)))))

(defn live-delta-bytes [before after]
  (let [bs (m/block-sizes)]
    (reduce + (map (fn [c] (* (- (nth (:live (:classes after)) c)
                                  (nth (:live (:classes before)) c))
                              (nth bs c)))
                   (range 15)))))

(defn err-bp
  "error in basis points (1 bp = 0.01%), integer math only"
  [got want]
  (let [d (- got want) a (if (neg? d) (- d) d)]
    (quot (* a 10000) want)))

(defn snap-line [tag]
  (println (str "SNAPSHOT " tag " " (m/json (m/snapshot)))))

(defn run-case [tag build predicted tol-bp]
  (m/lap!)
  (let [before (m/snapshot)
        v (build)
        lap (m/lap!)
        after (m/snapshot)
        [alloc-by freed-by] (m/lap-bytes lap)
        alloc-count (reduce + (subvec lap 0 16))
        live (live-delta-bytes before after)
        ebp (err-bp live predicted)
        pass (and (<= ebp tol-bp) (>= alloc-by live))]
    (snap-line (str tag "-after"))
    (println (m/json {:adapter "vs-memstat"
                      :language "vs"
                      :adapter_quality "exact"
                      :alloc_bytes alloc-by
                      :alloc_count alloc-count
                      :live_bytes live
                      :conformance {:pattern tag
                                     :predicted_bytes predicted
                                     :reported_bytes live
                                     :error_bp ebp
                                     :tolerance_bp tol-bp
                                     :freed_bytes freed-by
                                     :class_live_delta (mapv - (:live (:classes after)) (:live (:classes before)))
                                     :sink (nth v 99999)
                                     :verdict (if pass "pass" "fail")}}))
    pass))

(let [bs (m/block-sizes)
      c14 (nth bs 14)
      c3 (nth bs 3)
      nodes (trie-nodes n)
      pred-a (* nodes c14)
      pred-b (+ pred-a (* 95904 c3))]
  (println (str "CENSUS block-sizes=" (m/json bs) " trie-nodes-100000=" nodes
                " pred-a=" pred-a " pred-b=" pred-b))
  (m/lap!)
  (snap-line "start")
  (let [a (run-case "A: (vec (repeat 100000 7)) — trie only, cached int"
                    (fn [] (vec (repeat n 7))) pred-a 50)
        b (run-case "B: (vec (range 100000)) — trie + uncached int blocks"
                    (fn [] (vec (range n))) pred-b 100)]
    (println (str "VS_ADAPTER_VERDICT=" (if (and a b) "PASS" "FAIL")))))
