(ns hash-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-2 F14 (FIXES-dfound.md): `hash` is callable from a program — it tripped `RUN-TRIP form <k> user/hash`
;; (no roster row, no body) — and values `=` calls equal hash alike.

(deftest hash-is-callable
  (is (number? (hash [1])))
  (is (= -1100934064 (hash nil))))

(deftest equal-values-hash-alike
  (is (= (hash [1 2]) (hash [1 2])))
  (is (= (hash [1 2]) (hash (list 1 2))))
  (is (= (hash "ab") (hash (str "a" "b"))))
  (is (= (hash :k) (hash (keyword "k"))))
  (is (= (hash {:a 1 :b 2}) (hash {:b 2 :a 1})))
  (is (= (hash #{1 2}) (hash #{2 1})))
  (is (= (hash 1) (hash 1N)))
  ;; 1 and 1.0 are not `=` in a user namespace (UP1 A2), and under eve's §1b scheme (Merkle Phase 2) they hash
  ;; from different canonical leaves — 1 from its INT32 codec bytes, 1.0 from its FLOAT64 bytes — proven against
  ;; live eve/JVM (the merkle-phase2 probe corpus: int-1 -1774424801, double-1.0 346363421)
  (is (= [-1774424801 346363421] [(hash 1) (hash 1.0)]))
  (is (= (hash [(str "a" "b")]) (hash ["ab"]))))

(deftest order-matters-for-a-sequential
  (is (not= (hash [1 2]) (hash [2 1]))))
