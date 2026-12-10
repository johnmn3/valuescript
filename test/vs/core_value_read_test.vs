(ns core-value-read-test
  "A clojure.core name read as a VALUE is core's fn, whatever language library is loaded. vs.thread excludes realized?,
   deref, promise, deliver, pmap … and defs its own (eve.thread's); a bare value read of such a name took the registry's
   tail hit `vs.thread/<name>` and kept it under the bare name (program_runtime.vs $var_lookup), so `(mapv realized? ps)`
   in a namespace that only refers thread-future threw eve.thread.future/IFuture's \"No implementation of method: :-entry\"
   while `(realized? p)` called direct answered. MEASURED before: main 696e4b51dd9, pair 9d31dbf48e74220f, wasmtime leg —
   promise_atom_test 28 passed 1 failed, the failure d's `(mapv realized? ps)`."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(deftest a-realized?-as-a-value-is-core's
  (testing "realized? handed to mapv, and through a fn param, answers as realized? called"
    (let [p1 (promise) p2 (promise) d (delay 1)]
      (deliver p1 1)
      (is (= [true false] (mapv realized? [p1 p2])))
      (is (= true ((fn [f x] (f x)) realized? p1)))
      (is (= false ((fn [f x] (f x)) realized? d)))
      (is (= [true false] [(realized? p1) (realized? p2)])))))

(deftest b-promise-and-deliver-as-values-are-core's
  (testing "a promise made through the value promise takes core's deliver and deref"
    (let [p ((fn [f] (f)) promise)]
      (is (identical? p (deliver p 5)))
      (is (= 5 @p))))
  (testing "deliver handed on delivers a core promise"
    (let [p (promise)]
      (is (identical? p ((fn [f] (f p 6)) deliver)))
      (is (= 6 (deref p 10 :timeout))))))

(deftest c-deref-as-a-value-is-core's
  (testing "deref mapped over an atom, a delay and a delivered promise"
    (let [p (promise)]
      (deliver p :p)
      (is (= [1 2 :p] (mapv deref [(atom 1) (delay 2) p]))))))

(deftest d-the-call-still-reaches-vs-thread
  (testing "a thread-future joined is its value (the refer is untouched)"
    (is (= 42 (thread-join (thread-future (fn [] 42)))))))
