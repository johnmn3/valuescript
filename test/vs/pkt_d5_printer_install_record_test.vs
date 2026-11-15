(ns pkt-d5-printer-install-record-test
  "UP1 literals + printer work: a program whose only object is a record — no Java spelling, no catch, no ex-info —
   carries the record printer: defrecord installs it (macros.vs defrecord-core → core.vs prog-h-pr-install!)."
  (:require [clojure.test :refer [deftest is]]))

(defrecord R [a b])

(deftest a-record-prints-as-clojure-prints-it
  (is (= "#pkt_d5_printer_install_record_test.R{:a 1, :b 2}" (pr-str (->R 1 2))))
  (is (= "[#pkt_d5_printer_install_record_test.R{:a 1, :b [2]}]" (pr-str [(->R 1 [2])])))
  (is (= "#pkt_d5_printer_install_record_test.R{:a 1, ...}" (binding [*print-length* 1] (pr-str (->R 1 2)))))
  (is (= "[#pkt_d5_printer_install_record_test.R# 3]" (binding [*print-level* 1] (pr-str [(->R 1 2) 3])))))
