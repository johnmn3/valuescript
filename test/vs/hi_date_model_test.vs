;; work: L15 host-interop · constraint: C14, gap G16
;; The date model is Java's: java.util.Date, #inst, java.text.SimpleDateFormat, java.util.GregorianCalendar (the shims
;; vs/src/java/util/Date.vs, java/text/SimpleDateFormat.vs, java/util/GregorianCalendar.vs). 2026-10-11T00:00:00Z is
;; 1791676800000 (the first-round plan's 1760140800000 is 2025-10-11). The #inst-only half is
;; test-xfail/host-interop/hi_inst_literal_test.vs (it needs the launcher's java_scan change).
(ns hi-date-model-test
  "L15 C14: the Java date classes."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c14-java-util-date-model
  (java.util.TimeZone/setDefault (java.util.TimeZone/getTimeZone "UTC"))
  (is (= 1791676800000 (.getTime (java.util.Date. 1791676800000))))
  (is (= "#inst \"1970-01-01T00:00:00.000-00:00\"" (pr-str (java.util.Date. 0))))
  (is (= 1791676800000 (.getTime (.getTime (java.util.GregorianCalendar. 2026 9 11)))))
  (is (= 125 (.getYear (java.util.Date. 1760140800000)))))

(deftest hi-c14-simple-date-format-utc
  (let [f (java.text.SimpleDateFormat. "yyyy-MM-dd")]
    (.setTimeZone f (java.util.TimeZone/getTimeZone "UTC"))
    (is (= "2026-10-11" (.format f (java.util.Date. 1791676800000))))
    (is (= 1791676800000 (.getTime (.parse f "2026-10-11"))))))
