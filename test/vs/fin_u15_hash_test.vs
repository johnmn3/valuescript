(ns fin-u15-hash-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 15 — `hash` as Clojure's hasheq (program-runtime $hash_raw, $chars_hash, $sym_hash, $kw_hash,
;; $coll_hash; core.vs "UP1 FINISH, unit 15").
;; Merkle Phase 2 (2026-10-25): every `hash` expectation below is eve's §1b scheme — the int32 fold (XOR of the
;; four big-endian u32 words) of the XXH3-128 wide hash over eve.codec leaf bytes with the eve.hash ordered /
;; unordered folds — NOT JVM Clojure's Murmur3 values, which this file pinned before the clean break. Each value
;; was proven three ways before it was written here: the work's Python reference == Phase 1's 43-row
;; conformance table == live eve/JVM probes.
;; The hash-combine expectations are unchanged: hash-combine is the Java hashCode surface (String.hashCode
;; algebra), not Murmur, and does not move with the scheme. mix-collection-hash has no §1b counterpart; its
;; expectation is the scheme-native redefinition (fold of XXH3-128 over le64(basis) ‖ le64(count)), named in
;; the Phase 2 STATUS/report.

(deftest fu15-strings
  (is (= 504630184 (hash "")))
  (is (= -740086137 (hash "hello")))
  (is (= -774341827 (hash "s")))
  (is (= -1207340057 (hash "é")))
  (is (= 1490442340 (hash "😀")))
  (is (= 784996397 (hash "😀a")))
  (is (= -972619777 (hash "ab😀")))
  (is (= -1244263887 (hash "a😀b"))))

(deftest fu15-keywords-and-symbols
  (is (= 805734676 (hash :a)))
  (is (= -454931345 (hash :a/b)))
  (is (= -1042725723 (hash :foo/bar)))
  (is (= -105884572 (hash :ns.x/nm)))
  (is (= -1475831036 (hash 'a)))
  (is (= 106371574 (hash 'a/b)))
  (is (= -1139748986 (hash 'foo/bar)))
  (is (= 2126603692 (hash 'é))))

(deftest fu15-scalars
  (is (= -1100934064 (hash nil)))
  (is (= -1774424801 (hash 1)))
  (is (= -1221631978 (hash \a)))
  (is (= 1490451073 (hash true))))

(deftest fu15-collections
  (is (= 1845751850 (hash [1 2 3])))
  (is (= 1845751850 (hash '(1 2 3))))
  (is (= -479163972 (hash [])))
  (is (= -2062803349 (hash (range 3))))
  (is (= 192817174 (hash (seq [1 2]))))
  (is (= 705931566 (hash [:a :b])))
  (is (= -1568717563 (hash [:a "b"])))
  (is (= 879443045 (hash ["a" :b 'c])))
  (is (= 209040359 (hash {})))
  (is (= -1299206271 (hash #{})))
  (is (= 555847589 (hash {:a 1})))
  (is (= -1181959350 (hash {"k" [1]})))
  (is (= 718492370 (hash {:a [1 #{:x}]})))
  (is (= -822519274 (hash #{1 2})))
  (is (= -1585125970 (hash #{1 2 3})))
  (is (= 180496113 (hash #{:a "b"}))))

(deftest fu15-hash-api
  (is (= 1845751850 (hash-ordered-coll [1 2 3])))
  (is (= -479163972 (hash-ordered-coll [])))
  (is (= -2062803349 (hash-ordered-coll (range 3))))
  (is (= -1585125970 (hash-unordered-coll [1 2 3])))
  (is (= 555847589 (hash-unordered-coll {:a 1})))
  (is (= 378004249 (mix-collection-hash 7 2)))
  (is (= -1640531365 (hash-combine 1 "a")))
  (is (= -1640531430 (hash-combine 0 "a")))
  (is (= -1640531103 (hash-combine 3 "é")))
  (is (= -626619986 (hash-combine 5 :k)))
  (is (= -626406081 (hash-combine 17 :kw)))
  (is (= -1640531196 (hash-combine 5 7)))
  (is (= -1640531201 (hash-combine 5 nil)))
  (is (= 1013912565 (hash-combine 5 'x/y))))

(deftest fu15-equal-values-hash-alike
  (is (= (hash [1 2]) (hash '(1 2)) (hash (seq [1 2]))))
  (is (= (hash {:a 1 :b 2}) (hash {:b 2 :a 1})))
  (is (= (hash #{3 1 2}) (hash #{1 2 3})))
  (is (= (hash "ab") (hash (str "a" "b")))))
