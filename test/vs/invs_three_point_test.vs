;; vs-test-timeout: 900
(ns invs-three-point-test
  "W7-C (close-out item 12; IMPL-PLAN §3.7 Runners, §5 W7-C gate): ONE JAR, THREE EXECUTION POINTS.
   The miniature jar //src/mini:mini.core (build-jar/pack-jar from the miniature lockfile) runs at:
     1 JVM + endive JIT  — hosts/jvm :endive-point on teavm-driver's runner and JIT cache (receipt
                           test-fixtures/build/w7-invs/RECEIPT-JVM.edn)
     2 wasmtime          — the argv invs-wasmtime printed (receipt RECEIPT.edn)
     3 in-VS             — vs.toolchain.invs-runner, run here, in-guest
   and the test asserts identical output at all three, and the same out-of-grant capability refused by
   name at all three. Points 1 and 2 are host processes VS cannot spawn: their runs are receipts, tied to
   this test's jars by sha256 and to this test's admission by the argv and capability map it re-derives."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.toolchain.build-jit :as jit]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.invs-fixture :as fx]
            [vs.toolchain.invs-runner :as run]
            [vs.toolchain.sha256 :as sha]))

(defn- thrown [f] (try (f) nil (catch :default e e)))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(defn- slurp-try [a] (try (slurp a) (catch :default e (slurp (str "/" a)))))

(def mini-lock (model/read-lock (slurp-try "test-fixtures/build/mini/bazel.lock.edn")))
(def wt (read-string (slurp-try "test-fixtures/build/w7-invs/RECEIPT.edn")))
(def jv (read-string (slurp-try "test-fixtures/build/w7-invs/RECEIPT-JVM.edn")))

(def good-jar (fx/mini-jar mini-lock fx/print-42-leg))
(def sockets-jar (fx/mini-jar mini-lock fx/sockets-leg))
(def manifest-vs (get-in mini-lock [:caps fx/label :vs]))
(def fx-dir "../../test-fixtures/build/w7-invs/")

(deftest the-receipts-ran-this-jar
  (testing "both host receipts ran the leg this test packs (deterministic pack, by sha256)"
    (is (= (sha/hex good-jar) (get-in wt [:admitted :jar-sha256])))
    (is (= (sha/hex fx/print-42-leg) (get-in jv [:admitted :run1 :module-digest])))
    (is (= (sha/hex fx/print-42-leg) (get-in jv [:admitted :run2 :module-digest])))
    (is (= fx/label (get-in jv [:admitted :run1 :label])))))

(deftest the-jvm-point-is-this-admission
  (let [p (run/endive-point-plan good-jar :vs {:jar-path (str fx-dir "mini-core-print-42.jar")
                                      :cache "/tmp/mbchk/jvm-cache"
                                      :capmap-path (str fx-dir "print-42.capmap.edn")})]
    (testing "the in-VS planner derives the JVM argv the receipt ran"
      (is (= (get-in jv [:admitted :argv]) (:argv p))))
    (testing "the JVM point enforced from VS's capability map: the committed map is VS's, byte for byte"
      (is (= (run/capmap-edn p) (slurp-try "test-fixtures/build/w7-invs/print-42.capmap.edn"))))
    (testing "the JVM grant is caps.edn's :vs set (world ∩ no policy), and only fd_write was bound"
      (is (= (vec (sort manifest-vs)) (get-in jv [:admitted :run1 :grant])))
      (is (= ["wasi_snapshot_preview1/fd_write"] (get-in jv [:admitted :run1 :bound]))))
    (testing "the JIT key is build-jit's §3.7 key; run 1 compiled (miss), run 2 loaded the cache (hit)"
      (is (= (jit/jit-key (sha/hex fx/print-42-leg) jit/endive-runtime "jvm-21" (vec (sort manifest-vs)))
             (get-in jv [:admitted :run1 :key])))
      (is (= :miss (get-in jv [:admitted :run1 :cache])))
      (is (= :hit (get-in jv [:admitted :run2 :cache])))
      (is (= (get-in jv [:admitted :run1 :key]) (get-in jv [:admitted :run2 :key])))
      (is (has-sub (get-in jv [:admitted :run1 :machine]) "CompiledMachine")))))

