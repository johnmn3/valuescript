;; vs-test-timeout: 600
(ns invs-jvm-test
  "W7-C PREP (IMPL-PLAN §3.7, §5 W7-C): the third execution point of 'one jar, three execution
   points' — JVM+endive JIT (claude/bazel-w7-jvm-runner @ d5b6daf7b7, folded) — on the SAME miniature
   jar as the in-VS and wasmtime points (//src/mini:mini.core, packed by build-jar/pack-jar), with the
   jar's META-INF/vs/caps.edn grant enforced at all three. VS cannot spawn a JVM, so the JVM point's
   run is a receipt (test-fixtures/build/w7-invs/RECEIPT-jvm.edn, recorded on the box by running the
   argv toolchain/invs-jvm.vs printed); this test ties the receipt to the jar by sha256, re-derives
   the argv in-VS, and asserts: identical output at all three points, and the same out-of-grant
   capability refused by name at all three."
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

(def receipt-wt
  (read-string (slurp-try "test-fixtures/build/w7-invs/RECEIPT.edn"
                          "/test-fixtures/build/w7-invs/RECEIPT.edn")))

(def receipt
  (read-string (slurp-try "test-fixtures/build/w7-invs/RECEIPT-jvm.edn"
                          "/test-fixtures/build/w7-invs/RECEIPT-jvm.edn")))

(def good-jar (fx/mini-jar mini-lock fx/print-42-leg))
(def sockets-jar (fx/mini-jar mini-lock fx/sockets-leg))
(def manifest-vs (get-in mini-lock [:caps fx/label :vs]))

(def good-jar-path "../../test-fixtures/build/w7-invs/mini-core-print-42.jar")
(def sockets-jar-path "../../test-fixtures/build/w7-invs/mini-core-sockets.jar")
(def cache-path "jit-cache")

(deftest receipt-is-this-jar
  (testing "the JVM receipt ran exactly the jars this test packs (deterministic pack, by sha256)"
    (is (= (sha/hex good-jar) (get-in receipt [:admitted :jar-sha256])))
    (is (= (sha/hex fx/print-42-leg) (get-in receipt [:admitted :leg-sha256])))
    (is (= (sha/hex sockets-jar) (get-in receipt [:refused :jar-sha256])))
    (is (= (sha/hex fx/sockets-leg) (get-in receipt [:refused :leg-sha256])))))

(deftest jvm-argv-is-the-caps-edn-grant
  (let [p (run/jvm-plan good-jar :vs good-jar-path {:cache cache-path})
        argv (:argv p)]
    (testing "the in-VS planner derives the argv the receipt ran"
      (is (= (get-in receipt [:admitted :argv]) argv)))
    (testing "grant = caps.edn :vs set; the leg's reach is its mapped imports (fd_write)"
      (is (= manifest-vs (:grant p)))
      (is (= #{"wasi:io/streams" "wasi:filesystem/types" "wasi:cli/stdout" "wasi:cli/stderr"} (:reach p))))
    (testing "the argv is clojure -M:endive-jit of this jar, with --run-export _start"
      (is (= "clojure" (first argv)))
      (is (= "-M:endive-jit" (second argv)))
      (is (= good-jar-path (nth argv 2)))
      (is (some (fn [x] (= x "_start")) argv))
      (is (some (fn [x] (= x "--run-export")) argv)))))

(deftest identical-output-at-all-three-points
  (testing "in-VS, wasmtime, and JVM+endive runs of the same jar's leg all print 42\\n"
    (let [r (run/run-jar! good-jar :vs "_start" {})]
      (is (= "42\n" (:stdout r)))
      (is (= (get-in receipt-wt [:admitted :stdout]) (:stdout r)))
      (is (= (get-in receipt [:admitted :stdout]) (:stdout r)))
      (is (= 0 (get-in receipt-wt [:admitted :exit])))
      (is (= 0 (get-in receipt [:admitted :exit])))
      (is (= :vs-interp-standin (:engine r)))))
  (roots/bind-roots! nil))

(deftest same-out-of-grant-capability-refused-by-name-at-all-three-points
  (testing "sock_send reaches wasi:sockets/tcp and udp; neither is in mini.core's caps.edn"
    (is (not (contains? manifest-vs "wasi:sockets/tcp")))
    (is (not (contains? manifest-vs "wasi:sockets/udp"))))
  (let [e1 (thrown (fn [] (run/instantiate! sockets-jar :vs {})))
        d1 (ex-data e1)
        e2 (thrown (fn [] (run/wasmtime-plan sockets-jar :vs "mini.core.vs.wasm" {})))
        d2 (ex-data e2)
        e3 (thrown (fn [] (run/jvm-plan sockets-jar :vs sockets-jar-path {:cache cache-path})))
        d3 (ex-data e3)]
    (testing "in-VS: refused at instantiation, by Phase 1 check-world!, naming wasi:sockets/tcp"
      (is (= :invs-runner/refused (:type d1)))
      (is (= :check-world! (:via d1)))
      (is (= "wasi:sockets/tcp" (:capability d1)))
      (is (has-sub (ex-message e1) "wasi:sockets/tcp"))
      (is (nil? cap/*roots*)))
    (testing "wasmtime and JVM points: the same refusal, the same name, no argv"
      (is (= :invs-runner/refused (:type d2) (:type d3)))
      (is (= (:capability d1) (:capability d2) (:capability d3)))
      (is (= (ex-message e1) (ex-message e2) (ex-message e3))))
    (testing "the JVM receipt: the CLI refused that capability by name and started no JVM"
      (is (= (:capability d1) (get-in receipt [:refused :capability])))
      (is (= 1 (get-in receipt [:refused :exit])))
      (is (nil? (get-in receipt [:refused :argv])))
      (is (has-sub (get-in receipt [:refused :line]) (str "REFUSED " (:capability d1)))))
    (testing "shared-runtime ruling (6279f59c): every extra capability, each import reaching it, the digest"
      (is (= {"wasi:sockets/tcp" ["wasi_snapshot_preview1/sock_send"]
              "wasi:sockets/udp" ["wasi_snapshot_preview1/sock_send"]}
             (:extras d1)))
      (is (= (sha/hex fx/sockets-leg) (:digest d1) (:digest d3)))
      (is (has-sub (ex-message e1) (sha/hex fx/sockets-leg)))))
  (testing "baseline: the same leg under bare wasmtime (no admission) instantiates and runs — so the
            refusal is the caps.edn grant's, not the host lacking the import"
    (is (= 0 (get-in receipt-wt [:ungated :exit])))
    (is (= "42\n" (get-in receipt-wt [:ungated :stdout])))))

(deftest policy-narrowing-is-the-same-at-all-three-points
  (testing "manifest ∩ local policy without wasi:cli/stdout refuses at all three points by the same name"
    (let [pol (disj manifest-vs "wasi:cli/stdout")
          d1 (ex-data (thrown (fn [] (run/instantiate! good-jar :vs {:policy pol}))))
          d2 (ex-data (thrown (fn [] (run/wasmtime-plan good-jar :vs "x.wasm" {:policy pol}))))
          d3 (ex-data (thrown (fn [] (run/jvm-plan good-jar :vs "x.jar" {:policy pol :cache cache-path}))))]
      (is (= "wasi:cli/stdout" (:capability d1)))
      (is (= (:capability d1) (:capability d2) (:capability d3)))
      (is (some (fn [x] (= x "--policy")) (get-in (try (run/jvm-plan good-jar :vs "x.jar" {:policy manifest-vs :cache cache-path}) (catch :default e nil)) [:argv]))))))
