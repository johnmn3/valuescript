(ns boxcache-race-stress
  "Stress: concurrent first-use + heavy churn of the shared lazily-published caches in
   program_runtime.vs (bcache small-int table, $bdm direct-mapped box cache, $vrc var-read
   cache, $fnval memo, $kw_intern root) plus bench-style FNV boxing, from 4 workers at once.
   Every worker runs the IDENTICAL deterministic workload, verifies each arm internally
   (a failed check throws on the worker -> RUN-TRIP at the join), and returns one checksum.
   Main requires all four checksums = the serial golden value and prints stress= PASS <n>.
   Red history (unfixed tree, 2026-10-13): the 1BRC bench at Node 4 workers trips
   ~1-in-7..1-in-5 runs with RUN-TRIP form 53 ClassCastException (Object -> Number)."
  (:require [vs.thread :refer [thread-future thread-join]]))

(def _worker-loop-keep vs.thread/thread-worker-loop)
(def _mesh-keep
  [vs.core/prog-h-mesh-active?
   vs.core/prog-h-mesh-init-active?
   vs.core/prog-h-mesh-spawn
   vs.core/prog-h-vfuture-slot-poll
   vs.core/prog-h-vfuture-slot-await
   vs.core/prog-h-vfuture-slot-claim
   vs.core/prog-h-vfuture-slot-resolve
   vs.core/prog-h-vfuture-slot-cancel
   vs.core/prog-h-signal-new])

(def stress-seed 305419896)

;; a ~60k char shared buffer, built once by main; workers only read it (bench shape)
(def buf
  (loop [i 0 sb (StringBuilder.)]
    (if (>= i 6000)
      (.toString sb)
      (recur (inc i) (doto sb (.append "St-Ord3r;"))))))

(defn fnv-step [h b]
  (bit-and (* (bit-xor h b) 0x01000193) 0xFFFFFFFF))

(defn worker-body []
  ;; arm 1: $bdm boxing of distinct ints >= 4096 (half with bit 31 set) + bit-op verify
  (let [chk1
        (loop [i 0 h 0x811c9dc5]
          (if (>= i 30000)
            h
            (let [v0 (+ 4096 (* i 7919))
                  v (if (odd? i) (bit-or v0 0x80000000) v0)]
              (when (not= (bit-and v 0xFFFFFFFF) v)
                (throw (ex-info "bdm bit-and mismatch" {:v v})))
              (when (not= (bit-xor v 0) v)
                (throw (ex-info "bdm bit-xor mismatch" {:v v})))
              (recur (inc i) (fnv-step h (bit-and v 0xFF))))))]
    ;; arm 2: bench-shape FNV over the shared string (mk_lng overflow boxes per byte)
    (let [n (count buf)
          chk2
          (loop [i 0 h 0x811c9dc5]
            (if (>= i n)
              h
              (recur (inc i) (fnv-step h (bit-and (.charCodeAt buf i) 255)))))]
      ;; arm 3: keyword interning -- same 300 texts on every worker; a lost intern
      ;; (root published twice) makes the second intern of a text a fresh block
      (loop [i 0]
        (when (< i 300)
          (let [t (str "stress-kw-" i)
                k1 (keyword t)
                k2 (keyword t)]
            (when (not (identical? k1 k2))
              (throw (ex-info "kw intern not identical" {:t t})))
            (when (not= k1 k2)
              (throw (ex-info "kw not equal" {:t t}))))
          (recur (inc i))))
      ;; arm 4: fn values by name -- the $fnval memo must answer one block per name
      (let [f1 inc f2 inc]
        (when (not (identical? f1 f2))
          (throw (ex-info "fnval not identical" {})))
        (when (not= (f1 41) 42)
          (throw (ex-info "fnval call wrong" {}))))
      ;; arm 5: bench-shape table allocation + readback (owned-page churn)
      (let [tab (make-array 2048)]
        (dotimes [i 2048]
          (let [s (make-array 7)]
            (aset s 0 i) (aset s 1 (+ i 4096)) (aset s 2 (bit-or i 0x80000000))
            (aset s 3 0) (aset s 4 0) (aset s 5 0) (aset s 6 0)
            (aset tab i s)))
        (let [chk5
              (loop [i 0 a 0]
                (if (>= i 2048)
                  a
                  (let [s (aget tab i)]
                    (when (not= (aget s 1) (+ i 4096))
                      (throw (ex-info "table readback mismatch" {:i i})))
                    (recur (inc i) (bit-xor a (aget s 2))))))]
          ;; arm 6: var reads through $vrc, folded in
          (let [chk6 (loop [i 0 a 0]
                       (if (>= i 1000)
                         a
                         (recur (inc i) (bit-xor a stress-seed))))]
            (bit-xor chk1 (bit-xor chk2 (bit-xor chk5 chk6)))))))))

(def futs
  (loop [i 0 fs []]
    (if (>= i 4)
      fs
      (recur (inc i) (conj fs (thread-future (fn [] (worker-body))))))))

(def results (mapv thread-join futs))
;; golden: the serial (inline-future) run of this prog on the committed builder,
;; 2026-10-13: stress-results= [3954626416 3954626416 3954626416 3954626416]
(def golden 3954626416)
(println "stress-results=" (pr-str results))
(println "stress=" (if (and (apply = results) (= (first results) golden))
                      (str "PASS " (first results))
                      "FAIL"))
