;; vs-test-timeout: 180
(ns release-accept-test
  "toolchain/release-accept.vs prints one table, a row per acceptance step: step, time, target, PASS or FAIL. Its pure
   logic (vs.toolchain.release-accept): a row PASSes when its step held AND (it has no target OR it took at most the
   target); a step that failed is FAIL whatever its time; a step with no target found says so in the target column; the
   table is aligned and ends with the count; the -e probe of step 3 is a never-seen expression made from the run's nonce;
   the PATH of step 5 drops every C compiler name; the argument parser takes the tree and the options."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.release-accept :as ra]))

(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(deftest time-format
  (is (= "0 ms" (ra/fmt-ms 0)))
  (is (= "49 ms" (ra/fmt-ms 49)))
  (is (= "999 ms" (ra/fmt-ms 999)))
  (is (= "1.0 s" (ra/fmt-ms 1000)))
  (is (= "12.3 s" (ra/fmt-ms 12345)))
  (is (= "180.0 s" (ra/fmt-ms 180000))))

(deftest verdicts
  (testing "within the target passes, at the target passes, over it fails"
    (is (= "PASS" (ra/verdict {:ok true :ms 13 :target-ms 50})))
    (is (= "PASS" (ra/verdict {:ok true :ms 50 :target-ms 50})))
    (is (= "FAIL" (ra/verdict {:ok true :ms 51 :target-ms 50}))))
  (testing "a step that did not hold is FAIL whatever its time"
    (is (= "FAIL" (ra/verdict {:ok false :ms 1 :target-ms 50})))
    (is (= "FAIL" (ra/verdict {:ok false :ms 1 :target-ms nil}))))
  (testing "no target found: it passes when it held, and says so"
    (is (= "PASS" (ra/verdict {:ok true :ms 999999 :target-ms nil})))
    (is (= "no target found" (ra/target-text {:target-ms nil})))
    (is (= "<= 50 ms" (ra/target-text {:target-ms 50})))
    (is (= "<= 2.0 s" (ra/target-text {:target-ms 2000})))))

(def rows
  [{:step "1 bin/vs hydrate" :ok true :ms 12345 :target-ms nil}
   {:step "2 first vs -e after hydrate" :ok true :ms 13 :target-ms 50}
   {:step "3 never-seen -e" :ok false :ms 3100 :target-ms nil}])

(deftest the-table
  (let [t (ra/table rows)
        ls (str/split-lines t)]
    (testing "a header, a rule, a row a step, the count"
      (is (= 6 (count ls)))
      (is (has-sub (first ls) "step"))
      (is (has-sub (first ls) "time"))
      (is (has-sub (first ls) "target"))
      (is (has-sub (first ls) "verdict"))
      (is (str/starts-with? (second ls) "|-"))
      (is (= "ACCEPT: 2/3 PASS" (last ls))))
    (testing "each row says its step, time, target and verdict"
      (is (has-sub (nth ls 2) "1 bin/vs hydrate"))
      (is (has-sub (nth ls 2) "12.3 s"))
      (is (has-sub (nth ls 2) "no target found"))
      (is (has-sub (nth ls 2) "PASS"))
      (is (has-sub (nth ls 3) "13 ms"))
      (is (has-sub (nth ls 3) "<= 50 ms"))
      (is (has-sub (nth ls 4) "FAIL")))
    (testing "the rows are aligned: every table line is as wide as the header"
      (is (apply = (map count (take 5 ls)))))
    (is (false? (ra/all-pass? rows)))
    (is (true? (ra/all-pass? (butlast rows))))
    (is (false? (ra/all-pass? [])))))

(deftest the-nonce-expression
  (let [a (ra/nonce-expr 123456)
        b (ra/nonce-expr 654321)]
    (testing "the form carries the nonce and its expected answer is computed here"
      (is (has-sub (:form a) "123456"))
      (is (= (str (+ 123456 (* 123456 2))) (:expect a))))
    (testing "two nonces are two different texts"
      (is (not= (:form a) (:form b)))
      (is (not= (:expect a) (:expect b))))
    (testing "the text is not the step 2 probe"
      (is (not= "(+ 1 2)" (:form a))))))

(deftest no-cc-path
  (testing "every C compiler name is dropped"
    (doseq [n ["cc" "gcc" "c99" "clang" "tcc" "c++" "g++" "x86_64-linux-gnu-gcc" "gcc-13" "clang-18" "cc1" "cpp"]]
      (is (true? (ra/cc-name? n)) n)))
  (testing "other tools stay"
    (doseq [n ["sh" "env" "tar" "timeout" "git" "ls" "ccache-not-a-compiler-name-ls" "jacc"]]
      (is (false? (ra/cc-name? n)) n))))

(deftest arguments
  (is (= {:root "/t" :keep false :installer nil :lib-url "https://github.com/johnmn3/vs-lib-demo.git"
          :lib-sha "03f646b77a256f8a4259f891eee92835f0e33968" :cap 180 :warmup-cap 900 :steps nil}
         (ra/parse-args ["/t"])))
  (is (= "/i" (:installer (ra/parse-args ["/t" "--installer" "/i"]))))
  (is (true? (:keep (ra/parse-args ["/t" "--keep"]))))
  (is (= 90 (:cap (ra/parse-args ["/t" "--cap" "90"]))))
  (is (= 60 (:warmup-cap (ra/parse-args ["/t" "--warmup-cap" "60"]))))
  (testing "--cap moves no warm-up: the warm-up cap is its own option"
    (is (= 900 (:warmup-cap (ra/parse-args ["/t" "--cap" "90"]))))
    (is (= 180 (:cap (ra/parse-args ["/t" "--warmup-cap" "60"])))))
  (testing "no tree, or an unknown option, is an error"
    (is (some? (:error (ra/parse-args []))))
    (is (some? (:error (ra/parse-args ["/t" "--bogus"]))))))

(deftest caps-per-step
  (let [o (ra/parse-args ["/t"])]
    (testing "only the hydrate step gets the warm-up cap (900 s); every other step stays at the 180 s cap"
      (is (= 900 (ra/cap-for o :hydrate)))
      (doseq [k [:first-e :never-seen-e :release-check :install-compile :install-build :install-check :unpack :run-app]]
        (is (= 180 (ra/cap-for o k)) (str k))))
    (testing "a raised --cap raises the others, never the warm-up, and --warmup-cap moves only hydrate"
      (let [o2 (ra/parse-args ["/t" "--cap" "30" "--warmup-cap" "50"])]
        (is (= 50 (ra/cap-for o2 :hydrate)))
        (is (= 30 (ra/cap-for o2 :first-e)))))))

(deftest step-plan
  (testing "the default plan is every step, in order"
    (is (= ["1" "2" "3" "4" "5a" "5b"] (ra/plan (ra/parse-args ["/t"])))))
  (testing "--steps picks steps, in the canonical order, and 5b brings 5a (it needs an installer, built or given)"
    (is (= ["2" "5a" "5b"] (ra/plan (ra/parse-args ["/t" "--steps" "5b,2"]))))
    (is (= ["2" "5a" "5b"] (ra/plan (ra/parse-args ["/t" "--steps" "2,5b" "--installer" "/i"]))))
    (is (= ["2"] (ra/plan (ra/parse-args ["/t" "--steps" "2"]))))
    (is (= ["1" "4"] (ra/plan (ra/parse-args ["/t" "--steps" "4,1"])))))
  (testing "without step 1 there is NO hydrate"
    (is (not (some #{"1"} (ra/plan (ra/parse-args ["/t" "--steps" "2,5b"]))))))
  (testing "a step that does not exist is an error"
    (is (some? (:error (ra/parse-args ["/t" "--steps" "7"]))))
    (is (some? (:error (ra/parse-args ["/t" "--steps" "2,x"]))))
    (is (some? (:error (ra/parse-args ["/t" "--steps"]))))))
