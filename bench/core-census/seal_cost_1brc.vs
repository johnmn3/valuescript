;; L09 C13 (performance, "measured, not gated"): the cost of eager sealing on the plan's bench, vs/bench/1brc/idiomatic_1brc.vs.
;; VSv1 seals every child pointer when it is written (the SHA-256 of the child, a 256-byte ExtCID); `set-defer-seal!` true defers it.
;; This is idiomatic_1brc.vs's hot pipeline (parse-line, add-sample, the persistent-map fold over the file's lines) timed alone,
;; REPS times, under the flag state given on the command line, so the two numbers are one run each of the same program:
;;
;;   node vs/bench/1brc/generate.js --rows 20000 --output .work/1brc_20k.txt     (the repo root is the guest's `/`: a /tmp path is not in `vs run`'s sandbox)
;;   vs run vs/bench/core-census/seal_cost_1brc.vs                              (flag "off": eager sealing, the default)
;;   sed 's/(def flag "off")/(def flag "on")/' vs/bench/core-census/seal_cost_1brc.vs > .work/seal_on.vs && vs run .work/seal_on.vs
;;                                                                              (flag "on": set-defer-seal! true for the fold)
;; The shipped CLI's `vs run` takes no program arguments (vs-wasm-leg: "takes one program file and no program arguments"), so the
;; input path and the flag are the two defs below.
;;
;; Prints `seal-cost flag=<off|on> lines=<N> rep=<k> pipe-ms=<ms> us/line=<x>` per rep and `... median-ms=<ms>`. A builder without the
;; `set-defer-seal!` row stops at the `on` call (RUN-TRIP): that is the measurement of that builder.
(ns seal-cost-1brc)

(defn parse-line [line]
  (let [semi (.indexOf line ";")
        name (.slice line 0 semi)
        temp (js/parseFloat (.slice line (inc semi)))]
    [name temp]))

(defn add-sample [acc pair]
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

(def file "/.work/1brc_20k.txt")
(def flag "off")
(def reps 3)

(def lines (.split (slurp file) "\n"))
(def n (count lines))

(defn pipeline []
  (persistent!
    (->> lines
         (filter #(not= "" %))
         (map parse-line)
         (reduce add-sample (transient {})))))

(when (= flag "on") (set-defer-seal! true))
(def times
  (vec (for [k (range reps)]
         (let [t0 (System/nanoTime)
               stats (pipeline)
               ms (/ (- (System/nanoTime) t0) 1000000.0)]
           (println "seal-cost" (str "flag=" flag) (str "lines=" n) (str "rep=" k) (str "pipe-ms=" ms)
                    (str "us/line=" (/ (* ms 1000.0) n)) (str "stations=" (count stats)))
           ms))))
(println "seal-cost" (str "flag=" flag) (str "lines=" n) (str "median-ms=" (nth (sort times) (quot reps 2))))
