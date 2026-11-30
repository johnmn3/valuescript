(ns build-tags-java-test
  "vs.toolchain.build-tags-java (Bazel build-out W4-A): the Java Layer-1 tagger and the TeaVM shim index, pinned on
   toolchain/fixtures/teavm-probe.wasm — a TeaVM 0.14 wasm-gc module of bazel/rules_vs/teavm/testdata/probe built by
   the fork at atom.broker lane-m/teavm-c1-j6 @ 8023e82a (sha256 7e4901403cb0794fad81dcc6996868a377d8a6629c073dd67be473aa641a0f73).
   Gate (b): the index lists exactly the module's crossing calls, asserted both directions, with a doctored index each
   way. Gate (c): the tagger's inferred set ⊇ build_proof's proven set over the same module, with a doctored proven
   set that must fail naming the capability. Table gaps, unattributed imports and process spawn are findings."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.build-tags-java :as tags]))

(b/init-bytes!)

(defn- fixture-bin [f]
  (try (slurp-bytes (str "vs/toolchain/fixtures/" f))
       (catch Exception e (slurp-bytes (str "toolchain/fixtures/" f)))))

(defn- table-text []
  (try (slurp tags/table-path) (catch Exception e (slurp (str "../" tags/table-path)))))

(def table (tags/read-table (table-text)))
(def probe (fixture-bin "teavm-probe.wasm"))
(def imports (tags/module-imports probe))
(def index (tags/shim-index "//bazel/rules_vs/teavm/testdata/probe:probe" imports table))

(def expected-imports
  #{"teavmDate/currentTimeMillis" "teavmConsole/putcharStdout"
    "teavm/takeStackTrace" "teavm/decorateException"
    "wasm:js-string/fromCharCode" "wasm:js-string/fromCharCodeArray" "wasm:js-string/substring"
    "wasm:js-string/concat" "wasm:js-string/length" "wasm:js-string/intoCharCodeArray" "wasm:js-string/charCodeAt"
    "teavmJso/createClass" "teavmJso/getProperty" "teavmJso/createFunction1" "teavmJso/callFunction1"
    "teavmJso/defineFunction" "teavmJso/defineStaticMethod" "teavmJso/unwrapInt" "teavmJso/wrapInt"
    "teavmJso/unwrapJavaObject" "teavmJso/wrapObject" "teavmJso/javaObjectToJS" "teavmJso/isUndefined"
    "teavmJso/stringBuiltinsSupported"})

(defn- err-of [f] (try (f) nil (catch Exception e (ex-data e))))

(deftest table-is-registry-data
  (testing "the table reads as v1 :teavm data and names only registry capabilities"
    (is (= 1 (:build-tags/version table)))
    (is (every? (fn [c] (contains? cap/capabilities c)) (mapcat val (:api table)))))
  (testing "a table naming a capability outside the registry refuses, naming it"
    (let [d (err-of (fn [] (tags/read-table
                            "{:build-tags/version 1 :sister :teavm :api {\"java.io.File\" #{\"wasi:nope/x\"}}}")))]
      (is (= :unknown-capability (:build-tags/error d)))
      (is (= "wasi:nope/x" (:capability d)))
      (is (= "java.io.File" (:api d))))))

(deftest shim-index-is-exactly-the-crossing-surface
  (testing "the module's function imports: 24, exactly the measured set (env.memory is not a call)"
    (is (= 24 (count imports)))
    (is (= expected-imports (set imports))))
  (testing "every crossing call is attributed; none unattributed"
    (is (= 24 (count (:crossing index))))
    (is (= [] (:unattributed index))))
  (testing "gate (b): index == module crossings, both directions"
    (is (= {:missing [] :extra [] :exact? true} (tags/check-index index imports))))
  (testing "a doctored index missing one crossing call is caught (module ⊄ index)"
    (let [d (update index :crossing (fn [xs] (vec (remove (fn [r] (= "teavmDate/currentTimeMillis" (:import r))) xs))))]
      (is (= {:missing ["teavmDate/currentTimeMillis"] :extra [] :exact? false} (tags/check-index d imports)))))
  (testing "a doctored index listing a call the module does not make is caught (index ⊄ module)"
    (let [d (update index :crossing conj {:import "teavmMath/random" :api "java.lang.Math#random"})]
      (is (= {:missing [] :extra ["teavmMath/random"] :exact? false} (tags/check-index d imports)))))
  (testing "the index renders byte-stably, whatever order the imports arrive in"
    (is (= (tags/render index)
           (tags/render (tags/shim-index "//bazel/rules_vs/teavm/testdata/probe:probe" (reverse imports) table))))))

