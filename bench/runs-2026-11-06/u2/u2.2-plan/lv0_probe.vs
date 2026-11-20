;; lv0_probe.vs — U2.2 LV-0: the line view's representation decision (frame vs struct), settled on the
;; INSTALLED pair 61a516ab (not THE SESSION: frame-create is link-renamed there and vs.memstat is not
;; served — u2.1/core.md §0 L2, L11). The LV map's deciding probe (u2.2-plan/area-LV.json row LV-0):
;; build each candidate over the 500k text; read construction ms against the ≤ 1 ms bar, and live
;; blocks after a scope drops the view (are the leaf and caches freed?).
;;
;;   frame candidate: (frame-create 'LV01 6) — slots [leaf lo hi lim cache-off cache-str], the shape
;;     LV-1 would build; a typekey tl_value_form does not list is a RAW frame (tally.vs:1062-1068:
;;     tl_freeable refuses it, its stores hold their values) unless a tally.vs row is added by a
;;     kernel edit (the charge named at U2.1-CHANGES.md:51).
;;   struct candidate: core's own line-range-of — the slab-struct genus (LineRange), the tally reads
;;     its ref fields by shape and can free it, no kernel edit; its costs are the struct-gated sites
;;     (LV map: 11 core sites + port cnt's refusal).
;;
;; Run: wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \
;;        --dir <probe-data>::/ lv0_probe.wasm /v500k.txt
(ns lv0probe (:require [vs.memstat :as m]))

(def file (first (filter #(not= "--" %) *command-line-args*)))
(def text (slurp file))
(def TK 0x4C563031) ;; 'LV01' — a typekey nothing dispatches on

(defn frame-view [s]
  (let [b (frame-create TK 6)]
    (frame-set-slot-string b 0 s)
    (frame-set-slot-int b 1 0)
    (frame-set-slot-int b 2 (count s))
    (frame-set-slot-int b 3 0)
    (frame-set-slot-int b 4 0)
    (frame-set-slot-int b 5 0)
    b))

(defn build-k [build k]
  (loop [i 0 acc []]
    (if (< i k) (recur (inc i) (conj acc (build text))) acc)))

(defn churn []
  ;; transient garbage, dropped at return: advances epochs so a freeable scope drop can settle
  (loop [i 0 acc 0]
    (if (< i 20000) (recur (inc i) (+ acc (count (str "churn-" i)))) acc)))

(defn snap [] (let [s (m/snapshot)] [(:pages s) (:regions-claimed s)]))

(defn run [label build k check]
  (let [s0 (snap)
        t0 (System/nanoTime)
        vs (build-k build k)
        ms (/ (- (System/nanoTime) t0) 1000000.0)
        s1 (snap)]
    (println (str "ROW " label " k=" k " build-ms=" (long ms)
                  " us-per-build=" (long (/ (* ms 1000.0) k))
                  " pages " (nth s0 0) "->" (nth s1 0)
                  " regions " (nth s0 1) "->" (nth s1 1)
                  " check=" (check (nth vs 0))))
    ;; vs drops here, at the let's end
    )
  (churn)
  (let [s2 (snap)]
    (println (str "ROW " label " after-drop pages=" (nth s2 0) " regions=" (nth s2 1)))))

(println (str "TEXT bytes=" (count text)))
(run "frame-x1" frame-view 1 (fn [v] (str (= text (frame-slot-string v 0)) "/" (= (count text) (frame-slot-int v 2)))))
(run "frame-x1000" frame-view 1000 (fn [v] (= text (frame-slot-string v 0))))
(run "struct-x1" vs.core/line-range-of 1 (fn [v] (str (first v))))
(run "struct-x1000" vs.core/line-range-of 1000 (fn [v] (str (first v))))
(println "DONE")
