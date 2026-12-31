;; What eval calls: a Var, a symbol and every other IFn, as Clojure does (JVM Clojure 1.12.1 answers each line below).
;; MEASURED before (2026-12-31): `((var inc) 1)` threw "#'clojure.core/inc cannot be called as a function", and so did a
;; symbol, a multimethod and a sorted map.
(ns ^{:vs/repl true} hi-repl-call-test
  (:require [clojure.string]
            [clojure.test :refer [deftest is]]))

(deftest a-var-is-called-as-its-value
  (is (= [2 "ab" 0] (eval '[((var inc) 1) ((var str) "a" "b") ((ns-resolve 'clojure.core 'dec) 1)])))
  (is (= "A" (eval '((var clojure.string/upper-case) "a"))))
  (is (= [1 2] (eval '(do (defn cv-a ([a] 1) ([a b] 2)) [((var cv-a) 0) (#'cv-a 0 0)]))))
  (is (= [1 5] (eval '(do (def cv-m {:a 1}) (def cv-k :a) [((var cv-m) :a) ((var cv-k) {:a 5})]))))
  (is (= [:new :old] (eval '(do (defn cv-r [x] :old) (let [r (with-redefs [cv-r (fn [x] :new)] ((var cv-r) 1))] [r (cv-r 1)])))))
  (is (= '(inc 5) (eval '(do (defmacro cv-mm [x] (list 'inc x)) (#'cv-mm nil nil 5))))))

(deftest every-other-ifn-is-called
  (is (= :d (eval '('a {} :d))))
  (is (= 1 (eval '('a (hash-map 'a 1)))))
  (is (= [1 1 1 7] (eval '[((sorted-map :a 1) :a) ((sorted-set 1 2) 1) ((transient {:a 1}) :a) ((transient [7]) 0)])))
  (is (= :one (eval '(do (defmulti cv-mf :k) (defmethod cv-mf 1 [x] :one) (cv-mf {:k 1})))))
  (is (= 5 (eval '(do (defrecord CvR [n] clojure.lang.IFn (invoke [_ x] (+ n x))) ((->CvR 2) 3))))))

(deftest what-is-no-function-is-refused-as-clojure-refuses-it
  (is (= [:cce :cce :cce :cce] (eval '[(try (5 1) (catch ClassCastException e :cce)) (try ("s" 0) (catch ClassCastException e :cce))
                                       (try ((atom inc) 1) (catch ClassCastException e :cce)) (try ((list 1 2) 0) (catch ClassCastException e :cce))])))
  (is (= :npe (eval '(try (let [x nil] (x)) (catch NullPointerException e :npe)))))
  (is (= "class java.lang.Long cannot be cast to class clojure.lang.IFn" (eval '(try (5 1) (catch ClassCastException e (ex-message e))))))
  (is (= [:arity :arity] (eval '[(try ({:a 1}) (catch clojure.lang.ArityException e :arity))
                                 (try (let [k :a] (k {} 1 2)) (catch clojure.lang.ArityException e :arity))])))
  (is (= "Wrong number of args (2) passed to: clojure.lang.PersistentHashSet"
         (eval '(try (#{1} 2 3) (catch clojure.lang.ArityException e (ex-message e)))))))

;; MEASURED before (2026-12-31): `(class 1)`, `(nat-int? 1)`, `(numerator 2/3)` threw "Unable to resolve symbol:
;; cohost.core/class"; `(type :a)` answered "object"; `(instance? Long 1)` ended the program
(deftest the-class-and-number-names-of-core-are-known
  (is (= ["class java.lang.Long" "java.lang.String" nil] (eval '[(str (class 1)) (.getName (class "a")) (class nil)])))
  (is (= [true true true false] (eval '[(= (class 1) Long) (class? String) (instance? Long 1) (instance? String 1)])))
  (is (= [true :zz 1] (eval '[(= (type :a) clojure.lang.Keyword) (type (with-meta [] {:type :zz})) (cast Long 1)])))
  (is (= [true 2 3 3 2] (eval '[(nat-int? 1) (numerator 2/3) (denominator 2/3) (unchecked-add 1 2) ((var unchecked-inc) 1)])))
  (is (= [Long String] (eval '(map class [1 "a"])))))
