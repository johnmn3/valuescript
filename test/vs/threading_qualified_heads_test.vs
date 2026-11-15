(ns ^:vs/repl threading-qualified-heads-test
  "A threading step whose head is another namespace's fn is called, never fused as the clojure.core transducer of the
   same last segment: `(-> \"abc\" (str/replace \"a\" \"b\"))` answers \"bbc\", as Clojure's does.

   macros.vs `is-transducible?` and `-step-head-name` read a step's head by its last segment, so a builder without the
   fix fuses clojure.string/replace as the transducer clojure.core/replace and throws \"Wrong number of args (2)
   passed to a fn\" (libs/eve-text/doc/REPORT.md §6). The corpus fix is `-core-head-name` in macros.vs: a head counts
   for the transducer roster when it is bare or names clojure.core / cljs.core (what syntax-quote writes). This file
   moves to vs/test/vs/ with the builder that carries it.

   The ns carries ^:vs/repl: macroexpand-1 runs at run time through the REPL-mode runtime compiler."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(deftest another-namespaces-head-is-called
  (is (= "bbc" (-> "abc" (str/replace "a" "b"))))
  (is (= "xbc" (->> "x" (str/replace "abc" "a"))))
  (is (= "B-C" (-> "b c" (str/replace " " "-") str/upper-case))))

(deftest a-clojure-core-head-still-fuses
  (is (= (quote (sequence (clojure.core/map inc) coll))
         (macroexpand-1 (quote (x>> coll (clojure.core/map inc)))))))
