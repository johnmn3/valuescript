;; vs-test-timeout: 600
;; gaps: TS-U7.6
(ns u7-scoreboard-claims-test
  "Unit 7's done bar (PLAN §8 row 7; docs/type-system/U7-cost-certificates.md §2.8, step 8): every scoreboard row's
   definition carries a CHECKED claim and its PIN agrees. The 31 rows and 3 stored rows of
   test/perf/scoreboard/prim_rows.clj are copied here as written there — with the claim each carries there — and the
   copies are held byte-equal to the board's lines (gate 22 holds the same). Each row's certificate checks and proves
   its claim, and each row is pinned at two sizes. At the done bar every row carries at least ^:balanced; a row is
   strengthened to ^:no-alloc or ^{:alloc '(<= …)} with the form its certificate proves, in the board and here in one
   commit. Until then a row carries a claim only once it proves (U7 §2.8, amended 2026-12-16): all 34 carried
   ^:balanced from ae06058d92d, and the board stopped compiling at the first that did not prove. A row whose bound
   holds only for a kind of argument states it in a domain line, ^{:balanced true :vs.cost/dom '{m :map}}, and its
   claim reads "balanced for m a map" (U7 §2.8 (B)). MEASURED on unit 7's probe pair pmt10 (ts/unit-7 c720d33dc67),
   2026-12-17 3:57 AM ET: 199 passed, 24 failed. The 24 are the 8 rows that carry no claim yet, three assertions
   each: hof-call, multimethod-call, lazy-map-reduce, list-walk, vec-seq-walk, vec-reduce, record-field and
   stored-record. The 26 claimed rows pass every assertion, their pins included; f1 and fd carry ^:balanced so that
   defn-call-long and defn-call-double have their callees' bounds (pmt9, twenty-four claimed rows: 189 passed, 30
   failed; pmt8, sixteen: 149 passed, 54 failed; pmt6, twelve: 129 passed, 66 failed; pmt5, eight: 109 passed, 78
   failed)."
  (:require [vs.cost.check :as check]
            [vs.cost.infer :as infer]
            [vs.cost.pin :as pin]
            [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(def board "test/perf/scoreboard/prim_rows.clj")
(def self "test/xfail/type-system/u7/u7_scoreboard_claims_test.vs")   ;; test/vs/u7_scoreboard_claims_test.vs once green

;; ── the board's support definitions, as written there
(defn ^:balanced f1 [x] (+ x 3))
(defn ^:balanced fd [x y] (+ (* x y) 0.5))
;; z = (bit-and n (quot n (inc n))) is 0 for every n >= 0, but no compiler can prove it. The six rows that add a
;; function of i XOR it into i, so their loop cannot be summed in closed form and skipped: after landing #19 VS did
;; (long-add took the same time at every n and the board read 0 ns). Built from bit-and, quot and inc, ops the cost
;; checker bounds, and on the JVM it is a primitive long computed once per call.
(defn ^:balanced apply-f [g n] (let [z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g (bit-xor i z)))) acc))))
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(deftype T2 [k] P (pm [_ x] (- x k)))
(defrecord R [a b])
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [_] 1)
(defmethod mm :b [_] 2)

