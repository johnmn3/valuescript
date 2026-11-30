(ns rvs.determinism
  "rvs.determinism — the vs_library determinism harness (IMPL-PLAN §4.1 determinism proofs: \"build twice
   (different dirs, different order), compare digests\"; §4.3 check-action-key-determinism's shape — tables emitted
   by separate processes, diffed byte-for-byte). New namespace: no records.

   A PASS runs every target's VS-leg action (rvs.action, the worker's own code) into its own output root, in one
   dependency-respecting order, and records the sha256 of every declared output (artifact, unit, key, artifact.edn,
   caps.edn) by its path RELATIVE to that root, plus every target's action key. The harness runs one pass per valid
   order (every topological order of the targets) and one more through the WORKER PROTOCOL (each action as a
   WorkRequest JSON line through rvs.action/handle-line, a different root again); all passes must give one table.
   The table's canonical text is what a second process emits for the cross-process diff."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.toolchain.build-keys :as bk]
            [rvs.action :as act]
            [rvs.rule :as rule]
            [rvs.spec-keys :as k]
            [rvs.targets :as t]))

(defn- perms [xs]
  (if (empty? xs) [[]]
      (vec (for [x xs p (perms (vec (remove #(= % x) xs)))] (into [x] p)))))

(defn valid-orders
  "every ordering of targets in which each target follows the deps it names (deps outside the set are ignored)"
  [targets]
  (let [labels (set (map :label targets))]
    (filterv (fn [order]
               (every? (fn [[i tg]] (every? (fn [d] (or (not (contains? labels d))
                                                       (some (fn [x] (= d (:label x))) (take i order))))
                                            (:deps tg)))
                       (map-indexed vector order)))
             (perms (vec targets)))))

(defn- outputs-of [bin tg]
  (let [o (t/out-paths bin (:label tg) (:ns tg))]
    (map (fn [p] [(subs p (inc (count bin))) (k/sha (slurp p))])
         [(:artifact o) (:unit o) (:key o) (:artifact-manifest o) (:caps-manifest o)])))

(defn- table [bin order keys]
  {:outputs (into (sorted-map) (mapcat #(outputs-of bin %) order))
   :keys (into (sorted-map) keys)})

(defn run-pass
  "every target in order, through rvs.action/run-action, outputs under bin -> {:outputs {rel sha} :keys {label key}}"
  [opts bin order]
  (let [o (assoc opts :bin bin)
        ks (mapv (fn [tg] [(:label tg) (:key (act/run-action (rule/args o tg)))]) order)]
    (table bin order ks)))

(defn run-pass-protocol
  "the same through the worker protocol: each action a WorkRequest JSON line answered by handle-line; a response
   with exitCode != 0 throws"
  [opts bin order]
  (let [o (assoc opts :bin bin)
        ks (mapv (fn [i tg]
                   (let [line (json/write-str (rule/request (inc i) o tg))
                         r (act/handle-line (str "det req#" (inc i)) line)]
                     (when (not= 0 (:exitCode r)) (throw (ex-info (str "protocol pass: " (:output r)) {:response r})))
                     (when (not= (inc i) (:requestId r)) (throw (ex-info "protocol pass: requestId not echoed" {:response r})))
                     [(:label tg) (second (re-find #"key=([0-9a-f]{64})" (:output r)))]))
                 (range) order)]
    (table bin order ks)))

(defn table-text [tbl] (str (bk/canonical-edn tbl) "\n"))

(defn run-all
  "one pass per valid order plus one protocol pass, each under <base>/<n> -> {:passes [{:name :order :digest :table}]
   :equal? bool}"
  [opts base targets]
  (let [orders (valid-orders targets)
        named (concat (map-indexed (fn [i ord] {:name (str "order-" (inc i)) :order ord :bin (str base "/o" (inc i))}) orders)
                      [{:name "protocol" :order (first orders) :bin (str base "/proto") :protocol true}])
        passes (mapv (fn [p]
                       (let [tbl ((if (:protocol p) run-pass-protocol run-pass) opts (:bin p) (:order p))]
                         (assoc p :table tbl :digest (k/sha (table-text tbl)))))
                     named)]
    {:passes passes :equal? (apply = (map :digest passes))}))

(defn diff-tables
  "the entries two tables disagree on: [[kind name a b] …]"
  [a b]
  (vec (for [kind [:outputs :keys]
             n (sort (distinct (concat (keys (get a kind)) (keys (get b kind)))))
             :when (not= (get-in a [kind n]) (get-in b [kind n]))]
         [kind n (get-in a [kind n]) (get-in b [kind n])])))
