(ns vs.loaded-symbol-test
  "A quoted symbol with a namespace, in code that runs from a stored record: a macro's body runs in the compile session, which
   loads its native code by the C text of its imports. The symbol's text holds a NUL between namespace and name; a C string
   ended there, so `my.lib/thing` was loaded as `my.lib`."
  (:require [clojure.test :refer [deftest is]]))

(defmacro parts [] (let [s 'my.lib/thing] [(namespace s) (name s) (str s)]))
(defmacro two-names [] (= 'my.lib/thing 'my.lib/other))
(defmacro as-key [] (get {'my.lib/thing 1 'my.lib/other 2} 'my.lib/other))

(deftest a-loaded-record-keeps-a-symbols-name
  (is (= ["my.lib" "thing" "my.lib/thing"] (parts)))
  (is (= false (two-names)))
  (is (= 2 (as-key))))
