;; vs-test-timeout: 5400
(ns invs-engine-fib-test
  "cohost, claude/bazel-invs-engine (coordinator 180c89bed9, 2026-11-30 9:20 AM ET): fib RUNS at the in-VS
   execution point. The leg is test-fixtures/build/jit/bench/fib.wasm — `(println (fib 27))` compiled by
   bin/vs compile (the W7-B bench leg, sha256 pinned in fib.wasm.sha256) — packed as the miniature's
   //src/mini:mini.core :vs leg and run HERE by vs.toolchain.invs-runner/run-compiled! on
   vs.toolchain.invs-engine (admission, Roots bound, every preview1 call through the grant gate).
   It must print 196418 (wasmtime's answer for the same bytes) and exit 0. The same leg on the MVP-slice
   stand-in is refused by opcode (block, 2): that is the gap this lane closes. ~570 M wasm instructions,
   so the in-VS run is long (the file carries a 5400 s wall)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.invs-fixture :as fx]
            [vs.toolchain.invs-runner :as run]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.wasm :as wasm]))

(defn- thrown [f] (try (f) nil (catch :default e e)))

(defn- slurp-try [a] (try (slurp a) (catch :default e (slurp (str "/" a)))))
(defn- bytes-try [a] (wasm/view (try (slurp-bytes a) (catch :default e (slurp-bytes (str "/" a))))))

(def mini-lock (model/read-lock (slurp-try "test-fixtures/build/mini/bazel.lock.edn")))
(def leg (bytes-try "test-fixtures/build/jit/bench/fib.wasm"))
(def jar (fx/mini-jar mini-lock leg))

(deftest the-leg-is-the-bench-fib
  (testing "the committed leg is the W7-B bench fib by sha256, a compiled leg (shared memory + exceptions)"
    (is (= (str/trim (slurp-try "test-fixtures/build/jit/bench/fib.wasm.sha256")) (sha/hex leg)))
    (is (= #{:threads :exceptions} (run/module-features leg)))))

(deftest the-stand-in-refuses-fib-by-opcode
  (testing "the MVP-slice stand-in refuses the leg at its first op outside the slice, by opcode"
    (let [e (thrown (fn [] (run/run-jar! jar :vs "_start")))]
      (is (some? e))
      (is (= :invs-runner/unsupported-op (:type (ex-data e))))
      (is (= 2 (:opcode (ex-data e)))))))

(deftest fib-runs-in-vs
  (testing "invs-engine runs the whole leg in-VS: stdout 196418, exit 0, engine :vs-invs-engine"
    (let [r (run/run-compiled! jar :vs)]
      (is (= "196418\n" (:stdout r)))
      (is (= 0 (:exit r)))
      (is (= :vs-invs-engine (:engine r)))
      (is (= (sha/hex leg) (:digest r))))))
