;; lever P1 — records: a defrecord instance is one struct block (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P1; PLAN
;; M5b record-struct). Commits (branch coord/lever-p1):
;;   f775a231e10  kernel program_runtime, core.vs, macros.vs — a native defrecord's constructor builds ONE struct block of
;;                its shape (flags 0x20, $recp); a keyword field read is the slot read (-c2-get3's tb-26 arm, rt-field);
;;                assoc of a declared field is a new struct (rt-struct-with); everything else answers as the record map.
;;   16b3dffbcb1  analyzer.vs — the constructor (T--vs-new: rt-struct-alloc-t + rt-struct-set-mut) stays pure for F1.
;;   d8b423b43b6  macros.vs — a record's fields are all ref slots (hints coerce at construction only).
;;   7612c8c4254  core.vs — only an unqualified keyword names a field (prog-h-rec-key for get and assoc).
;;   Test test/vs/p1_record_struct_test.vs (Pt: (:x p), (get p :y), (assoc p :x 9), ->Pt).
;; Scoreboard rows (prim_rows.clj, verbatim): record-field (a field read of a record made at run time, 909 ns: the record
;; map's lookup today, the slot read on the lever), record-new (a record built and carried, 11,729 ns: the record map
;; with its staging today, one struct block on the lever), and stored-record — the stored table's row, printed here as a
;; ROW: a record built and stored through an atom every iteration, so it must exist. Expected: all faster, record-new
;; and stored-record the most (§4.2: the slot read is 65 % of the old record-new under rt-kvmap-own).
;; Micro rows:
;;   p1-get-field    (get r :b) — the get door rather than keyword invoke (the test's (get p :y)); reaches the same
;;                   tb-26 arm through prog--get--2. Expected: faster.
;;   p1-assoc-field  (assoc r :a i) carried — assoc of a DECLARED field, rt-struct-with: one new struct a step where the
;;                   record map was copied. Expected: faster.
;;   p1-arrow-new    (->R i (:a r)) carried — the factory fn ->R, T--vs-new's struct alloc + field writes (16b3dffbcb1),
;;                   rather than the (R. ...) constructor form record-new uses. Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p1.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p1.clj -e '(perfc.lever-p1/-main "100000")'
(ns perfc.lever-p1)

(defrecord R [a b])

(defn record-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn record-new [n] (loop [i 0 r (R. 0 0)] (if (< i n) (recur (inc i) (R. i (:a r))) (+ (:a r) (:b r)))))
(defn stored-record [n a] (loop [i 0] (if (< i n) (do (reset! a (R. i 2)) (recur (inc i))) (:a @a))))

(defn p1-get-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get r :b))) acc)))
(defn p1-assoc-field [n r0] (loop [i 0 r r0] (if (< i n) (recur (inc i) (assoc r :a (+ i (:b r)))) (+ (:a r) (:b r)))))
(defn p1-arrow-new [n] (loop [i 0 r (->R 0 0)] (if (< i n) (recur (inc i) (->R i (:a r))) (+ (:a r) (:b r)))))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row* [tag nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println tag nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn row [nm n g] (row* "ROW" nm n g))

(defn -main [& args]
  (let [n (parse-long (first args))   ;; NOT Long/parseLong (prim_rows.clj)
        rr (R. (+ 5 (rem n 7)) 2)     ;; record-field's record, made at run time
        rb (R. 2 (+ 3 (rem n 1)))     ;; p1-get-field's / p1-assoc-field's record, made at run time: {:a 2 :b 3}
        sa (atom nil)]                ;; the stored row's atom (prim_rows.clj's stored table)
    (row "record-field" n #(record-field n rr))
    (row "record-new" n #(record-new n))
    (row "stored-record" n #(stored-record n sa))
    (row "p1-get-field" n #(p1-get-field n rb))
    (row "p1-assoc-field" n #(p1-assoc-field n rb))
    (row "p1-arrow-new" n #(p1-arrow-new n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
