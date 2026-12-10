(ns vs.tool.invs-jvm
  "invs-jvm — W7-C PREP: the JVM+endive execution point's admission (vs.toolchain.invs-runner/
   jvm-plan). Reads a vs_wasm_jar, runs the same grant check as the in-VS and wasmtime points, and on
   admission prints the clojure -M:endive-jit argv that runs the jar with exactly the caps.edn grant
   (one line, space-separated: no element carries a space). A refused leg gets no argv — the JVM is
   never started for it.
     invs-jvm --jar <x.jar> --leg <sister> [--cache <dir>] [--jar-path <path-on-argv>] [--run-export <name>]
   Paths are read against $PWD. Run compiled, `/` preopened as `/` (as invs-wasmtime). Exit 0 admitted ·
   1 refused (prints `REFUSED <capability> <type>: <message>`) · 2 usage."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.invs-runner :as run]
            [vs.toolchain.sha256 :as sha]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p]
  (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- read-bytes [p]
  (let [r (wasi/path-read p)] (if (number? r) nil r)))

(defn- usage! []
  (println "usage: invs-jvm --jar <x.jar> --leg <sister> [--cache <dir>] [--jar-path <p>] [--run-export <name>]")
  (System/exit 2))

(defn- parse-args [a]
  (loop [a a m {}]
    (if (empty? a)
      m
      (let [f (first a) r (rest a)
            k (get {"--jar" :jar "--leg" :leg "--cache" :cache "--jar-path" :jar-path
                    "--run-export" :run-export} f)]
        (if (or (nil? k) (empty? r)) (usage!) (recur (rest r) (assoc m k (first r))))))))

(defn- sister-kw [s]
  (if (and (> (count s) 0) (= (.charCodeAt s 0) 58)) (keyword (subs s 1)) (keyword s)))

(defn- plan! [m]
  (let [j (read-bytes (abs-path (:jar m)))]
    (when (nil? j) (throw (ex-info (str "cannot read jar " (:jar m)) {:type :invs-jvm/missing-jar})))
    (try
      (let [opts (cond-> {}
                   (:cache m) (assoc :cache (:cache m))
                   (:run-export m) (assoc :run-export (:run-export m)))
            path (or (:jar-path m) (:jar m))
            p (run/jvm-plan j (sister-kw (:leg m)) path opts)]
        (println (str "ADMITTED " (:label p) " leg " (:leg p) " jar sha256 " (sha/hex j)
                      " leg sha256 " (:digest p)))
        (println (str/join " " (:argv p)))
        0)
      (catch Exception e
        (let [d (ex-data e)]
          (println (str "REFUSED " (:capability d) " " (:type d) ": " (ex-message e)))
          1)))))

(defn- main [args]
  (let [m (parse-args args)]
    (if (and (:jar m) (:leg m)) (plan! m) (usage!))))

(System/exit (main (vec *command-line-args*)))
