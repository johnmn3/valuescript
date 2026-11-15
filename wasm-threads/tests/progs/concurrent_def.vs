(ns concurrent-def
  "L05 C13 (T15): concurrent `def` from workers does not corrupt the var table. Four futures (on the mesh: four
   workers) each intern 1,000 distinct vars of this namespace -- `def` at run time is `intern` (Clojure: `def` of a
   name not yet in the namespace interns a var) -- while the others do the same; the var table's writer (vars.vs
   vr_set) takes its lock, so every insert lands. Main then reads all 4,000 back by name and counts the ones that hold
   their own value. Expected: `defs-ok= 4000`, `distinct= 4000`, `missing= 0` (a var
   whose insert was lost resolves to nil and counts as missing). Without the lock two inserts racing into one bucket
   lose one; a torn rehash loses many."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn vname [w i] (symbol (str "v" w "-" i)))
(let [fs (mapv (fn [w] (thread-future (fn [] (dotimes [i 1000] (intern 'concurrent-def (vname w i) (+ (* w 1000) i))) w)))
               (range 4))]
  (run! thread-join fs)
  (let [vals (for [w (range 4) i (range 1000)]
               (let [v (ns-resolve 'concurrent-def (vname w i))] (if v (deref v) :missing)))]
    (println "defs-ok=" (count (filter true? (map = vals (range 4000))))
             "distinct=" (count (set vals)))
    (println "missing=" (count (filter #(= :missing %) vals)))))
