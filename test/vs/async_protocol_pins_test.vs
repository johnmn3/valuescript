;; A-RECORDS (2026-10-31): the async protocol's host edge, ported onto the VFuture. The JS-era async block called
;; `.then` / `.catch` / `js/Promise.resolve` and a host iterator's `.next` — host calls no ground row serves, so THE
;; LINK kept the frozen pair's bodies for those members. These pin the native primitives that replace them
;; (core.vs: prog-h-vfuture-then / -catch / -resolve) and a round trip through the rewritten protocol over a
;; non-async source (make-async-iterator, the *-async-step family, async-iter-*, iter-seq).
(ns async-protocol-pins-test
  "The VFuture continuations and the async-iterator protocol, natively."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- d [f] (vs.core/prog-h-future-deref f))

(deftest vfuture-then
  (testing "then answers a future of (f @p)"
    (is (= 21 (d (vs.core/prog-h-vfuture-then (vs.core/prog-h-vfuture-done 20) inc)))))
  (testing "a continuation answering a future is flattened"
    (is (= 6 (d (vs.core/prog-h-vfuture-then (vs.core/prog-h-vfuture-done 3)
                                             (fn [x] (vs.core/prog-h-vfuture-done (* 2 x)))))))))

(deftest vfuture-catch
  (testing "a settled future passes through catch"
    (is (= 5 (d (vs.core/prog-h-vfuture-catch (vs.core/prog-h-vfuture-done 5) (fn [_] :caught))))))
  (testing "a rejected future answers the handler's value"
    (is (= :caught (d (vs.core/prog-h-vfuture-catch (future (throw (ex-info "boom" {}))) (fn [_] :caught)))))))

(deftest vfuture-resolve
  (testing "a future resolves to itself"
    (let [f (vs.core/prog-h-vfuture-done 1)]
      (is (identical? f (vs.core/prog-h-vfuture-resolve f)))))
  (testing "a plain value resolves to a future of it"
    (is (= :v (d (vs.core/prog-h-vfuture-resolve :v))))))

(deftest async-iterator-round-trip
  (testing "the async arms over a NON-async source run the native protocol end to end"
    (is (= [2 3 4] (async-to-array (vs.core/map-async inc [1 2 3]))))
    (is (= [2 4] (async-to-array (vs.core/filter-async even? [1 2 3 4]))))
    (is (= [1 2] (async-to-array (vs.core/take-async 2 [1 2 3 4]))))
    (is (= [3 4] (async-to-array (vs.core/drop-async 2 [1 2 3 4]))))
    (is (= [1 2] (async-to-array (vs.core/take-while-async #(< % 3) [1 2 3 4]))))
    (is (= [3 4] (async-to-array (vs.core/drop-while-async #(< % 3) [1 2 3 4]))))
    (is (= [1 2 3 4] (async-to-array (concat [1 2] (async-iterable [3 4])))))   ;; an async arg: concat-async
    (is (= [1 2 3 4] (async-to-array (concat (async-iterable [1 2]) [3 4]))))   ;; … in either position (UP1 C3 unit U)
    (is (= [1 2 3 4 5] (async-to-array (concat [1] (async-iterable [2 3]) [4 5]))))   ;; … and in the 3-operand row
    (is (= [1 2 3] (async-to-array [1 2 3])))))

(deftest iter-seq-over-a-next-map
  (testing "iter-seq walks a {:next fn} iterator lazily"
    (let [n (atom 0)
          it {:next (fn [] (let [i (swap! n inc)] (if (> i 3) {:done true} {:done false :value i})))}]
      (is (= [1 2 3] (vec (vs.core/iter-seq it))))))
  (testing "one :next call per forced cell (C1: the native carrier) — `first` forces one cell; an eager walk would have made four calls"
    (let [n (atom 0)
          it {:next (fn [] (let [i (swap! n inc)] (if (> i 3) {:done true} {:done false :value i})))}
          s (vs.core/iter-seq it)]
      (is (= 1 (first s)))
      (is (= 1 @n))
      (is (= [1 2 3] (vec s)))
      (is (= 4 @n)))))
