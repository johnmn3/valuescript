(ns c2-assoc3-test
  "`-c2-assoc3`, MEMBER code's 3-arg `assoc` (bake.vs c2-alias-members), with no host array (C, out/u2.md 2026-12-12
   8:29 AM ET; docs/type-system/U2-unboxing.md §3.1). As member code, assoc onto a vector or onto a hash map past eight
   entries trapped host.construct-0: the VSv1 body evaluated (js/Array.) before its slab arm. The fix makes its body
   the program's own assoc, prog--assoc--3. That routes a map through rt-passoc ($passoc), a vector through $pvassoc
   by Clojure's index rules, nil to {k v}, and a set to Clojure's ClassCastException.

   This is a PROGRAM pin: a program's assoc is prog--assoc--3 already, so these rows pin the answers the member now
   takes, each Clojure's. The member-code leg runs only as code linked into the builder, so it is measurable only on a
   pair carrying the change (the landing after L1)."
  (:require [clojure.test :refer [deftest is]]))

(deftest a-vector-by-clojures-index-rules
  (is (= [1 :x 3] (assoc [1 2 3] 1 :x)))
  (is (= [1 2 3 :x] (assoc [1 2 3] 3 :x)))             ;; index = count appends
  (is (= [:a] (assoc [] 0 :a)))
  (is (thrown? IndexOutOfBoundsException (assoc [1 2 3] 5 :x))))

(deftest a-map-at-any-size
  (is (= {:a 1 :b 2} (assoc {:a 1} :b 2)))
  (let [m (reduce (fn [m i] (assoc m i (* i i))) {} (range 12))]   ;; past eight entries
    (is (= 12 (count m)))
    (is (= 121 (get m 11)))
    (is (= (zipmap (range 12) (map (fn [i] (* i i)) (range 12))) m)))
  (let [m {:a 1}]
    (is (identical? m (assoc m :a 1)))))                 ;; an identical value answers the map itself

(deftest nil-a-sorted-map-and-a-set
  (is (= {:a 1} (assoc nil :a 1)))
  (is (= [1 2 3] (vec (keys (assoc (sorted-map 3 :c 1 :a) 2 :b)))))
  (is (thrown? ClassCastException (assoc #{1} 1 2))))
