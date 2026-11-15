(ns pkt-a6d-class-model-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]))

;; UP1 packet A6d unit 4 — the built-in class model (vs/src/vs/interop.vs `builtin-text`): the class each ValueScript
;; value belongs to, and the superclasses / interfaces Clojure's own classes declare, so `class`, `instance?`, `supers`
;; and `bases` answer for a program's values with no shim loaded (test/up1-conformance/A6-CONTRACT.md §3). Called
;; through vs.interop directly, so the answers are the runtime's, whatever the compiler lowers.

(defn c [x] (i/class-name-of x))
(defn names [cs] (set (map :name cs)))

(deftest the-class-of-a-value
  (testing "scalars"
    (is (= "java.lang.Long" (c 1)))
    (is (= "java.lang.Double" (c 1.5)))
    (is (= "java.lang.String" (c "s")))
    (is (= "java.lang.Boolean" (c false)))
    (is (= "clojure.lang.Keyword" (c :k)))
    (is (= "clojure.lang.Symbol" (c 's)))
    (is (nil? (c nil))))
  (testing "collections"
    (is (= "clojure.lang.PersistentVector" (c [1])))
    (is (= "clojure.lang.PersistentArrayMap" (c {:a 1})))
    (is (= "clojure.lang.PersistentHashMap" (c (zipmap (range 9) (range 9)))))
    (is (= "clojure.lang.PersistentTreeMap" (c (sorted-map :a 1))))
    (is (= "clojure.lang.PersistentHashSet" (c #{1})))
    (is (= "clojure.lang.PersistentTreeSet" (c (sorted-set 1))))
    (is (= "clojure.lang.PersistentList" (c '(1))))
    (is (= "clojure.lang.PersistentList$EmptyList" (c ())))
    (is (= "clojure.lang.LazySeq" (c (map inc [1])))))
  (testing "references, regexes, fns"
    (is (= "java.util.regex.Pattern" (c #"a")))
    (is (= "clojure.lang.Atom" (c (atom 1))))
    (is (= "clojure.lang.Volatile" (c (volatile! 1))))
    (is (= "clojure.lang.Delay" (c (delay 1))))
    (is (= "clojure.lang.AFunction" (c inc)))
    (is (= "clojure.lang.ExceptionInfo" (c (ex-info "m" {}))))))

(deftest the-hierarchy
  (testing "instance-of? walks superclasses and interfaces"
    (is (= true (i/instance-of? "clojure.lang.IPersistentMap" {:a 1})))
    (is (= true (i/instance-of? "java.util.Map" {:a 1})))
    (is (= true (i/instance-of? "clojure.lang.IObj" inc)))
    (is (= true (i/instance-of? "clojure.lang.IMeta" (fn [] 1))))
    (is (= true (i/instance-of? "java.io.Serializable" inc)))
    (is (= true (i/instance-of? "java.util.List" [1])))
    (is (= true (i/instance-of? "clojure.lang.Sequential" '(1))))
    (is (= true (i/instance-of? "clojure.lang.IDeref" (atom 1))))
    (is (= true (i/instance-of? "clojure.lang.IPending" (delay 1))))
    (is (= true (i/instance-of? "java.lang.Number" 1)))
    (is (= true (i/instance-of? "java.lang.CharSequence" "s")))
    (is (= true (i/instance-of? "java.lang.Object" #"a")))
    (is (= false (i/instance-of? "clojure.lang.IPersistentMap" [1])))
    (is (= false (i/instance-of? "java.lang.Number" "1")))
    (is (= false (i/instance-of? "java.lang.Object" nil))))
  (testing "bases: the superclass first, then the declared interfaces"
    (is (= ["clojure.lang.AFn" "clojure.lang.IObj" "java.util.Comparator" "clojure.lang.Fn" "java.io.Serializable"]
           (mapv :name (i/bases (i/class-for "clojure.lang.AFunction")))))
    (is (nil? (i/bases (i/class-for "java.lang.Object")))))
  (testing "supers: every class extended or implemented, transitively"
    (is (contains? (names (i/supers (i/class-for "clojure.lang.AFunction"))) "clojure.lang.IMeta"))
    (is (contains? (names (i/supers (i/class-for "clojure.lang.PersistentVector"))) "clojure.lang.Associative"))
    (is (contains? (names (i/supers (i/class-for "java.lang.NumberFormatException"))) "java.lang.Throwable"))
    (is (nil? (i/supers (i/class-for "java.lang.Object"))))))

(deftest the-table
  (testing "an interface is marked; a built-in class is known"
    (is (= true (get (i/class-info "clojure.lang.IFn") :interface)))
    (is (nil? (get (i/class-info "clojure.lang.PersistentVector") :interface)))
    (is (= true (i/known-class? "java.util.regex.Pattern")))
    (is (= false (i/known-class? "no.such.Klass"))))
  (testing "a registered class keeps the built-in hierarchy under it"
    (i/register-class! "pkt.a6d.MyFn" {:super "clojure.lang.AFunction"})
    (is (= true (i/subclass? "clojure.lang.IFn" "pkt.a6d.MyFn")))
    (is (= true (i/subclass? "java.util.Comparator" "pkt.a6d.MyFn"))))
  (testing "(Object.) is a fresh object, equal only to itself"
    (let [o (i/construct "java.lang.Object")]
      (is (= o o))
      (is (= false (= o (i/construct "java.lang.Object"))))
      (is (= "java.lang.Object" (c o))))))
