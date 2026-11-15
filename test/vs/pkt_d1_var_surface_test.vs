(ns pkt-d1-var-surface-test
  "UP1 D1 — clojure.lang.Var's Java surface (clojure/lang/Var.vs) and Var$Unbound (core.vs VAR$UNBOUND). Every
   expectation is Clojure 1.12's."
  (:require [clojure.test :refer [deftest is testing]]))

(def ^:dynamic *vub*)
(def vdv 5)
(defn- vpv [] 1)
(def ^:dynamic *vst* 1)
(def vsu 1)
(def kept 7)
(def kept)
(def vbr 1)
(.bindRoot #'vbr 2)
(def var2 1)
(.alterRoot #'var2 + (seq [10]))
(def vur 1)
(.unbindRoot #'vur)
(defn vsm [] 1)
(.setMacro #'vsm)
(def ^String vtv "a")

(deftest var-methods
  (is (= [true false] [(.isMacro #'when) (.isMacro #'inc)]))
  (is (= [true true] [(.isMacro #'vsm) (:macro (meta #'vsm))]) "setMacro marks the var and its meta")
  (is (= [false false [true false]]
         [(.isBound #'*vub*) (.hasRoot #'*vub*) (binding [*vub* 1] [(.isBound #'*vub*) (.hasRoot #'*vub*)])]))
  (is (= [true true] [(.isBound #'inc) (.hasRoot #'inc)]))
  (is (= [true false] [(.isDynamic #'*out*) (.isDynamic #'inc)]))
  (is (= [false true] [(.isPublic #'vpv) (.isPublic #'inc)]))
  (is (= [5 5] [(.deref #'vdv) (.get #'vdv)]))
  (is (= ["java.lang.String" nil] [(.getName (.getTag #'vtv)) (.getTag #'inc)]))
  (is (= 'clojure.core/inc (.toSymbol #'inc)))
  (is (= ["pkt-d1-var-surface-test" "vdv"] [(str (ns-name (.ns #'vdv))) (name (.sym #'vdv))]))
  (is (= [2 11] [vbr var2]) "bindRoot / alterRoot")
  (is (= false (.hasRoot #'vur)) "unbindRoot")
  (is (= [9 9] (binding [*vst* 0] [(.set #'*vst* 9) *vst*])))
  (is (= "Can't change/establish root binding of: vsu with set" (try (.set #'vsu 2) (catch IllegalStateException e (ex-message e)))))
  (is (= inc (.fn #'inc)))
  (is (= :cce (try (.fn #'vdv) (catch ClassCastException _ :cce))))
  (testing "a member Var does not have is Clojure's reflector's field miss"
    (is (= "No matching field found: getName for class clojure.lang.Var"
           (try (.getName #'inc) (catch IllegalArgumentException e (ex-message e)))))))

(deftest thread-binding-boxes
  (is (nil? (.getThreadBinding #'*vst*)))
  (is (nil? (.getThreadBinding #'vdv)) "a var that is not dynamic never has one")
  (is (= [true false true]
         (binding [*vst* 2]
           (let [b (.getThreadBinding #'*vst*)]
             [(identical? b (.getThreadBinding #'*vst*))
              (binding [*vst* 3] (identical? b (.getThreadBinding #'*vst*)))
              (identical? b (.getThreadBinding #'*vst*))]))))
  (is (= [true 9] (binding [*vst* 2] (let [b (.getThreadBinding #'*vst*)] (set! *vst* 9) [(identical? b (.getThreadBinding #'*vst*)) *vst*])))))

(deftest var-statics
  (is (= #'inc (clojure.lang.Var/find 'clojure.core/inc)))
  (is (nil? (clojure.lang.Var/find 'clojure.core/nosuchxx)))
  (is (= "Symbol must be namespace-qualified" (try (clojure.lang.Var/find 'inc) (catch IllegalArgumentException e (ex-message e)))))
  (let [a (clojure.lang.Var/intern 'pkt-d1-var-surface-test 'vi2)
        b (clojure.lang.Var/intern (the-ns 'pkt-d1-var-surface-test) 'vi3 3)]
    (is (= ["vi2" false "vi3" 3] [(name (.sym a)) (.isBound a) (name (.sym b)) (deref b)])))
  (is (= "#'brand.new.ns/vv" (str (clojure.lang.Var/intern 'brand.new.ns 'vv))))
  (is (some? (find-ns 'brand.new.ns)) "Var/intern makes the namespace")
  (is (= :cce (try (clojure.lang.Var/intern 'clojure.core 'vi8 3) (catch ClassCastException _ :cce)))
      "only the Namespace overload takes a root"))

(deftest unbound-roots
  (is (= 7 kept) "a def with no init keeps the root a var has")
  (is (= "clojure.lang.Var$Unbound" (.getName (class (var-get #'*vub*)))))
  (is (= "clojure.lang.Var" (.getName (class #'inc)))))
