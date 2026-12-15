;; gaps: TS-UN.7
(ns un-rows-test
  "Unit N of docs/type-system/PLAN.md (§3a's done bar: \"A new row set, one per operation … runs against the JVM with
   agreeing answers\"; and \"The per-operation rows and the scoreboard run under both\" overflow modes;
   docs/type-system/UN-one-number-system.md §2.7, §2.4a): the per-operation row file exists, in prim_rows.clj's shape
   (a `-main` of n printing ROW lines), under the namespace `vs bench --prog … --ns …` is given, names every operation
   of the set — typed and boxed operands both — and prints the mode it was compiled under, so a wrap run and a throw
   run of the same rows are told apart in one log; and the verbs that compile it take the mode.
   Red today: test/perf/scoreboard/num_rows.clj does not exist, and no verb takes --long-overflow."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]))

(def rows ["add-long" "add-exact" "add-unchecked" "mul-long" "mul-unchecked" "quot-long" "rem-mod" "div-ratio"
           "bits-64" "eq-long" "eqeq-mixed" "dbl-math" "long->double" "double->long" "add-boxed" "dbl-boxed" "eq-boxed"])

(defn- text [p] (try (slurp p) (catch Exception _ "")))

(deftest the-row-file-names-every-operation
  (let [src (text "test/perf/scoreboard/num_rows.clj")]
    (is (= 17 (count rows)))
    (is (str/includes? src "(ns perfc.num-rows"))
    (is (str/includes? src "(defn -main"))
    (doseq [r rows]
      (is (str/includes? src (str "(defn " r " ")) r)
      (is (str/includes? src (str "(row \"" r "\"")) r))))

(deftest the-row-file-prints-its-mode
  (is (str/includes? (text "test/perf/scoreboard/num_rows.clj") "(vs.core/long-overflow-mode)")))

(deftest bench-and-test-take-the-mode
  ;; the front's verb specs (src/vs/main.vs compile-specs, test-specs, the run/eval arm, -e's parse, bench) and the help
  (let [main (text "src/vs/main.vs")
        help (text "src/vs/main/help.vs")]
    (is (str/includes? main "\"--long-overflow MODE\""))
    (is (<= 5 (count (re-seq #"--long-overflow" main))) "compile, test, run/eval, -e, bench")
    (is (str/includes? help "--long-overflow"))))
