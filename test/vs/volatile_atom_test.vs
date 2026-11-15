(ns volatile-atom-test
  "G1 Y4 (Act 1 D1-2 item 1, with item 8; operator ruling Q2, D5-62) — THE VOLATILE IS AN EPHEMERAL ATOM: the block
   `volatile!` mints is an atom of the runtime atom domain under the VOLATILE type-CID, and its only write is a swap or
   a reset on that atom — `vswap!` is the atom's swap (compare-and-swap with retry: a lost commit re-reads and re-applies
   f, so no update is lost), `vreset!` is the atom's reset. Its aux words are written once, at mint (a deftype field
   cell's mark with it), never after: a volatile is no IRef, so add-watch / remove-watch / set-validator! refuse it as
   Clojure does (Volatile cannot be cast to IRef). The race needs real threads: on `vs test` futures share one thread, so
   the mesh leg is vs/wasm-threads/tests/progs/g1_y4_vswap_contention_direct.vs (`vs mesh <it> --workers 2`: each
   volatile at W x 2,000, as the atom control is)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(deftest a-the-volatile-family
  (testing "volatile!, deref, volatile?; vreset! answers the value given, vswap! the value written, at every arity"
    (let [v (volatile! 1)]
      (is (= true (volatile? v)))
      (is (= false (volatile? (atom 1))))
      (is (= 1 @v))
      (is (= 7 (vreset! v 7)))
      (is (= 8 (vswap! v inc)))
      (is (= 10 (vswap! v + 2)))
      (is (= 13 (vswap! v + 2 1)))
      (is (= 17 (vswap! v + 1 1 1 1)))
      (is (= 17 @v))))
  (testing "nil and false are values a volatile holds"
    (let [v (volatile! :x)]
      (is (nil? (vreset! v nil)))
      (is (nil? @v))
      (is (= false (vswap! v (fn [_] false))))
      (is (= false @v))))
  (testing "a volatile holds a collection, and vswap! path-copies it"
    (let [v (volatile! [])]
      (dotimes [i 50] (vswap! v conj i))
      (is (= (vec (range 50)) @v))
      (vswap! v (fn [xs] (mapv inc xs)))
      (is (= 1275 (reduce + 0 @v))))))

(deftest b-vswap-is-a-swap
  (testing "a vswap! whose f writes the same volatile loses its commit and re-applies f to the new value (the swap's
            retry) — a read-apply-blind-write would answer 1 and drop the inner write"
    (let [v (volatile! 0)
          calls (atom 0)
          r (vswap! v (fn [x]
                        (swap! calls inc)
                        (when (= 1 @calls) (vreset! v 100))
                        (inc x)))]
      (is (= [101 101 2] [r @v @calls]))))
  (testing "the same through the 3- and 4-operand entries and the variadic one"
    (let [v (volatile! 0)
          calls (atom 0)
          f (fn [x a b c d]
              (swap! calls inc)
              (when (= 1 @calls) (vreset! v 100))
              (+ x a b c d))
          r (vswap! v f 1 0 0 0)]
      (is (= [101 101 2] [r @v @calls])))
    (let [v (volatile! 0)
          calls (atom 0)
          r (vswap! v (fn [x a] (swap! calls inc) (when (= 1 @calls) (vreset! v 100)) (+ x a)) 1)]
      (is (= [101 101 2] [r @v @calls])))
    (let [v (volatile! 0)
          calls (atom 0)
          r (vswap! v (fn [x a b] (swap! calls inc) (when (= 1 @calls) (vreset! v 100)) (+ x a b)) 1 0)]
      (is (= [101 101 2] [r @v @calls]))))
  (testing "a throwing f writes nothing and the throw goes on up"
    (let [v (volatile! 5)]
      (is (= "no" (try (vswap! v (fn [_] (throw (ex-info "no" {})))) :no-throw (catch :default e (ex-message e)))))
      (is (= 5 @v))
      (is (= 6 (vswap! v inc))))))

(deftest c-a-volatile-is-no-iref
  (testing "add-watch, remove-watch and set-validator! refuse a volatile (Clojure: Volatile cannot be cast to IRef)"
    (let [v (volatile! 1)]
      (is (thrown? ClassCastException (add-watch v :k (fn [k r o n] n))))
      (is (thrown? ClassCastException (remove-watch v :k)))
      (is (thrown? ClassCastException (set-validator! v pos?)))
      (is (= 2 (vswap! v inc)))
      (is (= -1 (vreset! v -1))))))

(deftype Y4Counter [^:volatile-mutable n] Object (bump! [this] (set! n (inc n)) n) (get-n [this] n))

(deftest d-a-field-cell-is-a-volatile-written-by-reset
  (testing "a mutable deftype field is a cell: set! in a method and from outside writes it, every read sees the value"
    (let [c (Y4Counter. 0)]
      (dotimes [_ 5] (.bump! c))
      (is (= 5 (.get-n c)))
      (is (= 5 (.-n c)))
      (set! (.-n c) 40)
      (is (= 41 (.bump! c)))
      (is (= false (volatile? (.-n c)))))))

(deftest e-many-writers-one-volatile
  (testing "8 futures x 100 vswap! inc of ONE volatile: every update is kept"
    (let [v (volatile! 0)
          fs (mapv (fn [_] (thread-future (fn [] (dotimes [_ 100] (vswap! v inc)) :done))) (range 8))
          rs (mapv thread-join fs)]
      (is (= (repeat 8 :done) rs))
      (is (= 800 @v)))))
