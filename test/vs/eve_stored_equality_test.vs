;; vs-test-timeout: 1200 — a program composing eve; eve_deref_test.vs measured 7.5-11.8 min for one at one worker on a 4-core box
(ns eve-stored-equality-test
  "A value read from an eve atom equals itself inside swap!, and a transaction on a ref holding a collection commits.

   With vs.alpha (or vs.flat) in the program an eve atom's reads answer flat values, and a flat value stored back reads
   as eve.flat.freeze's frozen value inside swap!. It was digested as a reference, a new number each time: (= c cur)
   answered false for the value read just before, so a guarded swap! changed nothing and said nothing, and vs.stm's
   commit, which is such a swap!, ran its transaction again for ever. eve's own test, on its other hosts:
   test/eve/stored_equality_test.cljc in eve's repository."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.alpha]
            [vs.atom :as ea]
            [vs.stm :as stm]))

(def values
  {"map" {:p 1 :q "x"} "nested map" {:a {:b {:c 1}}} "vector" [1 2 3] "maps in a vector" [{:a 1} {:a 2}]
   "set" #{1 2} "empty vector" [] "empty map" {} "string" "abc" "number" 7 "nil" nil})

(defn compared
  "[(= stored read) (= read stored)] inside a swap! of a, for the value read just before; k names a part, nil the whole"
  [a k]
  (let [part (fn [v] (if k (get v k) v)) seen (atom nil) cur @a]
    (swap! a (fn [c] (reset! seen [(= (part c) (part cur)) (= (part cur) (part c))]) c))
    @seen))

(deftest a-value-read-and-stored-back-equals-itself
  (doseq [[label x] values]
    (testing label
      (let [a (ea/atom {:v x :in []})]
        (swap! a assoc :v (:v @a))
        (swap! a assoc :in (vec (list (:v @a))))
        (doseq [k [:v :in nil]]
          (is (= [true true] (compared a k)) (str label " " (or k "whole"))))
        (is (= {:v x :in [x]} @a))))))

(deftest a-guarded-swap-lands-every-time
  (let [a (ea/atom {:value 0 :history []})]
    (dotimes [i 12]
      (let [cur @a
            new {:value (inc (:value cur))
                 :history (vec (take 4 (into [{:point i :value (:value cur)}] (:history cur))))}]
        (swap! a (fn [c] (if (= c cur) new c)))))
    (is (= {:value 12 :history (mapv (fn [i] {:point i :value i}) [11 10 9 8])} @a))))

(deftest a-transaction-on-a-ref-holding-a-collection-commits
  (doseq [[label init] {"vector" [] "map" {} "set" #{}}]
    (let [r (stm/make-ref init {})
          add (fn [v i] (if (map? v) (assoc v i {:n i}) (conj v i)))
          ;; a transaction that cannot commit runs its function again and again: three runs are enough to know
          once (fn [i] (let [runs (atom 0)]
                         (stm/dosync
                          (stm/alter* r (fn [v] (if (> (swap! runs inc) 3)
                                                  (throw (ex-info "it does not commit" {:transaction i}))
                                                  (add v i)))
                                      []))))]
      (is (= 6 (loop [i 0]
                 (if (and (< i 6) (try (once i) true (catch Exception _ false)))
                   (recur (inc i))
                   i)))
          (str label ": six transactions, one after another"))
      (is (= (reduce add init (range 6)) (stm/deref-ref r)) label))))
