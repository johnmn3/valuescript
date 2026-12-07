(ns binding-lang-ns-refusal-test
  "binding refuses a non-dynamic var of the language's own namespaces, as Clojure refuses any non-dynamic var
   (coordinator D4-79 (2), 2026-10-31). An image function's callers read its :redef cell — the Var's root — never a
   thread's binding (model-migration U2.2 (iv)), so the old exemption (program_runtime bcheck's lang_ns_name) let such a
   binding succeed and reach no image caller. Red on a pair before (A)'s cut; U2.3's binding_refusal_test.vs covers a
   user fn."
  (:require [clojure.test :refer [deftest is]]))

(def ^:dynamic *dyn* 1)

(deftest a-core-fn-refuses
  (is (= :threw (try (binding [clojure.core/inc dec] (inc 1)) (catch :default e :threw))))
  (is (some? (re-find #"^Can't dynamically bind non-dynamic var: (clojure\.core/)?inc"
                      (str (try (binding [clojure.core/inc dec] :bound) (catch :default e (ex-message e))))))
      "Clojure's text")
  (is (= 2 (inc 1)) "nothing was bound"))

(deftest dynamic-vars-still-bind
  (is (= 2 (binding [*dyn* 2] *dyn*)))
  (is (= 3 (binding [*print-length* 3] *print-length*))))

;; the language binds clojure.core's dynamic vars by their bare names (core.vs with-out-str* / with-in-str* bind *out* /
;; *in* through rt-var-named): those bind, and a bare non-dynamic name stays refused. MEASURED on the probe pair 4dfcf9af
;; (2026-12-04), whose bcheck refused every bare name without the MAIN-BOUND flag: (with-out-str (print "x")) threw
;; "Can't dynamically bind non-dynamic var: *out*"
(deftest the-languages-own-bindings-of-core-dynamic-vars
  (is (= "x" (with-out-str (print "x"))))
  (is (= "ab" (with-in-str "ab" (read-line))))
  (is (= :threw (try (binding [clojure.core/* +] (* 2 3)) (catch :default e :threw))) "* is no earmuffed name")
  (is (= 6 (* 2 3))))
