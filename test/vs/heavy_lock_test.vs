(ns heavy-lock-test
  "VS_HEAVY_LOCK (bin/vs release cut --each runs each phase process under flock(1) on it; vs.main.compose/heavy-locked,
   heavy-lock). Its own file: main_test composes the whole front and walls at vs.main.read/core-publics on main."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.main.compose :as c]))

(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))

(deftest heavy-locked-argv
  (testing "a lock set: the process runs under flock(1) on it, which drops the lock when the process exits"
    (is (= ["flock" "/l/big.lock" "wasmtime" "run" "t.wasm" "cut-group" "/" "/s" "3"]
           (c/heavy-locked ["wasmtime" "run" "t.wasm" "cut-group" "/" "/s" "3"] "/l/big.lock"))))
  (testing "unset or empty: the argv as it is (no lock, the default)"
    (is (= ["wasmtime" "run"] (c/heavy-locked ["wasmtime" "run"] nil)))
    (is (= ["wasmtime" "run"] (c/heavy-locked ["wasmtime" "run"] "")))))

(deftest heavy-lock-from-the-context
  (testing "the lock is the context's VS_HEAVY_LOCK; unset and empty are no lock"
    (is (= "/l/big.lock" (c/heavy-lock (c/context "" "/" {"VS_HEAVY_LOCK" "/l/big.lock"}))))
    (is (nil? (c/heavy-lock (c/context "" "/" {}))))
    (is (nil? (c/heavy-lock (c/context "" "/" {"VS_HEAVY_LOCK" ""}))))))

(deftest heavy-lock-reaches-the-front
  (testing "THE DEFECT (2026-12-13): the front's context holds only the variables src/vs/main.vs env-names lists"
    (let [s (slurp-try "src/vs/main.vs")
          i (str/index-of s "(def env-names")
          j (str/index-of s "\n\n" i)]
      (is (some? i))
      (is (some? (str/index-of (subs s i j) "\"VS_HEAVY_LOCK\""))))))
