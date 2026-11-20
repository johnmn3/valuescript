;; agg-consts.vs — F5 steps whose field constants the table cannot hold (2026-11-09, master plan D11). Before the fix a
;; Ratio or BigInt constant crashed the compiler (rc 134 in -agg-add-ok?: -strict-eq's js/Math.abs on two non-identical
;; values) and a double constant was admitted and computed Longs. Each step here must compile, be refused (:ini-op —
;; constants must be int32 Longs), and answer exactly what the same form answers under no-fuse. Compiled on its own: a
;; compiler trap here aborts only this file's compile, not agg-fire's. Run: prints :all-pass, or throws.
(ns consts
  (:require [clojure.string :as str]))

(defn chk [label want got]
  (if (= want got) true (throw (ex-info (str "CHK FAIL " label) {:want want :got got}))))

(defn row-of [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-long (subs line (+ i 1)))]))

(defn add-bn [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(+ (nth s 0) 1N) (max t (nth s 1))])
    (assoc! acc name [1N t])))

(defn add-ratio [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(+ (nth s 0) 1/2) (max t (nth s 1))])
    (assoc! acc name [1/2 t])))

(defn add-dbl [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(+ (nth s 0) 2.0) (max t (nth s 1))])
    (assoc! acc name [2.0 t])))

(defn add-big [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(+ (nth s 0) 9007199254740993) (max t (nth s 1))])
    (assoc! acc name [9007199254740993 t])))

(defn fold-bn [lines] (persistent! (reduce add-bn (transient {}) (map row-of lines))))
(defn gen-bn [lines] (no-fuse (persistent! (reduce add-bn (transient {}) (map row-of lines)))))
(defn fold-ratio [lines] (persistent! (reduce add-ratio (transient {}) (map row-of lines))))
(defn gen-ratio [lines] (no-fuse (persistent! (reduce add-ratio (transient {}) (map row-of lines)))))
(defn fold-dbl [lines] (persistent! (reduce add-dbl (transient {}) (map row-of lines))))
(defn gen-dbl [lines] (no-fuse (persistent! (reduce add-dbl (transient {}) (map row-of lines)))))
(defn fold-big [lines] (persistent! (reduce add-big (transient {}) (map row-of lines))))
(defn gen-big [lines] (no-fuse (persistent! (reduce add-big (transient {}) (map row-of lines)))))

(def sample ["oslo;5" "oslo;9" "oslo;-2" "bergen;3" "bergen;7" "troms;0"])

(defn run-checks []
  (chk "bigint-constant" (gen-bn sample) (fold-bn sample))
  (chk "ratio-constant" (gen-ratio sample) (fold-ratio sample))
  (chk "double-constant" (gen-dbl sample) (fold-dbl sample))
  (chk "double-constant-prints" (pr-str (gen-dbl sample)) (pr-str (fold-dbl sample)))
  (chk "long-past-2^53-constant" (gen-big sample) (fold-big sample))
  :all-pass)

(println (run-checks))
