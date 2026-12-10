(ns vs.tool.build-proof-leg
  "build-proof-leg --label <L> --leg <kw> --module <m.wasm> --against <caps.edn> --kind inferred|declared
   --out <proof.edn> — Layer-2 proof of one sister leg's built module plus the drift rule (IMPL-PLAN §3.6;
   W4-C; the glojure_library / jank_library _LegProof action). Proves the module with build_proof
   (prove-module!: an unknown import fails), reads the comparison set from <caps.edn> ({:caps {<leg> #{…}}}) —
   the Go leg's tagger output (:kind inferred) or the jank leg's DECLARED caps (:kind declared; jank has no
   tagger) — and requires proven ⊆ against. Writes {:label :leg :kind :against :proven :headroom :over :tagger}
   (:tagger :none for declared) then exits 0; on proven ⊄ against prints one DRIFT line per capability naming
   the import(s) that proved it and exits 1 (the build failure). Paths are cwd-relative."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.cap :as cap]
            [vs.toolchain.build-model :as bm]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.bytes :as b]))

(b/init-bytes!)

(defn- parse [args]
  (loop [xs args o {}]
    (if (empty? xs) o (recur (drop 2 xs) (assoc o (keyword (subs (first xs) 2)) (second xs))))))

(defn run [args]
  (try
    (let [{:keys [label leg module against kind out]} (parse args)
          _ (when (some nil? [label leg module against kind out])
              (throw (ex-info "usage: build-proof-leg --label L --leg kw --module M --against F --kind inferred|declared --out O" {})))
          legk (keyword leg)
          aset (or (get-in (vs.core/read-string (slurp against)) [:caps legk]) #{})
          _ (doseq [c aset]
              (when-not (contains? cap/capabilities c)
                (throw (ex-info (str "unknown capability " (pr-str c) " in " kind " caps of " label
                                     " — the vs.cap registry is the single vocabulary") {}))))
          p (proof/prove-module! (slurp-bytes module))
          proven (:proven p)
          over (mapv (fn [c] {:capability c
                              :imports (vec (distinct (map (fn [r] (str (:module r) "/" (:name r)))
                                                           (filter (fn [r] (contains? (:caps r) c)) (:imports p)))))})
                     (sort (filter (fn [c] (not (contains? aset c))) proven)))]
      (spit out (str ";; build-proof-leg — Layer-2 proven set + drift (IMPL-PLAN §3.6), generated; do not edit\n"
                     (bm/render-edn {:label label :leg legk :kind (keyword kind)
                                     :tagger (if (= kind "declared") :none :table)
                                     :against aset :proven proven
                                     :headroom (into #{} (filter (fn [c] (not (contains? proven c))) aset))
                                     :over over})
                     "\n"))
      (doseq [o over]
        (println (str "build-proof-leg: DRIFT " label " " leg " " (:capability o) " not " kind
                      " — proved by " (str/join ", " (:imports o)))))
      (println (str "build-proof-leg: " (if (empty? over) "PASS" "FAIL") " " label " " leg " proven "
                    (count proven) " ⊆ " kind " " (count aset) " over " (count over)))
      (if (empty? over) 0 1))
    (catch Exception e
      (println (str "build-proof-leg: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
