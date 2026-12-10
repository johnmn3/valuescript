(ns vs.tool.check-build-twice
  "check-build-twice <a1> <b1> [<a2> <b2> …] — the build-twice determinism gate (IMPL-PLAN §4.1, §7; W4-C).
   Each pair is the same output from build A and build B (different dirs, different order). Prints one
   DIGEST line per pair and PASS when every pair is byte-equal (tier 3 admitted), FAIL naming each differing
   pair otherwise (tier-2-only for the sister until fixed). Paths are cwd-relative (the guest root).
   Exit 0 on PASS, 1 otherwise."
  {:vs/lang true}
  (:require [System :as System] [vs.toolchain.bytes :as b]
            [vs.toolchain.build-twice :as tw]))

(b/init-bytes!)

(defn run [args]
  (try
    (when (or (empty? args) (odd? (count args)))
      (throw (ex-info "usage: check-build-twice <a1> <b1> [<a2> <b2> …]" {})))
    (let [r (tw/compare-pairs (mapv (fn [[a bb]] [(str a " ~ " bb) (slurp-bytes a) (slurp-bytes bb)])
                                    (partition 2 args)))]
      (doseq [p (:pairs r)]
        (println (str "check-build-twice: DIGEST " (:name p) " a " (:a p) " b " (:b p) " " (if (:equal p) "equal" "DIFFER"))))
      (println (str "check-build-twice: " (if (:equal r) "PASS" "FAIL") " " (count (filter :equal (:pairs r))) "/"
                    (count (:pairs r)) " equal · tier 3 " (name (:tier3 r))))
      (if (:equal r) 0 1))
    (catch Exception e
      (println (str "check-build-twice: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
