;; pscr_cce_probe.vs — DEFECTS lane, item 3b: name the form where pscr_agg_test
;; stops with a ClassCastException on pair 6 (fermi: "compiles now and stops at a
;; ClassCastException in one form (not chased)").
;;
;; Run as a PROGRAM on pair 6 (REPRO lane's rebuild), NOT as a deftest file: each
;; form of pscr_agg_test.vs is invoked in file order inside its own try/catch and
;; prints exactly one line:
;;   FORM <name> OK <short answer>
;;   FORM <name> THREW <type> <message>
;; The stopping form is the first THREW after the last OK — or, if the stop is a
;; wasm trap (uncatchable), the form right after the last FORM line printed.
;; Fixtures are copied verbatim from pscr_agg_test.vs; the lifetime row runs 10
;; iterations instead of 100 (the stop, if it is there, is not iteration-count
;; sensitive; noted so the reduction is on the record).
(ns pscr-cce-probe
  (:require [clojure.string :as str]))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn row-of [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-long (subs line (+ i 1)))]))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map row-of lines))))

(defn pair-id [r] r)
(defn fold-pairs [rows] (persistent! (reduce add-row (transient {}) (map pair-id rows))))
(defn generic-pairs [rows] (persistent! (reduce (fn [a r] (add-row a r)) (transient {}) rows)))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s2 0) (nth s1 0)) (+ (nth s1 1) (nth s2 1))
                                (max (nth s2 2) (nth s1 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(defn fold-chunks [lines]
  (reduce merge-stats {} (pmap fold-chunk (partition-all 2 lines))))

(defn generic-fold [lines]
  (persistent! (reduce (fn [a r] (add-row a r)) (transient {}) (map row-of lines))))

(def sample-lines ["oslo;5" "oslo;9" "oslo;-2" "bergen;3" "bergen;7" "troms;0"])

(defn ^:dynamic dyn-step [acc [name t]] (assoc! acc name [t t t 1]))
(defn dyn-fold [lines] (persistent! (reduce dyn-step (transient {}) (map row-of lines))))

(defn twice-step [acc [name t]] (assoc! acc name [t t t 1]))
(defn twice-step [acc [name t]] (assoc! acc name [7 7 7 7]))
(defn twice-fold [lines] (persistent! (reduce twice-step (transient {}) (map row-of lines))))

(declare later-step)
(defn early-fold [lines] (persistent! (reduce later-step (transient {}) (map row-of lines))))
(defn later-step [acc [name t]] (assoc! acc name [t t t 1]))

(defn lines-of [n]
  (map (fn [i] (str "k" (mod i 977) ";" (mod (* i 31) 89))) (range n)))

(defn perm-step [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(nth s 1) (nth s 0) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
(defn perm-fold [lines] (persistent! (reduce perm-step (transient {}) (map row-of lines))))

(defn boxed-rows [lines] (mapv (fn [l] (let [r (row-of l)] [(nth r 0) (nth r 1)])) lines))
(defn fold-boxed [lines]
  (persistent! (reduce add-row (transient {}) (boxed-rows lines))))

(defn probe-one [nm thunk]
  (try
    (let [v (thunk)]
      (prn "FORM" nm "OK" (subs (pr-str v) 0 (min 60 (count (pr-str v))))))
    (catch :default e
      (prn "FORM" nm "THREW" (type e) (ex-message e)))))

(probe-one "p1-p2-recognised-answers"
  (fn [] [(fold-chunk sample-lines) (fold-chunks sample-lines)]))
(probe-one "with-redefs-runs-the-original-form"
  (fn [] (with-redefs [add-row (fn [acc [name t]] (assoc! acc name [1 1 1 1]))]
           (fold-chunk ["oslo;5"]))))
(probe-one "dynamic-step-refused"
  (fn [] [(dyn-fold ["oslo;5"])
          (with-redefs [dyn-step (fn [acc [name t]] (assoc! acc name [9 9 9 9]))]
            (dyn-fold ["oslo;5"]))]))
(probe-one "twice-defined-step-refused"
  (fn [] (twice-fold ["oslo;5"])))
(probe-one "missing-step-defn-not-guessed"
  (fn [] (early-fold ["oslo;5"])))
(probe-one "promotion-equality"
  (fn [] (let [p (fold-chunk (lines-of 413)) g (generic-fold (lines-of 413))]
           [(= g p) (= (hash g) (hash p)) (fold-chunk (lines-of 10000))])))
(probe-one "deopt-and-keys"
  (fn [] [(fold-pairs [["oslo" 12.0]])
          (fold-pairs [["oslo" 12N]])
          (fold-pairs [[:kw 5] ["rope" 3] [:kw 9]])
          (= (generic-fold (map (fn [i] (str "cap" i ";1")) (range 5000)))
             (fold-chunk (map (fn [i] (str "cap" i ";1")) (range 5000))))]))
(probe-one "collision-kept-separate-OLD-surface"
  (fn [] (let [tab (vs.ThreadUnsafePscr/open! 16908544 0 4 [0 0 0 0 0 0 1 1])]
           (try
             (let [h (vs.ThreadUnsafePscr/hash-key "alpha")]
               [(vs.ThreadUnsafePscr/probe-and-update! tab "alpha" 5)
                (vs.ThreadUnsafePscr/reserve! tab h "beta")])
             (finally (vs.ThreadUnsafePscr/close! tab))))))
(probe-one "permuted-operand-upd"
  (fn [] (perm-fold sample-lines)))
(probe-one "overflow-inside-try"
  (fn [] (try (fold-chunk ["oslo;9223372036854775807" "oslo;1"])
              (catch :default e (str "caught:" (type e))))))
(probe-one "hashing-rows"
  (fn [] (let [a (fold-chunk ["oslo;5" "oslo;3000000000"])
               b (persistent! (reduce add-row (transient {}) [["oslo" 5] ["oslo" 3000000000]]))]
           [(= a b) (= (hash a) (hash b))])))
(probe-one "lifetime-and-frames-x10"
  (fn [] (dotimes [_ 10] (fold-chunk sample-lines)) :done))
(probe-one "out-of-order-close-traps-OLD-surface"
  (fn [] (let [t1 (vs.ThreadUnsafePscr/open! 16908544 0 4 [0 0 0 0 0 0 1 1])
               t2 (vs.ThreadUnsafePscr/open! 16908544 0 4 [0 0 0 0 0 0 1 1])]
           (try (vs.ThreadUnsafePscr/close! t1) :no-throw
                (catch :default e (str "caught:" (type e)))))))
(probe-one "out-of-order-close-NEW-surface"
  (fn [] (let [t1 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)
               t2 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)]
           [(not= 0 t1) (not= 0 t2)
            (try (vs.ThreadUnsafePscr/close! t1) :no-throw
                 (catch :default e (str "caught:" (type e))))
            (vs.ThreadUnsafePscr/close! t2)
            (vs.ThreadUnsafePscr/close! t1)])))
(probe-one "cross-tier-one-answer"
  (fn [] (fold-boxed sample-lines)))
(probe-one "escape-lead-key-answers-generically"
  (fn [] [(fold-chunk [":oslo;5" ":oslo;9" ":bergen;3"])
          (fold-chunk ["oslo;5" "oslo;7"])]))
(probe-one "tier2-overflow-leaves-no-partial-entry"
  (fn [] [(try (fold-chunk ["oslo;9223372036854775807" "oslo;1"])
               (catch :default e (str "caught:" (type e))))
          (fold-chunk ["oslo;5"])]))
(prn "FORM probe-complete OK")
