(ns rvs.engine-b-keys
  "engine_b_keys.vs <project-root> <cas-dir> <out.edn> — engine B's column of the key-equality proof (IMPL-PLAN §4.1,
   W3-C gate). Runs W2-B/W2-C's engine B exactly as the REPL does (vs.toolchain.repl-build: open! → build!, :exec :read,
   a fresh tier-2 CAS at <cas-dir>) over the project, then writes the engine's OWN action-log keys — full 64-hex, read
   from the engine graph's :log, never recomputed here — as {:source :engine-b :keys {<build-gen label> <key>}}.
   Nothing in this file builds a key-input map: that is the point of the column. New namespace: no records (W0-B)."
  {:vs/lang true}
  (:require [vs.toolchain.build-keys :as bk]
            [vs.toolchain.repl-build :as rb]))

(let [[root cas out] (vec *command-line-args*)
      opened (rb/open! root {:cas cas :exec :read})
      built (rb/build!)
      log (:log (:graph @rb/state))
      ks (into {} (map (fn [e] [(str (:label e)) (:key e)]) log))]
  (spit out (str ";; engine B (vs.toolchain.repl-build open!/build! over " root "), keys from the engine's action log\n"
                 (bk/canonical-edn {:source :engine-b :keys ks}) "\n"))
  (println (str "engine-b: " root " units " (count (:units opened)) " · build " (:summary built)))
  (doseq [e log] (println (str "  " (:label e) " " (:key e) " " (:outcome e) " tier " (:tier e))))
  (println (str "engine-b: " (count ks) " keys -> " out)))
