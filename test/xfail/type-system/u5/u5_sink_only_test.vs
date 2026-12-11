;; vs-test-timeout: 300
;; gaps: TS-U5.1
(ns u5-sink-only-test
  "Unit 5, the sink-only claim (docs/type-system/U5-fused-pipelines.md §2.6, PLAN.md §5 and §6 \"sink-only\"): a fused
   pipeline allocates what its sink allocates over the same outputs and nothing else — no stage record, no chunk cell,
   no lazy carrier, no descriptor, no per-element builder. The reference `sink-alone` is the sink with nothing in front
   of it: the outputs pushed into one builder (sized when the stages keep the count) and sealed once. Per-element claims
   are differences between two sizes, so a call's constant cost cancels; every output stays below 4,096 so no number box
   enters a count. Red today: F1 lowers these sites through `persistent!` / `transient` and its run-time door chain
   (analyzer.vs f1-into-form, macros.vs auto-walk-fold), and the read-once sinks are built whole."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the sink and nothing else: the outputs pushed into one builder, sealed once
(defn- sink-alone [outs sized?]
  (let [k (count outs)]
    (loop [i 0 b (if sized? (vs.core/rt-acc-sized k) (vs.core/rt-accnew))]
      (if (< i k) (recur (inc i) (vs.core/rt-accpush b (nth outs i))) (vs.core/rt-accvec b)))))

;; the sites sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's
(defn- p-map-filter [v] (into [] (comp (map inc) (filter even?)) v))       ;; count not kept: an unsized builder
(defn- p-map [v] (into [] (map inc) v))                                     ;; count kept, v counted: a sized builder
(defn- p-chain [v] (into [] (filter even? (map inc v))))                    ;; the plain spelling of p-map-filter
(defn- p-sum [v] (reduce + 0 (filter even? (map inc v))))
(defn- p-sum2 [v] (->> v (map inc) (filter even?) (reduce +)))
(defn- p-xsum [v] (transduce (comp (map inc) (filter even?)) + 0 v))
(defn- p-count [v] (count (filter even? (map inc v))))
(defn- p-some [v] (some #(when (> % 100000) %) (map inc v)))                ;; never found: walks every element
(defn- p-set [v] (into #{} (map inc) v))
(defn- p-count-into [v] (count (into [] (comp (map inc) (filter even?)) v)))
(defn- p-mapv-filterv [v] (mapv inc (filterv even? v)))

(def ^:private v1 (vec (range 2000)))
(def ^:private v2 (vec (range 4000)))

(defn- per-elem-and-abs [p sized?]
  ;; [Δ fused, Δ sink-alone, fused - sink-alone at the smaller size], the outputs computed outside the counts
  (let [o1 (p v1) o2 (p v2)
        [_ f1] (allocs #(p v1)) [_ f2] (allocs #(p v2))
        [_ s1] (allocs #(sink-alone o1 sized?)) [_ s2] (allocs #(sink-alone o2 sized?))]
    [(- f2 f1) (- s2 s1) (- f1 s1)]))

(deftest the-vector-sink-is-the-only-allocation
  (testing "answers"
    (is (= (vec (filter even? (map inc (range 2000)))) (p-map-filter v1) (p-chain v1)))
    (is (= (vec (map inc (range 2000))) (p-map v1))))
  (testing "(into [] (comp (map inc) (filter even?)) v): an unsized builder, nothing else"
    (let [[df ds d0] (per-elem-and-abs p-map-filter false)]
      (is (= df ds) (str "per 2,000 elements: fused " df ", sink alone " ds))
      ;; the constant: the call's own entry; no comp, no descriptor, no stage record is built
      (is (<= d0 4) (str "fused - sink alone at 2,000: " d0))))
  (testing "(into [] (map inc) v): map keeps the count, so the builder is sized once"
    (let [[df ds d0] (per-elem-and-abs p-map true)]
      (is (= df ds) (str "per 2,000 elements: fused " df ", sink alone " ds))
      (is (<= d0 4) (str "fused - sink alone at 2,000: " d0))))
  (testing "the plain spelling is the same site"
    (let [[df ds _] (per-elem-and-abs p-chain false)]
      (is (= df ds)))))

(deftest scalar-sinks-allocate-nothing-an-element
  (doseq [[nm p want] [["reduce +" p-sum 1001000] ["->> reduce/2" p-sum2 1001000] ["transduce" p-xsum 1001000]
                       ["count" p-count 1000] ["some, not found" p-some nil]]]
    (testing nm
      (let [[r1 a1] (allocs #(p v1))
            [r2 a2] (allocs #(p v2))]
        (is (= want r1))
        (is (= a1 a2) (str nm ": " a1 " allocations at 2,000, " a2 " at 4,000"))
        ;; the one box of the answer, at most
        (is (<= a1 4) (str nm ": " a1))))))

(deftest a-set-sink-builds-one-set
  (let [o1 (p-set v1) o2 (p-set v2)
        set-alone (fn [outs] (persistent! (loop [i 0 t (transient #{})] (if (< i (count outs)) (recur (inc i) (conj! t (nth outs i))) t))))
        ov1 (vec o1) ov2 (vec o2)
        [_ f1] (allocs #(p-set v1)) [_ f2] (allocs #(p-set v2))
        [_ s1] (allocs #(set-alone ov1)) [_ s2] (allocs #(set-alone ov2))]
    (is (= (set (map inc (range 2000))) o1))
    (is (= (- f2 f1) (- s2 s1)) (str "per 2,000 elements: fused " (- f2 f1) ", one transient set " (- s2 s1)))))

(deftest a-read-once-sink-is-never-built
  (testing "(count (into [] xf v)): the vector is read once by count, so it is never built"
    (let [[r1 a1] (allocs #(p-count-into v1))
          [r2 a2] (allocs #(p-count-into v2))]
      (is (= [1000 2000] [r1 r2]))
      (is (= a1 a2) (str a1 " allocations at 2,000, " a2 " at 4,000"))))
  (testing "(mapv inc (filterv even? v)): the inner vector is owned and read once, so the outer sink is the only one"
    (let [[df ds d0] (per-elem-and-abs p-mapv-filterv false)]
      (is (= (mapv inc (filterv even? (range 2000))) (p-mapv-filterv v1)))
      (is (= df ds) (str "per 2,000 elements: fused " df ", sink alone " ds))
      (is (<= d0 4) (str "fused - sink alone at 2,000: " d0)))))
