;; vs-test-timeout: 5400
(ns invs-compiled-test
  "W7-C, coordinator 1131308ed3 (11:02 PM ET): a COMPILED VS leg at all three execution points. The leg is the
   miniature's mini.core (test-fixtures/build/mini/src/mini/core.cljc, unchanged) compiled by bin/vs compile
   from test-fixtures/build/w7-invs/mini_core_leg.vs — a 1.8 MB core module with a shared memory, exception
   tags and 22 wasi_snapshot_preview1 imports — packed as //src/mini:mini.core's :vs leg (build-jar/pack-jar,
   the miniature lockfile). It runs at:
     1 JVM + endive JIT — hosts/jvm :endive-point (receipt RECEIPT-COMPILED-JVM.edn)
     2 wasmtime         — the argv invs-wasmtime printed (receipt RECEIPT-COMPILED.edn)
     3 in-VS            — vs.toolchain.invs-runner/run-compiled! on vs.toolchain.invs-engine, run HERE
   and the test asserts identical output at all three, and — under a local policy that narrows the caps.edn
   grant to everything but wasi:random/random — the same capability refused BY NAME at all three (the leg
   imports random_get, which build-proof maps to wasi:random/random)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.invs-fixture :as fx]
            [vs.toolchain.invs-runner :as run]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.wasm :as wasm]))

(defn- thrown [f] (try (f) nil (catch :default e e)))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(defn- slurp-try [a] (try (slurp a) (catch :default e (slurp (str "/" a)))))
(defn- bytes-try [a] (wasm/view (try (slurp-bytes a) (catch :default e (slurp-bytes (str "/" a))))))

(def mini-lock (model/read-lock (slurp-try "test-fixtures/build/mini/bazel.lock.edn")))
(def wt (read-string (slurp-try "test-fixtures/build/w7-invs/RECEIPT-COMPILED.edn")))
(def jv (read-string (slurp-try "test-fixtures/build/w7-invs/RECEIPT-COMPILED-JVM.edn")))
(def leg (bytes-try "test-fixtures/build/w7-invs/mini-core-compiled.wasm"))
(def jar (fx/mini-jar mini-lock leg))
(def manifest-vs (get-in mini-lock [:caps fx/label :vs]))
(def policy (disj manifest-vs "wasi:random/random"))
(def fx-dir "../../test-fixtures/build/w7-invs/")

(deftest the-leg-is-compiled-vs
  (testing "the committed leg is the compiled one the receipts ran (by sha256), with the compiled shape"
    (is (= (sha/hex leg) (get-in wt [:admitted :leg-sha256])))
    (is (= (sha/hex jar) (get-in wt [:admitted :jar-sha256])))
    (is (= (sha/hex leg) (get-in jv [:admitted :module-digest])))
    (is (> (count leg) 1000000))
    (is (= #{:threads :exceptions} (run/module-features leg)))))

(deftest the-host-points-are-this-admission
  (let [w (run/wasmtime-plan jar :vs "mini.core.vs.wasm" {})
        p (run/endive-point-plan jar :vs {:jar-path (str fx-dir "mini-core-compiled.jar")
                                          :cache "/workspace/w7d-tmp/jvm-cache"
                                          :capmap-path (str fx-dir "mini-core-compiled.capmap.edn")})]
    (testing "wasmtime: the planner's argv (feature flags + caps.edn WASI flags) is the one the receipt ran"
      (is (= (get-in wt [:admitted :argv]) (:argv w))))
    (testing "JVM: the planner's endive-point argv is the receipt's, and the map it enforced is VS's"
      (is (= (get-in jv [:admitted :argv]) (:argv p)))
      (is (= (run/capmap-edn p) (slurp-try "test-fixtures/build/w7-invs/mini-core-compiled.capmap.edn"))))
    (testing "the JVM grant is caps.edn's :vs set"
      (is (= (vec (sort manifest-vs)) (get-in jv [:admitted :grant]))))))

(deftest identical-output-at-three-points
  (let [r (run/run-compiled! jar :vs)
        out (:stdout r)]
    (testing "in-VS ran the compiled leg on the in-VS engine"
      (is (= :vs-invs-engine (:engine r)))
      (is (= (sha/hex leg) (:digest r))))
    (testing "in-VS (run here), wasmtime (receipt) and JVM+endive (receipt) print the same bytes"
      (is (= ":mini.core/ok\n" out))
      (is (= out (get-in wt [:admitted :stdout])))
      (is (= out (get-in jv [:admitted :stdout]))))
    (testing "every point exited 0"
      (is (= 0 (:exit r)))
      (is (= 0 (get-in wt [:admitted :exit])))
      (is (= 0 (get-in jv [:admitted :exit])))))
  (roots/bind-roots! nil))

(deftest outside-the-grant-refused-by-name-at-three-points
  (is (contains? manifest-vs "wasi:random/random"))
  (is (not (contains? policy "wasi:random/random")))
  (let [e3 (thrown (fn [] (run/run-compiled! jar :vs {:policy policy})))
        d3 (ex-data e3)
        name3 (:capability d3)]
    (testing "in-VS: refused at instantiation, by name, nothing bound, nothing run"
      (is (= "wasi:random/random" name3))
      (is (= :invs-runner/refused (:type d3)))
      (is (= ["wasi_snapshot_preview1/random_get"] (get (:extras d3) name3)))
      (is (has-sub (ex-message e3) (sha/hex leg)))
      (is (nil? cap/*roots*)))
    (testing "in-VS, defence in depth: the engine's per-call gate refuses the import by name too"
      (let [a (run/admit jar :vs {})
            h (run/compiled-host (assoc a :grant policy) (atom {}))
            e (thrown (fn [] ((:gate h) "random_get")))]
        (is (= name3 (:capability (ex-data e))))
        (is (nil? ((:gate h) "fd_write")))))
    (testing "wasmtime: the planner refused it under the same policy; the CLI started no wasmtime"
      (is (= name3 (:capability (ex-data (thrown (fn [] (run/wasmtime-plan jar :vs "x.wasm" {:policy policy})))))))
      (is (= name3 (get-in wt [:refused :capability])))
      (is (has-sub (get-in wt [:refused :line]) (str "REFUSED " name3)))
      (is (nil? (get-in wt [:refused :argv])))
      (is (= 1 (get-in wt [:refused :exit]))))
    (testing "JVM: the planner refused it, and the JVM point's OWN check (capability map + --policy) refused it
              by the same name, exit 3, no output"
      (is (= name3 (:capability (ex-data (thrown (fn [] (run/endive-point-plan jar :vs {:policy policy})))))))
      (is (= name3 (get-in jv [:refused :capability])))
      (is (has-sub (get-in jv [:refused :plan-line]) (str "REFUSED " name3)))
      (is (has-sub (get-in jv [:refused :jvm-line]) (str "endive-point: REFUSED " name3 " ")))
      (is (has-sub (get-in jv [:refused :jvm-line]) "wasi_snapshot_preview1/random_get"))
      (is (has-sub (get-in jv [:refused :jvm-line]) (sha/hex leg)))
      (is (= 3 (get-in jv [:refused :jvm-exit])))
      (is (= "" (get-in jv [:refused :jvm-stdout]))))))
