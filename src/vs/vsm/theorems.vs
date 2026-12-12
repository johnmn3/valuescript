(ns vs.vsm.theorems
  "vs.vsm.theorems — what VsM states and what of it is proved (docs/type-system/U6-vsm-model.md §2.5): PLAN §6's five
   theorem groups, the environment they are checked in, and the trust report `vs prove` prints.

   A theorem is PROVED exactly when the kernel accepted it and `axioms-of` it is empty (§2.2): the prelude declares no
   axiom, and the one way to leave a goal open, the tactic `(admit)`, uses the axiom sorryAx, which axioms-of reports.
   A theorem the environment does not hold is NOT STATED, and is counted as that, never as proved.

   The environment grows by step (§3): the prelude (step 1), the model (steps 3-4), the judgments (step 7), the
   theorems and their proofs (step 8)."
  (:require [vs.vsm.kernel :as k]
            [vs.vsm.prelude :as pre]))

(def groups
  "PLAN §6's groups, by number, each with the theorems that make it up"
  [{:group 1 :title "type soundness" :theorems ["VsM.type_sound"]}
   {:group 2 :title "ownership soundness" :theorems ["VsM.ownership_sound" "VsM.owned_update_unobservable"]}
   {:group 3 :title "rewrite soundness" :theorems ["VsM.rewrite_sound"]}
   {:group 4 :title "cost soundness" :theorems ["VsM.cost_sound"]}
   {:group 5 :title "capability safety" :theorems ["VsM.capability_safe"]}])

(defn theorem-names
  "the name of every theorem of the five groups"
  []
  (vec (mapcat :theorems groups)))

(defn env
  "the checked environment: every declaration of it went through vs.vsm.kernel/add-decl"
  []
  (pre/env))

(defn status
  "one theorem in env: {:name :stated? :axioms (a sorted vector) :proved?}"
  [env nm]
  (let [d (k/decl env nm)
        stated? (and (some? d) (= :theorem (:kind d)))
        axioms (if stated? (vec (sort (k/axioms-of env nm))) [])]
    {:name nm :stated? stated? :axioms axioms :proved? (and stated? (empty? axioms))}))

(defn report
  "the trust report over env: {:declarations n :groups [{:group :title :theorems [status …] :proved?}]
   :stated n :proved n :groups-proved n :axioms {:other [names]}} — :other is every axiom a stated theorem rests on,
   and the unit's done bar has it empty with every group proved"
  [env]
  (let [gs (mapv (fn [g]
                   (let [ts (mapv (fn [nm] (status env nm)) (:theorems g))]
                     (assoc g :theorems ts :proved? (every? :proved? ts))))
                 groups)
        ts (mapcat :theorems gs)]
    {:declarations (count (k/decl-names env))
     :groups gs
     :stated (count (filter :stated? ts))
     :proved (count (filter :proved? ts))
     :groups-proved (count (filter :proved? gs))
     :axioms {:other (vec (sort (set (mapcat :axioms ts))))}}))
