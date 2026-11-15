;; 1BRC — idiomatic Clojure-style. No loops. No auto-ns. No auto-par>>.
;;
;; Plain ->> threading + transducers. The auto-par-fuse compiler pass
;; (phases 1-7) does the rest of the work:
;;
;;   • phase 1 cost gate keeps small inputs sequential
;;   • phase 2 purity inferer leaves (map parse-line) parallel-safe
;;     because parse-line's body uses only pure leaves
;;   • phase 4 tree-reduce — `^:associative merge-stats` would let
;;     the compiler split the final reduce into a per-chunk local
;;     fold + a merge fold over chunk results
;;   • phase 7 — ->> auto-parallelizes by default; the user does
;;     not opt into anything
;;
;; Run:
;;   node bench/1brc/generate.js --rows 1000 --output /tmp/1brc_1k.txt
;;   vs bench/1brc/idiomatic_1brc.vs /tmp/1brc_1k.txt
;;
;; What auto-par-fuse rewrote the hot pipeline to (visible via
;; (auto-explain ...)):
;;
;;   (->> lines (filter <not-empty>) (map parse-line)
;;        (reduce add-sample (transient {})))
;;     ↓
;;   (reduce add-sample (transient {})
;;     (sequence (comp (filter <not-empty>) (map parse-line)) lines))
;;
;; Cost gate fires for tiny inputs (lines.length unknown to the
;; compiler → keeps parallel emission for big inputs); phase-2
;; inferer can't prove the user-supplied add-sample fn pure (it
;; calls assoc! on a transient → impure leaf) so it correctly does
;; NOT auto-tree-reduce. The pipeline is fused into a sequence
;; transducer; the reduce stays sequential.
;;
;; Performance note: vs's persistent-map ops dominate the runtime
;; for 1BRC (assoc on a 400-key map is the inner loop). Idiomatic
;; Clojure threading is ~50-200× slower than the loop-based
;; solution.vs at 1-10k rows; auto-par-fuse's parallelism doesn't
;; help here because the bottleneck is per-step collection
;; allocation. To approach loop-based speed while staying in
;; functional shape, swap the accumulator type — see solution.vs
;; for the deftype + typed-array variant that targets 1M+ rows.

(ns idiomatic-1brc)

;; --- parsing ---------------------------------------------------------------

(defn ^:pure parse-line
  "Parse `name;temperature` → [name temp-as-float]. Pure leaves only
   so the phase-2 inferer leaves (map parse-line) parallel-safe.
   ^:pure is the user assertion that this fn is referentially
   transparent — phase-2c (cross-defn purity inference) will
   eventually compute this automatically; for now we tag it.

   Uses #js [] for the return tuple — a plain JS Array, not a
   slab-resident vector. The tuple is ephemeral (consumed by
   add-sample's destructuring on the next reduce step) so the
   slab-residence cost is wasted overhead. ~30% of CPU at 100k
   was vecCreateSmall on this single literal before this change."
  [line]
  (let [semi (.indexOf line ";")
        name (.slice line 0 semi)
        temp (js/parseFloat (.slice line (inc semi)))]
    [name temp]))   ; a tuple (was #js [name temp]: the reader refuses #js)

;; --- accumulation ----------------------------------------------------------

(defn add-sample
  "Fold one [name temp] pair into a stats-by-name accumulator."
  [acc pair]
  (let [name (first pair)
        temp (second pair)
        s    (get acc name)]
    (if s
      (assoc! acc name
        {:min   (if (< temp (:min s)) temp (:min s))
         :max   (if (> temp (:max s)) temp (:max s))
         :sum   (+ (:sum s) temp)
         :count (inc (:count s))})
      (assoc! acc name {:min temp :max temp :sum temp :count 1}))))

;; --- formatting ------------------------------------------------------------

(defn format-stat [pair]
  (let [name (first pair)
        s    (second pair)
        mean (/ (Math/round (double (* (/ (:sum s) (:count s)) 10))) 10.0)]
    (str name "="
         (format "%.1f" (double (:min s))) "/"
         (format "%.1f" (double mean)) "/"
         (format "%.1f" (double (:max s))))))

;; --- main ------------------------------------------------------------------

(def file (or (first (filter #(not= "--" %) *command-line-args*))
              "/tmp/1brc_1k.txt"))

(def t0 (System/currentTimeMillis))
(def text (slurp file))
(def lines (.split text "\n"))
(def t-io (- (System/currentTimeMillis) t0))

;; --- THE HOT PIPELINE — vanilla Clojure threading ------------------------
;; No auto-ns. No auto-par>>. No (=>>). Just ->> and transducer fns.
;; The auto-par-fuse compiler pass rewrites this into the fused-
;; sequence-then-reduce shape shown in the header docstring.
(def t1 (System/currentTimeMillis))
(def stats
  (persistent!
    (->> lines
         (filter #(not= "" %))
         (map parse-line)
         (reduce add-sample (transient {})))))
(def t-pipe (- (System/currentTimeMillis) t1))

;; --- output formatting (small N — perf doesn't matter here) -------------
(def t2 (System/currentTimeMillis))
(def output
  (clojure.string/join ", " (->> stats
                               (sort-by first)
                               (map format-stat))))
(def t-fmt (- (System/currentTimeMillis) t2))

(def t-total (- (System/currentTimeMillis) t0))

(println (str "{" output "}"))
(println (str "ms=" t-total
              " io=" t-io
              " pipe=" t-pipe
              " fmt=" t-fmt
              " stations=" (count stats)
              " lines=" (count lines)))
