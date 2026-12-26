(ns pkt-a6c-collections-static-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.lang.Long]
            [java.util.Collections]
            [java.util.Arrays]
            [java.util.Objects]
            [java.util.Optional]
            [java.util.ArrayList]
            [java.util.Random]))

;; UP1 A6c — the java.util statics whose literal Java names are core names (Collections/sort reverse shuffle max min
;; list, Arrays/sort compare, Objects/hash compare, Optional/empty), called in ONE program beside the core fns of the
;; same names. The link binds a bare core name to the core fn and a class's static by its qualified name only
;; (boot.wat $lk_nameeq, 50e4a5db); on the base builder each class's defn replaced the core fn program-wide.
;; Expected values: the JDK's (OpenJDK 21 on this box, /root/workspace/a6c/jdk/Oracle.java). java.lang.Long is
;; required so a ValueScript integer hashes as the JDK's Long (A6a's java.lang.Long hashCode; Objects/hash reads it).
;; Core shuffle and core empty are not served by the runtime at this commit (RUN-TRIP, uncatchable) — their
;; non-hijack is checked by a probe outside the suite (A6c-REPORT.md).

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b)))

(defn arr
  "an array holding xs: make-array, then aset (an acc vector aset writes in place, as int-array's)"
  [xs]
  (let [a (make-array (count xs))]
    (doseq [kx (map-indexed vector xs)] (aset a (first kx) (second kx)))
    a))

(defn cls+msg [f] (try (f) (catch :default e [(i/class-name-of e) (ex-message e)])))

