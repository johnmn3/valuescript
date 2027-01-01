;; A set read and called, and a map called, on every kind of key. Every expected value is the JVM's.
(ns set-and-call-test
  (:require [clojure.test :refer [deftest is]]))

(def ks ["a" "" ":a" "é" "😀" 'a 'x/y \a \é \space :a :x/y 0 1 -1 4095 4096 65535 65536 -1024 -1025 2147483647 -2147483648 9007199254740993
         2.5 true false [1 2] '(3 4) #{1} {:a 1} 1/3 (apply str (repeat 3000 "k"))])
(def st (set ks))
(def big (into st (concat (range 100 1100) (map #(str "key" %) (range 1000)))))
(def m (into {} (map-indexed (fn [i k] [k i]) ks)))
(def bigm (into m (map (fn [i] [(+ 100 i) :n]) (range 1000))))

(deftest what-is-there
  (doseq [k ks s [st big (conj st :more) (with-meta st {:z 1})]]
    (is (= k (get s k)) (pr-str k))
    (is (= k (get s k :no)) (pr-str k))
    (is (= k (s k)) (pr-str k))
    (is (contains? s k) (pr-str k))
    (is (nil? (get (disj s k) k)) (pr-str k))
    (is (= :no (get (disj s k) k :no)) (pr-str k)))
  (doseq [[i k] (map-indexed vector ks) mm [m bigm]]
    (is (= [i i i] [(mm k) (mm k :no) (get mm k)]) (pr-str k))))

(deftest what-is-not
  (doseq [k ["z" 'z \z :z 7 -7 5000 70000 99999999999 2.25 [1] nil] s [st #{} big]]
    (is (nil? (s k)) (pr-str k))
    (is (= [nil :no] [(get s k) (get s k :no)]) (pr-str k))
    (is (not (contains? s k)) (pr-str k)))
  (doseq [k ["z" 'z \z :z 7 -7 5000 99999999999 nil] mm [m {} bigm]]
    (is (= [nil :no] [(mm k) (mm k :no)]) (pr-str k))))

(deftest nil-and-false-in-a-set
  (is (= [nil nil true false] [(get #{nil} nil :no) (#{nil} nil) (contains? #{nil} nil) (contains? #{1} nil)]))
  (is (= [false false true] [(get #{false} false :no) (#{false} false) (contains? #{false} false)])))

(deftest the-member-is-the-one-kept
  (is (= {:n 1} (meta (get #{(with-meta 'a {:n 1})} 'a))))
  (is (= {:n 1} (meta (#{(with-meta 'a {:n 1})} 'a))))
  (is (= {:n 1} (meta (#{(with-meta [1] {:n 1})} [1])))))

(deftest sorted-ones
  (is (= [3 nil :no] [(get (sorted-set 1 3) 3) ((sorted-set 1 3) 2) (get (sorted-set 1 3) 2 :no)]))
  (is (= ["b" nil] [((sorted-set "a" "b") "b") ((sorted-set "a" "b") "c")]))
  (is (= [:x nil :no] [((sorted-map 1 :x) 1) ((sorted-map 1 :x) 2) ((sorted-map 1 :x) 2 :no)]))
  (is (= [3 nil] [((sorted-set-by > 1 3) 3) ((sorted-set-by > 1 3) 2)])))

(deftest as-a-function
  (is (= [1 3 1] (filter #{1 3} [1 2 3 4 1])))
  (is (= [2 4] (remove #{1 3} [1 2 3 4])))
  (is (= "ba" (apply str (filter #{\a \b} "xbyaz"))))
  (is (= 3 (some #{3 4} [1 2 3 4])))
  (is (= [:one nil :two] (map {1 :one 2 :two} [1 9 2])))
  (is (= [1 nil] (map {"a" 1} ["a" "b"])))
  (is (= [:t :t] [(apply {1 :t} [1]) (apply #{:t} [:t])]))
  (is (= [1 3 5] (keep {:a 1 :b 3 :c 5} [:a :b :z :c]))))
