(ns var-intern-race
  "D54 (2026-11-10): concurrent var CREATION keeps every value. Four futures (on the mesh: four workers) each intern 600
   distinct vars of this namespace holding fresh STRINGS -- heap blocks the tally counts; concurrent_def.vs's values are
   small integers, permanent boxes a double release cannot hurt -- then four more futures churn allocations so a freed
   block is handed out again; main reads all 2,400 back by name. Before the fix, vars.vs vr_intern's lost registry CAS
   released the value once more than it held it: every loser's value was under-counted, installed as its Var's root by
   vr_store, and freed under it by the flush (MEASURED on pair ef1da003, scratchpad landing/d54/stress/vi.vs: 4 workers
   4/4 runs corrupt -- crashes, or 1,185 of 9,600 values wrong; 1 worker clean). Expected: `vals-ok= 2400 missing= 0`."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn vname [w i] (symbol (str "s" w "-" i)))
(defn vval [w i] (str "value-" w "-" i "-" (apply str (repeat 3 "xyz"))))
(let [fs (mapv (fn [w] (thread-future (fn [] (dotimes [i 600] (intern 'var-intern-race (vname w i) (vval w i))) w)))
               (range 4))]
  (run! thread-join fs)
  (let [churn (mapv (fn [w] (thread-future (fn [] (count (apply str (map str (range 3000))))))) (range 4))]
    (run! thread-join churn))
  (let [vals (for [w (range 4) i (range 600)]
               (let [v (ns-resolve 'var-intern-race (vname w i))] (if v (deref v) :missing)))
        want (for [w (range 4) i (range 600)] (vval w i))]
    (println "vals-ok=" (count (filter true? (map = vals want)))
             "missing=" (count (filter #(= :missing %) vals)))))
