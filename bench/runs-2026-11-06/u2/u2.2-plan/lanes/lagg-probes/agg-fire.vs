;; agg-fire.vs — the F5 P1 lowering against the generic path (2026-11-09, STATUS-CLOJURE-RUNTIME entry 20). Every chk
;; compares a fused site's answer with the same form under no-fuse: a deopt mid-stream (a row whose value is no long),
;; a seq source (the loop's seq arm), a site not under persistent! (to-transient!), an empty source, 20,000 rows over
;; 9,973 keys (the table grows past its 4,096 slots), the result read back by nth and destructuring, the values the
;; generic step's vectors (not the promotion's tuples), a keyword key (deopts: the table keys plain strings only), rows
;; the int32 door refuses (doubles, a Long past 2^53, BigInts), a short row, checked + overflow (throws, as the generic
;; step does), an execution witness (the PSCR run the fused path claims) and the region pin (3,000 calls, <= 1 run).
;; Compiled with VS_F5_TRACE=1 the compile prints "VS_F5_TRACE fire/add-row tier 1" for each lowered site, and the
;; program's names hold fire/add-row__agg. Run: prints :all-pass, or throws the first failing check.
(ns fire
  (:require [clojure.string :as str]))

(defn chk [label want got]
  (if (= want got) true (throw (ex-info (str "CHK FAIL " label) {:want want :got got}))))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn row-of [line]
  (let [i (str/index-of line ";")
        v (subs line (+ i 1))]
    [(subs line 0 i) (if (= v "x") 2.5 (parse-long v))]))

(defn fold-w [lines]
  (persistent! (reduce add-row (transient {}) (map row-of lines))))

(defn fold-u [lines]
  (persistent! (let [r (reduce add-row (transient {}) (map row-of lines))] r)))

(defn add-kw [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn row-kw [line]
  (let [i (str/index-of line ";")
        k (subs line 0 i)]
    [(if (= k "bergen") (keyword k) k) (parse-long (subs line (+ i 1)))]))

(defn fold-kw [lines]
  (persistent! (reduce add-kw (transient {}) (map row-kw lines))))

(defn generic-kw [lines]
  (no-fuse (persistent! (reduce add-kw (transient {}) (map row-kw lines)))))

(defn row-dbl [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-double (subs line (+ i 1)))]))

(defn fold-dbl [lines]
  (persistent! (reduce add-row (transient {}) (map row-dbl lines))))

(defn generic-dbl [lines]
  (no-fuse (persistent! (reduce add-row (transient {}) (map row-dbl lines)))))

(defn row-bign [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (+ 0N (parse-long (subs line (+ i 1))))]))

(defn fold-bign [lines]
  (persistent! (reduce add-row (transient {}) (map row-bign lines))))

(defn generic-bign [lines]
  (no-fuse (persistent! (reduce add-row (transient {}) (map row-bign lines)))))

(defn row-short [line]
  (let [i (str/index-of line ";")]
    (if i [(subs line 0 i) (parse-long (subs line (+ i 1)))] [line])))

(defn fold-short [lines]
  (persistent! (reduce add-row (transient {}) (map row-short lines))))

(defn generic-short [lines]
  (no-fuse (persistent! (reduce add-row (transient {}) (map row-short lines)))))

(defn generic [lines]
  (no-fuse (persistent! (reduce add-row (transient {}) (map row-of lines)))))

(def sample ["oslo;5" "oslo;9" "oslo;-2" "bergen;3" "bergen;7" "troms;0"])
(def mixed ["oslo;5" "oslo;9" "bergen;3" "oslo;x" "bergen;7" "troms;0" "oslo;-2"])
(def many (mapv (fn [i] (str "s" (mod (* i 7919) 9973) ";" (- (mod (* i 31) 199) 99))) (range 20000)))

(defn run-checks []
  (chk "p1-answer" {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]} (fold-w sample))
  (chk "p1-vs-generic" (generic sample) (fold-w sample))
  (chk "deopt-mid-stream" (generic mixed) (fold-w mixed))
  (chk "seq-source" (generic sample) (fold-w (map identity sample)))
  (chk "seq-deopt" (generic mixed) (fold-w (map identity mixed)))
  (chk "unwrapped-site" (generic sample) (fold-u sample))
  (chk "empty" {} (fold-w []))
  (chk "many-keys" (generic many) (fold-w many))
  (chk "nth-on-result" 12 (nth (get (fold-w sample) "oslo") 1))
  (chk "destructure-result" [-2 12 9 3] (let [[a b c d] (get (fold-w sample) "oslo")] [a b c d]))
  (chk "values-not-tuples" true (not-any? vs.core/rt-tuple? (vals (fold-w sample))))
  (chk "deopt-values-not-tuples" true (not-any? vs.core/rt-tuple? (vals (fold-w mixed))))
  (chk "unwrapped-values-not-tuples" true (not-any? vs.core/rt-tuple? (vals (fold-u sample))))
  (chk "result-as-map-key" :hit (get {[-2 12 9 3] :hit} (get (fold-w sample) "oslo")))
  (chk "subvec-on-result" [12 9 3] (subvec (get (fold-w sample) "oslo") 1))
  (chk "rseq-on-result" [3 9 12 -2] (vec (rseq (get (fold-w sample) "oslo"))))
  ;; the execution witness: a lowered site claims a PSCR run on its first open! (stats = [regions claimed, peak]); the
  ;; checks above pass on the original form too, so without this the probe cannot tell the fused path ran
  (chk "keyword-key-deopts" (generic-kw sample) (fold-kw sample))
  (chk "unwrapped-deopt" (generic mixed) (fold-u mixed))
  ;; the door admits int32 Longs only (2026-11-09 review): a double, a Long past 2^53, a BigInt deopt from that row
  (chk "integral-doubles" (generic-dbl ["oslo;5.0" "oslo;9.5" "bergen;3.0"]) (fold-dbl ["oslo;5.0" "oslo;9.5" "bergen;3.0"]))
  (chk "doubles-print-as-doubles" (pr-str (generic-dbl ["oslo;5.0"])) (pr-str (fold-dbl ["oslo;5.0"])))
  (chk "long-past-2^53" (generic ["a;9007199254740993" "a;1"]) (fold-w ["a;9007199254740993" "a;1"]))
  (chk "bigint-rows" (generic-bign sample) (fold-bign sample))
  (chk "short-row" (generic-short ["hdr" "oslo;5" "oslo;7"]) (fold-short ["hdr" "oslo;5" "oslo;7"]))
  (chk "overflow-throws" :caught (try (fold-w ["a;4611686018427387904" "a;4611686018427387904"]) :no-throw
                                      (catch :default e :caught)))
  (chk "fused-path-ran" true (< 0 (first (vs.ThreadUnsafePscr/stats))))
  ;; the region pin (master plan D9): 3,000 calls of a lowered fold claim at most one more run on this thread
  (let [r0 (first (vs.ThreadUnsafePscr/stats))]
    (dotimes [_ 3000] (fold-w sample))
    (chk "region-reuse" true (<= (- (first (vs.ThreadUnsafePscr/stats)) r0) 1)))
  :all-pass)

(println (run-checks))
