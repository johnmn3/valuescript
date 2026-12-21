;; THE WALK'S REST ARMS (vs.toolchain.records va-late-definer): a rest arm `\x01va<ns>/<name>` that no K row covers is
;; a late body only of a request other than its own. In its own request it stays with its form's records, the metadata
;; its def wrote among them: a defmacro's `:macro`. Cut from them, every macro `(defcore)` writes in eve.host lost its
;; `:macro` in the records, and a program on eve's served stream compiled `(double x)` as a call (`RUN-TRIP form …
;; eve.host/double`, host smoke's fetch_on_miss, 2026-12-21).
(ns records-va-walk-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.records :as records]))

(def va-double (str (char 1) "vaeve.host/double"))

(deftest a-rest-arm-in-its-own-request-stays-with-its-form
  (testing "the V row of the arm's own request names no late definer"
    (is (nil? (records/va-late-definer {"vaeve.host/double" 5} va-double 5)))))

(deftest a-rest-arm-emitted-later-is-its-definer's-late-body
  (testing "the V row of an earlier request is the definer"
    (is (= 3 (records/va-late-definer {"vaeve.host/double" 3} va-double 5)))))

(deftest a-rest-arm-no-v-row-names
  (testing "no V row of the arm: no definer"
    (is (nil? (records/va-late-definer {"vaeve.host/long" 3} va-double 5)))))
