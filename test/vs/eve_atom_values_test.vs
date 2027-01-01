;; vs-test-timeout: 1800 — a program composing eve; eve_deref_test.vs measured 7.5-11.8 min for one at one worker on a 4-core box
(ns eve-atom-values-test
  "An eve atom gives back the value it holds, for every kind of value a root can be.

   No program of the suite read a collection back from an eve atom: eve_disk_test.vs pins the scalar bytes and the key
   hash, eve_deref_test.vs a promise. MEASURED (2026-12-25, pair 7e9b17a4afec7c58): the first deref of an atom holding a
   map threw `mmap-atom: unknown root value type-id 237`, because eve's records had lost the calls that register the
   readers of its map, vector, set and list (records_statements_test.vs)."
  (:require [clojure.test :refer [deftest is]]
            [vs.atom :as ea]))

(deftest every-kind-of-root-reads-back
  (doseq [v [{:a 1 :b "x"} {} {:a {:b [1 #{2}]}} [1 2 3] [] [{:a 1} {:a 2}] #{1 2} #{} (list 1 2) "abc" 7 2.5 :k true nil]]
    (is (= v @(ea/atom v)) (pr-str v))))

(deftest a-swap-reads-the-root-it-replaces
  (let [a (ea/atom {:n 0 :seen []})]
    (dotimes [i 5] (swap! a (fn [m] (-> m (update :n inc) (update :seen conj i)))))
    (is (= {:n 5 :seen [0 1 2 3 4]} @a))))
