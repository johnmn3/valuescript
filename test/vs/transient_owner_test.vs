(ns transient-owner-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Act 5 Phase 1 — THE TRANSIENT OWNER PROTOCOL (tally.vs): a transient's own blocks carry TRANSIENT in their descriptors
;; (no owner bytes in the block: vec's +269 stamp and hamt's 16-bit node edit id are retired), the owner is the thread that
;; allocated them, every kernel mutator runs the owner guard and every publishing store (an atom's slot, a var's root)
;; refuses a TRANSIENT value. What a program can assert without a trap is here: the owner's writes, persistent! then
;; publish, two live transients of one thread never touching each other's nodes (the edit id used to tell them apart;
;; now hamt.vs hm_transient refuses a transient of a live transient and each write copies what it does not own), a
;; transient per task under pmap (the mesh's per-worker case, U10), and the corpus's own idiom of a transient vector held
;; in a volatile (merkle.vs fresh-state). The trapping cases — another thread's write, publishing a live transient — are
;; the kernel-direct driver's (vs/wasm-threads/tests/kernel_direct_transient_owner.py m2/m3/v2/v3/l2/w3). Every
;; expectation is Clojure's.

(defn- build-map [n] (persistent! (reduce (fn [t i] (assoc! t i (* 2 i))) (transient {}) (range n))))

(deftest owner-writes-then-persistent
  (let [m (build-map 1000)]
    (is (= 1000 (count m)))
    (is (= 1998 (get m 999)))
    (is (= 0 (get m 0))))
  (let [s (persistent! (reduce conj! (transient #{}) (range 500)))]
    (is (= 500 (count s)))
    (is (contains? s 499)))
  (let [m (persistent! (reduce (fn [t i] (dissoc! t i)) (transient (build-map 100)) (range 0 100 2)))]
    (is (= 50 (count m)))
    (is (= 2 (get m 1)))
    (is (nil? (get m 2))))
  (testing "the source a transient was made from is never touched"
    (let [src (build-map 40)
          t (reduce (fn [t i] (assoc! t i :x)) (transient src) (range 40))]
      (is (= :x (get (persistent! t) 7)))
      (is (= 14 (get src 7))))))

(deftest persistent-then-publish
  (let [a (atom nil)
        m (build-map 300)]
    (reset! a m)
    (is (= 300 (count @a)))
    (swap! a assoc :k :v)
    (is (= :v (get @a :k))))
  (let [a (atom {})]
    (dotimes [r 20]
      (swap! a (fn [m] (persistent! (assoc! (transient m) r (* r r))))))
    (is (= 20 (count @a)))
    (is (= 361 (get @a 19)))))

(def published-by-def (build-map 64))

(deftest persistent-then-def
  (is (= 64 (count published-by-def)))
  (is (= 126 (get published-by-def 63))))

(deftest two-live-transients-of-one-thread
  (let [base (build-map 200)
        [a b] (reduce (fn [[a b] i] [(assoc! (assoc! a i :a) (+ 1000 i) i) (assoc! b i :b)])
                      [(transient base) (transient base)]
                      (range 200))]
    (let [pa (persistent! a)
          pb (persistent! b)]
      (is (= 400 (count pa)))
      (is (= 200 (count pb)))
      (is (every? #(= :a (get pa %)) (range 200)))
      (is (every? #(= :b (get pb %)) (range 200)))
      (is (= 2 (get base 1))))))

(deftest a-transient-per-task
  (let [parts (pmap (fn [k] (count (persistent! (reduce (fn [t i] (assoc! t [k i] i)) (transient {}) (range 500)))))
                    (range 8))]
    (is (= (repeat 8 500) (vec parts)))))

(deftest a-transient-vector-held-in-a-volatile
  (let [v (volatile! (transient []))]
    (dotimes [i 100] (vswap! v conj! i))
    (is (= (vec (range 100)) (persistent! @v)))))

(deftest used-after-persistent-throws
  (let [t (transient {})]
    (persistent! t)
    (is (thrown? Throwable (assoc! t :a 1)))
    (is (thrown? Throwable (persistent! t)))))
