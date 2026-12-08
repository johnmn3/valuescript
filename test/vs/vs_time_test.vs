(ns vs-time-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.time :as t]))

;; expected values: Python's datetime in UTC (2026-12-08), and the JDK's 1234567890123 = 2009-02-13T23:31:30.123Z
;; (test/vs/pkt_a6c_time_test.vs)

(deftest instants
  (testing "epoch millis, inst and ISO text name the same instant"
    (is (= 1234567890123 (t/to-epoch-millis 1234567890123)))
    (is (= 1234567890123 (t/to-epoch-millis #inst "2009-02-13T23:31:30.123Z")))
    (is (= 1234567890123 (t/to-epoch-millis "2009-02-13T23:31:30.123Z")))
    (is (= 1709208000000 (t/parse-iso "2024-02-29T12:00:00Z")))
    (is (= 951868800000 (t/parse-iso "2000-03-01")))
    (is (= -2208988800000 (t/parse-iso "1900-01-01T00:00:00Z")))
    (is (= 1796711405000 (t/parse-iso "2026-12-08T06:30:05Z"))))
  (testing "seconds are floored"
    (is (= 1234567890 (t/to-epoch-seconds 1234567890123)))
    (is (= -1 (t/to-epoch-seconds -1)))
    (is (= 1234567890000 (t/from-epoch-seconds 1234567890)))
    (is (= 1234567950123 (t/plus-seconds 1234567890123 60))))
  (testing "the clock is past 2026-01-01"
    (is (< 1767225600000 (t/now)))))

(deftest formatting
  (is (= "1970-01-01T00:00:00.000Z" (t/to-iso 0)))
  (is (= "2009-02-13T23:31:30.123Z" (t/to-iso 1234567890123)))
  (is (= "1969-12-31T23:59:59.999Z" (t/to-iso -1)))
  (is (= "1900-01-01T00:00:00.000Z" (t/to-iso -2208988800000)))
  (is (= "2024-02-29T12:00:00.000Z" (t/to-iso 1709208000000)))
  (testing "SigV4's amz-date and date stamp (vs.net.s3-sign's -format-amz-date)"
    (is (= "20261208T063005Z" (t/format 1796711405000 "YYYYMMDDTHHmmssZ")))
    (is (= "20261208" (t/format "2026-12-08T06:30:05Z" "yyyyMMdd"))))
  (testing "a pattern character that is no token is itself"
    (is (= "d=13/02/2009 at 23h" (t/format 1234567890123 "d=dd/MM/YYYY at HHh")))))
