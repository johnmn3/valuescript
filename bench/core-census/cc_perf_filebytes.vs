;; CC-PERF-FILEBYTES — `file-bytes` throughput.
;;
;; Metric: MB/sec reading a 100MB fixture file via `file-bytes`.
;; Baseline: "before" = absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: within 2× of the OS `cp`/`dd` read rate on j.slaa.us (single bulk read, no
;;   per-byte boxing).
;; Method: 3 runs, median, ratios.
;;
;; BEFORE (2026-10-11): `file-bytes` is SIG-UNRESOLVED — this harness does not compile
;;   yet. The "before" numbers below were measured 2026-10-11 and are recorded in
;;   BEFORE.md: (1) OS `dd` reference rate for the 100MB fixture, (2) the closest
;;   existing fallback, `slurp`, on the same file. The "after" run replaces the slurp
;;   call with file-bytes and compares against both.
;;   The 100MB fixture is generated locally (`dd if=/dev/zero …`), never committed.
(ns cc-perf-filebytes)

(defn fixture-path []
  (let [candidates ["bench/core-census/fixtures/big100m.bin"
                    "vs/bench/core-census/fixtures/big100m.bin"]]
    (or (some (fn [p] (try (slurp p) p (catch :default _ nil))) candidates)
        (throw (ex-info "100MB fixture not found — generate it, do not commit it" {})))))

(defn now-ms [] (/ (System/nanoTime) 1000000.0))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

(defn -main []
  (let [path (fixture-path)
        ;; BEFORE fallback: slurp (string, not bytes — closest whole-file read today)
        slurp-times (for [_ (range 3)]
                      (let [t0 (now-ms) s (slurp path) t1 (now-ms)]
                        [(- t1 t0) (count s)]))
        slurp-med (median (map first slurp-times))
        bytes (second (first slurp-times))]
    (println (str "BEFORE slurp 100MB: " slurp-med " ms (median of 3) → "
                  (/ (/ bytes 1048576.0) (/ slurp-med 1000.0)) " MB/sec"))
    ;; AFTER: uncomment when file-bytes lands —
    ;; (let [fb-times (for [_ (range 3)]
    ;;                  (let [t0 (now-ms) bs (file-bytes path) t1 (now-ms)]
    ;;                    [(- t1 t0) (count bs)]))
    ;;       fb-med (median (map first fb-times))]
    ;;   (println (str "AFTER file-bytes 100MB: " fb-med " ms → "
    ;;                 (/ (/ bytes 1048576.0) (/ fb-med 1000.0)) " MB/sec")))
    ))

(-main)
