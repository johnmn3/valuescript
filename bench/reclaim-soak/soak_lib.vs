;; soak_lib.vs — the instruments a reclaim soak reads each round (vs/docs/reclaim/PROCEDURES.md §Soak patterns).
;;
;; A soak repeats ONE workload shape for many rounds and reads the slab's live state between rounds: flat across rounds
;; is clean, growth is a leak to bisect to its holding site. Every reading here is a kernel counter or census — no
;; estimate:
;;   live   — the allocator's bitmap census (js/kr.alloc_class_audit): live blocks of classes 0-14, and live bytes by
;;            class block size (alloc.vs size_to_class); class 15 (coalescing pages: big strings, big tables) from
;;            alloc_c15_audit (ALLOCATED bytes + RETIRED-not-yet-freed bytes)
;;   epoch  — retire_counters (rt-kstat-epoch): [list-n retired freed-now swept stale OVERFLOW ring-slots sweeps mode2 refused]
;;   unit   — reader units closed, unit-scan reclaimed blocks, unit-scan visits (rt-kstat-*)
;;   dq     — the deferred retirement queue's header cells 740..756 (retire.vs): [len enqueued done DROPPED steps]
;;   jb/jr  — the birth / roots journal headers (regions named by cells 724 / 728): [tail live OVERFLOW]
;; Raw cells are read through rt-kstat-slot (program_runtime.vs rk_slot: 16 bytes at c+o plus the word at +16; its
;; region-cid read is bounds-checked), so nothing here needs a kernel or runtime change.
;;
;; A round runs inside its own task unit (rt-unit-begin / rt-unit-end) — the shape of a request in a server or a
;; Durable Object, and of a task of the event loop (core.vs task-run!). `report` runs in a unit of its own, so its own
;; vectors and boxes are that unit's births, not the workload's.
(ns soak-lib)

(def class-bytes [4 8 16 32 64 128 288 576 832 1088 1600 2112 3200 4224 10240])

(defn- slot5 [c o]
  (let [s (vs.core/rt-kstat-slot c o)
        r [(vs.core/rt-kstat-at s 0) (vs.core/rt-kstat-at s 1) (vs.core/rt-kstat-at s 2)
           (vs.core/rt-kstat-at s 3) (vs.core/rt-kstat-at s 4)]]
    (vs.core/rt-kstat-free s)
    r))

(defn live-blocks []
  (let [v (js/kr.alloc_class_audit)] (mapv (fn [i] (nth v i)) (range 15))))

(defn c15 []
  (let [s (vs.core/rt-kstat-c15)
        r [(vs.core/rt-kstat-at s 2) (vs.core/rt-kstat-at s 13)]]
    (vs.core/rt-kstat-free s)
    r))

(defn epoch-ctrs []
  (let [s (vs.core/rt-kstat-epoch)
        r (mapv (fn [i] (vs.core/rt-kstat-at s i)) (range 10))]
    (vs.core/rt-kstat-free s)
    r))

(defn journal [cell]
  (let [base (first (slot5 0 cell))]
    (if (> base 0) (subvec (slot5 base 0) 0 3) [0 0 0])))

(defn reading []
  (let [lb (live-blocks)
        c (c15)]
    {:blocks (reduce + lb)
     :bytes (+ (reduce + (map * lb class-bytes)) (nth c 0) (nth c 1))
     :per-class lb
     :c15 c
     :epoch (epoch-ctrs)
     :units (vs.core/rt-kstat-reader-units)
     :reclaimed (vs.core/rt-kstat-unit-reclaimed)
     :visits (vs.core/rt-kstat-unit-scan-visits)
     :dq (slot5 0 740)
     :jb (journal 724)
     :jr (journal 728)
     :pages (js/kr.memory_pages)}))

;; one SOAK line, parsed by bench/reclaim-soak/run:
;; SOAK <shape> <round> blocks <n> bytes <n> pages <n> reclaimed <n> visits <n> ovf <n> refused <n> dq <len enq done drop steps> jb <tail live ovf> jr <tail live ovf> per-class <15 counts> c15 <alloc retired>
(defn report [shape r]
  (let [m (vs.core/rt-unit-begin)
        x (reading)
        ep (:epoch x)]
    (println "SOAK" shape r
             "blocks" (:blocks x) "bytes" (:bytes x) "pages" (:pages x)
             "reclaimed" (:reclaimed x) "visits" (:visits x)
             "ovf" (nth ep 5) "refused" (nth ep 9) "retired" (nth ep 1) "swept" (nth ep 3) "listn" (nth ep 0)
             "dq" (apply str (interpose " " (:dq x)))
             "jb" (apply str (interpose " " (:jb x)))
             "jr" (apply str (interpose " " (:jr x)))
             "per-class" (apply str (interpose " " (:per-class x)))
             "c15" (apply str (interpose " " (:c15 x))))
    (vs.core/rt-unit-end m)
    nil))

;; (soak shape rounds every round-fn): rounds task units, each (round-fn r); a SOAK line every `every` rounds (and at
;; round 0, before any work) — the slope between two lines is the shape's per-round growth
(defn soak [shape rounds every round-fn]
  (report shape 0)
  (loop [r 1]
    (when (<= r rounds)
      (let [m (vs.core/rt-unit-begin)]
        (round-fn r)
        (vs.core/rt-unit-end m))
      (when (zero? (mod r every)) (report shape r))
      (recur (inc r))))
  (println "SOAK-END" shape))

;; the no-unit form: every round inside ONE unit (the top-level form that runs the loop), the reading taken WITHOUT a
;; unit of its own — a unit's end that empties the stack also closes the bottom frame (retire.vs unit_close, F-L04-3),
;; which would reclaim the loop's depth-0 births and hide the shape this measures: a long loop no unit boundary cuts
(defn report-nounit [shape r]
  (let [x (reading) ep (:epoch x)]
    (println "SOAK" shape r "blocks" (:blocks x) "bytes" (:bytes x) "pages" (:pages x)
             "reclaimed" (:reclaimed x) "visits" (:visits x) "ovf" (nth ep 5) "refused" (nth ep 9)
             "retired" (nth ep 1) "swept" (nth ep 3) "listn" (nth ep 0)
             "dq" (apply str (interpose " " (:dq x))) "jb" (apply str (interpose " " (:jb x)))
             "jr" (apply str (interpose " " (:jr x))) "per-class" (apply str (interpose " " (:per-class x)))
             "c15" (apply str (interpose " " (:c15 x))))
    nil))
(defn soak-nounit [shape rounds every round-fn]
  (report-nounit shape 0)
  (loop [r 1]
    (when (<= r rounds)
      (round-fn r)
      (when (zero? (mod r every)) (report-nounit shape r))
      (recur (inc r))))
  (println "SOAK-END" shape))
