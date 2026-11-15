;; gaps: APF-3 APF-4 APF-9 · constraints: C1 C4 C5 C14 C17
;;
;; The dispatch counters' readers (sub-plan section 2 "Shared test fixtures", section 3 "The dispatch-stat wrappers"):
;; the engine counts one `spawned` per future it spawns (prog-h-par-dispatch, prog-h-lzpmap, prog--thread-pmap--2) and
;; one `serial` per work unit the serial branch applies the work fn to (a one-unit input, or a nested dispatch on a
;; worker). Hostless the "spawned" future runs inline on the caller and is still counted, so the dispatch STRUCTURE is
;; observable without a mesh and is the same structure the mesh runs. The counters are a place (an atom held by a
;; var-table row, master plan section 8: "all 'places' are atoms"), read through the kernel-stats interop spelling
;; `js/kr.par_spawned` / `js/kr.par_serial` / `js/kr.par_reset` (core.vs prog--js--kr-par_*).
;;
;; A builder whose core.vs lacks those rows cannot compile a file that requires this namespace: that is the red by
;; design of every dispatch-shape deftest until a builder carries L06's core.vs.
(ns l06-par-stats)

(defn l06-par-stats
  "[spawned serial] since the last reset"
  []
  [(js/kr.par_spawned) (js/kr.par_serial)])

(defn l06-par-reset! [] (js/kr.par_reset))
