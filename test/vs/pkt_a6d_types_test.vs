(ns pkt-a6d-types-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet A6d unit 3 — deftype / defrecord / reify with Java method blocks (test/up1-conformance/A6-CONTRACT.md §1
;; row `(deftype File [p] Object (getPath [_] p))`, §5 row deftype / defrecord / reify). A block whose symbol names a
;; class — Object, a java.lang default, an import, a dotted a.b.C — and is no protocol of the program is a JAVA block:
;; the type registers `<ns>.<T>` with vs.interop (its interfaces, its methods by Java name), so `(.m t)`, `(str t)` and
;; `(instance? I t)` answer as on the JVM. A protocol block stays the protocol's, as before. reify makes an object
;; carrying its own closures. Also pinned here, from the same build: `locking` / `monitor-enter` / `monitor-exit` on
;; one thread, and core `deref` of a map carrying :vs-deref (a shim Future). No `:require` of vs.interop: the launcher
;; compiles it in front of a program that names a class (THE JAVA PRELUDE).

(defprotocol Shape (area [s]))
(defprotocol Greeter (greet [g who]))
(defprotocol IftV (iftv [x]))
(extend-protocol IftV Object (iftv [x] :obj))

(deftype Foo [s] Object (toString [_] s))
(deftype Boxed [v] Object (toString [_] (str "v=" v)))
(deftype Job [n] Runnable (run [_] (* n 2)))
(deftype Sq [w] Shape (area [_] (* w w)) Object (toString [_] (str "Sq" w)))
(deftype Plain [a] Shape (area [_] a))
(deftype OptT [x] :no-print true :load-ns false Object (toString [_] "opt"))
(defrecord OptR [x] :load-ns false Object (toString [_] "optr"))
(defrecord Pt [x y] Object (toString [_] (str "(" x "," y ")")))
(deftype DtIdH [a] Object (hashCode [_] 42))

(defn greeter [greeting] (reify Greeter (greet [_ who] (str greeting ", " who))))

(deftest deftype-object-block
  (testing "an Object block's toString answers .toString and str (a call, a value, an argument among others)"
    (is (= "hi" (.toString (->Foo "hi"))))
    (is (= "hi" (str (->Foo "hi"))))
    (is (= "<hi>" (str "<" (->Foo "hi") ">")))
    (is (= "v=7" (str (->Boxed 7))))
    (is (= ["a" "b"] (mapv str [(->Foo "a") (->Foo "b")])))
    (is (= "ab" (apply str [(->Foo "a") "b"]))))
  (testing "str of anything else is core str"
    (is (= "1a" (str 1 "a" nil)))
    (is (= "" (str)))
    (is (= "[1 2]" (str [1 2]))))
  (testing "the fields stay fields"
    (is (= "hi" (.-s (->Foo "hi"))))
    (is (= 7 (:v (->Boxed 7))))))

(deftest deftype-interface-block
  (testing "a java.lang interface: the method by its Java name, instance? by the interface"
    (is (= 6 (.run (->Job 3))))
    (is (instance? Runnable (->Job 3)))
    (is (not (instance? Comparable (->Job 3))))
    (is (instance? Object (->Job 3))))
  (testing "a protocol block beside a Java block: the protocol fn, str, and the protocol method by its Java name"
    (is (= 9 (area (->Sq 3))))
    (is (= "Sq3" (str (->Sq 3))))
    (is (= 9 (.area (->Sq 3)))))
  (testing "a deftype with protocol blocks only is as before"
    (is (= 5 (area (->Plain 5))))
    (is (satisfies? Shape (->Plain 5)))))

(deftest leading-options-and-records
  (testing "deftype / defrecord skip leading option pairs; a record's Object block"
    (is (= ["opt" "optr" 2] [(str (OptT. 1)) (str (OptR. 1)) (:x (OptR. 2))]))
    (is (= "(1,2)" (str (->Pt 1 2))))
    (is (= 1 (:x (->Pt 1 2))))
    (is (= (->Pt 1 2) (->Pt 1 2)))))

(deftest reify-blocks
  (testing "a reify of a protocol: each object keeps its own closure"
    (let [a (greeter "hi") b (greeter "yo")]
      (is (= "hi, x" (greet a "x")))
      (is (= "yo, x" (greet b "x")))
      (is (= "hi, y" (greet a "y")))
      (is (satisfies? Greeter a))
      (is (not (satisfies? Shape a)))))
  (testing "a reify of Object / a Java interface"
    (is (= "x" (str (reify Object (toString [_] "x")))))
    (is (= "x" (.toString (reify Object (toString [_] "x")))))
    (let [n 41 r (reify Runnable (run [_] (inc n)))]
      (is (= 42 (.run r)))
      (is (instance? Runnable r)))
    (let [c (reify java.util.Comparator (compare [_ a b] (- a b)))]
      (is (= -1 (.compare c 1 2)))
      (is (instance? java.util.Comparator c))))
  (testing "a protocol extended to Object catches a reify declaring a Java interface"
    (is (= :obj (iftv (reify clojure.lang.IReduceInit (reduce [_ f init] init)))))))

(deftest hash-and-class?
  (testing "hash of an object whose class declares hashCode is that hashCode (Clojure's hash of a non-IHashEq object)"
    (is (= 42 (hash (->DtIdH 1))))
    (is (= (hash (->DtIdH 1)) (hash (->DtIdH 2))))
    (is (= (hash [1 2]) (hash [1 2]))))
  (testing "class? of a Class value"
    (is (class? String))
    (is (class? (class "s")))
    (is (not (class? 1)))))

(deftest locking-and-monitors
  (testing "one thread: the monitor is the object's identity, so the body just runs"
    (is (= 3 (locking (Object.) (+ 1 2))))
    (let [l (Object.) a (atom 0)]
      (is (= 2 (locking l (swap! a inc) (swap! a inc))))
      (is (= 2 @a)))
    (is (nil? (monitor-enter :m)))
    (is (nil? (monitor-exit :m)))))

(deftest deref-a-shim-future
  (testing "core deref of a map carrying :vs-deref (a 0-arg thunk) calls it; any other map still throws"
    (is (= 42 (deref {:vs-type "pkt.a6d.Fut" :vs-deref (fn [] 42)})))
    (is (= 42 @{:vs-type "pkt.a6d.Fut" :vs-deref (fn [] 42)}))
    (is (= :threw (try (deref {:a 1}) (catch :default e :threw))))
    (is (= 1 @(atom 1)))
    (is (= 2 @(delay (+ 1 1))))))

(defprotocol Missy (mz [s]) (mz2 [s k]))
(defrecord OtherR [x])

(deftest protocol-miss-message
  (testing "a protocol miss reads as Clojure's: the method as a keyword, the protocol as its var, the receiver's class"
    (is (= "No implementation of method: :mz of protocol: #'pkt-a6d-types-test/Missy found for class: java.lang.String"
           (try (mz "s") (catch IllegalArgumentException e (.getMessage e)))))
    (is (= "No implementation of method: :mz of protocol: #'pkt-a6d-types-test/Missy found for class: nil"
           (try (mz nil) (catch :default e (ex-message e)))))
    (is (= "No implementation of method: :mz of protocol: #'pkt-a6d-types-test/Missy found for class: java.lang.Long"
           (try (mz 42) (catch :default e (ex-message e)))))
    (let [m (try (mz2 (->OtherR 1) 2) (catch :default e (ex-message e)))
          p "No implementation of method: :mz2 of protocol: #'pkt-a6d-types-test/Missy found for class: "]
      (is (.startsWith m p))
      (is (.endsWith m ".OtherR")))
    (let [m (try (mz (reify Greeter (greet [_ w] w))) (catch :default e (ex-message e)))
          p "No implementation of method: :mz of protocol: #'pkt-a6d-types-test/Missy found for class: "]
      (is (and (.startsWith m p) (not (.includes (subs m (count p)) " ")))))))
