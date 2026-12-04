(ns fin-u2-libs-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [clojure.template :as t]
            [clojure.repl :as repl]
            [clojure.pprint :as pp]
            [clojure.set]
            [clojure.walk]))

;; UP1 finish, unit 2 — clojure.template, clojure.repl and clojure.pprint carried by the core (core.vs "UP1 FINISH,
;; unit 2"; analyzer_scope.vs carried-publics; macros.vs carried-macro?; analyzer.vs carried-macro-qname). Every
;; expectation is JVM Clojure 1.12.0's, read on the work's box. Before (MEASURED on the UP1 final collation's builder,
;; 570ba338): each require raised FileNotFoundException "Could not locate clojure/<ns>__init.class …", and a qualified
;; macro head was analyzed as a call.

(deftest do-template-substitutes
  (is (= [3 7] [(t/do-template [x y] (+ x y) 1 2) (t/do-template [x y] (+ x y) 3 4)]))
  (is (= '(a b) (t/do-template [x] (quote x) (a b))))
  (is (= '(+ 1 2) (t/apply-template '[x y] '(+ x y) '(1 2)))))

(deftest doc-prints-name-arglists-and-docstring
  (let [s (with-out-str (src/repl/doc map))]
    (is (str/includes? s "clojure.core/map"))
    (is (str/includes? s "[f coll]"))
    (is (str/includes? s "lazy sequence")))
  (is (str/includes? (with-out-str (src/repl/doc when)) "Macro"))
  (is (str/includes? (with-out-str (src/repl/doc if)) "Special Form"))
  (is (= "-------------------------\nclojure.core/when\n([test & body])\nMacro\n  Evaluates test. If logical true, evaluates body in an implicit do.\n"
         (with-out-str (src/repl/doc when)))))

(deftest core-vars-carry-their-metadata
  (is (= "([test & body])" (pr-str (:arglists (meta #'when)))))
  (is (= [true true true true] (mapv (fn [v] (string? (:doc (meta v)))) [#'map #'when #'mapv #'defn])))
  (is (= [true true true true] (mapv (fn [v] (some? (:arglists (meta v)))) [#'map #'reduce #'conj #'+])))
  (is (= [true true] (mapv (fn [v] (string? (:doc (meta v)))) [#'clojure.string/join #'clojure.walk/postwalk]))))

(deftest apropos-dir-and-demunge
  (is (true? (boolean (some #{'clojure.walk/postwalk} (src/repl/apropos "postwalk")))))
  (is (true? (boolean (some #{'union} (src/repl/dir-fn 'clojure.set)))))
  (is (= "a-b?" (src/repl/demunge "a_b_QMARK_")))
  (is (= "difference\nindex\nintersection\njoin\nmap-invert\nproject\nrename\nrename-keys\nselect\nsubset?\nsuperset?\nunion\n"
         (with-out-str (src/repl/dir clojure.set)))))

(deftest pprint-honors-the-print-vars
  (is (= "[1 2 3]\n" (with-out-str (pp/pprint [1 2 3]))))
  (is (= "[1 2 ...]\n" (binding [*print-length* 2] (with-out-str (pp/pprint [1 2 3 4 5])))))
  (is (= "(0 1 2 ...)\n" (binding [*print-length* 3] (with-out-str (pp/pprint (range 10))))))
  (is (= "{:a 1, :b 2, ...}\n" (binding [*print-length* 2] (with-out-str (pp/pprint (sorted-map :a 1 :b 2 :c 3))))))
  (is (= "[1 [2 #]]\n" (binding [*print-level* 2] (with-out-str (pp/pprint [1 [2 [3 [4]]]])))))
  (is (= "(:x :x ...)\n" (binding [*print-length* 2] (with-out-str (pp/pprint (repeat :x))))))
  (is (= "#:a{:b 1, :c 2}\n" (binding [*print-namespace-maps* true] (with-out-str (pp/pprint (sorted-map :a/b 1 :a/c 2)))))))

(deftest pprint-breaks-lines-at-the-margin
  (is (= "(defn\n foo\n ([a b c] [c b a])\n ([a b] (foo a b \"OK\"))\n ([a] (foo a 42 \"OK\")))"
         (with-out-str (pp/write '(defn foo ([a b c] [c b a]) ([a b] (foo a b "OK")) ([a] (foo a 42 "OK")))))))
  (is (= "[[1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18]\n [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18]\n [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18]]\n"
         (with-out-str (pp/pprint [[1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18] [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18] [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18]]))))
  (is (= "{:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25]}\n"
         (with-out-str (pp/pprint {:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25]}))))
  (is (= "[:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n 1]\n"
         (with-out-str (pp/pprint [:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 1]))))
  (is (= "{#}\n" (binding [*print-level* 1] (with-out-str (pp/pprint {:a {:b 1}})))))
  (is (= "[1 2]" (pp/write [1 2] :stream nil)))
  (is (= 42 (pp/with-pprint-dispatch pp/code-dispatch 42))))

(deftest cl-format-directives
  (is (= "3.14" (pp/cl-format nil "~,2f" 3.14159)))
  (is (= "42 hi \"hi\"" (pp/cl-format nil "~d ~a ~s" 42 "hi" "hi")))
  (is (= "1, 2, 3" (pp/cl-format nil "~{~a~^, ~}" [1 2 3])))
  (is (= "two" (pp/cl-format nil "~[zero~;one~;two~]" 2)))
  (is (= "ab   |" (pp/cl-format nil "~5a|" "ab")))
  (is (= ["   ab|" "3.14159" "3.0" "100000000000000000000.0" "   3.142|"]
         [(pp/cl-format nil "~5@a|" "ab") (pp/cl-format nil "~f" 3.14159) (pp/cl-format nil "~f" 3) (pp/cl-format nil "~f" 1e20) (pp/cl-format nil "~8,3f|" 3.14159)]))
  (is (= ["1,234,567" "+5" "00042" "ff 10 101" "ff" "\\a"]
         [(pp/cl-format nil "~:d" 1234567) (pp/cl-format nil "~@d" 5) (pp/cl-format nil "~5,'0d" 42) (pp/cl-format nil "~x ~o ~b" 255 8 5)
          (pp/cl-format nil "~16r" 255) (pp/cl-format nil "~@c" \a)]))
  (is (= ["\na\nb\n" "1~" "no" "x=5" "1=2 3=4 " "1 2 3"]
         [(pp/cl-format nil "~%a~&b~%") (pp/cl-format nil "~a~~" 1) (pp/cl-format nil "~:[no~;yes~]" false) (pp/cl-format nil "~@[x=~a~]" 5)
          (pp/cl-format nil "~:{~a=~a ~}" [[1 2] [3 4]]) (pp/cl-format nil "~@{~a~^ ~}" 1 2 3)]))
  (is (= ["hello world" "Hello World" "Hello world" "HELLO" "2 items" "1 item" "2 flies"]
         [(pp/cl-format nil "~(HELLO World~)") (pp/cl-format nil "~:(hello world~)") (pp/cl-format nil "~@(hello world~)") (pp/cl-format nil "~:@(hello~)")
          (pp/cl-format nil "~d item~:p" 2) (pp/cl-format nil "~d item~:p" 1) (pp/cl-format nil "~d fl~:@p" 2)]))
  (is (= ["1  3" "1  1" "          |" "3.14" "nil" "  5|" "c" "1-2 3" "\"s\"" "2" "" "12"]
         [(pp/cl-format nil "~a ~* ~a" 1 2 3) (pp/cl-format nil "~a ~:* ~a" 1) (pp/cl-format nil "~10t|") (pp/cl-format nil "~$" 3.14159)
          (pp/cl-format nil "~a" nil) (pp/cl-format nil "~3d|" 5) (pp/cl-format nil "~[a~;b~:;c~]" 9) (pp/cl-format nil "~? ~a" "~a-~a" [1 2] 3)
          (pp/cl-format nil "~w" "s") (pp/cl-format nil "~@[~a~]~a" nil 2) (pp/cl-format nil "~{~a~}" []) (pp/cl-format nil "~:{~a~}" [[1] [2]])])))

(deftest print-table-columns
  (is (= "\n| :a | :b |\n|----+----|\n|  1 |  2 |\n| 10 | 20 |\n"
         (with-out-str (pp/print-table [{:a 1 :b 2} {:a 10 :b 20}])))))
