(ns rvs.key-harness
  "key_harness.vs <targets.edn> <src-prefix> <tool-src> [--emit-spec <path>] [<source>=<table> ...]
   key_harness.vs --check   (compile + load only; no comparison)

   The Wave-3 three-way key-equality harness (IMPL-PLAN §4.1 key-equality proofs, §5 W3-C gate), prep form.
   :spec   — computed here, from §3.3 as written (rvs.spec-keys, SEAM for W1-B), twice in two insertion orders.
   Other sources are read, never computed: <source>=<dir> reads <dir>/<pkg>/<name>.vs.key.edn per target (the
   worker's own key output = engine A); <source>=<file.edn> reads {:source <kw> :keys {<label> <key>}} (the
   format engine B (W2-B) and the generator key table (W3-B / W1-B) are asked to emit). Absent file = source
   absent. Per target: every present source's key, verdict :equal (all present agree), :differ, or :missing.
   Exit 0 when nothing differs, 1 when any target differs. The three-way PROOF needs engine-a, engine-b and
   generator all present and equal for every target — the summary line says OWED until then."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [rvs.spec-keys :as k]
            [rvs.targets :as t]))

(defn- slurp-or-nil [p] (try (slurp p) (catch Exception _ nil)))

(defn spec-table
  "label -> §3.3 key for every target's VS leg; units first (a unit digest needs no deps), then keys"
  [targets prefix tool-d]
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

(defn- read-source [targets spec]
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
(when (= ["--check"] (vec *command-line-args*))
  ;; compile-and-load check only: no tables read, no keys computed or compared (the W3 hold)
  (println "key-harness: loaded (rvs.key-harness, rvs.spec-keys, rvs.targets) · --check: no comparison run")
  (System/exit 0))

(let [args (vec *command-line-args*)
      [targets-p prefix tool] args
      rest-args (drop 3 args)
      emit (second (drop-while #(not= % "--emit-spec") rest-args))
      specs (remove #(or (= % "--emit-spec") (= % emit)) rest-args)
      targets (filterv (fn [tg] (some #(= % :vs) (:sisters tg))) (t/read-targets targets-p))
      tool-d (k/sha (slurp tool))
      spec-a (spec-table targets prefix tool-d)
      spec-b (spec-table (reverse targets) prefix tool-d)
      det (count (filter #(= (get spec-a %) (get spec-b %)) (map :label targets)))
      sources (into [[:spec spec-a]] (map #(read-source targets %) specs))
      labels (sort (map :label targets))
      rows (mapv (fn [l] {:label l :keys (mapv (fn [[_ tbl]] (when tbl (get tbl l))) sources)}) labels)
      rows (mapv #(assoc % :verdict (verdict (:keys %))) rows)
      cnt (fn [v] (count (filter #(= v (:verdict %)) rows)))
      present (mapv first (filter second sources))
      absent (mapv first (remove second sources))
      three (every? (set present) [:engine-a :engine-b :generator])]
  (when emit
    (spit emit (str ";; spec-derived key table (rvs.spec-keys, §3.3 as written; SEAM for W1-B)\n"
                    (k/canon {:source :spec :keys spec-a}) "\n")))
  (println (str "key-harness: tool " tool " sha256 " tool-d))
  (println (str "key-harness: spec determinism (two insertion orders) equal " det "/" (count targets)))
  (println (str "key-harness: sources " (str/join " " (map (comp name first) sources))))
  (doseq [r rows]
    (println (str "  " (:label r) " | "
                  (str/join " | " (map (fn [x] (if x (if (= :differ (:verdict r)) x (subs x 0 12)) "-")) (:keys r)))
                  " | " (name (:verdict r)))))
  (println (str "key-harness: targets " (count rows) " · present [" (str/join " " (map name present)) "]"
                " · absent [" (str/join " " (map name absent)) "]"
                " · equal " (cnt :equal) " · partial " (cnt :partial) " · differ " (cnt :differ) " · missing " (cnt :missing)
                " · three-way " (if (and three (= (cnt :equal) (count rows))) "PROVEN" "OWED")))
  (System/exit (if (pos? (cnt :differ)) 1 0)))
