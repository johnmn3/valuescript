;; L24 S1 P4 (R4): a throw unwinding past a hand-opened inner unit (its rt-unit-end never runs), caught inside the outer
;; unit, which ends normally. Then 2 x 200 unit cycles (a swap! + a deref per cycle) before and after: pages flat, no trap.
;; The scope-chain symptom (K2) is read kernel-direct (kernel_scope_spike.py KS2); here only the program's view.
(ns l24-p4)
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(def a (atom nil))
(defn cycle! [] (let [m (vs.core/rt-unit-begin)] (reset! a (build 200)) (let [x @a] (vs.core/rt-unit-end m) (count x))))
(defn pages-over [k] (loop [i 0] (when (< i k) (cycle!) (recur (inc i)))) (vs.core/rt-memory-pages))
(println (str "P4 before-throw pages " (pages-over 200) " " (pages-over 200) " " (pages-over 200)))
(let [m (vs.core/rt-unit-begin)]
  (try (let [m2 (vs.core/rt-unit-begin)] (throw (ex-info "x" {})) (vs.core/rt-unit-end m2))
       (catch Exception e (println "P4 caught")))
  (vs.core/rt-unit-end m))
(println (str "P4 after-throw pages " (pages-over 200) " " (pages-over 200) " " (pages-over 200)))
