(ns direct-write-test
  "THE DIRECT WRITE READS NOTHING BACK (core.vs prog--reset!--2, 2026-12-08): reset! / vreset! on an atom or volatile
   with no metadata, validator or watch pins, writes, flushes, keeps the value written and unpins. It no longer peeks
   the value it replaces, nor marks the atom's value again after the unpin. What must still hold, each a test below:

   - reset! answers the value it was given, and the atom holds that value (vreset! the same);
   - a value a reset! replaced is still whole for the frame that holds it, through a churn that frees thousands of
     blocks after it;
   - a value read from the atom before a reset! replaced it is still whole for its reader;
   - a churn of fresh values through reset! is reclaimed as it was (bound: 64 blocks, the scope's own);
   - an atom with a validator, a watch or metadata takes the general path and behaves as it did."
  (:require [clojure.test :refer [deftest testing is]]))

(defrecord Pt [x y])

(defn- live [] (reduce + (subvec (js/kr.alloc_class_audit) 0 15)))

(deftest reset-answers-the-value-it-was-given
  (let [a (atom 0)
        v {:a 1 :b [1 2 3]}]
    (is (identical? v (reset! a v)))
    (is (identical? v @a))
    (is (= 7 (reset! a 7)))
    (is (= 7 @a))
    (is (nil? (reset! a nil)))
    (is (nil? @a))
    (is (= (->Pt 1 2) (reset! a (->Pt 1 2))))
    (is (= (->Pt 1 2) @a))))

(deftest vreset-answers-the-value-it-was-given
  (let [v (volatile! 0)
        x [1 {:k 2}]]
    (is (identical? x (vreset! v x)))
    (is (identical? x @v))
    (is (= 5 (vreset! v 5)))
    (is (= 5 @v))))

(deftest a-replaced-value-is-still-its-holders
  (let [a (atom 0)
        v (->Pt 1 [2 3])
        w (vec (range 50))]
    (reset! a v)
    (reset! a w)
    (reset! a 0)
    (dotimes [i 2000] (reset! a (->Pt i [i i])))
    (is (= (->Pt 1 [2 3]) v))
    (is (= 50 (count w)))
    (is (= 49 (peek w)))
    (is (= 1225 (reduce + w)))
    (is (= (->Pt 1999 [1999 1999]) @a))))

(deftest a-value-read-before-the-reset-is-still-its-readers
  (let [a (atom (->Pt 1 {:k [2 3]}))
        old @a]
    (reset! a (->Pt 3 4))
    (dotimes [i 2000] (reset! a [i i]))
    (is (= (->Pt 1 {:k [2 3]}) old))
    (is (= [1999 1999] @a))))

(deftest a-churn-through-reset-is-reclaimed
  (let [a (atom (->Pt 0 0))
        v (volatile! (->Pt 0 0))]
    (dotimes [i 200] (reset! a (->Pt i i)) (vreset! v (->Pt i i)))
    (let [b0 (live)
          _ (dotimes [i 2000] (reset! a (->Pt i (+ i 1))))
          b1 (live)
          _ (dotimes [i 2000] (vreset! v (->Pt i (+ i 1))))
          b2 (live)]
      (is (= (->Pt 1999 2000) @a))
      (is (= (->Pt 1999 2000) @v))
      (is (<= (- b1 b0) 64) (str "2,000 reset!s of a fresh record grew the live-block census by " (- b1 b0)))
      (is (<= (- b2 b1) 64) (str "2,000 vreset!s of a fresh record grew the live-block census by " (- b2 b1))))))

(deftest the-general-path-is-as-it-was
  (testing "a validator refuses a value and the atom keeps the one it had"
    (let [a (atom 1 :validator pos?)]
      (is (thrown? Exception (reset! a -1)))
      (is (= 1 @a))
      (is (= 2 (reset! a 2)))
      (is (= 2 @a))))
  (testing "a watch sees the value replaced and the value written"
    (let [a (atom 1)
          seen (atom [])]
      (add-watch a :w (fn [_ _ o n] (swap! seen conj [o n])))
      (is (= 2 (reset! a 2)))
      (is (= (->Pt 3 3) (reset! a (->Pt 3 3))))
      (is (= [[1 2] [2 (->Pt 3 3)]] @seen))
      (remove-watch a :w)
      (is (= 4 (reset! a 4)))
      (is (= 2 (count @seen)))))
  (testing "an atom with metadata"
    (let [a (atom 1 :meta {:k 1})]
      (is (= 3 (reset! a 3)))
      (is (= 3 @a))
      (is (= {:k 1} (meta a))))))
