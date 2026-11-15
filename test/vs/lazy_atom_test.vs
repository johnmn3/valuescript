(ns lazy-atom-test
  "G1 Y5 (Act 1 D1-2 item 5) — A LAZY SEQ'S REALIZATION IS SWAPS OF ITS EPHEMERAL ATOM: the carrier (core.vs lazy-seq*)
   holds an atom in the runtime atom domain whose state is [0 f] pending · [1 tid f] claimed · [2 v] realized, and the
   first force claims it, runs the thunk once and publishes its value, all by compare-and-swap of that atom (core.vs
   lazy-force). Clojure's contract (clojure.lang.LazySeq): the thunk runs once, on the first force; every later force,
   first / rest / seq / count / realized?, reads the one value; a thunk that throws leaves the seq unrealized and the next
   force runs it again; realized? is false until the first force. A thunk that forces its own seq while it is being
   realized is an IllegalStateException here (Clojure's monitor would re-run the thunk without end). The race needs real
   threads: on `vs test` futures share one thread, so the mesh leg is
   vs/wasm-threads/tests/progs/g1_y5_lazy_contention_direct.vs (`vs mesh <it> --workers 2`: `runs= K agree= K`)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(deftest a-the-thunk-runs-once
  (testing "every force after the first reads the one value; the thunk ran once"
    (let [n (atom 0)
          s (lazy-seq (swap! n inc) (list :a :b))]
      (is (= 0 @n))
      (is (= :a (first s)))
      (is (= :a (first s)))
      (is (= [:a :b] (vec s)))
      (is (= 2 (count s)))
      (is (= '(:b) (rest s)))
      (is (= :a (first (seq s))))
      (is (= 1 @n))))
  (testing "a thunk whose value differs on every run: every reader sees the first run's"
    (let [n (atom 0)
          s (lazy-seq (list (swap! n inc)))]
      (is (= [1 1 1] [(first s) (first s) (nth s 0)]))
      (is (= 1 @n))))
  (testing "a chain built by recursion realizes each cell once"
    (let [n (atom 0)
          nats (fn nats [i] (lazy-seq (swap! n inc) (cons i (nats (inc i)))))
          s (nats 0)]
      (is (= [0 1 2 3 4] (vec (take 5 s))))
      (is (= [0 1 2 3 4] (vec (take 5 s))))
      (is (= 5 @n)))))

(deftest b-realized
  (testing "realized? is false until the first force, true after"
    (let [s (lazy-seq (list 1))]
      (is (= false (realized? s)))
      (first s)
      (is (= true (realized? s)))))
  (testing "a thunk answering nil realizes to the empty seq"
    (let [n (atom 0)
          s (lazy-seq (swap! n inc) nil)]
      (is (nil? (seq s)))
      (is (empty? s))
      (is (= true (realized? s)))
      (is (= 1 @n)))))

(deftest c-a-throw-leaves-it-pending
  (testing "a thunk that throws is run again by the next force (Clojure's LazySeq keeps fn when it throws)"
    (let [n (atom 0)
          s (lazy-seq (if (= 1 (swap! n inc)) (throw (ex-info "first force fails" {:n 1})) (list :ok)))]
      (is (= :thrown (try (first s) :no-throw (catch Exception _ :thrown))))
      (is (= false (realized? s)))
      (is (= :ok (first s)))
      (is (= true (realized? s)))
      (is (= :ok (first s)))
      (is (= 2 @n)))))

(deftest d-a-thunk-that-forces-its-own-seq
  (testing "the force inside the thunk is an IllegalStateException; the seq stays unrealized"
    (let [box (atom nil)
          s (lazy-seq (cons 1 (seq @box)))]
      (reset! box s)
      (is (thrown? IllegalStateException (first s)))
      (is (= false (realized? s))))))

(deftest e-nested-and-shared
  (testing "a carrier whose thunk answers another carrier: each realized once, readers force through both"
    (let [n (atom 0)
          inner (lazy-seq (swap! n inc) (list 1 2 3))
          outer (lazy-seq (swap! n inc) inner)]
      (is (= 1 (first outer)))
      (is (= [1 2 3] (vec outer)))
      (is (= [1 2 3] (vec inner)))
      (is (= 2 @n))))
  (testing "map / filter / range / iterate over carriers answer as before"
    (is (= [2 3 4] (vec (map inc (range 1 4)))))
    (is (= [0 2 4] (vec (filter even? (range 6)))))
    (is (= [0 1 2] (vec (take 3 (iterate inc 0)))))
    (is (= 500500 (reduce + (map inc (range 1000))))))
  (testing "8 futures force ONE seq: the thunk ran once, every future read the same value"
    (let [n (atom 0)
          s (lazy-seq (list (swap! n inc)))
          fs (mapv (fn [_] (thread-future (fn [] (first s)))) (range 8))
          rs (mapv thread-join fs)]
      (is (= 1 @n))
      (is (every? (fn [r] (= r (first s))) rs)))))
