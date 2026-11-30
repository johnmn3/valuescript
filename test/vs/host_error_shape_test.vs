(ns host-error-shape-test
  "Phase 1 section 1.4: the host error shape is implemented once on the
   vs.host answer path (via vs.host.err/raise)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.host :as host]))

(defn- thrown-data [f]
  (try (f) :no-throw (catch :default e (ex-data e))))

(defn- thrown-msg [f]
  (try (f) :no-throw (catch :default e (ex-message e))))

(deftest raise-is-the-one-host-bridge-throw
  (testing "raise always carries capability, interface, and code"
    (let [d (thrown-data (fn [] (host/raise "boom" "wasi:filesystem/types"
                                           "wasi:filesystem/types" "no-entry")))]
      (is (= "wasi:filesystem/types" (:capability d)))
      (is (= "wasi:filesystem/types" (:interface d)))
      (is (= "no-entry" (:code d)))))
  (testing "extra keys are additive"
    (let [d (thrown-data (fn [] (host/raise "boom" "vs.host" "vs.host" "host-error"
                                           {:answer {"error" "boom"}})))]
      (is (= "vs.host" (:capability d)))
      (is (= "host-error" (:code d)))
      (is (= {"error" "boom"} (:answer d))))))

(deftest value-of-answer-path
  (testing "a successful answer is the value"
    (is (= 42 (host/value-of {"v" 42}))))
  (testing "an error answer throws the section 1.4 shape and keeps :answer"
    (let [m {"error" "fetch failed"}
          d (thrown-data (fn [] (host/value-of m)))]
      (is (= "vs.host" (:capability d)))
      (is (= "vs.host" (:interface d)))
      (is (= "host-error" (:code d)))
      (is (= m (:answer d)))
      (is (= "fetch failed" (thrown-msg (fn [] (host/value-of m)))))))
  (testing "a structured error on the message can name capability and code"
    (let [m {"error" "no such path" "capability" "wasi:filesystem/types"
             "interface" "wasi:filesystem/types" "code" "no-entry"}
          d (thrown-data (fn [] (host/value-of m)))]
      (is (= "wasi:filesystem/types" (:capability d)))
      (is (= "no-entry" (:code d)))
      (is (= m (:answer d))))))

(deftest require-family-keeps-its-message-and-gains-the-shape
  (testing "under vs test no host is served; the message is unchanged"
    (is (re-find #"no host serves op family :fetch"
                 (thrown-msg (fn [] (host/fetch "http://x/")))))
    (let [d (thrown-data (fn [] (host/fetch "http://x/")))]
      (is (= "vs.host" (:capability d)))
      (is (= "fetch" (:interface d)))
      (is (= "not-served" (:code d)))
      (is (= :fetch (:family d))))))
