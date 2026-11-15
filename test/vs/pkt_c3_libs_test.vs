(ns pkt-c3-libs-test
  "UP1 C3 — the namespaces the core carries (core.vs family LIBS: `prog--clojure-<ns>--<name>` members, linked by a
   qualified call — boot.vs st_resolve step 0b): clojure.string's missing members and Unicode case/whitespace in a user
   namespace (analyzer.vs text-full-name routes), clojure.set, clojure.walk, clojure.edn. Clojure's documented behavior
   is the authority for every expected value."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [clojure.set :as set]
            [clojure.walk :as walk]
            [clojure.edn :as edn]))

(defn msg-of
  "the message of what (f) raises, :no-throw when it raises nothing"
  [f]
  (try (f) :no-throw (catch Exception e (ex-message e))))

(deftest string-missing-members
  (testing "trim-newline drops trailing \\n and \\r only"
    (is (= ["x" "x" "ab" "" "a\nb"]
           (mapv str/trim-newline ["x\n" "x\r\n" "ab" "\n\n" "a\nb\n"]))))
  (testing "capitalize: first char upper, the rest lower; str of a non-string"
    (is (= ["Abc" "Hello world" "1" ""] [(str/capitalize "abc") (str/capitalize "hELLO wORLD") (str/capitalize 1)
                                         (str/capitalize "")]))
    (is (= "Русский" (str/capitalize "русский"))))
  (testing "split with a limit, and trailing empty strings dropped without one"
    (is (= ["a" "b,c"] (str/split "a,b,c" #"," 2)))
    (is (= ["a" "b" "c" "" ""] (str/split "a,b,c,," #"," -1)))
    (is (= ["a" "b" "c"] (str/split "a,b,c,," #",")))
    (is (= ["a" "b" "c"] (str/split "abc" #""))))
  (testing "join of one collection, reverse, triml, trimr, re-quote-replacement"
    (is (= "1:ks" (str/join [1 nil :k "s"])))
    (is (= "olléh" (str/reverse "héllo")))
    (is (= ["x  " "  x"] [(str/triml "  x  ") (str/trimr "  x  ")]))
    (is (= "\\$1\\\\" (str/re-quote-replacement "$1\\"))))
  (testing "last-index-of from an index"
    (is (= [4 1 nil 4 nil] [(str/last-index-of "banana" "na" 4) (str/last-index-of "aaa" "a" 1)
                            (str/last-index-of "banana" "na" 1) (str/last-index-of "banana" "na" 99)
                            (str/last-index-of "banana" "b" -1)]))))

(deftest string-unicode-in-a-user-namespace
  (is (= "ÀÉÎÕÜ" (str/upper-case "àéîõü")))
  (is (= "àéîõü" (str/lower-case "ÀÉÎÕÜ")))
  (is (= "STRASSE" (str/upper-case "straße")))
  (is (= ":ASDF/X" (str/upper-case :asdf/x)))
  (testing "trim and blank? read Unicode whitespace as Character/isWhitespace does (no-break space is not)"
    (is (= "a" (str/trim (str (char 0x3000) "a" (char 0x3000)))))
    (is (= [true false true] [(str/blank? (str (char 0x3000))) (str/blank? (str (char 0xa0))) (str/blank? nil)])))
  (testing "starts-with? / ends-with? / includes? read s through .toString"
    (is (= [true true true] [(str/starts-with? :ab ":a") (str/ends-with? 'ab "b") (str/includes? "hello" "ell")])))
  (testing "replace with an empty match inserts between chars"
    (is (= "-a-b-" (str/replace "ab" "" "-")))))

(defn kind-of
  "what (f) answers: its value, or the raise's kind"
  [f]
  (try (f)
       (catch ClassCastException _ :cce)
       (catch NullPointerException _ :npe)))

(deftest string-argument-kinds
  (testing "a fn whose body calls .toString on s takes any object (Clojure 1.12's clojure.string)"
    (is (= ["5" "abc" ":ABC" "A" "1"] [(str/lower-case 5) (str/lower-case 'aBc) (str/upper-case :abc)
                                       (str/upper-case \a) (str/capitalize 1)])))
  (testing "one whose body reads .length / .charAt off the ^CharSequence s takes a string only"
    (is (= [:cce :cce :cce :cce :cce :cce :cce]
           [(kind-of #(str/trim 5)) (kind-of #(str/trim :k)) (kind-of #(str/triml 'k)) (kind-of #(str/trimr \a))
            (kind-of #(str/trim-newline 5)) (kind-of #(str/blank? 1)) (kind-of #(str/reverse :k))])))
  (testing "nil is a NullPointerException, but blank? of nil is true"
    (is (= [:npe :npe :npe true] [(kind-of #(str/trim nil)) (kind-of #(str/upper-case nil))
                                  (kind-of #(str/reverse nil)) (str/blank? nil)])))
  (testing "starts-with? / ends-with?'s substr is a String, includes?'s a CharSequence, last-index-of's a String or char"
    (is (= [:cce :cce :cce 2] [(kind-of #(str/starts-with? "abc" :a)) (kind-of #(str/ends-with? "abc" 'c))
                               (kind-of #(str/includes? "abc" 1)) (str/last-index-of "abca" \c 3)])))
  (testing "clojure.edn reads a String"
    (is (= :cce (kind-of #(edn/read-string :a)))))
  (testing "the ClassCastException names both classes, as the JVM's does"
    (is (= (str "class java.lang.Long cannot be cast to class java.lang.CharSequence (java.lang.Long and "
                "java.lang.CharSequence are in module java.base of loader 'bootstrap')")
           (msg-of #(str/trim 5))))))

(deftest clojure-set
  (is (= #{} (set/union)))
  (is (= #{1 2 3 4} (set/union #{1 2} #{3 4})))
  (is (= #{1 2} (set/union #{1 2} nil)))
  (is (= #{1 2 3 4} (set/union #{1} #{2} #{3} #{4})))
  (is (= #{2} (set/intersection #{1 2} #{2 3})))
  (is (= #{3} (set/intersection #{1 2 3} #{2 3 4} #{3 4 5})))
  (is (= #{1} (set/difference #{1 2} #{2 3})))
  (is (= #{3 4} (set/difference #{1 2 3 4} #{1} #{2})))
  (is (= [true false true] [(set/subset? #{1} #{1 2}) (set/subset? #{1 3} #{1 2}) (set/superset? #{1 2} #{1})]))
  (is (= #{2 4} (set/select even? #{1 2 3 4})))
  (testing "the relational functions"
    (is (= #{{:a 1 :b 2 :c 3}} (set/join #{{:a 1 :b 2}} #{{:b 2 :c 3}})))
    (is (= #{{:a 1 :b 1 :c 2}} (set/join #{{:a 1}} #{{:b 1 :c 2}} {:a :b})))
    (is (= {1 :a} (set/map-invert {:a 1})))
    (is (= {:b 2 :x 1} (set/rename-keys {:a 1 :b 2} {:a :x})))
    (is (= {:gone 2 :b 1} (set/rename-keys {:a 1 :b 2} {:b :gone :a :b})))
    (is (= {{:a 1} #{{:a 1 :b 2} {:a 1 :b 3}}} (set/index #{{:a 1 :b 2} {:a 1 :b 3}} [:a])))
    (is (= #{{:a 1} {:a 3}} (set/project #{{:a 1 :b 2} {:a 3 :b 4}} [:a])))
    (is (= #{{:z 1 :b 2}} (set/rename #{{:a 1 :b 2}} {:a :z})))))

(deftest clojure-walk
  (is (= {:a 2} (walk/postwalk (fn [x] (if (number? x) (inc x) x)) {:a 1})))
  (is (= '(+ 2 2) (walk/postwalk-replace {'x 2} '(+ x x))))
  (is (= '(* 3 3) (walk/prewalk-replace {'y 3} '(* y y))))
  (is (= [1 [2 1]] (walk/postwalk-replace {:a 1 :b 2} '(:a [:b :a]))))
  (is (= {:a 1 :b {:c 2}} (walk/keywordize-keys {"a" 1 "b" {"c" 2}})))
  (is (= {"a" 1} (walk/stringify-keys {:a 1})))
  (is (list? (walk/postwalk identity '(1 (2)))))
  (is (= [[3 2] 1] (walk/prewalk (fn [x] (if (vector? x) (vec (reverse x)) x)) [1 [2 3]])))
  (testing "walk rebuilds the form's own kind"
    (is (= [#{2 3} {:a 2}] [(walk/walk inc identity #{1 2}) (walk/walk (fn [[k v]] [k (inc v)]) identity {:a 1})]))))

(deftest clojure-edn
  (is (= {:db {:port 5432} :xs [1 '(2 3) #{4}]} (edn/read-string "{:db {:port 5432} :xs [1 (2 3) #{4}]}")))
  (is (= [:a :a/b 'sym 'ns/sym nil true false] (edn/read-string "[:a :a/b sym ns/sym nil true false]")))
  (is (= [42 -7 5 1.5 1000.0 31 15 5] (edn/read-string "[42 -7 +5 1.5 1e3 0x1F 017 2r101]")))
  (is (= [12345678901234567890N 3/4 -3.14M] (edn/read-string "[12345678901234567890N 3/4 -3.14M]")))
  (is (= "a\tbAA" (edn/read-string "\"a\\tb\\u0041\\101\"")))
  (is (= [\a \newline \A \A \space] (edn/read-string "[\\a \\newline \\u0041 \\o101 \\space]")))
  (is (= [nil nil] [(edn/read-string nil) (edn/read-string "")]))
  (testing "options: :eof, :readers, :default"
    (is (= :end (edn/read-string {:eof :end} "")))
    (is (= [:custom 5] (edn/read-string {:readers {'custom (fn [v] [:custom v])}} "#custom 5")))
    (is (= [6 8] (edn/read-string {:readers {'w (fn [v] (* 2 v))}} "[#w 3 #w 4]")))
    (is (= [:dflt 7] (edn/read-string {:default (fn [t v] [:dflt v])} "#unknown 7")))
    (is (= [:I "x"] (edn/read-string {:readers {'inst (fn [v] [:I v])}} "#inst \"x\""))))
  (testing "metadata reads onto the value"
    (is (= {:ref true} (meta (edn/read-string "^:ref [:greeting]")))))
  (testing "what EDN refuses, with the reader's messages"
    (is (= "No reader function for tag foobar" (msg-of #(edn/read-string "#foobar 1"))))
    (is (= "Map literal must contain an even number of forms" (msg-of #(edn/read-string "{:a}"))))
    (is (= "EOF while reading" (msg-of #(edn/read-string "[1 2"))))
    (is (= "Unmatched delimiter: )" (msg-of #(edn/read-string ")"))))
    (is (= "Invalid number: 08" (msg-of #(edn/read-string "08"))))
    (is (= "Invalid leading character: `" (msg-of #(edn/read-string "`foo"))))
    (is (= "Duplicate key: :a" (msg-of #(edn/read-string "#{:a :a}"))))
    (is (= :nfe (try (edn/read-string "1a") (catch NumberFormatException _ :nfe))))
    (is (= :ae (try (edn/read-string "1/0") (catch ArithmeticException _ :ae))))))