(deftest identical-output-at-three-points
  (let [r (run/run-jar! good-jar :vs "_start" {})
        vs-out (:stdout r)]
    (testing "in-VS (run here), wasmtime (receipt) and JVM+endive JIT (receipt, both runs) print the same bytes"
      (is (= "42\n" vs-out))
      (is (= vs-out (get-in wt [:admitted :stdout])))
      (is (= vs-out (get-in jv [:admitted :stdout1])))
      (is (= vs-out (get-in jv [:admitted :stdout2])))
      (is (= vs-out (get-in jv [:admitted :run1 :stdout])))
      (is (= vs-out (get-in jv [:admitted :run2 :stdout]))))
    (testing "every point exited 0"
      (is (= 0 (get-in wt [:admitted :exit])))
      (is (= 0 (get-in jv [:admitted :exit1])))
      (is (= 0 (get-in jv [:admitted :exit2])))))
  (roots/bind-roots! nil))

(deftest same-out-of-grant-capability-refused-by-name-at-three-points
  (is (not (contains? manifest-vs "wasi:sockets/tcp")))
  (let [e3 (thrown (fn [] (run/instantiate! sockets-jar :vs {})))
        d3 (ex-data e3)
        name3 (:capability d3)]
    (testing "in-VS: refused at instantiation by Phase 1 check-world!, nothing bound"
      (is (= "wasi:sockets/tcp" name3))
      (is (= :check-world! (:via d3)))
      (is (nil? cap/*roots*)))
    (testing "wasmtime: the planner refused the same capability; the CLI started no wasmtime"
      (is (= name3 (:capability (ex-data (thrown (fn [] (run/wasmtime-plan sockets-jar :vs "x.wasm" {})))))))
      (is (= name3 (get-in wt [:refused :capability])))
      (is (nil? (get-in wt [:refused :argv])))
      (is (= 1 (get-in wt [:refused :exit]))))
    (testing "JVM: the planner refused it too, and the JVM point's OWN check (from the capability map) refused
              it by the same name, exit 3, nothing bound, no output"
      (is (= name3 (:capability (ex-data (thrown (fn [] (run/endive-point-plan sockets-jar :vs {})))))))
      (is (= name3 (get-in jv [:refused :capability])))
      (is (nil? (get-in jv [:refused :plan-argv])))
      (is (has-sub (get-in jv [:refused :plan-line]) (str "REFUSED " name3)))
      (is (has-sub (get-in jv [:refused :jvm-line]) (str "endive-point: REFUSED " name3 " ")))
      (is (has-sub (get-in jv [:refused :jvm-line]) (str "needs " name3)))
      (is (has-sub (get-in jv [:refused :jvm-line]) "not in META-INF/vs/caps.edn grant"))
      (is (= 3 (get-in jv [:refused :jvm-exit])))
      (is (= "" (get-in jv [:refused :jvm-stdout]))))
    (testing "the map the JVM refused from is VS's map for that leg"
      (is (= (run/capmap-edn d3) (slurp-try "test-fixtures/build/w7-invs/sockets.capmap.edn"))))
    (testing "the ruling's shape at every point: the leg digest and the import reaching the capability"
      (is (has-sub (ex-message e3) (sha/hex fx/sockets-leg)))
      (is (has-sub (get-in wt [:refused :line]) (sha/hex fx/sockets-leg)))
      (is (has-sub (get-in jv [:refused :jvm-line]) (sha/hex fx/sockets-leg)))
      (is (has-sub (get-in jv [:refused :jvm-line]) "wasi_snapshot_preview1/sock_send")))))
