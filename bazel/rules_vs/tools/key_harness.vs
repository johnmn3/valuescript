(ns rvs.key-harness
  "key_harness.vs <targets.edn> <src-prefix> <tool-src> [--emit-spec <path>] [<source>=<table> ...]
   key_harness.vs --check   (compile + load only; no comparison)

   The Wave-3 three-way key-equality harness (IMPL-PLAN §4.1 key-equality proofs, §5 W3-C gate); the logic is
   rvs.harness. :spec is computed (twice, two insertion orders); other sources are read: <source>=<dir> reads
   <dir>/<pkg>/<name>.vs.key.edn per target (engine A's own outputs); <source>=<file.edn> reads {:source :keys}.
   Per target: :equal / :partial / :differ / :missing. Exit 0 when nothing differs, 1 when any target differs. The
   three-way PROOF needs engine-a, engine-b and generator all present and equal for every target."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [rvs.harness :as h]
            [rvs.spec-keys :as k]
            [rvs.targets :as t]))

(when (= ["--check"] (vec *command-line-args*))
  (println "key-harness: loaded (rvs.key-harness, rvs.harness, rvs.spec-keys, rvs.targets) · --check: no comparison run")
  (System/exit 0))

(let [args (vec *command-line-args*)
      [targets-p prefix tool] args
      rest-args (drop 3 args)
      emit (second (drop-while #(not= % "--emit-spec") rest-args))
      specs (remove #(or (= % "--emit-spec") (= % emit)) rest-args)
      targets (filterv (fn [tg] (some #(= % :vs) (:sisters tg))) (t/read-targets targets-p))
      tool-d (k/sha (slurp tool))
      spec-a (h/spec-table targets prefix)
      spec-b (h/spec-table (reverse targets) prefix)
      det (count (filter #(= (get spec-a %) (get spec-b %)) (map :label targets)))
      sources (into [[:spec spec-a]] (map #(h/read-source targets %) specs))
      r (h/compare-sources sources (map :label targets))
      c (:counts r)]
  (when emit
    (spit emit (str ";; spec-derived key table (rvs.spec-keys, the converged engine-B shape)\n"
                    (k/canon {:source :spec :keys spec-a}) "\n")))
  (println (str "key-harness: tool " tool " sha256 " tool-d))
  (println (str "key-harness: spec determinism (two insertion orders) equal " det "/" (count targets)))
  (println (str "key-harness: sources " (str/join " " (map (comp name first) sources))))
  (doseq [row (:rows r)]
    (println (str "  " (:label row) " | "
                  (str/join " | " (map (fn [x] (if x (if (= :differ (:verdict row)) x (subs x 0 12)) "-")) (:keys row)))
                  " | " (name (:verdict row)))))
  (println (str "key-harness: targets " (count (:rows r)) " · present [" (str/join " " (map name (:present r))) "]"
                " · absent [" (str/join " " (map name (:absent r))) "]"
                " · equal " (:equal c) " · partial " (:partial c) " · differ " (:differ c) " · missing " (:missing c)
                " · three-way " (if (:proven? r) "PROVEN" "OWED")))
  (System/exit (:exit r)))
