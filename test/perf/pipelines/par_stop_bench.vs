;; par_stop_bench.vs — the instrument for ONE policy of type-system unit 5 (docs/type-system/U5-fused-pipelines.md §8,
;; PAR): a fused site whose reducing fn is a literal that mentions `reduced` — the walk's own `first` / `some` sinks
;; included — is no longer handed to the ordered parallel engine (analyzer.vs pl-par-refuses? (a)). Operator,
;; 2026-12-11, verbatim: "The changed parallel policy (a reducing fn that uses `reduced` is no longer handed to the
;; parallel engine) must be measured on their pair, not argued."
;;
;; ONE RUN HOLDS BOTH POLICIES. The policy reads the site's text: it refuses a reducing fn WRITTEN as a literal. Each
;; early-stop site is here twice:
;;   stop-at / first-at / some-at                    as a program writes it — under unit 5 the one-thread fused loop
;;   stop-at-split / first-at-split / some-at-split  the same steps and the same reducing fn, the fn handed in by
;;                                                   NAME — no pass sees a `reduced` at the site, so the engine takes
;;                                                   it under either policy: the split as PAR made it before
;; So on a pair that holds unit 5 a row and its -split twin differ by the policy and by nothing else, in one compile:
;;   bin/vs run --max-threads 4 test/perf/pipelines/par_stop_bench.vs
;; (nothing else on the box). No environment switch is used, on purpose: MEASURED 2026-12-11 on the shipped pair of
;; main 118cc688a50, a compiler switch (VS_PAR=0) set on a second `vs run` of the same file changed nothing (the first
;; run's definitions are reused), with or without VS_RUN_SESSION=0; only a copy of the file at a path no run had used
;; read it (the phase 0 receipt's §7).
;;
;; What it holds. `work` is a defn of this namespace doing 2,000 steps of integer arithmetic an element, so PAR calls
;; every site heavy and the engine splits from two elements (MIN 1); every seed is a vector, a counted source. `work`
;; answers its own argument, so a stop is placed by POSITION: k = 0 stops at the first element, k = n/2 in the
;; middle, k = n never.
;;   sum-all    the control: F is +, split under both policies — its row against the k = n rows says what the
;;              engine gave on this box in this run
;;   k = n      where the policy can LOSE: the site never stops; split, n elements over the workers; not split, n
;;              elements on one thread
;;   k = 0      where it can WIN: split, the engine runs whole slices before F sees its first output; not split, one
;;              element
;;
;; How to read a run. A pair that holds no unit 5 code splits both spellings, so each row and its twin agree: that
;; is the check that the twin stands for the split (the shipped pair's rows, the receipt's §7). On a pair that holds
;; unit 5 the plain rows are the policy as built and the -split rows the policy it replaced.
(ns parstopbench
  (:require [vs.memstat :as m]))

(defn measure [label n k f]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (f)
        t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!)
        ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " k=" k " result=" r " ms=" (long t)
                  " alloc=" (nth ab 0) " freed=" (nth ab 1) " kept=" (- (nth ab 0) (nth ab 1))))))

;; 2,000 steps of integer arithmetic, pure; the answer stays below 2^20
(defn heavy [x]
  (loop [i 0 a x]
    (if (< i 2000) (recur (inc i) (bit-and (+ (* a 31) i) 1048575)) a)))
;; the element itself, after the arithmetic: a stop is then a test of the element's position
(defn work [x] (if (< (heavy x) 0) -1 x))

(defn sum-all [v] (reduce + 0 (map work v)))

;; as written: the reducing fn is a literal at the site
(defn stop-at [v k] (reduce (fn [a x] (if (>= x k) (reduced a) (+ a x))) 0 (map work v)))
(defn first-at [v k] (first (filter (fn [x] (>= x k)) (map work v))))
(defn some-at [v k] (some (fn [x] (when (>= x k) x)) (map work v)))

;; the twins: the same steps, the reducing fn a parameter. first and some are spelled as the reduce the walk reads
;; them as (analyzer.vs f1-sink): F answers (reduced x) at the first output / at the first truthy answer.
(defn stop-at-split [f v] (reduce f 0 (map work v)))
(defn first-at-split [f v k] (reduce f nil (filter (fn [x] (>= x k)) (map work v))))
(defn some-at-split [f v] (reduce f nil (map work v)))

(defn run-size [n]
  (let [v (vec (range n))
        half (quot n 2)]
    (println (str "SIZE " n))
    (measure "sum-all" n "-" (fn [] (sum-all v)))
    (doseq [k [0 half n]]
      (measure "stop-at" n k (fn [] (stop-at v k)))
      (measure "stop-at-split" n k (fn [] (stop-at-split (fn [a x] (if (>= x k) (reduced a) (+ a x))) v))))
    (doseq [k [0 half n]]
      (measure "first-at" n k (fn [] (first-at v k)))
      (measure "first-at-split" n k (fn [] (first-at-split (fn [a x] (reduced x)) v k))))
    (doseq [k [0 half n]]
      (measure "some-at" n k (fn [] (some-at v k)))
      (measure "some-at-split" n k (fn [] (some-at-split (fn [a x] (if (>= x k) (reduced x) a)) v))))))

(run-size 1000)
(run-size 8000)
