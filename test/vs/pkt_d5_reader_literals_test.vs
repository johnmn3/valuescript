(ns pkt-d5-reader-literals-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet D5 (test/up1-conformance/WORK-ITEMS.md), its non-numeric part: reader literals the compiler's reader did
;; not read. `#:ns{…}` — Clojure 1.9's namespaced map — read on builder f87257fc as a tagged literal and stopped the
;; compile. (The numeric literals — ratios, BigDecimals — wait on packet A2's numeric tower.)

(deftest namespaced-maps
  (testing "a bare keyword key takes the namespace"
    (is (= {:event/type :search :event/id 5} #:event{:type :search :id 5}))
    (is (= :search (:event/type #:event{:type :search :id 5})))
    (is (= 2 (count #:x{:a 1 :b 2}))))
  (testing ":_/k is bare, and a key with a namespace keeps it"
    (is (= {:k 9} #:x{:_/k 9}))
    (is (nil? (:k #:_{:k 9})))
    (is (= {:other/k 1 :x/j 2} #:x{:other/k 1 :j 2})))
  (testing "a symbol key is qualified too"
    (is (= (quote {x/a 1}) (quote #:x{a 1}))))
  (testing "the values are evaluated"
    (is (= {:n/v 3} #:n{:v (+ 1 2)}))))
