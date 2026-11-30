(ns host-lower-test
  "Phase 1 F3/F4: the lowering helper. In-memory is the default (vs test
   venue). A host path is taken only when a handle says so."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.host.lower :as lower]))

(deftest parse-served
  (is (= #{} (lower/parse-served nil)))
  (is (= #{} (lower/parse-served "")))
  (is (= #{:opfs :fetch} (lower/parse-served "opfs,fetch")))
  (is (= #{:kv :random} (lower/parse-served " kv , random "))))

(deftest serves-with-override
  (is (true? (lower/serves? :opfs #{:opfs :fs})))
  (is (false? (lower/serves? :net #{:opfs}))))

(deftest backend-defaults-to-memory
  (is (= :memory (lower/backend {})))
  (is (= :stub (lower/backend {:backend :stub})))
  (is (= :host (lower/backend {:backend :host}))))

(deftest memory-never-lowers
  (is (false? (lower/lower? {} :kv)))
  (is (false? (lower/lower? {:backend :memory} :opfs)))
  (is (false? (lower/lower-fs? {:backend :memory}))))

(deftest stub-always-lowers
  (is (true? (lower/lower? {:backend :stub} :kv)))
  (is (true? (lower/lower-fs? {:backend :stub}))))

(deftest host-lowers-only-when-served
  (is (true? (lower/lower? {:backend :host :served #{:kv}} :kv)))
  (is (false? (lower/lower? {:backend :host :served #{:kv}} :fetch)))
  (is (true? (lower/lower-fs? {:backend :host :served #{:opfs}})))
  (is (true? (lower/lower-fs? {:backend :host :served #{:fs}})))
  (is (false? (lower/lower-fs? {:backend :host :served #{:timer}}))))

(deftest inherit-copies-lowering-keys
  (let [child (lower/inherit {:backend :stub :ops {:x 1} :served #{:kv} :fd 3 :resource "r" :family :fs}
                             {:segs ["a"]})]
    (is (= :stub (:backend child)))
    (is (= 3 (:fd child)))
    (is (= "r" (:resource child)))
    (is (= ["a"] (:segs child)))
    (is (= #{:kv} (:served child)))))

(deftest preview1-fd-and-resource
  (is (nil? (lower/preview1-fd {})))
  (is (= 4 (lower/preview1-fd {:fd 4})))
  (is (= "res-1" (lower/resource {:resource "res-1"}))))

(deftest stub-call
  (let [h {:backend :stub :ops {:kv-get (fn [k] (if (= k "a") 1 nil))}}]
    (is (= 1 (lower/call h :kv-get ["a"])))
    (is (nil? (lower/call h :kv-get ["b"])))))

(deftest stub-call-missing-op-uses-section-1-4-shape
  (let [d (try (lower/call {:backend :stub :ops {}} :kv-get ["x"])
               :no-throw
               (catch :default e (ex-data e)))]
    (is (= "vs.host" (:capability d)))
    (is (= "not-served" (:code d)))))
