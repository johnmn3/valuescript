(ns rvs.harness
  "rvs.harness — the three-way key-equality harness's library (key_harness.vs is its CLI; IMPL-PLAN §4.1 key-equality
   proofs, §5 W3-C gate). New namespace: no records.
   :spec is computed here (rvs.spec-keys, the converged engine-B shape); other sources are READ, never computed:
   <dir> = <dir>/<pkg>/<name>.vs.key.edn per target (engine A's own outputs); <file.edn> = {:source :keys {label key}}.
   The three-way PROOF needs engine-a, engine-b and generator all present and every target :equal."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [rvs.spec-keys :as k]
            [rvs.targets :as t]))

(defn- slurp-or-nil [p] (try (slurp p) (catch Exception _ nil)))

(defn spec-table
  "label -> §3.3 key for every target's VS leg; units first (a unit digest needs no deps), then keys"
  [targets prefix]
  (let [units (reduce (fn [m tg]
                        (assoc m (:label tg)
                               (k/vs-leg-unit (:unit tg) (mapv (fn [s] (k/sha (slurp (str prefix "/" s)))) (:srcs tg)))))
                      {} targets)]
    (reduce (fn [m tg]
              (assoc m (:label tg)
                     (k/vs-leg-key {:unit (:unit tg) :src-path (first (:srcs tg))
                                    :own-unit (get units (:label tg))
                                    :dep-units (vec (keep #(get units %) (:deps tg)))})))
            {} targets)))

(defn read-source
  "\"name=path\" -> [:name {label key} or nil when absent]"
  [targets spec]
  (let [[nm p] (str/split spec #"=" 2)
        src (keyword nm)]
    (if (str/ends-with? p ".edn")
      (let [txt (slurp-or-nil p)]
        [src (if txt (:keys (read-string txt)) nil)])
      [src (let [m (reduce (fn [m tg]
                             (let [txt (slurp-or-nil (:key (t/out-paths p (:label tg) (:ns tg))))]
                               (if txt (assoc m (:label tg) (:key (read-string txt))) m)))
                           {} targets)]
             (if (empty? m) nil m))])))

(defn verdict
  ":equal — every source present and one key; :partial — the present sources agree, some are absent;
   :differ — two present sources disagree; :missing — no source has the target"
  [ks]
  (let [present (remove nil? ks)]
    (cond (empty? present) :missing
          (not (apply = present)) :differ
          (= (count present) (count ks)) :equal
          :else :partial)))

(defn compare-sources
  "sources [[name table-or-nil] …] over labels -> {:rows [{:label :keys :verdict}] :present :absent :counts
   :proven? :exit}"
  [sources labels]
  (let [rows (mapv (fn [l] (let [ks (mapv (fn [[_ tbl]] (when tbl (get tbl l))) sources)]
                             {:label l :keys ks :verdict (verdict ks)}))
                   (sort labels))
        cnt (fn [v] (count (filter #(= v (:verdict %)) rows)))
        present (mapv first (filter second sources))
        three (every? (set present) [:engine-a :engine-b :generator])]
    {:rows rows :present present :absent (mapv first (remove second sources))
     :counts {:equal (cnt :equal) :partial (cnt :partial) :differ (cnt :differ) :missing (cnt :missing)}
     :proven? (and three (seq rows) (= (cnt :equal) (count rows)))
     :exit (if (pos? (cnt :differ)) 1 0)}))
