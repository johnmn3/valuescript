(ns vs.tool.build-jar
  "build-jar — pack a vs_wasm_jar whose META-INF/vs/caps.edn is the lockfile's
   proven :caps (W7 PREP item 12; IMPL-PLAN §3.7, W4-D shape):
     build-jar --lock <bazel.lock.edn> --label <label> --ns <ns> -o <out.jar> \\
               [--leg <sister> <file>] …
   Paths are read against $PWD. Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ build-jar.wasm <args>
   Exit 0 on a written jar · 1 a missing or unproven lockfile entry (or a
   missing input) · 2 usage."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]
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
  (println "usage: build-jar --lock <bazel.lock.edn> --label <label> --ns <ns> -o <out.jar> [--leg <sister> <file>] …")
  (System/exit 2))

(defn- parse-args [a]
  (loop [a a m {:legs []}]
    (if (empty? a)
      m
      (let [f (first a) r (rest a)]
        (cond
          (= f "--lock") (if (empty? r) (usage!) (recur (rest r) (assoc m :lock (first r))))
          (= f "--label") (if (empty? r) (usage!) (recur (rest r) (assoc m :label (first r))))
          (= f "--ns") (if (empty? r) (usage!) (recur (rest r) (assoc m :ns (first r))))
          (or (= f "-o") (= f "--out")) (if (empty? r) (usage!) (recur (rest r) (assoc m :out (first r))))
          (= f "--leg")
          (if (< (count r) 2)
            (usage!)
            (recur (drop 2 r) (assoc m :legs (conj (:legs m) [(first r) (second r)]))))
          :else (usage!))))))

(defn- sister-kw [s]
  (if (and (> (count s) 0) (= (.charCodeAt s 0) 58)) (keyword (subs s 1)) (keyword s)))

(defn- load-lock [p]
  (let [b (read-bytes p)]
    (when (nil? b)
      (throw (ex-info (str "missing lockfile: cannot read " p)
                      {:type :build-jar/missing-lock :path p})))
    (model/read-lock b)))

(defn- load-legs [pairs]
  (when (empty? pairs)
    (throw (ex-info "no --leg <sister> <file> (a jar must pack at least one leg)"
                    {:type :build-jar/usage})))
  (reduce (fn [m pair]
            (let [leg (sister-kw (nth pair 0))
                  p (abs-path (nth pair 1))
                  b (read-bytes p)]
              (when (nil? b)
                (throw (ex-info (str "cannot read leg file " p) {:type :build-jar/missing-leg :path p :leg leg})))
              (assoc m leg b)))
          {} pairs))

(defn- run [args]
  (let [m (parse-args args)]
    (when (or (nil? (:lock m)) (nil? (:label m)) (nil? (:ns m)) (nil? (:out m)))
      (usage!))
    (try
      (let [lock (load-lock (abs-path (:lock m)))
            legs (load-legs (:legs m))
            out (abs-path (:out m))
            bytes (jar/pack-jar lock (:label m) (:ns m) legs)]
        (write-bytes! out bytes)
        (println (str "wrote " out " sha256 " (sha/hex bytes) " bytes " (.-length bytes)))
        0)
      (catch Exception e
        (let [t (:type (ex-data e))]
          (println (str "build-jar: FAIL"
                        (if t (str " " t) "")
                        ": " (ex-message e)))
          1)))))

(System/exit (run (vec *command-line-args*)))
