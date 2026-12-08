;; gaps: RAM-01 · constraints: C1
(ns macro-table-index-test
  "C1, read BY INDEX: `vs.macros/builtin-macro-name?` and
   `vs.analyzer/lookup-macro` answer every name of `vs.macros/builtin-macro-names`, and a non-member nil / false.
   `builtin-macro-name?` is a `cond` that builds nothing (post-read-cost: reading the list on every call ran the work-built
   builder out of the slab in analyze), so its rows are a written-out copy of the list's and this pins them. The same
   contract as macro_table_test.vs, whose `doseq` over the compiler's vector walls before any assertion on a builder
   carrying the members (MEASURED, post-read-cost: `Don't know how to create ISeq from: clojure.lang.PersistentVector`);
   `count` / `nth` read the vector here."
  (:require [clojure.test :refer [deftest is]]))

(deftest macro-table-by-index
  (let [v (vs.macros/builtin-macro-names)
        n (count v)]
    (is (= 97 n))
    (is (= [] (loop [i 0 bad []]
                (if (< i n)
                  (let [nm (nth v i)]
                    (recur (inc i) (if (and (some? (vs.analyzer/lookup-macro nm)) (vs.macros/builtin-macro-name? nm)) bad (conj bad nm))))
                  bad))))))

(deftest macro-table-non-members
  (is (nil? (vs.analyzer/lookup-macro "not-a-builtin-macro")))
  (is (false? (vs.macros/builtin-macro-name? "not-a-builtin-macro")))
  (is (false? (vs.macros/builtin-macro-name? "defn--")))
  (is (true? (vs.macros/builtin-macro-name? "auto>>"))))
