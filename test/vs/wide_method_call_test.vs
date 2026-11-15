(ns wide-method-call-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-2 F2 (FIXES-dfound.md): a method call with three or more arguments compiles — it was an emit gap
;; (`V <form> 0 … vs.jit-wasm/emit-gap`) that walled the whole compile unit. In the language's own `vs.` namespaces it
;; reaches the method dispatch with the target, the method's name and the arguments (vs.core/-host-method-call), which
;; serves no host method at that arity and throws the method's name; in a program's namespace it is the Java lowering's
;; vs.interop/invoke (UP1 A6), whose miss is Clojure's reflector error — catchable either way, never a silent value.

(defn call3 [o] (.m3 o 1 2 3))
(defn call4 [o] (.m4 o 1 2 3 4))
(defn caught [f x] (try (f x) (catch :default e e)))

(deftest a-wide-method-call-names-its-method
  ;; a method no host leg serves is the Java lowering's vs.interop/invoke (UP1 A6, A6-CONTRACT.md §5): a receiver whose
  ;; class has no such method raises Clojure's reflector error, naming the method, its arity and the class
  (is (= "No matching method m3 found taking 3 args for class clojure.lang.PersistentArrayMap"
         (ex-message (caught call3 {:a 1}))))
  (is (= "No matching method m4 found taking 4 args for class java.lang.String" (ex-message (caught call4 "s")))))

(deftest the-served-arities-are-unchanged
  (is (= 1 (.indexOf "abc" "b")))
  (is (= "b" (.substring "abc" 1 2))))
