(ns host-interop-g16-test
  "HI-G16-01 date-now-survives (partial) — PASS-today.

  System/currentTimeMillis (WASI clock_time_get) answers plausible
  ms-since-epoch, monotonic. The js/Date.now half is retired with
  host_interop_g16_now_test.vs (L15): js/Date.now is no arm of the artifact, refused at
  analysis (L15 C1); the date model is java.util.Date (hi_date_model_test.vs)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g16-01-date-now-survives
  (testing "System/currentTimeMillis answers plausible ms-since-epoch, monotonic"
    (let [t1 (System/currentTimeMillis)]
      (Thread/sleep 50)
      (let [t2 (System/currentTimeMillis)]
        (is (pos? t1))
        (is (<= t1 t2))
        (is (> t1 1700000000000))
        (is (< t1 2000000000000))))))
