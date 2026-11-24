;; vs-test-timeout: 300
(ns b1-text-u0001-test
  "B1's line between binary and text (docs/binary-native.md §7, the coordinator's rows of 2026-11-24): text is text
   whatever its characters — U+0001 at its head and characters past ASCII pass through str, clojure.string/join,
   apply str, print and println unchanged, as Clojure 1.12.0 answers (this file runs unchanged on the JVM). Bytes that
   are no text are a binary and never take str's text path (b1_binary_test.vs)."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as cs]))

(def u1 (str (char 1) "ab"))   ;; U+0001 then "ab"

(deftest b1-u0001-through-str
  (is (= 3 (count u1)))
  (is (= 1 (int (first u1))))
  (is (= 3 (count (str u1))))
  (is (= 4 (count (str u1 "c"))))
  (is (= 1 (int (first (str u1 "c")))))
  (is (= 5 (count (str "x" u1 "c"))))
  (is (= 7 (count (str "a" "b" u1 "c" "d"))))
  (is (= u1 (str u1)))
  (is (= (str u1 "c") (str (char 1) "abc"))))

(deftest b1-u0001-through-join-and-apply-str
  (is (= 4 (count (cs/join [u1 "c"]))))
  (is (= 5 (count (cs/join "," [u1 "c"]))))
  (is (= 6 (count (apply str [u1 "c" "d" "e"]))))
  (is (= 1 (int (first (cs/join [u1 "c"]))))))

(deftest b1-u0001-through-print
  (is (= 3 (count (with-out-str (print u1)))))
  (is (= 4 (count (with-out-str (println u1)))))
  (is (= 1 (int (first (with-out-str (print u1)))))))

;; the records.vs port's repro (the coordinator, 2026-11-24), as text: U+0001 first, a later U+0000 — read today as the
;; symbol carrier's "\x01ns\x00name", its 0x01 dropped and its NUL printed as `/`
(def x1 (str (char 1) "va" (char 200) (char 0) "z"))
(def y1 (str x1 "Q" (char 255)))

(deftest b1-u0001-then-nul-is-text
  (is (= 6 (count x1)))
  (is (= 8 (count y1)))
  (is (= [1 118 97 200 0 122 81 255] (mapv int y1)))
  (is (= x1 (subs y1 0 6)))
  (is (= 13 (count (cs/join "\n" [x1 x1]))))
  (is (= 13 (count (apply str [x1 "a" x1]))))
  (is (= 5 (count (str (char 1) "va-x"))))   ;; a "\u0001…" LITERAL walls the compile today (the reader reads a symbol)
  (is (= 5 (count (with-out-str (print (str (char 1) "va-x"))))))
  (is (= -96 (compare (str (char 1) "va") "a"))))

(deftest b1-non-ascii-through-str-join-print
  (is (= "é漢😀" (str "é" "漢" "😀")))
  (is (= [233 28450] (mapv int (str "é" "漢"))))
  (is (= "aé,b" (cs/join "," ["aé" "b"])))
  (is (= "é漢😀x" (apply str ["é" "漢" "😀" "x"])))
  (is (= "é漢" (with-out-str (print "é漢"))))
  (is (= 4 (count (with-out-str (println "é😀"))))))
