;; vs-test-timeout: 600
;; gaps: CC-MISC-02 · constraints: C11
;;
;; C11: `array` is an eventually-linear array. VSv1's row `'array': (...xs) => xs` (1b37d45e:src/vs/runtime.js:5423)
;; made a JS Array, which data-structure authors built on. The operator's design, 2026-10-12, verbatim: "we have to
;; create an "eventually linear array" where, on update, it demotes the object to a persistent array so that it can
;; quickly return the result. Then, the updating thread parks an async task for later to do create the linear
;; what-would-be-the-original-COW, which will fall under a later swap. That would only run if its version is still
;; there one wake up. So all readers see a consistent view. Readers under write contention will usually see the
;; persistent version. Readers between write contention periods will be linear types. So, everything says immutable
;; but we win back some of the linearity. We'll provide the array api, so that DS authors building on arrays get the
;; usual semantic contract. They'll just transparently swap between linear and nonlinear versions."
;; Observability (program_runtime.vs): (vs.core/rt-kstat-array-repr a) -> :linear | :persistent;
;; (vs.core/rt-kstat-relinearize-skipped) -> this thread's count of parked relinearizations that found their version
;; stale; (vs.core/rt-kstat-alloc-bytes) -> this thread's allocated bytes. A wake runs the parked tasks:
;; (vs.core/run-parked!) (the task loop's drain).
;; The contention leg (constraint 5) is the mesh program progs/array_contention.vs (L05's hosts).
;;
;; RED on the committed builder and on chain18's gen2: `array` is an unresolved callee; no linear/persistent
;; representation exists in the corpus or the kernel.
;; The producer (L09 continuation 4, the coordinator's rulings of 2026-10-14, ledger "RULINGS (C11)"): the array is an ATOM
;; (the ruling: all places are atoms) whose value is the current version -- the immutable linear block
;; itself, or, once an `aset` demoted it, a persistent map {index element, :vs--ea-b the linear block} that shares every
;; untouched element with the block; `aget` `aset` `alength` `aclone` `count` `seq` `vec` `nth` read and write it as
;; core rows (boot.vs step (0b)); each update parks one task, a wake relinearizes the version the last task was parked
;; for. A variadic row redefined by a member does not rebind on a member link (the report's F4): `array` is
;; spelled as fixed-arity rows (prog--array--0 .. --6) plus the spread row, which a member link binds by arity.
(ns array-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest array-contract
  (let [a (array 1 2 3)]
    (is (= 3 (alength a)))
    (is (= 2 (aget a 1)))
    (is (= 9 (aset a 1 9)) "aset answers the value")
    (is (= 9 (aget a 1)) "read back through the same array")
    (is (= 3 (alength a)) "alength is unchanged by aset")
    (let [b (aclone a)]
      (aset b 0 100)
      (is (= 1 (aget a 0)) "aclone answers an independent array")
      (is (= 100 (aget b 0))))
    (is (= [2 10 4] (vec (amap a i ret (inc (aget a i))))))
    (is (= 13 (areduce a i acc 0 (+ acc (aget a i)))))
    (is (= [1 2] (vec (to-array [1 2]))))
    (is (= [1 2] (vec (into-array [1 2]))))
    (is (= 2 (alength (make-array 2)))))
  (is (= 0 (alength (array)))))

(deftest array-reads-agree
  (let [a (apply array (range 100))]
    (is (= :linear (vs.core/rt-kstat-array-repr a)))
    (let [lin [(mapv #(aget a %) (range 100)) (areduce a i acc 0 (+ acc (aget a i)))]]
      (aset a 50 50)                                   ;; the same value: a new version, persistent
      (is (= :persistent (vs.core/rt-kstat-array-repr a)))
      (is (= lin [(mapv #(aget a %) (range 100)) (areduce a i acc 0 (+ acc (aget a i)))])))))

(deftest aset-demotes
  (let [n 1000000
        a (apply array (range n))]
    (is (= :linear (vs.core/rt-kstat-array-repr a)))
    (let [b0 (vs.core/rt-kstat-alloc-bytes)]
      (aset a 500000 -1)
      (let [db (- (vs.core/rt-kstat-alloc-bytes) b0)]
        (is (= :persistent (vs.core/rt-kstat-array-repr a)))
        (is (< db (quot (* n 8) 100)) "the update allocates the touched chunk and trie nodes: under 1% of the elements")))
    (is (= -1 (aget a 500000)))
    (is (= 499999 (aget a 499999)))))

(deftest relinearize-after-quiet
  (let [a (apply array (range 1000))]
    (aset a 7 :x)
    (is (= :persistent (vs.core/rt-kstat-array-repr a)))
    (vs.core/run-parked!)
    (is (= :linear (vs.core/rt-kstat-array-repr a)) "one wake with no other write relinearizes")
    (is (= (assoc (vec (range 1000)) 7 :x) (vec a)) "every element unchanged")))

(deftest relinearize-skips-stale
  (let [a (apply array (range 1000))
        s0 (vs.core/rt-kstat-relinearize-skipped)]
    (aset a 1 :one)
    (aset a 2 :two)
    (vs.core/run-parked!)
    (is (= (+ s0 1) (vs.core/rt-kstat-relinearize-skipped)) "the first task's version is stale: it does nothing")
    (is (= :linear (vs.core/rt-kstat-array-repr a)) "the second relinearizes")
    (is (= [0 :one :two 3] (mapv #(aget a %) (range 4))))))

(deftest array-churn-bounded
  (let [a (apply array (range 1000))
        census (fn [] (reduce + (map (fn [r] (* (:usedBlocks r) (:blockSize r))) (get-slab-census))))]   ;; get-slab-census answers 16 class rows
    (dotimes [i 1000] (aset a (mod i 1000) i))
    (vs.core/run-parked!)
    (let [base (census)]
      (dotimes [r 99]
        (dotimes [i 1000] (aset a (mod i 1000) (+ i r)))
        (vs.core/run-parked!))
      (is (<= (census) (* 2 base)) "100,000 asets with a wake every 1,000 stay within 2x"))))

;; the auditor's sweep pattern (the shape constraint 5 states for the mesh, here on one thread, wakes interleaved): a
;; writer sweeps a 1,000-element array in index order, (aset a i (inc round)), for 10 rounds; after every 61st write the
;; array's clone must read round+1 on a prefix and round on the rest -- one version, never a mix
(defn sweep-shape-ok? [v round pos]
  (and (every? #(= (inc round) %) (subvec v 0 pos))
       (every? #(= round %) (subvec v pos))))

(deftest array-sweep-consistent
  (let [n 1000
        a (apply array (repeat n 0))
        bad (loop [round 0 bad 0]
              (if (< round 10)
                (recur (inc round)
                       (loop [pos 0 bad bad]
                         (if (< pos n)
                           (do (aset a pos (inc round))
                               (when (= 0 (mod pos 250)) (vs.core/run-parked!))
                               (recur (inc pos)
                                      (if (= 0 (mod pos 61))
                                        (if (sweep-shape-ok? (vec (aclone a)) round (inc pos)) bad (inc bad))
                                        bad)))
                           bad)))
                bad))]
    (is (= 0 bad) "no clone of a version mixed two rounds")
    (vs.core/run-parked!)
    (is (= (vec (repeat n 10)) (vec a)) "the last round, after the wake")
    (is (= :linear (vs.core/rt-kstat-array-repr a)))))

(deftest array-bounds-and-elements
  (let [a (array 1 2 3)]
    (dotimes [rep 2]
      (is (thrown? java.lang.ArrayIndexOutOfBoundsException (aget a 3)))
      (is (thrown? java.lang.ArrayIndexOutOfBoundsException (aget a -1)))
      (is (thrown? java.lang.ArrayIndexOutOfBoundsException (aset a 3 :x)))
      (is (= [1 2 3] (vec a)) "a refused write changed nothing")
      (aset a 0 nil)
      (aset a 1 {:k [1 2]})
      (aset a 2 "s")
      (is (= [nil {:k [1 2]} "s"] (vec a)) "nil, a collection and a string are elements")
      (is (nil? (aget a 0)))
      (is (= {:k [1 2]} (aget a 1)))
      (vs.core/run-parked!)
      (aset a 0 1) (aset a 1 2) (aset a 2 3)
      (is (= :persistent (vs.core/rt-kstat-array-repr a)) "after the wake and one more write, the next round starts persistent"))))

(deftest array-readers-and-rows
  (let [a (array :a :b :c)]
    (aset a 1 :x)
    (is (= :persistent (vs.core/rt-kstat-array-repr a)))
    (is (= 3 (count a)))
    (is (= 3 (alength a)))
    (is (= :x (nth a 1)))
    (is (= :d (nth a 7 :d)))
    (is (= [:a :x :c] (vec a)))
    (is (= '(:a :x :c) (seq a)))
    (is (= [:x :c] (vec (rest a))) "rest reads the version through its seq")
    (is (= :a (first a)))
    (is (nil? (seq (array))))
    (is (= 0 (count (array))))
    (is (not (vector? a)))
    (is (= "[Ljava.lang.Object;" (.getName (class a))))
    (let [b (aclone a)]
      (is (= :persistent (vs.core/rt-kstat-array-repr a)) "aclone reads, never relinearizes the source")
      (aset b 0 :z)
      (is (= :a (aget a 0)))
      (is (= [:z :x :c] (vec b))))
    (is (= 3 (alength (amap a i ret (aget a i)))))
    (is (= :linear (vs.core/rt-kstat-array-repr (aclone a))) "a clone is born linear")
    (is (= 3 (count (make-array 3))) "count of the builder arrays is unchanged")
    (is (= 2 (count (to-array [1 2]))))
    (is (= 2 (alength (to-array [1 2]))))
    (is (= 3 (count [1 2 3])))
    (is (= 3 (count "abc")))
    (is (= 0 (count nil)))
    (is (= 2 (count {:a 1 :b 2})))
    (is (= 5 (count (range 5))))))
