(ns g1-y7-var-flags-intern-contention-direct
  "Act 8 U11 / Act 1 Y7 (D8-19), the mesh proof that rides the cut — `vs mesh <it> --workers 2`; not run before a built
   pair (no builds in this unit). Two tasks spawned and joined DIRECTLY (g1_y7_var_meta_contention_direct.vs's shape),
   each racing the three var-block words U11 moved onto atoms or set-once CASes:
   (1) META — 2,000 (alter-meta! #'counter update :n (fnil inc 0)) each: the meta atom's swap runs f inside it, so :n
       ends at W x 2,000 (the meta prog's invariant, kept here so one run covers both);
   (2) FLAGS — task 0 toggles DYNAMIC (bit 8: prog-h-var-set-dynamic!, a swap of the flags atom) 2,000 times and leaves
       it SET; task 1, at each of its iterations, adds a watch to the same var (WATCHED, bit 32: prog-h-vw!'s
       rt-var-flags-swap! v 32 0). A read-modify-write that is no swap loses one of the two bits (the D8-19 D4 / G1 Y7
       defect class): both must stand, so (.isDynamic #'flagged) is true and the watch fires on the next root write;
   (3) THE INTERN — both tasks intern the same 300 fresh names in the same order: $tab_intern's lock gives one var a
       name, and $var_mk writes the var's name (+24) BEFORE the publish (D8-19 Q4 (a)), so each pair is IDENTICAL and
       prints as its own name (the D2-71 (2) race: two post-publish name stores). The loser's block and atoms are freed
       at once (D8-19 Q3) — a freed block reused while still answered would break the identity or the text.
   Expected: `meta-final= 4000 atom-final= 4000 expected= 4000 dynamic= true watched= true interned-same= true
   texts-ok= true`. Replay-safe as Y1's: defonce, and the joins checked before the print."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defonce counter 0)
(defonce flagged 0)
(defonce fired (atom 0))
(defonce a (atom 0))
(defn intern-all []
  (mapv (fn [i] (intern 'g1-y7-var-flags-intern-contention-direct (symbol (str "y7n" i)))) (range 300)))
(let [w 2
      f0 (thread-future (fn []
                          (dotimes [k 2000]
                            (alter-meta! #'counter update :n (fnil inc 0))
                            (vs.core/prog-h-var-set-dynamic! #'flagged (odd? k))
                            (swap! a inc))
                          (vs.core/prog-h-var-set-dynamic! #'flagged true)
                          [:done (intern-all)]))
      f1 (thread-future (fn []
                          (dotimes [k 2000]
                            (alter-meta! #'counter update :n (fnil inc 0))
                            (add-watch #'flagged (keyword (str "w" k)) (fn [_ _ _ _] (swap! fired inc)))
                            (swap! a inc))
                          [:done (intern-all)]))
      j0 (thread-join f0)
      j1 (thread-join f1)]
  (when (and (vector? j0) (vector? j1) (= :done (first j0)) (= :done (first j1)))
    (alter-var-root #'flagged inc)
    (let [v0 (second j0) v1 (second j1)]
      (println "meta-final=" (:n (meta #'counter)) "atom-final=" @a "expected=" (* w 2000)
               "dynamic=" (.isDynamic #'flagged)
               "watched=" (pos? @fired)
               "interned-same=" (every? true? (map identical? v0 v1))
               "texts-ok=" (= (mapv str v0)
                              (mapv (fn [i] (str "#'g1-y7-var-flags-intern-contention-direct/y7n" i)) (range 300)))))))
