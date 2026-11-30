(ns vs.tool.invs-wasmtime
  "invs-wasmtime — W7-C PREP: the wasmtime execution point's admission (vs.toolchain.invs-runner/
   wasmtime-plan). Reads a vs_wasm_jar, runs the same grant check as the in-VS point, and on admission
   writes the jar's leg bytes to <leg.wasm> and prints the wasmtime argv that runs it with exactly the
   caps.edn grant (one line, space-separated: no element carries a space). A refused leg is NOT written
   and gets no argv.
     invs-wasmtime --jar <x.jar> --leg <sister> -o <leg.wasm> [--preopen <dir>]
     invs-wasmtime --point jvm --jar <x.jar> --leg <sister> --cache <dir> --capmap <leg.capmap.edn>
       (the JVM point: same admission, prints the endive-point argv; --capmap writes the leg's capability
        map, admitted or refused — the file the JVM point enforces from)
     invs-wasmtime --fixtures <dir> --lock <bazel.lock.edn>   (write the W7-C fixture legs + jars)
     invs-wasmtime --pack <leg.wasm> --lock <bazel.lock.edn> -o <x.jar>  (pack a compiled leg as mini.core's :vs leg)
     --policy a,b,… (any planning form): the local policy the spawn grant is narrowed by (caps.edn ∩ policy)
   Paths are read against $PWD. Run compiled, `/` preopened as `/` (as build-jar). Exit 0 admitted (or
   fixtures written) · 1 refused (prints `REFUSED <capability> <type>: <message>`) · 2 usage."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.invs-fixture :as fx]
            [vs.toolchain.invs-runner :as run]
            [vs.toolchain.sha256 :as sha]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p]
  (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- read-bytes [p]
  (let [r (wasi/path-read p)] (if (number? r) nil r)))

(defn- write-bytes! [p s]
  (let [e (wasi/path-write p s 0)]
    (when-not (= e 0) (throw (ex-info (str "cannot write " p " (errno " e ")") {})))))

(defn- usage! []
  (println "usage: invs-wasmtime --jar <x.jar> --leg <sister> -o <leg.wasm> [--preopen <dir>] | --fixtures <dir> --lock <lock>")
  (System/exit 2))

(defn- parse-args [a]
  (loop [a a m {}]
    (if (empty? a)
      m
      (let [f (first a) r (rest a)
            k (get {"--jar" :jar "--leg" :leg "-o" :out "--out" :out "--preopen" :preopen
                    "--fixtures" :fixtures "--lock" :lock
                    "--capmap" :capmap "--point" :point "--cache" :cache
                    "--pack" :pack "--policy" :policy} f)]
        (if (or (nil? k) (empty? r)) (usage!) (recur (rest r) (assoc m k (first r))))))))

(defn- sister-kw [s]
  (if (and (> (count s) 0) (= (.charCodeAt s 0) 58)) (keyword (subs s 1)) (keyword s)))

(defn- fixtures! [dir lock-path]
  (let [lock (model/read-lock (read-bytes (abs-path lock-path)))
        d (abs-path dir)]
    (doseq [[stem leg] [["print-42" fx/print-42-leg] ["sockets" fx/sockets-leg]]]
      (let [j (fx/mini-jar lock leg)]
        (write-bytes! (str d "/" stem ".wasm") leg)
        (write-bytes! (str d "/mini-core-" stem ".jar") j)
        (println (str "wrote " dir "/mini-core-" stem ".jar sha256 " (sha/hex j) " bytes " (count j)
                      " leg sha256 " (sha/hex leg)))))
    0))

(defn- pack! [m]
  (let [lock (model/read-lock (read-bytes (abs-path (:lock m))))
        leg (read-bytes (abs-path (:pack m)))
        _ (when (nil? leg) (throw (ex-info (str "cannot read leg " (:pack m)) {:type :invs-wasmtime/missing-leg})))
        j (fx/mini-jar lock leg)]
    (write-bytes! (abs-path (:out m)) j)
    (println (str "wrote " (:out m) " sha256 " (sha/hex j) " bytes " (count j) " leg sha256 " (sha/hex leg)))
    0))

(defn- policy-of [m]
  (when (:policy m) (set (remove str/blank? (str/split (:policy m) #",")))))

(defn- write-capmap! [m a]
  (when (:capmap m) (write-bytes! (abs-path (:capmap m)) (run/capmap-edn a))))

(defn- plan! [m]
  (let [j (read-bytes (abs-path (:jar m)))
        leg (sister-kw (:leg m))
        jvm? (= "jvm" (:point m))]
    (when (nil? j) (throw (ex-info (str "cannot read jar " (:jar m)) {:type :invs-wasmtime/missing-jar})))
    (try
      (let [p (if jvm?
                (run/endive-point-plan j leg {:jar-path (:jar m) :cache (or (:cache m) "jit-cache")
                                     :capmap-path (or (:capmap m) "leg.capmap.edn")
                                     :policy (policy-of m)})
                (run/wasmtime-plan j leg (:out m) {:preopen (:preopen m) :policy (policy-of m)}))]
        (write-capmap! m p)
        (when-not jvm? (write-bytes! (abs-path (:out m)) (:bytes p)))
        (println (str "ADMITTED " (:label p) " leg " (:leg p) " jar sha256 " (sha/hex j)
                      " leg sha256 " (:digest p)))
        (println (str/join " " (:argv p)))
        0)
      (catch Exception e
        (let [d (ex-data e)]
          (when (:capmap d) (write-capmap! m d))
          (println (str "REFUSED " (:capability d) " " (:type d) ": " (ex-message e)))
          1)))))

(defn- main [args]
  (let [m (parse-args args)]
    (cond
      (:fixtures m) (if (:lock m) (fixtures! (:fixtures m) (:lock m)) (usage!))
      (:pack m) (if (and (:lock m) (:out m)) (pack! m) (usage!))
      (and (:jar m) (:leg m) (or (:out m) (= "jvm" (:point m)))) (plan! m)
      :else (usage!))))

(System/exit (main (vec *command-line-args*)))
