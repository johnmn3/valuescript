(ns pending-write-test
  "THE PENDING WRITE (program_runtime.vs kwrite / kcas_id, 2026-12-08): a blind write and an identity CAS install the
   atom's slot PENDING — no image, no seal — because neither compares a digest. What must still hold, each a test below:

   - a value written is the value read, for every kind a slot names (a struct, a vector, a map, a list, a string, a
     heap int, an immediate, nil);
   - compare-and-set! stays the identity compare over a slot that was written pending (an equal-but-rebuilt expected
     value loses and writes nothing, the installed value wins);
   - a value that reached its atom unsealed still answers `=` (the seal is taken when something asks for it);
   - the one digest compare left — the var metadata's CAS (rt-var-cas-meta!, kcas: atom_cas_x) — wins over a slot the
     write left pending: alter-meta! after a blind write of the metadata;
   - a churn of fresh values is reclaimed as it was: the live-block census of 2,000 stored records grows by no more
     than the same 2,000 written before this unit did (bound: 64 blocks, the scope's own)."
  (:require [clojure.test :refer [deftest testing is]]))

(defrecord Pt [x y])

(defn- live [] (reduce + (subvec (js/kr.alloc_class_audit) 0 15)))

(deftest a-value-written-is-the-value-read
  (let [a (atom 0)]
    (reset! a (->Pt 1 2))      (is (= (->Pt 1 2) @a))
    (reset! a [1 2])           (is (= [1 2] @a))
    (reset! a {:a 1 :b 2})     (is (= {:a 1 :b 2} @a))
    (reset! a (list 1 2))      (is (= '(1 2) @a))
    (reset! a "text")          (is (= "text" @a))
    (reset! a 100000)          (is (= 100000 @a))
    (reset! a 7)               (is (= 7 @a))
    (reset! a :k)              (is (= :k @a))
    (reset! a nil)             (is (nil? @a))
    (reset! a false)           (is (false? @a))))

(deftest the-identity-cas-over-a-pending-slot
  (let [v [1 2 3]
        a (atom 0)]
    (reset! a v)
    (testing "an equal-but-rebuilt expected value loses and writes nothing"
      (is (false? (compare-and-set! a (vec (list 1 2 3)) :x)))
      (is (identical? v @a)))
    (testing "the installed value wins"
      (is (true? (compare-and-set! a v :x)))
      (is (= :x @a)))
    (testing "and a value the CAS itself installed is expected by identity in the next one"
      (let [w {:n 1}]
        (is (true? (compare-and-set! a :x w)))
        (is (false? (compare-and-set! a {:n 1} :y)))
        (is (true? (compare-and-set! a w :y)))
        (is (= :y @a))))))

(deftest swaps-over-pending-slots
  (let [a (atom {:n 0})
        b (atom [])
        c (atom (->Pt 0 0))]
    (dotimes [_ 1000] (swap! a update :n inc))
    (dotimes [i 1000] (swap! b conj i))
    (dotimes [i 1000] (swap! c assoc :x i))
    (is (= {:n 1000} @a))
    (is (= 1000 (count @b)))
    (is (= 999 (peek @b)))
    (is (= (->Pt 999 0) @c))))

(deftest a-value-never-sealed-still-answers-equal
  (let [a (atom nil)
        b (atom nil)]
    (reset! a (->Pt 3 [4 5]))
    (reset! b (->Pt 3 [4 5]))
    (is (= @a @b))
    (is (not (identical? @a @b)))
    (reset! b (->Pt 3 [4 6]))
    (is (not= @a @b))
    (reset! a {:k [1 {:z 2}]})
    (reset! b {:k [1 {:z 2}]})
    (is (= @a @b))
    (is (= (hash @a) (hash @b)))))

(def ^{:tag 1} marked 0)

(deftest the-digest-cas-over-a-pending-slot
  (testing "alter-meta! after a blind write of the metadata (reset-meta!): the CAS that compares digests wins"
    (reset-meta! #'marked {:tag 2 :made [1 2 3]})
    (is (= 2 (:tag (meta #'marked))))
    (alter-meta! #'marked assoc :tag 3)
    (is (= 3 (:tag (meta #'marked))))
    (alter-meta! #'marked update :made conj 4)
    (is (= [1 2 3 4] (:made (meta #'marked)))))
  (testing "an atom's own metadata, the same two writes"
    (let [a (atom 0 :meta {:n 1})]
      (reset-meta! a {:n 2 :v [1]})
      (alter-meta! a update :n inc)
      (is (= {:n 3 :v [1]} (meta a))))))

(deftest a-churn-of-stored-values-is-reclaimed
  (let [a (atom (->Pt 0 0))]
    (dotimes [i 200] (reset! a (->Pt i i)))
    (let [b0 (live)
          _ (dotimes [i 2000] (reset! a (->Pt i (+ i 1))))
          b1 (live)
          _ (dotimes [i 2000] (swap! a assoc :x i))
          b2 (live)]
      (is (= (->Pt 1999 2000) @a))
      (is (<= (- b1 b0) 64) (str "2,000 reset!s of a fresh record grew the live-block census by " (- b1 b0)))
      (is (<= (- b2 b1) 64) (str "2,000 swap!s of a fresh record grew the live-block census by " (- b2 b1))))))
