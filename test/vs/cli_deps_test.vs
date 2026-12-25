(ns vs.cli-deps-test
  "The Clojure CLI's class path, run in the front (vs.main.deps, vs.main.clj): local-folder fixtures, no network. Every
   expected value is the answer of the stock `clojure` 1.12.1.1550 over the same files (2026-12-24), its Maven entries
   left out by giving no root deps."
  (:require [clojure.test :refer [deftest testing is]]
            [clojure.string :as str]
            [vs.main.clj :as clj]
            [vs.main.deps :as deps]))

(def dir "/test/vs/main/fixtures-deps")

(defn- basis [aliases]
  (deps/with-context {:env {} :pwd (str dir "/app") :err (fn [_] nil) :now 0}
    (fn [] (deps/create-basis {:root nil :user nil :project "deps.edn" :aliases aliases :args {:trace true}}))))

(deftest the-class-path-is-clojures
  (is (= ["src" (str dir "/lib-b/src") (str dir "/lib-c/src")] (:classpath-roots (basis []))))
  (testing "an alias's extra paths come first; its override moves a library's folder"
    (is (= ["dev" "src" (str dir "/lib-b/src") (str dir "/lib-c/old")] (:classpath-roots (basis [:dev :old])))))
  (is (= [(str "x/b " dir "/lib-b") (str "  . x/c " dir "/lib-c")] (vec (deps/tree-lines (:trace (meta (:libs (basis [])))))))))

(deftest maven-orders-versions
  (doseq [[a b n] [["1.10" "1.9" 1] ["1.0-alpha1" "1.0" -1] ["1.0" "1.0.0" 0] ["1.0-SNAPSHOT" "1.0" -1] ["2.0.rc1" "2.0-beta9" 1]
                   ["1.0-1" "1.0" 1] ["1.0.x" "1.0.1" -1]]]
    (is (= n (let [c (deps/compare-versions a b)] (cond (pos? c) 1 (neg? c) -1 :else 0))) (str a " against " b))))

(deftest exec-calls
  ;; the function and its arguments, as clojure.run.exec reads them: :exec-args, then the pairs, then a last map
  (let [call (fn [argmap & args] (select-keys (clj/exec-call {:mode :exec :args (vec args)} {:argmap argmap} (fn [] "")) [:fn :args :error]))
        am (:argmap (basis [:dev :run]))]
    (is (= {:fn 'app.core/go :args {:a 1 :m {:k 2}}} (call am)))
    (is (= {:fn 'app.core/go :args {:a 2 :m {:k 3} :z 9}} (call am ":a" "2" "[:m :k]" "3" "{:z 9}")))
    (is (= {:fn 'app.other/f :args {:a 1 :m {:k 2}}} (call am "o/f")))
    (is (= {:error "No function found on command line or in :exec-fn"} (call {} ":a" "1")))))

(deftest an-uncaught-error-is-reported-as-clojures
  ;; the messages are clojure.main 1.12.1's own (ex-triage, ex-str) of the same throwables with no stack (2026-12-24)
  (let [report (fn [via spec] (clj/error-report (pr-str {:trace {:via via :trace []} :spec spec})))
        message (fn [via] (first (report via nil)))]
    (is (= "Execution error (ExceptionInfo) at (REPL:1).\nboom\n"
           (message [{:type 'clojure.lang.ExceptionInfo :message "boom" :data {:a 1}}])))
    (testing "the last cause names it; Exception and RuntimeException are left out"
      (is (= "Execution error (IllegalStateException) at (REPL:1).\ninner\n"
             (message [{:type 'clojure.lang.ExceptionInfo :message "outer" :data {}} {:type 'java.lang.IllegalStateException :message "inner"}])))
      (is (= "Execution error at (REPL:1).\nplain\n" (message [{:type 'java.lang.Exception :message "plain"}])))
      (is (= "Execution error (NullPointerException) at (REPL:1).\nnull\n" (message [{:type 'java.lang.NullPointerException}]))))
    (testing "a spec error is the explanation the program printed, at its caller"
      (is (= "Execution error - invalid arguments to user/f at (a.clj:7).\n\"a\" - failed: int? at: [:n]\n"
             (first (report [{:type 'clojure.lang.ExceptionInfo :message "no"
                              :data {:clojure.spec.alpha/problems [{}] :clojure.spec.alpha/fn 'user/f
                                     :clojure.spec.test.alpha/caller {:file "a.clj" :line 7}}}]
                            "\"a\" - failed: int? at: [:n]\n")))))
    (is (= [:clojure.main/message :clojure.main/triage :clojure.main/trace]
           (vec (keys (second (report [{:type 'java.lang.Exception}] nil))))))))

(deftest where-an-error-report-goes
  (is (= "file" (clj/report-target nil "" {})))
  (is (= "none" (clj/report-target nil "" {"COHOST_MAIN_REPORT" "none"})))
  (is (= "stderr" (clj/report-target nil "a=b\nclojure.main.report=stderr" {"COHOST_MAIN_REPORT" "none"})))
  (is (= "file" (clj/report-target "file" "clojure.main.report=stderr" {"COHOST_MAIN_REPORT" "none"}))))
