(ns tl-04b-fusion-equals-unfused-test
  "tl-04b fusion-behavior-equals-unfused — fusion is behavior-preserving:
   every `=>>`/`=>`/`x>`/`x>>` pipeline answers element-identically to the
   plain-threading equivalent, on empty, single-element and 10k-element
   inputs, including early termination (`take` smaller than input — the
   `reduced` path)."
  (:require [clojure.test :refer [deftest testing is]]))

(def ^:private samples
  [[] [42] (vec (range 10)) (vec (range 10000))])

(deftest tl-04b-fusion-behavior-equals-unfused
  (testing "x>> (fused thread-last) equals plain ->> threading"
    (doseq [coll samples]
      (is (= (->> coll (map inc) (filter odd?) (take 5) vec)
             (vec (x>> coll (map inc) (filter odd?) (take 5)))))
      (is (= (->> coll (map #(* % 2)) (drop 2) (take 3) vec)
             (vec (x>> coll (map #(* % 2)) (drop 2) (take 3)))))))
  (testing "x> (fused thread-first) equals plain ->> threading"
    ;; x> places the collection LAST for transducer heads (fused-thread-first
    ;; + thread-last-head?), so ->> is the correct unfused baseline.
    (doseq [coll samples]
      (is (= (->> coll (map inc) (filter odd?))
             (x> coll (map inc) (filter odd?))))))
  (testing "=>> (parallel+fused thread-last) equals plain ->> threading"
    (doseq [coll samples]
      (is (= (->> coll (map inc) (filter odd?) vec)
             (vec (=>> coll (map inc) (filter odd?)))))))
  (testing "=> (parallel+fused thread-first) equals plain ->> threading"
    ;; same collection-last placement as x> for transducer heads.
    (doseq [coll samples]
      (is (= (->> coll (map inc) (filter odd?))
             (=> coll (map inc) (filter odd?))))))
  (testing "early termination: take smaller than input, reduced path"
    (is (= [1 3 5]
           (vec (x>> (range 10000) (filter odd?) (take 3)))))
    (is (= [1 3 5]
           (->> (range 10000) (filter odd?) (take 3) vec)))))
