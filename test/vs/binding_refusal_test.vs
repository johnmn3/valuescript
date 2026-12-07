(ns binding-refusal-test
  "`binding` OF A NON-DYNAMIC FN REFUSES (Act 4 D4-79 (2)): Clojure's `Can't dynamically bind non-dynamic var:
   <ns>/<name>`, never a silent rebinding. Pinned because the `:redef` link's image call sites read a function's
   published Var through its cell (D4-74 (b)), not through a by-name lookup a binding could intercept: a binding of a
   non-dynamic image fn must keep refusing, as it does here, rather than start missing the image's callers. A `^:dynamic`
   var still rebinds."
  (:require [clojure.test :refer [deftest is]]))

(defn nd [] 1)
(def ^:dynamic dd 1)
(defn rd [] dd)

;; `(str e)` is Throwable.toString — the class, ": ", the message — as on the JVM; the message alone is ex-message.
;; This case compared `(str e)` with the message alone until 2026-12-04.
(deftest binding-non-dynamic-refuses
  (is (= "java.lang.IllegalStateException: Can't dynamically bind non-dynamic var: binding-refusal-test/nd"
         (try (binding [nd (fn [] 2)] (nd)) (catch :default e (str e)))))
  (is (= "Can't dynamically bind non-dynamic var: binding-refusal-test/nd"
         (try (binding [nd (fn [] 2)] (nd)) (catch :default e (ex-message e)))))
  (is (= 1 (nd))))

(deftest binding-dynamic-rebinds
  (is (= 2 (binding [dd 2] (rd))))
  (is (= 1 (rd))))
