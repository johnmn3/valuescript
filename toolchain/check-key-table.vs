(ns vs.tool.check-key-table
  "check-key-table <root> [--emit <path>] — the generator ↔ engine B leg of the Wave 3 key-equality proof
   (Bazel build-out IMPL-PLAN §3.3, §4.1 W3-B). Reads the generator's key table <root>/bazel/gen/keys.edn
   (vs.toolchain.build-starlark, written by build-starlark) and computes engine B's keys for the same project
   with Wave 2's own code, executing nothing: vs.toolchain.repl-build/project-graph (its units, labels, deps
   and action fields), repl-build/unit-digest over each unit's source, one vs.build-engine/edit with every unit
   seeded — the plan build! would run on a fresh graph — and each plan entry's :key. PASS when both columns
   carry the same labels and every key is equal (N/N), FAIL naming each label that differs or is missing.
   With --emit, also write engine B's column as {:source :engine-b :keys {label key}} to <path> (relative to
   the cwd, as every tool path here). Exit 0 on PASS, 1 otherwise. Paths are cwd-relative (the guest root)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.build-engine :as eng]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-starlark :as sl]
            [vs.toolchain.repl-build :as rb]))

(defn engine-b-keys
  "{label → key} engine B plans for the project at root on a fresh graph."
  [root]
  (let [g (rb/project-graph root)
        ds (into {} (map (fn [[id u]] [id (rb/unit-digest (or (cas/read-file (str root "/" (:path u))) ""))]) (:units g)))
        r (eng/edit g (set (keys ds))
                    (into {} (map (fn [[id d]] [(get-in g [:units id :path]) d]) ds))
                    ds)]
    (into {} (map (fn [a] [(str (:label a)) (:key a)]) (:actions (:plan r))))))

(defn generator-keys [root]
  (:keys (read-string (or (cas/read-file (str root "/" sl/key-table-path))
                          (throw (ex-info (str "no " root "/" sl/key-table-path " — run build-starlark first") {}))))))

(defn run [[root & flags]]
  (try
    (let [gk (generator-keys root)
          ek (engine-b-keys root)
          labels (sort (distinct (concat (keys gk) (keys ek))))
          bad (filterv (fn [l] (not= (get gk l) (get ek l))) labels)
          emit (second (drop-while #(not= % "--emit") flags))]
      (when emit
        (sl/write-tree! "." [[emit (str "{:source :engine-b\n :keys {"
                                        (str/join "\n        " (map (fn [l] (str (bk/canonical-edn l) " " (bk/canonical-edn (get ek l)))) (sort (keys ek))))
                                        "}}\n")]]))
      (doseq [l bad]
        (println (str "check-key-table: DIFF " l " generator " (or (get gk l) "missing") " engine-b " (or (get ek l) "missing"))))
      (println (str "check-key-table: " (if (empty? bad) "PASS" "FAIL") " " root " generator = engine B "
                    (- (count labels) (count bad)) "/" (count labels)))
      (if (empty? bad) 0 1))
    (catch Exception e
      (println (str "check-key-table: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