(deftest inferred-covers-proven
  (let [inf (tags/infer index table)
        proven (:proven (proof/prove-module probe))]
    (testing "inferred TeaVM-leg set, §3.1 budget-map shape; no findings"
      (is (= {:teavm #{"wasi:clocks/wall-clock" "wasi:cli/stdout" "vsx:host"}} (:caps inf)))
      (is (= [] (:findings inf))))
    (testing "gate (c): inferred ⊇ Layer-2 proven over the same module"
      (is (= {:ok? true :missing #{} :headroom #{}} (tags/check-superset (:teavm (:caps inf)) proven))))
    (testing "a proven capability the tagger did not infer fails, naming it"
      (let [r (tags/check-superset (:teavm (:caps inf)) (conj proven "wasi:filesystem/types"))]
        (is (= false (:ok? r)))
        (is (= #{"wasi:filesystem/types"} (:missing r)))))))

(deftest findings-never-silent
  (testing "an import the table cannot attribute is a finding naming it"
    (let [ix (tags/shim-index "//x:y" ["teavmFoo/bar" "teavmDate/currentTimeMillis"] table)
          inf (tags/infer ix table)]
      (is (= ["teavmFoo/bar"] (:unattributed ix)))
      (is (= [{:finding :unattributed-import :import "teavmFoo/bar"}] (:findings inf)))
      (is (= {:teavm #{"wasi:clocks/wall-clock"}} (:caps inf)))))
  (testing "a crossing API the table does not know is a TABLE GAP naming the API, not an empty tag"
    (let [inf (tags/infer {:crossing [{:import "m/n" :api "java.util.zip.Inflater#inflate"}] :unattributed []} table)]
      (is (= [{:finding :table-gap :api "java.util.zip.Inflater#inflate"}] (:findings inf)))
      (is (= {:teavm #{}} (:caps inf)))))
  (testing "process spawn is a finding, never a tag"
    (let [inf (tags/infer {:crossing [{:import "m/n" :api "java.lang.ProcessBuilder#start"}] :unattributed []} table)]
      (is (= :no-capability (:finding (first (:findings inf)))))
      (is (= "java.lang.ProcessBuilder#start" (:api (first (:findings inf)))))))
  (testing "member entries win over their class; a member falls back to its class"
    (is (= [:caps #{"wasi:clocks/wall-clock"}] (tags/api-caps table "java.lang.System#currentTimeMillis")))
    (is (= [:caps #{"wasi:filesystem/types" "wasi:filesystem/preopens"}] (tags/api-caps table "java.nio.file.Files#readString")))))

(deftest real-fixture-timefiles
  ;; the §4.2 fixture itself: test-fixtures/build/mini/java/mini/TimeFiles.java on the TeaVM leg, built by the fork at
  ;; atom.broker lane-m/teavm-c1-j6-transferto @ 0068983c (TReader.transferTo; before it the fixture did not compile).
  ;; toolchain/fixtures/teavm-timefiles.wasm: 122,848 bytes, sha256 da4e62f8de42aca49fd49aec2aa7e484f3e1e979ba196dbbac082f9a9270f822.
  (let [m (fixture-bin "teavm-timefiles.wasm")
        imps (tags/module-imports m)
        ix (tags/shim-index "//:mini_java_teavm" imps table)
        inf (tags/infer ix table)
        proven (:proven (proof/prove-module m))]
    (testing "24 crossing calls, the measured set; all attributed"
      (is (= 24 (count imps)))
      (is (= expected-imports (set imps)))
      (is (= [] (:unattributed ix))))
    (testing "gate (b) on the fixture: exact both directions; doctored each way caught"
      (is (= {:missing [] :extra [] :exact? true} (tags/check-index ix imps)))
      (is (= ["teavmConsole/putcharStdout"]
             (:missing (tags/check-index (update ix :crossing (fn [xs] (vec (remove (fn [r] (= "teavmConsole/putcharStdout" (:import r))) xs)))) imps))))
      (is (= ["teavmDate/getYear"]
             (:extra (tags/check-index (update ix :crossing conj {:import "teavmDate/getYear" :api "java.util.Date#local-time"}) imps)))))
    (testing "gate (c) on the fixture: inferred ⊇ proven, no findings"
      (is (= {:teavm #{"wasi:clocks/wall-clock" "wasi:cli/stdout" "vsx:host"}} (:caps inf)))
      (is (= [] (:findings inf)))
      (is (= {:ok? true :missing #{} :headroom #{}} (tags/check-superset (:teavm (:caps inf)) proven)))
      (is (= #{"wasi:sockets/tcp"} (:missing (tags/check-superset (:teavm (:caps inf)) (conj proven "wasi:sockets/tcp"))))))))
