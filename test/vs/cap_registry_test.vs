(ns cap-registry-test
  "The vs.cap registry freeze (wasi-capability-mapping IMPL-PLAN §1.1; W0-B):
   36 entries — 30 standard + 3 provisional + 3 extensions. The slash form
   <package>/<interface> holds only for the 33 wasi:* keys; the extensions
   are vsx:eval, vsx:threads, vsx:host (no slash), and the provisionals
   carry no :package metadata."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cap :as cap]))

(def standard-names
  "The 30 standard WASI interfaces, under their exact registry names."
  ["wasi:io/error"
   "wasi:io/streams"
   "wasi:io/poll"
   "wasi:clocks/wall-clock"
   "wasi:clocks/monotonic-clock"
   "wasi:random/random"
   "wasi:random/insecure"
   "wasi:random/insecure-seed"
   "wasi:filesystem/types"
   "wasi:filesystem/preopens"
   "wasi:sockets/network"
   "wasi:sockets/instance-network"
   "wasi:sockets/tcp"
   "wasi:sockets/tcp-create-socket"
   "wasi:sockets/udp"
   "wasi:sockets/udp-create-socket"
   "wasi:sockets/ip-name-lookup"
   "wasi:cli/environment"
   "wasi:cli/exit"
   "wasi:cli/stdin"
   "wasi:cli/stdout"
   "wasi:cli/stderr"
   "wasi:cli/terminal-input"
   "wasi:cli/terminal-output"
   "wasi:cli/terminal-stdin"
   "wasi:cli/terminal-stdout"
   "wasi:cli/terminal-stderr"
   "wasi:http/types"
   "wasi:http/outgoing-handler"
   "wasi:http/incoming-handler"])

(def provisional-names
  ["wasi:keyvalue/store"
   "wasi:messaging/messaging"
   "wasi:runtime-config/store"])

(def extension-names
  ["vsx:eval"
   "vsx:threads"
   "vsx:host"])

(deftest standard-names-present
  (testing "all 30 standard entries present under their exact names"
    (doseq [n standard-names]
      (is (contains? cap/capabilities n) (str "missing standard entry " n))
      (is (= :standard (:status (get cap/capabilities n)))
          (str n " is not :standard")))))

(deftest registry-shape
  (testing "36 entries: 30 standard, 3 provisional, 3 extensions"
    (is (= 36 (count cap/capabilities)))
    (is (= 30 (count (filter #(= :standard (:status (val %))) cap/capabilities))))
    (is (= 3 (count (filter #(= :provisional (:status (val %))) cap/capabilities))))
    (is (= 3 (count (filter #(= :extension (:status (val %))) cap/capabilities)))))
  (testing "every standard entry carries its :package and :since 0.2.0"
    (doseq [n standard-names
            :let [d (get cap/capabilities n)]]
      (is (contains? d :package) (str n " carries no :package"))
      (is (= "0.2.0" (:since d)) (str n " is not :since 0.2.0")))))

(deftest key-forms
  (testing "the slash form <package>/<interface> holds for the 33 wasi:* keys"
    (let [wasi-keys (filter #(str/starts-with? % "wasi:") (keys cap/capabilities))]
      (is (= 33 (count wasi-keys)))
      (doseq [k wasi-keys]
        (is (str/includes? k "/") (str k " has no slash form")))))
  (testing "a standard key is exactly its :package plus the interface name"
    (doseq [n standard-names
            :let [d (get cap/capabilities n)]]
      (is (str/starts-with? n (str (:package d) "/"))
          (str n " does not start with its :package"))))
  (testing "the provisionals carry no :package metadata"
    (doseq [n provisional-names]
      (is (contains? cap/capabilities n) (str "missing provisional entry " n))
      (is (= :provisional (:status (get cap/capabilities n))))
      (is (not (contains? (get cap/capabilities n) :package))
          (str n " must not carry :package"))))
  (testing "the extensions are vsx:eval, vsx:threads, vsx:host — no slash"
    (doseq [n extension-names]
      (is (contains? cap/capabilities n) (str "missing extension entry " n))
      (is (= :extension (:status (get cap/capabilities n))))
      (is (not (str/includes? n "/")) (str n " must have no slash")))))
