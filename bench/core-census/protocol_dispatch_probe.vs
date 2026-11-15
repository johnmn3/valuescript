;; protocol-dispatch probe — the discriminating measurement named in the D6-58 call-path
;; trace (model-migration-act6-callpath.md). Act 8 measured (D8-39) the protocol-call
;; growth over the shipped pair at +31% on a deftype but only +15% on a record, a
;; deftype dispatch increment of +673 ns against a record's +57 — while V15's ptab_find
;; pin is paid identically by every table hit. This probe isolates the dispatch leg per
;; receiver type: ONE protocol, ONE method, an impl that answers a constant (the apply
;; leg — a closure answering 1 — is the same for all three types), and a separate
;; monomorphic loop per type, so any per-type difference in the readings sits in the
;; dispatch itself (tw_of + ptab_fn / ptab_find, or the miss walk a kind takes), not in
;; a mixed call site and not in the impl body.
;;
;;   vs run vs/bench/core-census/protocol_dispatch_probe.vs
;;
;; prints one machine-readable line per type:
;;   protocol-dispatch ns/call=<x> type=<deftype|record|string> n=<N>
;;
;; Another pair: VALUESCRIPT_PATH=<path to that pair's valuescript.wasm> vs run <same>.
;; Timing as the bench (protocol_call_bench.vs): (System/nanoTime), 3 warm-up
;; iterations, fastest of 5 timed runs. N defaults to 10^6, overridable by editing
;; probe-n below (vs run takes no program arguments). Companion to
;; protocol_call_bench.vs, which measures the mixed call site end to end.
(ns protocol-dispatch-probe)

(defprotocol IDispatchProbe
  (probe-call [this]))

(deftype ProbeType [v])
(defrecord ProbeRecord [v])

(extend-type ProbeType
  IDispatchProbe
  (probe-call [this] 1))

(extend-type ProbeRecord
  IDispatchProbe
  (probe-call [this] 1))

(extend-type String
  IDispatchProbe
  (probe-call [this] 1))

(def probe-n 1000000)

(defn probe-type
  "n probe-calls on the one receiver x; every impl answers 1, so the sum is n — a
   dispatch to a missing or wrong impl throws instead of printing."
  [label x n]
  (let [run (fn [] (loop [i 0 acc 0]
                     (if (< i n)
                       (recur (inc i) (+ acc (probe-call x)))
                       acc)))]
    (dotimes [_ 3] (run))
    (let [best (loop [r 0 best-so-far nil]
                 (if (< r 5)
                   (let [t0 (System/nanoTime)
                         acc (run)
                         dt (- (System/nanoTime) t0)]
                     (when (not= acc n)
                       (throw (ex-info "protocol-dispatch probe: dispatch sum mismatch" {:sum acc :n n :type label})))
                     (recur (inc r) (if (or (nil? best-so-far) (< dt best-so-far)) dt best-so-far)))
                   best-so-far))]
      (println (str "protocol-dispatch ns/call=" (/ (* 1.0 best) n) " type=" label " n=" n)))))

(probe-type "deftype" (->ProbeType 1) probe-n)
(probe-type "record" (->ProbeRecord 1) probe-n)
(probe-type "string" "probe" probe-n)
