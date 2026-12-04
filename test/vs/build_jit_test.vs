;; vs-test-timeout: 300
(ns build-jit-test
  "W7 PREP (item 12; IMPL-PLAN §3.7, §5 W7-B): the JVM runner on endive's JIT. The gate run is two separate JVM
   processes of src/hosts/jvm `clojure -M:endive-jit` (endive 1.2.0, run.endive.compiler) over the miniature jar and one
   tier-2 cache; its receipts, outputs and the cache it wrote are test/fixtures/build/jit/endive-gate/. This file
   checks them from the VS side: run 1 a miss, run 2 a hit with byte-identical output; the runner's key equals the
   key vs.toolchain.build-jit computes here; the cache the runner wrote is a build-cas tier-2 store whose manifest
   re-keys under build-cas's own reader and whose artifact verifies; the jar is the one 1brc's packer makes from the
   miniature lock; a narrower grant is refused naming the capability. The live JVM test is
   src/hosts/jvm/test/vs/host/endive_jit_test.clj (clojure -M:endive-jit-test)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-jit :as jit]))

(b/init-bytes!)

(defn- fixture [rel]
  (or (cas/read-file (str "/" rel)) (cas/read-file rel)))

(defn- type-of [f]
  (try (f) :no-throw (catch Exception e (or (:type (ex-data e)) [:other (ex-message e)]))))

(def gate "test/fixtures/build/jit/endive-gate")
(def gate-root (if (cas/read-file (str "/" gate "/cache/VERSION")) (str "/" gate "/cache") (str gate "/cache")))
(def gate-tier {:tier 2 :root gate-root})   ;; read only: no disk-tier call, so nothing is created under the fixture

(def mini-lock (model/read-lock (fixture "test/fixtures/build/mini/bazel.lock.edn")))
(def core-wasm (fixture "test/fixtures/build/mini/legs/mini.core.clj.wasm"))
(def mini-jar (fixture "test/fixtures/build/jit/mini.core.jar"))

(def run1 (read-string (fixture (str gate "/run1.edn"))))
(def run2 (read-string (fixture (str gate "/run2.edn"))))
(def out1 (fixture (str gate "/out1.txt")))
(def out2 (fixture (str gate "/out2.txt")))

(deftest the-jar-is-1brcs-pack-of-the-miniature
  (is (= mini-jar (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" {:vs core-wasm})))
  (let [l (jit/jar-leg mini-jar nil)]
    (is (= :vs (:leg l)))
    (is (= core-wasm (:module l)))
    (is (= (get-in (:caps mini-lock) ["//src/mini:mini.core" :vs]) (:world l)))))

(deftest endive-second-run-is-a-cache-hit-with-identical-output
  (is (= :miss (:cache run1)))
  (is (= :hit (:cache run2)))
  (is (= out1 out2))
  (is (= (:output-digest run1) (:output-digest run2)))
  (is (= (:key run1) (:key run2)))
  (is (= (:artifact-digest run1) (:artifact-digest run2)))
  (is (= "run.endive.$gen.CompiledMachine" (:machine run1)))
  (is (= "endive-jit: miss " (subs (fixture (str gate "/err1.txt")) 0 17)))
  (is (= "endive-jit: hit " (subs (fixture (str gate "/err2.txt")) 0 16)))
  (is (str/includes? out1 (str "endive-key " (:endive-key run1) "\n")))
  (is (str/includes? out1 "import wasi:io/streams@0.2.0 [method]output-stream.blocking-write-and-flush -> wasi:io/streams granted\n")))

(deftest runner-key-is-the-vs-key
  (let [md (bk/bytes-digest core-wasm)
        g  (jit/grant-shape (:world (jit/jar-leg mini-jar nil)) nil)]
    (is (= md (:module-digest run1)))
    (is (= g (:grant run1)))
    (is (= (jit/jit-key md (jit/endive-runtime) "jvm-21" g) (:key run1)))))

(deftest runner-cache-is-a-build-cas-tier-2-store
  (is (= "vs-build-cas 1\n" (fixture (str gate "/cache/VERSION"))))
  (let [m (cas/get-manifest gate-tier (:key run1))]
    (is (some? m))
    (is (= (:key run1) (:key m)))
    (is (= (:key run1) (bk/action-key (:action m))))
    (is (= (:artifact-digest run1) (get-in m [:outputs "artifact" :digest])))
    (is (= (:artifact-size run1) (get-in m [:outputs "artifact" :size]))))
  (let [a (jit/lookup gate-tier (:key run1))]
    (is (some? a))
    (is (= (:artifact-digest run1) (bk/bytes-digest a))))
  (is (= 1 (count (cas/action-log gate-tier)))))

(deftest narrower-grant-refused-naming-the-capability
  (let [g ["wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types"]
        r (jit/check-grant "//src/mini:mini.core" :vs core-wasm g)
        refused (fixture (str gate "/refused.txt"))]
    (is (= "wasi:io/streams" (:capability r)))
    (testing "the VS check and the endive runner refuse with the same message (exit 3)"
      (is (= (str "endive-jit: " (:message r) "\nexit 3\n") refused))))
  (is (nil? (jit/check-grant "//src/mini:mini.core" :vs core-wasm (:grant run1)))))

(deftest key-is-the-section-3-7-tuple
  (let [rt (jit/endive-runtime)
        md (bk/bytes-digest core-wasm)
        g  (jit/grant-shape (:world (jit/jar-leg mini-jar nil)) nil)
        k  (jit/jit-key md rt "jvm-21" g)]
    (is (not= k (jit/jit-key (bk/bytes-digest "other") rt "jvm-21" g)))
    (is (not= k (jit/jit-key md (assoc rt :version "1.3.0") "jvm-21" g)))
    (is (not= k (jit/jit-key md rt "jvm-17" g)))
    (is (not= k (jit/jit-key md rt "jvm-21" (vec (rest g)))))))

(deftest no-such-leg
  (is (= :build-jit/no-leg (type-of #(jit/jar-leg mini-jar :lpy)))))
