;; vs-test-timeout: 600
(ns w6-lpy-rehearsal-test
  "W6-A gate rehearsal (Coordinator 2026-11-29 10:00 PM ET): the mini :lpy unit installed and
   reloaded under the official 5-name grant with the :wait-crossing default (DP-3). Out-of-grant
   imports are refused by name. Timings use the item-10 harness (vs.toolchain.link-latency)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.build-install :as bi]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.link-latency :as ll]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.w6-lpy-rehearsal :as r]))

(defn- thrown [f] (try (f) nil (catch :default e e)))

(defn- read-wasm [p]
  (or (cas/read-file p) (cas/read-file (str "/" p))))

(deftest official-grant-is-the-five-names
  (is (= 5 (count r/official-grant)))
  (is (= #{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
           "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
         r/official-grant))
  (is (not (contains? r/official-grant "wasi:cli/environment")))
  (is (not (contains? r/official-grant "wasi:sockets/tcp"))))

(deftest wait-crossing-is-the-dp3-default
  (is (= :wait-crossing bi/default-policy))
  (is (= :wait-crossing (:default (bi/config nil nil))))
  (is (= :plan (:source (bi/config nil nil)))))

(deftest admitted-clock-leg-fits-the-grant
  (let [a (r/admit r/admitted-leg)]
    (testing "clock_res_get reaches only the two clock caps, both in the 5-name grant"
      (is (= #{"wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"} (:reach a)))
      (is (every? r/official-grant (:reach a)))
      (is (= r/official-grant (:grant a)))
      (is (= (sha/hex r/admitted-leg) (:digest a))))))

(deftest out-of-grant-import-refused-by-name
  (let [e (thrown (fn [] (r/admit r/refused-leg)))
        d (ex-data e)]
    (testing "sock_send is refused naming wasi:sockets/tcp, the first extra cap"
      (is (= :w6-lpy/refused (:type d)))
      (is (= "wasi:sockets/tcp" (:capability d)))
      (is (clojure.string/includes? (ex-message e) "wasi:sockets/tcp"))
      (is (= {"wasi:sockets/tcp" ["wasi_snapshot_preview1/sock_send"]
              "wasi:sockets/udp" ["wasi_snapshot_preview1/sock_send"]}
             (:extras d)))
      (is (contains? (:outside d) "wasi:sockets/tcp"))
      (is (contains? (:outside d) "wasi:sockets/udp"))
      (is (= (sha/hex r/refused-leg) (:digest d))))))

(deftest refused-leg-is-never-installed
  (let [e (thrown (fn [] (r/install-lpy (r/mini-graph) r/refused-leg)))]
    (is (= :w6-lpy/refused (:type (ex-data e))))
    (is (= "wasi:sockets/tcp" (:capability (ex-data e))))))

(deftest install-and-reload-under-wait-crossing
  (let [r (r/install-lpy (r/mini-graph) r/admitted-leg)
        ev (r/wait-crossing-eval (:state r) (:graph r))]
    (testing "exactly the :lpy unit is installed; exactly its VS dependent is reloaded"
      (is (= ['mini.paths] (:install r)))
      (is (= ['mini.app] (:reload r)))
      (is (= :lpy (get-in (:graph r) [:units 'mini.paths :sister])))
      (is (= r/official-grant (get-in (:graph r) [:units 'mini.paths :grant])))
      (is (= r/runtime-pin (get-in (:graph r) [:units 'mini.paths :tool :digest]))))
    (testing "a crossing eval under the default reloads first, no stale note"
      (is (= :wait-crossing (:policy ev)))
      (is (= ['mini.app] (:reload-first (:decision ev))))
      (is (= [] (:notes (:decision ev)))))
    (testing "action-log proof: the unrelated namespace is never touched"
      (is (= #{'mini.paths 'mini.app} (:touched ev)))
      (is (not (contains? (:touched ev) 'mini.unused))))))

(deftest item-10-measure-of-lpy-wait-crossing
  (let [m (r/measure 40)
        v (:verdict m)]
    (testing "40 admit+install+:wait-crossing reloads, all right, under the item-10 bar"
      (is (= 40 (:n v)))
      (is (= 40 (:right v)))
      (is (zero? (:bad v)))
      (is (:green v))
      (is (clojure.string/includes? (:line v) "GREEN"))
      (is (clojure.string/includes? (:stat m) "lpy-wait-crossing"))
      (is (<= (:p95 v) (* 1000 (:p95-ms ll/bar))))
      (is (< (:max v) (* 1000 (:max-ms ll/bar)))))))

(deftest narrowed-runtime-pin-fits-the-grant-when-present
  (let [wasm (read-wasm r/runtime-path)]
    (if (nil? wasm)
      (testing "blob not on this machine: the pin is still the recorded sha"
        (is (= 64 (count r/runtime-pin))))
      (let [hex (sha/hex wasm)
            pm (proof/prove-module! wasm)]
        (testing "the blob on disk is the pinned narrowed runtime; ceiling ⊆ 5-name grant"
          (is (= r/runtime-pin hex))
          (is (every? r/official-grant (:proven pm)))
          (is (not (contains? (:proven pm) "wasi:cli/environment")))
          (is (empty? (:unknown pm))))))))
