(ns taxes-pred-test
  (:require [clojure.test :refer [deftest is testing]]))

;; taxes T5 (2026-12-02; docs/perf-research/impl/TAXES.md, Unit A). core.vs's hot predicates read the kernel's 0 / 1
;; answers, type bytes and kinds by inline compares where they called the generic `=`: -atom?, -volatile?,
;; prog-h-struct?, prog-h-lzchunked?, prog-h-ident-key?, prog-h-tr-spent?, prog-h-state-guarded-apply. These pin what
;; each answers, through the surface a program reaches it by — on the value it is true of AND on the values it is
;; false of (the misses are where the respelling changed the path).

(defn- caught
  "what thunk throws, as a message (:returned when nothing is thrown)"
  [thunk]
  (try (do (thunk) :returned)
       (catch :default e (if (string? e) e (ex-message e)))))

(deftype Pt [x y])
(defrecord Rc [a b])

(deftest atoms-and-volatiles-are-told-apart
  (let [a (atom 1) v (volatile! 2)]
    (is (volatile? v))
    (is (not (volatile? a)))
    (testing "what is neither"
      (doseq [x [nil 0 1 -1 65536 1.5 "s" :k 'sym \c true false [1] '(1) {:a 1} #{1} (fn [y] y) (long-array 2)
                 (Pt. 1 2) (Rc. 1 2) (transient []) (range 3) (map inc [1 2])]]
        (is (not (volatile? x)))))
    (is (= 1 @a))
    (is (= 2 @v))
    (is (= 3 (reset! a 3)))
    (is (= 4 (vreset! v 4)))))

(deftest swap-with-every-operand-count
  (let [a (atom 10)]
    (is (= 11 (swap! a inc)))                          ;; n = 0
    (is (= 16 (swap! a + 5)))                          ;; n = 1
    (is (= 22 (swap! a + 2 4)))                        ;; n = 2
    (is (= 28 (swap! a + 1 2 3)))                      ;; n = 3: the rest collected
    (is (= 38 (swap! a + 1 2 3 4)))
    (is (= 38 @a))
    (testing "a fn the protocol does not know"
      (is (= 39 (swap! a (fn [x] (inc x)))))
      (is (= 42 (swap! a (fn [x y] (+ x y)) 3)))
      (is (= 48 (swap! a (fn [x y z] (+ x y z)) 3 3)))
      (is (= 54 (swap! a (fn [x & r] (apply + x r)) 1 2 3))))
    (testing "statement swaps"
      (swap! a inc)
      (swap! a + 1)
      (swap! a + 1 1)
      (swap! a + 1 1 1)
      (is (= 61 @a)))
    (testing "swap-vals! and a map's path copies"
      (is (= [61 62] (swap-vals! a inc)))
      (let [m (atom {:a 1})]
        (is (= {:a 1 :b 2} (swap! m assoc :b 2)))
        (is (= {:a 1 :b 2 :c 3 :d 4} (swap! m assoc :c 3 :d 4)))
        (is (= {:b 2 :c 3 :d 4} (swap! m dissoc :a)))
        (is (= {:b 3 :c 3 :d 4} (swap! m update :b inc)))))
    (testing "a volatile's swap"
      (let [v (volatile! 1)]
        (is (= 2 (vswap! v inc)))
        (is (= 5 (vswap! v + 3)))
        (is (= 9 (vswap! v + 2 2)))
        (is (= 9 @v))))
    (testing "a swap fn that throws leaves the atom as it was"
      (is (= "boom" (caught (fn [] (swap! a (fn [x] (throw (ex-info "boom" {}))))))))
      (is (= 62 @a)))))

