;; teavm_gate.vs — W4-A gate legs (b) and (c) over a BUILT TeaVM module and the shim index + caps the rule emitted
;; for it (lane W4-A, cohost seat). Box or venue; no Bazel needed to run it.
;; usage: vs run teavm_gate.vs <classes.wasm> <name.teavm.shim.edn> <name.teavm.caps.edn>
;;  (b) the index lists EXACTLY the module's crossing surface: the set of the module's function imports
;;      ("module/name", kind 0) equals the set of :crossing :import in the index — missing (in the module, not the
;;      index) and extra (in the index, not the module) are both printed and both must be empty; :unattributed empty.
;;  (c) inferred ⊇ proven: vs.toolchain.build-proof over the module gives the Layer-2 proven set; every proven
;;      capability is in the index's Layer-1 inferred :caps :teavm; no :unknown import.
;; Prints GATE-B / GATE-C lines and GATE PASS|FAIL; exit 0 only when both legs pass.
(ns rvs.teavm-gate
  (:require [clojure.set :as set]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.build-tags-java :as tags]))

(b/init-bytes!)

(let [[wasm-p shim-p caps-p] (vec *command-line-args*)
      bytes (slurp-bytes wasm-p)
      index (read-string (slurp shim-p))
      caps (read-string (slurp caps-p))
      module (set (tags/module-imports bytes))
      indexed (set (map :import (:crossing index)))
      missing (sort (set/difference module indexed))
      extra (sort (set/difference indexed module))
      b-ok (and (empty? missing) (empty? extra) (empty? (:unattributed index))
                (= (count indexed) (count (:crossing index))))
      p (proof/prove-module bytes)
      proven (set (:proven p))
      inferred (set (get-in caps [:caps :teavm]))
      not-inferred (sort (set/difference proven inferred))
      c-ok (and (empty? not-inferred) (empty? (:unknown p)))]
  (println (str "GATE-B module-func-imports " (count module) " index-crossing " (count (:crossing index))
                " missing " (count missing) " " (pr-str (vec missing))
                " extra " (count extra) " " (pr-str (vec extra))
                " unattributed " (count (:unattributed index)) (if b-ok " PASS" " FAIL")))
  (println (str "GATE-C imports " (count (:imports p)) " unknown " (count (:unknown p))
                " proven " (pr-str (vec (sort proven))) " inferred " (pr-str (vec (sort inferred)))
                " proven-not-inferred " (pr-str (vec not-inferred)) (if c-ok " PASS" " FAIL")))
  (println (if (and b-ok c-ok) "GATE PASS (b) (c)" "GATE FAIL"))
  (System/exit (if (and b-ok c-ok) 0 1)))
