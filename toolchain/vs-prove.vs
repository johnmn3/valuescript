(ns vs-prove
  "vs-prove — `vs prove`'s program (docs/type-system/U6-vsm-model.md §2.5, §3): VsM's theorems, checked by the .vs
   kernel (vs.vsm.kernel) in this process. No foreign program runs here; the Lean re-check is `vs recheck`.
     vs prove            builds the checked environment (vs.vsm.theorems/env: every declaration goes through the
                         kernel's add-decl), then reads each theorem of PLAN §6's five groups: stated or not, and the
                         axioms it rests on. One line a theorem, then
                           VSM-PROVE: declarations <n> groups 5 proved <g> theorems <t> stated <s> proved <p> other-axioms <names | none>
                         Exit 0 iff every group is proved: each theorem stated, accepted, resting on no axiom.
                         Before it, what the typing judgment the theorems quantify over has a rule for:
                           VSM-COVERAGE: hastype-rules <n> e-forms <k>/<E's constructors> ops <m>/<VsM.Op's>
                         A theorem over HasType is exactly as strong as HasType's rules.
   Run by the front (`vs prove …`) on the native launcher: its first word the tree, then the words above.
   Exit 0 proved · 1 not every group is proved, or the environment was refused (named) · 2 usage."
  (:require [clojure.string :as str]
            [vs.vsm.theorems :as thms]
            [vs.vsm.typing :as typing]))

(defn- usage! []
  (binding [*out* *err*] (println "usage: vs prove"))
  2)

(defn- prove []
  (let [t0 (System/currentTimeMillis)
        env (thms/env)
        r (thms/report env)]
    (doseq [g (:groups r) t (:theorems g)]
      (println (str "group " (:group g) " (" (:title g) ") " (:name t) ": "
                    (cond (not (:stated? t)) "not stated"
                          (:proved? t) "proved"
                          :else (str "rests on " (str/join " " (:axioms t)))))))
    (println (typing/coverage-line (typing/coverage env)))
    (println (str "VSM-PROVE: declarations " (:declarations r) " groups " (count (:groups r)) " proved " (:groups-proved r)
                  " theorems " (count (thms/theorem-names)) " stated " (:stated r) " proved " (:proved r)
                  " other-axioms " (if (empty? (:other (:axioms r))) "none" (str/join "," (:other (:axioms r))))))
    (binding [*out* *err*] (println (str "prove: " (- (System/currentTimeMillis) t0) " ms")))
    (if (= (:groups-proved r) (count (:groups r))) 0 1)))

(defn- run [args]
  (let [[_root & words] args]
    (if (empty? words)
      (try (prove)
           (catch :default e
             (binding [*out* *err*] (println (str "prove: " (ex-message e))))
             1))
      (usage!))))

(System/exit (run (vec *command-line-args*)))
