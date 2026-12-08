(ns vs-fetch-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.fetch :as http]))

;; the two pure halves around the bridge (a test run has no :fetch host; test/hosts drives the bridge itself)

(deftest request-of
  (testing "a map body is sent as JSON with its content-type"
    (let [[u init] (http/request-of "https://x.test/token" {:method "POST" :body {:code "c" :grant_type "g"}})]
      (is (= "https://x.test/token" u))
      (is (= "POST" (:method init)))
      (is (= {"content-type" "application/json"} (:headers init)))
      (is (= "{\"code\":\"c\",\"grant_type\":\"g\"}" (:body init)))))
  (testing "a named content-type is kept; a string body is sent as it is"
    (let [[_ init] (http/request-of "u" {:body {:a 1} :headers {"Content-Type" "application/x-www-form-urlencoded"}})]
      (is (= {"Content-Type" "application/x-www-form-urlencoded"} (:headers init))))
    (let [[_ init] (http/request-of "u" {:method "PUT" :body "raw" :headers {"content-type" "application/json"}})]
      (is (= "raw" (:body init)))
      (is (= "PUT" (:method init)))))
  (testing "GET with no body; :as :b64 passes to the bridge"
    (let [[_ init] (http/request-of "u" {})]
      (is (= "GET" (:method init)))
      (is (not (contains? init :body))))
    (is (= :b64 (:as (second (http/request-of "u" {:as :b64})))))))

(deftest response-of
  (testing ":as :json parses the body, keyword keys; :ok? is 2xx"
    (is (= {:status 200 :ok? true :headers {"a" "b"} :body {:access_token "t"}}
           (http/response-of "u" {:as :json} {:status 200 :headers {"a" "b"} :body "{\"access_token\":\"t\"}"}))))
  (testing ":throw? false answers a failure; the default throws"
    (is (= {:status 401 :ok? false :headers {} :body "no"}
           (http/response-of "u" {:throw? false} {:status 401 :body "no"})))
    (is (thrown? Exception (http/response-of "u" {} {:status 401 :body "no"})))
    (is (= 0 (:status (http/response-of "u" {:throw? false} {:error "refused"}))))
    (is (thrown? Exception (http/response-of "u" {} {:error "refused"}))))
  (testing "a body that is not JSON reads nil under :as :json"
    (is (nil? (:body (http/response-of "u" {:as :json :throw? false} {:status 502 :body "<html>"}))))))
