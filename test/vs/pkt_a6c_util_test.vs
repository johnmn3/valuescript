(ns pkt-a6c-util-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.UUID]
            [java.util.Properties]
            [java.util.Hashtable]
            [java.util.Enumeration]))

;; UP1 A6c — java.util.UUID, Properties, Hashtable, Enumeration and Map$Entry's comparators under A6-CONTRACT.md.
;; Expected values are the JDK's (UUID's hashCode / compareTo / fromString masking worked by hand from the bits).

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c))
  ([o m a b c d] (i/invoke o m a b c d)))

(deftest uuids
  (let [u (java.util.UUID/fromString "123e4567-E89B-12d3-a456-426614174000")]
    (is (= ["123e4567-e89b-12d3-a456-426614174000" 1 2 1256478162]
           [(inv u "toString") (inv u "version") (inv u "variant") (inv u "hashCode")]))
    (is (= u (java.util.UUID/fromString "123e4567-e89b-12d3-a456-426614174000"))))
  (testing "fromString masks each field to its width, and refuses as the JDK does"
    (is (= "00000001-0001-0001-0001-000000000001" (inv (java.util.UUID/fromString "1-1-1-1-1") "toString")))
    (is (= "Invalid UUID string: 1-1-1-1" (try (java.util.UUID/fromString "1-1-1-1") (catch :default e (ex-message e)))))
    (is (= "UUID string too large" (try (java.util.UUID/fromString "0000000000000000000000000000000000000") (catch :default e (ex-message e)))))
    (is (= ["java.lang.NumberFormatException" "Error at index 1 in: \"1x\""]
           (try (java.util.UUID/fromString "1-1x-1-1-1") (catch :default e [(i/class-name-of e) (ex-message e)]))))
    (is (= "For input string: \"\" under radix 16" (try (java.util.UUID/fromString "1--1-1-1") (catch :default e (ex-message e))))))
  (testing "compareTo is signed, most significant long first; new UUID(msb, lsb)"
    (let [a (java.util.UUID/fromString "00000000-0000-0000-0000-000000000001")
          b (java.util.UUID/fromString "ffffffff-0000-0000-0000-000000000000")]
      (is (= [1 -1 0] [(inv a "compareTo" b) (inv b "compareTo" a) (inv a "compareTo" a)])))
    (is (= "00000000-0000-0001-0000-000000000002" (inv (i/construct "java.util.UUID" 1 2) "toString")))
    (is (= "ffffffff-ffff-ffff-ffff-fffffffffffe" (inv (i/construct "java.util.UUID" -1 -2) "toString"))))
  (testing "randomUUID: version 4, the IETF variant, distinct"
    (let [r (java.util.UUID/randomUUID)]
      (is (= [4 2 36 true false]
             [(inv r "version") (inv r "variant") (count (inv r "toString"))
              (= r (java.util.UUID/fromString (inv r "toString"))) (= r (java.util.UUID/randomUUID))])))))

(deftest properties
  (let [p (i/construct "java.util.Properties")]
    (inv p "load" "# comment\n! also\na=1\nb : two words \nc=x\\\n   y\nd\\u0041=4\n\nkey\\ with\\ space=v\\tx\n")
    (is (= ["1" "two words " "xy" "4" "v\tx" "dflt" ["a" "b" "c" "dA" "key with space"]]
           [(inv p "getProperty" "a") (inv p "getProperty" "b") (inv p "getProperty" "c") (inv p "getProperty" "dA")
            (inv p "getProperty" "key with space") (inv p "getProperty" "zz" "dflt") (inv p "stringPropertyNames")]))
    (let [q (i/construct "java.util.Properties" p)]
      (inv q "setProperty" "a" "override")
      (is (= ["override" "two words " 1] [(inv q "getProperty" "a") (inv q "getProperty" "b") (inv q "size")])))
    (let [w (atom "")]
      (i/register-class! "pkt.a6c.Writer" {:super "java.lang.Object" :methods {"write" (fn [this s] (swap! w str s) nil)}})
      (inv (doto (i/construct "java.util.Properties") (inv "setProperty" "k k" " v=1")) "store" (i/new-object "pkt.a6c.Writer" {}) "hdr")
      (is (= "#hdr\nk\\ k=\\ v\\=1\n" @w)))))

(deftest hashtables
  (let [h (i/construct "java.util.Hashtable")]
    (inv h "put" "x" 1)
    (is (= ["java.lang.NullPointerException" "java.lang.NullPointerException"]
           [(try (inv h "put" nil 1) (catch :default e (i/class-name-of e)))
            (try (inv h "put" "y" nil) (catch :default e (i/class-name-of e)))]))
    (let [e (inv h "keys")]
      (is (= [true "x" false "java.util.NoSuchElementException"]
             (vector (inv e "hasMoreElements") (inv e "nextElement") (inv e "hasMoreElements")
                     (try (inv e "nextElement") (catch :default x (i/class-name-of x)))))))))
