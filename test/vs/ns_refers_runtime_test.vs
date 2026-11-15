(ns ns-refers-runtime-test
  "The run-time namespace reads the same mappings the analyzer resolved
   with (register #43 and the run-time half of #37).

   #43: a var brought in by :refer must appear in ns-refers and answer
   resolve / ns-resolve in its namespace. Before the fix, ns-refers was
   computed as 'all of clojure.core minus the excluded' and resolve
   never consulted a refers table — the referred call compiled and ran,
   but (ns-refers *ns*) had no join and (resolve 'join) was nil.

   #37 (run time): under (:refer-clojure :only [inc]), ns-refers holds
   inc and not map, and resolve of map answers nil — the analyzer hands
   the only-set to the run time, which unmaps every other core name.

   On a builder cut before the fix the #-marked assertions FAIL; the
   rest pass on both."
  (:require [clojure.test :refer [deftest testing is]]))

(ns ns-refers-subject
  (:require [clojure.string :as str :refer [join]]))

(ns ns-refers-only-subject
  (:refer-clojure :only [inc]))

(ns ns-refers-runtime-test)

(deftest explicit-refers-are-runtime-mappings
  (let [subj (the-ns 'ns-refers-subject)]
    (testing "ns-refers names the referred var (#43)"
      (is (contains? (ns-refers subj) 'join))
      (is (= #'clojure.string/join (get (ns-refers subj) 'join))))
    (testing "ns-resolve and resolve find it (#43)"
      (is (= #'clojure.string/join (ns-resolve subj 'join)))
      (is (= "a,b" ((ns-resolve subj 'join) "," ["a" "b"]))))
    (testing "ns-map carries it too"
      (is (contains? (ns-map subj) 'join)))))

(deftest refer-clojure-only-restricts-runtime-refers
  (let [subj (the-ns 'ns-refers-only-subject)]
    (testing "the named core var stays referred"
      (is (contains? (ns-refers subj) 'inc))
      (is (= #'clojure.core/inc (ns-resolve subj 'inc))))
    (testing "every other core var is unmapped (#37)"
      (is (not (contains? (ns-refers subj) 'map)))
      (is (nil? (ns-resolve subj 'map))))))
