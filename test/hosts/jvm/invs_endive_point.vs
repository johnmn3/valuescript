(ns invs-endive-point
  "The in-VS execution point on endive, live: fib (test/fixtures/build/jit/bench/fib.wasm, packed here into a
   vs_wasm_jar by vs.toolchain.build-jar with caps.edn = its proven reach) and mini.core
   (test/fixtures/build/w7-invs/mini-core-compiled.jar) each run through vs.toolchain.invs-endive/run-jar! — admitted
   in VS, executed by endive's JIT on the JVM host — twice over one cache (a miss, then a hit, same output); a jar
   whose grant is narrower than the leg's reach is refused in VS before the host runs anything. Prints one receipt line
   a run and PASS/FAIL lines; exits 0 only when every check passes. Run it under the JVM host:
     bin/vs compile test/hosts/jvm/invs_endive_point.vs -o <w>
     cd src/hosts/jvm && clojure -M:run-endive --serve endive --dir ../../..::/ --env CACHE=/<cache> <w>
   (src/hosts/jvm/test/vs/host/invs_endive_test.clj drives exactly that)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [java.io.File :as jf]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.invs-endive :as point]))

(def failures (atom 0))

(defn- check [what ok detail]
  (println (str (if ok "PASS " "FAIL ") what (if ok "" (str " — " detail))))
  (when-not ok (swap! failures inc)))

(defn- now-ms [] (System/currentTimeMillis))

(defn- timed [f]
  (let [t0 (now-ms) r (f)] [r (- (now-ms) t0)]))

(defn- receipt [tag r ms]
  (println (str "RECEIPT " tag " leg=" (name (:leg r)) " sha256=" (:digest r) " exit=" (:exit r) " cache=" (:cache r)
                " machine=" (:machine r) " wall_ms=" ms " stdout=" (pr-str (:stdout r)))))

(defn- pack-fib! [path]
  (let [bs (point/read-bytes "/test/fixtures/build/jit/bench/fib.wasm")
        proven (:proven (proof/prove-module! bs))
        caps (jar/caps-bytes (jar/caps-manifest "//test-fixtures/build/jit/bench:fib-bench" "fib-bench" {:vs proven}))
        z (jar/zip-store [{:name "META-INF/vs/caps.edn" :bytes caps}
                          {:name (jar/leg-entry-name :vs "fib-bench") :bytes bs}])
        e (wasi/path-write path z 0)]
    (when-not (= e 0) (throw (ex-info (str "cannot write " path " (errno " e ")") {})))
    path))

(defn- pack-narrow! [path]
  (let [bs (point/read-bytes "/test/fixtures/build/jit/bench/fib.wasm")
        caps (jar/caps-bytes (jar/caps-manifest "//test-fixtures/build/jit/bench:fib-narrow" "fib-bench" {:vs #{"wasi:cli/stdout"}}))
        z (jar/zip-store [{:name "META-INF/vs/caps.edn" :bytes caps}
                          {:name (jar/leg-entry-name :vs "fib-bench") :bytes bs}])]
    (wasi/path-write path z 0)
    path))

(defn- twice [tag jar-path cache expect]
  (let [[r1 ms1] (timed (fn [] (point/run-jar! jar-path :vs cache)))
        _ (receipt (str tag "/1") r1 ms1)
        [r2 ms2] (timed (fn [] (point/run-jar! jar-path :vs cache)))
        _ (receipt (str tag "/2") r2 ms2)]
    (check (str tag " exit 0") (= 0 (:exit r1) (:exit r2)) (pr-str [(:exit r1) (:exit r2) (:stderr r1)]))
    (check (str tag " output") (expect (:stdout r1)) (pr-str (:stdout r1)))
    (check (str tag " same output twice") (= (:stdout r1) (:stdout r2)) "")
    (check (str tag " miss then hit") (and (= "miss" (:cache r1)) (= "hit" (:cache r2))) (pr-str [(:cache r1) (:cache r2)]))
    (check (str tag " ran compiled") (str/includes? (str (:machine r1)) "CompiledMachine") (:machine r1))))

(defn run-all []
  (let [cache (or (System/getenv "CACHE") "/tmp/invs-endive")
        fib-jar (pack-fib! (str (do (jf/-hmkdir cache) cache) "/fib-bench.jar"))]
    (twice "fib" fib-jar (str cache "/fib") (fn [s] (= s "196418\n")))
    (twice "mini.core" "/test/fixtures/build/w7-invs/mini-core-compiled.jar" (str cache "/mini")
           (fn [s] (str/includes? (str s) ":mini.core/ok")))
    (let [narrow (pack-narrow! (str cache "/fib-narrow.jar"))
          r (try (point/run-jar! narrow :vs (str cache "/narrow")) :ran
                 (catch :default e (ex-data e)))]
      (check "narrow grant refused in VS" (and (map? r) (= :invs-endive/refused (:type r))) (pr-str r)))
    (println (str "invs-endive-point: " (if (zero? @failures) "ok" (str @failures " failed"))))
    (System/exit (if (zero? @failures) 0 1))))

(run-all)