(deftest keys-by-identity-and-by-content
  (let [a (atom 1) b (atom 1) v (volatile! 1) w (volatile! 1)
        f (fn [x] x) g (fn [x] x)
        arr (long-array 3) arr2 (long-array 3)
        p (Pt. 1 2)
        m {a :atom v :vol f :fn arr :arr p :pt 7 :int "s" :str :k :kw [1 2] :vec}]
    (testing "an atom, a volatile, a fn and a Java array are their own keys"
      (is (= :atom (get m a)))
      (is (nil? (get m b)))
      (is (= :vol (get m v)))
      (is (nil? (get m w)))
      (is (= :fn (get m f)))
      (is (nil? (get m g)))
      (is (= :arr (get m arr)))
      (is (nil? (get m arr2))))
    (testing "a deftype instance finds itself"
      (is (= :pt (get m p)))
      (is (contains? m p)))
    (testing "the ordinary keys"
      (is (= :int (get m 7)))
      (is (nil? (get m 8)))
      (is (= :str (get m "s")))
      (is (= :kw (get m :k)))
      (is (= :vec (get m [1 2])))
      (is (nil? (get m nil)))
      (is (= :none (get m 1.5 :none))))
    (testing "an integer-keyed map of a thousand entries"
      (let [big (zipmap (range 1000) (range 1000))]
        (is (= 499500 (loop [i 0 acc 0] (if (< i 1000) (recur (inc i) (+ acc (get big i))) acc))))
        (is (nil? (get big 1000)))
        (is (nil? (get big -1)))))
    (testing "a record is no deftype instance for the key test"
      (let [r (Rc. 1 2)]
        (is (= :rc (get {r :rc} (Rc. 1 2))))
        (is (= 1 (:a r)))
        (is (= 2 (get r :b)))))))

(deftest next-over-every-seqable-kind
  (testing "a vector and a builder are read in chunks; a list, a map, a set and a string are not"
    (is (= '(2 3) (next [1 2 3])))
    (is (= '(2 3) (next '(1 2 3))))
    (is (nil? (next [1])))
    (is (nil? (next '(1))))
    (is (nil? (next [])))
    (is (nil? (next nil)))
    (is (= '(\b \c) (next "abc")))
    (is (= 1 (count (next {:a 1 :b 2}))))
    (is (= 2 (count (next #{1 2 3}))))
    (is (= '(2 3) (next (seq [1 2 3]))))
    (is (= '(1 2) (next (range 3))))
    (is (= '(3 4) (next (map inc [1 2 3]))))
    (is (= '(2 3) (next (long-array [1 2 3]))))
    (is (= '(:v) (next (first {[1 2] :v})))))
  (testing "walks: the sum of a thousand, by first / next"
    (let [v (vec (range 1000)) l (apply list (range 1000))
          walk (fn [c] (loop [s (seq c) a 0] (if s (recur (next s) (+ a (first s))) a)))]
      (is (= 499500 (walk v)))
      (is (= 499500 (walk l)))
      (is (= 499500 (walk (range 1000))))
      (is (= 499500 (walk (map identity v))))
      (is (= 6 (walk (long-array [1 2 3]))))
      (is (= 0 (walk []))))))

(deftest first-of-every-kind
  (is (= 1 (first [1 2])))
  (is (= 1 (first '(1 2))))
  (is (nil? (first [])))
  (is (nil? (first nil)))
  (is (= \a (first "abc")))
  (is (= [:a 1] (first {:a 1})))
  (is (= 1 (first #{1})))
  (is (= 0 (first (range 5))))
  (is (= 2 (first (map inc [1 2]))))
  (is (= 7 (first (long-array [7 8])))))

(deftest a-spent-transient-refuses-and-a-live-one-takes
  (let [t (transient [])]
    (is (identical? t (conj! t 1)))
    (conj! t 2)
    (is (= 2 (count t)))
    (let [p (persistent! t)]
      (is (= [1 2] p))
      (is (= "Transient used after persistent! call" (caught (fn [] (conj! t 3)))))
      (is (= "Transient used after persistent! call" (caught (fn [] (persistent! t)))))
      (is (= [1 2] p) "the persistent vector is untouched")))
  (testing "a hundred thousand conj!s"
    (is (= 100000 (count (persistent! (loop [i 0 t (transient [])] (if (< i 100000) (recur (inc i) (conj! t i)) t)))))))
  (testing "conj onto a persistent vector is no transient's"
    (is (= 1000 (count (loop [i 0 v []] (if (< i 1000) (recur (inc i) (conj v i)) v)))))))
