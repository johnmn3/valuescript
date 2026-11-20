;; h4_hints.vs — HINTS DESIGN §5 items 3+4's hint_probe extension, cut for pair 7.
;; Run by `vs run` on the landed pair. One H4 line per row: units = spawned + serial
;; dispatch counters around the row (js/kr, the h2.vs read), answers beside them.
;;   r1  Route U: the idiomatic shape at miniature scale — a ->> chain ending in a
;;       user-combiner hinted reduce (step != combiner, (transient {}) init, steps
;;       filter+map). Expect units > 0 and the answer equal to the serial twin's.
;;   r2  Route U with a (transient []) init: a stats-vector step/combiner pair
;;       (vanilla's [min sum max count] algebra). Expect units > 0 (DESIGN §5.3).
;;   r3  B-INIT: r1's chain with a persistent {} init — refused by rule 6; the site
;;       stays as written (which itself throws on assoc! — the row prints THREW).
;;   r4  C-9: r1's site with the combiner redefined after load. The identity wrap
;;       must run the site AS WRITTEN: units 0 and the answer unchanged (serially
;;       the combiner is never called, so a correct wrap makes the redef a no-op;
;;       a frozen lowered site would answer the first partial only).
;;   r5  B-VAR: a var-held vector under a table hint — units 0 by rule.
;;   r6  B-DBL: a Double init under + — units 0 by rule.
;;   r7  B-PLAIN: a plain user combiner (no chain) — units 0 by rule.
;;   r8  The admitted twin that keeps B-DBL op-scoped: max with a Double init over
;;       a literal vector — units > 0, answer exact.
(ns h4-hints
  (:require [clojure.string :as str]))

(defn units [] (+ (js/kr.par_spawned) (js/kr.par_serial)))

;; ── r1: step/combiner mirroring idiomatic_1brc_fold.vs's add-sample / merge-stats ──
(defn add-sample-h4 [acc pair]
  (let [nm (first pair)
        temp (second pair)
        s (get acc nm)]
    (if s
      (assoc! acc nm {:min (if (< temp (:min s)) temp (:min s))
                      :max (if (> temp (:max s)) temp (:max s))
                      :sum (+ (:sum s) temp)
                      :count (inc (:count s))})
      (assoc! acc nm {:min temp :max temp :sum temp :count 1}))))

(defn merge-stats-h4 [acc1 acc2]
  (let [ks (keys acc2)]
    (reduce (fn [m nm]
              (let [s2 (get acc2 nm)
                    s1 (get m nm)]
                (if s1
                  (assoc! m nm {:min (if (< (:min s2) (:min s1)) (:min s2) (:min s1))
                                :max (if (> (:max s2) (:max s1)) (:max s2) (:max s1))
                                :sum (+ (:sum s1) (:sum s2))
                                :count (+ (:count s1) (:count s2))})
                  (assoc! m nm s2))))
            acc1
            ks)))

(def pairs-h4 (map (fn [i] [(str "st" (mod i 7)) (mod (* i 37) 400)]) (range 20000)))

(defn site-u1 []
  (->> pairs-h4
       (filter (fn [p] (not= 0 (second p))))
       (map (fn [p] [(first p) (inc (second p))]))
       (reduce ^{:combiner merge-stats-h4} add-sample-h4 (transient {}))))

(defn site-u1-serial []
  (->> pairs-h4
       (filter (fn [p] (not= 0 (second p))))
       (map (fn [p] [(first p) (inc (second p))]))
       (reduce add-sample-h4 (transient {}))))

;; ── r2: the stats-vector algebra over a (transient []) init ──
(defn add-vec-h4 [acc t]
  (if (= 0 (count acc))
    (conj! acc t t t 1)
    (-> acc
        (assoc! 0 (min t (nth acc 0)))
        (assoc! 1 (+ t (nth acc 1)))
        (assoc! 2 (max t (nth acc 2)))
        (assoc! 3 (inc (nth acc 3))))))

(defn merge-vec-h4 [a b]
  [(min (nth a 0) (nth b 0)) (+ (nth a 1) (nth b 1))
   (max (nth a 2) (nth b 2)) (+ (nth a 3) (nth b 3))])

(defn site-u2 []
  (->> (range 20000)
       (map (fn [i] (mod (* i 37) 41)))
       (reduce ^{:combiner merge-vec-h4} add-vec-h4 (transient []))))

;; ── r3: r1's chain with a persistent init (B-INIT refusal) ──
(defn site-init-persistent []
  (->> pairs-h4
       (filter (fn [p] (not= 0 (second p))))
       (map (fn [p] [(first p) (inc (second p))]))
       (reduce ^{:combiner merge-stats-h4} add-sample-h4 {})))

;; ── r7's plain user combiner ──
(defn ug-h4 [a b] (+ a b))

(def v-h4 (vec (range 1000)))

;; r1's answer, computed before any row resets the counters (r4 compares against it)
(def r1-answer (persistent! (site-u1)))

(defn row [nm f]
  (js/kr.par_reset)
  (try
    (let [a (f)]
      (println "H4" nm "units" (units) "ans" a))
    (catch :default e
      (println "H4" nm "units" (units) "THREW" (type e)))))

(row "r1-route-u" (fn [] (let [a (persistent! (site-u1))
                               b (persistent! (site-u1-serial))]
                           (str "eq-serial=" (= a b) " stations=" (count a)))))
(row "r2-transient-vec" (fn [] (persistent! (site-u2))))
(row "r3-b-init" (fn [] (persistent! (site-init-persistent))))
(row "r4-c9-redef" (fn [] (with-redefs [merge-stats-h4 (fn [x _] x)]
                            (str "eq-r1=" (= r1-answer (persistent! (site-u1)))))))
(row "r5-b-var" (fn [] (reduce ^{:combiner +} + 0 v-h4)))
(row "r6-b-dbl" (fn [] (reduce ^{:combiner +} + 0.5 [1 2 3])))
(row "r7-b-plain" (fn [] (reduce ^{:combiner ug-h4} ug-h4 0 (range 1000))))
(row "r8-dbl-max" (fn [] (reduce ^{:combiner max} max 0.5 [3 9 2 7])))
(println "H4 DONE")
