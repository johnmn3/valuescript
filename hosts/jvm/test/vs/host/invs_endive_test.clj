(ns vs.host.invs-endive-test
  "The in-VS execution point on endive, live: test-hosts/jvm/invs_endive_point.vs (compiled by `bin/vs compile`, or the
   module named by INVS_ENDIVE_WASM) run on this host with --serve endive — fib and mini.core each admitted in VS
   (vs.toolchain.invs-endive) and executed by endive's JIT through the [endive run …] frame, twice over one cache; a
   narrow grant refused in VS. The program checks its own results and exits 0 only when every check passes; this test
   asserts that exit, the PASS lines and the stdout of both legs.
     cd hosts/jvm && clojure -M:invs-endive-test        (JDK 22+: the host's FFM; ~/.jdks/jdk-25.0.5.1+2 on the box)"
  (:require [clojure.java.io :as io]
            [clojure.string :as str]
            [clojure.test :refer [deftest is run-tests]]))

(def root (.getCanonicalPath (io/file "../..")))

(defn- sh [dir & argv]
  (let [p (-> (ProcessBuilder. ^java.util.List (vec argv)) (.directory (io/file dir)) (.redirectErrorStream true) (.start))
        out (slurp (.getInputStream p))]
    {:exit (.waitFor p) :out out}))

(defn- program []
  (or (System/getenv "INVS_ENDIVE_WASM")
      (let [w (str root "/hosts/jvm/.work/invs-endive-point.wasm")
            _ (.mkdirs (.getParentFile (io/file w)))
            {:keys [exit out]} (sh root (str root "/bin/vs") "compile" "test-hosts/jvm/invs_endive_point.vs" "-o" w)]
        (when-not (zero? exit) (throw (ex-info (str "bin/vs compile failed:\n" out) {})))
        w)))

(deftest fib-and-mini-core-run-at-the-in-vs-point-via-endive
  (let [w (program)
        cache "/.work/invs-endive-test"
        _ (doseq [^java.io.File f (reverse (file-seq (io/file (str root cache))))] (.delete f))
        ;; the guest writes into the cache directory but does not make it: make it here (a fresh clone has no .work)
        _ (.mkdirs (io/file (str root cache)))
        java (str (System/getProperty "java.home") "/bin/java")
        {:keys [exit out]} (sh (str root "/hosts/jvm") java "--enable-native-access=ALL-UNNAMED" "-Xss64m"
                               "-cp" (System/getProperty "java.class.path") "clojure.main" "-m" "vs.host.jvm"
                               "--serve" "endive" "--dir" (str root "::/") "--env" (str "CACHE=" cache) w)]
    (println out)
    (is (= 0 exit))
    (is (str/includes? out "invs-endive-point: ok"))
    (is (not (str/includes? out "FAIL ")))
    (is (re-find #"RECEIPT fib/1 .*cache=miss .*stdout=\"196418\\n\"" out))
    (is (re-find #"RECEIPT fib/2 .*cache=hit .*stdout=\"196418\\n\"" out))
    (is (re-find #"RECEIPT mini.core/1 .*cache=miss .*stdout=\":mini.core/ok\\n\"" out))
    (is (re-find #"RECEIPT mini.core/2 .*cache=hit .*stdout=\":mini.core/ok\\n\"" out))
    (is (str/includes? out "PASS narrow grant refused in VS"))))

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.invs-endive-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
