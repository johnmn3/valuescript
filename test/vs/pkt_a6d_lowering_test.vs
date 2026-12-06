(ns pkt.a6d.Calc
  "a static-member namespace for the lowering test below: a class's statics are its namespace's vars")
(defn twice [x] (* 2 x))
(def ZERO 0)

(ns java.lang.ThreadDeath
  "a java.lang class with a static of this test's own, so a default import's C/m is observable (no shim file)" {:vs/lang true})
(def probe 42)

(ns pkt-a6d-lowering-test
  (:require [clojure.test :refer [deftest is testing]])
  (:import [pkt.a6d Calc Box]
           (pkt.a6d Log)))

;; UP1 packet A6d — the compiler's Java lowering (vs/src/vs/analyzer.vs, "JAVA INTEROP — the lowering";
;; test/up1-conformance/A6-CONTRACT.md §5). No `:require` of vs.interop: the launcher's auto-load compiles it in front
;; of this file (vs/scripts/vs-wasm-leg, THE JAVA PRELUDE). The classes are this test's own, registered the way a shim
;; file registers its class.

(import '[pkt.a6d Cell])

(vs.interop/register-class! "pkt.a6d.Box"
  {:super "java.lang.Object"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn ([] (vs.interop/new-object "pkt.a6d.Box" {:v []}))
             ([a] (vs.interop/new-object "pkt.a6d.Box" {:v [a]}))
             ([a b] (vs.interop/new-object "pkt.a6d.Box" {:v [a b]})))
   :methods {"isEmpty" (fn [this] (empty? (get this :v)))
             "size"    (fn [this] (count (get this :v)))
             "get"     (fn [this i] (nth (get this :v) i))
             "plus"    (fn [this x] (vs.interop/new-object "pkt.a6d.Box" {:v (conj (get this :v) x)}))
             "args"    (fn [this & xs] (vec xs))}})

(def closed (atom []))
(vs.interop/register-class! "pkt.a6d.Log"
  {:super "java.lang.Object"
   :ctor (fn [tag] (vs.interop/new-object "pkt.a6d.Log" {:tag tag}))
   :methods {"close" (fn [this] (swap! closed conj (get this :tag)) nil)}})

(vs.interop/register-class! "pkt.a6d.Cell" {:super "java.lang.Object"})

(deftest statics
  (testing "C/m of an imported class names the class namespace's var"
    (is (= 6 (Calc/twice 3)))
    (is (= 0 Calc/ZERO))
    (is (= 8 (pkt.a6d.Calc/twice 4))))
  (testing "a default import (java.lang) reaches its namespace with no import"
    (is (= 42 ThreadDeath/probe)))
  (testing "a program-runtime arm keeps its name"
    (is (number? (System/currentTimeMillis)))))

(deftest class-values
  (testing "a class in value position is its Class: equal by name, whatever the spelling"
    (is (= (vs.interop/class-for "java.lang.String") String))
    (is (= String java.lang.String))
    (is (= Box pkt.a6d.Box))
    (is (= (vs.interop/class-for "pkt.a6d.Cell") Cell)))
  (testing "class / type"
    (is (= String (class "abc")))
    (is (= java.lang.Long (class 5)))
    (is (= (class 5) (class 6)))
    (is (nil? (class nil)))
    (is (= Box (class (Box.))))
    (is (= :custom (type (with-meta [1] {:type :custom}))))
    (is (= clojure.lang.PersistentVector (type [1]))))
  (testing "instance? of a class, a local, a var"
    (is (= true (instance? String "x")))
    (is (= false (instance? String 1)))
    (is (= true (instance? Object [])))
    (is (= false (instance? Object nil)))
    (is (= true (let [c Comparable] (instance? c (Box.)))))
    (is (= [true false] (mapv (partial instance? Number) [1 "1"]))))
  (testing "supers / bases / cast / Class/forName"
    (is (contains? (supers Box) Comparable))
    (is (nil? (supers Object)))
    (is (= [Object Comparable] (vec (bases Box))))
    (is (= "s" (cast String "s")))
    (is (= Box (Class/forName "pkt.a6d.Box")))
    (is (= "java.lang.ClassNotFoundException"
           (try (Class/forName "no.such.Klass") (catch :default e (vs.interop/class-name-of e)))))))

(deftest constructors
  (is (= [] (get (Box.) :v)))
  (is (= [1 2] (get (Box. 1 2) :v)))
  (is (= [1] (get (new Box 1) :v)))
  (is (= [3] (get (pkt.a6d.Box. 3) :v)))
  (is (= "boom" (ex-message (IllegalStateException. "boom"))))
  (is (= true (instance? RuntimeException (IllegalStateException. "boom"))))
  (is (= false (= (Object.) (Object.)))))

(deftest methods
  (testing "an unserved method is vs.interop/invoke's"
    (is (= 2 (.size (Box. 1 2))))
    (is (= [1 2 3] (.args (Box.) 1 2 3)))
    (is (= "java.lang.NullPointerException"
           (try (.size nil) (catch :default e (vs.interop/class-name-of e))))))
  (testing "a fixed arity: in an if / when test the call answers"
    (is (= :empty (if (.isEmpty (Box.)) :empty :full)))
    (is (= :full (if (.isEmpty (Box. 1)) :empty :full)))
    (is (= :w (when (.isEmpty (Box.)) :w))))
  (testing "a served method name: a shim instance takes its own method, a string the host leg"
    (is (= 20 (.get (Box. 10 20) 1)))
    (is (= 1 (.indexOf "abc" "b")))
    (is (= "bc" (.substring "abc" 1)))
    (is (= 2 (let [b (Box. 1 2)] (.get b 1)))))
  (testing ".. nests the calls"
    (is (= [1 2] (get (.. (Box.) (plus 1) (plus 2)) :v)))
    (is (= 2 (.. (Box. 1 2) size)))))

(deftest with-open-closes
  (reset! closed [])
  (is (= :body (with-open [a (Log. :a) b (Log. :b)] :body)))
  (is (= [:b :a] @closed))
  (reset! closed [])
  (is (= :caught (try (with-open [c (Log. :c)] (throw (ex-info "x" {}))) (catch :default e :caught))))
  (is (= [:c] @closed)))
