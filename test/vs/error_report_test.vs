(ns vs.error-report-test
  "The error that ends a program is never silent: vs.cohost.report frames its report on stderr for the front, and says it
   in its own words when it cannot make one."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.cohost.report :as report]
            [vs.main.clj :as clj]))

(defn- said [make t] (with-out-str (binding [*err* *out*] (report/say! make t))))

(deftest an-error-whose-report-fails-is-said
  ;; MEASURED before (2026-12-25): `vs -M -e '(/ 1 0)'` exited 1 with an empty stderr
  (let [s (said (fn [_] (throw (ex-info "no room" {}))) (ex-info "kept words" {:a 1}))]
    (is (str/includes? s "ExceptionInfo: kept words"))
    (is (str/includes? s "no error report: no room"))
    (is (= [nil s] (clj/report-take s)))))

(deftest the-front-reads-what-the-program-frames
  (is (= [report/opens report/closes] [clj/report-opens clj/report-closes]))
  (let [[now held] (clj/report-split (str "own output\n" (said report/report-text (ex-info "kept words" {:a 1}))))
        [text more] (clj/report-take held)]
    (is (= ["own output\n" ""] [now more]))
    (is (str/ends-with? (first (clj/error-report text)) "kept words\n")))
  ;; an error whose message is itself a frame
  (let [m (str report/opens "{:trace 1}" report/closes)
        [now held] (clj/report-split (said report/report-text (ex-info m {})))]
    (is (= "" now))
    (is (str/includes? (first (clj/error-report (first (clj/report-take held)))) m))))
