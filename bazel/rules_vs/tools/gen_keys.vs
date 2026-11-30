(ns rvs.gen-keys
  "gen_keys.vs <project-root> <out-keys.edn> [<out-targets.edn>] — the GENERATOR's key table, the third column of the
   key-equality proof (IMPL-PLAN §4.1: \"same target keyed by engine A, engine B, and the Starlark generator's key
   table\"). Keyed straight off the generator's model — W1-C's vs.toolchain.build-gen/generate-project, the targets
   build-starlark (W3-B) renders into bazel/gen/ — with no engine graph and no Bazel: per VS-sister target, its unit
   digest from its source bytes, its action key from the converged VS-leg map (rvs.spec-keys/vs-leg-key-input) over
   its DIRECT deps' unit digests (deps by the generator's :deps labels). Writes {:source :generator :keys {<label>
   <key>}}, and optionally the project's build/targets.edn text (build-gen's canonical rendering) for the emulated
   engine-A requests.

   SEAM: W3-B's build-starlark (claude/bazel-w3-starlark @332cde5f) emits no key table; when it does, the harness
   reads that file as :generator instead and this table becomes a cross-check. New namespace: no records (W0-B)."
  {:vs/lang true}
  (:require [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-gen :as gen]
            [rvs.spec-keys :as k]))

(defn vs-target? [t] (some (fn [x] (= x :vs)) (:sisters t)))

(defn key-table
  "{label → key} for the project's VS-sister targets, and {label → unit digest}"
  [root]
  (let [targets (filterv vs-target? (:targets (gen/generate-project root)))
        units (into {} (map (fn [t]
                              [(:label t)
                               (bk/unit-digest (k/vs-leg-unit-input (or (:unit t) :ns)
                                                                    [(bk/bytes-digest (slurp (str root "/" (first (:srcs t)))))]))])
                            targets))
        ks (into {} (map (fn [t]
                           [(:label t)
                            (bk/action-key (k/vs-leg-key-input {:unit (or (:unit t) :ns) :src-path (first (:srcs t))
                                                                :own-unit (get units (:label t))
                                                                :dep-units (vec (keep (fn [d] (get units d)) (:deps t)))}))])
                         targets))]
    {:targets targets :units units :keys ks}))

(let [[root out targets-out] (vec *command-line-args*)
      {:keys [targets units keys]} (key-table root)]
  (spit out (str ";; generator key table: W1-C build-gen model of " root " + the converged VS-leg key map\n"
                 (bk/canonical-edn {:source :generator :keys keys}) "\n"))
  (when targets-out (spit targets-out (gen/project-targets-text root)))
  (doseq [t targets]
    (println (str "  " (:label t) " " (get keys (:label t)) " unit " (subs (get units (:label t)) 0 12)
                  " srcs " (:srcs t) " deps " (:deps t))))
  (println (str "gen-keys: " root " · " (count keys) " VS targets -> " out (if targets-out (str " + " targets-out) ""))))
