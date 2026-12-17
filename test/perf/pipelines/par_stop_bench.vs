;; par_stop_bench.vs — the instrument for ONE policy of type-system unit 5 (docs/type-system/U5-fused-pipelines.md §8,
;; PAR): a fused site whose reducing fn is a literal that mentions `reduced` — the walk's own `first` / `some` sinks
;; included — is no longer handed to the ordered parallel engine (analyzer.vs pl-par-refuses? (a)). Operator,
;; 2026-12-11, verbatim: "The changed parallel policy (a reducing fn that uses `reduced` is no longer handed to the
;; parallel engine) must be measured on their pair, not argued."
;;
;; ONE RUN HOLDS BOTH POLICIES AND THE ONE-THREAD LOOP, on any pair. The policy reads the site's text: it refuses a
;; reducing fn WRITTEN as a literal. And the engine takes a site at run time only over a counted seed, a vector or a
;; line view (vs.core/prog-h-fold-counted?). So each early-stop site is here three times:
;;   stop-at / first-at / some-at    as a program writes it, over a vector — under unit 5 the one-thread fused loop;
;;                                   on a pair without unit 5, split
;;   …-split                         the same steps and the same reducing fn, the fn handed in by NAME — no pass
;;                                   sees a `reduced` at the site, so the engine takes it under either policy: the
;;                                   split as PAR made it before
;;   …-one                           the as-written site again, over a LIST of the same elements: the engine's own
;;                                   test sends it down the site's one-thread arm on every pair
;; On a pair that holds unit 5 a row and its -split twin differ by the policy and by nothing else, and the -one row
;; says what the plain row should read. On a pair without it (the shipped one) the plain and -split rows are both
;; the split and the -one row is the loop the policy would run instead: the policy can be read before it is built.
;;   bin/vs run --max-threads 4 test/perf/pipelines/par_stop_bench.vs
;; (nothing else on the box). No environment switch is used, on purpose: MEASURED 2026-12-11 on the shipped pair of
;; main 118cc688a50, VS_PAR=0 was read by one run in five — not on a second `vs run` of a file, not with
;; VS_RUN_SESSION=0, not for this file (it requires a library and is compiled whole), not by `vs compile`, whose
;; module was byte-equal with and without it (the phase 0 receipt's §7).
;;
;; What it holds. `work` is a defn of this namespace building 400 short strings an element, so PAR calls every site
;; heavy and the engine splits from two elements (MIN 1); the plain and -split rows read a vector, a counted source.
;; `work` answers its own argument, so a stop is placed by POSITION: k = 0 stops at the first element, k = n/2 in the
;; middle, k = n never.
;;   sum-all    the control: F is +, split under both policies; against sum-all-one, the same site over the list,
;;              it says what the engine gave on this box in this run
;;   k = n      where the policy can LOSE: the site never stops; split, n elements over the workers; not split, n
;;              elements on one thread
;;   k = 0      where it can WIN: split, the engine runs whole slices before F sees its first output; not split, one
;;              element
;;
;; How to read a run. A pair that holds no unit 5 code splits both vector spellings, so each row and its -split twin
;; agree: that is the check that the twin stands for the split (the shipped pair's rows, the receipt's §7). On a pair
;; that holds unit 5 the plain rows are the policy as built, the -split rows the policy it replaced, and each plain
;; row should read as its -one row does.
;;
;; Why strings, and why no allocation lap. MEASURED 2026-12-11 on the shipped pair, 4 cores, a whole compile, the CPU
;; of the process tree sampled (the phase 0 receipt's §7): 400 strings an element over 4,000 elements read 1,271 ms on
;; one thread and 784 ms split, at 3.90 cores. The first version of this bench did 2,000 steps of boxed integer
;; arithmetic an element instead: 945 ms on one thread and 939 ms split over 1,000 elements, four cores busy (3.70) and
;; nothing gained, so its rows could show what a split costs a stop and never what the policy gives up; and unit 2
;; unboxes that arithmetic, so on the probe pair it would not be the same stage. A string is a string on both pairs.
;; Arming vs.memstat's tracking (`lap!`) took part of the split's gain: 1,175 and 1,015 ms split against 1,354 and
;; 1,358 on one thread. So no row laps; a split row's lap held only the calling thread's allocations anyway.
;; The file requires vs.memstat and calls nothing in it: a program that composes a library is compiled whole
;; (src/vs/main/run.vs run-incremental), the path every row in the receipt was measured on.
;;
;; A list seed's own walk is part of a -one row: MEASURED (the receipt's §7), one string an element over 400,000
;; elements read 930 ms over a list and 476 ms over the vector by a loop of the program's own, about 1.1 µs an
;; element. Against this stage's ~320 µs an element it is a third of one percent.
;;
;; The order of the rows is part of the instrument. MEASURED 2026-12-11 (the receipt's §7, the first version's
;; stage): with a -one row placed right after a split row that had stopped early, 4,001 elements on one thread read
;; 6,025 to 8,014 ms where 8,000 read 7,664 to 8,105 — the workers were still running the slices the stop had
;; abandoned. So the -one rows run first, and every vector row that can stop early is followed by a `settle` row, a
;; full pass that is not a measurement of anything but itself.
(ns parstopbench
  (:require [vs.memstat]))

(defn measure [label n k f]
  (let [t0 (System/nanoTime)
        r (f)
        t (/ (- (System/nanoTime) t0) 1000000.0)]
    (println (str "ROW " label " n=" n " k=" k " result=" r " ms=" (long t)))))

;; 400 short strings, pure; the element itself is the answer (no string is empty), so a stop is a test of the
;; element's position
(defn work [x]
  (loop [i 0 r x]
    (if (< i 400) (recur (inc i) (if (= (count (str x "-" i)) 0) -1 r)) r)))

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
        ;; the same elements in the same order, not a vector: the engine's go test fails, the site's own loop runs
        l (apply list v)
        half (quot n 2)
        ks [0 half n]
        ;; A split row that stops early answers while slices it no longer needs are still running on the workers: the
        ;; engine walks pmap's futures lazily and cancels none (vs.core/prog-h-fold-site). A full pass over the same
        ;; vector queues behind them and joins every unit, so the row after it starts on idle workers.
        settle (fn [k] (when (< k n) (measure "settle" n k (fn [] (sum-all v)))))]
    (println (str "SIZE " n))
    ;; one thread first: nothing is in flight
    (measure "sum-all-one" n "-" (fn [] (sum-all l)))
    (doseq [k ks] (measure "stop-at-one" n k (fn [] (stop-at l k))))
    (doseq [k ks] (measure "first-at-one" n k (fn [] (first-at l k))))
    (doseq [k ks] (measure "some-at-one" n k (fn [] (some-at l k))))
    ;; then the vector rows, each from idle workers
    (measure "sum-all" n "-" (fn [] (sum-all v)))
    (doseq [k ks]
      (measure "stop-at" n k (fn [] (stop-at v k)))
      (settle k)
      (measure "stop-at-split" n k (fn [] (stop-at-split (fn [a x] (if (>= x k) (reduced a) (+ a x))) v)))
      (settle k))
    (doseq [k ks]
      (measure "first-at" n k (fn [] (first-at v k)))
      (settle k)
      (measure "first-at-split" n k (fn [] (first-at-split (fn [a x] (reduced x)) v k)))
      (settle k))
    (doseq [k ks]
      (measure "some-at" n k (fn [] (some-at v k)))
      (settle k)
      (measure "some-at-split" n k (fn [] (some-at-split (fn [a x] (if (>= x k) (reduced x) a)) v)))
      (settle k))))

(run-size 2000)
(run-size 8000)
