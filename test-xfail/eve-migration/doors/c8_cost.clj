;; c8_cost.clj — EM4 C8's cost readings on eve's own atoms (eve.atom, in-process heap domain), the JVM:
;;   R-10 (PERFORMANCE.md): a plain deref materializes (atom.cljc mmap-deref -> d/eve->clj), linear in the value,
;;        against `$` (navigation under the pin, nothing materialized) and against Clojure's own atom (hands out
;;        the root) — at 3, 500 and 100,000 entries;
;;   R-9: a 500-key nested map moved from atom A into atom B (A's deref materializes it, B's swap! writes it into
;;        B's pages) against a same-atom swap of B's own value (a path copy, nothing foreign).
;; usage: clojure -Sdeps '{:paths [<eve src + :jvm roots>]}' -M c8_cost.clj   (prints `C8 ...` rows, medians of 5)
(require '[eve.atom :as ea])

(defn nested [n]
      (into {} (map (fn [i] [(keyword (str "k" i)) {:v i :s (str "s" i) :xs [i (inc i)]}]) (range n))))

(defn ns-per-call
      "median of 5 rounds of reps calls, ns per call, after one warm call"
      [f reps]
      (f)
      (let [rounds (sort (for [_ (range 5)]
                              (let [t0 (System/nanoTime)]
                                   (dotimes [_ reps] (f))
                                   (quot (- (System/nanoTime) t0) reps))))]
           (nth rounds 2)))

;; R-9 first: anonymous eve atoms share one heap domain, and the 100,000 row's failed build leaves it full. A move is
;; timed one at a time (each writes a fresh 500-entry copy into B), and the moves are counted until the domain is full:
;; a superseded moved copy that is never reclaimed is the reading.
(let [a (ea/atom (nested 500))
      b (ea/atom {})
      t (fn [f] (let [t0 (System/nanoTime)] (f) (- (System/nanoTime) t0)))
      same (sort (for [_ (range 50)] (t #(swap! b assoc :x (rand-int 9)))))
      moves (loop [i 0 ts []]
                  (if (>= i 400)
                      [ts nil]
                      (let [r (try (t #(swap! b assoc :moved @a)) (catch Exception e e))]
                           (if (number? r) (recur (inc i) (conj ts r)) [ts (ex-message r)]))))
      [ts err] moves
      sts (sort ts)]
     (println "C8 R-9 same-atom swap of B's own value (assoc one key): median" (nth same 25) "ns")
     (println "C8 R-9 500-key nested map moved A -> B: median" (when (seq sts) (nth sts (quot (count sts) 2))) "ns over"
              (count ts) "moves;" (if err (str "move " (inc (count ts)) " threw " (pr-str err)) "no throw in 400")))
(doseq [n [3 500 100000]]
       (when-let [a (try (ea/atom (nested n))
                         (catch Exception e
                                (println "C8 R-10" n "entries: building the atom threw" (pr-str (ex-message e)) (pr-str (ex-data e)))
                                nil))]
                 (let [h (atom (nested n))
                       reps (cond (> n 10000) 3 (> n 100) 50 :else 2000)]
                      (println "C8 R-10" n "entries:"
                               "eve deref" (ns-per-call #(deref a) reps) "ns;"
                               ;; clj-kondo/ignore reason: ea is eve.atom, resolved against Eve's
                               ;; tree when this EM4 script runs; kondo's verdict on ea/$ is
                               ;; cache-dependent (measured both ways in the Phase 2 census) --
                               ;; the var exists in Eve's eve.atom.
                               "eve $ (get one key)" (ns-per-call #(#_{:clj-kondo/ignore [:unresolved-symbol]} ea/$ a (fn [m] (get m :k1))) reps) "ns;"
                               "clojure deref" (ns-per-call #(deref h) reps) "ns"))))

(shutdown-agents)
