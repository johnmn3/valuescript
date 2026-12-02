(ns vs.bench.records-micro4
  "micro4 — how a pass over 20,000 tuples costs by its form (doseq, reduce, an index loop), and the reads check makes of
   a parsed record (a keyword of an 11-key map, a string key of a module map, a nested destructure), timed as micro.vs
   times its own (`MICRO <op> <n> <ms> <us/op>`). Run as micro.vs is."
  {:vs/lang true})

(defn- now [] (System/currentTimeMillis))
(defn- report [op n t0]
  (let [ms (- (now) t0)] (println (str "MICRO " op " " n " " ms " ms " (/ (* 1000.0 ms) n) " us/op"))))

(defn- bench []
  (let [n 20000
        recs (mapv (fn [i] {:name (str "vs.core/x" i) :source "src/vs/core.vs" :span "sha256:ab 3" :order nil :link nil
                            :layout "value" :mods [{"role" "fn" "file" "fn.wasm" "kind" 1}] :raw "x" :lrange [0 0] :lt nil :lines nil})
                   (range n))
        tuples (mapv (fn [i] [(str "n" i) ["p" [] []] "src"]) (range n))
        acc (atom 0)]
    (let [t (now)] (doseq [r recs] (reset! acc (:name r))) (report "doseq-vec" n t))
    (let [t (now)] (reduce (fn [a r] (:name r)) nil recs) (report "reduce-vec" n t))
    (let [t (now)] (loop [i 0 a nil] (if (< i n) (recur (inc i) (:name (nth recs i))) a)) (report "loop-nth" n t))
    (let [t (now)] (loop [i 0 a nil] (if (< i n) (recur (inc i) (:layout (nth recs i))) a)) (report "loop-nth-kw-layout" n t))
    (let [t (now)] (loop [i 0 a nil] (if (< i n) (recur (inc i) (get (first (:mods (nth recs i))) "file")) a)) (report "mods-first-get-file" n t))
    (let [t (now)] (doseq [[nm [p cut dv] src] tuples] (reset! acc nm)) (report "doseq-destructure-nested" n t))
    (let [t (now)] (loop [i 0 a nil] (if (< i n) (recur (inc i) (let [x (nth tuples i) m (nth x 1)] (nth m 0))) a)) (report "loop-nth-nested" n t))
    (let [t (now)] (doseq [r recs] (doseq [m (:mods r)] (reset! acc m))) (report "doseq-doseq-mods" n t))
    (let [t (now)] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (= (subs (:name (nth recs i)) 0 4) "clo-") 1 a)) a)) (report "loop-subs-eq" n t))
    (let [t (now) v (persistent! (reduce (fn [v r] (conj! v [(:name r) 1 2])) (transient []) recs))] (report "reduce-conj!-vec3" n t))
    0))

(System/exit (bench))
