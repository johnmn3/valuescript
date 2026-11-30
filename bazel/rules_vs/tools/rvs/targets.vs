(ns rvs.targets
  "rvs.targets — reading a generated build/targets.edn (W1-C's emission, as checked in by W3-B's fixture) and the
   label/path arithmetic vs_library's outputs use. Shared by emulate_rule.vs and key_harness.vs."
  {:vs/lang true}
  (:require [clojure.string :as str]
            ))

(defn read-targets [path] (:targets (read-string (slurp path))))

(defn label-pkg [label] (subs label 2 (str/index-of label ":")))
(defn label-name [label] (subs label (inc (str/index-of label ":"))))

(defn out-paths
  "the declared outputs of one vs_library target, under bin (bazel-out/<cfg>/bin in engine A)"
  [bin label ns]
  (let [base (str bin "/" (label-pkg label) "/" (label-name label))]
    {:artifact (str base ".vsjar/vs/" ns ".vs.leg")
     :artifact-manifest (str base ".vsjar/META-INF/vs/artifact.edn")
     :caps-manifest (str base ".vsjar/META-INF/vs/caps.edn")
     :unit (str base ".vs.unit")
     :key (str base ".vs.key.edn")}))

(defn topo
  "targets in dependency order (a target after every dep it names); a cycle throws"
  [targets]
  (loop [done [] seen #{} left targets]
    (if (empty? left)
      done
      (let [ready (filter (fn [t] (every? #(contains? seen %) (:deps t))) left)]
        (if (empty? ready)
          (throw (ex-info "targets: dependency cycle or unknown dep" {:left (mapv :label left)}))
          (recur (into done ready) (into seen (map :label ready))
                 (remove (fn [t] (contains? (set (map :label ready)) (:label t))) left)))))))
