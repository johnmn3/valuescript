(ns link-latency-test
  "Item 10 suite for vs.toolchain.link-latency, the pure half of toolchain/link-latency.vs: the millisecond print, the
   nearest-rank quantile and the summary, the reading of THE SESSION's rows (the rows below are copied from a real run,
   docs/linker-latency/runs/gate.out's session, request 28), and the gate's verdict at and around its bars."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.link-latency :as ll]))

(deftest ms-print
  (is (= "36.2" (ll/ms 36153)))
  (is (= "0.0" (ll/ms 0)))
  (is (= "0.1" (ll/ms 50)))
  (is (= "0.0" (ll/ms 49)))
  (is (= "1000.0" (ll/ms 1000000)))
  (is (= "577246.9" (ll/ms 577246900))))

(deftest quantiles
  (testing "nearest rank: v[ceil(q n / 100) - 1]"
    (let [v (vec (range 1 101))]
      (is (= 50 (ll/rank v 50)))
      (is (= 95 (ll/rank v 95)))
      (is (= 100 (ll/rank v 100))))
    (let [v (vec (range 1 41))]                      ; n = 40, the gate's per-case count
      (is (= 20 (ll/rank v 50)))
      (is (= 38 (ll/rank v 95))))
    (is (= 7 (ll/rank [7] 95)))
    (is (= 1 (ll/rank [1 2] 1))))
  (testing "summary sorts its input"
    (let [m (ll/summary [5 1 4 2 3])]
      (is (= 5 (:n m)))
      (is (= 1 (:min m)))
      (is (= 3 (:med m)))
      (is (= 5 (:p95 m)))
      (is (= 5 (:max m)))
      (is (= 3 (:mean m)))))
  (testing "no numbers: zeros, not a throw"
    (is (= {:n 0 :min 0 :med 0 :p95 0 :max 0 :mean 0} (ll/summary [])))))

(def rows-28
  ["V 28 21 430 31 1665 19247 -"
   "T 28 21 1925 118 17239 1665 -"
   "Y 30 0 0 0 0 0 vs.core/num-ge"
   "K 30 1 0 72 0 14 vs.core/prog-h-coll-pathlast?"
   "D 28 2 0 1665 95320 32 -"
   "L 28 0 32 974 128 5 2:held row=6342"
   "L 28 0 30 1236 101 5 0:ran row=6343"
   "Q 28 0 4064 0 0 82804160 abi modules 3 stream"
   "R 28 30 82804160 25380 3 3 true"
   "S 29 22 0 33 1665 33 -"])

(deftest row-reading
  (testing "one row at a time"
    (is (= {:kind :fence} (ll/row-event "S 29 22 0 33 1665 33 -" "28" "29")))
    (is (= {:kind :answer :ans "true"} (ll/row-event "R 28 30 82804160 25380 3 3 true" "28" "29")))
    (is (= {:kind :answer :ans ":mini.core/e1"} (ll/row-event "R 4 30 1 2 3 3 :mini.core/e1" "4" "5")))
    (is (= {:kind :answer :ans "[1] 5"} (ll/row-event "R 4 30 1 2 3 3 [1] 5" "4" "5")) "an answer keeps its spaces")
    (is (= {:kind :compile :us 95320} (ll/row-event "D 28 2 0 1665 95320 32 -" "28" "29")))
    (is (nil? (ll/row-event "D 28 2 0 1665 95320 32 ecall" "28" "29")) "only the D row ending - is the session's")
    (is (= {:kind :load :us 4064} (ll/row-event "Q 28 0 4064 0 0 82804160 abi modules 3 stream" "28" "29")))
    (is (= :refused (:kind (ll/row-event "E 28 0 1 2 3 4 Unable to resolve x" "28" "29"))))
    (is (= "E:Unable to resolve x" (:ans (ll/row-event "E 28 0 1 2 3 4 Unable to resolve x" "28" "29"))))
    (is (= :bad (:kind (ll/row-event "X 28 0 30 load UNRESOLVED!env.f" "28" "29"))))
    (is (= :bad (:kind (ll/row-event "L 28 0 30 1236 101 5 0:ran-trapped unreachable" "28" "29"))))
    (is (nil? (ll/row-event "L 28 0 30 1236 101 5 0:ran row=6343" "28" "29")))
    (is (nil? (ll/row-event "R 26 30 1 2 3 3 false" "28" "29")) "another request's answer")
    (is (nil? (ll/row-event "S 28 22 0 33 1665 33 -" "28" "29")) "the request's own id is not its fence")
    (is (nil? (ll/row-event "" "28" "29"))))
  (testing "a whole request folded through its fence"
    (let [r (ll/read-request (map vector rows-28 (range 1000 11000 1000)) "28" "29")]
      (is (= "true" (:ans r)))
      (is (= 95320 (:dus r)))
      (is (= 4064 (:qus r)))
      (is (= [] (:bad r)))
      (is (= 5000 (:ud r)) "the D row was the fifth, at 5000 µs")
      (is (= 9000 (:ur r)) "the R row was the ninth")
      (is (= 10000 (:us r)) "the fence's time is the total")
      (is (nil? (:eof r)))))
  (testing "rows that end before the fence"
    (let [r (ll/read-request [["D 28 2 0 1665 95320 32 -" 7]] "28" "29")]
      (is (true? (:eof r)))
      (is (= 7 (:us r)))
      (is (nil? (:ans r)))))
  (testing "a refusal is the answer and a bad row"
    (let [r (ll/read-request [["E 28 0 1 2 3 4 nope" 3] ["S 29 1 0 0 0 0 -" 4]] "28" "29")]
      (is (= "E:nope" (:ans r)))
      (is (= 1 (count (:bad r)))))))

(defn- edit [us ok] {:us us :ok ok :bad []})

(deftest gate-verdict
  (let [good (vec (map (fn [i] (edit (* 1000 (+ 100 i)) true)) (range 80)))]   ; 100..179 ms
    (testing "GREEN under both bars"
      (let [v (ll/verdict good 80 250 1000)]
        (is (true? (:green v)))
        (is (= 80 (:right v)))
        (is (= 175000 (:p95 v)) "ceil(0.95 * 80) = 76th of 100..179: 175")
        (is (= "LINK-LATENCY: 80/80 right · 0 bad rows · total p95 175.0 ms (gate <= 250) · max 179.0 ms (gate < 1000) -> GREEN"
               (:line v)))))
    (testing "the p95 bar is inclusive"
      (is (true? (:green (ll/verdict good 80 175 1000))))
      (is (false? (:green (ll/verdict good 80 174 1000)))))
    (testing "the max bar is strict"
      (is (false? (:green (ll/verdict good 80 250 179))))
      (is (true? (:green (ll/verdict good 80 250 180)))))
    (testing "one wrong answer, one bad row, a short run, an empty run: RED"
      (is (false? (:green (ll/verdict (assoc good 3 (edit 101000 false)) 80 250 1000))))
      (is (= 79 (:right (ll/verdict (assoc good 3 (edit 101000 false)) 80 250 1000))))
      (is (false? (:green (ll/verdict (assoc good 3 {:us 101000 :ok true :bad ["X 9 0 1 call trap"]}) 80 250 1000))))
      (is (false? (:green (ll/verdict (pop good) 80 250 1000))))
      (is (false? (:green (ll/verdict [] 0 250 1000))))
      (is (= "RED" (subs (:line (ll/verdict [] 0 250 1000)) (- (count (:line (ll/verdict [] 0 250 1000))) 3)))))))

(deftest stat-row
  (is (= (str "LL-STAT x n 2 total min 1.0 med 1.0 p95 2.0 max 2.0 mean 1.5 · answered min 0.5 med 0.5 p95 1.5 max 1.5"
              " · compile med 0.3 p95 0.4 · load med 0.1 p95 0.2 ms")
         (ll/stat-line "x" [{:us 1000 :ur 500 :dus 300 :qus 100} {:us 2000 :ur 1500 :dus 400 :qus 200}]))))

(deftest johns-bar
  (testing "the bar John accepted (2026-11-29 5:32 PM ET) is the gate's default"
    (is (= 250 (:p95-ms ll/bar)))
    (is (= 1000 (:max-ms ll/bar))))
  (let [{p :p95-ms m :max-ms} ll/bar
        ;; 80 edits: 79 at 100 ms, the p95 rank (76th) and above set by hand
        at (fn [p95-us max-us] (vec (concat (repeat 75 (edit 100000 true)) (repeat 4 (edit p95-us true)) [(edit max-us true)])))]
    (testing "p95 exactly 250 ms passes; 250.1 ms fails"
      (is (= 250000 (:p95 (ll/verdict (at 250000 260000) 80 p m))))
      (is (true? (:green (ll/verdict (at 250000 260000) 80 p m))))
      (is (= 250100 (:p95 (ll/verdict (at 250100 260000) 80 p m))))
      (is (false? (:green (ll/verdict (at 250100 260000) 80 p m)))))
    (testing "every edit under 1000 ms: 999.999 ms passes, exactly 1000 ms fails"
      (is (true? (:green (ll/verdict (at 200000 999999) 80 p m))))
      (is (false? (:green (ll/verdict (at 200000 1000000) 80 p m))))
      (is (false? (:green (ll/verdict (at 200000 1000100) 80 p m)))))
    (testing "the named gate's last line"
      (is (= "check-link-latency: PASS · bar p95 <= 250 ms, every edit < 1000 ms · 80/80 right · 0 bad rows · p95 250.0 · max 260.0"
             (ll/check-line (ll/verdict (at 250000 260000) 80 p m) p m)))
      (is (= "check-link-latency: FAIL · bar p95 <= 250 ms, every edit < 1000 ms · 80/80 right · 0 bad rows · p95 250.1 · max 260.0"
             (ll/check-line (ll/verdict (at 250100 260000) 80 p m) p m))))))
