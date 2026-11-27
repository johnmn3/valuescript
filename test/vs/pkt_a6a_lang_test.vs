(ns pkt-a6a-lang-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.lang.Throwable]
            [clojure.lang.ExceptionInfo]
            [java.lang.Class]
            [java.lang.Object]
            [java.lang.Boolean]
            [java.lang.System]
            [java.lang.Thread]
            [java.lang.Runtime]
            [java.util.concurrent.ExecutionException]))

;; UP1 packet A6a — java.lang Throwable / Class / Object / Boolean / System / Thread / Runtime and
;; clojure.lang.ExceptionInfo (vs/src/java/lang/*.vs, vs/src/clojure/lang/ExceptionInfo.vs) under the contract
;; test/up1-conformance/A6-CONTRACT.md, reached as the lowering will reach them: (.m x) is (i/invoke x "m"),
;; C/m is the qualified var, (C. …) is i/construct.

(defn thrown [f] (try [:returned (f)] (catch :default e [(i/class-name-of e) (ex-message e)])))

(def nfe (try (i/throw! "java.lang.NumberFormatException" "For input string: \"x\"") (catch :default e e)))

(deftest throwable-surface
  (is (= "For input string: \"x\"" (i/invoke nfe "getMessage")))
  (is (= "For input string: \"x\"" (i/invoke nfe "getLocalizedMessage")))
  (is (= "java.lang.NumberFormatException: For input string: \"x\"" (i/invoke nfe "toString")))
  (is (= "java.lang.IllegalStateException" (i/invoke (i/construct "java.lang.IllegalStateException") "toString")))
  (is (nil? (i/invoke nfe "getCause")))
  (is (= [] (i/invoke nfe "getStackTrace")))
  (testing "a cause by constructor and by initCause"
    (is (= nfe (i/invoke (i/construct "java.lang.RuntimeException" "outer" nfe) "getCause")))
    (is (= nfe (i/invoke (i/invoke (i/construct "java.lang.Exception" "a") "initCause" nfe) "getCause")))
    (is (= "java.lang.IllegalStateException"
           (first (thrown #(i/invoke (i/construct "java.lang.RuntimeException" "outer" nfe) "initCause" nfe))))))
  (testing "getCause of an exception class registered by another packet's file (A6c's ExecutionException rows)"
    (let [ee (i/construct "java.util.concurrent.ExecutionException" (ex-info "boom" {}))]
      (is (= "boom" (ex-message (i/invoke ee "getCause"))))
      (is (nil? (i/invoke (i/construct "java.util.concurrent.ExecutionException" "m") "getCause")))))
  (testing "suppressed"
    (let [e (i/construct "java.lang.Exception" "a")]
      (i/invoke e "addSuppressed" nfe)
      (is (= [nfe] (i/invoke e "getSuppressed")))
      (is (= "java.lang.IllegalArgumentException" (first (thrown #(i/invoke e "addSuppressed" e)))))))
  (testing "ex-info is an ExceptionInfo with the Throwable surface and getData"
    (let [ei (ex-info "boom" {:a 1})]
      (is (= "boom" (i/invoke ei "getMessage")))
      (is (= {:a 1} (i/invoke ei "getData")))
      (is (= "clojure.lang.ExceptionInfo: boom {:a 1}" (i/invoke ei "toString"))))))

(deftest class-surface
  (let [sc (i/class-for "java.lang.String")]
    (is (= ["java.lang.String" "String" "java.lang"] [(i/invoke sc "getName") (i/invoke sc "getSimpleName")
                                                      (i/invoke sc "getPackageName")]))
    (is (= ["Entry" "java.util.Map.Entry"] [(i/invoke (i/class-for "java.util.Map$Entry") "getSimpleName")
                                             (i/invoke (i/class-for "java.util.Map$Entry") "getCanonicalName")]))
    (is (= [true false] [(i/invoke sc "isInstance" "x") (i/invoke sc "isInstance" 1)]))
    (is (= (i/class-for "java.lang.Object") (i/invoke sc "getSuperclass")))
    (is (nil? (i/invoke (i/class-for "java.lang.Object") "getSuperclass")))
    (is (true? (i/invoke (i/class-for "java.lang.Number") "isAssignableFrom" (i/class-for "java.lang.Long"))))
    (is (= ["class java.lang.String" "interface java.lang.Comparable"]
           [(i/invoke sc "toString") (i/invoke (i/class-for "java.lang.Comparable") "toString")]))
    (is (= 1195259493 (i/invoke sc "hashCode")))
    (is (= ["java.lang.ClassCastException" "Cannot cast java.lang.Long to java.lang.String"] (thrown #(i/invoke sc "cast" 1)))))
  (testing "Class/forName"
    (is (= (i/class-for "java.lang.String") (java.lang.Class/forName "java.lang.String")))
    (is (= ["java.lang.ClassNotFoundException" "no.such.Cls"] (thrown #(java.lang.Class/forName "no.such.Cls"))))
    (is (true? (i/invoke (java.lang.Class/forName "clojure.lang.IObj") "isInterface"))))
  (testing "getName of a shim instance's class (rows c5012 / c5013 read a reader's class this way)"
    (is (= ["java.io.PushbackReader" "clojure.lang.LineNumberingPushbackReader"]
           [(i/invoke (i/class-of {:vs-type "java.io.PushbackReader"}) "getName")
            (i/invoke (i/class-of {:vs-type "clojure.lang.LineNumberingPushbackReader"}) "getName")]))))

(deftest object-surface
  (testing "Object's hashCode for a value whose own class file is not loaded: vs.interop's object-method, the JDK's way"
    (let [h (get (get (i/class-info "java.lang.Object") :methods) "hashCode")]
      (is (= [1231 1237 96354] [(i/invoke true "hashCode") (i/invoke false "hashCode") (i/invoke "abc" "hashCode")]))
      (is (= [1231 1237 96354 7 0] [(h true) (h false) (h "abc") (h 7) (h "")]))))
  (let [a (i/construct "java.lang.Object") b (i/construct "java.lang.Object")]
    (is (not= a b))
    (is (= a a))
    (is (= "java.lang.Object" (i/class-name-of a)))
    (is (clojure.string/starts-with? (i/invoke a "toString") "java.lang.Object@"))))

(deftest boolean-surface
  (is (= [true false false true] [(java.lang.Boolean/parseBoolean "TRUE") (java.lang.Boolean/parseBoolean "yes")
                                  (java.lang.Boolean/parseBoolean nil) (java.lang.Boolean/valueOf "true")]))
  (is (= [true false 1 -1 0] [java.lang.Boolean/TRUE java.lang.Boolean/FALSE (java.lang.Boolean/compare true false)
                              (java.lang.Boolean/compare false true) (java.lang.Boolean/compare true true)]))
  (is (= [true 1231 1237 "true"] [(i/invoke true "booleanValue") (i/invoke true "hashCode") (i/invoke false "hashCode")
                                  (i/invoke true "toString")])))

(deftest system-surface
  (is (= ["/tmp" "/"] [(java.lang.System/getProperty "java.io.tmpdir") (java.lang.System/getProperty "user.dir")]))
  (is (= ["\n" "/" ":" "/tmp" "dflt"] [(java.lang.System/getProperty "line.separator") (java.lang.System/getProperty "file.separator")
                                        (java.lang.System/getProperty "path.separator") (java.lang.System/getProperty "java.io.tmpdir")
                                        (java.lang.System/getProperty "no.such.key" "dflt")]))
  (is (= "java.lang.ClassCastException" (first (thrown #(java.lang.System/getProperty 1)))))
  (is (= ["java.lang.NullPointerException" "key can't be null"] (thrown #(java.lang.System/getProperty nil))))
  (is (= ["java.lang.IllegalArgumentException" "key can't be empty"] (thrown #(java.lang.System/getProperty ""))))
  (is (= [nil "v"] [(java.lang.System/setProperty "pkt.a6a.k" "v") (java.lang.System/getProperty "pkt.a6a.k")]))
  (is (number? (java.lang.System/currentTimeMillis)))
  (is (number? (java.lang.System/nanoTime)))
  (is (= "\n" (java.lang.System/lineSeparator))))

(def ^:dynamic *a6a-tt* 1)

(deftest thread-and-runtime
  (testing "a started thread sees no thread bindings; run on the caller's thread keeps them (row c0328's shape)"
    (is (= [1 2] (binding [*a6a-tt* 2]
                   (let [r (atom nil) t (i/construct "java.lang.Thread" (fn [] (reset! r *a6a-tt*)))]
                     (i/invoke t "start") (i/invoke t "join") [(deref r) *a6a-tt*]))))
    (is (= 2 (binding [*a6a-tt* 2]
               (let [r (atom nil) t (i/construct "java.lang.Thread" (fn [] (reset! r *a6a-tt*)))]
                 (i/invoke t "run") (deref r))))))
  (let [r (atom nil)
        t (i/construct "java.lang.Thread" (fn [] (reset! r :ran)))]
    (i/invoke t "start")
    (i/invoke t "join")
    (is (= :ran @r)))
  (is (= "main" (i/invoke (java.lang.Thread/currentThread) "getName")))
  (is (true? (contains? (java.lang.Thread/getAllStackTraces) (java.lang.Thread/currentThread))))
  (is (nil? (java.lang.Thread/sleep 1)))
  ;; the run's workers, as core answers them (1 under the test runner's one thread, a worker a core under `vs run`)
  (is (= (available-processors) (i/invoke (java.lang.Runtime/getRuntime) "availableProcessors"))))
