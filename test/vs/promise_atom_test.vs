(ns promise-atom-test
  "G1 Y2 (Act 1 D1-2 item 3, with items 7 and 8) — THE PROMISE IS AN EPHEMERAL ATOM: its state is an atom in the runtime
   atom domain over an UNSET sentinel, and `deliver` (or invoking the promise) is ONE swap that sets only from unset, so
   exactly one deliver wins, a second is a no-op, and no deliver is lost. Clojure's contract (clojure.core/promise):
   invoking the promise delivers — it answers the promise when it delivered and nil otherwise (the value stays the
   first's); deref answers the value; a timed deref of an undelivered promise answers its timeout value; realized?
   whether it was delivered. The race needs real threads: on `vs test` futures share one thread, so the mesh leg is
   vs/wasm-threads/tests/progs/g1_y2_promise_race.vs (`vs mesh <it> --workers 2`: `rounds= K one-winner= K agree= K`)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(deftest a-first-deliver-wins-a-second-is-a-no-op
  (testing "deliver answers the promise the first time and nil after; the value stays the first's"
    (let [p (promise)
          r1 (deliver p :first)
          r2 (deliver p :second)]
      (is (identical? p r1))
      (is (nil? r2))
      (is (= :first @p))
      (is (= :first (deref p 10 :timeout)))))
  (testing "invoking the promise is deliver (Clojure's deliver is (promise val))"
    (let [p (promise)]
      (is (identical? p (p 1)))
      (is (nil? (p 2)))
      (is (nil? (deliver p 3)))
      (is (= 1 @p))))
  (testing "a value that looks like the unset state is still a delivered value"
    (let [p (promise)]
      (is (identical? p (deliver p nil)))
      (is (= true (realized? p)))
      (is (nil? @p))
      (is (nil? (deliver p :late)))
      (is (nil? @p))
      (is (nil? (deref p 10 :timeout))))
    (let [p (promise)]
      (deliver p false)
      (is (= false @p))
      (is (nil? (deliver p true)))
      (is (= false @p)))))

(deftest b-undelivered-deref-and-realized
  (testing "a timed deref of an undelivered promise answers its timeout value; realized? false, then true"
    (let [p (promise)]
      (is (= false (realized? p)))
      (is (= :timeout (deref p 10 :timeout)))
      (is (= :tv (deref p 0 :tv)))
      (deliver p 7)
      (is (= true (realized? p)))
      (is (= 7 (deref p 10 :timeout)))))
  (testing "a promise is an IFn and no collection"
    (let [p (promise)]
      (is (ifn? p))
      (is (not (coll? p))))))

(deftest c-many-delivers-one-winner
  (testing "8 futures each deliver their own value to ONE promise: exactly one answers the promise, every deref agrees"
    (let [p (promise)
          fs (mapv (fn [i] (thread-future (fn [] [(identical? p (deliver p i)) @p]))) (range 8))
          rs (mapv thread-join fs)
          wins (filterv first rs)]
      (is (= 1 (count wins)))
      (is (every? (fn [r] (= (second r) @p)) rs))
      (is (= @p (some (fn [i] (when (first (nth rs i)) i)) (range 8)))))))

(deftest d-promises-are-independent
  (testing "each promise has its own state"
    (let [ps (mapv (fn [_] (promise)) (range 5))]
      (doseq [i (range 0 5 2)] (deliver (nth ps i) i))
      (is (= [true false true false true] (mapv realized? ps)))
      (is (= [0 :u 2 :u 4] (mapv (fn [p] (deref p 0 :u)) ps))))))
