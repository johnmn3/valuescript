;; clojure.string/join and escape: the pieces rendered once and joined as text, a character past U+FFFF whole or in its
;; two UTF-16 units. Every expected value is the JVM's.
(ns text-join-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(def texts ["" "a" "abc" "é" "a😀b" "😀" "😀😀" "x😀" "日本😀語"])

(deftest join-puts-a-text-back
  (doseq [t texts]
    (is (= t (str/join "" (seq t))) t)
    (is (= t (str/join (seq t))) t)
    (is (= t (str/join "" (vec t))) t)
    (is (= t (str/join nil (map str t))) t)
    (is (= (.hashCode t) (.hashCode (str/join "" (seq t)))) t)
    (is (= (count t) (count (str/join "" (seq t)))) t)))

(deftest join-of-values
  (is (= "" (str/join "," [])))
  (is (= "" (str/join "," nil)))
  (is (= "" (str/join "" [])))
  (is (= "" (str/join "," [nil])))
  (is (= "," (str/join "," [nil nil])))
  (is (= "1" (str/join "," [1])))
  (is (= "1, 2.5, :k, sym, s, c, true, , [1 2]" (str/join ", " [1 2.5 :k 'sym "s" \c true nil [1 2]])))
  (is (= "a--b--c" (str/join "--" '("a" "b" "c"))))
  (is (= "0 1 2 3" (str/join " " (range 4))))
  (is (= "0 1 2 3" (str/join \space (map identity (range 4)))))
  (is (= "a1b" (str/join 1 ["a" "b"])))
  (is (= "[:a 1]" (str/join "," {:a 1})))
  (is (= "x" (str/join "," #{"x"})))
  (is (= "a😀b😀c" (str/join "😀" ["a" "b" "c"])))
  (is (thrown? Exception (str/join "," 5))))

(deftest join-of-many
  (let [n 40000 r (str/join "," (range n))]
    (is (= (+ (reduce + (map #(count (str %)) (range n))) (dec n)) (count r)))
    (is (= (range n) (map parse-long (str/split r #",")))))
  (is (= (apply str (repeat 30000 "ab")) (str/join "" (repeat 30000 "ab")))))

(deftest an-element-is-rendered-once
  (let [calls (atom 0)
        t (str/join "," (map (fn [i] (swap! calls inc) i) (range 100)))]
    (is (= 100 @calls))
    (is (= 289 (count t)))))

(deftest escape
  (doseq [t texts]
    (is (= t (str/escape t {})) t)
    (is (= t (str/escape t {\z "?"})) t))
  (is (= "&lt;b&gt; &amp; é" (str/escape "<b> & é" {\< "&lt;" \> "&gt;" \& "&amp;"})))
  (is (= "1b" (str/escape "ab" {\a 1})))
  (is (= "ac" (str/escape "abc" {\b ""})))
  (is (= "a[😀]b" (str/escape "a😀b" {(first "😀") "[😀" (second "😀") "]"})))
  (is (= ["a" 55357 56832 "b"] (let [seen (atom [])]
                                 (str/escape "a😀b" (fn [c] (swap! seen conj (if (< (int c) 128) (str c) (int c))) nil))
                                 @seen)))
  (let [t (apply str (repeat 5000 "a<"))]
    (is (= (apply str (repeat 5000 "a&lt;")) (str/escape t {\< "&lt;"})))))

(deftest printed-halves-meet
  (doseq [t texts]
    (is (= t (with-out-str (doseq [c t] (print c)))) t)
    (is (= t (with-out-str (run! print t))) t))
  (is (= "" (with-out-str nil)))
  (is (= "1 :a b\n[\"x\" \\c]\n" (with-out-str (println 1 :a 'b) (prn ["x" \c]))))
  (is (= "a[b]c" (with-out-str (print "a") (print (str "[" (with-out-str (print "b")) "]")) (print "c"))))
  (let [n 3000] (is (= (apply str (range n)) (with-out-str (doseq [i (range n)] (print i)))))))

(deftest one-argument-join-and-apply-str
  (doseq [[want c] [["" nil] ["" []] ["" ()] ["" {}] ["" ""] ["" (map inc [])] ["" [nil]] ["" [nil nil nil nil nil]]
                    ["1" [1]] ["123" [1 2 3]] ["123" '(1 2 3)] ["123" (map inc (range 3))] ["0123456" (range 7)]
                    ["abcde" (list "a" "b" "c" "d" "e")] [":a1b[2 3]nil" [:a 1 'b [2 3] "nil"]] ["[:a 1]" {:a 1}]
                    ["12345" (sorted-set 5 4 3 2 1)] ["34567" (subvec [1 2 3 4 5 6 7] 2)] ["45671" (concat [4 5 6] [7 1])]
                    ["ab" (first {"a" "b"})] ["12345" (into-array [1 2 3 4 5])] ["12345" (java.util.ArrayList. [1 2 3 4 5])]
                    ["23456" (rest [1 2 3 4 5 6])] ["12345" (with-meta [1 2 3 4 5] {:a 1})]]]
    (is (= want (str/join c)) (pr-str want))
    (is (= want (apply str c)) (pr-str want)))
  (is (thrown? Exception (str/join 5)))
  (let [calls (atom 0) c (map (fn [i] (swap! calls inc) i) (range 200))]
    (is (= 490 (count (str/join c))))
    (is (= 200 @calls)))
  (let [f (fn [& xs] (count xs))]
    (is (= 6 (apply f [1 2 3 4 5 6]))))
  (is (= "x12345" (apply str "x" [1 2 3 4 5]))))
