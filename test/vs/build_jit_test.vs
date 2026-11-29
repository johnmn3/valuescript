;; vs-test-timeout: 300
(ns build-jit-test
  "W7 PREP (item 12; IMPL-PLAN §3.7, §5 W7-B): the JVM runner executes a vs_wasm_jar's wasm through the JIT
   cache keyed by (module digest, runtime+version, platform, grant shape). The same jar run twice: the second
   run is a cache hit with output identical to the first. The jar is packed by 1brc's vs.toolchain.build-jar
   from the miniature's bazel.lock.edn (META-INF/vs/caps.edn consumed, not rebuilt)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-jit :as jit]))

(b/init-bytes!)

(def root "/.vs-src-test/build-jit")

(defn rm-rf! [p]
  (let [r (wasi/path-filestat p)]
    (cond (number? r) nil
          (= 3 (.charCodeAt r 16)) (do (doseq [n (or (cas/list-dir p) [])] (rm-rf! (str p "/" n)))
                                       (wasi/path-remove-directory p))
          :else (wasi/path-unlink-file p))))

(defn fresh! [] (rm-rf! root) (cas/mkdirs! root))

(defn- read-fixture [rel]
  (or (cas/read-file (str "/" rel)) (cas/read-file rel)))

(defn- type-of [f]
  (try (f) :no-throw (catch Exception e (or (:type (ex-data e)) [:other (ex-message e)]))))

(def mini-lock (model/read-lock (read-fixture "test-fixtures/build/mini/bazel.lock.edn")))
(def core-wasm (read-fixture "test-fixtures/build/mini/legs/mini.core.clj.wasm"))
(def mini-jar (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" {:vs core-wasm}))

(def world (get-in (:caps mini-lock) ["//src/mini:mini.core" :vs]))

(deftest fixture-is-real
  (is (= 230 (count core-wasm)))
  (is (= world (get-in (jar/jar-caps mini-jar) [:caps :vs])))
  (let [l (jit/jar-leg mini-jar nil)]
    (is (= :vs (:leg l)))
    (is (= "mini.core" (:ns l)))
    (is (= core-wasm (:module l)))))

(deftest same-jar-twice-second-run-is-a-cache-hit
  (fresh!)
  (let [n    (atom 0)
        opts {:runtime (jit/stand-in-runtime n) :platform "jvm-21" :input "argv"}
        r1   (jit/run-jar mini-jar (assoc opts :tier (cas/disk-tier root)))
        ;; a fresh runner: new tier handle over the same disk store, nothing in memory carried over
        r2   (jit/run-jar mini-jar (assoc opts :tier (cas/disk-tier root)))]
    (is (= :miss (:cache r1)))
    (is (= :hit (:cache r2)))
    (is (= (:output r1) (:output r2)))
    (is (= (:key r1) (:key r2)))
    (is (= 1 @n))
    (is (= (bk/bytes-digest core-wasm) (:module-digest r1)))
    (is (= (str "module " (bk/bytes-digest core-wasm) "\n"
                "import wasi:clocks/wall-clock@0.2.0 now\n"
                "import wasi:filesystem/preopens@0.2.0 get-directories\n"
                "import wasi:filesystem/types@0.2.0 [method]descriptor.open-at\n"
                "import wasi:io/streams@0.2.0 [method]output-stream.blocking-write-and-flush\n"
                "input \"argv\"\n")
           (:output r1)))
    (testing "the action log holds exactly one JIT action"
      (is (= 1 (count (cas/action-log (cas/disk-tier root))))))))

(deftest key-is-the-section-3-7-tuple
  (let [rt (jit/stand-in-runtime)
        md (bk/bytes-digest core-wasm)
        g  (jit/grant-shape world nil)
        k  (jit/jit-key md rt "jvm-21" g)]
    (is (= k (jit/jit-key md rt "jvm-21" g)))
    (is (not= k (jit/jit-key (bk/bytes-digest "other") rt "jvm-21" g)))
    (is (not= k (jit/jit-key md (assoc rt :version "2") "jvm-21" g)))
    (is (not= k (jit/jit-key md rt "jvm-17" g)))
    (is (not= k (jit/jit-key md rt "jvm-21" (vec (rest g)))))))

(deftest grant-shape-change-misses
  (fresh!)
  (let [n  (atom 0)
        rt (jit/stand-in-runtime n)
        policy #{"wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"}
        r1 (jit/run-jar mini-jar {:runtime rt :tier (cas/disk-tier root)})
        r2 (jit/run-jar mini-jar {:runtime rt :tier (cas/disk-tier root) :policy policy})]
    (is (= :miss (:cache r1)))
    (is (= :miss (:cache r2)))
    (is (= (vec (sort policy)) (:grant r2)))
    (is (= 2 @n))
    (is (= (:output r1) (:output r2)))))

(deftest policy-narrower-than-module-refused-naming-the-capability
  (fresh!)
  (let [policy #{"wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types"}
        e (try (jit/run-jar mini-jar {:runtime (jit/stand-in-runtime) :tier (cas/disk-tier root) :policy policy})
               nil (catch Exception e e))]
    (is (= :build-jit/outside-grant (:type (ex-data e))))
    (is (= "wasi:io/streams" (:capability (ex-data e))))
    (is (re-find #"module needs wasi:io/streams" (ex-message e)))))

(deftest no-such-leg
  (is (= :build-jit/no-leg (type-of #(jit/jar-leg mini-jar :lpy)))))

(deftest mem-tier-twice
  (let [t (cas/mem-tier)
        rt (jit/stand-in-runtime)
        r1 (jit/run-jar mini-jar {:runtime rt :tier t})
        r2 (jit/run-jar mini-jar {:runtime rt :tier t})]
    (is (= [:miss :hit] [(:cache r1) (:cache r2)]))
    (is (= (:output r1) (:output r2)))))
