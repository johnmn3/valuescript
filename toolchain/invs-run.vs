(ns vs.tool.invs-run
  "invs-run — run a compiled VS leg at the IN-VS execution point and report exactly what happens (lane
   cohost, claude/bazel-invs-engine; coordinator 180c89bed9). The leg is packed as the miniature's
   //src/mini:mini.core :vs leg (invs-fixture/mini-jar over the miniature lockfile), so it goes through the
   same admission every point runs (invs-runner/admit: caps.edn ∩ local policy, Roots bound), then:
     --engine invs     invs-runner/run-compiled! on vs.toolchain.invs-engine (the compiled-leg interpreter)
     --engine standin  invs-runner/run-jar! on the :vs-interp-standin (the MVP i32 slice)
   Output: the leg's stdout verbatim, then one line `INVS <status> exit=<n> engine=<e> wall-ms=<ms> leg-sha256=<h>`,
   or on a refusal `REFUSED <type> op=<op> capability=<cap>: <message>`.
     invs-run --wasm <leg.wasm> [--lock <bazel.lock.edn>] [--engine invs|standin] [--policy a,b,…]
   Paths are read against $PWD. Exit: the leg's exit (0 ok) · 3 refused · 2 usage."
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

(defn- usage! []
  (println "usage: invs-run --wasm <leg.wasm> [--lock <bazel.lock.edn>] [--engine invs|standin] [--policy a,b,…]")
  (System/exit 2))

(defn- parse-args [a]
  (loop [a a m {}]
    (if (empty? a)
      m
      (let [f (first a) r (rest a)
            k (get {"--wasm" :wasm "--lock" :lock "--engine" :engine "--policy" :policy} f)]
        (if (or (nil? k) (empty? r)) (usage!) (recur (rest r) (assoc m k (first r))))))))

(defn- policy-of [m]
  (when (:policy m) (set (remove str/blank? (str/split (:policy m) #",")))))

(defn- main [args]
  (let [m (parse-args args)
        _ (when-not (:wasm m) (usage!))
        leg (read-bytes (abs-path (:wasm m)))
        _ (when (nil? leg) (println (str "cannot read " (:wasm m))) (System/exit 2))
        lock (model/read-lock (read-bytes (abs-path (or (:lock m) "test-fixtures/build/mini/bazel.lock.edn"))))
        jar (fx/mini-jar lock leg)
        engine (or (:engine m) "invs")
        opts (if (policy-of m) {:policy (policy-of m)} {})
        t0 (System/currentTimeMillis)]
    (try
      (let [res (if (= engine "standin")
                  (run/run-jar! jar :vs "_start" opts)
                  (run/run-compiled! jar :vs opts))
            ms (- (System/currentTimeMillis) t0)
            ex (or (:exit res) 0)]
        (when (= engine "standin") (print (:stdout res)))
        (println (str "INVS ok exit=" ex " engine=" (or (:engine res) engine) " wall-ms=" ms
                      " leg-sha256=" (sha/hex leg)))
        ex)
      (catch Exception e
        (let [d (ex-data e) ms (- (System/currentTimeMillis) t0)]
          (println (str "REFUSED " (:type d) " op=" (or (:op d) (:opcode d)) " capability=" (:capability d)
                        " wall-ms=" ms " leg-sha256=" (sha/hex leg) ": " (ex-message e)))
          3)))))

(System/exit (main (vec *command-line-args*)))
