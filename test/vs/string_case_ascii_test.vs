(ns string-case-ascii-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))
;; clojure.string/upper-case and lower-case: an ASCII text is the runtime's byte row (core.vs prog-h-cs-case), any other
;; text a walk over its characters. Every expected value is Java 21's (String.toUpperCase / toLowerCase, Locale/ROOT).
;; MEASURED before (2026-12-28, pair 7b174cfe60108016): a text with an emoji threw ClassCastException "not a character"
;; from upper-case, lower-case, capitalize, trim and trimr, and reverse answered broken bytes.

(def one (str (char 1)))

(deftest ascii
  (is (= ["" ""] [(str/upper-case "") (str/lower-case "")]))
  (is (= "ABCXYZ09 _@[`{\n\u0000\u007f" (str/upper-case "abcXYZ09 _@[`{\n\u0000\u007f")))
  (is (= "abcxyz09 _@[`{\n\u0000\u007f" (str/lower-case "ABCxyz09 _@[`{\n\u0000\u007f")))
  (is (= ":ASDF/X" (str/upper-case :asdf/x)))
  (is (= ["A" "a" "5" "foo"] [(str/upper-case \a) (str/lower-case \A) (str/lower-case 5) (str/lower-case 'Foo)]))
  (testing "a text past the largest small block, and pieces of one"
    (let [s (apply str (repeat 20000 "aB"))]
      (is (= (apply str (repeat 20000 "AB")) (str/upper-case s)))
      (is (= (apply str (repeat 20000 "ab")) (str/lower-case s)))
      (is (= "BAB" (str/upper-case (subs s 30001 30004))))))
  (testing "the argument is not changed"
    (let [s (str "ab" "Cd")] (str/upper-case s) (str/lower-case s) (is (= "abCd" s)))))

(deftest not-ascii
  (is (= ["SS" "ASSB" "ÉÉ" "ŸŸ" "ЖЖ" "ΣΣ"] (mapv str/upper-case ["ß" "aßb" "éÉ" "Ÿÿ" "жЖ" "Σσ"])))
  (is (= ["ß" "aßb" "éé" "ÿÿ" "жж"] (mapv str/lower-case ["ß" "aßB" "éÉ" "Ÿÿ" "жЖ"])))
  (testing "one non-ASCII character at the end of a long ASCII text"
    (let [s (apply str (repeat 6000 "aB"))]
      (is (= (str (str/upper-case s) "SS") (str/upper-case (str s "ß"))))
      (is (= (str (str/lower-case s) "é") (str/lower-case (str s "É"))))))
  (testing "a text led by U+0001 stays text"
    (is (= (str one "ABC") (str/upper-case (str one "abc"))))
    (is (= (str one "abc") (str/lower-case (str one "ABC"))))
    (is (string? (str/upper-case (str one "abc"))))
    (is (= (str "A" one "B") (str/upper-case (str "a" one "b"))))))

(deftest past-the-bmp
  (is (= ["😀ABC" "A😀SS" "X😀Y😀Z" "😀"] (mapv str/upper-case ["😀abc" "a😀ß" "x😀y😀z" "😀"])))
  (is (= ["abc😀" "é😀"] (mapv str/lower-case ["ABC😀" "É😀"])))
  (is (= ["Ab😀c" "😀ab"] (mapv str/capitalize ["aB😀C" "😀aB"])))
  (is (= ["😀" "😀a" "a😀" "😀"] [(str/trim " 😀 ") (str/triml " 😀a") (str/trimr "a😀 ") (str/trimr "😀")]))
  (is (= "b😀a" (str/reverse "a😀b")))
  (is (= "-a-😀-" (str/replace "a😀" "" "-")))
  (testing "a lone surrogate is a character of its own"
    (let [hi (str (char 0xD83D))]
      (is (= (str "A" hi "B") (str/upper-case (str "a" hi "b")))))))

(deftest from-many-threads
  (let [in (mapv (fn [i] (str "row-" i (if (zero? (rem i 3)) "-ß😀" ""))) (range 400))
        want (mapv (fn [i] (str "ROW-" i (if (zero? (rem i 3)) "-SS😀" ""))) (range 400))]
    (is (= want (vec (pmap str/upper-case in))))))
