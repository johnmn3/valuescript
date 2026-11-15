(ns em4.vs-differential
  "EM4 C5 on VS — the kernel and eve in ONE program (CORRECTNESS.md §1: both implementations exist in one program
   before the flip): a suite row's op sequence driven through VS's own collections and through eve's (eve.core over
   EM4's adapters), compared step by step. *command-line-args*
   <kind> <n> <domain> <seed>; prints `CLEAN <row> <steps>` or `DIFF <row> step <i>` with both digests. Compiled over
   EM4's vehicle tree (tools/mktree.sh) on this base: VEHICLE, PRE-BRANCH-A. Every kind but the sorted ones: eve.sorted
   does not compile on this base's builder (../probes/redef_wide_call.vs), so the program carries none of it."
  (:require [em4.differential :as d]
            [em4.differential-eve :as de]))

(defn run-row
  "one row: both traces, compared"
  [k n dom seed]
  (let [kind (keyword k) n (parse-long n) dom (parse-long dom) seed (parse-long seed)
        kt (d/trace (d/impl-host) seed kind n dom)
        et (d/trace (de/impl-eve) seed kind n dom)
        diff (d/first-diff kt et)
        row (str (name kind) " " n " " dom " " seed)]
    (if diff
      (do (println "DIFF" row "step" (:step diff))
          (println "  kernel:" (pr-str (:a diff)))
          (println "  eve:   " (pr-str (:b diff))))
      (println "CLEAN" row (count kt) "steps"))))

;; a top-level form that is one call (its own let did not emit on this builder: vs.jit-wasm/emit-gap, 2026-10-18 ET)
(apply run-row *command-line-args*)
