;; f6_zero.vs — F6-0 (U2.2-CHANGES §1a row F6-0; L-ENGINE): the measurements the fold
;; engine's chunk floor is computed from, taken on the mesh at W=4 with the installed pair
;; (61a516ab). The protocol is Eve's (eve.thread.fold: chunk-size at fold.cljc:179-191, the
;; round-trips probe at :224-233), restated for vs.core's dispatch:
;;
;;   (1) swap-us  — the spawn+join round trip of an empty unit through prog-h-par-dispatch,
;;                  driven as its callers drive it (thread-pmap-chunks over pre-chunked
;;                  units). Three shapes print: a 4-unit dispatch (one fold's W slices —
;;                  the shape the floor prices), a 32-unit dispatch (one full PD batch),
;;                  and a 2-unit dispatch (the smallest parallel dispatch; a latency
;;                  cross-check). Each shape runs a fixed count of whole dispatches and
;;                  prints the mean per-trip; the driver runs the program three times and
;;                  the floor is computed from the runs' median.
;;   (2) carry-ns — the same 4-unit dispatch whose units ARE partials of vanilla's table
;;                  size (a stats map of E entries [name [min sum max cnt]]), prebuilt on
;;                  main (four distinct maps), returned unchanged by the worker: the value
;;                  crosses back through the future's join (rt-unit-end-hold / rt-take).
;;                  Per element carried = (per-trip-with-partial − per-trip-empty) / E.
;;                  (Round 1 of this program built the partial on the worker; that priced
;;                  construction, not carrying, and was discarded — see L-ENGINE-STATUS.)
;;   (3) is measured on vanilla_1brc.vs itself (the A/B rig's fold phase), not here.
;;
;;   run:  VS_SOURCEMAP=0 bash vs/scripts/vs-wasm-leg --cli mesh \
;;           vs/bench/runs-2026-11-06/u2/f6_zero.vs --workers 4 -- <table-entries>
(ns f6-zero)

(def args (filter #(not= "--" %) *command-line-args*))
(def table-entries (or (parse-long (first args)) 407))

(defn now [] (System/nanoTime))

(defn ident-unit [u] u)

(defn make-partial [seed]
  (loop [i 0 m (transient {})]
    (if (< i table-entries)
      (recur (inc i) (assoc! m (str "station-" seed "-" i) [seed i (+ seed i) 1]))
      (persistent! m))))

(def empty-2 [[] []])
(def empty-4 [[] [] [] []])
(def empty-32 (vec (repeat 32 [])))
(def partial-4 (vec (map make-partial (range 4))))

;; n whole dispatches of f over units, timed; answers [trips total-ns].
(defn dispatches [n f units]
  (let [t0 (now)]
    (loop [i 0]
      (if (< i n)
        (do (thread-pmap-chunks f units) (recur (inc i)))
        [(* n (count units)) (- (now) t0)]))))

(defn report [label n f units]
  (let [[trips ns] (dispatches n f units)]
    (println (str "F6-0 " label " trips=" trips " total-ns=" ns
                  " per-trip-ns=" (quot ns (max 1 trips))))))

;; warm: reach every worker once, untimed (eve.thread.fold warm!)
(thread-pmap-chunks ident-unit empty-32)
(thread-pmap-chunks ident-unit partial-4)

(report "swap-4unit" 10 ident-unit empty-4)
(report "swap-32unit" 5 ident-unit empty-32)
(report "swap-2unit" 10 ident-unit empty-2)
(report "carry-4unit" 10 ident-unit partial-4)
(println (str "F6-0 table-entries=" table-entries))
