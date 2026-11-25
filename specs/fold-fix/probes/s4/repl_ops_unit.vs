;; repl_ops_unit.vs — repl_ops.vs with every timed thunk run inside a future (a unit, which tosses) instead of the run's scope; stream 4 item 1: the operations the REPL's evaluator (src/vs/repl/eval.vs) is built of, each timed over
;; N passes of a loop, in ns a pass: its env chain (a closure per binding, eval.vs env+), an atom's swap! / deref (its
;; globals, -frames, -recur-env), a small map's assoc / get (the session ctx), a 2-vector, a try around a call (its
;; frames), apply over an args vector (its fn call), a string compare (its recur mark), a keyword lookup. Compiled by two
;; builders (CP11 33b6de76, CP17 9556c54e) and run alone: a REPL boot that went 10x slower between them should show
;; here as the op that did.
;;
;;   wasmtime run … repl_ops.wasm [N]      (N passes, default 200000)
(ns repl-ops-unit)

(def n (or (parse-long (or (first *command-line-args*) "")) 200000))

(defn env+ [env slot v] (fn [s] (if (= s slot) v (env s))))
(defn root-env [s] nil)

(defn timed [label thunk]
  (let [t0 (System/nanoTime)
        r @(future (thunk))
        t1 (System/nanoTime)]
    (println label (quot (- t1 t0) n) "ns/pass" (str "(" (quot (- t1 t0) 1000000) " ms)") "->" (pr-str r))))

(def chain (reduce (fn [e i] (env+ e i (* 10 i))) root-env (range 10)))

(timed "env-lookup-10-deep" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (chain 0))) s))))
(timed "env-extend-2" (fn [] (loop [i 0 e root-env] (if (< i n) (recur (inc i) (env+ (env+ root-env 1 i) 2 i)) (e 1)))))
(def a (atom 0))
(timed "atom-swap" (fn [] (loop [i 0] (if (< i n) (do (swap! a inc) (recur (inc i))) @a))))
(def b (atom {:k 0}))
(timed "atom-swap-assoc" (fn [] (loop [i 0] (if (< i n) (do (swap! b assoc :k i) (recur (inc i))) (:k @b)))))
(timed "atom-deref" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s @a)) s))))
(def m {:ns "user" :nsc 1 :out 2 :a 3 :b 4 :c 5 :d 6 :e 7 :f 8 :g 9})
(timed "map-assoc-10" (fn [] (loop [i 0 x m] (if (< i n) (recur (inc i) (assoc m :k i)) (count x)))))
(timed "map-get-10" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (get m :g))) s))))
(timed "kw-lookup" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (:f m))) s))))
(timed "vec-2" (fn [] (loop [i 0 v nil] (if (< i n) (recur (inc i) [i (inc i)]) v))))
(defn f2 [x y] (+ x y))
(timed "try-call" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) (try (f2 s 1) (catch :default e 0))) s))))
(timed "apply-2" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) (apply f2 [s 1])) s))))
(def tag "\u0000vs.repl/recur")
(timed "string-eq" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (= tag "\u0000vs.repl/recur") (inc s) s)) s))))
(def fs (atom {"user/f" (fn [x] (inc x))}))
(timed "global-fn-call" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) ((get @fs "user/f") s)) s))))
