(ns meter-test
  "L18 M6 — vs.meter: the gas and network meters a Worker meters its requests with, native maps (the port of
   vs.sandbox-meter's GasMeter / NetworkMeter off JavaScript objects). Pure functions: a meter in, the next meter out."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.meter :as m]))

(deftest gas-bridge-charges
  (let [g (-> (m/gas-meter 1000)
              (m/gas-set-active-cid ":work")
              (m/gas-charge-bridge "fetch_subrequest" 10)
              (m/gas-charge-bridge "burn_iter" 5)
              (m/gas-charge-bridge "burn_iter" 5))
        r (m/gas-report g)]
    (testing "the total, the call count and the per-function split"
      (is (= 20 (get r "bridge")))
      (is (= 20 (get r "total")))
      (is (= 3 (get r "bridgeCalls")))
      (is (= {"fetch_subrequest" 10 "burn_iter" 10} (get r "byFunction"))))
    (testing "the active CID gets the gas too"
      (is (= {":work" 20} (get r "byCid")))
      (is (= 20 (m/gas-of-cid g ":work")))
      (is (= 0 (m/gas-of-cid g ":other"))))
    (testing "with no active CID only the totals move"
      (let [g2 (m/gas-charge-bridge (m/gas-meter 1000) "x" 3)]
        (is (= {} (get (m/gas-report g2) "byCid")))
        (is (= {"x" 3} (get (m/gas-report g2) "byFunction")))))
    (testing "an empty or nil CID clears the active one"
      (is (nil? (:active-cid (m/gas-set-active-cid g ""))))
      (is (nil? (:active-cid (m/gas-set-active-cid g nil)))))))

(deftest gas-table-charges
  (testing "charge: the table's weight times times; an unknown op costs nothing and records nothing"
    (let [g (-> (m/gas-meter 1000) (m/gas-charge "swap!") (m/gas-charge "get" 4) (m/gas-charge "no-such-op" 9))]
      (is (= 32 (get (m/gas-report g) "bridge")))
      (is (= 2 (get (m/gas-report g) "bridgeCalls")))
      (is (= {"swap!" 20 "get" 12} (get (m/gas-report g) "byFunction")))))
  (testing "charge-with: an explicit weight, only when cost and times are positive"
    (let [g (-> (m/gas-meter 1000) (m/gas-charge-with "w" 7 3) (m/gas-charge-with "w" 0) (m/gas-charge-with "w" 5 0))]
      (is (= 21 (get (m/gas-report g) "bridge")))
      (is (= 1 (get (m/gas-report g) "bridgeCalls"))))))

(deftest gas-interpreter-and-limit
  (let [g (-> (m/gas-meter 25000) m/gas-tick-interpreter m/gas-tick-interpreter)]
    (is (= 20000 (m/gas-interpreter-gas g)))
    (is (= 20000 (m/gas-total g)))
    (is (false? (m/gas-exhausted? g)))
    (is (= g (m/gas-check! g)))
    (let [g2 (m/gas-charge-bridge g "x" 5000)]
      (is (true? (m/gas-exhausted? g2)))
      (is (= "GasExhausted"
             (try (m/gas-check! g2) nil
                  (catch Exception e (:vs-type (ex-data e)))))))))

(deftest gas-poison-and-reset
  (testing "a charge that is not a finite number is dropped: one bad request does not poison the counters"
    (let [g (-> (m/gas-meter 1000) (m/gas-charge-bridge "burn_iter" ##NaN) (m/gas-charge-bridge "burn_iter" 4))]
      (is (= 4 (get (m/gas-report g) "bridge")))
      (is (= 1 (get (m/gas-report g) "bridgeCalls"))))
    (let [g (m/gas-charge-bridge (m/gas-meter 1000) "x" (/ 1 0.0))]
      (is (= 0 (get (m/gas-report g) "bridge")))))
  (testing "reset zeroes the bridge counters and keeps the interrupt count, the limit and the active CID"
    (let [g  (-> (m/gas-meter 1000) (m/gas-set-active-cid ":a") m/gas-tick-interpreter (m/gas-charge-bridge "x" 3) m/gas-reset)
          r  (m/gas-report g)]
      (is (= 0 (get r "bridge")))
      (is (= 0 (get r "bridgeCalls")))
      (is (= {} (get r "byFunction")))
      (is (= {} (get r "byCid")))
      (is (= 1 (get r "interruptCount")))
      (is (= 1000 (get r "limit")))
      (is (= ":a" (:active-cid g))))))

(deftest network-attribution
  (let [n (-> (m/net-meter)
              (m/net-record-in 300 {:cid ":health" :peer "client:US:IAD" :request true})
              (m/net-record-out 120 {:cid ":health" :peer "client:US:IAD" :request true})
              (m/net-record-out 50 {:cid ":fan" :peer "broker.example"}))
        r (m/net-report n)]
    (is (= 300 (get r "bytesIn")))
    (is (= 170 (get r "bytesOut")))
    (is (= 1 (get r "requestsIn")))
    (is (= 1 (get r "requestsOut")))
    (testing "the CID slot: bytes each way and the request counts"
      (is (= {"in" 300 "out" 120 "reqIn" 1 "reqOut" 1} (get (get r "byCid") ":health")))
      (is (= {"in" 0 "out" 50 "reqIn" 0 "reqOut" 0} (get (get r "byCid") ":fan"))))
    (testing "the peer slot: bytes each way"
      (is (= {"in" 300 "out" 120} (get (get r "byPeer") "client:US:IAD")))
      (is (= {"in" 0 "out" 50} (get (get r "byPeer") "broker.example"))))))

(deftest network-defaults-and-reset
  (testing "a record with no :cid is attributed to the active CID; an empty CID or peer is not attributed"
    (let [n (-> (m/net-meter) (m/net-set-active-cid ":snapshot") (m/net-record-in 10) (m/net-record-in 5 {:cid "" :peer ""}))
          r (m/net-report n)]
      (is (= 15 (get r "bytesIn")))
      (is (= {"in" 10 "out" 0 "reqIn" 0 "reqOut" 0} (get (get r "byCid") ":snapshot")))
      (is (= {} (get r "byPeer")))))
  (testing "a byte count that is not a number counts 0"
    (is (= 0 (get (m/net-report (m/net-record-in (m/net-meter) ##NaN {:cid ":a"})) "bytesIn"))))
  (testing "reset zeroes every counter and keeps the active CID"
    (let [n (-> (m/net-meter) (m/net-set-active-cid ":a") (m/net-record-in 10 {:peer "p" :request true}) m/net-reset)
          r (m/net-report n)]
      (is (= 0 (get r "bytesIn")))
      (is (= 0 (get r "requestsIn")))
      (is (= {} (get r "byCid")))
      (is (= {} (get r "byPeer")))
      (is (= ":a" (:active-cid n))))))

(deftest meters-are-values
  (testing "charging a meter does not change it"
    (let [g (m/gas-meter 100) g2 (m/gas-charge-bridge g "x" 1)]
      (is (= 0 (:bridge-gas g)))
      (is (= 1 (:bridge-gas g2))))))
