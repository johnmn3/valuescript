;; Maps and sets keyed by strings, symbols and chars, read every way a map is. Every expected value is the JVM's.
(ns map-text-keys-test
  (:require [clojure.test :refer [deftest is]]))

(defrecord R [a])
(def long-text (apply str (repeat 3000 "k")))
(def ks ["a" "b" "" ":a" "é" "😀" "a\u0001" (str \u0001 "a") "\u0003a" "\u0004a" "\u0005" "nil" "1" long-text (subs long-text 0 1949) (subs long-text 0 1950)
         'a 'b 'x/y 'nil* \a \b \é \u0000 \u0004 \space \: \newline (first "😀") (second "😀")
         :a :x/y 1 2.5 nil true [1 "a"] ["a"] #{"a"} {"a" 1} ["a" \b 'c]])
(defn copy [k] (cond (string? k) (apply str (seq k)) (symbol? k) (symbol (namespace k) (name k)) (char? k) (char (int k)) :else k))
(def m (into {} (map-indexed (fn [i k] [k i]) ks)))
(def big (into m (map (fn [i] [(str "key" i) i]) (range 2000))))

(deftest every-way-to-read
  (doseq [[i k] (map-indexed vector ks) mm [m big (with-meta m {:z 1})]]
    (let [c (copy k)]
      (is (= i (get mm k)) (pr-str k))
      (is (= i (get mm c)) (pr-str k))
      (is (= i (get mm c :no)) (pr-str k))
      (is (= i (mm c)) (pr-str k))
      (is (= i (mm c :no)) (pr-str k))
      (is (= [k i] (find mm c)) (pr-str k))
      (is (contains? mm c) (pr-str k))
      (is (= (count mm) (inc (count (dissoc mm c)))) (pr-str k))
      (is (= :new (get (assoc mm c :new) k)) (pr-str k))
      (is (= (inc i) (get (update mm c inc) c)) (pr-str k)))))

(deftest what-is-not-there
  (doseq [k ["z" "aa" 'z 'x/a \z \A "A" "😁" "keyx" (str long-text "k")] mm [m big]]
    (is (nil? (get mm k)) (pr-str k))
    (is (= :no (get mm k :no)) (pr-str k))
    (is (nil? (mm k)) (pr-str k))
    (is (= :no (mm k :no)) (pr-str k))
    (is (not (contains? mm k)) (pr-str k)))
  (is (= [nil nil nil] [(get {"a" 1} \a) (get {\a 1} "a") (get {'a 1} "a")]))
  (is (= [nil nil nil] [(get {"a" 1} 'a) (get {:a 1} "a") (get {"a" 1} :a)]))
  (is (= [nil nil] [(get {} "a") (get nil "a")])))

(deftest nil-and-false-values
  (let [mm {"n" nil "f" false \n nil \f false 'n nil}]
    (is (= [nil nil nil false false] [(get mm "n" :no) (get mm \n :no) (get mm 'n :no) (get mm "f" :no) (get mm \f :no)]))
    (is (= [nil false] [(mm "n" :no) (mm \f :no)]))))

(deftest other-receivers
  (is (= [1 nil :no] [(get (sorted-map "a" 1 "b" 2) "a") (get (sorted-map "a" 1) "z") (get (sorted-map "a" 1) "z" :no)]))
  (is (= [1 nil] [(get (sorted-map \a 1) \a) ((sorted-map \a 1) \b)]))
  (is (= [2 nil] [(get (sorted-map-by (fn [a b] (compare b a)) "a" 1 "b" 2) "b") (get (sorted-map-by (fn [a b] (compare b a)) "a" 1) "q")]))
  (is (= ["a" nil :no] [(get #{"a" \b} "a") (get #{"a"} "z") (get #{"a"} "z" :no)]))
  (is (= [\b nil \b] [(#{"a" \b} \b) (#{"a" \b} \c) (get #{\b} \b)]))
  (is (= [nil nil :no] [(get [1 2] "a") (get "abc" "a") (get '(1) \a :no)]))
  (is (= [nil :no 5] [(get (->R 1) "a") (get (->R 1) "a" :no) (get (assoc (->R 1) "a" 5) "a")]))
  (is (= [1 nil 7] [(get (transient {"a" 1}) "a") (get (transient {\a 1}) \b) (get (assoc! (transient {\a 1}) \b 7) \b)])))

(deftest the-usual-uses
  (is (= {\a 5 \b 2 \r 2 \c 1 \d 1} (frequencies "abracadabra")))
  (is (= {"the" 2 "a" 1} (reduce (fn [acc w] (assoc acc w (inc (get acc w 0)))) {} ["the" "a" "the"])))
  (is (= {1 ["a" "b"] 2 ["cc"]} (group-by count ["a" "b" "cc"])))
  (is (= {"a" 1} (select-keys {"a" 1 "b" 2} ["a" "z"])))
  (is (= 3 (get-in {"a" {\b {'c 3}}} ["a" \b 'c])))
  (is (= "bcd" (apply str (map {\a \b \b \c \c \d} "abc"))))
  (is (= [1 2] (let [{:strs [a b]} {"a" 1 "b" 2}] [a b])))
  (is (= [1 2] (let [{:syms [a b]} {'a 1 'b 2}] [a b])))
  (is (= [true false] (map #(contains? #{\a "x"} %) [\a \x]))))