;; ── the rows, each with its claim (one line each, as on the board)
(defn ^:balanced long-add [n] (let [z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (bit-xor i z))) acc))))
(defn ^:balanced double-add [n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x 1.5)) x)))
(defn ^:balanced double-mul-add [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (+ (* x 0.999) 0.5)) x)))
(defn ^:balanced double-cmp [n] (loop [i 0 x 0.25 c 0] (if (< i n) (recur (inc i) (+ (* x 0.5) 0.75) (if (> x 1.0) (inc c) c)) c)))
(defn ^:balanced defn-call-long [n] (let [z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (f1 (bit-xor i z)))) acc))))
(defn ^:balanced defn-call-double [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (fd x 0.999)) x)))
(defn ^:balanced closure-call [n k] (let [g (fn [x] (+ x k)) z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g (bit-xor i z)))) acc))))
(defn ^:balanced hof-call [n] (apply-f f1 n))
(defn ^:balanced protocol-mono [n] (let [t (T1. 3) z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t (bit-xor i z)))) acc))))
(defn ^:balanced protocol-bi [n] (let [a (T1. 3) b (T2. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (if (even? i) a b) i))) acc))))
(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))
(defn ^{:balanced true :vs.cost/dom '{m :map}} kw-lookup [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn ^{:balanced true :vs.cost/dom '{m :map}} map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))
(defn ^:balanced map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn ^{:balanced true :vs.cost/dom '{v :vector}} vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn ^:balanced vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn ^{:balanced true :vs.cost/dom '{v :vector}} vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn ^{:balanced true :vs.cost/dom '{r :record/R}} record-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn ^:balanced record-new [n] (loop [i 0 r (R. 0 0)] (if (< i n) (recur (inc i) (R. i (:a r))) (+ (:a r) (:b r)))))
(defn ^:balanced str-concat [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str "k" i)))) acc)))
(defn ^{:balanced true :vs.cost/dom '{s :text}} char-scan [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))
(defn ^{:balanced true :vs.cost/dom '{a :longs}} aget-long [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn ^{:balanced true :vs.cost/dom '{a :longs}} aset-long [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (aget a 999))))
(defn ^{:balanced true :vs.cost/dom '{l :list}} list-walk [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn ^{:balanced true :vs.cost/dom '{v :vector}} vec-seq-walk [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq v) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn ^{:balanced true :vs.cost/dom '{v :vector}} vec-reduce [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))
(defn lazy-map-reduce [n] (reduce + 0 (map f1 (range n))))
(defn ^:balanced atom-swap [n] (let [a (atom 0) z (bit-and n (quot n (inc n)))] (loop [i 0] (if (< i n) (do (swap! a + (bit-xor i z)) (recur (inc i))) @a))))
(defn ^:balanced alloc-vec2 [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn ^:balanced alloc-map2 [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))
(defn ^:balanced kw-eq [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc)))
(defn ^{:balanced true :vs.cost/dom '{a :atom-record/R}} stored-record [n a] (loop [i 0] (if (< i n) (do (reset! a (R. i 2)) (recur (inc i))) (:a @a))))
(defn ^{:balanced true :vs.cost/dom '{a :atom/map}} stored-map2 [n a] (loop [i 0] (if (< i n) (do (reset! a {:a i :b i}) (recur (inc i))) (:a @a))))
(defn ^{:balanced true :vs.cost/dom '{a :atom/vector}} stored-vec2 [n a] (loop [i 0] (if (< i n) (do (reset! a [i i]) (recur (inc i))) (nth @a 0))))

;; ── the arguments, built as -main builds them, before any lap
(def v (vec (range 1000)))
(def m (zipmap (range 1000) (range 1000)))
(def l (apply list (range 1000)))
(def s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000))))
(def a (long-array 1000))
(def m3 (zipmap [:a :b :c] (map inc (range 3))))
(def ka (keyword (str "a")))
(def sa (atom nil))
(defn rr [n] (R. (+ 5 (rem n 7)) 2))

;; [name var (fn [n] args)] — the board's 34 rows, in its order
(def rows
  [["long-add" #'long-add (fn [n] [n])] ["double-add" #'double-add (fn [n] [n])]
   ["double-mul-add" #'double-mul-add (fn [n] [n])] ["double-cmp" #'double-cmp (fn [n] [n])]
   ["defn-call-long" #'defn-call-long (fn [n] [n])] ["defn-call-double" #'defn-call-double (fn [n] [n])]
   ["closure-call" #'closure-call (fn [n] [n 7])] ["hof-call" #'hof-call (fn [n] [n])]
   ["protocol-mono" #'protocol-mono (fn [n] [n])] ["protocol-bi" #'protocol-bi (fn [n] [n])]
   ["multimethod-call" #'multimethod-call (fn [n] [n])] ["kw-lookup" #'kw-lookup (fn [n] [n m3])]
   ["map-get-int" #'map-get-int (fn [n] [n m])] ["map-assoc" #'map-assoc (fn [n] [n])]
   ["vec-nth" #'vec-nth (fn [n] [n v])] ["vec-conj" #'vec-conj (fn [n] [n])] ["vec-assoc" #'vec-assoc (fn [n] [n v])]
   ["record-field" #'record-field (fn [n] [n (rr n)])] ["record-new" #'record-new (fn [n] [n])]
   ["str-concat" #'str-concat (fn [n] [n])] ["char-scan" #'char-scan (fn [n] [n s])]
   ["aget-long" #'aget-long (fn [n] [n a])] ["aset-long" #'aset-long (fn [n] [n a])]
   ["list-walk" #'list-walk (fn [n] [n l])] ["vec-seq-walk" #'vec-seq-walk (fn [n] [n v])]
   ["vec-reduce" #'vec-reduce (fn [n] [n v])] ["lazy-map-reduce" #'lazy-map-reduce (fn [n] [n])]
   ["atom-swap" #'atom-swap (fn [n] [n])] ["alloc-vec2" #'alloc-vec2 (fn [n] [n])]
   ["alloc-map2" #'alloc-map2 (fn [n] [n])] ["kw-eq" #'kw-eq (fn [n] [n ka])]
   ["stored-record" #'stored-record (fn [n] [n sa])] ["stored-map2" #'stored-map2 (fn [n] [n sa])]
   ["stored-vec2" #'stored-vec2 (fn [n] [n sa])]])

(defn- row-line [text nm]
  (first (filter (fn [ln] (and (str/starts-with? ln "(defn ") (str/includes? ln (str " " nm " [")))) (str/split-lines text))))

(deftest every-row-carries-a-checked-claim
  (is (= 34 (count rows)))
  (doseq [[nm var _] rows]
    (testing nm
      (let [cert (check/cert-of var)
            r (check/check cert)]
        (is (:ok r) (pr-str (:refused r)))
        (is (seq (:claims r)) "the row declares a claim")
        (doseq [c (:claims r)] (is (infer/holds? c (:bound r)) (pr-str c)))))))

(deftest every-rows-pin-agrees
  (doseq [[nm var args] rows]
    (testing nm
      (let [cert (check/cert-of var)
            claims (:claims (check/check cert))]
        (when (some #{[:balanced]} claims)
          (is (:ok (pin/pin-balanced! cert @var (args 1000) (args 10000))) nm))
        (when (some (fn [c] (#{:no-alloc :alloc :unboxed :sink-only} (first c))) claims)
          (doseq [n [1000 10000]] (is (:ok (pin/pin! cert @var (args n))) (str nm " " n))))))))

(deftest the-copies-are-the-boards-rows
  (let [b (slurp board) me (slurp self)]
    (doseq [[nm _ _] rows]
      (let [theirs (row-line b nm) ours (row-line me nm)]
        (is (some? theirs) nm)
        (is (= theirs ours) nm)
        (is (re-find #"^\(defn \^" (or theirs "")) (str nm ": the board's row carries its claim"))))))
