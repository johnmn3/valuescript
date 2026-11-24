;; vs-test-timeout: 300
(ns b1-text-utf16-test
  "B1 (docs/binary-native.md §5): text is UTF-8 bytes read in UTF-16 units, as Clojure's String — count, subs, nth,
   .charAt, seq, index-of and compare count UTF-16 units; a 4-byte sequence is two units (its surrogates); a lone
   surrogate is held; = and hash read the content, so a pair joined from its halves is the pair. Every expected value
   is Clojure 1.12.0's on the JVM: this file runs unchanged there (docs/binary-native.md §7, the oracle command)."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]))

(def hi (char 0xD83D))   ;; the high surrogate of U+1F600
(def lo (char 0xDE00))   ;; its low surrogate
(def grin (str hi lo))   ;; U+1F600, joined from its halves

(deftest b1-count-in-utf16-units
  (is (= 1 (count "a")))
  (is (= 1 (count "é")))
  (is (= 2 (count "😀")))
  (is (= 4 (count "a😀b")))
  (is (= 4 (count "𝄞ab")))
  (is (= 1 (count (str hi))))
  (is (= 2 (count (str hi "x")))))

(deftest b1-nth-and-charAt
  (is (= 55357 (int (nth "😀" 0))))
  (is (= 56832 (int (nth "😀" 1))))
  (is (= \b (nth "a😀b" 3)))
  (is (= 56832 (int (.charAt "a😀b" 2))))
  (is (= 55348 (int (.charAt "𝄞" 0))))
  (is (= :none (nth "😀" 2 :none)))
  (is (= :threw (try (nth "😀" 2) (catch Exception _ :threw)))))

(deftest b1-subs
  (is (= "😀" (subs "a😀b" 1 3)))
  (is (= "b" (subs "a😀b" 3)))
  (is (= 2 (count (subs "a😀b" 0 2))))
  (is (= 2 (count (subs "a😀b" 0 2)) (count (subs "a😀b" 2))))
  (is (= 55357 (int (last (subs "a😀b" 0 2)))))
  (is (= 56832 (int (first (subs "a😀b" 2)))))
  (is (= "a😀b" (str (subs "a😀b" 0 2) (subs "a😀b" 2))))
  (is (= :threw (try (subs "😀" 0 3) (catch Exception _ :threw)))))

(deftest b1-seq-and-reduce
  (is (= 3 (count (seq "a😀"))))
  (is (= [55357 56832] (map int "😀")))
  (is (= "x😀y" (apply str (seq "x😀y"))))
  (is (= 4 (reduce (fn [n _] (inc n)) 0 "a😀b")))
  (is (= [97 55357 56832] (reduce (fn [v c] (conj v (int c))) [] "a😀"))))

(deftest b1-index-of
  (is (= 3 (str/index-of "a😀b" "b")))
  (is (= 3 (str/last-index-of "😀a😀" "😀")))
  (is (= 1 (str/index-of "a😀b" "😀"))))

(deftest b1-compare
  (is (= 10178 (compare "￿" "😀")))
  (is (= -10178 (compare "😀" "￿")))
  (is (= -1 (compare (str hi) "😀")))
  (is (= (- 120 56832) (compare (str hi "x") "😀")))
  (is (= 0 (compare grin "😀")))
  (is (neg? (compare "a" "😀")))
  (is (= -111 (compare "z" "é"))))

(deftest b1-lone-surrogates-held
  (is (= 55357 (int (first (str hi)))))
  (is (= 55296 (int (first (str (char 0xD800))))))
  (is (= "😀" grin))
  (is (= 2 (count grin)))
  (is (= "a😀" (str "a" hi lo)))
  (is (= "😀😀" (apply str [hi lo hi lo])))
  (is (= "😀" (str (subs "😀" 0 1) (subs "😀" 1))))
  (is (not= (str hi) (str lo))))

(deftest b1-equality-and-hash-by-content
  (is (= (hash "😀") (hash grin)))
  (is (= (hash "a😀b") (hash (apply str (seq "a😀b")))))
  (is (= (hash "x😀") (hash (str "x" (subs "😀" 0 1) (subs "😀" 1)))))
  (is (= #{"😀"} #{grin}))
  (is (= {"😀" 1} {grin 1}))
  (let [a (apply str (repeat 3000 "abcd"))
        b (str (apply str (repeat 1500 "abcd")) (apply str (repeat 1500 "abcd")))]
    (is (= a b))
    (is (= (hash a) (hash b)))))

(deftest b1-long-text
  ;; past 10,216 bytes a leaf answers by its index word: ASCII by byte, else by its table of every 64th unit
  (let [s (apply str (repeat 3000 "abcd"))]
    (is (= 12000 (count s)))
    (is (= \d (nth s 11999)))
    (is (= "cd" (subs s 6002 6004))))
  (let [s (apply str (repeat 5000 "é😀"))]
    (is (= 15000 (count s)))
    (is (= 56832 (int (nth s 14999))))
    (is (= 55357 (int (nth s 64))))
    (is (= 56832 (int (nth s 128))))
    (is (= 233 (int (nth s 129))))
    (is (= "😀é" (subs s 1 4)))
    (is (= 56832 (int (first (subs s 6002 6004)))))
    (is (= 2 (count (subs s 6002 6004))))
    (is (= s (str (subs s 0 6001) (subs s 6001))))))
