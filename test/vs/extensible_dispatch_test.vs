(ns vs-hot-path.extensible-dispatch-test
  "L20 C2 — the method tables are extensible: a type defined after the protocol, a protocol defined after its types,
   extend-type / extend-protocol / extend / a record's and a deftype's inline impls at any later form, String and nil,
   and a re-extension that the next call answers with the newest impl. The answers are Clojure's (precedence and the
   miss message unchanged): the tables hold exact types' impls only and every other call is the lookup's.

   JVM Clojure 1.12.0 (measured 2026-10-17 ET, this file as a .clj under `java -cp clojure-1.12.0.jar:spec.alpha-0.5.238
   .jar:core.specs.alpha-0.4.74.jar clojure.main`, the jar sha1-checked against Maven Central's .sha1): 6 tests, 23
   assertions, 0 failures. (On the JVM a deftype's INLINE impl outranks a later extend-type of the same type, so the type
   re-extended here is one extended externally.)

   MEASURED on the landed builder (main f1be9b6e8, 2026-10-17 ET): PASS 23/0 — the answers were already right, by the
   string-keyed lookup at 15 µs a call; this file holds the fast tables to them."
  (:require [clojure.test :refer [deftest is]]))

(defprotocol Speak (speak [x]) (speak2 [x a]))
(deftype Dog [name])
(extend-type Dog Speak (speak [x] (str "woof " (.-name x))) (speak2 [x a] [(.-name x) a]))
(def d (Dog. "rex"))
(def first-call (speak d))
(deftype Cat [lives])
(extend-type Cat Speak (speak [c] (str "meow " (.-lives c))) (speak2 [c a] [(.-lives c) a]))
(extend-protocol Speak
  String (speak [s] (str "string " s)) (speak2 [s a] [s a])
  nil (speak [_] "nil speaks") (speak2 [_ a] [:nil a]))
(def before-reextend (speak d))
(extend-type Dog Speak (speak [x] (str "WOOF " (.-name x))) (speak2 [x a] [:new a]))
(defprotocol Late (late [x]))
(extend-protocol Late Dog (late [x] :dog-late) Cat (late [x] :cat-late))
(deftype Cow [])
(extend Cow Speak {:speak (fn [_] "moo") :speak2 (fn [_ a] [:cow a])})
(defrecord Fish [n] Speak (speak [_] (str "blub " n)) (speak2 [_ a] [n a]))
(deftype Owl [hoots] Speak (speak [_] (str "hoo " hoots)) (speak2 [_ a] [hoots a]))

(deftest a-type-extended-before-and-after-others-answers-its-impl
  (is (= "woof rex" first-call))
  (is (= "woof rex" before-reextend))
  (is (= "meow 9" (speak (Cat. 9))))
  (is (= [9 :a] (speak2 (Cat. 9) :a))))

(deftest a-reextended-type-answers-its-newest-impl
  (is (= "WOOF rex" (speak d)))
  (is (= [:new 1] (speak2 d 1))))

(deftest built-in-kinds-extended-at-a-later-form
  (is (= "string hi" (speak "hi")))
  (is (= ["hi" 3] (speak2 "hi" 3)))
  (is (= "nil speaks" (speak nil)))
  (is (= [:nil 2] (speak2 nil 2))))

(deftest a-protocol-defined-after-its-types
  (is (= :dog-late (late d)))
  (is (= :cat-late (late (Cat. 1)))))

(deftest extend-the-function-a-record-and-inline-impls
  (is (= "moo" (speak (Cow.))))
  (is (= [:cow 5] (speak2 (Cow.) 5)))
  (is (= "blub 3" (speak (->Fish 3))))
  (is (= [3 :x] (speak2 (->Fish 3) :x)))
  (is (= "hoo 2" (speak (Owl. 2))))
  (is (= [2 :y] (speak2 (Owl. 2) :y))))

(deftest the-miss-and-satisfies-are-clojures
  (is (thrown-with-msg? IllegalArgumentException
        #"No implementation of method: :speak of protocol: #'vs-hot-path.extensible-dispatch-test/Speak found for class: java.lang.Long"
        (speak 42)))
  (is (satisfies? Speak d))
  (is (satisfies? Speak "s"))
  (is (not (satisfies? Speak 42)))
  (is (not (satisfies? Late "s"))))
