(ns vs-json-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.json :as json]))

(deftest parse
  (testing "objects keyword-keyed, arrays vectors, integral numbers longs"
    (is (= {:status "pending" :domain-id "d1" :n 3} (json/parse "{\"status\":\"pending\",\"domain-id\":\"d1\",\"n\":3}")))
    (is (= ["a" "b"] (json/parse "[\"a\",\"b\"]")))
    (is (= 1700000000 (json/parse "1700000000")))
    (is (= "1700000000" (str (json/parse "1700000000"))))
    (is (= {:exp 1700000000 :sub "u1"} (json/parse "{\"exp\":1700000000,\"sub\":\"u1\"}")))
    (is (= 1.5 (json/parse "1.5")))
    (is (= {:a [1 {:b nil}] :t true} (json/parse "{\"a\":[1,{\"b\":null}],\"t\":true}"))))
  (testing ":keywordize? false keeps string keys"
    (is (= {"k" 1} (json/parse "{\"k\":1}" {:keywordize? false}))))
  (testing "malformed text throws; parse-or-nil answers nil"
    (is (thrown? Exception (json/parse "{\"a\":")))
    (is (nil? (json/parse-or-nil "{\"a\":")))
    (is (nil? (json/parse-or-nil "")))
    (is (nil? (json/parse-or-nil nil)))
    (is (= {:a 1} (json/parse-or-nil "{\"a\":1}")))))

(deftest stringify
  (is (= "{\"status\":\"pending\"}" (json/stringify {:status "pending"})))
  (is (= "[1,\"x\",null,true]" (json/stringify [1 "x" nil true])))
  (is (= "1700000000" (json/stringify 1700000000)))
  (testing "round trip"
    (let [v {:user-id "u" :scopes ["read" "write"] :iat 1765170000}]
      (is (= v (json/parse (json/stringify v))))
      (is (= v (json/read-str (json/write-str v)))))))
