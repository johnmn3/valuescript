;; lever P3 — multimethod call (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P3; gate mm-by-hand §6). Commit: b263fd4a08e,
;; its core.vs hunks (prog-h-mm-dispatch / prog-h-mm-best):
;;   - a dispatch FN (rt-fn?) over a non-lazy arg seq of ONE or TWO args is called directly (rt-call1 / rt-call2), not
;;     through apply's cat-and-seq path (prog-h-hof-applyv: vfn_acc, 71 % of multimethod-call);
;;   - with no prefers recorded, an EXACT key (contained in the method table) is the answer itself — no [found? key]
;;     vector minted, and the hierarchy is not read (prog-h-mm-best tests the exact key before prog-h-mm-hier).
;;   Unchanged: a keyword or a var as the dispatch fn, three args or more, a lazy arg seq, a key that is not exact.
;;   So (defmulti m :kind) does NOT take the new path; every multimethod here dispatches through a fn.
;; Scoreboard row (prim_rows.clj, verbatim): multimethod-call (14.5 us; dispatch fn (fn [x] (:kind x)), keys :a / :b both
;; exact). Expected: faster (§6: the dispatch by hand is ÷12.5 of the row).
;; Micro rows:
;;   p3-mm-1arg     one arg, dispatch fn (fn [x] (:kind x)), always the exact key :a — rt-call1 plus the exact-key answer,
;;                  with no alternation. Expected: faster.
;;   p3-mm-2arg     a 2-arg dispatch fn (fn [x y] (:kind x)) — the rt-call2 arm, exact key. Expected: faster.
;;   p3-mm-default  a dispatch value with no method (:z) that falls to :default — not an exact key, so prog-h-mm-best runs
;;                  the hierarchy and the [found? key] vector as before. NOT a pure control: its dispatch fn is still
;;                  called directly (rt-call1). Expected: faster by the direct call only, much less than p3-mm-1arg.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p3.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p3.clj -e '(perfc.lever-p3/-main "100000")'
(ns perfc.lever-p3)

(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [x] 1)
(defmethod mm :b [x] 2)
(defmulti mm1 (fn [x] (:kind x)))
(defmethod mm1 :a [x] 1)
(defmethod mm1 :default [x] 3)
(defmulti mm2 (fn [x y] (:kind x)))
(defmethod mm2 :a [x y] (+ y 1))

(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))

(defn p3-mm-1arg [n x] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm1 x))) acc)))
(defn p3-mm-2arg [n x] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm2 x 1))) acc)))
(defn p3-mm-default [n z] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm1 z))) acc)))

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
  (let [n (parse-long (first args))                ;; NOT Long/parseLong (prim_rows.clj)
        xa (zipmap [:kind] [(keyword (str "a"))])    ;; {:kind :a}, built at run time
        xz (zipmap [:kind] [(keyword (str "z"))])]   ;; {:kind :z}, built at run time: no method, :default
    (row "multimethod-call" n #(multimethod-call n))
    (row "p3-mm-1arg" n #(p3-mm-1arg n xa))
    (row "p3-mm-2arg" n #(p3-mm-2arg n xa))
    (row "p3-mm-default" n #(p3-mm-default n xz))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
