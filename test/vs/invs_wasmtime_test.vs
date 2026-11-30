;; vs-test-timeout: 600
(ns invs-wasmtime-test
  "W7-C PREP (close-out item 12; IMPL-PLAN §3.7, §5 W7-C): two execution points of 'one jar, three
   execution points' — in-VS (the in-guest runner) and wasmtime — on the SAME miniature jar
   (//src/mini:mini.core, packed by build-jar/pack-jar from the miniature lockfile), with the jar's
   META-INF/vs/caps.edn grant enforced at both. VS cannot spawn wasmtime, so the wasmtime point's run is a
   receipt (test-fixtures/build/w7-invs/RECEIPT.edn, recorded on the box by running the argv
   toolchain/invs-wasmtime.vs printed); this test ties the receipt to the jar by sha256, re-derives the
   argv in-VS, and asserts: identical output at both points, and the same out-of-grant capability refused
   by name at both."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.invs-fixture :as fx]
            [vs.toolchain.invs-runner :as run]
            [vs.toolchain.sha256 :as sha]))

(defn- thrown [f] (try (f) nil (catch :default e e)))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(defn- slurp-try [a c]
  (try (slurp a) (catch :default e (slurp c))))

(def mini-lock
  (model/read-lock (slurp-try "test-fixtures/build/mini/bazel.lock.edn"
                              "/test-fixtures/build/mini/bazel.lock.edn")))

(def receipt
  (read-string (slurp-try "test-fixtures/build/w7-invs/RECEIPT.edn"
                          "/test-fixtures/build/w7-invs/RECEIPT.edn")))

(def good-jar (fx/mini-jar mini-lock fx/print-42-leg))
(def sockets-jar (fx/mini-jar mini-lock fx/sockets-leg))
(def manifest-vs (get-in mini-lock [:caps fx/label :vs]))

(deftest receipt-is-this-jar
  (testing "the wasmtime receipt ran exactly the jars this test packs (deterministic pack, by sha256)"
    (is (= (sha/hex good-jar) (get-in receipt [:admitted :jar-sha256])))
    (is (= (sha/hex fx/print-42-leg) (get-in receipt [:admitted :leg-sha256])))
    (is (= (sha/hex sockets-jar) (get-in receipt [:refused :jar-sha256])))
    (is (= (sha/hex fx/sockets-leg) (get-in receipt [:refused :leg-sha256])))))

(deftest wasmtime-argv-is-the-caps-edn-grant
  (let [p (run/wasmtime-plan good-jar :vs "mini.core.vs.wasm" {})
        argv (:argv p)]
    (testing "the in-VS planner derives the argv the receipt ran"
      (is (= (get-in receipt [:admitted :argv]) argv)))
    (testing "grant = caps.edn :vs set; the leg's reach is its mapped imports (fd_write)"
      (is (= manifest-vs (:grant p)))
      (is (= #{"wasi:io/streams" "wasi:filesystem/types" "wasi:cli/stdout" "wasi:cli/stderr"} (:reach p))))
    (testing "families outside caps.edn are switched off in wasmtime's own WASI config"
      (is (some (fn [x] (= x "tcp=n")) argv))
      (is (some (fn [x] (= x "udp=n")) argv))
      (is (some (fn [x] (= x "inherit-network=n")) argv))
      (is (some (fn [x] (= x "allow-ip-name-lookup=n")) argv))
      (is (some (fn [x] (= x "http=n")) argv))
      (is (some (fn [x] (= x "keyvalue=n")) argv))
      (is (some (fn [x] (= x "inherit-stdout=y")) argv))
      (is (= "mini.core.vs.wasm" (last argv))))))

(deftest identical-output-at-both-points
  (testing "in-VS run of the same jar's leg prints what wasmtime printed"
    (let [r (run/run-jar! good-jar :vs "_start" {})]
      (is (= "42\n" (:stdout r)))
      (is (= (get-in receipt [:admitted :stdout]) (:stdout r)))
      (is (= [] (:results r)))
      (is (= 0 (get-in receipt [:admitted :exit])))
      (is (= :vs-interp-standin (:engine r)))))
  (roots/bind-roots! nil))

(deftest same-out-of-grant-capability-refused-by-name-at-both-points
  (testing "sock_send reaches wasi:sockets/tcp and udp; neither is in mini.core's caps.edn"
    (is (not (contains? manifest-vs "wasi:sockets/tcp")))
    (is (not (contains? manifest-vs "wasi:sockets/udp"))))
  (let [e1 (thrown (fn [] (run/instantiate! sockets-jar :vs {})))
        d1 (ex-data e1)
        e2 (thrown (fn [] (run/wasmtime-plan sockets-jar :vs "mini.core.vs.wasm" {})))
        d2 (ex-data e2)]
    (testing "in-VS: refused at instantiation, by Phase 1 check-world!, naming wasi:sockets/tcp"
      (is (= :invs-runner/refused (:type d1)))
      (is (= :check-world! (:via d1)))
      (is (= "wasi:sockets/tcp" (:capability d1)))
      (is (has-sub (ex-message e1) "wasi:sockets/tcp"))
      (is (nil? cap/*roots*)))
    (testing "wasmtime point: the same refusal, the same name, no argv"
      (is (= :invs-runner/refused (:type d2)))
      (is (= (:capability d1) (:capability d2)))
      (is (= (ex-message e1) (ex-message e2))))
    (testing "the receipt: the CLI refused that capability by name and started no wasmtime"
      (is (= (:capability d1) (get-in receipt [:refused :capability])))
      (is (= 1 (get-in receipt [:refused :exit])))
      (is (nil? (get-in receipt [:refused :argv])))
      (is (has-sub (get-in receipt [:refused :line]) (str "REFUSED " (:capability d1)))))
    (testing "shared-runtime ruling (6279f59c): every extra capability, each import reaching it, the digest"
      (is (= {"wasi:sockets/tcp" ["wasi_snapshot_preview1/sock_send"]
              "wasi:sockets/udp" ["wasi_snapshot_preview1/sock_send"]}
             (:extras d1)))
      (is (= (sha/hex fx/sockets-leg) (:digest d1)))
      (is (has-sub (ex-message e1) (sha/hex fx/sockets-leg)))))
  (testing "baseline: the same leg under bare wasmtime (no admission) instantiates and runs — so the
            refusal is the caps.edn grant's, not wasmtime lacking the import"
    (is (= 0 (get-in receipt [:ungated :exit])))
    (is (= "42\n" (get-in receipt [:ungated :stdout])))))

(deftest policy-narrowing-is-the-same-at-both-points
  (testing "manifest ∩ local policy without wasi:cli/stdout refuses at both points by the same name"
    (let [pol (disj manifest-vs "wasi:cli/stdout")
          d1 (ex-data (thrown (fn [] (run/instantiate! good-jar :vs {:policy pol}))))
          d2 (ex-data (thrown (fn [] (run/wasmtime-plan good-jar :vs "x.wasm" {:policy pol}))))]
      (is (= "wasi:cli/stdout" (:capability d1)))
      (is (= (:capability d1) (:capability d2))))))
