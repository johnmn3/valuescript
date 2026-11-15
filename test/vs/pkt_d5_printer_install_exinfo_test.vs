(ns pkt-d5-printer-install-exinfo-test
  "UP1 literals + printer work: a program that makes an ex-info — and holds no other object: no Java spelling, no
   catch, no defrecord — carries the Throwable printer: ex-info/2 is vs.core's row prog--ex-info--2 (boot.wat
   $st_resolve, step (0b) before program-runtime.wat's ground row prog:ex-info/2), which installs it, as ex-info/3 does."
  (:require [clojure.test :refer [deftest is]]))

(deftest an-ex-info-prints-as-clojure-prints-one
  (is (= "#error {\n :cause \"boom\"\n :data {:a 1}\n :via\n [{:type clojure.lang.ExceptionInfo\n   :message \"boom\"\n   :data {:a 1}}]\n :trace\n []}"
         (pr-str (ex-info "boom" {:a 1}))))
  (is (= "[1 #error {\n :cause \"m\"\n :data {}\n :via\n [{:type clojure.lang.ExceptionInfo\n   :message \"m\"\n   :data {}}]\n :trace\n []}]"
         (pr-str [1 (ex-info "m" nil)])))
  (is (= {:a 1} (ex-data (ex-info "boom" {:a 1}))))
  (is (= "boom" (ex-message (ex-info "boom" {:a 1} (ex-info "root" {}))))))
