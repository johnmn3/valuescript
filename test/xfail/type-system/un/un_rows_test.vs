;; gaps: TS-UN.7
(ns un-rows-test
  "Unit N of docs/type-system/PLAN.md (§3a's done bar: \"A new row set, one per operation … runs against the JVM with
   agreeing answers\"; docs/type-system/UN-one-number-system.md §2.7): the per-operation row file exists, in
   prim_rows.clj's shape (a `-main` of n printing ROW lines), under the namespace `vs bench --prog … --ns …` is given,
   and names every operation of the set — typed and boxed operands both.
   Red today: test/perf/scoreboard/num_rows.clj does not exist."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]))

(def rows ["add-checked" "add-unchecked" "mul-checked" "mul-unchecked" "quot-long" "rem-mod" "div-ratio" "bits-64"
           "eq-long" "eqeq-mixed" "dbl-math" "long->double" "double->long" "add-boxed" "dbl-boxed" "eq-boxed"])

(deftest the-row-file-names-every-operation
  (let [src (try (slurp "test/perf/scoreboard/num_rows.clj") (catch Exception _ ""))]
    (is (str/includes? src "(ns perfc.num-rows"))
    (is (str/includes? src "(defn -main"))
    (doseq [r rows]
      (is (str/includes? src (str "(defn " r " ")) r)
      (is (str/includes? src (str "(row \"" r "\"")) r))))