(deftest core-fns-stay-core
  (testing "each core fn answers as core in the program that loads the classes"
    (is (= [1 2 3] (sort [3 1 2])))
    (is (= [3 2 1] (sort > [3 1 2])))
    (is (= [3 2 1] (reverse [1 2 3])))
    (is (= [5 1] [(max 1 5 3) (min 1 5 3)]))
    (is (= '(1 2) (list 1 2)))
    (is (= [-1 0 1] [(compare 1 2) (compare 2 2) (compare 3 2)]))
    ;; eve's scheme, not the JVM's 0: Merkle phase 2 (2026-10-25; fin_u15_hash_test.vs, hash_test.vs)
    (is (= -1100934064 (hash nil)))))

(deftest collections-statics
  (let [l (i/construct "java.util.ArrayList" [3 1 2])]
    (java.util.Collections/sort l)
    (is (= "[1, 2, 3]" (inv l "toString")))
    (java.util.Collections/sort l (fn [a b] (compare b a)))
    (is (= "[3, 2, 1]" (inv l "toString")))
    (java.util.Collections/reverse l)
    (is (= "[1, 2, 3]" (inv l "toString")))
    (is (= [3 1] [(java.util.Collections/max l) (java.util.Collections/min l)]))
    (is (= [1 3] [(java.util.Collections/max l (fn [a b] (compare b a))) (java.util.Collections/min l (fn [a b] (compare b a)))])))
  (testing "shuffle over a seeded Random is the JDK's order"
    (let [l (i/construct "java.util.ArrayList" [1 2 3 4 5 6 7 8 9 10])]
      (java.util.Collections/shuffle l (i/construct "java.util.Random" 42))
      (is (= "[5, 7, 3, 2, 8, 10, 9, 6, 4, 1]" (inv l "toString"))))
    (let [l (i/construct "java.util.ArrayList" ["a" "b" "c" "d" "e"])]
      (java.util.Collections/shuffle l (i/construct "java.util.Random" 7))
      (is (= "[e, d, a, c, b]" (inv l "toString")))))
  (testing "list, frequency, binarySearch, rotate, swap, nCopies, disjoint"
    (is (= "[1, 2, 3]" (inv (java.util.Collections/list (java.util.Collections/enumeration [1 2 3])) "toString")))
    (is (= [2 -3 2] [(java.util.Collections/frequency [1 2 1] 1) (java.util.Collections/binarySearch [1 3 5] 4)
                     (java.util.Collections/binarySearch [1 3 5] 5)]))
    (let [l (i/construct "java.util.ArrayList" [1 2 3 4 5])]
      (java.util.Collections/rotate l 2)
      (is (= "[4, 5, 1, 2, 3]" (inv l "toString"))))
    (let [l (i/construct "java.util.ArrayList" [1 2 3])]
      (java.util.Collections/swap l 0 2)
      (is (= "[3, 2, 1]" (inv l "toString"))))
    (is (= [["x" "x" "x"] true false]
           [(java.util.Collections/nCopies 3 "x") (java.util.Collections/disjoint [1 2] [3]) (java.util.Collections/disjoint [1 2] [2])])))
  (testing "the JDK's exceptions"
    (is (= ["java.util.NoSuchElementException" nil] (cls+msg (fn [] (java.util.Collections/max [])))))
    (is (= ["java.lang.UnsupportedOperationException" nil] (cls+msg (fn [] (java.util.Collections/sort [3 1 2])))))
    (is (= ["java.lang.UnsupportedOperationException" nil]
           (cls+msg (fn [] (inv (java.util.Collections/unmodifiableList (i/construct "java.util.ArrayList" [1])) "add" 2)))))))

(deftest arrays-statics
  (let [a (arr [5 3 9 1])]
    (java.util.Arrays/sort a)
    (is (= [1 3 5 9] (vec a)))
    (java.util.Arrays/sort a (fn [x y] (compare y x)))
    (is (= [9 5 3 1] (vec a)))
    (java.util.Arrays/sort a 1 3)
    (is (= [9 3 5 1] (vec a)))
    (is (= ["java.lang.IllegalArgumentException" "fromIndex(3) > toIndex(1)"] (cls+msg (fn [] (java.util.Arrays/sort a 3 1)))))
    (is (= ["java.lang.ArrayIndexOutOfBoundsException" "Array index out of range: 9"] (cls+msg (fn [] (java.util.Arrays/sort a 0 9))))))
  (testing "compare: the first differing element, then the length; nil first"
    (is (= [0 -1 1 -1 1 -1 1]
           [(java.util.Arrays/compare [1 2] [1 2]) (java.util.Arrays/compare [1 2 3] [1 2 4]) (java.util.Arrays/compare [1 3] [1 2 4])
            (java.util.Arrays/compare [1 2] [1 2 3]) (java.util.Arrays/compare [1 2 3] [1 2]) (java.util.Arrays/compare nil [1 2])
            (java.util.Arrays/compare [1 2] nil)]))
    (is (= [2 2 -1] [(java.util.Arrays/mismatch [1 2 3] [1 2 4]) (java.util.Arrays/mismatch [1 2] [1 2 3]) (java.util.Arrays/mismatch [1 2] [1 2])])))
  (testing "toString, equals, binarySearch, fill, copyOf, hashCode"
    (is (= ["[1, 2, 3]" "null" "[1, [2, 3]]"]
           [(java.util.Arrays/toString [1 2 3]) (java.util.Arrays/toString nil) (java.util.Arrays/deepToString [1 [2 3]])]))
    (is (= [true false] [(java.util.Arrays/equals [1 2] [1 2]) (java.util.Arrays/equals [1 2] [2 1])]))
    (is (= [2 -3 -5] [(java.util.Arrays/binarySearch [1 3 5 7] 5) (java.util.Arrays/binarySearch [1 3 5 7] 4) (java.util.Arrays/binarySearch [1 3 5 7] 9)]))
    (let [f (arr [0 0 0 0])]
      (java.util.Arrays/fill f 7)
      (is (= [7 7 7 7] (vec f)))
      (java.util.Arrays/fill f 1 3 0)
      (is (= [7 0 0 7] (vec f))))
    (is (= [[1 2 3 0 0] [1 2] [2 3]]
           [(vec (java.util.Arrays/copyOf [1 2 3] 5)) (vec (java.util.Arrays/copyOf [1 2 3] 2)) (vec (java.util.Arrays/copyOfRange [1 2 3 4] 1 3))]))
    (is (= 30817 (java.util.Arrays/hashCode [1 2 3]))))
  (testing "asList: a fixed-size list — set and sort write the array, add is refused"
    (let [al (java.util.Arrays/asList 4 2 3)]
      (is (= ["[4, 2, 3]" 3 2] [(inv al "toString") (inv al "size") (inv al "get" 1)]))
      (is (= 4 (inv al "set" 0 9)))
      (is (= "[9, 2, 3]" (inv al "toString")))
      (inv al "sort" nil)
      (is (= "[2, 3, 9]" (inv al "toString")))
      (is (= ["java.lang.UnsupportedOperationException" nil] (cls+msg (fn [] (inv al "add" 1)))))
      (is (= ["java.lang.ArrayIndexOutOfBoundsException" "Index 5 out of bounds for length 3"] (cls+msg (fn [] (inv al "get" 5))))))
    (let [a (arr [3 1 2]) al (java.util.Arrays/asList a)]
      (inv al "set" 0 7)
      (is (= [7 1 2] (vec a))))))

(deftest objects-statics
  (is (= [1 961 30817] [(java.util.Objects/hash) (java.util.Objects/hash nil nil) (java.util.Objects/hash 1 2 3)]))
  (is (= [0 -1 1] [(java.util.Objects/compare 1 1 compare) (java.util.Objects/compare 1 2 compare) (java.util.Objects/compare 2 1 compare)]))
  (is (= [true false "null" "d" "x"]
         [(java.util.Objects/equals nil nil) (java.util.Objects/equals 1 nil) (java.util.Objects/toString nil)
          (java.util.Objects/toString nil "d") (java.util.Objects/requireNonNull "x")]))
  (is (= [true false 5 0] [(java.util.Objects/isNull nil) (java.util.Objects/nonNull nil) (java.util.Objects/requireNonNullElse nil 5)
                           (java.util.Objects/hashCode nil)]))
  (is (= ["java.lang.NullPointerException" "m"] (cls+msg (fn [] (java.util.Objects/requireNonNull nil "m")))))
  (is (= ["java.lang.IndexOutOfBoundsException" "Index 5 out of bounds for length 3"] (cls+msg (fn [] (java.util.Objects/checkIndex 5 3)))))
  (is (= "Range [2, 1) out of bounds for length 3" (second (cls+msg (fn [] (java.util.Objects/checkFromToIndex 2 1 3))))))
  (is (= "Range [2, 2 + 5) out of bounds for length 3" (second (cls+msg (fn [] (java.util.Objects/checkFromIndexSize 2 5 3)))))))

(deftest optional-empty
  (let [e (java.util.Optional/empty)]
    (is (= [false true "Optional.empty" 7] [(inv e "isPresent") (inv e "isEmpty") (inv e "toString") (inv e "orElse" 7)]))
    (is (= e (java.util.Optional/ofNullable nil)))
    (is (= ["java.util.NoSuchElementException" "No value present"] (cls+msg (fn [] (inv e "get"))))))
  (is (= ["Optional[3]" "Optional.empty"]
         [(inv (inv (java.util.Optional/of 2) "map" inc) "toString")
          (inv (inv (java.util.Optional/of 2) "filter" (fn [x] (> x 5))) "toString")])))
