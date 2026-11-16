(ns fixcheck)
;; A: into/3's fixed choice, over the same core rows
(defn into3 [to xf from]
  (if (if (vs.core/prog-h-editable? to) (if (vs.core/prog-h-pred-vec? to) (< (vs.core/rt-count to) 1) true) false)
    (vs.core/prog--transduce--4 xf (vs.core/prog-h-into-rf (vs.core/prog--meta--1 to)) (vs.core/prog--transient--1 to) from)
    (vs.core/prog--transduce--4 xf (vs.core/prog-h-conj-rf) to from)))
(println "A1" (into3 [1] (map inc) [2 3]) (into3 [] (map inc) [2 3]) (into3 {} (map (fn [x] [x x])) [1 2]) (into3 '(1) (map inc) [2 3]))
(println "A2" (meta (into3 (with-meta [1] {:m 1}) (map inc) [2])) (meta (into3 (with-meta [] {:m 2}) (map inc) [2])))
(println "A3" (into3 [1] (halt-when odd?) [2 3]) (into3 [] (halt-when odd?) [2 4 5 6]) (into3 [7] (take 2) [1 2 3]))
(let [t0 (System/currentTimeMillis) v (reduce (fn [acc i] (into3 acc (map inc) [i])) [] (range 6000)) t1 (System/currentTimeMillis)]
  (println "A4" (count v) (first v) (peek v) "ms" (- t1 t0)))
;; D: the join loop's try / atom / identical? pattern over thunks (a throw in unit 1 of 4)
(defn join-all [ts]
  (let [k (count ts)
        box (atom nil)]
    (loop [i 0 ps [] bad false]
      (if (< i k)
        (let [r (try ((nth ts i)) (catch :default e (do (if bad nil (reset! box e)) box)))]
          (if (identical? r box) (recur (+ i 1) ps true) (recur (+ i 1) (conj ps r) bad)))
        (if bad (throw (deref box)) ps)))))
(def ran (atom []))
(println "D1" (join-all [(fn [] 1) (fn [] 2)]))
(println "D2" (try (join-all [(fn [] (swap! ran conj 0) 1) (fn [] (swap! ran conj 1) (throw (ex-info "u1" {}))) (fn [] (swap! ran conj 2) (throw (ex-info "u2" {}))) (fn [] (swap! ran conj 3) 4)])
                 (catch :default e (str "threw " (.getMessage e)))) @ran)
