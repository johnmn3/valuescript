(ns bit-ops-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; The bit operations of a user namespace are Clojure's (UP1 A2, the operator's 2026-10-04 ruling): over 64-bit longs,
;; a shift's count taken mod 64, a Double / ratio / non-number operand IllegalArgumentException ("bit operation not
;; supported for: class …"), nil NullPointerException — the same in every call shape: a direct call, a value, `apply`,
;; `reduce`, `partial`. `bit-and` `bit-or` `bit-xor` and `bit-and-not` take two or more operands, folded left; fewer is
;; the arity error. Each value below is Clojure's (MEASURED with babashka). The language's own namespaces keep
;; ClojureScript's 32-bit words (ToInt32), the semantics the emitter's inline ops have.

(defn- caught
  "what thunk throws, as a message (:returned when nothing is thrown)"
  [thunk]
  (try (do (thunk) :returned)
       (catch :default e (if (string? e) e (ex-message e)))))

(defn- shapes2
  "f over a and b through every call shape that is not an inline call"
  [f a b]
  [(apply f [a b]) (reduce f [a b]) ((partial f a) b) (f a b) (first (map f [a] [b]))])

(defn- shapes1 [f a] [(apply f [a]) (first (map f [a])) (f a)])

(deftest variadic-operands
  (is (= 4 (bit-and 12 6)))
  (is (= 4 (bit-and 12 6 7)))
  (is (= 0 (bit-and 12 6 7 3)))
  (is (= 7 (bit-or 1 2 4)))
  (is (= 7 (bit-xor 1 2 4)))
  (is (= 1 (bit-xor 5 6 2)))
  (is (= 255 (bit-or 1 2 4 8 16 32 64 128)))
  (is (= 8 (bit-and-not 12 6)))
  (is (= 8 (bit-and-not 12 6 3)))
  (is (= 1 (bit-and-not 255 2 4 8 16 32 64 128))))

(deftest variadic-through-values
  (is (= 7 (apply bit-or [1 2 4])))
  (is (= 15 (apply bit-or [1 2 4 8])))
  (is (= 0 (apply bit-and [12 6 7 3])))
  (is (= 1 (apply bit-xor 5 [6 2])))
  (is (= 8 (apply bit-and-not [12 6 3 16])))
  (is (= 8 (reduce bit-and [15 9 12])))
  (is (= 0 (reduce bit-xor 0 [1 2 3])))
  (is (= 4 (let [f bit-and] (f 12 6 7))))
  (is (= 7 ((partial bit-or 1) 2 4))))

(deftest fewer-than-two-operands-is-the-arity-error
  (is (str/starts-with? (caught (fn [] (bit-and 5))) "Wrong number of args (1) passed to"))
  (is (str/starts-with? (caught (fn [] (bit-or 5))) "Wrong number of args (1) passed to"))
  (is (str/starts-with? (caught (fn [] (bit-xor 5))) "Wrong number of args (1) passed to"))
  (is (str/starts-with? (caught (fn [] (bit-and-not 5))) "Wrong number of args (1) passed to"))
  (is (str/starts-with? (caught (fn [] (apply bit-or [5]))) "Wrong number of args (1) passed to"))
  (is (str/starts-with? (caught (fn [] (apply bit-and []))) "Wrong number of args (0) passed to")))

(deftest every-call-shape-answers-the-same
  (testing "an operand past i32 is a long"
    (is (= 2147483649 (bit-or 0x80000000 1)))
    (is (= [2147483649 2147483649 2147483649 2147483649 2147483649] (shapes2 bit-or 0x80000000 1)))
    (is (= 4294967295 (bit-and 4294967295 4294967295)))
    (is (= [4294967295 4294967295 4294967295 4294967295 4294967295] (shapes2 bit-and 4294967295 4294967295)))
    (is (= 4294967299 (bit-xor 4294967296 3)))
    (is (= [4294967299 4294967299 4294967299 4294967299 4294967299] (shapes2 bit-xor 4294967296 3)))
    (is (= 4294967294 (bit-and-not 4294967295 1)))
    (is (= [4294967294 4294967294 4294967294 4294967294 4294967294] (shapes2 bit-and-not 4294967295 1))))
  (testing "a shift over 64 bits, its count mod 64"
    (is (= 1099511627776 (bit-shift-left 1 40)))
    (is (= [1099511627776 1099511627776 1099511627776 1099511627776 1099511627776] (shapes2 bit-shift-left 1 40)))
    (is (= 2147483648 (bit-shift-left 1 31)))
    (is (= [2147483648 2147483648 2147483648 2147483648 2147483648] (shapes2 bit-shift-left 1 31)))
    (is (= 2147483648 (bit-shift-right 4294967296 1)))
    (is (= [2147483648 2147483648 2147483648 2147483648 2147483648] (shapes2 bit-shift-right 4294967296 1)))
    (is (= 17179869183 (unsigned-bit-shift-right -1 30)))
    (is (= [17179869183 17179869183 17179869183 17179869183 17179869183] (shapes2 unsigned-bit-shift-right -1 30)))
    (is (= 4294967295 (unsigned-bit-shift-right -1 32)))
    (is (= [4294967295 4294967295 4294967295 4294967295 4294967295] (shapes2 unsigned-bit-shift-right -1 32))))
  (testing "the one-operand and bit-index ops"
    (is (= -4294967296 (bit-not 0xFFFFFFFF)))
    (is (= [-4294967296 -4294967296 -4294967296] (shapes1 bit-not 0xFFFFFFFF)))
    (is (= -6 (bit-not 5)))
    (is (= [2147483648 2147483648 2147483648 2147483648 2147483648] (shapes2 bit-set 0 31)))
    (is (= [true true true true true] (shapes2 bit-test 1099511627776 40)))
    (is (= [4294967296 4294967296 4294967296 4294967296 4294967296] (shapes2 bit-flip 0 32)))))

(deftest a-double-operand-throws
  (is (= "bit operation not supported for: class java.lang.Double" (caught (fn [] (bit-and 1.5 1)))))
  (is (= "bit operation not supported for: class java.lang.Double" (caught (fn [] (apply bit-and [1.5 1]))))))

(deftest a-non-number-operand-throws-through-a-row
  (is (str/starts-with? (caught (fn [] (apply bit-xor [1 :a]))) "bit operation not supported for"))
  (is (str/starts-with? (caught (fn [] (apply bit-and [7 3 :a]))) "bit operation not supported for"))
  (is (str/starts-with? (caught (fn [] (bit-not :a))) "bit operation not supported for"))
  ;; nil is Clojure's NullPointerException (UP1 A3; the IllegalArgumentException message before)
  (is (= "java.lang.NullPointerException" (:vs-type (try (bit-set nil 1) (catch :default e e))))))
