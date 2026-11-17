(ns bench4
  "C0-leak holder 10, Step 0 probe: collapsed-entry counterfactuals for
   the reduce-map-range walk. One workload per process, selected by
   argv: <name> <reps>. NOT the shipped bench2, NOT library code."
  (:gen-class))

(defn now-ms [] (/ (double (System/nanoTime)) 1e6))

(def workloads
  {;; control: the stock path, five argument boundaries
   "gate-row"            #(reduce + (map inc (range 1000000)))
   ;; bisect rung 1: seq into a local, call coll-reduce directly
   ;; (skips core$reduce only)
   "call-coll-reduce"    #(let [s (seq (map inc (range 1000000)))]
                            (clojure.core.protocols/coll-reduce s + 0))
   ;; the brief's Step-0 form: seq into a local, call the seq's
   ;; internal-reduce directly (skips core$reduce/coll-reduce/seq-reduce)
   "call-internal-reduce" #(let [s (seq (map inc (range 1000000)))]
                             (clojure.core.protocols/internal-reduce s + 0))
   ;; section-6 end-state shape: seq into the driving frame's loop
   ;; local; fn__8270's chunk loop driven from this frame; the head
   ;; crosses zero long-call argument boundaries
   "loop-chunk"          #(loop [s (seq (map inc (range 1000000))) acc 0]
                            (if s
                              (recur (chunk-next s)
                                     (.reduce (chunk-first s) + acc))
                              acc))
   ;; holder 8's floor control: element-wise loop in one frame
   "manual-walk"         #(loop [s (seq (map inc (range 1000000))) acc 0]
                            (if s (recur (next s) (+ acc (first s))) acc))})

(defn -main [& args]
  (let [nm (first args) reps (Integer/parseInt (or (second args) "3"))
        f (get workloads nm)]
    (when-not f (.println System/err (str "unknown workload " nm)) (System/exit 2))
    (dotimes [_ reps]
      (let [t (now-ms) v (f)]
        (.println System/out (str "ROW " nm " " (format "%.1f" (- (now-ms) t)) " value " v))
        (.flush System/out)))
    (.println System/out "ROW DONE")))
