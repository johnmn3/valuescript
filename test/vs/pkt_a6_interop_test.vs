(ns pkt-a6-interop-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]))

;; UP1 packet A6 — the Java-interop runtime (vs/src/vs/interop.vs) under the contract
;; test/up1-conformance/A6-CONTRACT.md: a shim class registers its methods by Java name, instances are
;; {:vs-type "<fqcn>" …} maps, a Class is {:vs-type "java.lang.Class" :name "<fqcn>"}, a Throwable keeps its
;; message under :message. The class below is this test's own, registered the way a shim file does.

(i/register-class! "pkt.a6.Probe"
  {:super "java.lang.Object"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn ([] (i/new-object "pkt.a6.Probe" {:v 0})) ([v] (i/new-object "pkt.a6.Probe" {:v v})))
   :methods {"getV" (fn [this] (get this :v))
             "plus" (fn ([this a] (+ (get this :v) a)) ([this a b] (+ (get this :v) a b)))}})

(deftest construct-and-invoke
  (let [p (i/construct "pkt.a6.Probe" 41)]
    (is (= 41 (i/invoke p "getV")))
    (is (= 42 (i/invoke p "plus" 1)))
    (is (= 44 (i/invoke p "plus" 1 2)))
    (is (= 0 (i/invoke (i/construct "pkt.a6.Probe") "getV")))
    (testing "java.lang.Object's methods are every class's"
      (is (= (i/class-for "pkt.a6.Probe") (i/invoke p "getClass")))
      (is (= true (i/invoke p "equals" (i/construct "pkt.a6.Probe" 41)))))))

(deftest class-model
  (testing "a Class is a value: equal by name"
    (is (= (i/class-for "java.lang.String") (i/class-of "s")))
    (is (= "java.lang.Long" (i/class-name-of 1)))
    (is (= "java.lang.Double" (i/class-name-of 1.5)))
    (is (= "clojure.lang.Keyword" (i/class-name-of :k)))
    (is (= "clojure.lang.PersistentVector" (i/class-name-of [1])))
    (is (= "clojure.lang.ExceptionInfo" (i/class-name-of (ex-info "m" {}))))
    (is (nil? (i/class-of nil))))
  (testing "a deftype key <ns>/<T> reads as the class <ns>.<T>"
    (is (= "java.io.File" (i/type-key->class-name "java.io/File")))
    (is (= "java.io.File" (i/type-key->class-name "java.io.File"))))
  (testing "instance-of? walks the superclass chain and the interfaces"
    (is (= true (i/instance-of? (i/class-for "pkt.a6.Probe") (i/construct "pkt.a6.Probe"))))
    (is (= true (i/instance-of? "java.lang.Comparable" (i/construct "pkt.a6.Probe"))))
    (is (= true (i/instance-of? "java.lang.Object" "s")))
    (is (= true (i/instance-of? "java.lang.Number" 1)))
    (is (= false (i/instance-of? "java.lang.String" 1)))
    (is (= false (i/instance-of? "java.lang.Object" nil)))))

(deftest throwables
  (testing "a constructed Throwable is caught, and ex-message reads its message"
    (is (= ["boom" "java.lang.NumberFormatException" true true]
           (try (throw (i/construct "java.lang.NumberFormatException" "boom"))
                (catch :default e [(ex-message e) (i/class-name-of e)
                                   (i/instance-of? "java.lang.IllegalArgumentException" e)
                                   (i/instance-of? "java.lang.RuntimeException" e)])))))
  (testing "Throwable's constructors: () (message) (cause) (message cause)"
    (is (nil? (get (i/construct "java.lang.IllegalStateException") :message)))
    (let [c (i/construct "java.lang.ArithmeticException" "div")]
      (is (= "java.lang.ArithmeticException: div" (get (i/construct "java.lang.RuntimeException" c) :message)))
      (is (= c (get (i/construct "java.lang.RuntimeException" "wrapped" c) :cause)))))
  (testing "ex-info is a clojure.lang.ExceptionInfo, a RuntimeException"
    (is (= true (i/instance-of? "java.lang.RuntimeException" (ex-info "x" {})))))
  (testing "a nil receiver raises NullPointerException; a missing method IllegalArgumentException"
    (is (= "java.lang.NullPointerException"
           (try (i/invoke nil "getV") (catch :default e (i/class-name-of e)))))
    (is (= "java.lang.IllegalArgumentException"
           (try (i/invoke (i/construct "pkt.a6.Probe") "frob") (catch :default e (i/class-name-of e)))))))

(i/register-class! "pkt.a6.Two" {:super "java.lang.Object" :interfaces ["java.lang.Runnable"]
                                 :methods {"run" (fn [this] :ran)}})
(i/register-class! "pkt.a6.Two" {:interfaces ["java.lang.Comparable"] :methods {"toString" (fn [this] "two")}})

(deftest object-methods-of-any-value
  (testing "java.lang.Object's methods as the JDK answers them, for a value no class file registers them for (A6d)"
    ;; hashCode read from object-method itself: this file names java.lang.Object (its :super strings), so the launcher
    ;; loads java/lang/Object.vs, whose java.lang.Object hashCode answers first through invoke
    (is (= 99162322 ((i/object-method "hello" "hashCode" nil) "hello")))
    (is (= 96354 ((i/object-method "abc" "hashCode" nil) "abc")))
    (is (= 0 ((i/object-method "" "hashCode" nil) "")))
    (is (= [42 0 1 1231 1237] (mapv (fn [x] ((i/object-method x "hashCode" nil) x)) [42 -1 -2 true false])))
    (is (= "[1 2]" (i/invoke [1 2] "toString")))
    (is (= "{:a 1}" (i/invoke {:a 1} "toString")))
    (is (= ":k" (i/invoke :k "toString")))
    (is (= "java.lang.IllegalStateException: no" (i/invoke (i/construct "java.lang.IllegalStateException" "no") "toString")))
    (is (= "java.lang.IllegalStateException" (i/invoke (i/construct "java.lang.IllegalStateException") "toString")))
    (is (= "clojure.lang.ExceptionInfo: boom {:a 1}" (i/invoke (ex-info "boom" {:a 1}) "toString")))
    (is (= true (i/invoke [1] "equals" [1])))
    (is (= "java.lang.String" (get (i/invoke "s" "getClass") :name)))))

(deftest a-second-registration
  (testing "a second register-class! adds methods and interfaces beside the first's"
    (let [t (i/new-object "pkt.a6.Two" {})]
      (is (= :ran (i/invoke t "run")))
      (is (= "two" (i/invoke t "toString")))
      (is (= true (i/instance-of? "java.lang.Runnable" t)))
      (is (= true (i/instance-of? "java.lang.Comparable" t))))))

(deftest java-str-reads-toString
  (testing "java-str (str where the analyzer routes it): a typed map's registered toString, a Throwable's JDK form"
    (is (= "two!" (i/java-str (i/new-object "pkt.a6.Two" {}) "!")))
    (is (= "java.lang.ArithmeticException: div" (i/java-str (i/construct "java.lang.ArithmeticException" "div"))))
    (is (= "1a[1 2]" (i/java-str 1 "a" nil [1 2])))
    (is (= "" (i/java-str)))))
