(ns pkt-d1-ns-test
  "UP1 D1 — namespaces as values (core.vs NAMESPACES): find-ns the-ns ns-name create-ns remove-ns all-ns, a namespace's
   interns / publics / refers / imports / map / aliases, intern, ns-unmap, find-var, resolve and ns-resolve. Every
   expectation is Clojure 1.12's; a 1-arity resolve reads *ns*, user when no binding is in force (Clojure's at run
   time), so these name their namespace."
  (:require [clojure.test :refer [deftest is testing]]))

(def nsv 1)
(defn- nspriv [] 2)

(deftest find-ns-and-the-ns
  (is (some? (find-ns 'clojure.core)))
  (is (nil? (find-ns 'does.not.exist)))
  (is (= 'clojure.core (ns-name (find-ns 'clojure.core))))
  (is (= 'pkt-d1-ns-test (ns-name (find-ns 'pkt-d1-ns-test))))
  (is (= (ns-name *ns*) (ns-name (the-ns 'pkt-d1-ns-test))))
  (testing "Clojure's designator: nil an NPE, a non-symbol a CCE, a symbol naming no namespace an Exception"
    (is (= [:npe :npe :npe] [(try (find-ns nil) (catch NullPointerException _ :npe))
                             (try (the-ns nil) (catch NullPointerException _ :npe))
                             (try (ns-name nil) (catch NullPointerException _ :npe))]))
    (is (= :cce (try (ns-name 42) (catch ClassCastException _ :cce))))
    (is (= "No namespace: nope.nope found" (try (ns-name 'nope.nope) (catch Exception e (ex-message e))))))
  (is (pos? (count (all-ns)))))

(deftest create-and-remove-ns
  (is (some? (create-ns 'made.here)))
  (is (some? (find-ns 'made.here)))
  (is (some (fn [n] (= 'made.here (ns-name n))) (all-ns)))
  (remove-ns 'made.here)
  (is (nil? (find-ns 'made.here))))

(deftest interns-and-publics
  (is (= #'nsv (get (ns-interns 'pkt-d1-ns-test) 'nsv)))
  (is (map? (ns-interns 'pkt-d1-ns-test)))
  (is (contains? (ns-publics 'pkt-d1-ns-test) 'nsv))
  (is (not (contains? (ns-publics 'pkt-d1-ns-test) 'nspriv)) "ns-publics drops a private var")
  (is (contains? (ns-interns 'pkt-d1-ns-test) 'nspriv) "ns-interns keeps it"))

(deftest maps-refers-imports-aliases
  (is (var? (get (ns-map 'pkt-d1-ns-test) 'inc)) "clojure.core's vars are referred")
  (is (var? (get (ns-refers 'pkt-d1-ns-test) 'map)))
  (is (not (contains? (ns-refers 'pkt-d1-ns-test) 'nsv)) "an intern is no refer")
  (is (= #'nsv (get (ns-map 'pkt-d1-ns-test) 'nsv)))
  (is (= 96 (count (ns-imports 'pkt-d1-ns-test))) "java.lang's default imports")
  (is (= "java.lang.String" (.getName (get (ns-imports 'pkt-d1-ns-test) 'String))))
  (is (contains? (ns-map 'clojure.core) 'defmacro))
  (is (map? (ns-aliases 'clojure.core))))

(deftest resolve-and-find-var
  (is (var? (resolve '+)))
  (is (nil? (resolve 'totally-undefined-xyz)))
  (is (= #'inc (resolve 'inc)))
  (is (= #'inc (ns-resolve 'clojure.core 'inc)))
  (is (= #'nsv (ns-resolve 'pkt-d1-ns-test 'nsv)))
  (is (nil? (ns-resolve *ns* '{x 1} 'x)) "a symbol the env binds resolves to nothing")
  (is (some? (resolve {} 'inc)))
  (is (= :npe (try (resolve nil) (catch NullPointerException _ :npe))))
  (testing "a clojure.core macro's var"
    (is (= true (:macro (meta (resolve 'defmacro)))))
    (is (= true (:macro (meta (resolve 'refer-clojure)))))
    ;; vswap! is a macro in clojure.core 1.12 ((:macro (meta (resolve 'vswap!))) is true on the JVM); the meta the core's
    ;; doc table carries since UP1 finish unit 2 answers it so — this row pinned the earlier "a fn here"
    (is (= true (:macro (meta (resolve 'vswap!)))) "vswap! is a macro, as clojure.core's"))
  (is (= #'nsv (find-var 'pkt-d1-ns-test/nsv)))
  (is (nil? (find-var 'clojure.core/nosuchxx)))
  (is (= "Symbol must be namespace-qualified" (try (find-var 'inc) (catch IllegalArgumentException e (ex-message e)))))
  (is (= "No such namespace: no.such" (try (find-var 'no.such/x) (catch IllegalArgumentException e (ex-message e))))))

(deftest intern-and-unmap
  (is (= 41 (do (intern 'pkt-d1-ns-test 'iv 41) (var-get (find-var 'pkt-d1-ns-test/iv)))))
  (is (= "d" (:doc (meta (intern 'pkt-d1-ns-test (with-meta 'idoc {:doc "d"}) 1)))) "the symbol's metadata is the var's")
  (is (= "No namespace: no.such.ns found" (try (intern 'no.such.ns 'v 5) (catch Exception e (ex-message e)))))
  (intern 'pkt-d1-ns-test 'nuv 1)
  (ns-unmap 'pkt-d1-ns-test 'nuv)
  (is (nil? (ns-resolve 'pkt-d1-ns-test 'nuv)))
  (ns-unmap 'pkt-d1-ns-test 'map)
  (is (nil? (ns-resolve 'pkt-d1-ns-test 'map)) "an unmapped core name is no refer"))
